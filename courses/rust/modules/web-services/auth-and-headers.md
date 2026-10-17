---
id: auth-and-headers
title: "Authentication and headers"
summary: "Who is asking, and what the service is willing to do about it. This lesson reads a header by hand and then with a type that knows its shape, puts a guard in front of the routes that write, hands a handler a caller instead of a header, and finishes with CORS — which is not access control at all, however much its name sounds like it."
minutes: 50
objectives:
  - "Read a header with `HeaderMap`, and say why the value is two layers of maybe"
  - "Use `TypedHeader` and the `headers` crate for a header that has a shape"
  - "Guard a group of routes with `from_fn` and `route_layer`, and leave the rest open"
  - "Answer a refusal with 401 and a `www-authenticate` header"
  - "Write a `FromRequestParts` extractor that turns a token into a caller, or refuses"
  - "Configure `CorsLayer`, and say what CORS does and does not keep anybody out of"
sources:
  - title: "axum-extra, Struct axum_extra::TypedHeader"
    url: https://docs.rs/axum-extra/0.12.6/axum_extra/struct.TypedHeader.html
  - title: "headers, Struct headers::Authorization"
    url: https://docs.rs/headers/0.4.2/headers/struct.Authorization.html
  - title: "headers, Struct headers::authorization::Bearer"
    url: https://docs.rs/headers/0.4.2/headers/authorization/struct.Bearer.html
  - title: "axum, Trait axum::extract::FromRequestParts"
    url: https://docs.rs/axum/0.8.9/axum/extract/trait.FromRequestParts.html
  - title: "axum, Struct axum::Router"
    url: https://docs.rs/axum/0.8.9/axum/struct.Router.html
  - title: "tower-http, Struct tower_http::cors::CorsLayer"
    url: https://docs.rs/tower-http/0.7.1/tower_http/cors/struct.CorsLayer.html
resources:
  - title: "headers, the crate page"
    url: https://docs.rs/headers/0.4.2/headers/index.html
    kind: docs
    note: "A type for each well-known header, with the parsing already written."
  - title: "http, Struct http::header::HeaderMap"
    url: https://docs.rs/http/1.5.0/http/header/struct.HeaderMap.html
    kind: docs
    note: "The map every one of these extractors is reading underneath."
---

## Who is asking

Every route this module has written answers anybody who can reach the port. That is fine for a lab and it is not a service. The information that separates one caller from another is in the request's head, in its headers, and reading them is the whole of this lesson: by hand first, then with types, then as a decision the service makes before a handler runs.

`HeaderMap` is an extractor like any other, and it hands over the request's headers as they arrived. Two things about them shape every line of code that follows.

A header may not be there. `get` answers with an `Option`, and a service that assumes otherwise is one odd client away from a panic.

A header's value is bytes, not text. HTTP allows a value that is not UTF-8 at all, so `to_str` answers with a `Result` and succeeds only when the value is visible ASCII. Together that is two layers of maybe over one header, which is why reading one looks like it does.

```console runnable
$ cat src/main.rs
//! Who is asking, and what they sent with the question.
use axum::{Router, http::HeaderMap, routing::get};

/// A header is bytes: it may be missing, and it may not be text at all.
async fn whoami(headers: HeaderMap) -> String {
    let agent = headers.get("user-agent").and_then(|v| v.to_str().ok()).unwrap_or("none");
    let key = match headers.get("x-api-key") {
        Some(v) => v.to_str().unwrap_or("not text"),
        None => "none",
    };
    format!("agent={agent} key={key}\n")
}

#[tokio::main]
async fn main() {
    let app = Router::new().route("/whoami", get(whoami));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
$ cargo build 2>&1
    Updating crates.io index
     Locking 73 packages to highest Rust 1.99.0 compatible versions
      Adding generic-array v0.14.7 (available: v0.14.9)
…
   Compiling axum-extra v0.12.6
   Compiling auth v0.1.0 (/home/learner/lab/auth)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 9.99s
$ curl -s -A paste-cli http://127.0.0.1:3000/whoami
agent=paste-cli key=none
$ curl -s -A paste-cli -H "x-api-key: labtoken" http://127.0.0.1:3000/whoami
agent=paste-cli key=labtoken
```

