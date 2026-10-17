---
id: errors-as-responses
title: "Errors as responses"
summary: "A handler that can fail returns a `Result`, and axum turns the error side into a response the same way it turns the success side into one. This lesson builds the error type a service wants: one enum for everything that can go wrong, one place where it becomes a status and a body, a `From` impl so the question mark works inside handlers, and a wrapper around `Json` that puts axum's own refusals into the same shape. It ends with the two answers no handler produces — the path with no route and the method with no handler."
minutes: 50
objectives:
  - "Return `Result<T, E>` from a handler, and say what axum asks of `T` and of `E`"
  - "Write one error enum and one `IntoResponse` for it, mapping each variant to a status and a body"
  - "Log the cause of a 500 and answer without it"
  - "Use `?` in a handler by writing the `From` impl it converts through"
  - "Put an extractor's rejection into the service's own shape with a wrapper extractor"
  - "Answer unmatched paths with `fallback`, and know why a 405 does not go through it"
sources:
  - title: "axum, Trait axum::response::IntoResponse"
    url: https://docs.rs/axum/0.8.9/axum/response/trait.IntoResponse.html
  - title: "axum, Error handling"
    url: https://docs.rs/axum/0.8.9/axum/error_handling/index.html
  - title: "axum, Module axum::extract::rejection"
    url: https://docs.rs/axum/0.8.9/axum/extract/rejection/index.html
  - title: "axum, Trait axum::extract::FromRequest"
    url: https://docs.rs/axum/0.8.9/axum/extract/trait.FromRequest.html
  - title: "axum, Struct axum::Router, method fallback"
    url: https://docs.rs/axum/0.8.9/axum/struct.Router.html#method.fallback
resources:
  - title: "axum, Example: error handling"
    url: https://github.com/tokio-rs/axum/blob/main/examples/error-handling/src/main.rs
    kind: reference
    note: "The pattern in this lesson, written out by axum's own authors."
  - title: "thiserror"
    url: https://docs.rs/thiserror/2.0.17/thiserror/
    kind: reference
    note: "The derive that writes the Display and From impls this lesson writes by hand."
---

## One type for everything that can go wrong

A handler that can fail returns a `Result`. axum will turn either side of it into a response, on one condition: both sides have to know how to become one. The success side already does — a `String`, a `Json`, a tuple of a status and a body. The error side is yours to write, and writing it once is what keeps a service's failures from drifting apart.

```console runnable
$ cat src/main.rs
//! paste, with one error type for everything a handler can fail with.
use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    response::{IntoResponse, Response},
    routing::get,
};
use serde::Serialize;
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
};

#[derive(Default)]
struct Store {
    texts: HashMap<u32, String>,
}

#[derive(Clone)]
struct AppState {
    store: Arc<Mutex<Store>>,
}

/// Everything a handler in this service can fail with, and nothing else.
#[derive(Debug)]
enum AppError {
    NotFound(u32),
    Store(String),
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
            AppError::Store(cause) => {
                eprintln!("the store failed: {cause}");
                (StatusCode::INTERNAL_SERVER_ERROR, "something went wrong".to_string())
            }
        };
        (status, Json(ErrorBody { error })).into_response()
    }
}

/// Not a handler: the work, with the failures it can have, and no HTTP in sight.
fn fetch(app: &AppState, id: u32) -> Result<String, AppError> {
    let store = app.store.lock().map_err(|e| AppError::Store(e.to_string()))?;
    store.texts.get(&id).cloned().ok_or(AppError::NotFound(id))
}

async fn read(State(app): State<AppState>, Path(id): Path<u32>) -> Result<String, AppError> {
    fetch(&app, id)
}

#[tokio::main]
async fn main() {
    let store = Store { texts: HashMap::from([(1, "the first one\n".to_string())]) };
    let state = AppState { store: Arc::new(Mutex::new(store)) };
    let app = Router::new().route("/p/{id}", get(read)).with_state(state);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
$ cargo build 2>&1 | tail -2
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.61s
$ curl -s http://127.0.0.1:3000/p/1
the first one
$ curl -s -i http://127.0.0.1:3000/p/9
HTTP/1.1 404 Not Found
content-type: application/json
content-length: 30
date: Sat, 17 Oct 2026 03:41:11 GMT

{"error":"no paste with id 9"}
```

