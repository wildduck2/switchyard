# store_pkg: ~/lab/store with the module's Cargo.toml — the one cargo new writes, with sqlx and
# tokio added
store_pkg() {
  p=/home/learner/lab/store
  [ -e "$p/Cargo.toml" ] && return
  mkdir -p "$p/src" || return
  cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "store"
version = "0.1.0"
edition = "2024"

[dependencies]
sqlx = { version = "0.9.0", default-features = false, features = [
    "runtime-tokio",
    "sqlite",
    "macros",
    "migrate",
] }
tokio = { version = "1.53.3", features = ["full"] }
TOML
  chown -R learner:learner "$p"
}

# store_main MARK...: ~/lab/store/src/main.rs as the lesson leaves it — add and list over one
# table — unless it already mentions one of the MARKs, which is what the tasks add, so that work
# already started is never written over
store_main() {
  store_pkg
  for m in "$@"; do
    grep -q "$m" /home/learner/lab/store/src/main.rs 2>/dev/null && return
  done
  cat > /home/learner/lab/store/src/main.rs <<'RS'
//! store: add an event, or list what is there.
use sqlx::{FromRow, SqlitePool};

/// One row of `event`.
#[derive(Debug, FromRow)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

/// The table, made once, so a fresh file works like one that has been used.
async fn schema(pool: &SqlitePool) -> Result<(), sqlx::Error> {
    sqlx::query(
        "CREATE TABLE IF NOT EXISTS event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        )",
    )
    .execute(pool)
    .await?;
    Ok(())
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let pool = SqlitePool::connect("sqlite:store.db?mode=rwc").await?;
    schema(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["add", level, message] => {
            let done = sqlx::query("INSERT INTO event (level, message) VALUES (?, ?)")
                .bind(level)
                .bind(message)
                .execute(&pool)
                .await?;
            println!("event {}", done.last_insert_rowid());
        }
        ["list"] => {
            let events: Vec<Event> =
                sqlx::query_as("SELECT id, level, message FROM event ORDER BY id")
                    .fetch_all(&pool)
                    .await?;
            for e in &events {
                println!("{:>3} {:<5} {}", e.id, e.level, e.message);
            }
        }
        _ => println!("usage: store add LEVEL MESSAGE | store list"),
    }
    Ok(())
}
RS
  chown -R learner:learner /home/learner/lab/store
}

# fresh: builds ~/lab/store, sets b to its program, and moves to an empty folder, so that a check
# starts from a database with nothing in it; when it doesn't build, prints the first error
fresh() {
  [ -f /home/learner/lab/store/Cargo.toml ] || { echo "there is no ~/lab/store/Cargo.toml"; return 1; }
  ( cd /home/learner/lab/store && cargo build -q 2>/var/cache/sy-grade/store.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/store.err
    return 1
  }
  b=/home/learner/lab/store/target/debug/store
  r=/var/cache/sy-grade/store-run
  rm -rf "$r" && mkdir -p "$r" && cd "$r"
}

# store_dev: what the query macros are checked against while the program compiles — a database
# with the schema in it, in ~/lab/store, and the .env file that points at it
store_dev() {
  p=/home/learner/lab/store
  [ -d "$p" ] || return
  grep -q DATABASE_URL "$p/.env" 2>/dev/null || printf 'DATABASE_URL=sqlite:store.db\n' > "$p/.env"
  sqlite3 "$p/store.db" "CREATE TABLE IF NOT EXISTS event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        )"
  chown learner:learner "$p/.env" "$p/store.db"
}