Both readings are in that handler. The first chains the maybes: `get` gives an `Option`, `and_then(|v| v.to_str().ok())` turns the inner `Result` into the same `Option`, and `unwrap_or` supplies the word for a header that was absent. The second spells the same thing as a `match`, which has room to tell the two failures apart — a header that was not sent and a header that was sent as something other than text are different facts, and a service that cares can say so.

The name is matched without regard to case: `get("user-agent")` finds a header the client wrote as `User-Agent`, because the name is turned into a `HeaderName` first and those are lowercase. For the well-known names there are constants — `header::USER_AGENT`, `header::AUTHORIZATION` — and they are worth using, since a typo in a constant is a compile error and a typo in a string is a header that is simply never found.

## Headers that know what they are

Half the headers worth reading have a shape inside them. An `Authorization` value is a scheme and then a credential; an `Accept` value is a list with weights; a date header is a date in one of three formats. Writing that parsing by hand, once per service, is how services end up disagreeing about what a header means.

The `headers` crate has a type per well-known header with the parsing already in it, and `axum-extra` re-exports the crate and adds the extractor that uses it. In `Cargo.toml` that is `axum-extra = { version = "0.12.6", features = ["typed-header"] }`, and in the program it is `use axum_extra::{TypedHeader, headers::{Authorization, UserAgent, authorization::Bearer}};`.

```console runnable
$ sed -n "/The same two headers/,/^}$/p" src/main.rs
/// The same two headers, parsed by types that know what they are made of.
async fn typed(TypedHeader(agent): TypedHeader<UserAgent>, TypedHeader(auth): TypedHeader<Authorization<Bearer>>) -> String {
    format!("agent={} token={}\n", agent.as_str(), auth.token())
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.95s
$ curl -s -A paste-cli -H "authorization: Bearer labtoken" http://127.0.0.1:3000/typed
agent=paste-cli token=labtoken
$ curl -s -i -A paste-cli http://127.0.0.1:3000/typed
HTTP/1.1 400 Bad Request
content-type: text/plain; charset=utf-8
content-length: 42
date: Sat, 17 Oct 2026 04:27:00 GMT

Header of type `authorization` was missing
$ curl -s -A paste-cli -H "authorization: labtoken" http://127.0.0.1:3000/typed
invalid HTTP header (authorization)
```

`TypedHeader<UserAgent>` is the whole of the first argument's work, and `agent.as_str()` is the value. `TypedHeader<Authorization<Bearer>>` is the interesting one: the type carries the scheme, so `auth.token()` is the credential with the word Bearer and the space already taken off. There is no place left to get that wrong.

Look at what the refusals say. A missing header is a 400, with a body naming the header that was wanted. A header that is present but not a bearer credential is also a 400, in different words. Neither is a 401, and that is deliberate: a typed header extractor is talking about the shape of the request, not about permission. Nothing in `TypedHeader<Authorization<Bearer>>` knows which tokens this service accepts — it only knows that what arrived was, or was not, a bearer credential.

Deciding that a credential is the wrong one is a different job, and it belongs somewhere else.

## A guard in front of some routes

That somewhere is a middleware, which the module has already met as `middleware::from_fn`. A guard is the smallest useful one: it reads the request, and either calls what is underneath or answers by itself.

```console runnable
$ sed -n "/The one token this service accepts/,/^}$/p" src/main.rs
/// The one token this service accepts. A real one comes from the environment, not from the source.
const TOKEN: &str = "labtoken";

/// Every request through this layer carries the token, or does not get through.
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
            "a bearer token is needed here\n",
        )
            .into_response(),
    }
}
$ sed -n "/let open = Router::new/,/open.merge(closed);/p" src/main.rs
    let open = Router::new().route("/whoami", get(whoami));
    let closed = Router::new()
        .route("/typed", get(typed))
        .route_layer(middleware::from_fn(require_token));
    let app = open.merge(closed);
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.66s
$ curl -s -i -A paste-cli http://127.0.0.1:3000/typed
HTTP/1.1 401 Unauthorized
content-type: text/plain; charset=utf-8
www-authenticate: Bearer
content-length: 30
date: Sat, 17 Oct 2026 04:27:00 GMT

a bearer token is needed here
$ curl -s -A paste-cli -H "authorization: Bearer labtoken" http://127.0.0.1:3000/typed
agent=paste-cli token=labtoken
$ curl -s -A paste-cli http://127.0.0.1:3000/whoami
agent=paste-cli key=none
$ curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3000/nope
404
```

