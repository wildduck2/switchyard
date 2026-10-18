---
id: storage-layer
title: "The storage layer"
summary: "Events have to live somewhere, and for eventd that is one SQLite table created by a migration the binary carries inside it. This lesson writes the store: the two types one row needs, the pool, the three statements the service will ever run, and the rule sqlx 0.9 enforces about which strings are allowed to be SQL. The same binary grows a command line, so events can be added and read before any of it is reachable over HTTP."
minutes: 55
objectives:
  - "Write a migration and run it from the program with `sqlx::migrate!`, and say what the migrations table is for"
  - "Give a row two types — one for what comes in, one for what goes out — and say what each derive is for"
  - "Open a pool once and hand it to every statement"
  - "Let the database supply a value the sender left out, with `coalesce`"
  - "Say why sqlx 0.9 refuses a query built with `format!`, and what that refusal is protecting"
  - "Match over the command line to give one binary both a server and a set of commands"
sources:
  - title: "sqlx, Macro sqlx::migrate"
    url: https://docs.rs/sqlx/0.9.0/sqlx/macro.migrate.html
  - title: "sqlx, Derive macro sqlx::FromRow"
    url: https://docs.rs/sqlx/0.9.0/sqlx/derive.FromRow.html
  - title: "sqlx, Trait sqlx::SqlSafeStr"
    url: https://docs.rs/sqlx/0.9.0/sqlx/trait.SqlSafeStr.html
  - title: "SQLite, Core Functions: coalesce"
    url: https://www.sqlite.org/lang_corefunc.html#coalesce
  - title: "The Rust Reference, Slice patterns"
    url: https://doc.rust-lang.org/reference/patterns.html#slice-patterns
resources:
  - title: "sqlx, Struct sqlx::pool::PoolOptions"
    url: https://docs.rs/sqlx/0.9.0/sqlx/pool/struct.PoolOptions.html
    kind: reference
    note: "Every knob on the pool, of which this lesson turns one."
  - title: "SQLite, Datatypes In SQLite"
    url: https://www.sqlite.org/datatype3.html
    kind: reference
    note: "Why a TEXT timestamp and an INTEGER primary key are the shapes this schema uses."
---

## One table, and the file that creates it

The service keeps one kind of thing, so it has one table. Six columns, and the only one the sender does not supply is the id.

Putting the schema in a migration rather than a `CREATE TABLE IF NOT EXISTS` somewhere in the code buys two things. The file is the record of what the schema is, so a change is a new file next to it rather than an edit nobody can date. And `sqlx::migrate!` reads the directory at compile time and puts the SQL inside the binary, so the program that ships is the program that knows how to set up its own database — there is no step where somebody has to remember to run a script first.

```console runnable
$ cat Cargo.toml
[package]
name = "eventd"
version = "0.1.0"
edition = "2024"

[dependencies]
axum = "0.8.9"
serde = { version = "1.0.229", features = ["derive"] }
serde_json = "1.0.154"
sqlx = { version = "0.9.0", default-features = false, features = [
    "runtime-tokio",
    "sqlite",
    "macros",
    "migrate",
] }
tokio = { version = "1.53.3", features = ["full"] }
```

The sqlx dependency is written with `default-features = false` and four features chosen by hand, which is the habit worth keeping with this crate: the defaults pull in a TLS stack and a second async runtime, and a service that talks to a file on the same machine needs neither. `runtime-tokio` is the runtime the rest of the program already uses, `sqlite` is the driver, `macros` is what `sqlx::migrate!` comes from, and `migrate` is the machinery it expands into.

```console runnable
$ ls migrations
20260101000000_create_event.sql
$ cat migrations/20260101000000_create_event.sql
CREATE TABLE event (
    id      INTEGER PRIMARY KEY,
    at      TEXT    NOT NULL,
    level   TEXT    NOT NULL,
    service TEXT    NOT NULL,
    message TEXT    NOT NULL,
    bytes   INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX event_level ON event (level);
```

The file name is the version and the description, in that order, separated by an underscore: a number sqlx sorts by, then a name for people. A second migration is a second file with a later number, and the order never changes afterwards.

`id INTEGER PRIMARY KEY` is SQLite's own trick: a column declared exactly that way is an alias for the hidden rowid, so inserting without an id gives you the next one, and `last_insert_rowid` says which. `at TEXT` is a timestamp as text, which is what SQLite has — there is no date type, and the format the service writes is the one everything else can read back. The index on `level` is there because every filter the capstone will answer starts by narrowing on it.

## Two types for one row

