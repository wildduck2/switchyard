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

# header_of NAME METHOD PATH [BODY]: prints the value of response header NAME, or a line saying
# there is none, for a check that cares about a header and not about the body under it
header_of() {
  f=/var/cache/sy-grade/req.hdr
  if [ $# -ge 4 ]; then
    curl -sS -D "$f" -o /dev/null -X "$2" -H 'content-type: application/json' -d "$4" "http://127.0.0.1:3000$3"
  else
    curl -sS -D "$f" -o /dev/null -X "$2" "http://127.0.0.1:3000$3"
  fi
  v=$(tr -d '\r' < "$f" | awk -v n="$(printf '%s' "$1" | tr 'A-Z' 'a-z'):" 'tolower($1) == n { $1 = ""; sub(/^ /, ""); print }')
  if [ -n "$v" ]; then printf '%s\n' "$v"; else echo "no $1 header"; fi
}

# status METHOD PATH [BODY]: like req, but prints the status alone, for a request whose body is
# the learner's own shape and whose status is the whole point
status() {
  if [ $# -ge 3 ]; then
    curl -sS -X "$1" -H 'content-type: application/json' -d "$3" -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:3000$2"
  else
    curl -sS -X "$1" -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:3000$2"
  fi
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

# eventd_store: the second lesson's storage layer — the migration, the store and the command line
# over it — unless the crate already has a src/store.rs, which is the learner's own
eventd_store() {
  p=/home/learner/lab/eventd
  [ -f "$p/src/store.rs" ] && return
  mkdir -p "$p/src" "$p/migrations" || return
  dep 'sqlx = { version = "0.9.0", default-features = false, features = ["runtime-tokio", "sqlite", "macros", "migrate"] }'
  grep -q '^pub mod store;' "$p/src/lib.rs" || printf 'pub mod store;\n' >> "$p/src/lib.rs"
  cat > "$p/migrations/20260101000000_create_event.sql" <<'SQL'
CREATE TABLE event (
    id      INTEGER PRIMARY KEY,
    at      TEXT    NOT NULL,
    level   TEXT    NOT NULL,
    service TEXT    NOT NULL,
    message TEXT    NOT NULL,
    bytes   INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX event_level ON event (level);
SQL
  cat > "$p/src/store.rs" <<'RS'
//! Everything that touches the database: the rows, the statements, and the pool they run on.
use serde::{Deserialize, Serialize};
use sqlx::sqlite::SqlitePoolOptions;
use sqlx::{FromRow, SqlitePool};

/// One row of `event`, the shape it leaves the service in.
#[derive(Debug, Clone, FromRow, Serialize)]
pub struct Event {
    pub id: i64,
    pub at: String,
    pub level: String,
    pub service: String,
    pub message: String,
    pub bytes: i64,
}

/// An event as it arrives. The time is the database's unless the sender has one of its own.
#[derive(Debug, Deserialize)]
pub struct NewEvent {
    pub level: String,
    pub service: String,
    pub message: String,
    #[serde(default)]
    pub bytes: i64,
    pub at: Option<String>,
}

/// Opens the database, making the file if it is not there, and brings the schema up to date.
pub async fn open(url: &str) -> Result<SqlitePool, sqlx::Error> {
    let pool = SqlitePoolOptions::new()
        .max_connections(4)
        .connect(url)
        .await?;
    sqlx::migrate!().run(&pool).await?;
    Ok(pool)
}

/// Keeps one event, and gives back the id the insert produced.
pub async fn insert(pool: &SqlitePool, new: &NewEvent) -> Result<i64, sqlx::Error> {
    let done = sqlx::query(
        "INSERT INTO event (at, level, service, message, bytes)
         VALUES (coalesce(?, datetime('now')), ?, ?, ?, ?)",
    )
    .bind(&new.at)
    .bind(&new.level)
    .bind(&new.service)
    .bind(&new.message)
    .bind(new.bytes)
    .execute(pool)
    .await?;
    Ok(done.last_insert_rowid())
}

/// The newest events first, at most `limit` of them.
pub async fn list(pool: &SqlitePool, limit: i64) -> Result<Vec<Event>, sqlx::Error> {
    sqlx::query_as::<_, Event>(
        "SELECT id, at, level, service, message, bytes FROM event ORDER BY id DESC LIMIT ?",
    )
    .bind(limit)
    .fetch_all(pool)
    .await
}

/// One event by id, or nothing at all.
pub async fn one(pool: &SqlitePool, id: i64) -> Result<Option<Event>, sqlx::Error> {
    sqlx::query_as::<_, Event>(
        "SELECT id, at, level, service, message, bytes FROM event WHERE id = ?",
    )
    .bind(id)
    .fetch_optional(pool)
    .await
}
RS
  cat > "$p/src/main.rs" <<'RS'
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
            let app = http::router();
            let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
            println!("listening on {}", listener.local_addr().unwrap());
            axum::serve(listener, app).await.unwrap();
        }
        _ => println!("usage: eventd serve | add LEVEL SERVICE MESSAGE [BYTES] | list [LIMIT] | get ID"),
    }
    Ok(())
}
RS
}

# eventd_http: the third lesson's HTTP layer — the state, the three handlers over the store, and
# the error that carries a database failure — unless the router already has a create handler
eventd_http() {
  p=/home/learner/lab/eventd
  grep -q 'fn create' "$p/src/http.rs" 2>/dev/null && return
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
RS
  cat > "$p/src/http.rs" <<'RS'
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
RS
  cat > "$p/src/main.rs" <<'RS'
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
RS
}
