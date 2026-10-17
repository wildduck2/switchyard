---
id: testing-a-service
title: "Testing a service"
summary: "A service is a value, and a value can be held by a test. This lesson turns the router into something a test can make, drives it with no socket at all, writes the helper that makes the tests readable, keeps two tests from standing on each other, and then does it the other way — a real listener, a real client — so that both kinds of test are in the toolbox and the difference between them is clear."
minutes: 50
objectives:
  - "Move a router into a function so that main and a test can both have one"
  - "Call a handler directly, and say what such a test does not cover"
  - "Drive the whole router with `oneshot`, with no listener and no port"
  - "Read a body out of a response with `axum::body::to_bytes`"
  - "Give each test a state of its own, and say why tests that share one go wrong"
  - "Write a test that serves on a port the system picks and calls it with a client"
sources:
  - title: "tower, Trait tower::ServiceExt"
    url: https://docs.rs/tower/0.5.3/tower/trait.ServiceExt.html
  - title: "axum, Function axum::body::to_bytes"
    url: https://docs.rs/axum/0.8.9/axum/body/fn.to_bytes.html
  - title: "axum, Function axum::serve"
    url: https://docs.rs/axum/0.8.9/axum/fn.serve.html
  - title: "tokio, Attribute Macro tokio::test"
    url: https://docs.rs/tokio/1.53.3/tokio/attr.test.html
  - title: "http, Struct http::request::Builder"
    url: https://docs.rs/http/1.5.0/http/request/struct.Builder.html
  - title: "The Cargo Book, cargo test"
    url: https://doc.rust-lang.org/cargo/commands/cargo-test.html
resources:
  - title: "The Rust Programming Language, Test Organization"
    url: https://doc.rust-lang.org/book/ch11-03-test-organization.html
    kind: guide
    note: "Why a unit test lives beside the code and an integration test cannot see inside a binary."
  - title: "axum, the testing example"
    url: https://github.com/tokio-rs/axum/blob/main/examples/testing/src/main.rs
    kind: reference
    note: "The same two shapes of test, written by the people who wrote the framework."
---

## A service you can hold

A test can only test what it can get hold of. Everything this module has written so far was built inside `main`, between a listener and a `serve` call, where nothing else can reach it — so the first move is not a test at all. It is one function.

```console runnable
$ cat src/main.rs
//! A service written so that a test can hold it: the router comes from a function.
use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    response::{IntoResponse, Response},
    routing::get,
};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
};

#[derive(Default)]
struct Store {
    next: u32,
    texts: HashMap<u32, String>,
}

#[derive(Clone, Default)]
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

async fn create(State(app): State<AppState>, Json(new): Json<NewPaste>) -> Response {
    if new.text.len() > 64 {
        return (StatusCode::PAYLOAD_TOO_LARGE, "too long\n").into_response();
    }
    let mut store = app.store.lock().unwrap();
    store.next += 1;
    let id = store.next;
    store.texts.insert(id, new.text);
    (StatusCode::CREATED, Json(Created { id })).into_response()
}

async fn one(State(app): State<AppState>, Path(id): Path<u32>) -> Response {
    match app.store.lock().unwrap().texts.get(&id) {
        Some(text) => text.clone().into_response(),
        None => (StatusCode::NOT_FOUND, "no such paste\n").into_response(),
    }
}

/// The whole service as a value. main serves it; a test holds it.
fn app(state: AppState) -> Router {
    Router::new().route("/p", get(|| async { "paste\n" }).post(create)).route("/p/{id}", get(one)).with_state(state)
}

#[tokio::main]
async fn main() {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app(AppState::default())).await.unwrap();
}
$ cargo build 2>&1
   Compiling svc v0.1.0 (/home/learner/lab/svc)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.61s
```

`app` takes the state and gives back the whole service as a value. `main` is now three lines: make the state, bind the port, serve. Nothing else changed, and the service runs exactly as before — but now a test can call `app` and have the same router `main` has, routes, layers, state and all.

Where the tests go is decided by the crate, not by taste. This is a binary crate: it has no library target, so nothing outside it can use its types, and a file in `tests/` — which is compiled as a separate crate — would have nothing to import. That is why the tests below live in `src/main.rs` behind `#[cfg(test)]`, which keeps them out of the built program entirely. A service that grows past a few hundred lines usually splits in two: `src/lib.rs` with everything in it, and a `src/main.rs` that calls one function from the library. Then `tests/` works, and so does a second binary, and so does a benchmark.

## Calling a handler

The smallest test calls a handler. A handler is an `async fn` with arguments, and a test can make those arguments by hand.