```console runnable
$ cat src/lib.rs
//! eventd: a service that keeps log events and answers questions about them.
//!
//! The crate is a library with a thin binary on top: `main` reads the environment and serves,
//! and everything a test might want to reach lives here.
pub mod error;
pub mod http;
pub mod store;
$ cat src/store.rs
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
```

One row, two types, and the split is the point. `Event` is what the service has: every column, including the id the database chose and the time it may have supplied. `NewEvent` is what a sender hands over: no id, no guarantee of a time. A single type with `Option` fields would have to pretend that an event read back out of the table might have no id, which is false, and every reader would carry an unwrap to prove it.

The derives say which direction each type travels. `FromRow` is sqlx building an `Event` out of a row by matching field names to column names. `Serialize` is serde turning it into the JSON the next lesson sends. `Deserialize` on `NewEvent` is the other direction — JSON arriving from a client, or in this lesson, arguments arriving from a terminal. `#[serde(default)]` on `bytes` means a sender who has nothing to say about size can leave the field out and get a zero, and `at: Option<String>` means the same for the time, explicitly.

`open` is the only place a connection is made. `SqlitePoolOptions::new().max_connections(4)` builds a pool of at most four connections, `connect` opens them lazily against the URL, and `sqlx::migrate!().run(&pool)` brings the schema up to date before the pool is handed to anybody. The URL carries its own options: `sqlite:events.db?mode=rwc` is a file in the working directory, created if it is not there — without `mode=rwc` a missing file is an error rather than a new database.

`insert` is where the `coalesce` sits. The statement binds five values and the first of them goes into `coalesce(?, datetime('now'))`, which means: use what was bound, unless it is null, in which case use the database's own clock. A sender that knows when the event happened says so; a sender that does not gets the time the row was written, and neither case needs an `if` in Rust.

`list` and `one` are the two reads the service needs, and both are written as literal strings. That is not a style choice. In sqlx 0.9 the query functions take an `impl SqlSafeStr`, which `&'static str` satisfies and `String` does not, so a query built with `format!` does not compile at all. That is worth seeing once — this is a detour, not an edit to keep:

```console
$ sed -n '/One event by id/,/^}/p' src/store.rs
/// One event by id, or nothing at all.
pub async fn one(pool: &SqlitePool, id: i64) -> Result<Option<Event>, sqlx::Error> {
    let columns = "id, at, level, service, message, bytes";
    sqlx::query_as::<_, Event>(&format!("SELECT {columns} FROM event WHERE id = ?"))
        .bind(id)
        .fetch_optional(pool)
        .await
}
$ cargo build 2>&1 | head -14
   Compiling eventd v0.1.0 (/home/learner/lab/eventd)
error[E0277]: dynamic SQL strings should be audited for possible injections
   --> src/store.rs:67:32
    |
 67 |     sqlx::query_as::<_, Event>(&format!("SELECT {columns} FROM event WHERE id = ?"))
    |     -------------------------- ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ dynamic SQL string
    |     |
    |     required by a bound introduced by this call
    |
    = help: the trait `SqlSafeStr` is not implemented for `&std::string::String`
    = note: prefer literal SQL strings with bind parameters or `QueryBuilder` to add dynamic data to a query.
            
            To bypass this error, manually audit for potential injection vulnerabilities and wrap with `AssertSqlSafe()`.
            For details, see the docs for `SqlSafeStr`.
```

The compiler is drawing a line between the two kinds of thing a query is made of. The shape — the columns, the table, the order — is written by you, at compile time. The values are bound, one question mark at a time, and never pasted in. A `format!` blurs that line, so sqlx makes you say out loud, with `AssertSqlSafe`, that the text you built is still only shape. The query endpoint in lesson four is exactly that case, and it will have to say it.

## The same binary, from a terminal

```console runnable
$ cat src/main.rs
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
$ cargo build 2>&1 | tail -2
   Compiling eventd v0.1.0 (/home/learner/lab/eventd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.30s
```

`main` is a match over the arguments, and the shape that makes it readable is the slice pattern. `args.as_slice()` gives a `&[&str]`, and each arm is a literal list: `["list"]` is the word on its own, `["list", limit]` is the word and one more thing, with `limit` bound to it. `["add", rest @ ..]` binds everything after the first word in one go, and the guard then asks for three or four of them. The last arm, `_`, is every other way of being wrong, and it prints the usage line.

Two arms are worth a second look. `["serve"] | []` makes serving the default — the binary with no arguments is the service, which is what a container will run — and `["get", id]` parses its argument with `unwrap_or(0)`, so `eventd get banana` asks for event zero and is told there is none, rather than panicking in front of whoever typed it.

