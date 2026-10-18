---
id: state-and-shared-data
title: "State and shared data"
summary: "Handlers so far answered out of nothing. This lesson gives them something to share: a store built once in main, handed to the router with `with_state`, and asked for by any handler that wants it. It covers the shape that works — an `Arc` around a `Mutex` around the data — the error a forgotten `with_state` produces, the one a lock held across an await produces, and the derive that lets a handler ask for one field of the state instead of all of it."
minutes: 50
objectives:
  - "Build a state, hand it to the router with `with_state`, and take it in a handler with the `State` extractor"
  - "Say why the state is `Arc<Mutex<…>>` and what cloning it costs"
  - "Read the error a router that still wants a state produces at `axum::serve`"
  - "Explain why a lock guard may not be held across an await, and write the handler that avoids it"
  - "Choose between the standard library's mutex and tokio's for a handler"
  - "Derive `FromRef` so a handler can ask for one field of the state"
sources:
  - title: "axum, Struct axum::extract::State"
    url: https://docs.rs/axum/0.8.9/axum/extract/struct.State.html
  - title: "axum, Trait axum::extract::FromRef"
    url: https://docs.rs/axum/0.8.9/axum/extract/trait.FromRef.html
  - title: "axum, Struct axum::Router, method with_state"
    url: https://docs.rs/axum/0.8.9/axum/struct.Router.html#method.with_state
  - title: "tokio, Struct tokio::sync::Mutex"
    url: https://docs.rs/tokio/1.53.3/tokio/sync/struct.Mutex.html
  - title: "The Rust Standard Library, Struct std::sync::Mutex"
    url: https://doc.rust-lang.org/std/sync/struct.Mutex.html
resources:
  - title: "tokio, Shared state"
    url: https://tokio.rs/tokio/tutorial/shared-state
    kind: guide
    note: "The same problem from the runtime's side, with the rule for which mutex to reach for."
  - title: "axum, Example: key-value store"
    url: https://github.com/tokio-rs/axum/blob/main/examples/key-value-store/src/main.rs
    kind: reference
    note: "A whole service over one shared map, in a hundred lines."
---

## One store, shared by every handler

Every handler so far answered out of nothing. A path came in, a string went out, and when the request was over there was nothing left behind. A service that keeps anything — texts, sessions, a counter, a pool of database connections — needs somewhere to put it that outlives one request and that every handler can reach.

In axum that somewhere is the router's **state**. You build it once in `main`, hand it to the router with `with_state`, and any handler that wants it asks for it with the `State` extractor. The router then hands each handler a clone of the state for the request it is serving.

That last word decides the shape. Handlers run on tasks the runtime moves between threads, two requests can be in the same handler at the same time, and each one gets its own clone — so the state has to be cloneable, and sendable between threads, and the clones have to point at the same data or keeping anything would be pointless. The shape that satisfies all three is the one from [[concurrency]]: an `Arc` around a `Mutex` around the data. The `Arc` makes the clone a counter bump rather than a copy of the store; the `Mutex` makes writing from two tasks at once legal.

