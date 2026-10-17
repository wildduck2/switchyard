# exam_bin NAME: builds ~/lab/NAME where it stands and sets b to its binary; when it doesn't
# build, prints the first error and returns 1
exam_bin() {
  [ -f /home/learner/lab/$1/Cargo.toml ] || { echo "there is no ~/lab/$1/Cargo.toml"; return 1; }
  cd /home/learner/lab/$1 || return 1
  log=$(cargo build -q 2>&1) || { printf '%s\n' "$log" | grep -m 1 -E '^error'; return 1; }
  b=/home/learner/lab/$1/target/debug/$1
}

# notes DIR: makes the exam_notes crate — a service with one route in it, for the exam to finish
notes() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  cat > "$1/Cargo.toml" <<'TOML'
[package]
name = "exam_notes"
version = "0.1.0"
edition = "2024"

[dependencies]
axum = "0.8.9"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
tokio = { version = "1.53.3", features = ["full"] }
TOML
  cat > "$1/src/main.rs" <<'RS'
//! exam_notes: keeps short notes and hands them back by id.
use axum::{Router, routing::get};

async fn health() -> &'static str {
    "ok\n"
}

#[tokio::main]
async fn main() {
    let app = Router::new().route("/health", get(health));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
RS
  chown -R learner:learner "$1"
}

# ctl_crate DIR: makes the exam_ctl crate — a client that says nothing yet
ctl_crate() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  cat > "$1/Cargo.toml" <<'TOML'
[package]
name = "exam_ctl"
version = "0.1.0"
edition = "2024"

[dependencies]
reqwest = { version = "0.12.28", default-features = false, features = ["json"] }
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
tokio = { version = "1.53.3", features = ["full"] }
TOML
  cat > "$1/src/main.rs" <<'RS'
//! exam_ctl: talks to the notes service on 127.0.0.1:3000.

/// Where the service is.
const BASE: &str = "http://127.0.0.1:3000";

#[tokio::main]
async fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    println!("{BASE} {args:?}");
}
RS
  chown -R learner:learner "$1"
}

# svc_tests DIR: makes the exam_tests crate — a whole working service with an empty mod tests
svc_tests() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  cat > "$1/Cargo.toml" <<'TOML'
[package]
name = "exam_tests"
version = "0.1.0"
edition = "2024"

[dependencies]
axum = "0.8.9"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
tokio = { version = "1.53.3", features = ["full"] }
tower = { version = "0.5.3", features = ["util"] }
TOML
  cat > "$1/src/main.rs" <<'RS'
//! exam_tests: a small service, whole and working, and nowhere near enough tests.
use axum::{
    Json, Router,
    extract::{Path, Request, State},
    http::{StatusCode, Uri, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
};

/// The one token this service accepts.
const TOKEN: &str = "labtoken";

/// The notes, and the id the next one will get.
#[derive(Default)]
struct Store {
    next: u32,
    notes: HashMap<u32, String>,
}

/// Everything every handler shares.
#[derive(Clone)]
struct AppState {
    store: Arc<Mutex<Store>>,
    max_bytes: usize,
}

/// What a client sends to keep a note.
#[derive(Deserialize)]
struct NewNote {
    text: String,
}

/// What it gets back when the note was kept.
#[derive(Serialize)]
struct Kept {
    id: u32,
    bytes: usize,
}

/// What a failure looks like on the wire: one shape, every time.
#[derive(Serialize)]
struct ErrorBody {
    error: String,
}

/// Everything a handler in this service can fail with, and nothing else.
enum AppError {
    NotFound(u32),
    TooLong { bytes: usize, max: usize },
    NoRoute(String),
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let (status, error) = match self {
            AppError::NotFound(id) => (StatusCode::NOT_FOUND, format!("no note with id {id}")),
            AppError::TooLong { bytes, max } => {
                (StatusCode::PAYLOAD_TOO_LARGE, format!("{bytes} bytes is over the limit of {max}"))
            }
            AppError::NoRoute(path) => (StatusCode::NOT_FOUND, format!("nothing at {path}")),
        };
        (status, Json(ErrorBody { error })).into_response()
    }
}