The reading is the same chain as before, with `strip_prefix` taking the scheme off, and then a `match` on the result. `Some(TOKEN)` as a pattern is worth a second look: a `const` may be used in a pattern, where it matches by value, so the arm reads as what it means — the token that arrived is the token we accept — without an `if` and without a comparison written twice.

The refusal is a tuple: a status, an array of header pairs, and a body. A 401 is supposed to say what would have worked, and `www-authenticate` is where it says it; a 401 with no such header is a service telling a client it is unwelcome without telling it why.

Two routers, and `merge`. The open one holds the routes anybody may call. The closed one holds the rest and ends with `route_layer(middleware::from_fn(require_token))`. The difference between `route_layer` and `layer` is the one the module met with the tag middleware, and it matters more here: `route_layer` runs the middleware only for requests that matched a route in that router, so the path with no route at all is still the fallback's 404. A guard that answered 401 for every unknown path would be telling anyone who asked which paths exist, by the shape of its refusals.

Merging is by path and then by method. Two routers that both have `/p` do not collide as long as they define different methods on it: the result is one route with the methods of both, each carrying the layers of the router it came from. That is exactly how a service keeps reading open while writing needs a token, and it is the task below.

A word about the token itself, since the capture has one in the source. A `const` in a program is a lab; a service reads its token from the environment or a secret store at start-up, keeps it out of its logs, and compares it with a constant-time comparison — the `subtle` crate is the usual one — so that the time the comparison takes says nothing about how much of the token matched. And a bearer token is only as private as the connection carrying it: on plain HTTP every hop between the client and the service can read it, which is what TLS is for.

## An extractor that refuses

A guard protects a group of routes and knows nothing about them. The other shape is an extractor: the handler names a type in its argument list, and axum builds it from the request before the handler body runs — or refuses the request on the handler's behalf.

```console runnable
$ sed -n "/Who the token says is asking/,/^}$/p" src/main.rs
/// Who the token says is asking. A handler that takes one cannot run without it.
struct Caller {
    name: String,
}
$ sed -n "/impl<S: Send + Sync> FromRequestParts/,/^}$/p" src/main.rs
impl<S: Send + Sync> FromRequestParts<S> for Caller {
    type Rejection = Response;

    async fn from_request_parts(parts: &mut Parts, _state: &S) -> Result<Self, Self::Rejection> {
        let sent = parts
            .headers
            .get(header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.strip_prefix("Bearer "));
        match sent {
            Some(TOKEN) => Ok(Caller { name: "the operator".to_string() }),
            _ => Err((StatusCode::UNAUTHORIZED, "who are you?\n").into_response()),
        }
    }
}
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.62s
$ curl -s -H "authorization: Bearer labtoken" http://127.0.0.1:3000/mine
the operator has 2 pastes
$ curl -s -i http://127.0.0.1:3000/mine
HTTP/1.1 401 Unauthorized
content-type: text/plain; charset=utf-8
content-length: 13
date: Sat, 17 Oct 2026 04:27:01 GMT

who are you?
```

The trait is `FromRequestParts`. `Parts` is the request with the body taken off — method, uri, version, headers, extensions — which is why an extractor written against it can sit anywhere in the argument list, and why a handler may have several of them. The body extractor is the other trait, `FromRequest`, and there can be only one of those and it goes last, because it consumes what it reads.

`type Rejection = Response` is the smallest thing that works: whatever refuses has to say how, and a ready-made response says it. A service with an error type of its own does better by making that the rejection, so a refusal from an extractor looks like every other error the service sends; the second task does exactly that.

The impl is generic over the state: `impl<S: Send + Sync> FromRequestParts<S> for Caller`. This extractor does not look at the state, so it works with any — the bound is only what axum asks of a state type. An extractor that did need the state would add `AppState: FromRef<S>` and pull it out with `FromRef`, the same trait the module used for a sub-state [[generics-and-traits]].

