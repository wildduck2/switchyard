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

# bearer TOKEN METHOD PATH [BODY]: req, with a bearer token on the request
bearer() {
  t=$1
  shift
  f=/var/cache/sy-grade/req.out
  if [ $# -ge 3 ]; then
    code=$(curl -sS -X "$1" -H "authorization: Bearer $t" -H 'content-type: application/json' -d "$3" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  else
    code=$(curl -sS -X "$1" -H "authorization: Bearer $t" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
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

# json_keys METHOD PATH [BODY]: one request, printing the top-level field names of the JSON answer
# in order and then the status, for a body whose words are the learner's but whose shape is not
json_keys() {
  f=/var/cache/sy-grade/req.out
  if [ $# -ge 3 ]; then
    code=$(curl -sS -X "$1" -H 'content-type: application/json' -d "$3" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  else
    code=$(curl -sS -X "$1" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  fi
  python3 -c 'import json,sys; print(" ".join(sorted(json.load(open(sys.argv[1])))))' "$f" 2>/dev/null ||
    { printf 'not a JSON object: '; head -c 60 "$f"; echo; }
  echo "$code"
}

# paste_store MARK: ~/lab/paste as the state lesson left it — the store, the settings beside it and
# the handler that asks for one field — unless src/main.rs already mentions MARK
paste_store() {
  pkg /home/learner/lab/paste
  axum_macros
  grep -q "$1" /home/learner/lab/paste/src/main.rs 2>/dev/null && return
  cat > /home/learner/lab/paste/src/main.rs <<'RS'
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
  chown -R learner:learner /home/learner/lab/paste
}

# dep LINE...: adds each dependency LINE to ~/lab/paste's Cargo.toml, unless the crate it names is
# already there, so a learner who added it by hand keeps their own line
dep() {
  f=/home/learner/lab/paste/Cargo.toml
  [ -f "$f" ] || return
  for line in "$@"; do
    grep -q "^${line%% *} = " "$f" || printf '%s\n' "$line" >> "$f"
  done
  chown learner:learner "$f"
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

# shape_of METHOD PATH [BODY]: prints json when the answer is a JSON object and text when it is
# anything else, then the status, for a check that cares which layer answered and not what it said
shape_of() {
  f=/var/cache/sy-grade/req.out
  if [ $# -ge 3 ]; then
    code=$(curl -sS -X "$1" -H 'content-type: application/json' -d "$3" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  else
    code=$(curl -sS -X "$1" -o "$f" -w '%{http_code}' "http://127.0.0.1:3000$2")
  fi
  if python3 -c 'import json,sys; sys.exit(0 if isinstance(json.load(open(sys.argv[1])), dict) else 1)' "$f" 2>/dev/null; then
    echo json
  else
    echo text
  fi
  echo "$code"
}

# paste_errors MARK: ~/lab/paste as the errors lesson left it — the error enum, the wrapper around
# the JSON extractor and the fallback — with this lesson's crates in Cargo.toml, unless
# src/main.rs already mentions MARK, which is what this lesson adds
paste_errors() {
  pkg /home/learner/lab/paste
  axum_macros
  dep 'tower = { version = "0.5.3", features = ["util"] }' \
    'tower-http = { version = "0.7.1", features = ["trace", "timeout", "limit"] }' \
    'tracing = "0.1.44"' \
    'tracing-subscriber = "0.3.23"'
  grep -q "$1" /home/learner/lab/paste/src/main.rs 2>/dev/null && return
  cat > /home/learner/lab/paste/src/main.rs <<'RS'
//! paste: keeps short texts and hands them back by id.
use axum::{
    Json, Router,
    extract::{FromRef, FromRequest, Path, Query, Request, State, rejection::JsonRejection},
    http::{StatusCode, Uri, header},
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
    let app = Router::new()
        .route("/", get(root))
        .route("/health", get(health))
        .route("/version", get(version))
        .route("/p", get(list).post(create))
        .route("/p/{id}", get(one))
        .route("/p/{a}/{b}", get(pair))
        .route("/count", get(count))
        .route("/limits", get(limits))
        .fallback(nowhere)
        .with_state(state);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
RS
  chown -R learner:learner /home/learner/lab/paste
}

# paste_test_deps: reqwest as a dev-dependency of ~/lab/paste, for a test that goes over a socket
paste_test_deps() {
  f=/home/learner/lab/paste/Cargo.toml
  [ -f "$f" ] || return
  grep -q '^\[dev-dependencies\]' "$f" || printf '\n[dev-dependencies]\n' >> "$f"
  grep -q '^reqwest = ' "$f" || printf '%s\n' 'reqwest = { version = "0.12.28", default-features = false, features = ["json"] }' >> "$f"
  chown learner:learner "$f"
}

# paste_up: builds ~/lab/paste and starts it on 127.0.0.1:3000, for a check that needs the service
# to be there rather than the program under it; stop_bin stops it
paste_up() {
  ( cd /home/learner/lab/paste && cargo build -q 2>/dev/null ) || {
    echo "the paste service in ~/lab/paste doesn't build"
    return 1
  }
  start_bin /home/learner/lab/paste/target/debug/paste 3000
}

# ctl ARG...: the client built in ~/lab/pastectl, from whatever directory a check is in
ctl() {
  /home/learner/lab/pastectl/target/debug/pastectl "$@"
}
