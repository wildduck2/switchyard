---
id: observability-and-limits
title: "Observability and limits"
summary: "A service nobody can see into is a service nobody can run. Four dependencies turn eventd into one that says what it did: a span per request, a line when an event is kept, the status and the latency of every answer, and a filter that turns all of it down to nothing or up to the layer's own detail. The same stack of layers is where a request that takes too long becomes a 408 rather than a held connection."
minutes: 60
objectives:
  - "Put a tracing subscriber in the binary and leave the library free of any opinion about output"
  - "Read a tower-http trace line: the span, the two events inside it, the latency and the status"
  - "Set the level per target with RUST_LOG, and give the service a default for when it is not set"
  - "Add one event of your own inside the request's span, and say why it needs no request id"
  - "Give every answer a deadline with a timeout layer, and read the 408 the layer writes"
  - "Say which way a ServiceBuilder stack wraps, and what that means for what gets logged"
sources:
  - title: "tracing, Macro tracing::info"
    url: https://docs.rs/tracing/0.1.44/tracing/macro.info.html
  - title: "tracing-subscriber, Struct EnvFilter"
    url: https://docs.rs/tracing-subscriber/0.3.23/tracing_subscriber/filter/struct.EnvFilter.html
  - title: "tower-http, Module tower_http::trace"
    url: https://docs.rs/tower-http/0.7.1/tower_http/trace/index.html
  - title: "tower-http, Struct TimeoutLayer"
    url: https://docs.rs/tower-http/0.7.1/tower_http/timeout/struct.TimeoutLayer.html
  - title: "tower, Struct ServiceBuilder"
    url: https://docs.rs/tower/0.5.3/tower/struct.ServiceBuilder.html
resources:
  - title: "tokio, Module tokio::time, cancellation"
    url: https://docs.rs/tokio/1.53.3/tokio/time/index.html
    kind: reference
    note: "What a timeout does to the future underneath it: drops it, which is how the work stops."
  - title: "tracing, The span lifecycle"
    url: https://docs.rs/tracing/0.1.44/tracing/span/index.html#the-span-lifecycle
    kind: reference
    note: "Why an event written inside a handler comes out with the request's fields attached."
---

## What the service cannot tell you yet

The service works and says nothing. When a request is slow there is no number; when a filter is refused there is no record; when it stops answering there is no last line. Everything it has done so far is invisible the moment the answer is sent.

Four dependencies fix that, and three of them are layers rather than code in the handlers.

```console runnable
$ sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
axum = "0.8.9"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
sqlx = { version = "0.9.0", default-features = false, features = [
    "runtime-tokio",
    "sqlite",
    "macros",
    "migrate",
] }
tokio = { version = "1.53.3", features = ["full"] }
tower = { version = "0.5.3", features = ["util"] }
tower-http = { version = "0.7.1", features = ["trace", "timeout", "limit"] }
tracing = "0.1.44"
tracing-subscriber = { version = "0.3.23", features = ["env-filter"] }
```

`tower` is the shape — one `Service` wrapped in another, which is what a layer is. `tower-http` is the layers themselves, and the three features name the three this lesson uses: `trace`, `timeout` and, for one of the tasks, `limit`. `tracing` is how a program says what is happening, and `tracing-subscriber` is what turns those sayings into lines. The split matters: a library depends on `tracing` and never on a subscriber, because where the lines go is the binary's decision, not the library's.

## Layers in the router, a subscriber in the binary

