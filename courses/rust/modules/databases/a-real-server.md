---
id: a-real-server
title: "A real server"
summary: "SQLite is a file your program opens. PostgreSQL is a program your program talks to, and almost everything you have learned survives the move: the same crate, the same macros, the same migrations folder. This lesson ports `store` to the server running on this machine and then works through what changed — numbered placeholders, an id that comes back from the insert, a count the macro will not promise is there, bind types nothing can coerce, two writers that no longer block each other, and a column the server fills in for you."
minutes: 60
objectives:
  - "Reach the PostgreSQL server on this machine with `psql` and with sqlx"
  - "Build a package against the `postgres` driver, with its own database and migrations"
  - "Write numbered placeholders, and get an inserted row's id back with RETURNING"
  - "Say which environment the macro reads and which one the program reads"
  - "Read the nullability PostgreSQL reports, and override it when you know better"
  - "Say what two concurrent writers do here that they could not do in SQLite"
  - "Set a pool's size, and say why a server cares"
sources:
  - title: "PostgreSQL, Connection strings"
    url: https://www.postgresql.org/docs/18/libpq-connect.html#LIBPQ-CONNSTRING
  - title: "PostgreSQL, INSERT and its RETURNING clause"
    url: https://www.postgresql.org/docs/18/sql-insert.html
  - title: "PostgreSQL, Identity columns"
    url: https://www.postgresql.org/docs/18/ddl-identity.html
  - title: "PostgreSQL, Explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
  - title: "sqlx, Macro sqlx::query"
    url: https://docs.rs/sqlx/0.9.0/sqlx/macro.query.html
resources:
  - title: "PostgreSQL, Client authentication"
    url: https://www.postgresql.org/docs/18/client-authentication.html
    kind: reference
    note: "How a server decides who may connect. This machine's cluster trusts anyone who reaches it, because nothing outside the machine can."
  - title: "PostgreSQL, Error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
    kind: reference
    note: "The five-character codes this lesson prints — 23502, 55P03 — and every other one, by name."
  - title: "sqlx, Pool configuration"
    url: https://docs.rs/sqlx/0.9.0/sqlx/pool/struct.PoolOptions.html
    kind: docs
    note: "Every knob behind `PgPoolOptions`: the lifetimes, timeouts and test-before-acquire the last section only names."
---

## The server that was all along

Everything so far has been a file. A database server is a program instead, started before yours and still running after it, and this machine has one:

```console runnable
$ pg_isready -h 127.0.0.1
127.0.0.1:5432 - accepting connections
$ psql -h 127.0.0.1 -d learner -tAc "select version()"
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
```

`pg_isready` asks the server whether it is listening and says so without logging in. The second command does log in: `-h 127.0.0.1` because this cluster's socket file sits with its data rather than in the shared place a client looks by default, `-d learner` names a database, `-tAc` asks for one bare value, and what comes back is the server's own version string.

Two words about this particular cluster, which the Rust add-on starts for you: the learner is its superuser, and it listens only on 127.0.0.1, where nothing outside this machine can reach it. That is why no password appears anywhere in this lesson. A server anyone else can reach needs the other half of this story, and the Client authentication page in the resources is where it lives.

## A package that talks to a server

The crate is the same crate. The driver is not:

```console runnable
$ cargo new pgstore
    Creating binary (application) `pgstore` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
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
] }
tokio = { version = "1.53.3", features = ["full"] }
```

`postgres` in place of `sqlite`, and the rest is unchanged: the Tokio runtime, the macros, the migration runner. One package can have both drivers, and a program that wants to work against either keeps `sqlx::Any` for the job — but the compile-time macros check against exactly one database, so a package that uses them picks a side.

## A database of its own

A SQLite database is a file you name in the URL. A PostgreSQL database is a name inside a server you reach over the network, and the URL carries the host and the user as well:

```console runnable
$ cat .env
DATABASE_URL=postgres://learner@127.0.0.1:5432/store
$ sqlx database create
$ psql -h 127.0.0.1 -d store -c "\conninfo"
      Connection Information
      Parameter       |   Value   
----------------------+-----------
 Database             | store
 Client User          | learner
 Host                 | 127.0.0.1
 Server Port          | 5432
 Options              | 
 Protocol Version     | 3.0
 Password Used        | false
 GSSAPI Authenticated | false
 Backend PID          | 177696
 SSL Connection       | false
 Superuser            | on
 Hot Standby          | off
(12 rows)

$ psql -h 127.0.0.1 -d store -c "\dt"
Did not find any tables.
```