```console runnable
$ sed -n "/^#.cfg(test)./,/^    }$/p" src/main.rs
#[cfg(test)]
mod tests {
    use super::*;

    /// A handler is an async function: a test can call it with the extractors made by hand.
    #[tokio::test]
    async fn a_text_over_the_limit_is_refused() {
        let state = AppState::default();
        let long = "x".repeat(65);
        let res = create(State(state.clone()), Json(NewPaste { text: long })).await;
        assert_eq!(res.status(), StatusCode::PAYLOAD_TOO_LARGE);
        assert_eq!(state.store.lock().unwrap().texts.len(), 0);
    }
$ cargo test 2>&1
   Compiling svc v0.1.0 (/home/learner/lab/svc)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.54s
     Running unittests src/main.rs (target/debug/deps/svc-78e4b6d790d4711f)

running 1 test
test tests::a_text_over_the_limit_is_refused ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`create(State(state.clone()), Json(NewPaste { text: long }))` is the handler called as a function, with the two extractors built directly rather than taken from a request. The test then looks at the response and at the store, which it still holds a handle to, and finds the text was not kept.

This is cheap and fast and worth having for a handler with real logic in it. Be clear about what it does not touch: no routing, so a handler mounted at the wrong path still passes; no extractor, so a body that would never deserialize still passes; no layer, so a request the timeout or the limit would have refused still passes. It tests the inside of the handler, which is only part of what the service does.

## The router, driven once

The other shape tests the whole thing. A `Router` is a tower service — the trait with one method, taking a request and giving back a future of a response — and `tower::ServiceExt` has `oneshot`, which drives a service through exactly one call.

```console runnable
$ sed -n "/The router, driven once/,/^    }$/p" src/main.rs
    /// The router, driven once, with no socket and no port: a request in, a response out.
    #[tokio::test]
    async fn an_unknown_id_is_a_404() {
        let res = app(AppState::default())
            .oneshot(Request::builder().uri("/p/9").body(Body::empty()).unwrap())
            .await
            .unwrap();
        assert_eq!(res.status(), StatusCode::NOT_FOUND);
        let body = axum::body::to_bytes(res.into_body(), 1024).await.unwrap();
        assert_eq!(&body[..], b"no such paste\n");
    }
$ cargo test 2>&1
   Compiling svc v0.1.0 (/home/learner/lab/svc)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.64s
     Running unittests src/main.rs (target/debug/deps/svc-78e4b6d790d4711f)

running 2 tests
test tests::a_text_over_the_limit_is_refused ... ok
test tests::an_unknown_id_is_a_404 ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`Request::builder()` is the same builder a client would use: a method, a uri, headers, then a body. `Body::empty()` is a body with nothing in it. `oneshot` takes the service by value, calls it once, and gives back the response.

Reading the response's body needs one more step, because a body arrives in pieces and may never end: `axum::body::to_bytes(res.into_body(), 1024)` collects it and refuses to collect more than the limit you give it. The limit is not a formality — the body is whatever came back, and in a test that has gone wrong it could be anything.

There is no listener here, no port, no address, no second process. The request never becomes bytes on a socket. Everything else does run: the router matches the path, the extractors do their work or refuse, the layers wrap the call, the handler runs, and the response comes back through all of it. For almost everything a service does, this is the test to write.

The crate for it is `tower`, with the `util` feature, which is where `ServiceExt` lives: `tower = { version = "0.5.3", features = ["util"] }`.

## A helper, so the tests say what they mean

Three lines of builder and two of body-reading, in every test, buries the one line that matters. A helper fixes that.

```console runnable
$ sed -n "/What every test below wants/,/^    }$/p" src/main.rs
    /// What every test below wants: a request made, a status and a body back.
    async fn call(router: Router, method: &str, uri: &str, body: Option<&str>) -> (StatusCode, String) {
        let req = Request::builder().method(method).uri(uri);
        let req = match body {
            Some(b) => req.header(header::CONTENT_TYPE, "application/json").body(Body::from(b.to_string())),
            None => req.body(Body::empty()),
        };
        let res = router.oneshot(req.unwrap()).await.unwrap();
        let status = res.status();
        let bytes = axum::body::to_bytes(res.into_body(), 64 * 1024).await.unwrap();
        (status, String::from_utf8(bytes.to_vec()).unwrap())
    }
$ sed -n "/Kept, and handed back under the id/,/^    }$/p" src/main.rs
    /// Kept, and handed back under the id the service chose.
    #[tokio::test]
    async fn a_text_is_kept_and_handed_back() {
        let router = app(AppState::default());
        let (status, body) = call(router.clone(), "POST", "/p", Some(r#"{"text":"the first one"}"#)).await;
        assert_eq!(status, StatusCode::CREATED);
        assert_eq!(body, r#"{"id":1}"#);
        let (status, body) = call(router, "GET", "/p/1", None).await;
        assert_eq!(status, StatusCode::OK);
        assert_eq!(body, "the first one");
    }
$ cargo test 2>&1
   Compiling svc v0.1.0 (/home/learner/lab/svc)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.50s
     Running unittests src/main.rs (target/debug/deps/svc-78e4b6d790d4711f)

running 4 tests
test tests::a_body_without_the_field_is_refused ... ok
test tests::a_text_is_kept_and_handed_back ... ok
test tests::a_text_over_the_limit_is_refused ... ok
test tests::an_unknown_id_is_a_404 ... ok

test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`call` takes the router, a method, a uri and an optional body, and gives back a status and a body as a `String`. Each test is then one line per request and one line per thing it asserts. `r#"{"text":"the first one"}"#` is a raw string, which is how a JSON body is written in Rust without escaping every quote in it.