```console runnable
$ sed -n '/^pub fn router/,/^}/p' src/http.rs
pub fn router(pool: SqlitePool) -> Router {
    Router::new()
        .route("/health", get(health))
        .route("/events", get(list).post(create))
        .route("/events/{id}", get(one_event))
        .fallback(no_route)
        .layer(
            ServiceBuilder::new()
                .layer(
                    TraceLayer::new_for_http()
                        .make_span_with(DefaultMakeSpan::new().level(Level::INFO))
                        .on_request(DefaultOnRequest::new().level(Level::INFO))
                        .on_response(DefaultOnResponse::new().level(Level::INFO)),
                )
                .layer(TimeoutLayer::with_status_code(
                    StatusCode::REQUEST_TIMEOUT,
                    Duration::from_secs(5),
                )),
        )
        .with_state(App { pool })
}
$ sed -n '/\["serve"\]/,/axum::serve/p' src/main.rs
        ["serve"] | [] => {
            tracing_subscriber::fmt()
                .with_env_filter(
                    tracing_subscriber::EnvFilter::try_from_default_env()
                        .unwrap_or_else(|_| "eventd=info,tower_http=info".into()),
                )
                .with_ansi(false)
                .without_time()
                .init();
            let app = http::router(pool.clone());
            let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
            tracing::info!(address = %listener.local_addr().unwrap(), "listening");
            axum::serve(listener, app).await.unwrap();
$ grep -n 'tracing::info' src/http.rs
73:    tracing::info!(id, level = %new.level, "event kept");
$ cargo build 2>&1 | tail -2
   Compiling eventd v0.1.0 (/home/learner/lab/eventd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 3.69s
```

The router grew one `.layer` call, and inside it a `ServiceBuilder` with two layers of its own.

`TraceLayer::new_for_http` is the one that knows what a request is. By default its own events are at `DEBUG`, which the service's default filter does not show, so all three of its parts are moved up to `INFO`: the span it makes per request, the event when a request starts and the event when the answer is finished. `TimeoutLayer::with_status_code` is the deadline, and it takes the status to answer with as well as the duration — the deprecated `new` is the same call with `408` chosen for you.

Then the binary. `tracing_subscriber::fmt()` is the subscriber that writes lines, and three calls shape it: `with_env_filter` reads `RUST_LOG` and falls back to the service's own default when it is not set, `with_ansi(false)` keeps the escape codes out of a log that is usually a file, and `without_time` leaves the timestamp out because whatever collects the lines — a terminal, a journal, a container runtime — stamps them itself.

The subscriber is set up inside the serve arm, not at the top of `main`. The other commands are a command line talking to a person; only the server has an operator.

And there is one event of the service's own, in `create`, next to the insert. It names the id and the level and nothing else — no path, no method, no request id — because the span does all of that. An event written inside a handler comes out with the span's fields attached, which is the whole reason spans exist.

## One request, four lines

```console runnable
$ curl -s -X POST -H 'content-type: application/json' -d '{"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}' http://127.0.0.1:3000/events; echo
{"id":1}
$ curl -s 'http://127.0.0.1:3000/events?limit=1'; echo
[{"id":1,"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}]
$ curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3000/events/99
404
$ cat /var/tmp/eventd.log
 INFO eventd: listening address=127.0.0.1:3000
 INFO request{method=POST uri=/events version=HTTP/1.1}: tower_http::trace::on_request: started processing request
 INFO request{method=POST uri=/events version=HTTP/1.1}: eventd::http: event kept id=1 level=error
 INFO request{method=POST uri=/events version=HTTP/1.1}: tower_http::trace::on_response: finished processing request latency=2 ms status=201
 INFO request{method=GET uri=/events?limit=1 version=HTTP/1.1}: tower_http::trace::on_request: started processing request
 INFO request{method=GET uri=/events?limit=1 version=HTTP/1.1}: tower_http::trace::on_response: finished processing request latency=0 ms status=200
 INFO request{method=GET uri=/events/99 version=HTTP/1.1}: tower_http::trace::on_request: started processing request
 INFO request{method=GET uri=/events/99 version=HTTP/1.1}: tower_http::trace::on_response: finished processing request latency=0 ms status=404
```

Three requests, and the log underneath them is the shape every tower-http log has.

The first line is the service's own, written before any layer exists: the address it got. Then every request is three lines with the same prefix, and that prefix is the span — `request{method=POST uri=/events version=HTTP/1.1}` — repeated on every event that happened inside it. After the prefix comes the target, which is the module the event came from: `tower_http::trace::on_request` for the layer's start event, `eventd::http` for the line `create` wrote, `tower_http::trace::on_response` for the end.

