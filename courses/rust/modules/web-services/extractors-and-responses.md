---
id: extractors-and-responses
title: "Extractors and responses"
summary: "A handler's arguments are extractors and its return type is a response, and this lesson works through both. On the way in: a JSON body, a query string, the headers, and the four different refusals a body extractor can produce before a handler runs. On the way out: a status, a header and a body in a tuple, a redirect, and the `impl IntoResponse` return type. It ends with the rule every axum program meets once — the body extractor has to be the last argument — and the attribute that says so in words."
minutes: 50
objectives:
  - "Take a JSON body with the `Json` extractor, and a query string with `Query`"
  - "Tell apart the 415, 400 and 422 a JSON body can be refused with, and say which part refused it"
  - "Make optional input optional, with `Option` and with serde's `default`"
  - "Read request headers with `HeaderMap`, and answer with a status, a header and a body in a tuple"
  - "Return `impl IntoResponse` and `Redirect`, and know what each sets"
  - "Explain why a body extractor has to come last, and turn on the attribute that reports it plainly"
sources:
  - title: "axum, Module axum::extract"
    url: https://docs.rs/axum/0.8.9/axum/extract/index.html
  - title: "axum, Struct axum::Json"
    url: https://docs.rs/axum/0.8.9/axum/struct.Json.html
  - title: "axum, Struct axum::extract::Query"
    url: https://docs.rs/axum/0.8.9/axum/extract/struct.Query.html
  - title: "axum, Trait axum::extract::FromRequestParts"
    url: https://docs.rs/axum/0.8.9/axum/extract/trait.FromRequestParts.html
  - title: "axum, Module axum::response"
    url: https://docs.rs/axum/0.8.9/axum/response/index.html
  - title: "axum, Attribute Macro axum::debug_handler"
    url: https://docs.rs/axum/0.8.9/axum/attr.debug_handler.html
resources:
  - title: "serde, Field attributes"
    url: https://serde.rs/field-attrs.html
    kind: reference
    note: "default, rename, skip and the rest, which decide what a missing field means."
  - title: "http, Struct http::HeaderMap"
    url: https://docs.rs/http/1.3.1/http/header/struct.HeaderMap.html
    kind: reference
    note: "The header map axum hands a handler, shared with hyper and reqwest."
---

## A body, as a type

The last lesson took input out of the path. Everything else a request carries — its body, its query string, its headers — comes the same way: one argument per piece, each a type that knows how to find itself.

The one most services start with is `Json`, which is both an extractor and a response. As an argument it reads the body and deserialises it; as a return value it serialises and sets the content type.

```console runnable
$ cat src/main.rs
//! paste, with a route that takes a body: the id of a new text comes back in its answer.
use axum::{Json, Router, http::StatusCode, routing::post};
use serde::{Deserialize, Serialize};

/// What a client sends. A missing `title` is allowed; a missing `text` is not.
#[derive(Deserialize)]
struct NewPaste {
    text: String,
    title: Option<String>,
}

/// What the service answers with.
#[derive(Serialize)]
struct Created {
    id: u32,
    title: String,
    bytes: usize,
}

async fn create(Json(new): Json<NewPaste>) -> (StatusCode, Json<Created>) {
    let answer = Created {
        id: 1,
        title: new.title.unwrap_or_else(|| "untitled".to_string()),
        bytes: new.text.len(),
    };
    (StatusCode::CREATED, Json(answer))
}

#[tokio::main]
async fn main() {
    let app = Router::new().route("/p", post(create));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
$ cargo build 2>&1 | tail -2
   Compiling paste v0.1.0 (/home/learner/lab/paste)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.59s
$ curl -s -i -H "content-type: application/json" -d "{\"text\":\"hello\",\"title\":\"a note\"}" http://127.0.0.1:3000/p
HTTP/1.1 201 Created
content-type: application/json
content-length: 35
date: Sat, 17 Oct 2026 02:58:40 GMT

{"id":1,"title":"a note","bytes":5}
$ curl -s -i -H "content-type: application/json" -d "{\"text\":\"hello\"}" http://127.0.0.1:3000/p
HTTP/1.1 201 Created
content-type: application/json
content-length: 37
date: Sat, 17 Oct 2026 02:58:40 GMT

{"id":1,"title":"untitled","bytes":5}
```