Look at the first test again: it calls `call(router.clone(), ...)` and then `call(router, ...)`. `oneshot` consumes the service, so a test making two requests needs two services — and a cloned `Router` is not a second service in any sense that matters here. The state went in through `with_state`, and this service's state holds its store in an `Arc`, so the clone shares it. That is exactly why the second request can read what the first one kept.

## A store per test

`cargo test` runs tests on several threads at once. Two tests that share a store are two threads writing to the same map, and the ids they get depend on who got there first.

```console runnable
$ awk "/Two tests, each with a store of its own/,0" src/main.rs | head -12
    /// Two tests, each with a store of its own, both expecting to be the first.
    #[tokio::test]
    async fn the_first_id_is_one_here() {
        let (_, body) = call(app(AppState::default()), "POST", "/p", Some(r#"{"text":"a"}"#)).await;
        assert_eq!(body, r#"{"id":1}"#);
    }

    #[tokio::test]
    async fn the_first_id_is_one_here_too() {
        let (_, body) = call(app(AppState::default()), "POST", "/p", Some(r#"{"text":"b"}"#)).await;
        assert_eq!(body, r#"{"id":1}"#);
    }
$ cargo test 2>&1
   Compiling svc v0.1.0 (/home/learner/lab/svc)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.49s
     Running unittests src/main.rs (target/debug/deps/svc-78e4b6d790d4711f)

running 6 tests
test tests::a_body_without_the_field_is_refused ... ok
test tests::a_text_is_kept_and_handed_back ... ok
test tests::a_text_over_the_limit_is_refused ... ok
test tests::an_unknown_id_is_a_404 ... ok
test tests::the_first_id_is_one_here ... ok
test tests::the_first_id_is_one_here_too ... ok

test result: ok. 6 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Both of these tests assert that the first text kept gets id 1, and both pass, because each calls `app(AppState::default())` and gets a service with a store of nothing. Nothing is shared, so nothing can interfere, and the order the tests run in stops mattering.

The habit worth keeping is wider than a store: build the state in the test, from the same function `main` uses, so that a test runs with the settings the service really has. A test that writes its own limit into its own config is testing a service nobody runs.

## Over a socket

The other kind of test starts the real thing.

```console runnable
$ sed -n "/The other kind of test: a real listener/,/^    }$/p" src/main.rs
    /// The other kind of test: a real listener, a real client, a real request over a socket.
    #[tokio::test]
    async fn over_a_socket_with_a_client() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, app(AppState::default())).await.unwrap() });

        let res = reqwest::Client::new().get(format!("http://{addr}/p")).send().await.unwrap();
        assert_eq!(res.status(), 200);
        assert_eq!(res.headers()["content-type"], "text/plain; charset=utf-8");
        assert_eq!(res.text().await.unwrap(), "paste\n");
    }
$ cargo test 2>&1
   Compiling svc v0.1.0 (/home/learner/lab/svc)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 1.26s
     Running unittests src/main.rs (target/debug/deps/svc-78e4b6d790d4711f)

running 7 tests
test tests::a_body_without_the_field_is_refused ... ok
test tests::a_text_is_kept_and_handed_back ... ok
test tests::a_text_over_the_limit_is_refused ... ok
test tests::an_unknown_id_is_a_404 ... ok
test tests::the_first_id_is_one_here ... ok
test tests::the_first_id_is_one_here_too ... ok
test tests::over_a_socket_with_a_client ... ok

test result: ok. 7 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`TcpListener::bind` with port 0 asks the system for a port nobody is using, and `local_addr` says which one it picked — which is what lets several of these tests run at once without agreeing on anything. `tokio::spawn` puts `axum::serve` on a task of its own so the test can carry on and make requests; when the test ends, the runtime is dropped and the task with it.

Then it is an ordinary client making an ordinary request, so this test sees things `oneshot` cannot: that `serve` works, that the response is a well-formed HTTP message, that the content type on it is what a client will actually see. What it costs is time — a port, a task, a real connection, a client to build — and a shape of failure that does not happen in the other kind: a test that hangs because nothing ever answered.