Four pieces, in the order they appear:

- `enum AppError` lists everything a handler in this service can fail with. Not everything that can go wrong anywhere — only the failures this program answers for. Each variant carries what the answer needs: the id that was missing, the cause that nobody outside should see.
- `struct ErrorBody` is the shape a failure has on the wire. One field here, but it is the only shape a client ever has to parse, which is the point of writing it down as a type.
- `impl IntoResponse for AppError` is the only place in the program where a failure turns into HTTP. A match arm per variant, each choosing a status and words, and one line at the end that builds the response. Change the shape of an error body in this service and you change it here, once.
- `fn fetch` is not a handler at all. It takes the state and an id, and returns the same `Result`. No extractor, no status code, nothing to spin up a server for — it can be called from a test in a millisecond. The handler above it is two lines: take the request apart, call the work, hand the answer back.

The 500 arm is worth a second look. The cause goes to standard error with `eprintln`, and the client gets four words that say nothing. That is the rule for an internal failure: log everything, answer nothing. A lock that was poisoned, a path that was not writable, a connection that was refused — every one of them is a sentence an attacker would like to read, and none of them helps the client.

Both answers come back as JSON with a `content-type` of application/json, because `Json` sets it, and the status is whatever the match arm chose. Nothing in the handler says 404; the error type does.

## The question mark, in a handler

Inside a handler, `?` works the way it does everywhere else: it returns early, converting the error through a `From` impl on the way out. Give `AppError` one of those and any function returning a `Result<_, AppError>` can use `?` on a parse:

```console runnable
$ sed -n "/What .?. uses/,/^}$/p" src/main.rs
/// What `?` uses to turn one error into the other.
impl From<std::num::ParseIntError> for AppError {
    fn from(e: std::num::ParseIntError) -> Self {
        AppError::BadId(e.to_string())
    }
}
$ sed -n "/The question mark converts/,/^}$/p" src/main.rs
/// The question mark converts on the way out, through the `From` above.
async fn by_name(State(app): State<AppState>, Path(name): Path<String>) -> Result<String, AppError> {
    let id: u32 = name.parse()?;
    fetch(&app, id)
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.54s
$ curl -s http://127.0.0.1:3000/by/1
the first one
$ curl -s http://127.0.0.1:3000/by/one
{"error":"not an id: invalid digit found in string"}
$ curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3000/by/one
400
```

`name.parse()` gives a `Result<u32, ParseIntError>`, and `?` asks for an `AppError`, so it looks for `From<ParseIntError> for AppError` and finds the impl above. The handler never mentions the conversion; it is in the type.

That is the whole mechanism from [[error-handling]], in a handler rather than in `main`. Everything that module says about it holds here: one `From` impl per error you want to absorb, and a derive crate to write them for you when there are many. The hand-written version is in this lesson so nothing is hidden, and the resources below point at the derive that replaces it.

What the browser sees is the 400 and the service's own shape, because the conversion happened before the response did. A failure that becomes an `AppError` is answered by `AppError`, wherever it started.

## axum's own refusals are not your shape

There is a class of failure your error type never sees: the ones that happen before the handler runs. Add a handler taking a JSON body and send it something broken:

```console runnable
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.63s
$ curl -s -i -H "content-type: application/json" -d "{\"text\":}" http://127.0.0.1:3000/p
HTTP/1.1 400 Bad Request
content-type: text/plain; charset=utf-8
content-length: 81
date: Sat, 17 Oct 2026 03:41:12 GMT

Failed to parse the request body as JSON: text: expected value at line 1 column 9
$ curl -s -i -H "content-type: application/json" -d "{\"note\":\"hi\"}" http://127.0.0.1:3000/p
HTTP/1.1 422 Unprocessable Entity
content-type: text/plain; charset=utf-8
content-length: 98
date: Sat, 17 Oct 2026 03:41:12 GMT

Failed to deserialize the JSON body into the target type: missing field `text` at line 1 column 13
```