# store_checked MARK...: ~/lab/store as the compile-time queries lesson leaves it — add, list and
# count, every one of them a macro — with the development database beside it, unless src/main.rs
# already mentions one of the MARKs
store_checked() {
  store_pkg
  store_dev
  for m in "$@"; do
    grep -q "$m" /home/learner/lab/store/src/main.rs 2>/dev/null && return
  done
  cat > /home/learner/lab/store/src/main.rs <<'RS'
//! store: add an event, list what is there, or count them — every query read by the compiler.
use sqlx::SqlitePool;

/// One row of `event`.
#[derive(Debug)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

/// The table, made once, so a fresh file works like one that has been used.
async fn schema(pool: &SqlitePool) -> Result<(), sqlx::Error> {
    sqlx::query(
        "CREATE TABLE IF NOT EXISTS event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        )",
    )
    .execute(pool)
    .await?;
    Ok(())
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let pool = SqlitePool::connect("sqlite:store.db?mode=rwc").await?;
    schema(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["add", level, message] => {
            let done = sqlx::query!(
                "INSERT INTO event (level, message) VALUES (?, ?)",
                level,
                message
            )
            .execute(&pool)
            .await?;
            println!("event {}", done.last_insert_rowid());
        }
        ["list"] => {
            let events = sqlx::query_as!(Event, "SELECT id, level, message FROM event ORDER BY id")
                .fetch_all(&pool)
                .await?;
            for e in &events {
                println!("{:>3} {:<5} {}", e.id, e.level, e.message);
            }
        }
        ["count"] => {
            let n = sqlx::query_scalar!("SELECT count(*) FROM event")
                .fetch_one(&pool)
                .await?;
            println!("{n} events");
        }
        _ => println!("usage: store add LEVEL MESSAGE | store list | store count"),
    }
    Ok(())
}
RS
  chown -R learner:learner /home/learner/lab/store
}

# offline_build: a copy of ~/lab/store with no database and no .env beside it, built with
# SQLX_OFFLINE=true, so that nothing but the .sqlx cache can answer the macros
offline_build() {
  w=/var/cache/sy-grade/store-offline
  rm -rf "$w" && mkdir -p "$w" || return 1
  rsync -rlpD --delete --exclude /target --exclude '/*.db' --exclude /.env \
    /home/learner/lab/store/ "$w/" || return 1
  ( cd "$w" && SQLX_OFFLINE=true CARGO_TARGET_DIR=/home/learner/lab/store/target cargo build -q ) \
    2>/var/cache/sy-grade/offline.err
}

# store_migrated MARK...: ~/lab/store as the migrations lesson leaves it — the schema in two
# migration files that the program applies itself at startup — with a development database built
# by those same migrations, unless src/main.rs already mentions one of the MARKs
store_migrated() {
  store_pkg
  p=/home/learner/lab/store
  mkdir -p "$p/migrations"
  [ -f "$p/migrations/20260101000000_create_event.sql" ] || cat > "$p/migrations/20260101000000_create_event.sql" <<'SQL'
CREATE TABLE event (
    id      INTEGER PRIMARY KEY,
    level   TEXT NOT NULL,
    message TEXT NOT NULL
);
SQL
  [ -f "$p/migrations/20260101000001_index_by_level.sql" ] ||
    echo "CREATE INDEX event_level ON event (level);" > "$p/migrations/20260101000001_index_by_level.sql"
  grep -q DATABASE_URL "$p/.env" 2>/dev/null || printf 'DATABASE_URL=sqlite:store.db\n' > "$p/.env"
  # a database the migrations have never seen is replaced rather than migrated over, so that the
  # file an earlier lesson left behind does not make every migration fail
  ( cd "$p" &&
    { sqlite3 store.db "SELECT 1 FROM _sqlx_migrations LIMIT 1" >/dev/null 2>&1 || rm -f store.db; } &&
    sqlx database create >/dev/null 2>&1 && sqlx migrate run >/dev/null 2>&1 )
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && { chown -R learner:learner "$p"; return; }
  done
  cat > "$p/src/main.rs" <<'RS'
//! store: add an event, list what is there, or count them — the schema comes from the migrations.
use sqlx::SqlitePool;

/// One row of `event`.
#[derive(Debug)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let pool = SqlitePool::connect("sqlite:store.db?mode=rwc").await?;
    sqlx::migrate!().run(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["add", level, message] => {
            let done = sqlx::query!(
                "INSERT INTO event (level, message) VALUES (?, ?)",
                level,
                message
            )
            .execute(&pool)
            .await?;
            println!("event {}", done.last_insert_rowid());
        }
        ["list"] => {
            let events = sqlx::query_as!(Event, "SELECT id, level, message FROM event ORDER BY id")
                .fetch_all(&pool)
                .await?;
            for e in &events {
                println!("{:>3} {:<5} {}", e.id, e.level, e.message);
            }
        }
        ["count"] => {
            let n = sqlx::query_scalar!("SELECT count(*) FROM event")
                .fetch_one(&pool)
                .await?;
            println!("{n} events");
        }
        _ => println!("usage: store add LEVEL MESSAGE | store list | store count"),
    }
    Ok(())
}
RS
  chown -R learner:learner "$p"
}

