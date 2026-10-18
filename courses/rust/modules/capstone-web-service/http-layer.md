---
id: http-layer
title: "The HTTP layer"
summary: "The store works from a terminal; this lesson puts it behind HTTP. The pool becomes state every handler shares, three handlers cover creating, listing and reading one event, and the error type grows a variant for the database so a failed query is logged in full and answered in one line. It ends with the five refusals axum makes before any handler runs, and what they do to the promise that every answer has the same shape."
minutes: 55
objectives:
  - "Hold a pool in router state and take it in a handler with `State`"
  - "Write a create handler that reads JSON into a type and answers 201 with the new id"
  - "Give a query parameter a default with serde, and read a path segment as a number"
  - "Add a variant for a failure the client must not see, log the cause and answer without it"
  - "Name the five refusals axum makes before a handler runs, and the status each one carries"
  - "Say why a 405 names the methods it allows, and where that list comes from"
sources:
  - title: "axum, Struct axum::extract::State"
    url: https://docs.rs/axum/0.8.9/axum/extract/struct.State.html
  - title: "axum, Struct axum::extract::Query"
    url: https://docs.rs/axum/0.8.9/axum/extract/struct.Query.html
  - title: "axum, Struct axum::extract::Path"
    url: https://docs.rs/axum/0.8.9/axum/extract/struct.Path.html
  - title: "axum, Module axum::extract::rejection"
    url: https://docs.rs/axum/0.8.9/axum/extract/rejection/index.html
  - title: "serde, Field attributes: default"
    url: https://serde.rs/field-attrs.html#default
resources:
  - title: "axum, Struct axum::routing::MethodRouter"
    url: https://docs.rs/axum/0.8.9/axum/routing/struct.MethodRouter.html
    kind: reference
    note: "What `get(list).post(create)` builds, and where the allow header of a 405 comes from."
  - title: "MDN, HTTP response status codes"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Status
    kind: reference
    note: "The statuses this lesson hands out, in the words of the specification."
---

## The pool, and who holds it

The store needs a pool, and a handler cannot be handed one as an argument: axum calls handlers, you do not. What axum does hand them is state, and state is whatever you put in the router with `with_state`, taken back out in a handler with the `State` extractor.