`sqlx database create` reads the same `.env` the macros read and makes the database if it is not there, which is why the next lesson's scripts can run it without caring whether they have run before. The client program `createdb` does the same thing and fails when the database exists, which is sometimes what you want.

`\conninfo` is psql's answer to where am I: the database, the user, the host and port, and whether the connection used a password or TLS. `\dt` lists tables and there are none yet, because a new database really is new — nothing is carried over from `learner`.

## The schema, in the server's types

The migrations folder works exactly as it did. The SQL inside it is PostgreSQL's:

```console runnable
$ cat migrations/20260101000000_create_event.sql
CREATE TABLE event (
    id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    level   text NOT NULL,
    message text NOT NULL
);
$ sqlx migrate run
Applied 20260101000000/migrate create event (1.802458ms)
$ psql -h 127.0.0.1 -d store -c "\d event"
                          Table "public.event"
 Column  |  Type  | Collation | Nullable |           Default            
---------+--------+-----------+----------+------------------------------
 id      | bigint |           | not null | generated always as identity
 level   | text   |           | not null | 
 message | text   |           | not null | 
Indexes:
    "event_pkey" PRIMARY KEY, btree (id)
```

Three differences worth naming. `bigint GENERATED ALWAYS AS IDENTITY` is the standard way to say the server assigns the id and the application may not: SQLite's `INTEGER PRIMARY KEY` meant the same thing by being an alias for the hidden rowid. `text` has no length limit here and no affinity either — it is a string type, and nothing else goes in it. And `psql -c "\d event"` prints the table as the server understands it, which is the authority this lesson keeps returning to: the macro asks the same server the same question while your code compiles.

## Where the question marks went

The first thing the compiler will tell you is that the placeholders changed:

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    sqlx::query!("INSERT INTO event (level, message) VALUES (?, ?)", "warn", "hi")
        .execute(&pool)
        .await?;
    Ok(())
}
$ cargo build 2>&1 | head -8
   Compiling pgstore v0.1.0 (/home/learner/lab/pgstore)
error: error returned from database: syntax error at or near "," at line 1236
 --> src/main.rs:6:5
  |
6 |     sqlx::query!("INSERT INTO event (level, message) VALUES (?, ?)", "warn", "hi")
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: this error originates in the macro `$crate::sqlx_macros::expand_query` which comes from the expansion of the macro `sqlx::query` (in Nightly builds, run with -Z macro-backtrace for more info)
```

PostgreSQL numbers its parameters — `$1`, `$2` — and does not accept `?` at all. What makes this error worth looking at twice is where it came from: there is no SQL parser in sqlx deciding this. The macro sent the statement to the server to be prepared, the server answered with a syntax error, and the macro reported it at the span of the macro call. The database checked your Rust, through the compiler.

## The id the insert gives back

The next thing to go is the SQLite-shaped way of learning which row you just wrote:

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let done = sqlx::query!(
        "INSERT INTO event (level, message) VALUES ($1, $2)",
        "warn",
        "hi"
    )
    .execute(&pool)
    .await?;
    println!("event {}", done.last_insert_rowid());
    Ok(())
}
$ cargo build 2>&1 | head -9
   Compiling pgstore v0.1.0 (/home/learner/lab/pgstore)
error[E0599]: no method named `last_insert_rowid` found for struct `PgQueryResult` in the current scope
  --> src/main.rs:13:31
   |
13 |     println!("event {}", done.last_insert_rowid());
   |                               ^^^^^^^^^^^^^^^^^ method not found in `PgQueryResult`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `pgstore` (bin "pgstore") due to 1 previous error
```

There is no rowid here, so `PgQueryResult` has no method for one. PostgreSQL's answer is better: ask the insert to return whatever you want from the row it wrote.

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let url = std::env::var("DATABASE_URL").expect("DATABASE_URL is not set");
    let pool = PgPool::connect(&url).await?;
    let id = sqlx::query_scalar!(
        "INSERT INTO event (level, message) VALUES ($1, $2) RETURNING id",
        "warn",
        "the disk is filling up"
    )
    .fetch_one(&pool)
    .await?;
    println!("event {id}");
    Ok(())
}
$ cargo run -q 2>&1

