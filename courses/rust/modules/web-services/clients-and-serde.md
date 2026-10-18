---
id: clients-and-serde
title: "Clients and serde"
summary: "A service is also somebody's client: it fetches, it posts, it depends on something it did not write. This lesson is the other side of the wire — reqwest's client, the request built up piece by piece, the answer read as text or as a type, and the three kinds of thing that can go wrong, which are not the same kind at all. Along the way it is a lesson about serde: what a struct asks of a JSON body, and what to write when the body does not have it."
minutes: 50
objectives:
  - "Build a `reqwest::Client` once and make a request with it"
  - "Read an answer's status and headers before its body, and say why the order matters"
  - "Deserialize a body into a struct, and handle a field the answer does not have"
  - "Send a JSON body, a query string and a header on one request"
  - "Tell a transport failure, a refusing status and a body that will not decode apart"
  - "Put a timeout on a client and recognise the error it gives"
sources:
  - title: "reqwest, Struct reqwest::Client"
    url: https://docs.rs/reqwest/0.12.28/reqwest/struct.Client.html
  - title: "reqwest, Struct reqwest::RequestBuilder"
    url: https://docs.rs/reqwest/0.12.28/reqwest/struct.RequestBuilder.html
  - title: "reqwest, Struct reqwest::Response"
    url: https://docs.rs/reqwest/0.12.28/reqwest/struct.Response.html
  - title: "reqwest, Struct reqwest::Error"
    url: https://docs.rs/reqwest/0.12.28/reqwest/struct.Error.html
  - title: "serde, Field attributes"
    url: https://serde.rs/field-attrs.html
  - title: "serde, Container attributes"
    url: https://serde.rs/container-attrs.html
resources:
  - title: "reqwest, the crate page"
    url: https://docs.rs/reqwest/0.12.28/reqwest/
    kind: docs
    note: "The blocking client, proxies, redirects and cookies, none of which this lesson needs."
  - title: "serde, Examples"
    url: https://serde.rs/examples.html
    kind: guide
    note: "The attribute for nearly every shape a JSON body turns up in."
---

## A service is also somebody's client

Nothing in this module so far has left the process. A real service rarely has that luxury: it fetches a key set, it posts to a queue, it asks another team's API a question. The crate for that in the tokio world is `reqwest`, which is built on the same hyper and tokio the server half is, so a client lives happily inside an axum program.

The thing to build is a `Client`. It holds the connection pool, the default headers, the timeouts — everything a request can inherit — and one is meant to last the life of the program.

The programs in this lesson need something to call, so the first few lines of each of them start a small service on a task of its own, the way [[tokio]] starts anything else, and then talk to it:

```console runnable
$ cat src/main.rs
//! A client, and — so that there is something to call — the service it calls, in the same program.
use axum::{Json, Router, routing::get};
use serde::Serialize;

#[derive(Serialize)]
struct Paste {
    id: u32,
    title: String,
    bytes: usize,
}

async fn root() -> &'static str {
    "paste\n"
}

async fn one() -> Json<Paste> {
    Json(Paste { id: 7, title: "notes".to_string(), bytes: 13 })
}

/// The service, started on a task of its own so that main can carry on and talk to it.
async fn up() {
    let app = Router::new().route("/", get(root)).route("/p/7", get(one));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
}

#[tokio::main]
async fn main() -> Result<(), reqwest::Error> {
    up().await;

    // One client, for every request this program makes.
    let client = reqwest::Client::new();
    let res = client.get("http://127.0.0.1:3000/").send().await?;

    // The answer's head is here; the body has not been read yet.
    println!("status: {}", res.status());
    println!("ok: {}", res.status().is_success());
    println!("content-type: {:?}", res.headers().get("content-type"));

    // Reading the body consumes the response, which is why the head is read first.
    let body = res.text().await?;
    print!("body: {body}");
    Ok(())
}
$ cargo run -q 2>&1
status: 200 OK
ok: true
content-type: Some("text/plain; charset=utf-8")
body: paste
```

Three things worth pausing on.

The URL is text to reqwest, and the method is the method you called: `client.get(url)` builds a request, and nothing happens until `.send().await`.