```console runnable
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
    /// The database said no, which is nobody's business but ours.
    Db(sqlx::Error),
}

impl From<sqlx::Error> for Error {
    fn from(e: sqlx::Error) -> Self {
        Error::Db(e)
    }
}

impl IntoResponse for Error {
    fn into_response(self) -> Response {
        let (status, message) = match self {
            Error::NotFound => (StatusCode::NOT_FOUND, "no such event".to_string()),
            Error::BadRequest(why) => (StatusCode::BAD_REQUEST, why),
            Error::Db(e) => {
                eprintln!("database error: {e}");
                (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "the service could not answer".to_string(),
                )
            }
        };
        (status, Json(json!({ "error": message }))).into_response()
    }
}
$ cat src/http.rs
//! The handlers, the state they share, and the router that reaches them.
use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::{Json, Router, routing::get};
use serde::Deserialize;
use serde_json::{Value, json};
use sqlx::SqlitePool;

use crate::error::Error;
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
        .with_state(App { pool })
}

/// How many events a list asks for, with an answer when it does not say.
#[derive(Debug, Deserialize)]
pub struct ListQuery {
    #[serde(default = "twenty")]
    pub limit: i64,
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
    Ok((StatusCode::CREATED, Json(json!({ "id": id }))))
}

/// The newest events first.
async fn list(
    State(app): State<App>,
    Query(q): Query<ListQuery>,
) -> Result<Json<Vec<Event>>, Error> {
    Ok(Json(store::list(&app.pool, q.limit).await?))
}

/// One event by id, or the service's own way of saying there is none.
async fn one_event(State(app): State<App>, Path(id): Path<i64>) -> Result<Json<Event>, Error> {
    store::one(&app.pool, id).await?.map(Json).ok_or(Error::NotFound)
}

/// Every path the router has no route for.
async fn no_route() -> (StatusCode, Json<Value>) {
    (StatusCode::NOT_FOUND, Json(json!({ "error": "no such route" })))
}
$ sed -n '/serve/,/^        }/p' src/main.rs
//! The binary: the commands the service answers to, and the listener it serves on.
use eventd::http;
use eventd::store::{self, NewEvent};
use sqlx::SqlitePool;

/// The database the service keeps its events in, which a test can point somewhere else.
fn db_url() -> String {
    std::env::var("EVENTD_DB").unwrap_or_else(|_| "sqlite:events.db?mode=rwc".to_string())
}

/// One event on one line, the way the commands print it.
fn line(e: &store::Event) -> String {
    format!("{} {} {} {} {}", e.id, e.level, e.service, e.message, e.bytes)
}

/// The newest events, at most `limit` of them, one to a line.
async fn print_all(pool: &SqlitePool, limit: i64) -> Result<(), sqlx::Error> {
    for e in store::list(pool, limit).await? {
        println!("{}", line(&e));
    }
    Ok(())
}

/// Keeps an event given on the command line.
async fn add(pool: &SqlitePool, parts: &[&str]) -> Result<(), sqlx::Error> {
    let new = NewEvent {
        level: parts[0].to_string(),
        service: parts[1].to_string(),
        message: parts[2].to_string(),
        bytes: parts.get(3).and_then(|b| b.parse().ok()).unwrap_or(0),
        at: None,
    };
    println!("event {}", store::insert(pool, &new).await?);
    Ok(())
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let pool = store::open(&db_url()).await?;
    match args.as_slice() {
        ["add", rest @ ..] if rest.len() == 3 || rest.len() == 4 => add(&pool, rest).await?,
        ["list"] => print_all(&pool, 20).await?,
        ["list", limit] => print_all(&pool, limit.parse().unwrap_or(20)).await?,
        ["get", id] => {
            let id: i64 = id.parse().unwrap_or(0);
            match store::one(&pool, id).await? {
                Some(e) => println!("{}", line(&e)),
                None => println!("no event {id}"),
            }
        }
        ["serve"] | [] => {
            let app = http::router(pool.clone());
            let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
            println!("listening on {}", listener.local_addr().unwrap());
            axum::serve(listener, app).await.unwrap();
        }
        _ => println!("usage: eventd serve | add LEVEL SERVICE MESSAGE [BYTES] | list [LIMIT] | get ID"),
    }
    Ok(())
}
$ cargo build 2>&1 | tail -2
   Compiling eventd v0.1.0 (/home/learner/lab/eventd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 4.72s
```

`App` is a struct with one field today and room for more — a configuration, a clock, a second pool. It derives `Clone` because axum clones the state for every request, which is why the field inside it is a `SqlitePool`: a pool is itself a handle whose clone points at the same connections, so cloning `App` costs an atomic increment and nothing else. Putting a `Vec<Event>` in there instead would copy the whole vector per request, and putting a `Mutex<Vec<Event>>` would make every handler wait on every other one — which is the pattern the earlier module built on purpose, and the pattern a database replaces.

`router` now takes the pool and ends with `.with_state(App { pool })`. Everything above that line is routes, and the type of the whole thing is `Router` with no state parameter left over — a router that still wants state does not compile into a service, and the error says so by complaining that `Router<App>` is not `Router<()>`.

## Three handlers, and what each one takes

`create` takes two extractors: `State(app)` for the pool and `Json(new)` for the body. The order matters in exactly one way — the body extractor consumes the request, so it has to be last. `Json<NewEvent>` is where the shape of the JSON meets the type: serde reads the object into a `NewEvent`, applying the `#[serde(default)]` on `bytes` and leaving `at` as `None` when it is absent, and the handler never sees a half-filled value. The answer is a tuple: `(StatusCode::CREATED, Json(json!({ "id": id })))`, which is a 201 with the id the insert produced.

`list` takes `Query(q): Query<ListQuery>`, and `ListQuery` is a struct with one field and a default. `#[serde(default = "twenty")]` names a function that supplies the value when the parameter is absent, which is how `/events` and `/events?limit=1` can both be right. A plain `#[serde(default)]` would give zero, and a list of at most zero events is not a useful answer.

`one_event` takes `Path(id): Path<i64>`, which is the `{id}` out of the route, parsed. The body is one line and worth reading slowly: `store::one(…).await?` gives `Option<Event>`, `.map(Json)` wraps the some side, and `.ok_or(Error::NotFound)` turns the none side into the service's own refusal. The question mark is on the database call, not on the option — a missing row is not an error in sqlx, it is a `None`, and deciding that a missing row is a 404 is the service's job.