For a test over a socket, a client belongs in `[dev-dependencies]`, so it is compiled for the tests and left out of the service: `reqwest = { version = "0.12.28", default-features = false, features = ["json"] }`.

Most services end up with a handful of these and dozens of the other kind.

## When one fails

Finally, what a failing test looks like, since that is the output you will spend the most time reading.

```console runnable
$ cargo test a_body_without_the_field_is_refused 2>&1
   Compiling svc v0.1.0 (/home/learner/lab/svc)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.75s
     Running unittests src/main.rs (target/debug/deps/svc-78e4b6d790d4711f)

running 1 test
test tests::a_body_without_the_field_is_refused ... FAILED
…

thread 'tests::a_body_without_the_field_is_refused' (74454) panicked at src/main.rs:116:9:
assertion `left == right` failed
  left: 422
 right: 400
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_body_without_the_field_is_refused

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 6 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin svc`
$ cargo test 2>&1 | tail -3

test result: ok. 7 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The name of the test that failed, printed twice: once as it finishes, and once in the list at the end. The panic location, `src/main.rs:116:9`, which is the assertion itself. Then the two values, left as the test found it and right as the test expected it — and getting those two the wrong way round in your head is the usual reason a failure reads backwards. Finally the counts: one failed, six filtered out, because the command named a single test.

The 422 here is axum's own refusal, which a body with the wrong fields gets from the `Json` extractor; the test expected a 400. The code was right and the test was wrong, which is the other thing a red test means.

```quiz
id: what-oneshot-covers
question: "A test drives the router with `oneshot`. Which part of the service does that test not exercise?"
options:
  - text: "The listener: nothing is bound, and no byte goes over a socket"
    correct: true
  - text: "The layers, which only run for a request that arrived over the network"
    correct: false
  - text: "The extractors, which a test has to build by hand"
    correct: false
  - text: "The router's own 404, which needs a real client to reach"
    correct: false
explain: "Routing, extractors, layers, handlers and the fallback all run exactly as they do in the service. What is missing is `serve` and everything under it — the socket, the HTTP framing, the client's view of the answer."
```

```quiz
id: clone-shares-the-state
question: "A test clones the router, keeps a text with the first clone, and then reads it back with the second. Does the read find it?"
options:
  - text: "Yes: the state went in with `with_state`, and this state keeps its store in an `Arc`, so the clone shares it"
    correct: true
  - text: "No: cloning a router copies the state, so the second service starts empty"
    correct: false
  - text: "Yes, but only when the tests run on one thread"
    correct: false
  - text: "No: a cloned router has to be given the state again"
    correct: false
explain: "Cloning is how a test makes a second request at all, since `oneshot` consumes the service. What the clone shares is whatever the state shares — here an `Arc<Mutex<Store>>`. Two tests that each build their own state share nothing."
```

```quiz
id: where-the-tests-live
question: "Why do these tests live in `src/main.rs` rather than in a file under `tests/`?"
options:
  - text: "A binary crate has no library target, so a test crate in `tests/` has nothing to import; splitting into `src/lib.rs` and a thin `src/main.rs` is what makes that possible"
    correct: true
  - text: "Tests under `tests/` cannot be async"
    correct: false
  - text: "Tests under `tests/` are not run by `cargo test`"
    correct: false
  - text: "`#[cfg(test)]` is not allowed in a file under `tests/`"
    correct: false
explain: "Each file in `tests/` is compiled as its own crate and can only use what a library exports. A binary exports nothing, so its tests go beside the code, where `#[cfg(test)]` keeps them out of the built program."
```

```quiz
id: handler-called-directly
question: "A test calls `create(State(state.clone()), Json(NewPaste { … }))` — the handler as a plain function. What does that test not cover?"
options:
  - text: "Routing, the extractors and the layers: a handler mounted at the wrong path, a body that would never deserialize and a guard that would have refused all pass this test"
    correct: true
  - text: "The store, which is only reachable through the router"
    correct: false
  - text: "Nothing: building the extractors by hand is the same as sending a request"
    correct: false
  - text: "The status, because a handler returns a value rather than a response"
    correct: false
explain: "It is cheap, fast and worth having for a handler with real logic in it. The other shape, driving the router, is what covers everything the request passes on the way in."
```

```quiz
id: to-bytes-limit
question: "A test has a response from `oneshot` and wants its body as text. Why is `axum::body::to_bytes(res.into_body(), 1024)` not just a field access?"
options:
  - text: "A body arrives in pieces and may never end, so collecting it is an await with a limit on how much will be collected"
    correct: true
  - text: "Because the body is encrypted until it is collected"
    correct: false
  - text: "Because `oneshot` returns the body separately from the response"
    correct: false
  - text: "Because the limit has to match the body limit layer on the router"
    correct: false