```console runnable
$ cat src/main.rs
//! paste, with somewhere to keep the texts: one store, shared by every handler.
use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    response::IntoResponse,
    routing::{get, post},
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

/// What every handler shares. Cloning it clones the handle, not the store.
#[derive(Clone)]
struct AppState {
    store: Arc<Mutex<Store>>,
}

#[derive(Deserialize)]
struct NewPaste {
    text: String,
}

#[derive(Serialize)]
struct Created {
    id: u32,
}

/// The state comes first: the extractor that reads the body has to be last.
async fn create(State(app): State<AppState>, Json(new): Json<NewPaste>) -> impl IntoResponse {
    let mut store = app.store.lock().unwrap();
    store.next += 1;
    let id = store.next;
    store.texts.insert(id, new.text);
    (StatusCode::CREATED, Json(Created { id }))
}

async fn read(State(app): State<AppState>, Path(id): Path<u32>) -> impl IntoResponse {
    match app.store.lock().unwrap().texts.get(&id) {
        Some(text) => (StatusCode::OK, text.clone()),
        None => (StatusCode::NOT_FOUND, String::new()),
    }
}

async fn count(State(app): State<AppState>) -> String {
    format!("{} kept\n", app.store.lock().unwrap().texts.len())
}

#[tokio::main]
async fn main() {
    let state = AppState { store: Arc::new(Mutex::new(Store::default())) };
    let app = Router::new()
        .route("/p", post(create))
        .route("/p/{id}", get(read))
        .route("/count", get(count))
        .with_state(state);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
$ cargo build 2>&1 | tail -2
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.83s
$ curl -s -H "content-type: application/json" -d "{\"text\":\"the first one\"}" http://127.0.0.1:3000/p
{"id":1}
$ curl -s -H "content-type: application/json" -d "{\"text\":\"and a second\"}" http://127.0.0.1:3000/p
{"id":2}
$ curl -s http://127.0.0.1:3000/p/1
the first one
$ curl -s http://127.0.0.1:3000/p/2
and a second
$ curl -s -i http://127.0.0.1:3000/p/9
HTTP/1.1 404 Not Found
content-type: text/plain; charset=utf-8
content-length: 0
date: Sat, 17 Oct 2026 03:20:38 GMT

$ curl -s http://127.0.0.1:3000/count
2 kept
$ curl -sS --max-time 2 http://127.0.0.1:3000/count
curl: (7) Failed to connect to 127.0.0.1 port 3000 after 0 ms: Could not connect to server
```

Read `main` first, because the rest follows from it. `Store::default` gives an empty map and a next id of zero, `Mutex::new` wraps it so only one task can touch it at a time, `Arc::new` makes it shareable, and `AppState` is the struct that holds the handle. Then `.with_state(state)` hands it to the router, after every route that needs it.

`AppState` derives `Clone`, which is what `with_state` asks of it, and the derive is cheap for the reason above: cloning the struct clones the `Arc` inside it, which bumps a count. Two clones of `AppState` are two handles to one `Store`.

Each handler that wants the state writes one argument for it:

- `State(app): State<AppState>` is the extractor and the destructuring in one. `State` is a tuple struct, so the pattern takes the value straight out of it, the same way `Path(id)` and `Json(new)` did in the lessons before.
- It is an extractor like any other, which means it obeys the same ordering rule: `create` takes the state first and the body last, because the body extractor has to be last. The state comes from the router rather than from the request, so it can sit anywhere before that.

Inside a handler, `app.store.lock()` returns a `Result` holding a guard, and `unwrap` on it is the usual choice in a handler: the error case means another task panicked while holding the lock, and a service whose store may be half-written has nothing useful to say. The guard derefs to the `Store`, so `store.next += 1` and `store.texts.insert(…)` read as if the struct were right there, and the lock is released when the guard is dropped at the end of the block.

The three handlers show the three things a store gets asked:

- `create` takes the lock mutably, hands out the next id, inserts, and answers 201 with that id. One `lock` call covers the whole update, so two requests at once cannot both be given the same id.
- `read` takes the lock, looks the id up, and clones the text out of the map. The clone is what lets the guard be dropped at the end of the statement while the answer travels on; handing out a reference into the map would mean holding the lock until the response was written.
- `count` reads one number out of it.

The last two lines of the session are the point of the whole arrangement. The server is stopped, and the next request cannot connect — the store lived in the process, so it died with it. A `Mutex` makes state safe to share; it does not make it survive a restart. That is what the next module is for.

## What the router's type says

Leave out the `with_state` line and the program stops compiling, but not where you would expect:

```console runnable
$ cargo build 2>&1
   Compiling paste v0.1.0 (/home/learner/lab/paste)
error[E0277]: the trait bound `for<'a> Router<AppState>: tower_service::Service<IncomingStream<'a, tokio::net::TcpListener>>` is not satisfied
   --> src/main.rs:67:27
    |
 67 |     axum::serve(listener, app).await.unwrap();
    |     -----------           ^^^ the trait `for<'a> tower_service::Service<IncomingStream<'a, tokio::net::TcpListener>>` is not implemented for `Router<AppState>`
    |     |
    |     required by a bound introduced by this call
    |
help: `Router` implements trait `tower_service::Service<Request>`
…
```

