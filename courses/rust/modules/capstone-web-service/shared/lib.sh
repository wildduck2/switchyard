# eventd_pkg: ~/lab/eventd's Cargo.toml, the one cargo new writes with the module's first four
# dependencies in it, unless the crate already has one
eventd_pkg() {
  p=/home/learner/lab/eventd
  [ -f "$p/Cargo.toml" ] && return
  mkdir -p "$p/src" || return
  cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "eventd"
version = "0.1.0"
edition = "2024"

[dependencies]
axum = "0.8.9"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
tokio = { version = "1.53.3", features = ["full"] }
TOML
}

# dep LINE...: adds each dependency LINE to ~/lab/eventd's Cargo.toml, unless the crate it names
# is already there, so a learner who added it by hand keeps their own line
dep() {
  f=/home/learner/lab/eventd/Cargo.toml
  [ -f "$f" ] || return
  for line in "$@"; do
    grep -q "^${line%% *} = " "$f" || printf '%s\n' "$line" >> "$f"
  done
}

# start_bin PROGRAM PORT: starts PROGRAM, a server, in the background, with its output in
# /var/cache/sy-grade/server-PORT.log, and waits for it to listen on PORT; stop_bin stops it
start_bin() {
  bin=
  if ss -ltn "sport = :$2" | grep -q LISTEN; then
    echo "something already listens on port $2: stop the server you started there (Ctrl-C), then check again"
    return 1
  fi
  "$1" > "/var/cache/sy-grade/server-$2.log" 2>&1 &
  bin=$!
  tries=0
  until ss -ltn "sport = :$2" | grep -q LISTEN; do
    tries=$((tries + 1))
    if [ $tries -ge 100 ] || ! kill -0 "$bin" 2>/dev/null; then
      echo "the server didn't listen on port $2:"
      tail -n 3 "/var/cache/sy-grade/server-$2.log"
      return 1
    fi
    sleep 0.1
  done
}
stop_bin() {
  [ -n "$bin" ] || return 0
  kill "$bin" 2>/dev/null
  wait "$bin" 2>/dev/null
  bin=
}

# req METHOD PATH [BODY]: one request to the service on 127.0.0.1:3000, printing the body, given a
# newline of its own when it has none, and then the status on a line, so a check can assert both
req() {
  f=/var/cache/sy-grade/req.out
  if [ $# -ge 3 ]; then
    code=$(curl -sS -X "$1" -H 'content-type: application/json' -d "$3" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  else
    code=$(curl -sS -X "$1" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  fi
  if [ -s "$f" ]; then
    cat "$f"
    case $(tail -c 1 "$f") in "") ;; *) echo ;; esac
  fi
  echo "$code"
}

# build_eventd: builds ~/lab/eventd in a directory of its own with nothing in it, so that a run
# starts from an empty database, and sets b to the program; when it does not build, prints the
# first error and returns 1
build_eventd() {
  [ -f /home/learner/lab/eventd/Cargo.toml ] || { echo "there is no ~/lab/eventd/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/eventd && cargo build -q 2>/var/cache/sy-grade/eventd.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/eventd.err
    return 1
  }
  b=/home/learner/lab/eventd/target/debug/eventd
  r=/var/cache/sy-grade/eventd-run
  rm -rf "$r" && mkdir -p "$r" && cd "$r"
}

# eventd_up: build_eventd, and the service started on 127.0.0.1:3000 with an empty database of its
# own; stop_bin stops it
eventd_up() {
  build_eventd || return 1
  start_bin "$b" 3000
}

# eventd_base: the four files the first lesson builds — the library, the binary, the error type and
# the router — unless the crate already has a src/http.rs, which is the learner's own
eventd_base() {
  p=/home/learner/lab/eventd
  [ -f "$p/src/http.rs" ] && return
  mkdir -p "$p/src" || return
  cat > "$p/src/lib.rs" <<'RS'
//! eventd: a service that keeps log events and answers questions about them.
//!
//! The crate is a library with a thin binary on top: `main` reads the environment and serves,
//! and everything a test might want to reach lives here.
pub mod error;
pub mod http;
RS
  cat > "$p/src/main.rs" <<'RS'
//! The binary: one listener, and the router the library builds.
use eventd::http;

#[tokio::main]
async fn main() {
    let app = http::router();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    println!("listening on {}", listener.local_addr().unwrap());
    axum::serve(listener, app).await.unwrap();
}
RS
  cat > "$p/src/error.rs" <<'RS'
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
RS
  cat > "$p/src/http.rs" <<'RS'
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
RS
}