explain: "The number is the test's own ceiling, not the service's. A body that would exceed it fails the collection rather than filling the test process's memory."
```

```quiz
id: port-zero-in-tests
question: "A test over a real socket binds with port 0 and then reads `local_addr`. What does that buy?"
options:
  - text: "A port nobody is using, chosen by the system and read back — which is what lets several of these tests run at once without agreeing on a number"
    correct: true
  - text: "A port that is always free because it is reserved for tests"
    correct: false
  - text: "A listener that accepts on every port"
    correct: false
  - text: "A faster bind, because no port is actually allocated"
    correct: false
explain: "`cargo test` runs tests on several threads at once. A hardcoded port is two tests away from a bind failure, and the pair of calls is the fix."
```

```task
id: paste-tests
title: Tests for the paste service
goal: |
  Give `~/lab/paste` a router a test can hold, and tests that would catch a service that is wrong.

  - A `fn state() -> AppState` that builds the state the service runs with, and a `fn app(state: AppState) -> Router` that builds the whole router — every route, every layer, `with_state` and all. `main` keeps nothing but the listener, the `serve` call and `app(state())`.
  - A `mod tests` behind `#[cfg(test)]`, with `tower::ServiceExt::oneshot`, and a helper that makes a request and gives back the status and the body.
  - Each test builds its own service from `state()`, so no two tests share a store.
  - The tests must fail if any of these were true of the service: a text over the service's limit is kept, every 404 answers 200, or a text that is kept answers 200 instead of 201.
  - `cargo test` passes, and the service still runs and answers as it did.
hints:
  - "`oneshot` comes from `tower::ServiceExt`, and `tower` is already in `Cargo.toml` with the `util` feature. Import it inside `mod tests`."
  - "A request is `Request::builder().method(\"POST\").uri(\"/p\").header(header::CONTENT_TYPE, \"application/json\").body(Body::from(...)).unwrap()`, and a body with nothing in it is `Body::empty()`."
  - "`axum::body::to_bytes(res.into_body(), 64 * 1024)` reads the body; `String::from_utf8(bytes.to_vec()).unwrap()` makes it a `String`."
  - "`oneshot` takes the service by value, so a test making two requests clones the router first. The clone shares the store, which is what makes the second request see the first."
  - "If the writing routes need a token, put the authorization header on every request the helper makes."
  - "A JSON body in Rust is easiest as a raw string: `r#\"{\"text\":\"the first one\"}\"#`."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