Note also what is missing: no attribute macro. Older examples write `#[async_trait]` above the impl, because the trait had an async method before the language could express one. It can now, and axum 0.8 does, so the impl is a plain `async fn` in a plain `impl` block.

Guard or extractor is a real choice, not two spellings of one thing. The guard says no for a group of routes at once and cannot hand a handler anything except through the request's extensions. The extractor hands the handler a value, which is usually what the handler actually wanted — but it has to be written into the signature of every handler that wants it, and a handler whose author forgot is a handler with no check at all. Services often use both: the guard for the blanket rule, the extractor for the handlers that need to know who is on the other end.

## CORS is a rule the browser keeps

The last header in this lesson is not about the caller's identity. When a page served from one origin asks a service on another, the browser asks the service first, and only hands the answer to the page if the service said the page could have it. That is CORS, and `tower-http` has a layer for it.

```console runnable
$ sed -n "/let cors = CorsLayer::new/,/layer(cors);/p" src/main.rs
    let cors = CorsLayer::new()
        .allow_origin("https://switchyard.example".parse::<axum::http::HeaderValue>().unwrap())
        .allow_methods([axum::http::Method::GET, axum::http::Method::POST])
        .allow_headers([header::AUTHORIZATION, header::CONTENT_TYPE]);
    let app = open.merge(closed).layer(cors);
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.01s
$ curl -s -i -X OPTIONS -H "origin: https://switchyard.example" -H "access-control-request-method: POST" -H "access-control-request-headers: authorization" http://127.0.0.1:3000/whoami
HTTP/1.1 200 OK
access-control-allow-methods: GET,POST
access-control-allow-headers: authorization,content-type
access-control-allow-origin: https://switchyard.example
allow: GET,HEAD
content-length: 0
date: Sat, 17 Oct 2026 04:27:02 GMT

$ curl -s -i -H "origin: https://switchyard.example" http://127.0.0.1:3000/whoami
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
access-control-allow-origin: https://switchyard.example
content-length: 27
date: Sat, 17 Oct 2026 04:27:02 GMT

agent=curl/8.18.0 key=none
$ curl -s -i -H "origin: https://somewhere.example" http://127.0.0.1:3000/whoami
HTTP/1.1 200 OK
content-type: text/plain; charset=utf-8
access-control-allow-origin: https://switchyard.example
content-length: 27
date: Sat, 17 Oct 2026 04:27:02 GMT

agent=curl/8.18.0 key=none
```

The layer is three lists: which origins, which methods, which request headers. The first request is the preflight — an OPTIONS carrying `access-control-request-method` and `access-control-request-headers`, which the browser sends by itself before the real request. The layer answers it without calling anything underneath, which you can see by sending the same preflight to a path that has no route at all: it gets the same 200. The `allow` header sitting beside the access-control ones is axum's own, listing the methods the route itself takes.

Then the simple request from the allowed origin, which comes back with `access-control-allow-origin` on it, and the page is allowed to read it.

And then the third request, which is the one worth staring at. It comes from `https://somewhere.example`, an origin the layer was never told about, and the service answers it with the same body and the same `access-control-allow-origin: https://switchyard.example` as before. Nothing was refused. Nothing was logged. The answer went out in full.

That is not a bug in `tower-http`; it is what CORS is. The server states which origin it allows, and the browser is the thing that compares that with the origin of the page making the request and refuses to hand over the body when they do not match. A program that is not a browser — curl here, and every script anyone will ever point at your service — ignores the whole mechanism, because there is no page to protect.

So CORS keeps a web page on another site from reading your answers in a visitor's browser, using that visitor's cookies. It keeps nobody out of your service. The thing that keeps people out is the guard two sections up, and no amount of CORS configuration substitutes for it.

## Where this goes in a real service

The token in this lesson is the simplest credential there is, and every heavier one lands in the same two shapes. A session cookie is read from the cookie jar and looked up; a JWT is read from the same authorization header and its signature checked before anything in it is believed; an OAuth access token is checked against the service that issued it, usually with the cached answer of a key set that the client half of the previous lesson fetched. In axum all four are the same sentence: something is read off the request's head and turned into a caller, or into a refusal — as a guard when a group of routes needs the rule, as an extractor when a handler needs the answer.

