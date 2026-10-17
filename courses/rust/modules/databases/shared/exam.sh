# exam_db NAME: builds ~/lab/NAME, sets b to its program, and moves to an empty folder, so that
# the run starts from a database file with nothing in it; when it doesn't build, prints the first
# error and returns 1
exam_db() {
  # a PostgreSQL URL left in the environment would be what the macros check the SQLite crate against
  unset DATABASE_URL
  [ -f /home/learner/lab/$1/Cargo.toml ] || { echo "there is no ~/lab/$1/Cargo.toml"; return 1; }
  # cargo does not watch the migrations folder, and the macros read it while compiling
  [ -n "$(find /home/learner/lab/$1/migrations -name '*.sql' -newer /home/learner/lab/$1/src/main.rs -print -quit 2>/dev/null)" ] &&
    touch /home/learner/lab/$1/src/main.rs
  ( cd /home/learner/lab/$1 && cargo build -q 2>/var/cache/sy-grade/$1.err ) || {
    grep -m 1 -E '^error' /var/cache/sy-grade/$1.err
    return 1
  }
  b=/home/learner/lab/$1/target/debug/$1
  r=/var/cache/sy-grade/$1-run
  rm -rf "$r" && mkdir -p "$r" && cd "$r"
}

# exam_pgdb NAME: exam_db for the PostgreSQL crate — the database is the server's, so it is
# emptied rather than left behind, and DATABASE_URL is the program's
exam_pgdb() {
  exam_db "$1" || return 1
  DATABASE_URL=postgres://learner@127.0.0.1:5432/exam
  export DATABASE_URL
  psql -h 127.0.0.1 -p 5432 -U learner -d exam -c 'TRUNCATE entry, account RESTART IDENTITY' >/dev/null 2>&1 || {
    echo "the exam database is not there"
    return 1
  }
}

# ledger_sql DIR: the schema both SQLite crates are built from
ledger_sql() {
  mkdir -p "$1/migrations"
  [ -f "$1/migrations/20260101000000_create.sql" ] || cat > "$1/migrations/20260101000000_create.sql" <<'SQL'
CREATE TABLE account (
    id   INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);

CREATE TABLE entry (
    id         INTEGER PRIMARY KEY,
    account_id INTEGER NOT NULL REFERENCES account (id),
    amount     INTEGER NOT NULL,
    note       TEXT NOT NULL
);

CREATE INDEX entry_account ON entry (account_id);
SQL
}

# ledger_toml DIR NAME: the Cargo.toml both SQLite crates are built from
ledger_toml() {
  mkdir -p "$1/src"
  [ -f "$1/Cargo.toml" ] || cat > "$1/Cargo.toml" <<TOML
[package]
name = "$2"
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
}

# ledger_dev DIR: the development database the macros are checked against, built by the crate's
# own migrations, and the .env that points at it
ledger_dev() {
  grep -q DATABASE_URL "$1/.env" 2>/dev/null || printf 'DATABASE_URL=sqlite:ledger.db\n' > "$1/.env"
  ( cd "$1" &&
    { sqlite3 ledger.db "SELECT 1 FROM _sqlx_migrations LIMIT 1" >/dev/null 2>&1 || rm -f ledger.db; } &&
    sqlx database create >/dev/null 2>&1 && sqlx migrate run >/dev/null 2>&1 )
  chown -R learner:learner "$1"
}

# ledger DIR: makes the exam_ledger crate — the schema, and a program that can open accounts and
# nothing else
ledger() {
  [ -e "$1/Cargo.toml" ] && return
  ledger_toml "$1" exam_ledger
  ledger_sql "$1"
  cat > "$1/src/main.rs" <<'RS'
//! exam_ledger: accounts, and the entries posted to them.
use sqlx::SqlitePool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let pool = SqlitePool::connect("sqlite:ledger.db?mode=rwc").await?;
    sqlx::migrate!().run(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["account", name] => {
            let done = sqlx::query!("INSERT INTO account (name) VALUES (?)", name)
                .execute(&pool)
                .await?;
            println!("account {}", done.last_insert_rowid());
        }
        _ => println!("usage: exam_ledger account NAME"),
    }
    Ok(())
}
RS
  ledger_dev "$1"
}

