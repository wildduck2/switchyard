---
id: other-drivers
title: "Other drivers"
summary: "sqlx is not the only way to reach a database from Rust, and the two other libraries people reach for are built on opposite ideas. rusqlite is SQLite itself, synchronous, with the C library compiled into your binary and no opinion whatsoever about your SQL. diesel never lets you write SQL at all: the query is Rust, built from a schema file, checked by the type system and printed back to you on request. This lesson puts both over the same file, shows what each catches and what each lets through, and ends with the three of them side by side so the choice is yours on purpose."
minutes: 50
objectives:
  - "Read and write a SQLite database with rusqlite: `execute`, `prepare`, `query_map` and `params`"
  - "Say which SQLite your program runs, and what bundling it means"
  - "Use `optional()` for a row that may not exist, and rusqlite's transactions"
  - "Say why a blocking driver needs `spawn_blocking` in an async program, and what the compiler says first"
  - "Build a query with diesel's DSL, and print the SQL it will send"
  - "Say where diesel's checking comes from, and what it cannot catch"
  - "Choose between sqlx, rusqlite and diesel for a given program"
sources:
  - title: "rusqlite, Crate documentation"
    url: https://docs.rs/rusqlite/0.39.0/rusqlite/
  - title: "rusqlite, OptionalExtension"
    url: https://docs.rs/rusqlite/0.39.0/rusqlite/trait.OptionalExtension.html
  - title: "diesel, Getting started"
    url: https://diesel.rs/guides/getting-started
  - title: "diesel, The table! macro"
    url: https://docs.rs/diesel/2.3.14/diesel/macro.table.html
  - title: "Tokio, spawn_blocking"
    url: https://docs.rs/tokio/1.53.3/tokio/task/fn.spawn_blocking.html
resources:
  - title: "diesel, All about inserts"
    url: https://diesel.rs/guides/all-about-inserts
    kind: guide
    note: "The insert side of the DSL in full: batches, defaults, upserts and what RETURNING needs on each backend."
  - title: "rusqlite, Types and conversions"
    url: https://docs.rs/rusqlite/0.39.0/rusqlite/types/index.html
    kind: docs
    note: "Which Rust types map to which SQLite types, and how to add a mapping of your own."
  - title: "SQLite, How SQLite is tested"
    url: https://www.sqlite.org/testing.html
    kind: article
    note: "Why the library compiled into your binary is one of the most heavily tested pieces of software you will ever link against."
---

## Three libraries, one file

Everything so far in this module has been sqlx. It is a good default — async, the SQL stays SQL, and the compiler checks it against a real database — but it is one of three answers the Rust ecosystem has to this problem, and the other two are worth knowing by sight.

This lesson works in a new package with both of them:

```console runnable
$ cargo new drivers
    Creating binary (application) `drivers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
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
$ cargo tree --depth 1
drivers v0.1.0 (/home/learner/lab/drivers)
├── diesel v2.3.14
├── rusqlite v0.39.0
└── tokio v1.53.3
```

`rusqlite` is a wrapper over SQLite's C library, and `bundled` means that library is compiled from source as part of your build rather than linked from the machine. `diesel` is a query builder and ORM whose SQLite backend goes through the same C library; the second feature switches on the RETURNING clause, which SQLite gained in 3.35 and diesel will not use unless you promise the database is new enough. Tokio is there for one section near the end.

## rusqlite

The first program is the whole library in miniature:

```console runnable
$ cat src/main.rs
use rusqlite::{Connection, params};

/// One row of `event`.
#[derive(Debug)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

fn main() -> Result<(), rusqlite::Error> {
    println!("SQLite {}", rusqlite::version());
    let conn = Connection::open("store.db")?;
    conn.execute(
        "CREATE TABLE IF NOT EXISTS event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        )",
        [],
    )?;
    let n = conn.execute(
        "INSERT INTO event (level, message) VALUES (?1, ?2)",
        params!["warn", "the disk is filling up"],
    )?;
    println!("{n} row, id {}", conn.last_insert_rowid());
    let mut stmt = conn.prepare("SELECT id, level, message FROM event ORDER BY id")?;
    let events = stmt.query_map([], |row| {
        Ok(Event {
            id: row.get(0)?,
            level: row.get(1)?,
            message: row.get(2)?,
        })
    })?;
    for e in events {
        let e = e?;
        println!("{:>3} {:<5} {}", e.id, e.level, e.message);
    }
    Ok(())
}
$ cargo run -q 2>&1
SQLite 3.51.3
1 row, id 1
  1 warn  the disk is filling up