```quiz
id: typed-header-missing
question: "A handler takes `TypedHeader<Authorization<Bearer>>` and a request arrives with no authorization header. What does the client get?"
options:
  - text: "400, with a body saying the header was missing: the extractor is talking about the request's shape, not about permission"
    correct: true
  - text: "401, with a `www-authenticate` header, because the credential is missing"
    correct: false
  - text: "500, because the extractor panicked"
    correct: false
  - text: "The handler runs with an empty token"
    correct: false
explain: "A typed header extractor can only say whether what arrived parses as that header. A 401 is a decision about who may do what, and it is yours to write — a guard or an extractor of your own."
```

```quiz
id: route-layer-and-404
question: "A guard is added with `route_layer` to a router. A request arrives for a path that router has no route for. Does the guard run?"
options:
  - text: "No: `route_layer` runs only for requests that matched a route, so the path falls through to the fallback's 404"
    correct: true
  - text: "Yes, and it answers 401 before the router looks for a route"
    correct: false
  - text: "Yes, but only if the request carries an authorization header"
    correct: false
  - text: "No, and the request is dropped without an answer"
    correct: false
explain: "That is the reason to prefer `route_layer` for a guard: an unknown path answers 404 to everybody, instead of telling callers which paths exist by refusing them differently."
```

```quiz
id: cors-is-not-a-guard
question: "A service allows one origin with `CorsLayer`. curl sends a request with `origin: https://somewhere.example`. What comes back?"
options:
  - text: "The answer in full, with the configured `access-control-allow-origin` on it: the comparison is the browser's job, and curl is not a browser"
    correct: true
  - text: "403, because the origin is not allowed"
    correct: false
  - text: "200 with an empty body, because the layer stripped it"
    correct: false
  - text: "The answer, but with no access-control headers at all"
    correct: false
explain: "CORS tells a browser which pages may read an answer. It refuses nobody at the service. Access control is a guard or an extractor — something that reads a credential and decides."
```

```quiz
id: header-name-case
question: "A client sends `User-Agent` and the handler asks for it with `get(\"user-agent\")`. Does it find it?"
options:
  - text: "Yes: the name is turned into a `HeaderName` first, and those are lowercase, so the lookup ignores case"
    correct: true
  - text: "No: the map is keyed by the bytes the client sent"
    correct: false
  - text: "Only if the client sent it in lowercase"
    correct: false
  - text: "Only when the well-known constant is used instead of a string"
    correct: false
explain: "The constants — `header::USER_AGENT`, `header::AUTHORIZATION` — are worth using anyway: they cost nothing and a typo in them is a compile error rather than a header that is never found."
```

```quiz
id: bearer-token-value
question: "A handler takes `TypedHeader<Authorization<Bearer>>` and the request carries an authorization header with a bearer credential. What is `auth.token()`?"
options:
  - text: "The credential alone: the type carries the scheme, so the word Bearer and the space after it are already off"
    correct: true
  - text: "The whole header value, scheme included, for the handler to split"
    correct: false
  - text: "An `Option`, because the header may not have been there"
    correct: false
  - text: "A `Result`, because the value may not be valid text"
    correct: false
explain: "Both maybes were answered before the handler ran: a header that is absent or not a bearer credential is refused by the extractor, so what reaches the body is the credential."
```

```quiz
id: merge-by-method
question: "An open router has `GET /p` and a closed one, behind a guard, has `POST /p`. The two are merged. What is at `/p`?"
options:
  - text: "One route taking both methods, each carrying the layers of the router it came from — so reading stays open while writing is guarded"
    correct: true
  - text: "A panic at startup, because both routers define `/p`"
    correct: false
  - text: "Only the closed router's route, because it was merged in second"
    correct: false
  - text: "One route taking both methods, with the guard on both"
    correct: false
explain: "Merging is by path and then by method, and two routers collide only when they define the same method on the same path. That is exactly how a service keeps reading open and puts writing behind a credential."
```

```task
id: paste-writes-need-a-token
title: A token for the routes that write
goal: |
  Keep reading open and put the writing behind a bearer token.

  - A `const TOKEN` holding `labtoken`, and a `from_fn` guard that lets a request through only when its authorization header is `Bearer` and that token.
  - `POST /p` is behind the guard; every `GET` route stays open.
  - A refused write answers 401 with `www-authenticate: Bearer`, and a body in the service's own error shape.
  - A path with no route is still the fallback's 404, with the guard never running for it.