## The error that is nobody's business

`Error` has a third variant now. `Db(sqlx::Error)` carries the failure, `From<sqlx::Error> for Error` lets `?` turn one into the other, and that `From` is the whole reason the handlers can be written with question marks at all. Without it, every call would need a `map_err`.

What `into_response` does with it is the point. The cause is printed to the service's own output, and the client is told that something went wrong on this side, in five words. Those are different audiences: a query that fails names tables, columns and sometimes the data in them, and a stranger holding a 500 with that in it knows more about your schema than they should. The log keeps the detail; the wire gets the status.

## What the service answers

```console runnable
$ cat /var/tmp/eventd.log
listening on 127.0.0.1:3000
$ curl -s http://127.0.0.1:3000/health; echo
{"status":"ok"}
$ curl -s -X POST http://127.0.0.1:3000/events -H 'content-type: application/json' -d '{"level":"error","service":"api","message":"the disk is full","bytes":900,"at":"2026-10-17T06:03:40Z"}'; echo
{"id":1}
$ curl -s -X POST http://127.0.0.1:3000/events -H 'content-type: application/json' -d '{"level":"warn","service":"db","message":"slow query","at":"2026-10-17T06:03:41Z"}'; echo
{"id":2}
$ curl -s http://127.0.0.1:3000/events; echo
[{"id":2,"at":"2026-10-17T06:03:41Z","level":"warn","service":"db","message":"slow query","bytes":0},{"id":1,"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}]
$ curl -s 'http://127.0.0.1:3000/events?limit=1'; echo
[{"id":2,"at":"2026-10-17T06:03:41Z","level":"warn","service":"db","message":"slow query","bytes":0}]
$ curl -s http://127.0.0.1:3000/events/2; echo
{"id":2,"at":"2026-10-17T06:03:41Z","level":"warn","service":"db","message":"slow query","bytes":0}
```

Two events in, each answered with the id it got. `GET /events` gives them back newest first as a JSON array — which is `Serialize` on `Event` and `Json<Vec<Event>>` in the handler, nothing more. The second event had no `bytes` field, and it comes back as zero; neither had an id, and both have one. `limit=1` takes the first. `/events/2` is the same row on its own, not wrapped in an array, because a request for one thing that answers an array of one is a shape every client has to unwrap for no reason.

## Five refusals the service never wrote

```console runnable
$ curl -s -X POST http://127.0.0.1:3000/events -H 'content-type: application/json' -d '{"level":"error","service":"api","message":"the disk is full","bytes":900,"at":"2026-10-17T06:03:40Z"}'; echo
{"id":1}
$ curl -s -i http://127.0.0.1:3000/events/99; echo
HTTP/1.1 404 Not Found
content-type: application/json
content-length: 25
date: Sat, 17 Oct 2026 09:36:05 GMT

{"error":"no such event"}
$ curl -s -i http://127.0.0.1:3000/events/abc; echo
HTTP/1.1 400 Bad Request
content-type: text/plain; charset=utf-8
content-length: 42
date: Sat, 17 Oct 2026 09:36:05 GMT

Invalid URL: Cannot parse `abc` to a `i64`
$ curl -s -i -X POST http://127.0.0.1:3000/events -H 'content-type: application/json' -d '{"level":"error"}'; echo
HTTP/1.1 422 Unprocessable Entity
content-type: text/plain; charset=utf-8
content-length: 101
date: Sat, 17 Oct 2026 09:36:05 GMT

Failed to deserialize the JSON body into the target type: missing field `service` at line 1 column 17
$ curl -s -i -X POST http://127.0.0.1:3000/events -H 'content-type: application/json' -d 'not json'; echo
HTTP/1.1 400 Bad Request
content-type: text/plain; charset=utf-8
content-length: 75
date: Sat, 17 Oct 2026 09:36:05 GMT

Failed to parse the request body as JSON: expected ident at line 1 column 2
$ curl -s -i -X POST http://127.0.0.1:3000/events -d '{"level":"error","service":"api","message":"the disk is full","bytes":900,"at":"2026-10-17T06:03:40Z"}'; echo
HTTP/1.1 415 Unsupported Media Type
content-type: text/plain; charset=utf-8
content-length: 54
date: Sat, 17 Oct 2026 09:36:05 GMT

Expected request with `Content-Type: application/json`
$ curl -s -i -X DELETE http://127.0.0.1:3000/events/1; echo
HTTP/1.1 405 Method Not Allowed
allow: GET,HEAD
content-length: 0
date: Sat, 17 Oct 2026 09:36:05 GMT
```

