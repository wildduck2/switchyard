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

# seed_events: the three events every filter check asks questions about, each with a time of its
# own so that what comes back is the same on every run
seed_events() {
  for e in \
    '{"at":"2026-10-17T06:03:40Z","level":"error","service":"api","message":"the disk is full","bytes":900}' \
    '{"at":"2026-10-17T06:04:10Z","level":"warn","service":"api","message":"slow answer","bytes":120}' \
    '{"at":"2026-10-17T06:05:00Z","level":"error","service":"db","message":"connection lost","bytes":640}'; do
    curl -sS -o /dev/null -X POST -H 'content-type: application/json' -d "$e" http://127.0.0.1:3000/events
  done
}

# filter PATH TEXT: a GET of PATH with TEXT as its where parameter, printing the body and then the
# status, the way req does
filter() {
  f=/var/cache/sy-grade/req.out
  code=$(curl -sS --get --data-urlencode "where=$2" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$1")
  if [ -s "$f" ]; then
    cat "$f"
    case $(tail -c 1 "$f") in "") ;; *) echo ;; esac
  fi
  echo "$code"
}

# ids TEXT: the ids the filter keeps, in the order they come back, or the word none
ids() {
  v=$(curl -sS --get --data-urlencode "where=$1" http://127.0.0.1:3000/events |
    grep -o '"id":[0-9]*' | sed 's/"id"://' | tr '\n' ' ' | sed 's/ *$//')
  if [ -n "$v" ]; then printf '%s\n' "$v"; else echo "none"; fi
}

# big_event N: an event whose message is N characters long, for a check about how much of a body a
# service is willing to read
big_event() {
  m=$(awk -v n="$1" 'BEGIN { while (length(s) < n) s = s "x"; print substr(s, 1, n) }')
  printf '{"level":"error","service":"api","message":"%s","bytes":1}' "$m"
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

# eventd_filter: the fourth lesson's query language — the filter module, the search in the store,
# the error with a detail in it and the where parameter — unless the crate already has a filter
eventd_filter() {
  p=/home/learner/lab/eventd
  [ -f "$p/src/filter.rs" ] && return
  grep -q '^pub mod filter;' "$p/src/lib.rs" || printf 'pub mod filter;\n' >> "$p/src/lib.rs"
  cat > "$p/src/filter.rs" <<'RS'
//! The filter language, and the SQL a filter turns into.
//!
//! The lexer and the parser are the ones the parsing module built: spans on every token, one
//! function per precedence level, and brackets. What is new is the last part of the file — a
//! filter becomes a WHERE clause with a question mark for every value, and the values to bind
//! into it, in the order they appear.

/// Where a piece of the filter came from, as byte offsets into it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Span {
    pub start: usize,
    pub end: usize,
}

/// One piece of a filter.
#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Word(String),
    Text(String),
    Num(i64),
    Eq,
    Gt,
    Lt,
    Open,
    Close,
}

/// A token, and where it was.
#[derive(Debug, Clone, PartialEq)]
struct Token {
    tok: Tok,
    span: Span,
}

/// What the filter was not, and the part of it that is wrong.
#[derive(Debug, Clone, PartialEq)]
pub struct Mistake {
    pub message: String,
    pub span: Span,
}

/// The right-hand side of a comparison: whatever a value is, it is bound, never pasted.
#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Text(String),
    Num(i64),
}

/// What a filter says.
#[derive(Debug, Clone, PartialEq)]
pub enum Expr {
    Cmp {
        field: String,
        op: &'static str,
        value: Value,
    },
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
}

/// The columns a filter may name. A field is part of the statement and not a value bound into
/// it, so the only safe way to allow one is to have written it down here.
pub const FIELDS: [&str; 6] = ["id", "at", "level", "service", "message", "bytes"];

/// How deep the brackets of a filter may go. The parser recurses, and the filter comes from a
/// stranger.
const MAX_DEPTH: usize = 32;

/// The characters a bare word is made of.
fn word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_' || c == '.' || c == '-' || c == '/'
}