# fresh_migrated: fresh, after making sure a migration added since the last build is in the
# binary — cargo does not watch the migrations folder, and the macro reads it while compiling
fresh_migrated() {
  p=/home/learner/lab/store
  [ -f "$p/src/main.rs" ] || { echo "there is no ~/lab/store/src/main.rs"; return 1; }
  [ -n "$(find "$p/migrations" -name '*.sql' -newer "$p/src/main.rs" -print -quit 2>/dev/null)" ] &&
    touch "$p/src/main.rs"
  fresh
}

# store_tx MARK...: ~/lab/store as the transactions lesson leaves it — the migrations lesson's
# crate with one migration more, the archive table that lesson's examples move rows into
store_tx() {
  store_pkg
  p=/home/learner/lab/store
  mkdir -p "$p/migrations"
  [ -f "$p/migrations/20260101000002_archive.sql" ] || cat > "$p/migrations/20260101000002_archive.sql" <<'SQL'
CREATE TABLE archive (
    id      INTEGER PRIMARY KEY,
    level   TEXT NOT NULL,
    message TEXT NOT NULL
);
SQL
  store_migrated "$@"
}

# store_rel MARK...: ~/lab/store as the relations lesson leaves it — a service table, a foreign
# key on event, and a program that can name a service when it adds an event
store_rel() {
  p=/home/learner/lab/store
  mkdir -p "$p/migrations"
  [ -f "$p/migrations/20260101000003_service.sql" ] || cat > "$p/migrations/20260101000003_service.sql" <<'SQL'
CREATE TABLE service (
    id   INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);
ALTER TABLE event ADD COLUMN service_id INTEGER REFERENCES service (id);
CREATE INDEX event_service ON event (service_id);
SQL
  store_tx "$@"
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && return
  done
  cat > "$p/src/main.rs" <<'RS'
//! store: events that may belong to a service.
use sqlx::SqlitePool;

/// One row of `event`.
#[derive(Debug)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let pool = SqlitePool::connect("sqlite:store.db?mode=rwc").await?;
    sqlx::migrate!().run(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["service", name] => {
            let done = sqlx::query!("INSERT INTO service (name) VALUES (?)", name)
                .execute(&pool)
                .await?;
            println!("service {}", done.last_insert_rowid());
        }
        ["add", level, message] => {
            let done = sqlx::query!(
                "INSERT INTO event (level, message) VALUES (?, ?)",
                level,
                message
            )
            .execute(&pool)
            .await?;
            println!("event {}", done.last_insert_rowid());
        }
        ["add", level, message, service] => {
            let found = sqlx::query_scalar!("SELECT id FROM service WHERE name = ?", service)
                .fetch_optional(&pool)
                .await?;
            let Some(service_id) = found else {
                println!("no service {service}");
                return Ok(());
            };
            let done = sqlx::query!(
                "INSERT INTO event (level, message, service_id) VALUES (?, ?, ?)",
                level,
                message,
                service_id
            )
            .execute(&pool)
            .await?;
            println!("event {}", done.last_insert_rowid());
        }
        ["list"] => {
            let events = sqlx::query_as!(Event, "SELECT id, level, message FROM event ORDER BY id")
                .fetch_all(&pool)
                .await?;
            for e in &events {
                println!("{:>3} {:<5} {}", e.id, e.level, e.message);
            }
        }
        ["count"] => {
            let n = sqlx::query_scalar!("SELECT count(*) FROM event")
                .fetch_one(&pool)
                .await?;
            println!("{n} events");
        }
        _ => println!("usage: store service NAME | store add LEVEL MESSAGE [SERVICE] | store list | store count"),
    }
    Ok(())
}
RS
  chown -R learner:learner "$p"
}