Two types, in opposite directions. `NewPaste` derives `Deserialize` because it is read from the request; `Created` derives `Serialize` because it is written into the response. `Option<String>` on `title` is what makes a field optional to serde: present, and it is `Some`; absent, and it is `None`, with no error. `text` has no `Option`, so a body without it is not a `NewPaste` at all.

The handler returns a tuple of a status and a `Json`, which is the 201 from the last lesson with a JSON body instead of a string.

## Four ways to refuse a body

Nothing in the handler validates anything, and the service still answers four different ways to four different bad requests:

```console runnable
$ curl -s -i -d "{\"text\":\"hello\"}" http://127.0.0.1:3000/p
HTTP/1.1 415 Unsupported Media Type
content-type: text/plain; charset=utf-8
content-length: 54
date: Sat, 17 Oct 2026 02:58:40 GMT

Expected request with `Content-Type: application/json`
$ curl -s -i -H "content-type: application/json" -d "{\"text\":" http://127.0.0.1:3000/p
HTTP/1.1 400 Bad Request
content-type: text/plain; charset=utf-8
content-length: 92
date: Sat, 17 Oct 2026 02:58:40 GMT

Failed to parse the request body as JSON: text: EOF while parsing a value at line 1 column 8
$ curl -s -i -H "content-type: application/json" -d "{\"title\":\"a note\"}" http://127.0.0.1:3000/p
HTTP/1.1 422 Unprocessable Entity
content-type: text/plain; charset=utf-8
content-length: 98
date: Sat, 17 Oct 2026 02:58:40 GMT

Failed to deserialize the JSON body into the target type: missing field `text` at line 1 column 18
$ curl -s -i -H "content-type: application/json" -d "{\"text\":7}" http://127.0.0.1:3000/p
HTTP/1.1 422 Unprocessable Entity
content-type: text/plain; charset=utf-8
content-length: 127
date: Sat, 17 Oct 2026 02:58:40 GMT

Failed to deserialize the JSON body into the target type: text: invalid type: integer `7`, expected a string at line 1 column 9
```

- **415 Unsupported Media Type**: no `content-type: application/json`. `Json` checks the header before it reads a byte, so a client that sends JSON without saying so is refused by the extractor.
- **400 Bad Request**: the content type was right and the bytes are not JSON. The message names the column where the parse gave up.
- **422 Unprocessable Entity**: valid JSON, but not this type — a field the type requires is missing. The distinction is worth keeping: 400 means the client's JSON is broken, 422 means it is fine JSON and the wrong shape.
- **422** again for a field of the wrong type, with serde naming the field, what it found and what it wanted.

All four are the extractor's answers, not the handler's. The handler has one job, and `NewPaste` arrives already correct.

## The query string

`Query<T>` is the same idea for everything after the question mark. It deserialises from the pairs, so the type decides what is required:

```console runnable
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.58s
$ curl -s "http://127.0.0.1:3000/p?limit=2&tag=rust"
List { limit: Some(2), tag: "rust" }
$ curl -s http://127.0.0.1:3000/p
List { limit: None, tag: "" }
$ curl -s -i "http://127.0.0.1:3000/p?limit=many"
HTTP/1.1 400 Bad Request
content-type: text/plain; charset=utf-8
content-length: 72
date: Sat, 17 Oct 2026 02:58:41 GMT

Failed to deserialize query string: limit: invalid digit found in string
```

- `Option<u32>` is optional, as in a body.
- A `String` with serde's `default` is optional too, and missing means the type's default, which for a `String` is empty. Without the attribute, a missing `tag` would be a refusal.
- A `limit` that is not a number is a 400, named in the message. There is no 422 here: a query string is not a document that can be well-formed and wrong, so every failure is the same kind.

A query parameter that the type does not mention is ignored, which is what makes adding one to a client safe.

## The body extractor has to be last

Extractors come in two kinds. Most of them read the parts of a request — the method, the path, the headers — and any number of those can be arguments, in any order. One of them consumes the body, and the body can only be read once, so it has to be the last argument. Put it anywhere else and the function stops being a handler:

```console runnable
$ cargo build 2>&1 | head -13
   Compiling paste v0.1.0 (/home/learner/lab/paste)
error[E0277]: the trait bound `fn(Json<NewPaste>, Path<u32>) -> _ {replace}: Handler<_, _>` is not satisfied
   --> src/main.rs:16:51
    |
 16 |     let app = Router::new().route("/p/{id}", post(replace));
    |                                              ---- ^^^^^^^ unsatisfied trait bound
    |                                              |
    |                                              required by a bound introduced by this call
    |
    = help: the trait `Handler<_, _>` is not implemented for fn item `fn(Json<NewPaste>, axum::extract::Path<u32>) -> impl Future<Output = String> {replace}`
    = note: Consider using `#[axum::debug_handler]` to improve the error message
note: required by a bound in `post`
…
```

That is the same trait-bound error as the last lesson's, and it does not say which argument is wrong. This is the case the attribute in the note exists for. It lives behind a feature:

```console runnable
$ grep ^axum Cargo.toml
axum = { version = "0.8.9", features = ["macros"] }
$ cargo build 2>&1 | head -16
    Updating crates.io index
     Locking 2 packages to highest Rust 1.99.0 compatible versions
      Adding axum-macros v0.5.1
      Adding syn v2.0.119
 Downloading crates ...
  Downloaded axum-macros v0.5.1
   Compiling syn v2.0.119
   Compiling axum-macros v0.5.1
   Compiling axum v0.8.9
   Compiling paste v0.1.0 (/home/learner/lab/paste)
error: `Json<_>` consumes the request body and thus must be the last argument to the handler function
  --> src/main.rs:11:29
   |