The end event is the one an operator reads first. It carries `latency` and `status`, which together answer the two questions anybody has about a service: is it answering, and how fast. The 404 for event 99 is in there as an answer like any other, because a 404 is an answer — the service was asked for something that is not there, and said so.

The POST's three lines also show the order the parts run in: the layer's start event, then the handler's own event, then the layer's end event. The handler is inside, which is what a layer being outside means.

## Turning it down, and up

```console runnable
$ curl -s http://127.0.0.1:3000/health; echo
{"status":"ok"}
$ cat /var/tmp/eventd.log
$ wc -l < /var/tmp/eventd.log
0
```

`RUST_LOG=warn` and the log is empty — not even the address line, because that one is an `INFO` too. An operator who wants quiet gets silence, and the service still answers exactly as before. That is the part worth noticing: nothing about what the service does depends on whether anybody is listening.

```console runnable
$ curl -s http://127.0.0.1:3000/health; echo
{"status":"ok"}
$ cat /var/tmp/eventd.log
 INFO eventd: listening address=127.0.0.1:3000
 INFO request{method=GET uri=/health version=HTTP/1.1}: tower_http::trace::on_request: started processing request
 INFO request{method=GET uri=/health version=HTTP/1.1}: tower_http::trace::on_response: finished processing request latency=0 ms status=200
DEBUG request{method=GET uri=/health version=HTTP/1.1}: tower_http::trace::on_eos: end of stream stream_duration=0 ms
```

`RUST_LOG=eventd=info,tower_http=debug` is two filters in one string: the service's own events at `INFO`, and the layer's at `DEBUG`. One line appears that was not there before — `on_eos`, the end of the response stream, with the duration of the stream rather than of the handler. A per-target filter is how you turn up the one thing you are chasing without drowning in everything else.

The service's default, in the source, is `eventd=info,tower_http=info`, and it only applies when `RUST_LOG` says nothing. A service with no default is a service that starts silent on a machine where nobody thought to set a variable.

## A request that takes too long

```console runnable
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 3.07s
$ sed -n '/A handler that takes longer/,/^}/p' src/http.rs
/// A handler that takes longer than the service is willing to wait. Here for one capture only.
async fn slow() -> Json<Value> {
    tokio::time::sleep(Duration::from_secs(3)).await;
    Json(json!({ "status": "ok, eventually" }))
}
$ curl -s -i http://127.0.0.1:3000/slow; echo
HTTP/1.1 408 Request Timeout
content-length: 0
date: Sat, 17 Oct 2026 09:53:35 GMT


$ grep 'uri=/slow' /var/tmp/eventd.log
 INFO request{method=GET uri=/slow version=HTTP/1.1}: tower_http::trace::on_request: started processing request
 INFO request{method=GET uri=/slow version=HTTP/1.1}: tower_http::trace::on_response: finished processing request latency=1005 ms status=408
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 2.94s
```

To see the deadline, something has to miss it. A handler that sleeps for three seconds behind a one-second timeout does, and the answer is a `408 Request Timeout` with no body at all, sent a second after the request arrived. The log line says the same thing from the service's side: `latency=1005 ms status=408`.

What happened to the handler is the part worth being clear about. The timeout did not tell it to stop; it dropped the future it was polling. A dropped future stops where it was, its locals are dropped with it, and nothing it had not finished gets finished. That is why an `async` function that must clean up after itself cannot rely on code after an `await` — the deadline it never hears about is the one that ends it.

Five seconds is the real setting in the router, chosen for the same reason any deadline is chosen: it is longer than every answer this service means to give, and shorter than a client's patience. A request that reaches it is a bug being capped, not a feature.

## Which way the stack wraps