/// Every token in the filter, or the first thing that was not one.
fn lex(input: &str) -> Result<Vec<Token>, Mistake> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < input.len() {
        let rest = &input[i..];
        let c = rest.chars().next().unwrap();
        if c.is_whitespace() {
            i += c.len_utf8();
        } else if c == '=' || c == '>' || c == '<' || c == '(' || c == ')' {
            let tok = match c {
                '=' => Tok::Eq,
                '>' => Tok::Gt,
                '<' => Tok::Lt,
                '(' => Tok::Open,
                _ => Tok::Close,
            };
            out.push(Token { tok, span: Span { start: i, end: i + 1 } });
            i += 1;
        } else if c == '"' {
            let Some(len) = rest[1..].find('"') else {
                return Err(Mistake {
                    message: "this string never ends".to_string(),
                    span: Span { start: i, end: input.len() },
                });
            };
            let end = i + len + 2;
            out.push(Token {
                tok: Tok::Text(rest[1..len + 1].to_string()),
                span: Span { start: i, end },
            });
            i = end;
        } else if c.is_ascii_digit() {
            let len = rest.chars().take_while(|c| c.is_ascii_digit()).count();
            let Ok(n) = rest[..len].parse::<i64>() else {
                return Err(Mistake {
                    message: "this number is too big".to_string(),
                    span: Span { start: i, end: i + len },
                });
            };
            out.push(Token {
                tok: Tok::Num(n),
                span: Span { start: i, end: i + len },
            });
            i += len;
        } else if word_char(c) {
            let len: usize = rest
                .chars()
                .take_while(|c| word_char(*c))
                .map(char::len_utf8)
                .sum();
            out.push(Token {
                tok: Tok::Word(rest[..len].to_string()),
                span: Span { start: i, end: i + len },
            });
            i += len;
        } else {
            return Err(Mistake {
                message: format!("nothing in a filter starts with {c}"),
                span: Span { start: i, end: i + c.len_utf8() },
            });
        }
    }
    Ok(out)
}

/// The tokens of one filter, how far through them the parser is, and how deep it has gone.
struct Parser<'a> {
    input: &'a str,
    tokens: Vec<Token>,
    pos: usize,
    depth: usize,
}

impl<'a> Parser<'a> {
    /// The token the parser is looking at.
    fn peek(&self) -> Option<&Token> {
        self.tokens.get(self.pos)
    }

    /// The token the parser is looking at, moving past it.
    fn bump(&mut self) -> Option<Token> {
        let t = self.tokens.get(self.pos).cloned();
        if t.is_some() {
            self.pos += 1;
        }
        t
    }

    /// The span of the token ahead, or the empty one at the end of the filter.
    fn span(&self) -> Span {
        match self.peek() {
            Some(t) => t.span,
            None => Span { start: self.input.len(), end: self.input.len() },
        }
    }

    /// Whether the token ahead is this word.
    fn at_word(&self, want: &str) -> bool {
        matches!(self.peek(), Some(Token { tok: Tok::Word(w), .. }) if w == want)
    }

    /// and-expressions joined by or: the loosest level, so the outermost one.
    fn or(&mut self) -> Result<Expr, Mistake> {
        let mut left = self.and()?;
        while self.at_word("or") {
            self.bump();
            let right = self.and()?;
            left = Expr::Or(Box::new(left), Box::new(right));
        }
        Ok(left)
    }

    /// Comparisons joined by and: tighter than or, so further in.
    fn and(&mut self) -> Result<Expr, Mistake> {
        let mut left = self.primary()?;
        while self.at_word("and") {
            self.bump();
            let right = self.primary()?;
            left = Expr::And(Box::new(left), Box::new(right));
        }
        Ok(left)
    }

    /// A comparison, or a whole filter in brackets — which is where the recursion is.
    fn primary(&mut self) -> Result<Expr, Mistake> {
        match self.peek() {
            Some(Token { tok: Tok::Open, .. }) => {}
            _ => return self.cmp(),
        }
        let open = self.span();
        self.bump();
        self.depth += 1;
        if self.depth > MAX_DEPTH {
            return Err(Mistake {
                message: format!("a filter may not nest more than {MAX_DEPTH} brackets deep"),
                span: open,
            });
        }
        let inside = self.or()?;
        self.depth -= 1;
        match self.peek() {
            Some(Token { tok: Tok::Close, .. }) => {
                self.bump();
                Ok(inside)
            }
            _ => Err(Mistake {
                message: "this bracket is never closed".to_string(),
                span: open,
            }),
        }
    }