The status is a type, not a number: `res.status()` is a `StatusCode` that prints as the number and the reason, and answers `is_success()` without a comparison against 200. Headers come back as the same `HeaderMap` a handler receives — the same values, read from the other end.

And reading the body consumes the response. `res.text()` takes `res` by value, which is why the status and the headers are read first. The compiler will tell you if you forget, but it is easier to write it in that order from the start.

## The body as a type

Text is rarely what you want. With the json feature turned on in Cargo.toml — `features = ["json"]` — a response can deserialize itself into any type that implements serde's `Deserialize`:

```console runnable
$ sed -n "/What the client expects back/,/^}$/p" src/main.rs
/// What the client expects back, which need not be what the service sent.
#[derive(Debug, Deserialize)]
struct Fetched {
    id: u32,
    title: String,
    /// Not in the answer at all: serde fills it in rather than failing.
    #[serde(default)]
    tag: String,
}
$ sed -n "/The same request, with the body/,/got.title/p" src/main.rs
    // The same request, with the body deserialized instead of read as text.
    let got: Fetched = client.get("http://127.0.0.1:3000/p/7").send().await?.json().await?;
    println!("{got:?}");
    println!("id: {} title: {} tag: {:?}", got.id, got.title, got.tag);
$ cargo run -q 2>&1
status: 200 OK
ok: true
content-type: Some("text/plain; charset=utf-8")
body: paste
Fetched { id: 7, title: "notes", tag: "" }
id: 7 title: notes tag: ""
```

The struct is the client's, not the service's. It names the fields this program uses; the service is free to send more, and serde quietly ignores whatever is not asked for. That is the useful default: an API that adds a field tomorrow does not break a client written today.

What it will not do is invent a field that is missing. `#[serde(default)]` says what to use instead — `Default::default()` for the type, an empty string here — and the answer comes back with the tag the service never sent.

## When the answer does not have it

Take the attribute away and the same answer stops decoding:

```console runnable
$ sed -n "/What the client expects back/,/^}$/p" src/main.rs
/// What the client expects back, which need not be what the service sent.
#[derive(Debug, Deserialize)]
struct Fetched {
    id: u32,
    title: String,
    /// Not in the answer, and now not allowed to be missing either.
    tag: String,
}
$ cargo run -q 2>&1 | tail -3
content-type: Some("text/plain; charset=utf-8")
body: paste
Error: reqwest::Error { kind: Decode, source: Error("missing field `tag`", line: 1, column: 35) }
$ sed -n "/What the client expects back/,/^}$/p" src/main.rs
/// What the client expects back, which need not be what the service sent.
#[derive(Debug, Deserialize)]
struct Fetched {
    id: u32,
    title: String,
    /// Not in the answer at all: an Option says so without a default.
    tag: Option<String>,
}
$ cargo run -q 2>&1 | tail -2
Fetched { id: 7, title: "notes", tag: None }
id: 7 title: notes tag: None
```

The error names the field and the place in the body it got to. It is a `reqwest::Error` of kind Decode, which is the third kind of failure in this lesson and the easiest to miss: the request went out, the answer came back, the status was 200, and the program still has nothing to work with.

Three ways out, in the order to reach for them: `#[serde(default)]` when the type has a sensible empty value; `Option<T>` when the difference between absent and empty matters, which is what the second run shows; and `#[serde(rename = "…")]` when the field is there under a name Rust will not spell — `type`, or a name in camel case.

## Building up a request

A request is built piece by piece and sent once. Each method on the builder takes it by value and gives it back, so they chain, and the body goes on last:

```console runnable
$ sed -n "/What the client sends/,/^}$/p" src/main.rs
/// What the client sends, written out by serde as the JSON body.
#[derive(Serialize)]
struct NewPaste {
    text: String,
    #[serde(rename = "keepFor")]
    keep_for: u32,
}
$ sed -n "/The route that says what it was given/,/^}$/p" src/main.rs
/// The route that says what it was given: the query, one header and the body.
async fn echo(Query(q): Query<Vec<(String, String)>>, headers: HeaderMap, body: String) -> String {
    let key = headers.get("x-api-key").and_then(|v| v.to_str().ok()).unwrap_or("none");
    format!("query={q:?} key={key} body={body}\n")
}
$ sed -n "/A request built up piece by piece/,/sent.text/p" src/main.rs
    // A request built up piece by piece, and sent once.
    let sent = client
        .post("http://127.0.0.1:3000/echo")
        .query(&[("limit", "2"), ("tag", "notes")])
        .header("x-api-key", "labtoken")
        .json(&NewPaste { text: "the first one".to_string(), keep_for: 7 })
        .send()
        .await?;
    print!("{}", sent.text().await?);
$ cargo run -q 2>&1 | tail -1
query=[("limit", "2"), ("tag", "notes")] key=labtoken body={"text":"the first one","keepFor":7}
```