The pool is opened once, before the match, because every arm needs it and opening it is where migrations run. `db_url` reads `EVENTD_DB` and falls back to the file, which is the one knob the service has: point it somewhere else and the same binary works against another database.

```console runnable
$ rm -f events.db
$ cargo run -q -- add error api 'the disk is full' 900
event 1
$ cargo run -q -- add warn db 'slow query'
event 2
$ cargo run -q -- add error api 'could not open /var/log/syslog'
event 3
$ cargo run -q -- list
3 error api could not open /var/log/syslog 0
2 warn db slow query 0
1 error api the disk is full 900
$ cargo run -q -- list 2
3 error api could not open /var/log/syslog 0
2 warn db slow query 0
$ cargo run -q -- get 2
2 warn db slow query 0
$ cargo run -q -- get 99
no event 99
$ ls *.db
events.db
```

Three events in, and `list` gives them back newest first, which is `ORDER BY id DESC` doing its work. `list 2` takes the limit from the command line. `get 2` finds one, `get 99` says there is none — and note that it says so rather than printing nothing, because `one` returns an `Option` and the `None` arm has words of its own.

The last line is the one to notice: a file called `events.db` appeared in the directory where the command was run. Nobody created it; the first `open` did, because of `mode=rwc`, and the migration ran into it before the first insert.

## What is actually in the file

```console runnable
$ sqlite3 events.db .schema
CREATE TABLE _sqlx_migrations (
    version BIGINT PRIMARY KEY,
    description TEXT NOT NULL,
    installed_on TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    success BOOLEAN NOT NULL,
    checksum BLOB NOT NULL,
    execution_time BIGINT NOT NULL
);
CREATE TABLE event (
    id      INTEGER PRIMARY KEY,
    at      TEXT    NOT NULL,
    level   TEXT    NOT NULL,
    service TEXT    NOT NULL,
    message TEXT    NOT NULL,
    bytes   INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX event_level ON event (level);
$ sqlite3 events.db 'SELECT id, level, service, bytes FROM event ORDER BY id'
1|error|api|900
2|warn|db|0
3|error|api|0
$ sqlite3 events.db 'SELECT count(*) FROM _sqlx_migrations'
1
```

The sqlite3 command-line tool is in the sandbox, and reaching for it is the fastest way to find out whether the program did what you think. Two tables are there: `event`, exactly as the migration wrote it, and `_sqlx_migrations`, which sqlx created for itself. That second table is how a migration runs once and not twice — it holds the version, the description, when it was installed, whether it worked, and a checksum of the SQL. Run the program again and sqlx reads that table, sees version 20260101000000 already applied, and does nothing.

The checksum is the part that saves you later. Edit a migration that has already run, and the next start fails with a complaint that the checksum does not match, rather than silently leaving two databases in different shapes. The rule that falls out of it is the one every team learns once: a migration that has been applied anywhere is finished, and a change to the schema is a new file.

```quiz
id: who-decides-the-timestamp
question: "What does `coalesce(?, datetime('now'))` do in the insert, and who decides which value is used?"
options:
  - text: "SQLite uses the bound value unless it is null, in which case it uses its own clock; the sender decides by sending a time or not"
    correct: true
  - text: "Rust picks the later of the two timestamps before binding"
    why: "`coalesce` is a SQLite function; nothing in Rust compares anything here."
  - text: "It stores both values and the reader chooses"
    why: "One column, one value. `coalesce` returns the first argument that is not null."
  - text: "It is a default that only applies when the column is missing from the insert"
    why: "A column default would do that, but this column is in the insert on every row. `coalesce` is about the value being null, not about the column being absent."
explain: "Which is why `at` is an `Option<String>` in `NewEvent` — `None` binds as null, and the database fills it in."
```

```quiz
id: two-types-for-one-row
question: "`Event` derives `FromRow` and `Serialize`; `NewEvent` derives `Deserialize`. Why not one type with both?"
options:
  - text: "A row read from the table always has an id and a time, and a row arriving from a sender has neither; one type would have to make both optional and force every reader to unwrap"
    correct: true
  - text: "sqlx does not allow a type to derive both `FromRow` and `Deserialize`"
    why: "It allows it; plenty of code does exactly that. The reason to split here is the fields, not the derives."
  - text: "`Serialize` and `Deserialize` cannot be derived on the same struct"
    why: "They are routinely derived together — serde even has a shorthand for it."
  - text: "One type would make the insert slower"
    why: "Nothing about the number of types changes what the insert does."
explain: "Two types means the compiler knows which stage you are at, and neither carries a field that is a lie."
```