checks:
  - name: the service still runs
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET /
      status GET /nowhere
      stop_bin
    expect: |
      paste
      200
      404
    timeout: 300
  - name: the tests pass
    run: |
      cd /home/learner/lab/paste || exit 1
      if out=$(cargo test -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
    timeout: 300
  - name: the tests catch a service that is wrong
    run: |
      cd /home/learner/lab/paste || exit 1
      w=/var/cache/sy-grade/paste-tests
      rm -rf $w && mkdir -p $w/copy
      rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/main.rs $w/main.rs
      t() { CARGO_TARGET_DIR=/home/learner/lab/paste/target cargo test -q >/dev/null 2>&1; }
      t || { echo "the tests fail on the service as it is"; exit 0; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/main.rs > src/main.rs
        if cmp -s src/main.rs $w/main.rs; then echo "this one can't be planted: $bug"; missed=1
        elif t; then echo "the tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      the limit is a hundred times bigger
      s/max_bytes: 64/max_bytes: 6400/
      every 404 is a 200
      s/StatusCode::NOT_FOUND/StatusCode::OK/g
      a text that is kept answers 200, not 201
      s/StatusCode::CREATED/StatusCode::OK/
      BUGS
      cp $w/main.rs src/main.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Extension, Json, Router,
      extract::{FromRef, FromRequest, FromRequestParts, Path, Query, Request, State, rejection::JsonRejection},
      http::{HeaderValue, StatusCode, Uri, header, request::Parts},
      middleware::{self, Next},
      response::{IntoResponse, Response},
      routing::{get, post},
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
      NoToken,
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
              AppError::NoToken => (StatusCode::UNAUTHORIZED, "who are you?".to_string()),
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

  /// Who the token says is asking. A handler that takes one of these cannot run without it.
  struct Caller {
      name: String,
  }

  /// An extractor is a type that knows how to make itself from a request, or refuse it.
  impl<S: Send + Sync> FromRequestParts<S> for Caller {
      type Rejection = AppError;

      async fn from_request_parts(parts: &mut Parts, _state: &S) -> Result<Self, Self::Rejection> {
          let sent = parts
              .headers
              .get(header::AUTHORIZATION)
              .and_then(|v| v.to_str().ok())
              .and_then(|v| v.strip_prefix("Bearer "));
          match sent {
              Some(TOKEN) => Ok(Caller { name: "the operator".to_string() }),
              _ => Err(AppError::NoToken),
          }
      }
  }

  /// The argument list is the whole of this handler's authentication.
  async fn mine(caller: Caller, State(app): State<AppState>) -> String {
      format!("{} has {} kept\n", caller.name, app.store.lock().unwrap().texts.len())
  }

  /// The one token this service accepts. A real one would come from the environment.
  const TOKEN: &str = "labtoken";

  /// A write needs the token; a read does not. The refusal is in the service's own shape.
  async fn require_token(req: Request, next: Next) -> Response {
      let sent = req
          .headers()
          .get(header::AUTHORIZATION)
          .and_then(|v| v.to_str().ok())
          .and_then(|v| v.strip_prefix("Bearer "));
      match sent {
          Some(TOKEN) => next.run(req).await,
          _ => (
              StatusCode::UNAUTHORIZED,
              [(header::WWW_AUTHENTICATE, "Bearer")],
              Json(ErrorBody { error: "a bearer token is needed here".to_string() }),
          )
              .into_response(),
      }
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

  /// The settings the service runs with, in one place, so that a test runs with them too.
  fn state() -> AppState {
      AppState {
          store: Arc::new(Mutex::new(Store::default())),
          config: Config { name: "paste".to_string(), max_bytes: 64 },
      }
  }

  /// The whole service as a value: main serves it, and a test holds it.
  fn app(state: AppState) -> Router {
      let reads = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p", get(list))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair))
          .route("/count", get(count))
          .route("/limits", get(limits))
          .route("/whoami", get(whoami))
          .route("/mine", get(mine))
          .route("/slow", get(slow));
      let writes = Router::new()
          .route("/p", post(create))
          .route_layer(middleware::from_fn(require_token));
      reads
          .merge(writes)
          .fallback(nowhere)
          .layer(middleware::from_fn(tag))
          .layer(RequestBodyLimitLayer::new(1024))
          .layer(TimeoutLayer::new(Duration::from_millis(100)))
          .with_state(state)
  }

  #[tokio::main]
  async fn main() {
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app(state())).await.unwrap();
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use axum::{body::Body, http::Request};
      use tower::ServiceExt;

      /// What every test wants: a request made, a status and a body back. The token
      /// goes on every request, since the writing routes ask for one.
      async fn call(router: Router, method: &str, uri: &str, body: Option<&str>) -> (StatusCode, String) {
          let req = Request::builder()
              .method(method)
              .uri(uri)
              .header(header::AUTHORIZATION, "Bearer labtoken");
          let req = match body {
              Some(b) => req
                  .header(header::CONTENT_TYPE, "application/json")
                  .body(Body::from(b.to_string())),
              None => req.body(Body::empty()),
          };
          let res = router.oneshot(req.unwrap()).await.unwrap();
          let status = res.status();
          let bytes = axum::body::to_bytes(res.into_body(), 64 * 1024).await.unwrap();
          (status, String::from_utf8(bytes.to_vec()).unwrap())
      }

      #[tokio::test]
      async fn a_text_over_the_limit_is_refused_and_not_kept() {
          let long = format!("{{\"text\":\"{}\"}}", "x".repeat(65));
          let router = app(state());
          let (status, body) = call(router.clone(), "POST", "/p", Some(&long)).await;
          assert_eq!(status, StatusCode::PAYLOAD_TOO_LARGE);
          assert!(body.contains("over the limit"), "{body}");
          let (status, body) = call(router, "GET", "/count", None).await;
          assert_eq!(status, StatusCode::OK);
          assert_eq!(body.trim(), "0 kept");
      }

      #[tokio::test]
      async fn an_unknown_id_is_a_404() {
          let (status, body) = call(app(state()), "GET", "/p/9", None).await;
          assert_eq!(status, StatusCode::NOT_FOUND);
          assert!(body.contains("9"), "{body}");
      }

      #[tokio::test]
      async fn a_text_is_kept_and_handed_back() {
          let router = app(state());
          let (status, body) = call(router.clone(), "POST", "/p", Some("{\"text\":\"the first one\"}")).await;
          assert_eq!(status, StatusCode::CREATED);
          assert!(body.contains("\"id\":1"), "{body}");
          let (status, body) = call(router, "GET", "/p/1", None).await;
          assert_eq!(status, StatusCode::OK);
          assert_eq!(body.trim(), "the first one");
      }
  }
  RS
  cargo test
```

```task
id: paste-tests-over-a-socket
title: One test the other way
goal: |
  Add a test that does not hold the router at all, but calls the service the way anything else would.

  - A test that binds `127.0.0.1:0`, asks the listener which port it got, and serves `app(state())` on a task of its own.
  - It calls the service with a `reqwest` client, which is already in `[dev-dependencies]`.
  - It asserts that the root answers 200, with a content type of `text/plain; charset=utf-8`, and `paste` as the body.
  - It asserts that a path with no route answers 404, with a content type of `application/json`, and the service's own error shape in the body.
  - The tests from the task before still pass, and still catch the same wrong service.
hints:
  - "`let listener = tokio::net::TcpListener::bind(\"127.0.0.1:0\").await.unwrap();` then `let addr = listener.local_addr().unwrap();`."
  - "`tokio::spawn(async move { axum::serve(listener, app(state())).await.unwrap() });` — the task is dropped with the runtime when the test ends."
  - "The uri is built with the address: `format!(\"http://{addr}/\")`."
  - "`res.headers()[\"content-type\"]` compares against a string, and `res.text().await.unwrap()` is the body."
  - "Reading the body consumes the response, so look at the status and the headers first."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
  paste_test_deps
checks:
  - name: the tests pass
    run: |
      cd /home/learner/lab/paste || exit 1
      if out=$(cargo test -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
    timeout: 300
  - name: one of them goes over a socket
    run: |
      cd /home/learner/lab/paste || exit 1
      s=$(sed -n '/^#\[cfg(test)\]/,$p' src/main.rs)
      printf '%s\n' "$s" | grep -q '127.0.0.1:0' || echo "no test binds 127.0.0.1:0"
      printf '%s\n' "$s" | grep -q 'local_addr' || echo "no test asks which port it got"
      printf '%s\n' "$s" | grep -q 'reqwest::' || echo "no test uses a reqwest client"
      printf '%s\n' "$s" | grep -q 'axum::serve' || echo "no test serves the router"
      echo done
    expect: done
    timeout: 300
  - name: the tests catch a service that is wrong
    run: |
      cd /home/learner/lab/paste || exit 1
      w=/var/cache/sy-grade/paste-socket
      rm -rf $w && mkdir -p $w/copy
      rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp src/main.rs $w/main.rs
      t() { CARGO_TARGET_DIR=/home/learner/lab/paste/target cargo test -q >/dev/null 2>&1; }
      t || { echo "the tests fail on the service as it is"; exit 0; }
      missed=0
      while read -r bug && read -r edit; do
        sed "1,/^#\[cfg(test)\]/{$edit}" $w/main.rs > src/main.rs
        if cmp -s src/main.rs $w/main.rs; then echo "this one can't be planted: $bug"; missed=1
        elif t; then echo "the tests pass when $bug"; missed=1; fi
      done <<'BUGS'
      the limit is a hundred times bigger
      s/max_bytes: 64/max_bytes: 6400/
      every 404 is a 200
      s/StatusCode::NOT_FOUND/StatusCode::OK/g
      a text that is kept answers 200, not 201
      s/StatusCode::CREATED/StatusCode::OK/
      BUGS
      cp $w/main.rs src/main.rs
      [ $missed = 0 ] && echo ok
    expect: ok
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Extension, Json, Router,
      extract::{FromRef, FromRequest, FromRequestParts, Path, Query, Request, State, rejection::JsonRejection},
      http::{HeaderValue, StatusCode, Uri, header, request::Parts},
      middleware::{self, Next},
      response::{IntoResponse, Response},
      routing::{get, post},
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
      NoToken,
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
              AppError::NoToken => (StatusCode::UNAUTHORIZED, "who are you?".to_string()),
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

  /// Who the token says is asking. A handler that takes one of these cannot run without it.
  struct Caller {
      name: String,
  }

  /// An extractor is a type that knows how to make itself from a request, or refuse it.
  impl<S: Send + Sync> FromRequestParts<S> for Caller {
      type Rejection = AppError;

      async fn from_request_parts(parts: &mut Parts, _state: &S) -> Result<Self, Self::Rejection> {
          let sent = parts
              .headers
              .get(header::AUTHORIZATION)
              .and_then(|v| v.to_str().ok())
              .and_then(|v| v.strip_prefix("Bearer "));
          match sent {
              Some(TOKEN) => Ok(Caller { name: "the operator".to_string() }),
              _ => Err(AppError::NoToken),
          }
      }
  }

  /// The argument list is the whole of this handler's authentication.
  async fn mine(caller: Caller, State(app): State<AppState>) -> String {
      format!("{} has {} kept\n", caller.name, app.store.lock().unwrap().texts.len())
  }

  /// The one token this service accepts. A real one would come from the environment.
  const TOKEN: &str = "labtoken";

  /// A write needs the token; a read does not. The refusal is in the service's own shape.
  async fn require_token(req: Request, next: Next) -> Response {
      let sent = req
          .headers()
          .get(header::AUTHORIZATION)
          .and_then(|v| v.to_str().ok())
          .and_then(|v| v.strip_prefix("Bearer "));
      match sent {
          Some(TOKEN) => next.run(req).await,
          _ => (
              StatusCode::UNAUTHORIZED,
              [(header::WWW_AUTHENTICATE, "Bearer")],
              Json(ErrorBody { error: "a bearer token is needed here".to_string() }),
          )
              .into_response(),
      }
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

  /// The settings the service runs with, in one place, so that a test runs with them too.
  fn state() -> AppState {
      AppState {
          store: Arc::new(Mutex::new(Store::default())),
          config: Config { name: "paste".to_string(), max_bytes: 64 },
      }
  }

  /// The whole service as a value: main serves it, and a test holds it.
  fn app(state: AppState) -> Router {
      let reads = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p", get(list))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair))
          .route("/count", get(count))
          .route("/limits", get(limits))
          .route("/whoami", get(whoami))
          .route("/mine", get(mine))
          .route("/slow", get(slow));
      let writes = Router::new()
          .route("/p", post(create))
          .route_layer(middleware::from_fn(require_token));
      reads
          .merge(writes)
          .fallback(nowhere)
          .layer(middleware::from_fn(tag))
          .layer(RequestBodyLimitLayer::new(1024))
          .layer(TimeoutLayer::new(Duration::from_millis(100)))
          .with_state(state)
  }

  #[tokio::main]
  async fn main() {
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app(state())).await.unwrap();
  }

  #[cfg(test)]
  mod tests {
      use super::*;
      use axum::{body::Body, http::Request};
      use tower::ServiceExt;

      /// What every test wants: a request made, a status and a body back. The token
      /// goes on every request, since the writing routes ask for one.
      async fn call(router: Router, method: &str, uri: &str, body: Option<&str>) -> (StatusCode, String) {
          let req = Request::builder()
              .method(method)
              .uri(uri)
              .header(header::AUTHORIZATION, "Bearer labtoken");
          let req = match body {
              Some(b) => req
                  .header(header::CONTENT_TYPE, "application/json")
                  .body(Body::from(b.to_string())),
              None => req.body(Body::empty()),
          };
          let res = router.oneshot(req.unwrap()).await.unwrap();
          let status = res.status();
          let bytes = axum::body::to_bytes(res.into_body(), 64 * 1024).await.unwrap();
          (status, String::from_utf8(bytes.to_vec()).unwrap())
      }

      /// The other kind of test: a real listener on a port the system picks, and a real client.
      #[tokio::test]
      async fn over_a_socket_with_a_client() {
          let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
          let addr = listener.local_addr().unwrap();
          tokio::spawn(async move { axum::serve(listener, app(state())).await.unwrap() });

          let client = reqwest::Client::new();
          let res = client.get(format!("http://{addr}/")).send().await.unwrap();
          assert_eq!(res.status(), 200);
          assert_eq!(res.headers()["content-type"], "text/plain; charset=utf-8");
          assert_eq!(res.text().await.unwrap().trim(), "paste");

          let res = client.get(format!("http://{addr}/nowhere")).send().await.unwrap();
          assert_eq!(res.status(), 404);
          assert_eq!(res.headers()["content-type"], "application/json");
          assert!(res.text().await.unwrap().contains("nothing at /nowhere"));
      }

      #[tokio::test]
      async fn a_text_over_the_limit_is_refused_and_not_kept() {
          let long = format!("{{\"text\":\"{}\"}}", "x".repeat(65));
          let router = app(state());
          let (status, body) = call(router.clone(), "POST", "/p", Some(&long)).await;
          assert_eq!(status, StatusCode::PAYLOAD_TOO_LARGE);
          assert!(body.contains("over the limit"), "{body}");
          let (status, body) = call(router, "GET", "/count", None).await;
          assert_eq!(status, StatusCode::OK);
          assert_eq!(body.trim(), "0 kept");
      }

      #[tokio::test]
      async fn an_unknown_id_is_a_404() {
          let (status, body) = call(app(state()), "GET", "/p/9", None).await;
          assert_eq!(status, StatusCode::NOT_FOUND);
          assert!(body.contains("9"), "{body}");
      }

      #[tokio::test]
      async fn a_text_is_kept_and_handed_back() {
          let router = app(state());
          let (status, body) = call(router.clone(), "POST", "/p", Some("{\"text\":\"the first one\"}")).await;
          assert_eq!(status, StatusCode::CREATED);
          assert!(body.contains("\"id\":1"), "{body}");
          let (status, body) = call(router, "GET", "/p/1", None).await;
          assert_eq!(status, StatusCode::OK);
          assert_eq!(body.trim(), "the first one");
      }
  }
  RS
  cargo test
```