`.query(&[…])` turns pairs into the query string, percent-encoding what needs it. `.header(…)` adds one header; a header every request should carry belongs on the client instead, with `default_headers`. `.json(&value)` serializes the value, sets the content type to application/json, and is the reason `NewPaste` derives `Serialize` rather than `Deserialize` — this one goes out.

The echoed body shows what serde wrote: the field named `keep_for` in Rust went out as keepFor, because of the rename on it. Over the wire the shape is the other service's to choose; in Rust the name is yours, and the attribute is where the two meet. The same rename for a whole struct is `#[serde(rename_all = "camelCase")]` on the type.

## A 404 is an answer

Now the failures, which are three different things that beginners tend to treat as one.

A `send()` that returns `Err` means the request did not happen or no answer came back: the name did not resolve, the connection was refused, the TLS handshake failed, the socket closed halfway. A status of 404 or 500 is not that. It is a perfectly good answer, and `send()` gives it back as `Ok`:

```console runnable
$ sed -n "/The shape the service answers a failure in/,/^}$/p" src/main.rs
/// The shape the service answers a failure in.
#[derive(Debug, Deserialize)]
struct ApiError {
    error: String,
}
$ sed -n "/A 404 is an answer/,/^    }$/p" src/main.rs
    // A 404 is an answer, not a failure: send() is happy, and the status is yours to look at.
    let res = client.get("http://127.0.0.1:3000/p/9").send().await?;
    println!("status: {} ok: {}", res.status(), res.status().is_success());
    let failed: ApiError = res.json().await?;
    println!("{failed:?}");

    // error_for_status turns a 4xx or a 5xx into an Err, when that is what you want.
    match client.get("http://127.0.0.1:3000/p/9").send().await?.error_for_status() {
        Ok(_) => println!("it worked"),
        Err(e) => println!("as an error: {e}"),
    }
$ cargo run -q 2>&1 | tail -4
query=[("limit", "2"), ("tag", "notes")] key=labtoken body={"text":"the first one","keepFor":7}
status: 404 Not Found ok: false
ApiError { error: "no paste with that id" }
as an error: HTTP status client error (404 Not Found) for url (http://127.0.0.1:3000/p/9)
```

The status is yours to inspect. When you would rather a bad status were an error — it usually is, inside a function that returns a `Result` — `error_for_status()` turns a 4xx or a 5xx into an `Err` carrying the status and the URL, and leaves everything else alone.

And an error body is a body: the service answered JSON, so the client decoded it into a struct of its own. A client for an API worth the name has two shapes for every call, the one it hopes for and the one it is told off with.

## Patience

A request with nothing to limit it waits as long as the other side likes, which is how one slow dependency becomes a whole service's outage. The limit belongs on the client, where every request inherits it:

```console runnable
$ sed -n "/One client, for every request/,/build()?;/p" src/main.rs
    // One client, for every request this program makes, with a limit on how long it will wait.
    let client = reqwest::Client::builder().timeout(Duration::from_millis(200)).build()?;
$ sed -n "/The patience runs out/,/^    }$/p" src/main.rs
    // The patience runs out before the service answers.
    match client.get("http://127.0.0.1:3000/slow").send().await {
        Ok(res) => println!("it answered: {}", res.status()),
        Err(e) => println!("timeout: {} — {e}", e.is_timeout()),
    }
$ cargo run -q 2>&1 | tail -2
as an error: HTTP status client error (404 Not Found) for url (http://127.0.0.1:3000/p/9)
timeout: true — error sending request for url (http://127.0.0.1:3000/slow)
```