```

`Connection::open` takes a path, not a URL, and there is no pool and no await — this is the C library, called directly, on this thread. `execute` runs a statement that returns no rows and gives back the number it changed. `params!` builds the bind list, numbered `?1`, `?2` in SQLite's own style. For rows, `prepare` compiles the statement and `query_map` runs it, handing each row to a closure that builds whatever you want out of it; `row.get(0)` takes a column by position, and `row.get("level")` by name.

The closure returns a `Result`, and so does every row of the iterator, which is why the loop unwraps each one. It is more typing than `query_as!`, and in exchange there is no macro, no build-time database and no async runtime anywhere near it.

## Its own SQLite

The first line of that output is worth a second look. The program printed 3.51.3; the `sqlite3` program on this machine is older:

```console runnable
$ sqlite3 --version
3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
```

With the `bundled` feature your binary carries its own copy of SQLite, compiled with your program. Nothing at run time has to have SQLite installed, the version is pinned by your lockfile, and two machines cannot disagree about it. The cost is build time, a C compiler in your build environment, and the responsibility of updating it yourself when SQLite fixes something. Without the feature, rusqlite links the system's library and inherits whatever the machine has — which is the right choice on a distribution that patches SQLite for you, and the wrong one in a container you want reproducible.

## Nothing checks the SQL

Here is what you give up by leaving sqlx behind:

```console runnable
$ cat src/main.rs
use rusqlite::Connection;

fn main() -> Result<(), rusqlite::Error> {
    let conn = Connection::open("store.db")?;
    let level: i64 = conn.query_row("SELECT level FROM event WHERE id = 1", [], |row| row.get(0))?;
    println!("{level}");
    Ok(())
}
$ cargo run -q 2>&1
Error: InvalidColumnType(0, "level", Text)
```

The SQL is a string. Nothing read it while the program compiled, nothing compared it against a database, and the type the row is read into is whatever the call site asked for. Ask for an `i64` where the column holds text and the mistake surfaces at run time, as an error value with the column's real type in it — `InvalidColumnType`, column 0, named level, holding Text.

An error is a fine thing for a program to handle. The point is only when you find out: with `query!` the build fails on your machine, and here the test suite has to be the thing that catches it. Write tests that run every query.

## A transaction, and a row that might not be there

Two more pieces and you can write real programs with it:

```console runnable
$ cat src/main.rs
use rusqlite::{Connection, OptionalExtension, params};

fn main() -> Result<(), rusqlite::Error> {
    let mut conn = Connection::open("store.db")?;
    let tx = conn.transaction()?;
    tx.execute(
        "INSERT INTO event (level, message) VALUES (?1, ?2)",
        params!["error", "the disk is full"],
    )?;
    tx.commit()?;
    let two: Option<String> = conn
        .query_row("SELECT message FROM event WHERE id = ?1", [2], |row| {
            row.get(0)
        })
        .optional()?;
    println!("{two:?}");
    let missing: Option<String> = conn
        .query_row("SELECT message FROM event WHERE id = ?1", [99], |row| {
            row.get(0)
        })
        .optional()?;
    println!("{missing:?}");
    Ok(())
}
$ cargo run -q 2>&1
Some("the disk is full")
None
```

`conn.transaction()` borrows the connection mutably and gives a `Transaction`, which rolls back when dropped and commits when told — the same shape as sqlx's, without the await. And `query_row` expects exactly one row, failing with `QueryReturnedNoRows` when there is none, so rusqlite puts the useful version behind a trait: bring `OptionalExtension` into scope and `.optional()` turns that one error into `None`, leaving every other error alone.

That pattern — a method that lives on a trait you have to import — is everywhere in this library and in diesel. When a method the documentation promises does not exist, the missing `use` is the first thing to check.

## It blocks, and async notices

rusqlite is synchronous. In an async program that matters twice. The first time is immediate:

```console runnable
$ cat src/main.rs
use rusqlite::Connection;
use std::sync::Arc;