async fn health() -> &'static str {
    "ok\n"
}

async fn keep(State(app): State<AppState>, Json(new): Json<NewNote>) -> Result<Response, AppError> {
    let bytes = new.text.len();
    if bytes > app.max_bytes {
        return Err(AppError::TooLong { bytes, max: app.max_bytes });
    }
    let mut store = app.store.lock().unwrap();
    store.next += 1;
    let id = store.next;
    store.notes.insert(id, new.text);
    Ok((StatusCode::CREATED, Json(Kept { id, bytes })).into_response())
}

async fn one(State(app): State<AppState>, Path(id): Path<u32>) -> Result<String, AppError> {
    match app.store.lock().unwrap().notes.get(&id) {
        Some(text) => Ok(text.clone()),
        None => Err(AppError::NotFound(id)),
    }
}

async fn count(State(app): State<AppState>) -> String {
    format!("{} kept\n", app.store.lock().unwrap().notes.len())
}

async fn nowhere(uri: Uri) -> AppError {
    AppError::NoRoute(uri.path().to_string())
}

/// A write needs the token; a read does not.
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

/// The settings the service runs with, in one place.
fn state() -> AppState {
    AppState { store: Arc::new(Mutex::new(Store::default())), max_bytes: 32 }
}

/// The whole service as a value: main serves it, and a test holds it.
fn app(state: AppState) -> Router {
    let reads = Router::new()
        .route("/health", get(health))
        .route("/n/{id}", get(one))
        .route("/count", get(count));
    let writes = Router::new().route("/n", post(keep)).route_layer(middleware::from_fn(require_token));
    reads.merge(writes).fallback(nowhere).with_state(state)
}

#[tokio::main]
async fn main() {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app(state())).await.unwrap();
}

#[cfg(test)]
mod tests {
    #[allow(unused_imports)]
    use super::*;

    // The tests go here.
}
RS
  chown -R learner:learner "$1"
}

# fake_notes: a stand-in notes service on 127.0.0.1:3000, so a client can be graded on its own;
# stop_bin stops it
fake_notes() {
  cat > /var/tmp/fake-notes.py <<'PY'
import json
from http.server import BaseHTTPRequestHandler, HTTPServer
from time import sleep

notes = {}


class Handler(BaseHTTPRequestHandler):
    def send(self, status, body, kind="application/json"):
        raw = body.encode()
        self.send_response(status)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/health":
            return self.send(200, "ok\n", "text/plain; charset=utf-8")
        if self.path == "/slow":
            sleep(1)
            return self.send(200, "eventually\n", "text/plain; charset=utf-8")
        if self.path.startswith("/n/"):
            key = self.path[3:]
            if key in notes:
                return self.send(200, notes[key], "text/plain; charset=utf-8")
            return self.send(404, json.dumps({"error": f"no note with id {key}"}))
        return self.send(404, json.dumps({"error": f"nothing at {self.path}"}))

    def do_POST(self):
        if self.path != "/n":
            return self.send(404, json.dumps({"error": f"nothing at {self.path}"}))
        length = int(self.headers.get("content-length", 0))
        raw = self.rfile.read(length)
        try:
            text = json.loads(raw)["text"]
        except Exception:
            return self.send(422, json.dumps({"error": "the body needs a text"}))
        if len(text.encode()) > 32:
            return self.send(413, json.dumps({"error": f"{len(text.encode())} bytes is over the limit of 32"}))
        new = str(len(notes) + 1)
        notes[new] = text
        return self.send(201, json.dumps({"id": int(new), "bytes": len(text.encode())}))


HTTPServer(("127.0.0.1", 3000), Handler).serve_forever()
PY
  printf '#!/bin/sh\nexec python3 /var/tmp/fake-notes.py\n' > /var/tmp/fake-notes
  chmod a+rx /var/tmp/fake-notes /var/tmp/fake-notes.py
  start_bin /var/tmp/fake-notes 3000
}