The 400 and the 422 are the refusals from the lesson before, and now the bodies matter. They are `text/plain`, and they are axum's words. A client that parses every answer as JSON — which is the point of answering in JSON — gets a surprise on exactly the requests that already went wrong.

The handler is not at fault, and the handler cannot fix it. It never ran: the extractor refused the request and returned its own response. To change that answer, the thing that has to change is the extractor.

## Your extractor, axum's refusal

An extractor is a type that implements `FromRequest`. There is nothing to stop you writing one that does what `Json` does and nothing more, except for what it says when it refuses:

```console runnable
$ sed -n "/A JSON body, refused/,/^}$/p" src/main.rs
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
$ sed -n "/The rejection keeps/,/^}$/p" src/main.rs
/// The rejection keeps its own status and its own words; only the shape changes.
impl From<JsonRejection> for AppError {
    fn from(r: JsonRejection) -> Self {
        AppError::Body { status: r.status(), message: r.body_text() }
    }
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.63s
$ curl -s -i -H "content-type: application/json" -d "{\"text\":}" http://127.0.0.1:3000/p
HTTP/1.1 400 Bad Request
content-type: application/json
content-length: 93
date: Sat, 17 Oct 2026 03:41:13 GMT

{"error":"Failed to parse the request body as JSON: text: expected value at line 1 column 9"}
$ curl -s -H "content-type: application/json" -d "{\"note\":\"hi\"}" http://127.0.0.1:3000/p
{"error":"Failed to deserialize the JSON body into the target type: missing field `text` at line 1 column 13"}
$ curl -s -H "content-type: application/json" -d "{\"text\":\"and a second\"}" http://127.0.0.1:3000/p
kept as 2
```

`AppJson<T>` is a tuple struct around whatever `Json<T>` would have produced. Its `from_request` calls `Json::<T>::from_request`, and the `?` on the end is where the work happens: the rejection is converted into an `AppError` by the `From` impl below it, exactly as in the section before.

The conversion keeps axum's judgement and axum's words. `r.status()` is the status the rejection would have answered with — the 400 for bytes that are not JSON, the 422 for JSON of the wrong shape — and `r.body_text()` is the sentence it would have written. Only the shape changes, and the handler's signature changes one word: `AppJson(new): AppJson<NewPaste>`.

Two details are worth keeping. `FromRequest` is the trait for an extractor that consumes the body, which is why these go last in a handler's arguments; `FromRequestParts` is the one for everything else. And the type parameter `S` with its `Send + Sync` bound is what lets this wrapper work in a service with state and in one without: it is written once, for any state.

```quiz
id: result-handler
question: "What does axum require of a handler returning `Result<T, E>`?"
options:
  - text: "That both `T` and `E` implement `IntoResponse`"
    correct: true
  - text: "That `E` implements `std::error::Error`"
    correct: false
  - text: "That `E` is `Box<dyn Error>`, which axum answers as a 500"
    correct: false
  - text: "That `T` implements `IntoResponse` and `E` implements `Display`"
    correct: false
explain: "A `Result` whose sides are both responses is itself a response. That is the whole contract: what a failure becomes is decided by the error type's own `IntoResponse`, not by a trait about errors."
```

```quiz
id: question-mark
question: "A handler returns `Result<String, AppError>` and calls `name.parse::<u32>()?`. What makes that compile?"
options:
  - text: "An `impl From<ParseIntError> for AppError`, which `?` converts through"
    correct: true
  - text: "An `impl IntoResponse for ParseIntError`"
    correct: false
  - text: "Nothing: `?` works for any error type inside a handler"
    correct: false
  - text: "A `#[derive(Error)]` on `AppError`"
    correct: false