11 | async fn replace(Json(new): Json<NewPaste>, Path(id): Path<u32>) -> String {
   |                             ^^^^
```

One line, and the error names the argument and the rule. Turning the feature on costs a proc-macro dependency at compile time and nothing at run time, and a service with more than a couple of extractors per handler earns it back the first time something does not line up.

One request taken apart into arguments, with every refusal the extractors answer on their own:

```diagram extractor-order
Which extractors may come in any order, which one has to be last, and the four ways a body is refused.
```

## Headers in, headers out

```console runnable
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.81s
$ curl -s -A "curl, as it happens" http://127.0.0.1:3000/agent
you are curl, as it happens
$ curl -s -H "user-agent:" http://127.0.0.1:3000/agent
you are nobody in particular
$ curl -s -i -d "a short note" http://127.0.0.1:3000/p
HTTP/1.1 201 Created
content-type: text/plain; charset=utf-8
location: /p/1
content-length: 9
date: Sat, 17 Oct 2026 02:58:46 GMT

12 bytes
$ curl -s -i http://127.0.0.1:3000/p/latest
HTTP/1.1 303 See Other
location: /p/1
content-length: 0
date: Sat, 17 Oct 2026 02:58:46 GMT
```

- `HeaderMap` is an extractor that never refuses: a header that is not there is `None`, and the handler decides what that means. Here it is a default string, so a client that sends no `user-agent` gets an answer rather than a 400.
- A `String` argument is the body as text, with no content type demanded. `Bytes` is the same for anything that is not text.
- The tuple grew a middle: a status, then an array of header pairs, then the body. That is the 201 a creating endpoint should send, with `location` saying where the new thing is.
- `impl IntoResponse` as a return type says only that this returns something that is a response. It keeps a tuple of three parts out of the signature, and it is what most handlers end up written as.
- `Redirect` is a response type of its own. `Redirect::to` is 303 See Other, the one to use after a POST; `Redirect::permanent` is 308 and `Redirect::temporary` is 307.

The rule behind all of it: a handler's return type is turned into a response by `IntoResponse`, and tuples, statuses, strings, `Json` and `Redirect` all implement it. The next lesson gives the service something to answer with — state that outlives a single request.

## Check yourself

```quiz
id: json-refusals
question: "A client POSTs the bytes `{\"text\":\"hi\"}` with no content-type header to a handler taking `Json<NewPaste>`. What comes back?"
options:
  - text: "415, because the extractor checks the content type before reading the body"
    correct: true
  - text: "200, because the bytes parse as the type"
  - text: "400, because the request is malformed"
  - text: "422, because the body could not be turned into the type"
explain: "`Json` refuses anything that is not announced as application/json, and it does so before parsing. The 400 is for bytes that are not JSON, and the 422 for JSON that is not this type."
```

```quiz
id: missing-field
question: "Which field of a `Deserialize` struct makes a request that leaves it out succeed?"
options:
  - text: "Both `Option<String>` and a `String` carrying serde's `default` attribute"
    correct: true
  - text: "Only `Option<String>`"
  - text: "Only a `String` with the default attribute"
  - text: "Neither: serde requires every field"
explain: "An `Option` field is `None` when it is absent, and a field with the default attribute gets its type's default. Both are ways to say the input may leave it out; which one to use depends on whether the handler needs to tell absent from empty."
```

```quiz
id: last-argument
question: "Why does `async fn h(Json(b): Json<T>, Path(id): Path<u32>)` fail to compile as a handler?"
options:
  - text: "The body can be read only once, so the extractor that consumes it has to be the last argument"
    correct: true
  - text: "`Path` and `Json` cannot appear in the same handler"
  - text: "A handler can take at most one extractor"
  - text: "`Json` must be the return type, not an argument"
explain: "Extractors that read only the parts of a request can go in any order and any number. The one that consumes the body goes last, because after it there is no body left for anything else to read. The debug-handler attribute reports exactly that."
```

```quiz
id: query-no-422
question: "`Query<Filter>` has a `limit: Option<u32>`, and a request arrives with `?limit=many`. What comes back, and why is it not a 422?"
options:
  - text: "400: a query string is a list of pairs, not a document that can be well formed and still the wrong shape, so every failure there is the same kind"
    correct: true
  - text: "422, the same as a JSON body whose field has the wrong type"
    correct: false
  - text: "200, with `limit` as `None`, because the field is an `Option`"
    correct: false
  - text: "415, because the request carried no content type"
    correct: false
explain: "The 400 and 422 split belongs to the body extractor: 400 for bytes that are not JSON, 422 for JSON that is not this type. `Query` has only the one failure."
```

```quiz
id: headermap-never-refuses
question: "A handler takes `HeaderMap` and the request carries no `user-agent`. What does the extractor do?"
options:
  - text: "Nothing: `HeaderMap` never refuses a request, so the handler runs and `get` on the missing name answers `None`"
    correct: true
  - text: "Refuses with a 400 naming the header that was missing"
    correct: false
  - text: "Refuses with a 422, because the map could not be built"
    correct: false
  - text: "Hands over a map with an empty string under that name"
    correct: false
explain: "`HeaderMap` hands over the headers as they arrived and leaves every decision to the handler. A typed header extractor is the one that refuses."
```

```quiz
id: redirect-after-post
question: "A handler answers a POST with `Redirect::to`. What status goes out?"
options:
  - text: "303 See Other, the one meant for after a POST — `permanent` is 308 and `temporary` is 307"
    correct: true
  - text: "301 Moved Permanently"
    correct: false
  - text: "302 Found, with the location in the body"
    correct: false
  - text: "200, with the location header set and no redirect"
    correct: false
explain: "`Redirect` is a response type of its own, with one constructor per status: `to` for 303, `temporary` for 307 and `permanent` for 308."
```

## Practice

```task
id: paste-create
title: Creating a paste
goal: |
  `~/lab/paste` is where the last lesson left it. Add a `POST /p` that takes a JSON body with a required `text` and an optional `title`, and answers:

  - the status 201,
  - a `location` header of `/p/1`,
  - and the JSON object `{"id":1,"title":"…","bytes":N}`, where `title` is the one that was sent or `untitled` when none was, and `bytes` is the length of `text` in bytes.

  Everything the extractor refuses on its own — the missing content type, the broken JSON, the missing field — stays its business: do not check for any of them yourself.
hints:
  - "Two structs: one deriving `Deserialize` for what arrives, one deriving `Serialize` for what goes back."
  - "`(StatusCode::CREATED, [(header::LOCATION, \"/p/1\")], Json(answer))` is a status, a header and a body in one tuple."
folder: /home/learner/lab/paste
setup: |
  @include shared/lib.sh
  paste_routes 'post('
checks:
  - name: a body with a title, and one without
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req POST /p '{"text":"hello","title":"a note"}'
      req POST /p '{"text":"hello"}'
      stop_bin
    expect: |
      {"id":1,"title":"a note","bytes":5}
      201
      {"id":1,"title":"untitled","bytes":5}
      201
    timeout: 300
  - name: the answer says where the new paste is
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      curl -sS -o /dev/null -D - -X POST -H 'content-type: application/json' -d '{"text":"hello"}' http://127.0.0.1:3000/p |
        tr -d '\r' | grep -i '^location:'
      stop_bin
    expect: |
      location: /p/1
    timeout: 300
  - name: the extractor still refuses the three bad bodies, each its own way
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      c() { curl -sS -o /dev/null -w '%{http_code}\n' -X POST "$@" http://127.0.0.1:3000/p; }
      c -d '{"text":"hello"}'
      c -H 'content-type: application/json' -d '{"text":'
      c -H 'content-type: application/json' -d '{"title":"a note"}'
      stop_bin
    expect: |
      415
      400
      422
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Json, Router,
      extract::Path,
      http::{StatusCode, header},
      response::IntoResponse,
      routing::{get, post},
  };
  use serde::{Deserialize, Serialize};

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

  async fn one(Path(id): Path<String>) -> String {
      format!("paste {id}\n")
  }

  async fn pair(Path((a, b)): Path<(u32, u32)>) -> String {
      format!("{a} then {b}\n")
  }

  /// What a client sends. A missing `title` is allowed; a missing `text` is not.
  #[derive(Deserialize)]
  struct NewPaste {
      text: String,
      title: Option<String>,
  }

  /// What the service answers with.
  #[derive(Serialize)]
  struct Created {
      id: u32,
      title: String,
      bytes: usize,
  }

  /// A status, a header and a body: the 201 says where the new paste can be read.
  async fn create(Json(new): Json<NewPaste>) -> impl IntoResponse {
      let answer = Created {
          id: 1,
          title: new.title.unwrap_or_else(|| "untitled".to_string()),
          bytes: new.text.len(),
      };
      (StatusCode::CREATED, [(header::LOCATION, "/p/1")], Json(answer))
  }

  #[tokio::main]
  async fn main() {
      let app = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p", post(create))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair));
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```

```task
id: paste-list
title: Listing, with a query string
goal: |
  Add a `GET /p` to `~/lab/paste`, on the same path the POST uses, taking two optional query parameters:

  - `limit`, a number,
  - and `tag`, a string.

  It answers with one line: `limit=` and the number, or `none` when there is none, then a space, then `tag=` and the tag, which is empty when there is none. A `limit` that is not a number must be the extractor's own 400.

  `POST /p` goes on working, on the same path.
hints:
  - "One `route` call can take both: `.route(\"/p\", get(list).post(create))`."
  - "`Option<u32>` makes `limit` optional; `#[serde(default)]` on the `String` makes `tag` optional."
folder: /home/learner/lab/paste
checks:
  - name: both parameters, and neither
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/var/cache/sy-grade/paste.err || { grep -m 1 -E '^error' /var/cache/sy-grade/paste.err; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      req GET '/p?limit=2&tag=rust'
      req GET /p
      stop_bin
    expect: |
      limit=2 tag=rust
      200
      limit=none tag=
      200
    timeout: 300
  - name: a limit that is not a number is the extractor's 400, and the POST still answers
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/paste || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/paste 3000 || exit 0
      curl -sS -o /dev/null -w '%{http_code}\n' 'http://127.0.0.1:3000/p?limit=many'
      curl -sS -o /dev/null -w '%{http_code}\n' -X POST -H 'content-type: application/json' -d '{"text":"hi"}' http://127.0.0.1:3000/p
      stop_bin
    expect: |
      400
      201
    timeout: 300
solution: |
  cd /home/learner/lab/paste
  cat > src/main.rs <<'RS'
  //! paste: keeps short texts and hands them back by id.
  use axum::{
      Json, Router,
      extract::{Path, Query},
      http::{StatusCode, header},
      response::IntoResponse,
      routing::{get, post},
  };
  use serde::{Deserialize, Serialize};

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

  async fn one(Path(id): Path<String>) -> String {
      format!("paste {id}\n")
  }

  async fn pair(Path((a, b)): Path<(u32, u32)>) -> String {
      format!("{a} then {b}\n")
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

  async fn create(Json(new): Json<NewPaste>) -> impl IntoResponse {
      let answer = Created {
          id: 1,
          title: new.title.unwrap_or_else(|| "untitled".to_string()),
          bytes: new.text.len(),
      };
      (StatusCode::CREATED, [(header::LOCATION, "/p/1")], Json(answer))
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
      let app = Router::new()
          .route("/", get(root))
          .route("/health", get(health))
          .route("/version", get(version))
          .route("/p", get(list).post(create))
          .route("/p/{id}", get(one))
          .route("/p/{a}/{b}", get(pair));
      let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
      axum::serve(listener, app).await.unwrap();
  }
  RS
  cargo build
```