#[tokio::main]
async fn main() {
    let conn = Arc::new(Connection::open("store.db").unwrap());
    let c = conn.clone();
    tokio::spawn(async move {
        let n: i64 = c
            .query_row("SELECT count(*) FROM event", [], |row| row.get(0))
            .unwrap();
        println!("{n}");
    })
    .await
    .unwrap();
}
$ cargo build 2>&1 | head -16
   Compiling drivers v0.1.0 (/home/learner/lab/drivers)
error: future cannot be sent between threads safely
   --> src/main.rs:8:5
    |
  8 | /     tokio::spawn(async move {
  9 | |         let n: i64 = c
 10 | |             .query_row("SELECT count(*) FROM event", [], |row| row.get(0))
 11 | |             .unwrap();
 12 | |         println!("{n}");
 13 | |     })
    | |______^ future created by async block is not `Send`
    |
    = help: within `Connection`, the trait `Sync` is not implemented for `RefCell<rusqlite::inner_connection::InnerConnection>`
    = note: if you want to do aliasing and mutation between multiple threads, use `std::sync::RwLock` instead
note: captured value is not `Send`
   --> src/main.rs:9:22
```

A `Connection` holds a `RefCell` inside, so it is not `Sync`, so an async block holding one across an await is not `Send`, so `tokio::spawn` will not take it. The compiler explains all three steps, and the error is worth reading slowly because it is the error you get whenever anything not thread-safe wanders into a task.

The second is quieter and worse: a blocking call inside an async task holds its runtime thread for as long as the database takes, and every other task on that thread waits. The fix for both is the same:

```console runnable
$ cat src/main.rs
use rusqlite::Connection;

#[tokio::main]
async fn main() {
    let n = tokio::task::spawn_blocking(|| {
        let conn = Connection::open("store.db").unwrap();
        conn.query_row("SELECT count(*) FROM event", [], |row| row.get::<_, i64>(0))
            .unwrap()
    })
    .await
    .unwrap();
    println!("{n} events");
}
$ cargo run -q 2>&1
2 events
```

`spawn_blocking` runs the closure on a thread pool meant for exactly this, and gives back a handle you await like any other. The connection is made inside the closure, so nothing has to cross a thread boundary while it is in use. A real program keeps a pool of connections for those threads — the r2d2 crate is the usual one — and never opens a connection per query.

This is the trade behind sqlx's existence: an async driver speaks the database's protocol over a socket itself, so there is nothing to block on. SQLite has no socket and no protocol — it is a library doing file I/O — so even sqlx's SQLite driver is running blocking calls on a background thread for you. Against a server, the difference is real; against a file, it is a question of which library hides the threads.

## diesel: the query is Rust

diesel starts from the opposite end. You do not write SQL; you describe the table once and build queries out of Rust expressions:

```console runnable
$ cat src/main.rs
use diesel::prelude::*;

diesel::table! {
    event (id) {
        id -> BigInt,
        level -> Text,
        message -> Text,
    }
}

#[derive(Queryable, Selectable, Debug)]
#[diesel(table_name = event)]
#[diesel(check_for_backend(diesel::sqlite::Sqlite))]
struct Event {
    id: i64,
    level: String,
    message: String,
}

#[derive(Insertable)]
#[diesel(table_name = event)]
struct NewEvent<'a> {
    level: &'a str,
    message: &'a str,
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut conn = SqliteConnection::establish("store.db")?;
    let id: i64 = diesel::insert_into(event::table)
        .values(&NewEvent {
            level: "info",
            message: "the disk is fine",
        })
        .returning(event::id)
        .get_result(&mut conn)?;
    println!("event {id}");
    let events: Vec<Event> = event::table
        .select(Event::as_select())
        .order(event::id.asc())
        .load(&mut conn)?;
    for e in &events {
        println!("{:>3} {:<5} {}", e.id, e.level, e.message);
    }
    let warnings: i64 = event::table
        .filter(event::level.eq("warn"))
        .count()
        .get_result(&mut conn)?;
    println!("{warnings} of them are warnings");
    Ok(())
}
$ cargo run -q 2>&1
event 3
  1 warn  the disk is filling up
  2 error the disk is full
  3 info  the disk is fine