explain: "The question mark converts the error it returns early with, through `From`. The derive crates write that impl for you; they do not replace it."
```

```quiz
id: rejection-shape
question: "A POST with a broken JSON body comes back as 400 with a `text/plain` body, although every handler in the service answers in JSON. Why?"
options:
  - text: "The extractor refused the request and answered itself: the handler never ran, so the service's error type was never involved"
    correct: true
  - text: "The error type's `IntoResponse` only runs for 500s"
    correct: false
  - text: "A 400 cannot carry a JSON body"
    correct: false
  - text: "The handler returned the rejection as its success side, and it is text"
    correct: false
explain: "A rejection is a response the extractor produces instead of running the handler. Putting it in the service's shape means wrapping the extractor, so the rejection is converted before it becomes a response."
```

```quiz
id: five-hundred-says-nothing
question: "The `Internal` arm of the error type prints the cause with `eprintln` and answers the client four words that name nothing. Why both halves?"
options:
  - text: "Log everything, answer nothing: the cause is for whoever runs the service, and a client has no use for a poisoned lock except to learn how the service is built"
    correct: true
  - text: "Because a 500 body is not allowed to carry a message"
    correct: false
  - text: "Because serializing the cause would need another `Serialize` impl"
    correct: false
  - text: "Because the client will retry anyway, so the words are wasted"
    correct: false
explain: "A 404 names the id, because the client can act on it. A 500 is the service's own failure, and the words that explain it belong in the service's log."
```

```quiz
id: fallback-and-405
question: "The service sets a `fallback` that returns the error type's own shape. A DELETE arrives for a path that exists but has only a GET. What does the client get?"
options:
  - text: "The router's own 405 with an empty body: the path matched, so the fallback never runs, and the methods a path has are the router's answer to give"
    correct: true
  - text: "The fallback's JSON, with a status of 405"
    correct: false
  - text: "The fallback's JSON, with a status of 404"
    correct: false
  - text: "A 500, because no handler was found"
    correct: false
explain: "A fallback is for a path nothing matched. The method-not-allowed answer comes from the method router, which is why a service that wants its own shape there has to say so separately."
```

```quiz
id: appjson-keeps-the-judgement
question: "`AppJson<T>` calls `Json::<T>::from_request` and converts the rejection with `?`. What does the conversion keep from axum, and what does it change?"
options:
  - text: "It keeps the status and the sentence — `r.status()` and `r.body_text()` — and changes only the shape they arrive in, so a client that parses JSON can parse the refusal too"
    correct: true
  - text: "It keeps the shape and changes the status to 400 for everything"
    correct: false
  - text: "It replaces both, because the service decides what a bad body means"
    correct: false
  - text: "It keeps neither: the rejection is dropped and a generic message is sent"
    correct: false