`e.is_timeout()` is how a program tells that failure from the others; there is an `is_connect()` and an `is_decode()` beside it. The timeout covers the whole request — connecting, sending, and reading the answer — and `connect_timeout` on the builder limits only the first part, which is the one to set short.

## One client, not many

The last thing is the smallest change with the biggest effect. Building a `Client` for each request throws away the connection pool, the DNS cache and, over TLS, the handshake. Build one, and hand out clones: a clone is another handle on the same pool, not another pool.

```console runnable
$ sed -n "/A clone of a client is the same client/,/together/p" src/main.rs
    // A clone of a client is the same client: the connection pool behind it is shared.
    let other = client.clone();
    let (a, b) = tokio::join!(
        client.get("http://127.0.0.1:3000/").send(),
        other.get("http://127.0.0.1:3000/p/7").send(),
    );
    println!("together: {} and {}", a?.status(), b?.status());
$ cargo run -q 2>&1 | tail -2
together: 200 OK and 200 OK
timeout: true — error sending request for url (http://127.0.0.1:3000/slow)
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
```

Both requests went out on the same client, at the same time, because `tokio::join!` polls both futures until both are done — the shape from [[async-fundamentals]], with the two answers coming back as a pair.

In an axum program the client usually lives in the state the handlers share, beside the store: one field, cloned into every handler that needs it, exactly like the `Arc` the state lesson put there.

```quiz
id: not-an-error
question: "A request comes back with a 500. What does `send().await` give you?"
options:
  - text: "`Ok(Response)`, with the status on it: a 500 is an answer, not a failure to get one"
    correct: true
  - text: "`Err`, because 5xx is a server error"
    correct: false
  - text: "`Ok`, but only if the body is valid JSON"
    correct: false
  - text: "A panic, unless the call is wrapped"
    correct: false
explain: "`Err` from `send` means no answer at all — refused connection, broken socket, timeout. To make a bad status an error as well, ask for it with `error_for_status`."
```

```quiz
id: missing-field
question: "A struct deriving `Deserialize` has a field the JSON answer does not contain. What happens, and what fixes it?"
options:
  - text: "Decoding fails with an error naming the field; `#[serde(default)]` or an `Option` tells serde it may be absent"
    correct: true
  - text: "The field is filled with the type's default automatically"
    correct: false
  - text: "The field is left uninitialised and reading it is undefined"
    correct: false
  - text: "Nothing: serde ignores fields it cannot find"
    correct: false
explain: "serde ignores extra fields in the body, not missing fields in the struct. Absence has to be allowed on purpose."
```

```quiz
id: one-client
question: "Why build one `reqwest::Client` and clone it rather than a new one per request?"
options:
  - text: "A clone shares the connection pool, so later requests reuse connections instead of making new ones"
    correct: true
  - text: "A `Client` can only be built once per program"
    correct: false
  - text: "Cloning is the only way to use a client from more than one task"
    correct: false
  - text: "A new client would not inherit the timeout, which is a global setting"
    correct: false
explain: "The pool, the DNS cache and the TLS session live in the client. Throwing it away after one request throws all three away."
```

```quiz
id: error-for-status
question: "Inside a function returning a `Result`, a 404 from the other service should be a failure. What turns it into one?"
options:
  - text: "`error_for_status()`, which turns a 4xx or a 5xx into an `Err` carrying the status and the URL"
    correct: true
  - text: "The `?` on `send().await`, which already covers it"
    correct: false
  - text: "`json::<T>()`, which fails because the body is not the type you wanted"
    correct: false
  - text: "Nothing: a status has to be matched by hand every time"
    correct: false
explain: "`send()` returning `Ok` means an answer came back, whatever it says. Treating a bad status as an error is a second, explicit step, and that method is the short way to take it."
```

```quiz
id: rename-on-the-wire
question: "A request body struct has `#[serde(rename = \"keepFor\")]` on a field named `keep_for`. What does the echo of the request show?"
options:
  - text: "keepFor: the name on the wire is the other service's to choose, and the attribute keeps the Rust name yours"
    correct: true
  - text: "keep_for, because the rename applies only when deserializing"
    correct: false
  - text: "Both names, so that either side can read it"
    correct: false
  - text: "keepFor, and the field is also renamed in Rust"
    correct: false