    /// field op value, with the field one this service has.
    fn cmp(&mut self) -> Result<Expr, Mistake> {
        let span = self.span();
        let Some(Token { tok: Tok::Word(field), span: named }) = self.bump() else {
            return Err(Mistake {
                message: "a comparison starts with a field name".to_string(),
                span,
            });
        };
        if FIELDS.iter().all(|f| *f != field) {
            return Err(Mistake {
                message: format!("no such field: {field}"),
                span: named,
            });
        }
        let span = self.span();
        let op = match self.bump() {
            Some(Token { tok: Tok::Eq, .. }) => "=",
            Some(Token { tok: Tok::Gt, .. }) => ">",
            Some(Token { tok: Tok::Lt, .. }) => "<",
            _ => {
                return Err(Mistake {
                    message: format!("{field} needs =, > or < after it"),
                    span,
                });
            }
        };
        let span = self.span();
        let value = match self.bump() {
            Some(Token { tok: Tok::Text(s), .. }) => Value::Text(s),
            Some(Token { tok: Tok::Word(w), .. }) => Value::Text(w),
            Some(Token { tok: Tok::Num(n), .. }) => Value::Num(n),
            _ => {
                return Err(Mistake {
                    message: "a comparison ends with a value".to_string(),
                    span,
                });
            }
        };
        Ok(Expr::Cmp { field, op, value })
    }
}

/// The whole filter, with nothing left over.
pub fn parse(input: &str) -> Result<Expr, Mistake> {
    let tokens = lex(input)?;
    let mut p = Parser { input, tokens, pos: 0, depth: 0 };
    let e = p.or()?;
    match p.peek() {
        None => Ok(e),
        Some(t) => {
            let text = &input[t.span.start..t.span.end];
            Err(Mistake {
                message: format!("{text} can only come after and or or"),
                span: t.span,
            })
        }
    }
}

/// The filter with carets under the part that is wrong, the way a compiler draws it.
pub fn carets(input: &str, m: &Mistake) -> String {
    let before = input[..m.span.start].chars().count();
    let wide = input[m.span.start..m.span.end].chars().count().max(1);
    format!("{input}\n{}{}", " ".repeat(before), "^".repeat(wide))
}

/// The WHERE clause a filter becomes, and the values to bind into it, left to right.
pub fn to_sql(e: &Expr) -> (String, Vec<Value>) {
    let mut values = Vec::new();
    let sql = clause(e, &mut values);
    (sql, values)
}

/// One node of the clause, pushing its values as it goes.
fn clause(e: &Expr, values: &mut Vec<Value>) -> String {
    match e {
        Expr::Cmp { field, op, value } => {
            values.push(value.clone());
            format!("{field} {op} ?")
        }
        Expr::And(a, b) => format!("({} AND {})", clause(a, values), clause(b, values)),
        Expr::Or(a, b) => format!("({} OR {})", clause(a, values), clause(b, values)),
    }
}
RS
  cat > "$p/src/store.rs" <<'RS'
//! Everything that touches the database: the rows, the statements, and the pool they run on.
use serde::{Deserialize, Serialize};
use sqlx::sqlite::SqlitePoolOptions;
use sqlx::{AssertSqlSafe, FromRow, SqlitePool};

use crate::filter::Value;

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

/// The columns every query reads, in the order the struct wants them. A query built out of this
/// is no longer a literal, which is the whole reason `AssertSqlSafe` appears below.
const COLUMNS: &str = "id, at, level, service, message, bytes";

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

