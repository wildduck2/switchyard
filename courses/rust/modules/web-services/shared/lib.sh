# pkg DIR [LINE...]: gives DIR the Cargo.toml of a package named after the folder, as cargo new
# writes it, with the module's dependencies — axum, serde, serde_json and tokio — and a dependency
# LINE for each further argument, unless it has one
pkg() {
  [ -e "$1/Cargo.toml" ] && return
  dir=$1; shift
  mkdir -p "$dir/src" || return
  {
    printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' "${dir##*/}"
    printf 'axum = "0.8.9"\nserde = { version = "1.0.229", features = ["derive"] }\nserde_json = "1.0.154"\ntokio = { version = "1.53.3", features = ["full"] }\n'
    for line in "$@"; do printf '%s\n' "$line"; done
  } > "$dir/Cargo.toml"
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

# paste_routes MARK: puts ~/lab/paste back to what the lesson before this one left — unless
# src/main.rs already mentions MARK, which is what this lesson adds, so that work already started
# is never written over
paste_routes() {
  pkg /home/learner/lab/paste
  grep -q "$1" /home/learner/lab/paste/src/main.rs 2>/dev/null && return
  cat > /home/learner/lab/paste/src/main.rs <<'RS'
//! paste: keeps short texts and hands them back by id.
use axum::{Json, Router, extract::Path, http::StatusCode, routing::get};
use serde::Serialize;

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

/// The id comes out of the path, by the name the route gave it.
async fn one(Path(id): Path<String>) -> String {
    format!("paste {id}\n")
}

/// Two of them, in the order the path names them, each parsed by the extractor.
async fn pair(Path((a, b)): Path<(u32, u32)>) -> String {
    format!("{a} then {b}\n")
}

#[tokio::main]
async fn main() {
    let app = Router::new()
        .route("/", get(root))
        .route("/health", get(health))
        .route("/version", get(version))
        .route("/p/{id}", get(one))
        .route("/p/{a}/{b}", get(pair));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
RS
  chown -R learner:learner /home/learner/lab/paste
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

# paste_state MARK: the same as paste_routes, one lesson on — ~/lab/paste as the extractors
# lesson left it, with the POST and the query string, unless src/main.rs already mentions MARK
paste_state() {
  pkg /home/learner/lab/paste
  grep -q "$1" /home/learner/lab/paste/src/main.rs 2>/dev/null && return
  cat > /home/learner/lab/paste/src/main.rs <<'RS'
//! paste: keeps short texts and hands them back by id.
use axum::{
    Json, Router,
    extract::{Path, Query},
    http::{StatusCode, header},
    response::IntoResponse,
    routing::get,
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
  chown -R learner:learner /home/learner/lab/paste
}

# axum_macros: turns on axum's macros feature in ~/lab/paste's Cargo.toml, which is where the
# FromRef derive and the debug-handler attribute live
axum_macros() {
  f=/home/learner/lab/paste/Cargo.toml
  [ -f "$f" ] || return
  grep -q 'features = \["macros"\]' "$f" && return
  sed -i 's|^axum = "0.8.9"$|axum = { version = "0.8.9", features = ["macros"] }|' "$f"
  chown learner:learner "$f"
}