thread 'main' (177745) panicked at src/main.rs:5:45:
DATABASE_URL is not set: NotPresent
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ export DATABASE_URL=postgres://learner@127.0.0.1:5432/store
$ cargo run -q 2>&1
event 1
```

`RETURNING id` turns the insert into something that yields a row, so `query_scalar!` fetches it like any other query, in one round trip and inside whatever transaction the insert is in. It works for any column, including the ones with defaults — `RETURNING id, at` would hand back the timestamp the server chose.

The failed run in the middle is the other half of this lesson's environment story. The `.env` file is read by the macros, while your program is being compiled. It is not read by your program, which is why the first run panicked with no `DATABASE_URL` in its environment at all. The two are separate on purpose: the database your queries are checked against is a developer's database, and the one the program connects to in production belongs to whoever runs it. Programs that want `.env` at runtime too pull in a crate like dotenvy and say so explicitly.

## Counting, and the column that might be null

An aggregate is where PostgreSQL's nullability reporting and SQLite's part ways:

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let n: () = sqlx::query_scalar!("SELECT count(*) FROM event")
        .fetch_one(&pool)
        .await?;
    Ok(())
}
$ cargo build 2>&1 | head -16
   Compiling pgstore v0.1.0 (/home/learner/lab/pgstore)
error[E0308]: mismatched types
 --> src/main.rs:6:17
  |
6 |       let n: () = sqlx::query_scalar!("SELECT count(*) FROM event")
  |  ____________--___^
  | |            |
  | |            expected due to this
7 | |         .fetch_one(&pool)
8 | |         .await?;
  | |_______________^ expected `()`, found `Option<i64>`
  |
  = note: expected unit type `()`
                  found enum `Option<i64>`

For more information about this error, try `rustc --explain E0308`.
```

`count(*)` can never be null — it is a count. But what sqlx knows about a column is what the server tells it when the statement is prepared, and for an expression PostgreSQL reports nothing at all, so the macro takes the safe side and gives you an `Option`. SQLite answered the same question with a type and no doubt, and the same code there gave a plain `i64`. Nothing is wrong; the two servers describe their results differently.

Three ways to deal with it, two of which work:

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let plain = sqlx::query_scalar!("SELECT count(*) FROM event")
        .fetch_one(&pool)
        .await?;
    println!("plain     {plain:?}");
    let filled = sqlx::query_scalar!("SELECT coalesce(count(*), 0) FROM event")
        .fetch_one(&pool)
        .await?;
    println!("coalesce  {filled:?}");
    let told = sqlx::query_scalar!(r#"SELECT count(*) AS "n!" FROM event"#)
        .fetch_one(&pool)
        .await?;
    println!("told      {told}");
    Ok(())
}
$ cargo run -q 2>&1
plain     Some(1)
coalesce  Some(1)
told      1
```

`coalesce` is the one that does not help: it is an expression too, and the answer is just as unknown to the macro. The one that does is the suffix on the column alias. In a macro's SQL, an alias ending in `!` tells sqlx the column is not null whatever the server says, and the field or scalar comes out as a plain `i64`. Its mirror image is `?`, which forces an `Option` on a column the server swore was there, and the pair of them are the escape hatch for every case where you know the shape of your data better than the database's own description does. Use `!` when the SQL makes it impossible — a count, an aggregate with no GROUP BY, a literal — and read it, when you meet it in someone else's code, as a promise the author made.

## Nothing to hide a wrong type behind

The last lesson on SQLite ended with type affinity: a column declared TEXT accepted a number, stored it as a number, and nothing complained until something read it back. Here the same mistake stops at the compiler:

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let level = 7;
    sqlx::query!("INSERT INTO event (level, message) VALUES ($1, $2)", level, "hi")
        .execute(&pool)
        .await?;
    Ok(())
}
$ cargo build 2>&1 | head -11
   Compiling pgstore v0.1.0 (/home/learner/lab/pgstore)
error[E0308]: mismatched types
 --> src/main.rs:7:72
  |
7 |     sqlx::query!("INSERT INTO event (level, message) VALUES ($1, $2)", level, "hi")
  |                                                                        ^^^^^
  |                                                                        |
  |                                                                        expected `&str`, found integer
  |                                                                        expected due to the type of this binding

For more information about this error, try `rustc --explain E0308`.
```