The error is at `axum::serve`, which is the last line that touches the router, and it is about a trait called `Service`. The reason is in the type `Router<AppState>`. A router carries the type of the state it still wants: `Router::new()` starts out generic, every route that takes a `State<AppState>` handler pins that parameter to `AppState`, and `with_state` is what consumes the value and gives back a `Router<()>` — a router that wants nothing more.

Only that last kind can serve requests. `axum::serve` asks for something that implements `Service`, and the implementation exists for `Router<()>`, not for a router that is still waiting for its state. So a forgotten `with_state` never shows up as a missing value at the point you forgot it; it shows up one line later, as a router whose type still has a hole in it.

Two things follow. The first is to read a `Service` error at `serve` as a state error. The second is where the call goes: `with_state` has to come after the routes that need the state, because it is what fills that hole in.

## A lock is not for holding across an await

Here is the handler that every service writes once. It locks the store, waits for something else — another service, a disk, a timer — and uses the store afterwards:

```console runnable
$ cargo build 2>&1
   Compiling paste v0.1.0 (/home/learner/lab/paste)
error[E0277]: the trait bound `fn(State<AppState>) -> impl Future<Output = String> {slow}: Handler<_, _>` is not satisfied
   --> src/main.rs:65:29
    |
 65 |         .route("/slow", get(slow))
    |                         --- ^^^^ the trait `Handler<_, _>` is not implemented for fn item `fn(State<AppState>) -> impl Future<Output = String> {slow}`
    |                         |
    |                         required by a bound introduced by this call
    |
    = note: Consider using `#[axum::debug_handler]` to improve the error message
note: required by a bound in `axum::routing::get`
…
  --> src/main.rs:72:1
   |
72 | #[axum::debug_handler]
   | ^^^^^^^^^^^^^^^^^^^^^^ future returned by `slow` is not `Send`
   |
   = help: within `impl Future<Output = String>`, the trait `Send` is not implemented for `std::sync::MutexGuard<'_, Store>`
note: future is not `Send` as this value is used across an await
  --> src/main.rs:75:61
   |
74 |     let store = app.store.lock().unwrap();
   |         ----- has type `std::sync::MutexGuard<'_, Store>` which is not `Send`
75 |     tokio::time::sleep(std::time::Duration::from_millis(1)).await;
   |                                                             ^^^^^ await occurs here, with `store` maybe used later
note: required by a bound in `__axum_macros_check_slow_future::check`
  --> src/main.rs:72:1
   |
72 | #[axum::debug_handler]
   | ^^^^^^^^^^^^^^^^^^^^^^ required by this bound in `check`
   = note: this error originates in the attribute macro `axum::debug_handler` (in Nightly builds, run with -Z macro-backtrace for more info)