# mover DIR: makes the exam_move crate — the same schema, with accounts, posting and balances
# already in it
mover() {
  [ -e "$1/Cargo.toml" ] && return
  ledger_toml "$1" exam_move
  ledger_sql "$1"
  cat > "$1/src/main.rs" <<'RS'
//! exam_move: a ledger whose entries can be moved from one account to another.
use sqlx::SqlitePool;

/// The account with that name, or nothing.
async fn account_id(pool: &SqlitePool, name: &str) -> Result<Option<i64>, sqlx::Error> {
    sqlx::query_scalar!("SELECT id FROM account WHERE name = ?", name)
        .fetch_optional(pool)
        .await
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let pool = SqlitePool::connect("sqlite:ledger.db?mode=rwc").await?;
    sqlx::migrate!().run(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["account", name] => {
            let done = sqlx::query!("INSERT INTO account (name) VALUES (?)", name)
                .execute(&pool)
                .await?;
            println!("account {}", done.last_insert_rowid());
        }
        ["post", name, amount, note] => {
            let Some(id) = account_id(&pool, name).await? else {
                println!("no account {name}");
                return Ok(());
            };
            let amount: i64 = amount.parse().unwrap_or(0);
            let done = sqlx::query!(
                "INSERT INTO entry (account_id, amount, note) VALUES (?, ?, ?)",
                id,
                amount,
                note
            )
            .execute(&pool)
            .await?;
            println!("entry {}", done.last_insert_rowid());
        }
        ["balance", name] => {
            let Some(id) = account_id(&pool, name).await? else {
                println!("no account {name}");
                return Ok(());
            };
            let total = sqlx::query_scalar!("SELECT sum(amount) FROM entry WHERE account_id = ?", id)
                .fetch_one(&pool)
                .await?;
            println!("{name}: {}", total.unwrap_or(0));
        }
        _ => println!("usage: exam_move account NAME | exam_move post NAME AMOUNT NOTE | exam_move balance NAME"),
    }
    Ok(())
}
RS
  ledger_dev "$1"
}

# pgledger DIR: makes the exam_pg crate — the same ledger against the PostgreSQL server, with the
# database made here and only the account command written
pgledger() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" "$1/migrations"
  cat > "$1/Cargo.toml" <<'TOML'
[package]
name = "exam_pg"
version = "0.1.0"
edition = "2024"

[dependencies]
sqlx = { version = "0.9.0", default-features = false, features = [
    "runtime-tokio",
    "postgres",
    "macros",
    "migrate",
] }
tokio = { version = "1.53.3", features = ["full"] }
TOML
  cat > "$1/migrations/20260101000000_create.sql" <<'SQL'
CREATE TABLE account (
    id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL UNIQUE
);

CREATE TABLE entry (
    id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    account_id bigint NOT NULL REFERENCES account (id),
    amount     bigint NOT NULL,
    note       text NOT NULL
);

CREATE INDEX entry_account ON entry (account_id);
SQL
  printf 'DATABASE_URL=postgres://learner@127.0.0.1:5432/exam\n' > "$1/.env"
  cat > "$1/src/main.rs" <<'RS'
//! exam_pg: the ledger, against the PostgreSQL server on this machine.
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let url = std::env::var("DATABASE_URL").expect("DATABASE_URL is not set");
    let pool = PgPool::connect(&url).await?;
    sqlx::migrate!().run(&pool).await?;
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["account", name] => {
            let id = sqlx::query_scalar!(
                "INSERT INTO account (name) VALUES ($1) RETURNING id",
                name
            )
            .fetch_one(&pool)
            .await?;
            println!("account {id}");
        }
        _ => println!("usage: exam_pg account NAME"),
    }
    Ok(())
}
RS
  g="-h 127.0.0.1 -p 5432 -U learner"
  ( cd "$1" &&
    { psql $g -d exam -tAc 'SELECT 1 FROM _sqlx_migrations LIMIT 1' >/dev/null 2>&1 ||
      dropdb $g --if-exists -f exam >/dev/null 2>&1; } &&
    sqlx database create >/dev/null 2>&1 && sqlx migrate run >/dev/null 2>&1 )
  chown -R learner:learner "$1"
}