/// The newest events a filter keeps, at most `limit` of them. The clause is the service's own
/// text, with a question mark everywhere a value goes; the values are bound, one at a time.
pub async fn search(
    pool: &SqlitePool,
    clause: &str,
    values: &[Value],
    limit: i64,
) -> Result<Vec<Event>, sqlx::Error> {
    let sql = format!("SELECT {COLUMNS} FROM event WHERE {clause} ORDER BY id DESC LIMIT ?");
    let mut q = sqlx::query_as::<_, Event>(AssertSqlSafe(sql));
    for v in values {
        q = match v {
            Value::Text(s) => q.bind(s.clone()),
            Value::Num(n) => q.bind(*n),
        };
    }
    q.bind(limit).fetch_all(pool).await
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
    /// The filter cannot be read, and the detail draws where it stopped making sense.
    BadFilter { message: String, detail: String },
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
        let (status, body) = match self {
            Error::NotFound => (StatusCode::NOT_FOUND, json!({ "error": "no such event" })),
            Error::BadRequest(why) => (StatusCode::BAD_REQUEST, json!({ "error": why })),
            Error::BadFilter { message, detail } => (
                StatusCode::BAD_REQUEST,
                json!({ "error": message, "detail": detail }),
            ),
            Error::Db(e) => {
                eprintln!("database error: {e}");
                (
                    StatusCode::INTERNAL_SERVER_ERROR,
                    json!({ "error": "the service could not answer" }),
                )
            }
        };
        (status, Json(body)).into_response()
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
use crate::filter;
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

/// What a list asks for: how many, and the filter they go through, if there is one. `where` is
/// a keyword in Rust, so the field is named for what it holds and renamed for the wire.
#[derive(Debug, Deserialize)]
pub struct ListQuery {
    #[serde(default = "twenty")]
    pub limit: i64,
    #[serde(rename = "where")]
    pub filter: Option<String>,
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

/// The newest events first, narrowed by the filter when the request carries one.
async fn list(
    State(app): State<App>,
    Query(q): Query<ListQuery>,
) -> Result<Json<Vec<Event>>, Error> {
    let Some(source) = q.filter.as_deref() else {
        return Ok(Json(store::list(&app.pool, q.limit).await?));
    };
    let expr = filter::parse(source).map_err(|m| Error::BadFilter {
        message: m.message.clone(),
        detail: filter::carets(source, &m),
    })?;
    let (clause, values) = filter::to_sql(&expr);
    Ok(Json(store::search(&app.pool, &clause, &values, q.limit).await?))
}

/// One event by id, or a 404 that says so.
async fn one_event(State(app): State<App>, Path(id): Path<i64>) -> Result<Json<Event>, Error> {
    store::one(&app.pool, id).await?.map(Json).ok_or(Error::NotFound)
}

/// Every path the router has no route for.
async fn no_route() -> (StatusCode, Json<Value>) {
    (StatusCode::NOT_FOUND, Json(json!({ "error": "no such route" })))
}
RS
}

# eventd_obs: the fifth lesson's layers and logging — the trace and timeout layers in the router,
# and the subscriber in the binary — unless the router already has a ServiceBuilder in it
eventd_obs() {
  p=/home/learner/lab/eventd
  grep -q 'ServiceBuilder' "$p/src/http.rs" 2>/dev/null && return
  dep 'tower = { version = "0.5.3", features = ["util"] }' \
    'tower-http = { version = "0.7.1", features = ["trace", "timeout", "limit"] }' \
    'tracing = "0.1.44"' \
    'tracing-subscriber = { version = "0.3.23", features = ["env-filter"] }'
  cat > "$p/src/http.rs" <<'RS'
//! The handlers, the state they share, and the router that reaches them.
use std::time::Duration;

use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::{Json, Router, routing::get};
use serde::Deserialize;
use serde_json::{Value, json};
use sqlx::SqlitePool;
use tower::ServiceBuilder;
use tower_http::timeout::TimeoutLayer;
use tower_http::trace::{DefaultMakeSpan, DefaultOnRequest, DefaultOnResponse, TraceLayer};
use tracing::Level;

use crate::error::Error;
use crate::filter;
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
        .layer(
            ServiceBuilder::new()
                .layer(
                    TraceLayer::new_for_http()
                        .make_span_with(DefaultMakeSpan::new().level(Level::INFO))
                        .on_request(DefaultOnRequest::new().level(Level::INFO))
                        .on_response(DefaultOnResponse::new().level(Level::INFO)),
                )
                .layer(TimeoutLayer::with_status_code(
                    StatusCode::REQUEST_TIMEOUT,
                    Duration::from_secs(5),
                )),
        )
        .with_state(App { pool })
}

/// What a list asks for: how many, and the filter they go through, if there is one. `where` is
/// a keyword in Rust, so the field is named for what it holds and renamed for the wire.
#[derive(Debug, Deserialize)]
pub struct ListQuery {
    #[serde(default = "twenty")]
    pub limit: i64,
    #[serde(rename = "where")]
    pub filter: Option<String>,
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
    tracing::info!(id, level = %new.level, "event kept");
    Ok((StatusCode::CREATED, Json(json!({ "id": id }))))
}

/// The newest events first, narrowed by the filter when the request carries one.
async fn list(
    State(app): State<App>,
    Query(q): Query<ListQuery>,
) -> Result<Json<Vec<Event>>, Error> {
    let Some(source) = q.filter.as_deref() else {
        return Ok(Json(store::list(&app.pool, q.limit).await?));
    };
    let expr = filter::parse(source).map_err(|m| Error::BadFilter {
        message: m.message.clone(),
        detail: filter::carets(source, &m),
    })?;
    let (clause, values) = filter::to_sql(&expr);
    Ok(Json(store::search(&app.pool, &clause, &values, q.limit).await?))
}

/// One event by id, or a 404 that says so.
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
            tracing_subscriber::fmt()
                .with_env_filter(
                    tracing_subscriber::EnvFilter::try_from_default_env()
                        .unwrap_or_else(|_| "eventd=info,tower_http=info".into()),
                )
                .with_ansi(false)
                .without_time()
                .init();
            let app = http::router(pool.clone());
            let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
            tracing::info!(address = %listener.local_addr().unwrap(), "listening");
            axum::serve(listener, app).await.unwrap();
        }
        _ => println!("usage: eventd serve | add LEVEL SERVICE MESSAGE [BYTES] | list [LIMIT] | get ID"),
    }
    Ok(())
}
RS
}