```quiz
id: what-sqlx-is-protecting
question: "`sqlx::query_as::<_, Event>(&format!(\"SELECT {COLUMNS} FROM event WHERE id = ?\"))` does not compile in sqlx 0.9. What is the compiler protecting?"
options:
  - text: "The line between the shape of a query, which is yours, and the values in it, which are bound; a `String` could have come from anywhere, so sqlx makes you assert it did not"
    correct: true
  - text: "The query has to be a `&'static str` so sqlx can cache the prepared statement forever"
    why: "Statement caching works on owned strings too. The bound that fails is `SqlSafeStr`, and its message is about injection, not caching."
  - text: "`format!` cannot be used inside a macro invocation"
    why: "`query_as` is a function here, not a macro, and `format!` is allowed anywhere an expression is."
  - text: "SQLite cannot prepare a statement whose text was built at runtime"
    why: "It can; every database driver does that. This is a rule sqlx added on top, in the type system."
explain: "`AssertSqlSafe` is the way to say the audit was done, and the query endpoint in a later lesson is where this service has to say it."
```

```quiz
id: how-often-the-migration-runs
question: "The program is run twice in the same directory. How many times does the `CREATE TABLE event` statement run?"
options:
  - text: "Once: sqlx records the migration in `_sqlx_migrations` and skips any version already in that table"
    correct: true
  - text: "Twice, but the second one is harmless because of IF NOT EXISTS"
    why: "There is no IF NOT EXISTS in the migration — a second run of that statement would be an error."
  - text: "Once per connection in the pool, so four times"
    why: "Migrations run once against the pool, not once per connection."
  - text: "Never, after the file exists; sqlx checks for the table"
    why: "sqlx does not look for the table. It reads its own migrations table, which is how a schema with many files stays in order."
explain: "And the checksum in that table is also what makes editing an applied migration an error rather than a silent divergence."
```

```quiz
id: default-features-false
question: "The sqlx dependency is written with `default-features = false` and four features chosen by hand. What does that avoid?"
options:
  - text: "A TLS stack and a second async runtime, which the defaults pull in and this service never uses"
    correct: true
  - text: "The macros, which would need a database at build time"
    correct: false
  - text: "The migration runner, which the service calls explicitly instead"
    correct: false
  - text: "Nothing in particular: it is a style choice about being explicit"
    correct: false
explain: "It is the habit worth keeping with this crate. Four named features compile faster, link smaller and leave nothing in the binary whose updates you then have to care about."
```

```quiz
id: events-db-appeared
question: "A file called `events.db` appears in whichever directory the command was run from. Who made it, and what decides where?"
options:
  - text: "The first `open`, because the URL ends in `mode=rwc` — and the path comes from `EVENTD_DB`, which falls back to a relative file name"
    correct: true
  - text: "The migration runner, which creates the database before applying the first file"
    correct: false
  - text: "sqlx, which always creates a database that is not there"
    correct: false
  - text: "The `CREATE TABLE` in the migration, which SQLite answers by making the file"
    correct: false
explain: "A relative path means the service's data follows the working directory, which is a surprise the first time it is started from somewhere else. The environment variable is the one knob that fixes it."
```

```task
id: counts-by-level
title: How many of each
goal: |
  Add a `counts` command: `eventd counts` prints one line per level, the level and how many events have it, in alphabetical order of level and with a single space between the two.

  - The counting is the database's work, not Rust's: one `GROUP BY` statement, not a `list` followed by a loop.
  - It goes in the store as a function of its own — `counts(pool) -> Result<Vec<(String, i64)>, sqlx::Error>` — and `main` only prints what it gets back.
hints:
  - "A query that returns two columns can be read as a tuple: `sqlx::query_as::<_, (String, i64)>(…)`."
  - "`SELECT level, count(*) FROM event GROUP BY level ORDER BY level` is the whole statement, and it takes no bound values."
  - "In `main`, one more arm: `[\"counts\"] => { … }`, with a loop printing `{level} {n}`."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
checks:
  - name: three events, two levels
    run: |
      @include shared/lib.sh
      build_eventd || exit 0
      $b add error api 'the disk is full' 900 > /dev/null
      $b add warn db 'slow query' > /dev/null
      $b add error api 'the disk is full again' 900 > /dev/null
      $b counts
    expect: |
      error 2
      warn 1
    timeout: 300
  - name: the database does the counting
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/eventd || exit 1
      grep -c -i 'group by' src/store.rs
    expect: |
      1
    timeout: 60
solution: |
  cd /home/learner/lab/eventd
  cat > src/store.rs <<'RS'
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

  /// How many events there are of each level, by level.
  pub async fn counts(pool: &SqlitePool) -> Result<Vec<(String, i64)>, sqlx::Error> {
      sqlx::query_as::<_, (String, i64)>(
          "SELECT level, count(*) FROM event GROUP BY level ORDER BY level",
      )
      .fetch_all(pool)
      .await
  }
  RS
  cat > src/main.rs <<'RS'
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
          ["list"] => {
              for e in store::list(&pool, 20).await? {
                  println!("{}", line(&e));
              }
          }
          ["counts"] => {
              for (level, n) in store::counts(&pool).await? {
                  println!("{level} {n}");
              }
          }
          ["get", id] => {
              let id: i64 = id.parse().unwrap_or(0);
              match store::one(&pool, id).await? {
                  Some(e) => println!("{}", line(&e)),
                  None => println!("no event {id}"),
              }
          }
          ["list", limit] => {
              for e in store::list(&pool, limit.parse().unwrap_or(20)).await? {
                  println!("{}", line(&e));
              }
          }
          ["serve"] | [] => {
              let app = http::router();
              let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
              println!("listening on {}", listener.local_addr().unwrap());
              axum::serve(listener, app).await.unwrap();
          }
          _ => println!("usage: eventd serve | add LEVEL SERVICE MESSAGE [BYTES] | list [LIMIT] | get ID | counts"),
      }
      Ok(())
  }
  RS