The macro knows `level` is `text`, so the parameter's Rust type is `&str`, and an integer is simply the wrong type to pass. The server is as strict at runtime as the macro is at compile time: a NOT NULL column given nothing is an error with a number on it.

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let level: Option<&str> = None;
    let e = sqlx::query!("INSERT INTO event (level, message) VALUES ($1, $2)", level, "hi")
        .execute(&pool)
        .await
        .unwrap_err();
    println!("{e}");
    if let Some(db) = e.as_database_error() {
        println!("code {:?}", db.code());
    }
    Ok(())
}
$ cargo run -q 2>&1
error returned from database: null value in column "level" of relation "event" violates not-null constraint at line 2213
code Some("23502")
```

23502 is PostgreSQL's not-null violation, and the five-character code is the thing to match on in code, as 787 was in SQLite. The message tells you which column and which table; the code tells your program what kind of problem it is, without reading English.

## Two writers

This is the part that cannot be done with a file. In SQLite, the second writer waited for its busy timeout and then failed with code 5, because one writer owns the whole database. Here:

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let mut a = pool.begin().await?;
    let mut b = pool.begin().await?;
    sqlx::query!("INSERT INTO event (level, message) VALUES ($1, $2)", "warn", "from a")
        .execute(&mut *a)
        .await?;
    sqlx::query!("INSERT INTO event (level, message) VALUES ($1, $2)", "warn", "from b")
        .execute(&mut *b)
        .await?;
    println!("both wrote, neither waited");
    a.commit().await?;
    b.commit().await?;
    println!("both committed");
    Ok(())
}
$ cargo run -q 2>&1
both wrote, neither waited
both committed
```

Two transactions, two connections out of the pool, two inserts, no waiting, both committed. PostgreSQL locks rows, not databases, and these were different rows. That is what a server buys: writers that do not take turns.

They still take turns for the same row:

```console runnable
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let mut a = pool.begin().await?;
    let id = sqlx::query_scalar!(r#"SELECT min(id) AS "id!" FROM event"#)
        .fetch_one(&mut *a)
        .await?;
    sqlx::query!("UPDATE event SET level = 'error' WHERE id = $1", id)
        .execute(&mut *a)
        .await?;
    println!("a holds row {id}");
    let mut b = pool.begin().await?;
    sqlx::query("SET LOCAL lock_timeout = '500ms'")
        .execute(&mut *b)
        .await?;
    let started = std::time::Instant::now();
    match sqlx::query!("UPDATE event SET level = 'warn' WHERE id = $1", id)
        .execute(&mut *b)
        .await
    {
        Ok(_) => println!("b wrote too"),
        Err(e) => {
            println!("b waited {:.1} s and gave up", started.elapsed().as_secs_f32());
            println!("{e}");
            if let Some(db) = e.as_database_error() {
                println!("code {:?}", db.code());
            }
        }
    }
    Ok(())
}
$ cargo run -q 2>&1
a holds row 1
b waited 0.5 s and gave up
error returned from database: canceling statement due to lock timeout at line 3437
code Some("55P03")
```

The first transaction updated the row and has not committed, so it holds that row's lock. The second one asks for the same row and waits — and would wait as long as it takes, which is why the example sets `lock_timeout` first: half a second, then give up. 55P03 is the code for an object that was locked, and the setting is `LOCAL`, so it lasts until the transaction ends and no further.

Waiting is not failure here, it is correctness: the two updates cannot both be right, so one of them is made to look at what the other did. What you choose is how long to wait and what to do next, and a timeout that turns a stall into an error your program can report beats a request that hangs until the client gives up.

## Types a file does not have

A server also brings types SQLite never had, and the first one everybody wants is a proper timestamp:

```console runnable
$ cat migrations/20260101000001_when.sql
ALTER TABLE event ADD COLUMN at timestamptz NOT NULL DEFAULT now();
$ sqlx migrate run
Applied 20260101000001/migrate when (38.879541ms)
$ cat src/main.rs
use sqlx::PgPool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPool::connect(&std::env::var("DATABASE_URL").unwrap()).await?;
    let row = sqlx::query!("SELECT id, at FROM event ORDER BY id LIMIT 1")
        .fetch_one(&pool)
        .await?;
    println!("{} {:?}", row.id, row.at);
    Ok(())
}
$ cargo build 2>&1 | head -8
   Compiling pgstore v0.1.0 (/home/learner/lab/pgstore)
error: SQLx feature `time` required for type TIMESTAMPTZ of column #2 ("at")
 --> src/main.rs:6:15
  |
6 |     let row = sqlx::query!("SELECT id, at FROM event ORDER BY id LIMIT 1")
  |               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: this error originates in the macro `$crate::sqlx_macros::expand_query` which comes from the expansion of the macro `sqlx::query` (in Nightly builds, run with -Z macro-backtrace for more info)
$ sed -n "/^sqlx/,/^]/p" Cargo.toml
sqlx = { version = "0.9.0", default-features = false, features = [
    "runtime-tokio",
    "postgres",
    "macros",
    "migrate",
    "chrono",
] }
$ cargo run -q 2>&1
1 2026-10-17T06:47:04.250900Z
```

`timestamptz` is an instant with a time zone attached, and `DEFAULT now()` means the server fills it in — the row's time is the database's clock, not the clock of whichever machine ran the insert. The compile error is the interesting part: sqlx will not map that type to anything until you tell it which date and time crate to use. The message names one of them; the feature this course turns on is the other, `chrono`, and with it the column comes back as a `DateTime<Utc>` that you can format, compare and subtract.

You do not need chrono in your own dependencies to hold the value, since sqlx re-exports the types it maps under `sqlx::types`. You do need it the moment you want to build a timestamp of your own.

## The program, ported

Put together, the store program on a server differs from the file version in four lines of SQL and one line of setup:

```console runnable
$ psql -h 127.0.0.1 -d store -c "TRUNCATE event RESTART IDENTITY"
TRUNCATE TABLE
$ cat src/main.rs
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
$ cargo run -q -- add warn "the disk is filling up"
event 1
$ cargo run -q -- add error "the disk is full"
event 2
$ cargo run -q -- list
  1 warn  the disk is filling up
  2 error the disk is full
$ cargo run -q -- count
2 events
```

The migration runner is unchanged, `query_as!` is unchanged, the match on arguments is unchanged. What changed is the placeholders, the id that comes back from RETURNING, the count's alias, and the URL coming out of the environment. A service — the kind [[web-services]] builds — keeps the pool in its state and shares it across requests, and the shape of this program is already most of the way there.

## Connections are not free

A pool against a file is a convenience. A pool against a server is a budget:

```console runnable
$ cat src/main.rs
use sqlx::postgres::PgPoolOptions;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = PgPoolOptions::new()
        .max_connections(3)
        .connect(&std::env::var("DATABASE_URL").unwrap())
        .await?;
    let mut held = Vec::new();
    for _ in 0..3 {
        held.push(pool.acquire().await?);
    }
    let n = sqlx::query_scalar!(
        r#"SELECT count(*) AS "n!" FROM pg_stat_activity WHERE datname = current_database()"#
    )
    .fetch_one(&mut *held[0])
    .await?;
    println!("{n} connections to the database");
    println!("the pool holds {} of them, {} idle", pool.size(), pool.num_idle());
    Ok(())
}
$ cargo run -q 2>&1
3 connections to the database
the pool holds 3 of them, 0 idle
```

Every connection in the pool is a backend process on the server, with its own memory, and the server has a hard limit on how many may exist. A hundred application instances with ten connections each will exhaust a default PostgreSQL long before they exhaust the machine, which is why `max_connections` is the first thing to set on a real deployment, and why a busy service in front of a small server puts a connection pooler between them.

`pool.size()` is how many connections exist, and `num_idle()` how many of them are free right now; a pool that is always at its maximum with nothing idle is the shape of a service that is waiting on its database.