# store_pg MARK...: ~/lab/pgstore as the server lesson leaves it — the store program against the
# PostgreSQL server on 127.0.0.1, its two migrations and the database they build — unless
# src/main.rs already mentions one of the MARKs, which is what the tasks add
store_pg() {
  p=/home/learner/lab/pgstore
  mkdir -p "$p/src" "$p/migrations"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "pgstore"
version = "0.1.0"
edition = "2024"

[dependencies]
sqlx = { version = "0.9.0", default-features = false, features = [
    "runtime-tokio",
    "postgres",
    "macros",
    "migrate",
    "chrono",
] }
tokio = { version = "1.53.3", features = ["full"] }
TOML
  grep -q DATABASE_URL "$p/.env" 2>/dev/null ||
    printf 'DATABASE_URL=postgres://learner@127.0.0.1:5432/store\n' > "$p/.env"
  [ -f "$p/migrations/20260101000000_create_event.sql" ] || cat > "$p/migrations/20260101000000_create_event.sql" <<'SQL'
CREATE TABLE event (
    id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    level   text NOT NULL,
    message text NOT NULL
);
SQL
  [ -f "$p/migrations/20260101000001_when.sql" ] ||
    echo "ALTER TABLE event ADD COLUMN at timestamptz NOT NULL DEFAULT now();" > "$p/migrations/20260101000001_when.sql"
  # a database the migrations have never seen is replaced rather than migrated over
  g="-h 127.0.0.1 -p 5432 -U learner"
  ( cd "$p" &&
    { psql $g -d store -tAc 'SELECT 1 FROM _sqlx_migrations LIMIT 1' >/dev/null 2>&1 ||
      dropdb $g --if-exists -f store >/dev/null 2>&1; } &&
    sqlx database create >/dev/null 2>&1 && sqlx migrate run >/dev/null 2>&1 )
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && { chown -R learner:learner "$p"; return; }
  done
  cat > "$p/src/main.rs" <<'RS'
//! pgstore: the store program, against a PostgreSQL server of its own.
use sqlx::PgPool;

/// One row of `event`.
#[derive(Debug)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let url = std::env::var("DATABASE_URL").expect("DATABASE_URL is not set");
    let pool = PgPool::connect(&url).await?;
    sqlx::migrate!().run(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["add", level, message] => {
            let id = sqlx::query_scalar!(
                "INSERT INTO event (level, message) VALUES ($1, $2) RETURNING id",
                level,
                message
            )
            .fetch_one(&pool)
            .await?;
            println!("event {id}");
        }
        ["list"] => {
            let events = sqlx::query_as!(Event, "SELECT id, level, message FROM event ORDER BY id")
                .fetch_all(&pool)
                .await?;
            for e in &events {
                println!("{:>3} {:<5} {}", e.id, e.level, e.message);
            }
        }
        ["count"] => {
            let n = sqlx::query_scalar!(r#"SELECT count(*) AS "n!" FROM event"#)
                .fetch_one(&pool)
                .await?;
            println!("{n} events");
        }
        _ => println!("usage: pgstore add LEVEL MESSAGE | pgstore list | pgstore count"),
    }
    Ok(())
}
RS
  chown -R learner:learner "$p"
}