# eventd_tests: the fourth integration test file the last lesson writes, and the one development
# dependency it needs, unless the crate already has a tests/api.rs of its own
eventd_tests() {
  p=/home/learner/lab/eventd
  [ -f "$p/tests/api.rs" ] && return
  grep -q '^\[dev-dependencies\]' "$p/Cargo.toml" || cat >> "$p/Cargo.toml" <<'TOML'

[dev-dependencies]
reqwest = { version = "0.12.28", default-features = false, features = ["json"] }
TOML
  mkdir -p "$p/tests" || return
  cat > "$p/tests/api.rs" <<'RS'
//! The service, started for real on a port of its own and driven over a socket.
use eventd::http;
use sqlx::sqlite::SqlitePoolOptions;

/// A service of its own, on a port the operating system picks, over a database that is only in
/// memory. Gives back the address to send requests to.
async fn start() -> String {
    let pool = SqlitePoolOptions::new()
        .max_connections(1)
        .connect("sqlite::memory:")
        .await
        .unwrap();
    sqlx::migrate!().run(&pool).await.unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, http::router(pool)).await.unwrap() });
    format!("http://{address}")
}

/// One event, as a sender would write it.
fn an_event(level: &str, message: &str, bytes: i64) -> serde_json::Value {
    serde_json::json!({
        "at": "2026-10-17T06:03:40Z",
        "level": level,
        "service": "api",
        "message": message,
        "bytes": bytes,
    })
}

#[tokio::test]
async fn health_says_ok() {
    let at = start().await;
    let answer = reqwest::get(format!("{at}/health")).await.unwrap();
    assert_eq!(answer.status(), 200);
    assert_eq!(answer.text().await.unwrap(), r#"{"status":"ok"}"#);
}

#[tokio::test]
async fn an_event_goes_in_and_comes_back() {
    let at = start().await;
    let client = reqwest::Client::new();
    let made = client
        .post(format!("{at}/events"))
        .json(&an_event("error", "the disk is full", 900))
        .send()
        .await
        .unwrap();
    assert_eq!(made.status(), 201);
    let id = made.json::<serde_json::Value>().await.unwrap()["id"]
        .as_i64()
        .unwrap();

    let got: serde_json::Value = reqwest::get(format!("{at}/events/{id}"))
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(got["id"], id);
    assert_eq!(got["level"], "error");
    assert_eq!(got["message"], "the disk is full");
    assert_eq!(got["at"], "2026-10-17T06:03:40Z");
}

#[tokio::test]
async fn a_filter_picks_out_its_own() {
    let at = start().await;
    let client = reqwest::Client::new();
    for (level, message, bytes) in [
        ("error", "the disk is full", 900),
        ("warn", "slow answer", 120),
        ("error", "connection lost", 640),
    ] {
        client
            .post(format!("{at}/events"))
            .json(&an_event(level, message, bytes))
            .send()
            .await
            .unwrap();
    }

    let picked: Vec<serde_json::Value> = client
        .get(format!("{at}/events"))
        .query(&[("where", "level = error and bytes > 700")])
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(picked.len(), 1);
    assert_eq!(picked[0]["message"], "the disk is full");
}

#[tokio::test]
async fn a_filter_that_is_not_one() {
    let at = start().await;
    let answer = reqwest::Client::new()
        .get(format!("{at}/events"))
        .query(&[("where", "levle = error")])
        .send()
        .await
        .unwrap();
    assert_eq!(answer.status(), 400);
    let body: serde_json::Value = answer.json().await.unwrap();
    assert_eq!(body["error"], "no such field: levle");
    assert!(body["detail"].as_str().unwrap().contains('^'));
}
RS
}