explain: "axum has already decided whether the bytes were not JSON or the JSON was the wrong shape, and said so in words. The wrapper re-dresses that judgement in the service's own error body."
```

## The paths with no route, and the methods with no handler

Two answers in a service come from no handler at all. The first is the path nothing matched:

```console runnable
$ sed -n "/A handler may return/,/^}$/p" src/main.rs
/// A handler may return the error on its own: it is already a response.
async fn nowhere(uri: Uri) -> AppError {
    AppError::NoRoute(uri.to_string())
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.60s
$ curl -s -i http://127.0.0.1:3000/nope
HTTP/1.1 404 Not Found
content-type: application/json
content-length: 28
date: Sat, 17 Oct 2026 03:41:14 GMT

{"error":"nothing at /nope"}
$ curl -s -X DELETE http://127.0.0.1:3000/p/1

$ curl -s -o /dev/null -w "%{http_code}\n" -X DELETE http://127.0.0.1:3000/p/1
405
```

`fallback` takes an ordinary handler and uses it for every request no route matched. This one takes the `Uri` — an extractor like any other — and returns an `AppError`, which is allowed because the error type is a response in its own right: a handler may return one directly, not only on the error side of a `Result`.

The second answer is the one underneath it. A DELETE to a path that exists but has no DELETE handler comes back 405 with an empty body, not as the service's shape — the router answers that itself, from the methods the path has, before any fallback is consulted. The `allow` header on it is the one from the first lesson of this module, listing the methods that would have worked. When that answer has to match the rest, axum has a separate hook for it, `method_not_allowed_fallback`, and it takes a handler the same way.

## Practice

```task
id: paste-errors
title: One error type for the service
goal: |
  `~/lab/paste` is where the state lesson left it: a store, a config with a `max_bytes` of 64, and handlers that answer with bare statuses and empty bodies. Give it an error type instead.

  - An enum — call it `AppError` — with a variant for a paste that is not there and a variant for a text over the limit.
  - One `impl IntoResponse for AppError`, answering a JSON object with a single `error` field whose value is yours to word, and the status that goes with the variant: 404 for the missing paste, 413 for the text over the limit.
  - `GET /p/{id}` and `POST /p` return a `Result` whose error side is that enum. The paste that is there, and the text within the limit, answer exactly as they do now.
hints:
  - "`impl IntoResponse for AppError { fn into_response(self) -> Response { … } }`, with a match choosing the status and the words."
  - "`(status, Json(ErrorBody { error })).into_response()` is a status and a JSON body in one."
  - "A handler's failure side: `async fn read(…) -> Result<String, AppError>`, and `ok_or(AppError::NotFound(id))?` on the lookup."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_store 'AppError'
checks:
  - name: a paste that is not there, and a text over the limit
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      json_keys GET /p/9
      json_keys POST /p '{"text":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}'
      stop_bin
    expect: |
      error
      404
      error
      413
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
      req GET /limits
      stop_bin
    expect: |
      201
      the first one
      200
      1 kept
      200
      paste takes 64 bytes
      200
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Json, Router,
      extract::{FromRef, Path, Query, State},
      http::{StatusCode, header},
      response::{IntoResponse, Response},
      routing::get,
  };
  use serde::{Deserialize, Serialize};
  use std::{
      collections::HashMap,
      sync::{Arc, Mutex},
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
          };
          (status, Json(ErrorBody { error })).into_response()
      }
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
  async fn create(State(app): State<AppState>, Json(new): Json<NewPaste>) -> Result<Response, AppError> {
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
          .with_state(state);
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```

```task
id: paste-rejections
title: Axum's refusals, in your shape
goal: |
  Two answers in `~/lab/paste` are still not the service's shape. Put them in it.

  - Wrap the body extractor: a type of your own — `AppJson` will do — that extracts what `Json` extracts and converts its rejection into the service's error type, keeping the status and the words the rejection chose. `POST /p` takes the wrapper instead of `Json`.
  - Add a fallback, so a request for a path with no route is answered with the same JSON object and a 404.

  A good body goes on being kept, and the paste that is there goes on coming back.
hints:
  - "`impl<S, T> FromRequest<S> for AppJson<T> where Json<T>: FromRequest<S, Rejection = JsonRejection>, S: Send + Sync`."
  - "`impl From<JsonRejection> for AppError`, keeping `r.status()` and `r.body_text()`."
  - "`.fallback(nowhere)` before `.with_state(state)`, and the handler may return the error itself."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_store 'AppError'
checks:
  - name: a body that is not JSON, a body of the wrong shape, and a path with no route
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      json_keys POST /p '{"text":}'
      json_keys POST /p '{"note":"hi"}'
      json_keys GET /nowhere-at-all
      stop_bin
    expect: |
      error
      400
      error
      422
      error
      404
    timeout: 300
  - name: a good body is still kept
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
      Json, Router,
      extract::{FromRef, FromRequest, Path, Query, Request, State, rejection::JsonRejection},
      http::{StatusCode, Uri, header},
      response::{IntoResponse, Response},
      routing::get,
  };
  use serde::{Deserialize, Serialize};
  use std::{
      collections::HashMap,
      sync::{Arc, Mutex},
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
          .fallback(nowhere)
          .with_state(state);
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```