```

```task
id: events-of-one-service
title: Everything one service said
goal: |
  Add a `service` command: `eventd service NAME` prints the events whose `service` column is `NAME`, newest first, at most 20 of them, in the same one-line shape `list` uses.

  - A service with nothing to say prints nothing at all, and is not an error.
  - The name arrives from the command line, so it is bound, not pasted into the statement.
hints:
  - "`by_service(pool, service, limit)` beside `list` in the store, with `WHERE service = ?` in the statement and `.bind(service)` before `.bind(limit)`."
  - "The order of the binds is the order of the question marks, left to right."
  - "`main` gets one more arm: `[\"service\", name] => …`, printing each row with the same helper `list` uses."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
checks:
  - name: one service, newest first
    run: |
      @include shared/lib.sh
      build_eventd || exit 0
      $b add error api 'the disk is full' 900 > /dev/null
      $b add warn db 'slow query' > /dev/null
      $b add error api 'and again' 0 > /dev/null
      $b service api
      echo "--"
      $b service nothing
      echo "--"
    expect: |
      3 error api and again 0
      1 error api the disk is full 900
      --
      --
    timeout: 300
  - name: the name is bound, not pasted
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/eventd || exit 1
      grep -c 'service = ?' src/store.rs
    expect: |
      1
    timeout: 60
solution: |
  cd /home/learner/lab/eventd
  cat > src/store.rs <<'RS'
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

  /// The newest events of one service, at most `limit` of them.
  pub async fn by_service(
      pool: &SqlitePool,
      service: &str,
      limit: i64,
  ) -> Result<Vec<Event>, sqlx::Error> {
      sqlx::query_as::<_, Event>(
          "SELECT id, at, level, service, message, bytes
           FROM event WHERE service = ? ORDER BY id DESC LIMIT ?",
      )
      .bind(service)
      .bind(limit)
      .fetch_all(pool)
      .await
  }
  RS
  cat > src/main.rs <<'RS'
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
          ["list"] => {
              for e in store::list(&pool, 20).await? {
                  println!("{}", line(&e));
              }
          }
          ["service", name] => {
              for e in store::by_service(&pool, name, 20).await? {
                  println!("{}", line(&e));
              }
          }
          ["get", id] => {
              let id: i64 = id.parse().unwrap_or(0);
              match store::one(&pool, id).await? {
                  Some(e) => println!("{}", line(&e)),
                  None => println!("no event {id}"),
              }
          }
          ["list", limit] => {
              for e in store::list(&pool, limit.parse().unwrap_or(20)).await? {
                  println!("{}", line(&e));
              }
          }
          ["serve"] | [] => {
              let app = http::router();
              let listener = tokio::net::TcpListener::bind("127.0.0.1:3000").await.unwrap();
              println!("listening on {}", listener.local_addr().unwrap());
              axum::serve(listener, app).await.unwrap();
          }
          _ => println!("usage: eventd serve | add LEVEL SERVICE MESSAGE [BYTES] | list [LIMIT] | get ID | service NAME"),
      }
      Ok(())
  }
  RS
```