1 of them are warnings
```

Three pieces are doing the work. `diesel::table!` generates a module — here `event` — holding a type per column and the table itself, which is where `event::level` and `event::id` come from. `Queryable` and `Selectable` on a struct say how to load a row into it, and `check_for_backend` makes the derive verify, while compiling, that each field's Rust type matches the column's declared SQL type for this backend. `Insertable` does the same for the other direction, with a struct of only the columns you supply.

Then the query reads as a chain: `insert_into(...).values(...).returning(...).get_result(...)`, or `event::table.select(...).order(...).load(...)`. Nothing here is a string. `order(event::id.asc())` is a method on a column type, `filter(event::level.eq("warn"))` is a comparison between a column and a value of that column's type, and `count()` is a query of its own.

In a real diesel project the `table!` block is not hand-written: diesel's own command-line tool reads the database and writes `src/schema.rs` for you, and its migrations keep the two in step. The tool is not installed here, so this lesson writes the block by hand — which is also the clearest way to see that it is nothing more than a description.

## What it sends

A query builder that you cannot see through would be a bad bargain. You can:

```console runnable
$ cat src/main.rs
use diesel::prelude::*;
use diesel::sqlite::Sqlite;

diesel::table! {
    event (id) {
        id -> BigInt,
        level -> Text,
        message -> Text,
    }
}

fn main() {
    let query = event::table
        .filter(event::level.eq("warn"))
        .select(event::id)
        .order(event::id.desc())
        .limit(5);
    println!("{}", diesel::debug_query::<Sqlite, _>(&query));
}
$ cargo run -q 2>&1
SELECT `event`.`id` FROM `event` WHERE (`event`.`level` = ?) ORDER BY `event`.`id` DESC LIMIT ? -- binds: ["warn", 5]
```

`debug_query` renders the query for a given backend, binds and all, without running it. It is the first thing to reach for when a diesel query does not do what you expected, and the answer is usually that the SQL is exactly what you asked for.

## A wrong type is a trait bound

Because the query is Rust, a mistake in it is a type error:

```console runnable
$ cat src/main.rs
use diesel::prelude::*;