For more information about this error, try `rustc --explain E0277`.
error: could not compile `paste` (bin "paste") due to 2 previous errors
```

Two errors for one mistake. The first says the function is not a `Handler`, and ends with a note suggesting the attribute from the lesson before. The second is that attribute's answer, and it is the one that explains anything: the future returned by the handler is not `Send`, because the guard — `std::sync::MutexGuard` — is not `Send`, and the guard is alive across the await.

The rule behind it is the runtime's. A multi-threaded runtime may move a task to another thread every time it is suspended, which is exactly what an await point is, so a future it is given must be `Send`: everything alive across an await has to be safe to move between threads. A `MutexGuard` from the standard library is deliberately not, because some platforms require a lock to be released by the thread that took it. A future holding one is therefore not `Send` either, and a handler that is not `Send` is not a `Handler`.

The error is also a good demonstration of why the attribute from the lesson before is worth the one line it costs. Without it, the diagnosis is a trait bound on a function item. With it, the compiler names the value, its type, and the await it is alive across.

## Take what you need, then let go

The fix is not a different lock. It is to stop holding this one:

```console runnable
$ sed -n "/async fn slow/,/^}/p" src/main.rs
async fn slow(State(app): State<AppState>) -> String {
    let kept = app.store.lock().unwrap().texts.len();
    tokio::time::sleep(std::time::Duration::from_millis(1)).await;
    format!("{kept} kept\n")
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.60s
```

The guard in the first line is a temporary. It is created, the length is read out of it, and it is dropped at the end of that statement — before the await on the next line. Nothing that is not `Send` is alive when the task suspends, so the future is `Send` and the handler compiles.

That is the shape to reach for: lock, take or change what you need, let the guard go, then do the slow thing. When a block makes the lifetime awkward, `drop(store)` before the await says the same thing out loud, and a plain block around the locked part does it by scope.

There is a lock made for being held across an await, `tokio::sync::Mutex`, and the tokio documentation is blunt about when to use it: when you really must hold it across an await, and not otherwise. It is slower than the standard library's, because taking it is an await of its own, and the pattern above avoids needing it nearly every time. The place it earns its keep is a resource that is itself awaited while held — a single connection being written to, say — not a map you read a number out of.

```quiz
id: why-arc-mutex
question: "What does cloning an `AppState` holding an `Arc<Mutex<Store>>` cost?"
options:
  - text: "A bump of the reference count: both clones are handles to the one store"
    correct: true
  - text: "A copy of the whole store, so each request gets its own"
    correct: false
  - text: "Nothing at all: the state is passed by reference"
    correct: false
  - text: "A lock: the clone waits for whatever else holds it"
    correct: false
explain: "An `Arc` clone is an atomic increment of a count. That is the whole reason the state is built this way: axum hands every handler a clone, and every clone has to reach the same data."
```

```quiz
id: router-type
question: "A program builds routes that take `State<AppState>`, forgets `with_state`, and calls `axum::serve`. Where does it fail, and why?"
options:
  - text: "At `serve`, because `Router<AppState>` has no `Service` implementation: only a router whose state is supplied does"
    correct: true
  - text: "At the first `route` call, because a handler taking state needs the state to exist first"
    correct: false
  - text: "At run time, on the first request that reaches a handler taking state"
    correct: false
  - text: "It does not fail: a missing state is filled in with its `Default`"
    correct: false
explain: "The state a router still wants is part of its type. `with_state` turns a `Router<AppState>` into a `Router<()>`, and only that can be served."
```

```quiz
id: guard-across-await
question: "Why does a handler that holds a `std::sync::MutexGuard` across an await fail to compile?"
options:
  - text: "The guard is not `Send`, so the future that holds it is not `Send`, and a handler's future must be"
    correct: true
  - text: "The guard is not `Clone`, and axum clones the handler's future"
    correct: false
  - text: "Awaiting while a lock is held is a deadlock, and the compiler detects it"
    correct: false
  - text: "`std::sync::Mutex` cannot be used in an async program at all"
    correct: false
explain: "A multi-threaded runtime may move a suspended task to another thread, so everything alive across an await has to be safe to move between threads. The standard library's guard is not. Dropping it before the await fixes it; `tokio::sync::Mutex` is for the rare case where it cannot be dropped."
```

```quiz
id: cloning-the-state
question: "`AppState` derives `Clone` and holds one `Arc<Mutex<Store>>`. What does the router's clone, handed to every handler, cost?"
options:
  - text: "A bump of the `Arc`'s count: the clone is another handle to the same store, not another store"
    correct: true
  - text: "A copy of the map, which is why the state is kept small"
    correct: false
  - text: "A lock on the mutex, taken for as long as the handler runs"
    correct: false
  - text: "Nothing at all: the handler is given a reference to the state"
    correct: false
explain: "The derive is cheap exactly because the sharing is in the `Arc`. Two clones of the state are two handles to one store, and that is what makes the store shared."
```

```quiz
id: state-dies-with-process
question: "The service keeps every paste in its `Arc<Mutex<HashMap<…>>>`. The process is stopped and started again. What does a request for an id kept a minute ago get?"
options:
  - text: "A 404: the store lived in the process, so it died with it — a mutex makes state safe to share, not durable"
    correct: true
  - text: "The text, because the `Arc` keeps the map alive between runs"
    correct: false
  - text: "A 500, because the state was not rebuilt"
    correct: false
  - text: "The text, as long as the port is the same"
    correct: false
explain: "Shared and saved are different problems. This module shares; the databases module is where the second one gets an answer."
```

```quiz
id: from-ref-field
question: "The state derives `FromRef` and a handler takes `State<Config>` rather than `State<AppState>`. What has that bought, and what does it ask of `Config`?"
options:
  - text: "The handler cannot reach the store even by accident, and its signature says what it depends on — and `Config` has to be `Clone`, because the handler gets a clone of the field"
    correct: true
  - text: "A faster extraction, because less of the state is copied"
    correct: false
  - text: "A handler that can be called without any state at all"
    correct: false
  - text: "Nothing but shorter code: `State<AppState>` can reach `Config` anyway"
    correct: false
explain: "`FromRef` generates, per field, the conversion that lets that field be extracted from the whole state. What it buys is the size of what a handler can touch, and a test that builds only the field it needs."
```

## One field, not the whole state

A service's state grows. The store is in there, then the settings, then a client for some other service, and soon every handler takes a `State<AppState>` and helps itself to all of it. The `FromRef` derive is how a handler asks for one field instead:

```console runnable
$ sed -n "/^use axum/,/^}/p" src/main.rs
use axum::{
    Json, Router,
    extract::{FromRef, Path, State},
    http::StatusCode,
    response::IntoResponse,
    routing::{get, post},
};
$ sed -n "/Settings, which no handler/,/^}$/p" src/main.rs
/// Settings, which no handler changes.
#[derive(Clone)]
struct Config {
    name: String,
    max_bytes: usize,
}
$ sed -n "/The state this handler asks for/,/^}$/p" src/main.rs
/// The state this handler asks for is a field of the router's state, not the whole of it.
async fn limits(State(config): State<Config>) -> String {
    format!("{} takes {} bytes\n", config.name, config.max_bytes)
}
$ cargo build 2>&1 | tail -2
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.66s
$ curl -s http://127.0.0.1:3000/limits
paste takes 4096 bytes
$ curl -s http://127.0.0.1:3000/count
0 kept
```

The derive comes from axum's macros feature, the one the lesson before turned on for the debug-handler attribute — a `Cargo.toml` line of `axum = { version = "0.8.9", features = ["macros"] }`. Without it the compiler says it cannot find a derive macro named `FromRef`.

`#[derive(Clone, FromRef)]` on the state generates, for each field, the conversion that lets `State<ThatField>` be extracted from the whole state. So `limits` takes a `State<Config>` and never sees the store, while `count` goes on taking the whole `AppState`. Both come from the one value handed to `with_state`.

The field's type has to be `Clone`, because what the handler gets is a clone of the field. For a `Config` of a few strings and numbers that is fine. For anything bigger — a store, a pool, a client — the field is already an `Arc` of something, and cloning it is the counter bump again.

What this buys is not performance; it is the size of what a handler can touch. A handler that takes `State<Config>` cannot reach the store even by accident, its signature says exactly what it depends on, and a test for it builds a `Config` rather than a whole application.

## Practice

```task
id: paste-store
title: Somewhere to keep the texts
goal: |
  `~/lab/paste` is where the extractors lesson left it: the POST answers with a fixed id, and nothing is kept. Give it a store, and make three routes real:

  - `POST /p` keeps the text under the next id, starting at 1, and answers as it does now — the 201, the `location` header, the JSON body — but with the id it actually used, in both the header and the body.
  - `GET /p/{id}` answers the text that was kept under that id, and a 404 with an empty body when there is none.
  - `GET /count` answers one line: the number of texts kept, a space, and the word `kept`.

  The state is one value, built in `main` and handed to the router.
hints:
  - "`#[derive(Clone)] struct AppState { store: Arc<Mutex<Store>> }`, and `.with_state(state)` after the routes."
  - "A handler takes it as `State(app): State<AppState>` — first, since the body extractor has to be last."
  - "For the 404, a tuple is a response: `(StatusCode::NOT_FOUND, String::new())`."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_state 'with_state'
checks:
  - name: two texts in, both back out, and the count
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      status POST /p '{"text":"the first one"}'
      status POST /p '{"text":"and a second"}'
      req GET /p/1
      req GET /p/2
      req GET /count
      stop_bin
    expect: |
      201
      201
      the first one
      200
      and a second
      200
      2 kept
      200
    timeout: 300
  - name: the location header names the id that was used
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      curl -sS -o /dev/null -D - -X POST -H 'content-type: application/json' -d '{"text":"one"}' http://127.0.0.1:3000/p | grep -i '^location:' | tr -d '\r'
      curl -sS -o /dev/null -D - -X POST -H 'content-type: application/json' -d '{"text":"two"}' http://127.0.0.1:3000/p | grep -i '^location:' | tr -d '\r'
      stop_bin
    expect: |
      location: /p/1
      location: /p/2
    timeout: 300
  - name: an id nobody kept is a 404, and an empty store counts nothing
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET /p/9
      req GET /count
      stop_bin
    expect: |
      404
      0 kept
      200
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Json, Router,
      extract::{Path, Query, State},
      http::{StatusCode, header},
      response::IntoResponse,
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

  /// What every handler shares. Cloning it clones the handle, not the store.
  #[derive(Clone)]
  struct AppState {
      store: Arc<Mutex<Store>>,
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

  /// The text kept under this id, or a 404 with nothing in it.
  async fn one(State(app): State<AppState>, Path(id): Path<u32>) -> impl IntoResponse {
      match app.store.lock().unwrap().texts.get(&id) {
          Some(text) => (StatusCode::OK, text.clone()),
          None => (StatusCode::NOT_FOUND, String::new()),
      }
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
  async fn create(State(app): State<AppState>, Json(new): Json<NewPaste>) -> impl IntoResponse {
      let bytes = new.text.len();
      let id = {
          let mut store = app.store.lock().unwrap();
          store.next += 1;
          let id = store.next;
          store.texts.insert(id, new.text);
          id
      };
      let answer = Created { id, title: new.title.unwrap_or_else(|| "untitled".to_string()), bytes };
      (StatusCode::CREATED, [(header::LOCATION, format!("/p/{id}"))], Json(answer))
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
      let state = AppState { store: Arc::new(Mutex::new(Store::default())) };
      let app = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p", get(list).post(create))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair))
          .route("/count", get(count))
          .with_state(state);
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```

```task
id: paste-limits
title: A setting, and the handler that asks for it
goal: |
  Add settings to the state of `~/lab/paste`, as a second field beside the store:

  - a `Config` with a `name` of `paste` and a `max_bytes` of 64,
  - derived so that a handler can ask for the config alone,
  - a `GET /limits` whose only argument is the config, answering one line: the name, a space, the word `takes`, a space, the number, a space, and the word `bytes`,
  - and a `POST /p` that refuses a text of more than `max_bytes` bytes with a 413 and an empty body, keeping nothing.

  A text within the limit goes on being kept exactly as it was.
hints:
  - "`#[derive(Clone, FromRef)]` on the state, and `use axum::extract::FromRef`. The derive needs axum's macros feature, which the setup has turned on."
  - "`async fn limits(State(config): State<Config>)` — the field, not the whole state."
  - "413 is `StatusCode::PAYLOAD_TOO_LARGE`, and `new.text.len()` is the length in bytes."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  axum_macros
checks:
  - name: the limit, a text over it, and a text under it
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET /limits
      status POST /p '{"text":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}'
      status POST /p '{"text":"short"}'
      req GET /count
      stop_bin
    expect: |
      paste takes 64 bytes
      200
      413
      201
      1 kept
      200
    timeout: 300
  - name: a text of exactly the limit is kept
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      status POST /p '{"text":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}'
      req GET /count
      stop_bin
    expect: |
      201
      1 kept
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

  /// The text kept under this id, or a 404 with nothing in it.
  async fn one(State(app): State<AppState>, Path(id): Path<u32>) -> impl IntoResponse {
      match app.store.lock().unwrap().texts.get(&id) {
          Some(text) => (StatusCode::OK, text.clone()),
          None => (StatusCode::NOT_FOUND, String::new()),
      }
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
  async fn create(State(app): State<AppState>, Json(new): Json<NewPaste>) -> Response {
      let bytes = new.text.len();
      if bytes > app.config.max_bytes {
          return (StatusCode::PAYLOAD_TOO_LARGE, String::new()).into_response();
      }
      let id = {
          let mut store = app.store.lock().unwrap();
          store.next += 1;
          let id = store.next;
          store.texts.insert(id, new.text);
          id
      };
      let answer = Created { id, title: new.title.unwrap_or_else(|| "untitled".to_string()), bytes };
      (StatusCode::CREATED, [(header::LOCATION, format!("/p/{id}"))], Json(answer)).into_response()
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