Layers in a `ServiceBuilder` wrap outside-in: the first `.layer` call is the outermost, and the request passes through it first on the way in and last on the way out. Here that order is the one that matters. The trace layer is outside the timeout layer, so the 408 the timeout writes is an answer the trace layer sees and logs. Swap them and the timeout would be outside the trace, the connection would be cut before the end event was written, and the one case you most want in the log would be the one case missing from it.

The whole stack is attached with one `.layer` on the `Router`, after the routes and the fallback, so it covers every path the service answers — including the ones it does not have, which is why a request for a path that is not there is in the log with its 404.

Here is the whole service in one picture: the layers a request passes on the way in, the handler and the filter and the statement underneath them, and every answer it can leave by.

```diagram request-path
One request through the service, from the socket to the database and back, with the five other ways out.
```

```quiz
id: where-the-subscriber-belongs
question: "Why is the tracing subscriber set up in `main`'s serve arm rather than in the library?"
options:
  - text: "Where lines go is the binary's decision; a library says what happened with `tracing` and leaves the output to whoever runs it"
    correct: true
  - text: "A subscriber cannot be installed from a library crate"
    why: "It can, technically. It should not, which is a different thing."
  - text: "The `add`, `list` and `get` commands would be slower with a subscriber installed"
    why: "Speed is not the reason. Those commands talk to a person, not an operator, so they have nothing to log."
  - text: "`tracing_subscriber` is a binary-only dependency in Cargo"
    why: "It is an ordinary dependency. The separation here is a design decision, not something Cargo enforces."
explain: "A library that installs a subscriber takes that choice away from every program that depends on it — and only one subscriber can be installed."
```

```quiz
id: what-one-line-must-carry
question: "The service's own `info!` in `create` names only the id and the level. Why is that enough?"
options:
  - text: "It is written inside the request's span, so the method, the path and the version come out attached to it"
    correct: true
  - text: "The other fields are added by the subscriber's formatter from the environment"
    why: "The formatter prints what the span and the event carry; it does not know about requests."
  - text: "axum puts the path into every event automatically"
    why: "axum does not. The trace layer's span does, and only for events inside it."
  - text: "The fields would be too long for one line otherwise"
    why: "Length is not the issue — the span prefix prints them on every line anyway."
explain: "That is what spans are for: the context is recorded once, per request, and every event inside inherits it."
```

```quiz
id: what-the-filter-selects
question: "`RUST_LOG=eventd=info,tower_http=debug` does what?"
options:
  - text: "Sets the level separately per target: the service's own events at INFO, the HTTP layer's at DEBUG, so the layer's extra events appear and nothing else changes"
    correct: true
  - text: "Sets the whole program to DEBUG, because the last filter in the string wins"
    why: "The filters are not ordered rules; each names its own target."
  - text: "Makes the service log both an INFO and a DEBUG copy of every event"
    why: "An event has one level. The filter decides whether it is shown, not how many times."
  - text: "Overrides the default only for events the service wrote itself"
    why: "`tower_http=debug` is the layer's target, not the service's — the string sets both."
explain: "A per-target filter is how you turn up one part of a program without turning up all of it."
```

```quiz
id: the-order-of-the-layers
question: "The trace layer is added before the timeout layer in the `ServiceBuilder`. What would change if they were swapped?"
options:
  - text: "The timeout would be outside the trace layer, so a request that misses its deadline would be answered without the end event that records the 408 ever being written"
    correct: true
  - text: "Nothing: a `ServiceBuilder` sorts its layers by what they do"
    why: "It keeps the order you wrote, outside-in. That order is the design."
  - text: "The timeout would stop applying to the fallback route"
    why: "The stack is attached to the whole router either way, fallback included."
  - text: "Requests would be logged twice, once per layer"
    why: "Only the trace layer logs. The timeout writes a response, not a log line."
explain: "The outermost layer sees the answer last. Logging belongs outside everything whose answers you want recorded."
```