explain: "The attribute is the seam between two naming conventions. Rust code keeps snake case and the JSON goes out in whatever the API asked for."
```

```quiz
id: timeout-on-the-client
question: "Where does a request timeout belong, and how does a program tell that failure from the others?"
options:
  - text: "On the client, where every request inherits it — and `e.is_timeout()`, beside `is_connect()` and `is_decode()`, says which failure it was"
    correct: true
  - text: "On each request, since only the caller knows how long it should wait"
    correct: false
  - text: "On the runtime, with a `tokio::time::timeout` around the whole program"
    correct: false
  - text: "Nowhere: reqwest has a sensible default and matching on the error kind is not possible"
    correct: false
explain: "A request with nothing to limit it waits as long as the other side likes, which is how one slow dependency becomes a whole service's outage. The client-wide limit covers connecting, sending and reading the answer."
```

```task
id: pastectl
title: A client for the paste service
goal: |
  `~/lab/pastectl` is an empty package with reqwest, serde and tokio in its Cargo.toml. Write the program it needs: a command-line client for the paste service running on `http://127.0.0.1:3000`.

  Given a text as its first argument it keeps it, and then reads it back:

  - It posts the text to `POST /p` as a JSON body with a `text` field.
  - When the service kept it, the answer's `id` field says under which id. The program prints `kept as 1` for the first one, and then fetches `GET /p/{id}` and prints the text the service handed back, on its own line.
  - When the service refuses — a text over its limit, say — the program prints `refused: ` and the status, as `refused: 413 Payload Too Large`, and stops there.
  - When there is no service to talk to at all, it prints `could not reach the service` and stops there.
hints:
  - "`let res = client.post(format!(\"{BASE}/p\")).json(&NewPaste { text }).send().await;` — and match on it: the `Err` side is the unreachable service."
  - "`res.status().is_success()` is the question to ask next; `println!(\"refused: {}\", res.status())` prints the status the way the task asks for."
  - "The id comes back as a field of a JSON object: derive `Deserialize` on a struct with an `id` field and call `res.json::<Created>().await`."
  - "The text comes back as the body: `back.text().await`."
folder: /home/learner/lab/pastectl
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
  pkg /home/learner/lab/pastectl 'reqwest = { version = "0.12.28", default-features = false, features = ["json"] }'
  if ! grep -q reqwest /home/learner/lab/pastectl/src/main.rs 2>/dev/null; then
    cat > /home/learner/lab/pastectl/src/main.rs <<'RS'
  fn main() {
      println!("Hello, world!");
  }
  RS
  fi
  chown -R learner:learner /home/learner/lab/pastectl
checks:
  - name: a text is kept, and read back
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/pastectl || exit 1
      cargo build -q 2>/var/cache/sy-grade/ctl.err || { grep -m 1 -E '^error' /var/cache/sy-grade/ctl.err; exit 0; }
      paste_up || exit 0
      ctl "the first one"
      stop_bin
    expect: |
      kept as 1
      the first one
    timeout: 300
  - name: a text the service refuses, and a service that is not there
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/pastectl || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      paste_up || exit 0
      ctl "$(python3 -c 'print("x" * 65)')"
      stop_bin
      ctl "nobody home"
    expect: |
      refused: 413 Payload Too Large
      could not reach the service
    timeout: 300
solution: |
  cd /home/learner/lab/pastectl
  cat > src/main.rs <<'RS'
  //! pastectl: keeps a text in the paste service and reads it back.
  use serde::{Deserialize, Serialize};

  /// Where the service is. A real one would read this from the environment.
  const BASE: &str = "http://127.0.0.1:3000";

  /// What goes out as the JSON body.
  #[derive(Serialize)]
  struct NewPaste {
      text: String,
  }

  /// What comes back when the service kept it: the fields this program uses, and no others.
  #[derive(Deserialize)]
  struct Created {
      id: u32,
  }

  #[tokio::main]
  async fn main() {
      let text = std::env::args().nth(1).unwrap_or_else(|| "a text".to_string());
      let client = reqwest::Client::new();

      // An Err here is the request never happening: no connection, no answer, nothing to read.
      let res = match client.post(format!("{BASE}/p")).json(&NewPaste { text }).send().await {
          Ok(res) => res,
          Err(_) => {
              println!("could not reach the service");
              return;
          }
      };

      // An answer with a 4xx on it is an answer: the status is this program's to look at.
      if !res.status().is_success() {
          println!("refused: {}", res.status());
          return;
      }

      let created: Created = res.json().await.unwrap();
      println!("kept as {}", created.id);

      let back = client.get(format!("{BASE}/p/{}", created.id)).send().await.unwrap();
      println!("{}", back.text().await.unwrap());
  }
  RS
  cargo build
