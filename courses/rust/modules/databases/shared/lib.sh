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