```quiz
id: timeout-drops-the-future
question: "A handler is still working when the timeout layer's deadline passes. What happens to it?"
options:
  - text: "Its future is dropped where it was: the locals are dropped, nothing after the current await runs, and the client gets a 408 with no body"
    correct: true
  - text: "It is told to stop, and gets a chance to clean up before the answer goes out"
    correct: false
  - text: "It runs to completion and its answer is thrown away"
    correct: false
  - text: "It is moved to a blocking thread so the request can be answered"
    correct: false
explain: "Cancellation in async Rust is a drop, and that is the thing to hold on to: a half-finished write to a database is half finished, and a deadline is not a transaction."
```

```quiz
id: default-log-filter
question: "The service has `eventd=info,tower_http=info` written in its source. When does that string apply?"
options:
  - text: "Only when `RUST_LOG` says nothing — an operator who sets the variable replaces it entirely"
    correct: true
  - text: "Always, with `RUST_LOG` added on top of it"
    correct: false
  - text: "Only in the release profile, where `RUST_LOG` is not read"
    correct: false
  - text: "Never: it is the fallback for the library, and the binary always sets its own"
    correct: false
explain: "A service with no default starts silent on a machine where nobody thought to set the variable, which is the one moment the log was going to be needed."
```

```task
id: how-much-will-you-read
title: How much will you read
goal: |
  Nothing stops a client from posting a megabyte of message. Give the service a limit: a body over 1024 bytes is refused with a `413`, and the body is not read.

  - One more layer in the stack, from the same crate family as the other two.
  - A body under the limit is kept exactly as before, and everything else the service does is untouched.
hints:
  - "axum has an extractor-side limit of its own: `DefaultBodyLimit::max` in `axum::extract`, used as a layer."
  - "It belongs in the same `ServiceBuilder` as the others; where in the stack it goes does not change the answer here, since nothing above it reads the body."
  - "Check it with a long message: a thousand characters of anything is over the limit once the JSON around it is counted."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
  eventd_filter
  eventd_obs
checks:
  - name: a big body is refused, a small one is kept
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      status POST /events "$(big_event 2000)"
      status POST /events "$(big_event 900)"
      ids 'bytes > 0'
      stop_bin
    expect: |
      413
      201
      1
    timeout: 300
  - name: ordinary requests are untouched
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      seed_events
      ids 'level = error'
      filter /events 'levle = error'
      stop_bin
    expect: |
      3 1
      {"detail":"levle = error\n^^^^^","error":"no such field: levle"}
      400
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat > src/http.rs <<'RS'
  //! The handlers, the state they share, and the router that reaches them.
  use std::time::Duration;

  use axum::extract::{DefaultBodyLimit, Path, Query, State};
  use axum::http::StatusCode;
  use axum::{Json, Router, routing::get};
  use serde::Deserialize;
  use serde_json::{Value, json};
  use sqlx::SqlitePool;
  use tower::ServiceBuilder;
  use tower_http::timeout::TimeoutLayer;
  use tower_http::trace::{DefaultMakeSpan, DefaultOnRequest, DefaultOnResponse, TraceLayer};
  use tracing::Level;

  use crate::error::Error;
  use crate::filter;
  use crate::store::{self, Event, NewEvent};

  /// Everything every handler is given. One field today, more later, and cloned per request.
  #[derive(Clone)]
  pub struct App {
      pub pool: SqlitePool,
  }

  /// Every route the service answers.
  pub fn router(pool: SqlitePool) -> Router {
      Router::new()
          .route("/health", get(health))
          .route("/events", get(list).post(create))
          .route("/events/{id}", get(one_event))
          .fallback(no_route)
          .layer(
              ServiceBuilder::new()
                  .layer(
                      TraceLayer::new_for_http()
                          .make_span_with(DefaultMakeSpan::new().level(Level::INFO))
                          .on_request(DefaultOnRequest::new().level(Level::INFO))
                          .on_response(DefaultOnResponse::new().level(Level::INFO)),
                  )
                  .layer(TimeoutLayer::with_status_code(
                      StatusCode::REQUEST_TIMEOUT,
                      Duration::from_secs(5),
                  ))
                  .layer(DefaultBodyLimit::max(1024)),
          )
          .with_state(App { pool })
  }

  /// What a list asks for: how many, and the filter they go through, if there is one. `where` is
  /// a keyword in Rust, so the field is named for what it holds and renamed for the wire.
  #[derive(Debug, Deserialize)]
  pub struct ListQuery {
      #[serde(default = "twenty")]
      pub limit: i64,
      #[serde(rename = "where")]
      pub filter: Option<String>,
  }

  fn twenty() -> i64 {
      20
  }

  /// Whether the service is up at all.
  async fn health() -> Json<Value> {
      Json(json!({ "status": "ok" }))
  }

  /// Keeps one event, and answers with the id it was given.
  async fn create(
      State(app): State<App>,
      Json(new): Json<NewEvent>,
  ) -> Result<(StatusCode, Json<Value>), Error> {
      let id = store::insert(&app.pool, &new).await?;
      tracing::info!(id, level = %new.level, "event kept");
      Ok((StatusCode::CREATED, Json(json!({ "id": id }))))
  }

  /// The newest events first, narrowed by the filter when the request carries one.
  async fn list(
      State(app): State<App>,
      Query(q): Query<ListQuery>,
  ) -> Result<Json<Vec<Event>>, Error> {
      let Some(source) = q.filter.as_deref() else {
          return Ok(Json(store::list(&app.pool, q.limit).await?));
      };
      let expr = filter::parse(source).map_err(|m| Error::BadFilter {
          message: m.message.clone(),
          detail: filter::carets(source, &m),
      })?;
      let (clause, values) = filter::to_sql(&expr);
      Ok(Json(store::search(&app.pool, &clause, &values, q.limit).await?))
  }

  /// One event by id, or a 404 that says so.
  async fn one_event(State(app): State<App>, Path(id): Path<i64>) -> Result<Json<Event>, Error> {
      store::one(&app.pool, id).await?.map(Json).ok_or(Error::NotFound)
  }

  /// Every path the router has no route for.
  async fn no_route() -> (StatusCode, Json<Value>) {
      (StatusCode::NOT_FOUND, Json(json!({ "error": "no such route" })))
  }
  RS
```