```

```task
id: pastectl-title
title: The field that is only sometimes there
goal: |
  Give the client a second argument, the title, and read more of what the service sends back.

  - The JSON body carries a `title` field when the second argument is there, and does not carry it at all when it is not — the service's own default is what should fill it in, so a null is not good enough.
  - The struct the answer decodes into gains the service's other two fields, `title` and `bytes`, and the line the program prints becomes `kept as 1 titled untitled, 13 bytes` — the id, the title the service chose or was given, and the length it recorded.
  - Everything from the first task still holds: the text read back on its own line, the refusal, the service that is not there.
hints:
  - "An `Option<String>` field with `#[serde(skip_serializing_if = \"Option::is_none\")]` on it is a field that disappears from the body when there is nothing to put in it."
  - "`let mut args = std::env::args().skip(1);` then `args.next()` twice: the text, and the title that may not be there."
  - "The answer has three fields now; a struct that names all three decodes all three."
folder: /home/learner/lab/pastectl
setup: |
  @include shared/lib.sh
  paste_errors 'RequestId'
  pkg /home/learner/lab/pastectl 'reqwest = { version = "0.12.28", default-features = false, features = ["json"] }'
checks:
  - name: with a title, and without one
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/pastectl || exit 1
      cargo build -q 2>/var/cache/sy-grade/ctl.err || { grep -m 1 -E '^error' /var/cache/sy-grade/ctl.err; exit 0; }
      paste_up || exit 0
      ctl "the first one"
      stop_bin
      paste_up || exit 0
      ctl "the first one" notes
      stop_bin
    expect: |
      kept as 1 titled untitled, 13 bytes
      the first one
      kept as 1 titled notes, 13 bytes
      the first one
    timeout: 300
  - name: the refusal and the missing service, still answered
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/pastectl || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      paste_up || exit 0
      ctl "$(python3 -c 'print("x" * 65)')"
      stop_bin
      ctl "nobody home"
    expect: |
      refused: 413 Payload Too Large
      could not reach the service
    timeout: 300
solution: |
  cd /home/learner/lab/pastectl
  cat > src/main.rs <<'RS'
  //! pastectl: keeps a text in the paste service and reads it back.
  use serde::{Deserialize, Serialize};

  /// Where the service is. A real one would read this from the environment.
  const BASE: &str = "http://127.0.0.1:3000";

  /// What goes out as the JSON body: the title is left out of it entirely when there is none.
  #[derive(Serialize)]
  struct NewPaste {
      text: String,
      #[serde(skip_serializing_if = "Option::is_none")]
      title: Option<String>,
  }

  /// What comes back when the service kept it: the fields this program uses, and no others.
  #[derive(Deserialize)]
  struct Created {
      id: u32,
      title: String,
      bytes: usize,
  }

  #[tokio::main]
  async fn main() {
      let mut args = std::env::args().skip(1);
      let text = args.next().unwrap_or_else(|| "a text".to_string());
      let title = args.next();
      let client = reqwest::Client::new();

      // An Err here is the request never happening: no connection, no answer, nothing to read.
      let res = match client.post(format!("{BASE}/p")).json(&NewPaste { text, title }).send().await {
          Ok(res) => res,
          Err(_) => {
              println!("could not reach the service");
              return;
          }
      };

      // An answer with a 4xx on it is an answer: the status is this program's to look at.
      if !res.status().is_success() {
          println!("refused: {}", res.status());
          return;
      }

      let created: Created = res.json().await.unwrap();
      println!("kept as {} titled {}, {} bytes", created.id, created.title, created.bytes);

      let back = client.get(format!("{BASE}/p/{}", created.id)).send().await.unwrap();
      println!("{}", back.text().await.unwrap());
  }
  RS
  cargo build
```