```quiz
id: who-rejects-the-question-mark
question: "A `query!` with `?` placeholders against PostgreSQL fails to compile with a syntax error. Who produced that error?"
options:
  - text: "The server: the macro asked it to prepare the statement, and it answered with the syntax error"
    correct: true
  - text: "sqlx: it parses the SQL and knows which placeholder style each database uses"
    correct: false
  - text: "The `?` operator: it is being applied to something that is not a `Result`"
    correct: false
  - text: "Cargo, when it read `DATABASE_URL` from the `.env` file"
    correct: false
explain: "The compile-time macros connect to the database named by `DATABASE_URL` and ask it to prepare the statement. Everything they report — unknown columns, wrong parameter counts, syntax — comes from that answer, which is why the message is in the database's own words and why the right database has to be reachable while you build."
```

```quiz
id: why-count-is-an-option
question: "On PostgreSQL, `query_scalar!(\"SELECT count(*) FROM event\")` gives an `Option<i64>`, though a count can never be null. What is the fix?"
options:
  - text: "Alias the column with a `!` suffix — `count(*) AS \"n!\"` — which tells the macro the column is not null"
    correct: true
  - text: "Wrap it in `coalesce(count(*), 0)`, which the macro reads as not null"
    correct: false
  - text: "Call `.unwrap()`; there is no way to tell the macro anything about a column"
    correct: false
  - text: "Declare the binding as `i64`; the macro follows the declared type"
    correct: false
explain: "`coalesce` is an expression as well, and just as unknown — the capture in this lesson shows it coming back as an `Option` too. `unwrap` works but throws away the chance to say so once, in the SQL. Declaring the type does not help: the macro generates the field's type, it does not read yours."
```

```quiz
id: two-writers-on-a-server
question: "Two transactions insert different rows at the same time. In SQLite the second waited for its busy timeout and failed; on PostgreSQL both commit. Why?"
options:
  - text: "PostgreSQL locks the rows a transaction touches, so transactions touching different rows never meet"
    correct: true
  - text: "PostgreSQL runs each transaction on its own copy of the table and merges them at commit"
    correct: false
  - text: "The pool serialised them, so they were never really concurrent"
    correct: false
  - text: "The inserts were in the same transaction, since both came from one pool"
    correct: false
explain: "Granularity is the whole difference. One SQLite writer holds the database; a PostgreSQL writer holds the rows it wrote. Two transactions that touch the same row still take turns — the second waits for the first to commit or roll back, which is what the `lock_timeout` example in this lesson shows."
```

```quiz
id: returning-id
question: "On PostgreSQL there is no `last_insert_rowid`. How does the program learn the id of the row it just inserted?"
options:
  - text: "`RETURNING id` on the insert, read with `query_scalar!` — one round trip, and inside whatever transaction the insert is in"
    correct: true
  - text: "A second query for `max(id)`, run straight after the insert"
    correct: false
  - text: "`PgQueryResult::last_insert_id`, the driver's equivalent"
    correct: false
  - text: "The sequence behind the identity column, read with `currval`"
    correct: false
explain: "RETURNING works for any column, or for the whole row, which makes it the answer to more than ids: an insert that needs to know what defaults the server filled in asks for them the same way."
```

```quiz
id: env-at-build-not-at-run
question: "The `.env` beside `Cargo.toml` holds `DATABASE_URL`, the crate compiles, and then the program fails at start-up because it cannot connect. Why?"
options:
  - text: "The file is read by the macros while the crate is compiling; the running program reads its own environment, and nothing put the variable there"
    correct: true
  - text: "The URL in the file is for a different database than the one the program opens"
    correct: false
  - text: "The macros consumed the variable, so it is gone by run time"
    correct: false
  - text: "`.env` is read at run time but only from the current directory, and the binary was run from elsewhere"
    correct: false
explain: "Two moments, two readers. The database the macros ask at build time and the database the program opens are separate decisions, and a program that assumes they are the same one is a surprise waiting for a deployment."
```

```quiz
id: pool-is-a-budget
question: "Against a server, what is the pool's maximum size actually spending?"
options:
  - text: "Backend processes: each connection is one on the server, with its own memory, and the server has a hard limit on how many may exist at once"
    correct: true
  - text: "Memory in your process, which is why the number should be small"
    correct: false
  - text: "File handles on the machine running the program, and nothing else"
    correct: false
  - text: "Nothing: idle connections cost the server nothing until a statement is sent"
    correct: false
explain: "A hundred application instances with ten connections each is a thousand backends, and the server will refuse long before that. `pool.size()` and `num_idle()` are how a running service says which side of the budget it is on."
```

```task
id: the-last-few
title: The last few events
goal: |
  Give `pgstore` a command `pgstore recent N` that prints the N newest events, newest first, in the same three-column shape `pgstore list` uses.

  The `at` column the lesson added is what newest means. A number that is not a number can fall back to 10 rather than crash.
hints:
  - "`ORDER BY at DESC, id DESC` — two events written in the same instant need the id to break the tie."
  - "`LIMIT $1` takes a bind like any other parameter, and its Rust type is `i64`."
  - "`let how_many: i64 = how_many.parse().unwrap_or(10);` turns the argument into one."
  - "The row type is the `Event` struct the program already has, so `query_as!` fills it."
folder: /home/learner/lab/pgstore
setup: |
  @include shared/lib.sh
  store_pg recent '"by-level"'
checks:
  - name: the two newest, then more than there are
    run: |
      @include shared/lib.sh
      fresh_pg || exit 0
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      $b add info "the disk is fine"
      $b recent 2
      echo --
      $b recent 10
    expect: |
      event 1
      event 2
      event 3
        3 info  the disk is fine
        2 error the disk is full
      --
        3 info  the disk is fine
        2 error the disk is full
        1 warn  disk is filling up
    timeout: 300
solution: |
  cd /home/learner/lab/pgstore
  cat > src/main.rs <<'RS'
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
          ["recent", how_many] => {
              let how_many: i64 = how_many.parse().unwrap_or(10);
              let events = sqlx::query_as!(
                  Event,
                  "SELECT id, level, message FROM event ORDER BY at DESC, id DESC LIMIT $1",
                  how_many
              )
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
              println!("{} events", n.unwrap_or(0));
          }
          _ => println!("usage: pgstore add LEVEL MESSAGE | pgstore list | pgstore recent N | pgstore count"),
      }
      Ok(())
  }
  RS