```task
id: a-number-for-every-answer
title: A number for every answer
goal: |
  An operator reading a log and a client reading an error have no way to talk about the same request. Give every answer an `x-request-id` header, counting up from 1 as the service runs.

  - It is middleware rather than a handler: every answer gets one, including the 404 for a path the service does not have.
  - The counter is shared by every request the service is answering at once, so it is a shared counter rather than a field of the state.
  - The body and the status of every answer stay exactly what they were.
hints:
  - "`axum::middleware::from_fn` turns an `async fn(Request, Next) -> Response` into a layer."
  - "`next.run(request).await` gives you the response; `response.headers_mut().insert(…)` is where the header goes."
  - "A `static NEXT_ID: AtomicU64 = AtomicU64::new(1)` and `fetch_add(1, Ordering::Relaxed)` is the whole counter — no lock, no state field."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
  eventd_filter
  eventd_obs
checks:
  - name: every answer has one, and they count up
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      header_of x-request-id GET /health
      header_of x-request-id GET /health
      header_of x-request-id GET /nothing
      stop_bin
    expect: |
      1
      2
      3
    timeout: 300
  - name: the answers themselves are unchanged
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      req POST /events '{"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}'
      header_of x-request-id GET /events
      status GET /events/99
      stop_bin
    expect: |
      {"id":1}
      201
      2
      404
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat > src/http.rs <<'RS'
  //! The handlers, the state they share, and the router that reaches them.
  use std::sync::atomic::{AtomicU64, Ordering};
  use std::time::Duration;

  use axum::extract::{Path, Query, Request, State};
  use axum::http::StatusCode;
  use axum::middleware::{self, Next};
  use axum::response::Response;
  use axum::{Json, Router, routing::get};
  use serde::Deserialize;
  use serde_json::{Value, json};
  use sqlx::SqlitePool;
  use tower::ServiceBuilder;
  use tower_http::timeout::TimeoutLayer;
  use tower_http::trace::{DefaultMakeSpan, DefaultOnRequest, DefaultOnResponse, TraceLayer};
  use tracing::Level;

  use crate::error::Error;
  use crate::filter;
  use crate::store::{self, Event, NewEvent};

  /// The number the next request will be given.
  static NEXT_ID: AtomicU64 = AtomicU64::new(1);

  /// Every answer carries the number of the request that caused it.
  async fn request_id(request: Request, next: Next) -> Response {
      let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
      let mut response = next.run(request).await;
      response
          .headers_mut()
          .insert("x-request-id", id.to_string().parse().unwrap());
      response
  }

  /// Everything every handler is given. One field today, more later, and cloned per request.
  #[derive(Clone)]
  pub struct App {
      pub pool: SqlitePool,
  }

  /// Every route the service answers.
  pub fn router(pool: SqlitePool) -> Router {
      Router::new()
          .route("/health", get(health))
          .route("/events", get(list).post(create))
          .route("/events/{id}", get(one_event))
          .fallback(no_route)
          .layer(
              ServiceBuilder::new()
                  .layer(
                      TraceLayer::new_for_http()
                          .make_span_with(DefaultMakeSpan::new().level(Level::INFO))
                          .on_request(DefaultOnRequest::new().level(Level::INFO))
                          .on_response(DefaultOnResponse::new().level(Level::INFO)),
                  )
                  .layer(TimeoutLayer::with_status_code(
                      StatusCode::REQUEST_TIMEOUT,
                      Duration::from_secs(5),
                  ))
                  .layer(middleware::from_fn(request_id)),
          )
          .with_state(App { pool })
  }

  /// What a list asks for: how many, and the filter they go through, if there is one. `where` is
  /// a keyword in Rust, so the field is named for what it holds and renamed for the wire.
  #[derive(Debug, Deserialize)]
  pub struct ListQuery {
      #[serde(default = "twenty")]
      pub limit: i64,
      #[serde(rename = "where")]
      pub filter: Option<String>,
  }

  fn twenty() -> i64 {
      20
  }

  /// Whether the service is up at all.
  async fn health() -> Json<Value> {
      Json(json!({ "status": "ok" }))
  }

  /// Keeps one event, and answers with the id it was given.
  async fn create(
      State(app): State<App>,
      Json(new): Json<NewEvent>,
  ) -> Result<(StatusCode, Json<Value>), Error> {
      let id = store::insert(&app.pool, &new).await?;
      tracing::info!(id, level = %new.level, "event kept");
      Ok((StatusCode::CREATED, Json(json!({ "id": id }))))
  }

  /// The newest events first, narrowed by the filter when the request carries one.
  async fn list(
      State(app): State<App>,
      Query(q): Query<ListQuery>,
  ) -> Result<Json<Vec<Event>>, Error> {
      let Some(source) = q.filter.as_deref() else {
          return Ok(Json(store::list(&app.pool, q.limit).await?));
      };
      let expr = filter::parse(source).map_err(|m| Error::BadFilter {
          message: m.message.clone(),
          detail: filter::carets(source, &m),
      })?;
      let (clause, values) = filter::to_sql(&expr);
      Ok(Json(store::search(&app.pool, &clause, &values, q.limit).await?))
  }

  /// One event by id, or a 404 that says so.
  async fn one_event(State(app): State<App>, Path(id): Path<i64>) -> Result<Json<Event>, Error> {
      store::one(&app.pool, id).await?.map(Json).ok_or(Error::NotFound)
  }

  /// Every path the router has no route for.
  async fn no_route() -> (StatusCode, Json<Value>) {
      (StatusCode::NOT_FOUND, Json(json!({ "error": "no such route" })))
  }
  RS
```