hints:
  - "Two routers and `Router::merge`: paths in both are merged by method, so `GET /p` can stay open while `POST /p` is closed. The closed one needs `routing::post`."
  - "`route_layer(middleware::from_fn(require_token))` on the closed router, so the guard runs only for a route that matched."
  - "`req.headers().get(header::AUTHORIZATION)`, then `.and_then(|v| v.to_str().ok())`, then `.and_then(|v| v.strip_prefix(\"Bearer \"))`."
  - "A `const` works as a pattern: `Some(TOKEN) => next.run(req).await`, with `_` for everything else."
  - "The refusal is a tuple of a status, an array of header pairs and a body: `(StatusCode::UNAUTHORIZED, [(header::WWW_AUTHENTICATE, \"Bearer\")], Json(ErrorBody { .. }))`."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
checks:
  - name: a write with no token is refused
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      status POST /p '{"text":"the first one"}'
      header_of www-authenticate POST /p '{"text":"the first one"}'
      req GET /count
      stop_bin
    expect: |
      401
      Bearer
      0 kept
      200
    timeout: 300
  - name: a write with the token is kept
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      bearer labtoken POST /p '{"text":"the first one"}' | tail -1
      req GET /count
      req GET /p/1
      stop_bin
    expect: |
      201
      1 kept
      200
      the first one
      200
    timeout: 300
  - name: a wrong token is refused, and reading is untouched
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      bearer nope POST /p '{"text":"the first one"}' | tail -1
      req GET /
      status GET /nowhere
      stop_bin
    expect: |
      401
      paste
      200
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

  #[tokio::main]
  async fn main() {
      let state = AppState {
          store: Arc::new(Mutex::new(Store::default())),
          config: Config { name: "paste".to_string(), max_bytes: 64 },
      };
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
          .route("/slow", get(slow));
      let writes = Router::new()
          .route("/p", post(create))
          .route_layer(middleware::from_fn(require_token));
      let app = reads
          .merge(writes)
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

```task
id: paste-caller
title: A caller, not a header
goal: |
  Give the service an extractor that turns the token into who is asking, and a route that uses it.

  - A `Caller` struct with a `name` field, built by `FromRequestParts` from the same bearer token. The name for `labtoken` is `the operator`.
  - Its rejection is the service's own error type, with a new variant that answers 401.
  - `GET /mine` takes a `Caller` and the state, and answers with a line: the caller's name, then `has`, then how many texts are kept, then `kept`.
  - `GET /mine` is not behind the guard from the task before: the extractor is what refuses it.
hints:
  - "`use axum::extract::FromRequestParts;` and `use axum::http::request::Parts;`."
  - "`impl<S: Send + Sync> FromRequestParts<S> for Caller`, with `type Rejection = AppError;` and a plain `async fn from_request_parts` — no attribute macro."
  - "`parts.headers` is the same `HeaderMap` the guard reads, so the chain is the one you already wrote."
  - "Add the variant to `AppError` and give it an arm in `IntoResponse`: `(StatusCode::UNAUTHORIZED, \"who are you?\".to_string())`."
  - "The handler is `async fn mine(caller: Caller, State(app): State<AppState>) -> String` — both come from the parts, so the order is free."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
checks:
  - name: no token, no answer
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      status GET /mine
      req GET /
      stop_bin
    expect: |
      401
      paste
      200
    timeout: 300
  - name: the token says who is asking
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      bearer labtoken GET /mine
      stop_bin
    expect: |
      the operator has 0 kept
      200
    timeout: 300
  - name: the count is the service's own
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      bearer labtoken POST /p '{"text":"the first one"}' | tail -1
      bearer labtoken GET /mine
      req GET /count
      stop_bin
    expect: |
      201
      the operator has 1 kept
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

  #[tokio::main]
  async fn main() {
      let state = AppState {
          store: Arc::new(Mutex::new(Store::default())),
          config: Config { name: "paste".to_string(), max_bytes: 64 },
      };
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
      let app = reads
          .merge(writes)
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