Every one of these happened before a handler ran, and each is axum refusing to call code whose arguments it could not build.

A path that cannot be a number is a 400 saying so in plain text: `Path<i64>` tried, failed, and that failure is the answer. An event id that is not a number is not a missing event, so a 404 would be the wrong answer, and the extractor is where the difference is decided.

A body that is JSON but not the right JSON is a 422, naming the field that was missing and where in the input it got to. A body that is not JSON at all is a 400 with the parser's own complaint. The two cases come from different places — one is serde failing to fill a struct, the other is serde_json failing to read a token — and axum keeps them apart.

A body sent without the content type is a 415 before anything is read: `Json<T>` as an extractor requires the header, which is how a service avoids guessing what a body is.

A method the route does not have is a 405, and the interesting part is the `allow` header. The router knows that `/events/{id}` was built with `get(one_event)` and nothing else, so it can list what the path does take. That header is free, and it comes from `get(…)` rather than from anything you wrote.

Now the uncomfortable part: none of those five answers has an `error` field in it. Four are plain text and one is empty. The service's one shape covers what the handlers refuse, and the extractors refuse in their own words, and a client has to be written for both. There are two ways out — a wrapper extractor that turns every rejection into the service's shape, which the earlier module built, or deciding that extractor rejections are a developer's problem and clients only ever meet them while being written. This service takes the second, and the thing that makes that a decision rather than an oversight is knowing the five.

```quiz
id: why-app-is-clone
question: "Why does `App` derive `Clone`, and why is a `SqlitePool` the right thing to put in it?"
options:
  - text: "axum clones the state for every request, and a pool's clone is a handle to the same connections, so the clone costs an atomic increment"
    correct: true
  - text: "`Clone` is what lets several handlers read the state at the same time"
    why: "Shared reading needs no clone at all. The clone is there because the extractor hands each handler its own value."
  - text: "Without `Clone`, the pool would be closed when the first handler returned"
    why: "The pool closes when the last handle drops, and the router keeps one for the life of the service."
  - text: "`Clone` makes the state thread-safe"
    why: "`Send` and `Sync` are what make it safe to move between threads; `Clone` is only about making another one."
explain: "Anything expensive to clone — a `String` per request is already a waste, a `Vec` much worse — belongs behind an `Arc` or a handle type like the pool."
```

```quiz
id: where-a-bad-id-is-refused
question: "`GET /events/abc` answers 400, not 404. Where is that decided?"
options:
  - text: "In the `Path<i64>` extractor, which failed to parse the segment and became the response itself; no handler ran"
    correct: true
  - text: "In `store::one`, which returned an error for the unparseable id"
    why: "The store never saw it. The extractor refused first."
  - text: "In the fallback, because `/events/abc` matched no route"
    why: "It matched `/events/{id}` — matching is by shape, and the parsing happens after."
  - text: "In `Error::BadRequest`, which the handler returned"
    why: "The handler was never called, and the body of this answer is axum's wording, not the service's."
explain: "A path that cannot be an id is a malformed request. Only a well-formed id that matches no row is a 404, and that answer comes from the handler."
```

```quiz
id: the-missing-content-type
question: "A client posts a valid event but forgets the `content-type` header. What comes back, and why before anything else?"
options:
  - text: "415 Unsupported Media Type: `Json<T>` requires the header before it will read a byte of the body"
    correct: true
  - text: "400 Bad Request, because the body could not be parsed"
    why: "The body is fine. It was never looked at."
  - text: "201, because the body parses as JSON anyway"
    why: "`Json<T>` checks the header first; without it the extractor rejects."
  - text: "422, because the target type could not be filled"
    why: "422 is for JSON that parses but does not fit the type. Nothing was parsed here."
explain: "That rule is what keeps a service from guessing at bodies, and it is why a client library that posts JSON always sets the header."
```