# fresh_pg: builds ~/lab/pgstore, sets b to its program, points DATABASE_URL at the lesson's
# database and empties it, so that a check starts from a server with nothing in it; when the
# program doesn't build, prints the first error
fresh_pg() {
  p=/home/learner/lab/pgstore
  [ -f "$p/src/main.rs" ] || { echo "there is no ~/lab/pgstore/src/main.rs"; return 1; }
  # cargo does not watch the migrations folder, and the macros read it while compiling
  [ -n "$(find "$p/migrations" -name '*.sql' -newer "$p/src/main.rs" -print -quit 2>/dev/null)" ] &&
    touch "$p/src/main.rs"
  DATABASE_URL=postgres://learner@127.0.0.1:5432/store
  export DATABASE_URL
  ( cd "$p" && cargo build -q 2>/var/cache/sy-grade/pgstore.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/pgstore.err
    return 1
  }
  b=$p/target/debug/pgstore
  psql -h 127.0.0.1 -p 5432 -U learner -d store -c 'TRUNCATE event RESTART IDENTITY' >/dev/null 2>&1 || {
    echo "the store database is not there"
    return 1
  }
  cd /var/cache/sy-grade
}

# drivers_pkg MARK...: ~/lab/drivers as the other-drivers lesson leaves it — rusqlite and diesel
# over one SQLite file — unless src/main.rs already mentions one of the MARKs. The dependencies
# are built here, so that a check's own build is only this package's
drivers_pkg() {
  p=/home/learner/lab/drivers
  mkdir -p "$p/src"
  [ -f "$p/Cargo.toml" ] || cat > "$p/Cargo.toml" <<'TOML'
[package]
name = "drivers"
version = "0.1.0"
edition = "2024"

[dependencies]
rusqlite = { version = "0.39.0", features = ["bundled"] }
diesel = { version = "2.3.14", features = [
    "sqlite",
    "returning_clauses_for_sqlite_3_35",
] }
tokio = { version = "1.53.3", features = ["full"] }
TOML
  for m in "$@"; do
    grep -q "$m" "$p/src/main.rs" 2>/dev/null && { chown -R learner:learner "$p"; return; }
  done
  cat > "$p/src/main.rs" <<'RS'
//! drivers: one SQLite file, written with rusqlite and read with diesel.
use diesel::prelude::*;
use rusqlite::params;

diesel::table! {
    event (id) {
        id -> BigInt,
        level -> Text,
        message -> Text,
    }
}

/// One row of `event`, as diesel loads it.
#[derive(Queryable, Selectable, Debug)]
#[diesel(table_name = event)]
#[diesel(check_for_backend(diesel::sqlite::Sqlite))]
struct Event {
    id: i64,
    level: String,
    message: String,
}

/// The table, made once, so a fresh file works like one that has been used.
fn schema(conn: &rusqlite::Connection) -> Result<(), rusqlite::Error> {
    conn.execute(
        "CREATE TABLE IF NOT EXISTS event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        )",
        [],
    )?;
    Ok(())
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let conn = rusqlite::Connection::open("store.db")?;
    schema(&conn)?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["add", level, message] => {
            conn.execute(
                "INSERT INTO event (level, message) VALUES (?1, ?2)",
                params![level, message],
            )?;
            println!("event {}", conn.last_insert_rowid());
        }
        ["list"] => {
            let mut db = SqliteConnection::establish("store.db")?;
            let events: Vec<Event> = event::table
                .select(Event::as_select())
                .order(event::id.asc())
                .load(&mut db)?;
            for e in &events {
                println!("{:>3} {:<5} {}", e.id, e.level, e.message);
            }
        }
        _ => println!("usage: drivers add LEVEL MESSAGE | drivers list"),
    }
    Ok(())
}
RS
  chown -R learner:learner "$p"
  runuser -u learner -- sh -c "cd $p && cargo build -q" >/dev/null 2>&1 || true
}

# fresh_drivers: builds ~/lab/drivers, sets b to its program, and moves to an empty folder, so
# that a check starts from a database file with nothing in it
fresh_drivers() {
  p=/home/learner/lab/drivers
  [ -f "$p/Cargo.toml" ] || { echo "there is no ~/lab/drivers/Cargo.toml"; return 1; }
  ( cd "$p" && cargo build -q 2>/var/cache/sy-grade/drivers.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/drivers.err
    return 1
  }
  b=$p/target/debug/drivers
  r=/var/cache/sy-grade/drivers-run
  rm -rf "$r" && mkdir -p "$r" && cd "$r"
}