diesel::table! {
    event (id) {
        id -> BigInt,
        level -> Text,
        message -> Text,
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut conn = SqliteConnection::establish("store.db")?;
    let found: Vec<i64> = event::table
        .filter(event::level.eq(7))
        .select(event::id)
        .load(&mut conn)?;
    println!("{found:?}");
    Ok(())
}
$ cargo build 2>&1 | head -14
   Compiling drivers v0.1.0 (/home/learner/lab/drivers)
error[E0277]: the trait bound `{integer}: AsExpression<diesel::sql_types::Text>` is not satisfied
  --> src/main.rs:14:30
   |
14 |         .filter(event::level.eq(7))
   |                              ^^ the trait `AsExpression<diesel::sql_types::Text>` is not implemented for `{integer}`
   |
   = help: the following other types implement trait `AsExpression<T>`:
             `&f32` implements `AsExpression<diesel::sql_types::Float>`
             `&f64` implements `AsExpression<diesel::sql_types::Double>`
             `&i16` implements `AsExpression<diesel::sql_types::SmallInt>`
             `&i32` implements `AsExpression<diesel::sql_types::Integer>`
             `&i64` implements `AsExpression<diesel::sql_types::BigInt>`
             `f32` implements `AsExpression<Nullable<diesel::sql_types::Float>>`
```

`event::level` is a `Text` column, and `eq` takes something that can be turned into an expression of that type, which an integer cannot. The error is long — a list of everything that does implement the trait — and that length is the usual first complaint about diesel. Read the first two lines, find the column and the value, and the rest is a catalogue.

What you get for it is a query that cannot be wrong about its own shape, with no database anywhere near the build. sqlx asks a live database at compile time; diesel asks the types.

## The schema file is a promise

Which leads directly to the thing diesel cannot catch:

```console runnable
$ cat src/main.rs
use diesel::prelude::*;

diesel::table! {
    event (id) {
        id -> BigInt,
        level -> Text,
        message -> Text,
        service -> Text,
    }
}

#[derive(Queryable, Selectable, Debug)]
#[diesel(table_name = event)]
#[diesel(check_for_backend(diesel::sqlite::Sqlite))]
struct Event {
    id: i64,
    level: String,
    message: String,
    service: String,
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut conn = SqliteConnection::establish("store.db")?;
    let events: Vec<Event> = event::table.select(Event::as_select()).load(&mut conn)?;
    println!("{events:?}");
    Ok(())
}
$ cargo run -q 2>&1 | tail -1
Error: DatabaseError(Unknown, "no such column: event.service")
```

Every one of those types was consistent. The `table!` block says there is a `service` column, the struct has a field for it, the derive checked the field against the block, and the build passed — because what the build checked was the file, not the database. The database has no such column, and the error arrives when the query runs.

This is the trade in one sentence. sqlx's check is against the real schema and needs a real database to build; diesel's is against a written description and needs nothing, so the description can drift. Both are better than rusqlite's, which is no check at all. Diesel's tooling closes the gap by writing the schema file from the database and running migrations itself — when the file is generated and the migrations are in the repository, drift means someone changed a database by hand.

## Raw SQL when the builder will not do

Every query builder meets a query it cannot express, and diesel's escape hatch is a plain string with types attached:

```console runnable
$ cat src/main.rs
use diesel::prelude::*;
use diesel::sql_types::{BigInt, Text};

#[derive(QueryableByName, Debug)]
struct Row {
    #[diesel(sql_type = BigInt)]
    id: i64,
    #[diesel(sql_type = Text)]
    level: String,
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut conn = SqliteConnection::establish("store.db")?;
    let rows: Vec<Row> =
        diesel::sql_query("SELECT id, level FROM event ORDER BY id").load(&mut conn)?;
    for r in &rows {
        println!("{} {}", r.id, r.level);
    }
    Ok(())
}
$ cargo run -q 2>&1
1 warn
2 error
3 info
```

`sql_query` takes SQL, and `QueryableByName` says how to read the result, each field annotated with the SQL type it should come back as — by name, not by position, since there is no query for diesel to look at. Window functions, recursive CTEs and database-specific syntax all end up here, and so do the queries that are simply easier to read as SQL.

## One program, both

Put together, the two libraries over one file look like this:

```console runnable
$ cat src/main.rs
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
$ cargo run -q -- add warn "the disk is filling up"
event 1
$ cargo run -q -- add error "the disk is full"
event 2
$ cargo run -q -- list
  1 warn  the disk is filling up
  2 error the disk is full
```

The write goes through rusqlite and the read through diesel, which no sane program would do — but it shows that neither library owns the file. They are both talking to the same SQLite, through the same C library, and the table either of them creates is the table the other reads.

One detail is worth the stumble it saves: `use diesel::prelude::*` brings in a trait called `Connection`, and rusqlite has a struct with the same name. Importing both would shadow one, so the rusqlite type is spelled out in full, and diesel's `establish` keeps working because its trait is still the one in scope.

## Choosing

Three libraries, three different answers to who checks this.

**sqlx** when the program is async and talks to a server. The SQL stays SQL, the macros check it against a real database while you build, and migrations come in the box. The cost is a database reachable at build time — or a committed `.sqlx` folder — and macros that are harder to read when they go wrong.

**rusqlite** when the program is synchronous, SQLite is the whole database, and you want the library's full surface: its own functions, hooks, backup API, virtual tables and blob I/O. It is the thinnest of the three and the only one that exposes all of SQLite. Nothing checks your SQL, so your tests must. Reach for it in a command-line tool, an embedded device, a desktop application — anywhere there is no runtime to speak of. Writing a service with [[tokio]] instead, keep it behind `spawn_blocking`.

**diesel** when you want the compiler to check queries with no database in sight, when the queries are built up from parts at run time, or when you would rather write Rust than SQL. It supports PostgreSQL, MySQL and SQLite behind one DSL, has its own migrations and a tool that generates the schema file, and it is synchronous — the async version is a separate crate. The costs are the error messages and the fact that your checks are only as true as the generated file.

What they share is more than what divides them. A connection, a statement, parameters that are bound rather than pasted, transactions that commit or roll back, and a schema that something has to keep in step with the code. Move between them and almost everything in this module moves with you.

```quiz
id: rusqlite-in-an-async-program
question: "You want to use rusqlite inside a Tokio service. What does it need?"
options:
  - text: "`spawn_blocking` around the database work, with the connection made and used inside the closure"
    correct: true
  - text: "An `Arc<Connection>` shared between tasks, since the connection is thread safe"
    correct: false
  - text: "Nothing: rusqlite calls are fast enough not to matter on an async runtime"
    correct: false
  - text: "`tokio::spawn` with the connection moved into the task"
    correct: false
explain: "A `Connection` is not `Sync`, so an `Arc` of one cannot cross into a task — the compiler says so, in a message about the future not being `Send`. And a blocking call on a runtime thread stalls every other task on it, however fast the query is. `spawn_blocking` is the thread pool meant for this work."
```

```quiz
id: where-each-check-comes-from
question: "A query names a column the database does not have. Which libraries fail to build, and which fail at run time?"
options:
  - text: "sqlx fails to build, since it asks the real database; diesel builds if its schema file lists the column; rusqlite builds and fails when the query runs"
    correct: true
  - text: "sqlx and diesel both fail to build, since both check queries at compile time; only rusqlite fails at run time"
    correct: false
  - text: "All three fail at run time: no Rust library can check SQL while compiling"
    correct: false
  - text: "diesel fails to build, since its types describe the schema; sqlx and rusqlite fail at run time"
    correct: false
explain: "The distinction is what each one checks against. sqlx asks a live database to prepare the statement while you build. diesel checks the query against `schema.rs`, which is written from the database but can fall out of step with it — the drift example in this lesson builds and then fails. rusqlite checks nothing until SQLite sees the string."
```

```quiz
id: what-bundled-means
question: "`rusqlite` with the `bundled` feature. What is in the binary, and what does the machine need?"
options:
  - text: "SQLite itself is compiled into the binary, so the machine running it needs no SQLite at all"
    correct: true
  - text: "A copy of the database file, so the program starts with its tables already there"
    correct: false
  - text: "Nothing extra: the feature only pins which system SQLite versions are acceptable"
    correct: false
  - text: "A static copy of the `sqlite3` command-line program, which rusqlite runs for each query"
    correct: false
explain: "The feature builds SQLite's C source as part of your crate's build. Your version is pinned by the lockfile rather than by whatever the machine has — the two versions in this lesson, 3.51.3 in the program and 3.46.1 on the machine, are the whole point. You pay in build time and a C compiler, and take on updating it yourself."
```

```quiz
id: query-row-and-the-trait
question: "A rusqlite program calls `query_row` for an id that may not be there, and wants an `Option` rather than an error. What does it need?"
options:
  - text: "`.optional()`, which comes from a trait that has to be imported — the method is not on the result type by itself"
    correct: true
  - text: "`query_row_optional`, the other method on `Connection`"
    correct: false
  - text: "Nothing: `query_row` already answers with an `Option`"
    correct: false
  - text: "A match on the error, since the library has no helper for it"
    correct: false
explain: "A method that lives on a trait you have to import is everywhere in this library and in diesel. When a method the documentation promises does not exist, the missing `use` is the first thing to check."
```

```quiz
id: debug-query
question: "A diesel query does not return what you expected. What is the first thing to reach for?"
options:
  - text: "`debug_query`, which renders the query for a backend — binds and all — without running it"
    correct: true
  - text: "The database's own log, since the query exists only as types until it runs"
    correct: false
  - text: "A `println!` of the builder, which implements `Debug`"
    correct: false
  - text: "`EXPLAIN`, which diesel adds to any query on request"
    correct: false
explain: "A query builder you cannot see through would be a bad bargain. The answer is usually that the SQL is right and says something other than what the chain looked like it said."
```

```quiz
id: diesel-wrong-type
question: "A diesel query compares a `Text` column with an integer. What does the compiler produce?"
options:
  - text: "A trait bound error, long, listing every type that does implement it — because the query is Rust and the comparison is a method call with a bound on its argument"
    correct: true
  - text: "A syntax error from the SQL the builder generated"
    correct: false
  - text: "A warning: the comparison is allowed and matches nothing"
    correct: false
  - text: "Nothing at compile time; the database refuses it at run time"
    correct: false
explain: "That is the bargain: a query that cannot be wrong about its own shape, with no database anywhere near the build. sqlx asks a live database at compile time; diesel asks the types."
```

```task
id: the-last-one
title: The last one in
goal: |
  Give `drivers` a command `drivers last` that prints the newest event in the same three columns `drivers list` uses, and prints `nothing yet` when there are none.

  Use rusqlite for it — the write side of this program is already there.
hints:
  - "`SELECT id, level, message FROM event ORDER BY id DESC LIMIT 1` is the query."
  - "`conn.query_row(sql, [], |row| ...)` builds a value out of the one row it expects."
  - "A tuple is a fine thing for the closure to return: `Ok((row.get(0)?, row.get(1)?, row.get(2)?))`."
  - "`use rusqlite::OptionalExtension;` and `.optional()?` turn the no-rows error into `None`."
  - "The line is the one `list` prints: `{:>3} {:<5} {}`."
folder: /home/learner/lab/drivers
setup: |
  @include shared/lib.sh
  drivers_pkg last warnings
checks:
  - name: nothing yet, then the newest of two
    run: |
      @include shared/lib.sh
      fresh_drivers || exit 0
      $b last
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      $b last
    expect: |
      nothing yet
      event 1
      event 2
        2 error the disk is full
    timeout: 300
solution: |
  cd /home/learner/lab/drivers
  cat > src/main.rs <<'RS'
  //! drivers: one SQLite file, written with rusqlite and read with diesel.
  use diesel::prelude::*;
  use rusqlite::{OptionalExtension, params};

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
          ["last"] => {
              let last: Option<(i64, String, String)> = conn
                  .query_row(
                      "SELECT id, level, message FROM event ORDER BY id DESC LIMIT 1",
                      [],
                      |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
                  )
                  .optional()?;
              match last {
                  Some((id, level, message)) => println!("{id:>3} {level:<5} {message}"),
                  None => println!("nothing yet"),
              }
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
          _ => println!("usage: drivers add LEVEL MESSAGE | drivers last | drivers list"),
      }
      Ok(())
  }
  RS