```quiz
id: what-a-db-error-may-say
question: "`Error::Db` logs the sqlx error and answers with five words. What would be wrong with putting the error's text in the body?"
options:
  - text: "A failed query names tables, columns and sometimes values; the log is for whoever runs the service and the body is for a stranger"
    correct: true
  - text: "`sqlx::Error` does not implement `Display`, so it cannot be put in a body"
    why: "It implements `Display` perfectly well, which is how the log line is written."
  - text: "The body would be too large for a 500 response"
    why: "Size is not the issue; what the text says is."
  - text: "Serde cannot serialize a `sqlx::Error`"
    why: "True, and beside the point — the log uses `Display`, and so could a body. The reason not to is who reads it."
explain: "Same event, two audiences. The status tells the client what to do about it, and the detail stays where it can be read by the people on call."
```

```quiz
id: refusals-are-not-our-shape
question: "The five refusals the extractors produce are plain text or an empty body, not the service's `error` field. What does that mean for a client?"
options:
  - text: "A client that parses every answer as JSON has to cope with answers that are not: the service's one shape covers what the handlers refuse, and the extractors refuse in their own words"
    correct: true
  - text: "Nothing: axum converts them into the service's error type before sending"
    correct: false
  - text: "They are a bug in the handlers, which should have validated the input themselves"
    correct: false
  - text: "A client should treat any non-JSON answer as a 500"
    correct: false
explain: "The fix, when it is worth it, is an extractor of your own that wraps the built-in one and converts its rejection into your shape. The honest first step is knowing the gap is there."
```

```quiz
id: serde-default-limit
question: "`ListQuery` has `#[serde(default = \"twenty\")]` on its `limit` field. What happens on a request with no `limit` parameter?"
options:
  - text: "The named function is called and supplies the value, so the handler always has a number and never a missing one"
    correct: true
  - text: "The field is `None`, and the handler picks a default"
    correct: false
  - text: "The request is refused with a 400, since the field is not an `Option`"
    correct: false
  - text: "The field takes the type's own default, which for a number is zero"
    correct: false
explain: "The plain `#[serde(default)]` would give zero, which is a limit that returns nothing. Naming a function is how a default that is not the type's zero gets written down."
```

```task
id: only-levels-we-know
title: Only the levels the service knows
goal: |
  An event can arrive with any word at all in its `level`, and the service keeps it. Narrow it: the levels are `debug`, `info`, `warn` and `error`, and anything else is a bad request.

  - A `POST /events` whose level is not one of the four answers 400 with the service's own shape, worded `no such level: panic` for a level of `panic`.
  - Nothing is kept: the event that was refused is not in the list afterwards.
  - The four levels still work exactly as they do now.
hints:
  - "The list belongs next to the handler: `const LEVELS: [&str; 4] = [\"debug\", \"info\", \"warn\", \"error\"];`."
  - "The check goes before the insert, and the error type already has the variant for it: `Error::BadRequest(format!(\"no such level: {}\", new.level))`."
  - "`LEVELS.iter().all(|level| *level != new.level)` is the condition, and reads as: not one of them matched."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