```

```task
id: how-many-of-each
title: How many of each
goal: |
  Give `pgstore` a command `pgstore by-level` that prints one line per level — the level, a space, and how many events have it — in alphabetical order by level.

  One query, grouped in the database. The count is a column the macro will want an opinion about.
hints:
  - "`SELECT level, count(*) AS events FROM event GROUP BY level ORDER BY level`."
  - "`query!` is enough — the generated struct has a `level` field and an `events` field."
  - "The count arrives as an `Option<i64>`, since it is an expression: print it with `unwrap_or(0)`."
  - "Aliasing it with the `!` suffix instead, as the lesson does, makes it an `i64`."
folder: /home/learner/lab/pgstore
setup: |
  @include shared/lib.sh
  store_pg recent '"by-level"'
checks:
  - name: one line per level, in order
    run: |
      @include shared/lib.sh
      fresh_pg || exit 0
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      $b add warn "disk is filling up again"
      $b by-level
    expect: |
      event 1
      event 2
      event 3
      error 1
      warn 2
    timeout: 300
  - name: the grouping is the database's work
    run: |
      @include shared/lib.sh
      grep -qi 'group by' /home/learner/lab/pgstore/src/main.rs && echo grouped || echo "no GROUP BY in the source"
    expect: |
      grouped
    timeout: 120
solution: |
  cd /home/learner/lab/pgstore
  cat > src/main.rs <<'RS'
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
          ["by-level"] => {
              let levels = sqlx::query!(
                  "SELECT level, count(*) AS events FROM event GROUP BY level ORDER BY level"
              )
              .fetch_all(&pool)
              .await?;
              for l in &levels {
                  println!("{} {}", l.level, l.events.unwrap_or(0));
              }
          }
          ["count"] => {
              let n = sqlx::query_scalar!("SELECT count(*) FROM event")
                  .fetch_one(&pool)
                  .await?;
              println!("{} events", n.unwrap_or(0));
          }
          _ => println!("usage: pgstore add LEVEL MESSAGE | pgstore list | pgstore by-level | pgstore count"),
      }
      Ok(())
  }
  RS
```