```

```task
id: only-the-warnings
title: Only the warnings
goal: |
  Give `drivers` a command `drivers warnings` that prints the message of every event whose level is `warn`, oldest first, one per line.

  Build it with diesel's query builder, the way `drivers list` does — no SQL string.
hints:
  - "`event::table.filter(event::level.eq(\"warn\"))` is the where clause."
  - "`.select(event::message)` asks for one column, so the rows load as a `Vec<String>`."
  - "`.order(event::id.asc())` keeps them oldest first."
  - "`load(&mut db)` runs it, with `db` the `SqliteConnection` that `list` already opens."
folder: /home/learner/lab/drivers
setup: |
  @include shared/lib.sh
  drivers_pkg last warnings
checks:
  - name: the two warnings, in the order they arrived
    run: |
      @include shared/lib.sh
      fresh_drivers || exit 0
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      $b add warn "disk is filling up again"
      $b warnings
    expect: |
      event 1
      event 2
      event 3
      disk is filling up
      disk is filling up again
    timeout: 300
  - name: the query is built, not written
    run: |
      @include shared/lib.sh
      grep -q 'event::table' /home/learner/lab/drivers/src/main.rs && echo "the query builder" || echo "no diesel query in the source"
    expect: |
      the query builder
    timeout: 120
solution: |
  cd /home/learner/lab/drivers
  cat > src/main.rs <<'RS'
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
          ["warnings"] => {
              let mut db = SqliteConnection::establish("store.db")?;
              let messages: Vec<String> = event::table
                  .filter(event::level.eq("warn"))
                  .select(event::message)
                  .order(event::id.asc())
                  .load(&mut db)?;
              for m in &messages {
                  println!("{m}");
              }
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
          _ => println!("usage: drivers add LEVEL MESSAGE | drivers warnings | drivers list"),
      }
      Ok(())
  }
  RS
```