checks:
  - name: a level the service has never heard of
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      req POST /events '{"level":"panic","service":"api","message":"the disk is full"}'
      req POST /events '{"level":"warn","service":"db","message":"slow query","at":"2026-10-17T06:03:41Z"}'
      req GET /events
      stop_bin
    expect: |
      {"error":"no such level: panic"}
      400
      {"id":1}
      201
      [{"id":1,"at":"2026-10-17T06:03:41Z","level":"warn","service":"db","message":"slow query","bytes":0}]
      200
    timeout: 300
  - name: all four of them
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      for l in debug info warn error; do
        status POST /events "{\"level\":\"$l\",\"service\":\"api\",\"message\":\"one\"}"
      done
      stop_bin
    expect: |
      201
      201
      201
      201
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat > src/http.rs <<'RS'
  //! The handlers, the state they share, and the router that reaches them.
  use axum::extract::{Path, Query, State};
  use axum::http::StatusCode;
  use axum::{Json, Router, routing::get};
  use serde::Deserialize;
  use serde_json::{Value, json};
  use sqlx::SqlitePool;

  use crate::error::Error;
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
          .with_state(App { pool })
  }

  /// How many events a list asks for, with an answer when it does not say.
  #[derive(Debug, Deserialize)]
  pub struct ListQuery {
      #[serde(default = "twenty")]
      pub limit: i64,
  }

  fn twenty() -> i64 {
      20
  }

  /// Whether the service is up at all.
  async fn health() -> Json<Value> {
      Json(json!({ "status": "ok" }))
  }

  /// The levels an event is allowed to have.
  const LEVELS: [&str; 4] = ["debug", "info", "warn", "error"];

  /// Keeps one event, and answers with the id it was given.
  async fn create(
      State(app): State<App>,
      Json(new): Json<NewEvent>,
  ) -> Result<(StatusCode, Json<Value>), Error> {
      if LEVELS.iter().all(|level| *level != new.level) {
          return Err(Error::BadRequest(format!("no such level: {}", new.level)));
      }
      let id = store::insert(&app.pool, &new).await?;
      Ok((StatusCode::CREATED, Json(json!({ "id": id }))))
  }

  /// The newest events first.
  async fn list(
      State(app): State<App>,
      Query(q): Query<ListQuery>,
  ) -> Result<Json<Vec<Event>>, Error> {
      Ok(Json(store::list(&app.pool, q.limit).await?))
  }

  /// One event by id, or the service's own way of saying there is none.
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
id: where-to-find-it
title: Where the new event can be found
goal: |
  A 201 is supposed to say where the thing it created now lives. Add a `location` header to the answer from `POST /events`, holding the path of the new event — `/events/3` for the event that was given id 3.

  - The body and the status stay as they are: 201, with the id in it.
  - The header is built from the id the insert gave back, not from anything the sender said.
hints:
  - "A tuple response can carry headers in the middle: `(StatusCode::CREATED, [(header::LOCATION, value)], Json(…))`."
  - "`header::LOCATION` comes from `axum::http::header`, and the value side can be a `String`."
  - "The type of that middle element is `[(header::HeaderName, String); 1]`, which is what the function signature has to say."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
checks:
  - name: the header says where it went
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      header_of location POST /events '{"level":"error","service":"api","message":"the disk is full","bytes":900}'
      header_of location POST /events '{"level":"warn","service":"db","message":"slow query"}'
      stop_bin
    expect: |
      /events/1
      /events/2
    timeout: 300
  - name: and the answer is still a 201 with the id in it
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      req POST /events '{"level":"error","service":"api","message":"the disk is full","bytes":900}'
      stop_bin
    expect: |
      {"id":1}
      201
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat > src/http.rs <<'RS'
  //! The handlers, the state they share, and the router that reaches them.
  use axum::extract::{Path, Query, State};
  use axum::http::{StatusCode, header};
  use axum::{Json, Router, routing::get};
  use serde::Deserialize;
  use serde_json::{Value, json};
  use sqlx::SqlitePool;

  use crate::error::Error;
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
          .with_state(App { pool })
  }

  /// How many events a list asks for, with an answer when it does not say.
  #[derive(Debug, Deserialize)]
  pub struct ListQuery {
      #[serde(default = "twenty")]
      pub limit: i64,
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
  ) -> Result<(StatusCode, [(header::HeaderName, String); 1], Json<Value>), Error> {
      let id = store::insert(&app.pool, &new).await?;
      Ok((
          StatusCode::CREATED,
          [(header::LOCATION, format!("/events/{id}"))],
          Json(json!({ "id": id })),
      ))
  }

  /// The newest events first.
  async fn list(
      State(app): State<App>,
      Query(q): Query<ListQuery>,
  ) -> Result<Json<Vec<Event>>, Error> {
      Ok(Json(store::list(&app.pool, q.limit).await?))
  }

  /// One event by id, or the service's own way of saying there is none.
  async fn one_event(State(app): State<App>, Path(id): Path<i64>) -> Result<Json<Event>, Error> {
      store::one(&app.pool, id).await?.map(Json).ok_or(Error::NotFound)
  }

  /// Every path the router has no route for.
  async fn no_route() -> (StatusCode, Json<Value>) {
      (StatusCode::NOT_FOUND, Json(json!({ "error": "no such route" })))
  }
  RS
```
