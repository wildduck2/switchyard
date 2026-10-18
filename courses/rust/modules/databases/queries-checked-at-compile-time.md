---
id: queries-checked-at-compile-time
title: "Queries checked at compile time"
summary: "The SQL in the last lesson was a string: a wrong column name was a runtime error, and a wrong number of parameters was a runtime error. sqlx's macros hand the statement to a real database while the crate is compiling and build the code from its answer, so the column names, the parameter count and every value's type are checked by `cargo build`. This lesson turns `store` into a program whose every query the compiler has read, meets the four mistakes that become compile errors and the one that does not, and ends by putting the database's answers in a file so the crate still builds where there is no database at all."
minutes: 55
objectives:
  - "Write `query!`, `query_as!` and `query_scalar!`, and say what each one returns"
  - "Point the macros at a database with `DATABASE_URL` or a `.env` file, and say which database that is"
  - "Read the four errors the macros add: an unknown column, a wrong parameter count, a missing struct field, and a type the macro chose for you"
  - "Say which mistake SQLite's type affinity hides, and why PostgreSQL would catch it"
  - "Override the macro's nullability and type guesses with an alias"
  - "Write the query cache with `cargo sqlx prepare` and build from it with `SQLX_OFFLINE`"
sources:
  - title: "sqlx, Macro sqlx::query"
    url: https://docs.rs/sqlx/0.9.0/sqlx/macro.query.html
  - title: "sqlx, Macro sqlx::query_as"
    url: https://docs.rs/sqlx/0.9.0/sqlx/macro.query_as.html
  - title: "sqlx, Macro sqlx::query_scalar"
    url: https://docs.rs/sqlx/0.9.0/sqlx/macro.query_scalar.html
  - title: "sqlx-cli, the readme: prepare and offline mode"
    url: https://github.com/launchbadge/sqlx/blob/main/sqlx-cli/README.md
  - title: "SQLite, Datatypes in SQLite"
    url: https://www.sqlite.org/datatype3.html
resources:
  - title: "sqlx, Trait sqlx::FromRow"
    url: https://docs.rs/sqlx/0.9.0/sqlx/trait.FromRow.html
    kind: docs
    note: "What the runtime `query_as` from the last lesson uses, and the attributes that rename or skip a field."
  - title: "dotenvy"
    url: https://docs.rs/dotenvy/0.15.7/dotenvy/
    kind: docs
    note: "The crate that reads a `.env` file — the same format the macros read at build time, for programs that want it at run time."
  - title: "SQLite, Result and error codes"
    url: https://www.sqlite.org/rescode.html
    kind: reference
    note: "Code 1 is the generic SQL error, and it is the one a mistyped column name arrives as."
---

## The mistake that waits for a run

The queries in the last lesson were strings. Rust has nothing to say about what is in a string, so a column name with a letter missing compiled, shipped, and failed on the night it ran. The test suite from [[testing]] can catch some of that, but only for the queries a test happens to run, and only against a database the test happens to set up.

sqlx offers a second way to write the same queries. `sqlx::query!` is a macro, and macros run while the crate is compiling — the chapter on [[procedural-macros]] is what it is built out of. What this one does with its turn is unusual: it opens a connection to a real database, hands it the statement, asks it to describe what that statement selects and what it needs, and generates Rust from the answer. The checking is not sqlx reimplementing SQL. It is the database itself, answering at build time.

The database it asks is the one named by `DATABASE_URL`, taken from the environment or from a `.env` file beside `Cargo.toml`:

```console runnable
$ cat > .env
DATABASE_URL=sqlite:store.db
$ sqlite3 store.db "SELECT * FROM event"
1|warn|disk is filling up
2|error|the disk is full
```

That is the whole setup: a file with a line in it, and a database with the table already in it. Now the same read as the last lesson, written as a macro:

```console runnable
$ cat src/main.rs
//! store: the same query, read by the compiler before the program runs.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let row = sqlx::query!("SELECT id, level, message FROM event WHERE id = ?", 1i64)
        .fetch_one(&pool)
        .await?;
    println!("{} {} {}", row.id, row.level, row.message);
    Ok(())
}
$ cargo run -q 2>&1
1 warn disk is filling up
```

There are no parentheses around the parameter and no `.bind` call. The macro takes the statement first and then one Rust expression per placeholder, which it binds for you, in order. What comes back from `fetch_one` is not a `Row` with a `get` method on it — it is a struct the macro wrote, with one field per selected column, named after the column. `row.id` and `row.message` are ordinary field accesses, so a field that does not exist is an ordinary compile error, caught by the same machinery that catches every other typo in the file.

## The types are the database's answer

Nothing in that program said what `row.id` is. Ask for the wrong type and the compiler will say what it settled on:

```console runnable
$ cat src/main.rs
//! store: what types did the macro decide on? Ask for the wrong one and read the answer.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let row = sqlx::query!("SELECT id, level FROM event WHERE id = ?", 1i64)
        .fetch_one(&pool)
        .await?;
    let id: () = row.id;
    let level: () = row.level;
    println!("{id:?} {level:?}");
    Ok(())
}
$ cargo build 2>&1 | head -18
   Compiling store v0.1.0 (/home/learner/lab/store)
error[E0308]: mismatched types
 --> src/main.rs:8:18
  |
8 |     let id: () = row.id;
  |             --   ^^^^^^ expected `()`, found `i64`
  |             |
  |             expected due to this

error[E0308]: mismatched types
 --> src/main.rs:9:21
  |
9 |     let level: () = row.level;
  |                --   ^^^^^^^^^ expected `()`, found `String`
  |                |
  |                expected due to this

For more information about this error, try `rustc --explain E0308`.
```

`id` is an `i64` and `level` is a `String`, and neither is wrapped in anything. The macro asked SQLite what `event` holds: INTEGER became `i64`, TEXT became `String`, and the NOT NULL on both columns is why there is no `Option` around either. Each driver has its own table of these — the lesson on other drivers at the end of this module is where the rest of them live.

## Four mistakes that stop the build

A column name no table has is the database's own complaint, delivered at the macro's span:

```console runnable
$ cat src/main.rs
//! store: one letter wrong in a column name.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let row = sqlx::query!("SELECT id, mesage FROM event WHERE id = ?", 1i64)
        .fetch_one(&pool)
        .await?;
    println!("{}", row.id);
    Ok(())
}
$ cargo build 2>&1 | head -8
   Compiling store v0.1.0 (/home/learner/lab/store)
error: error returned from database: (code: 1) no such column: mesage
 --> src/main.rs:5:15
  |
5 |     let row = sqlx::query!("SELECT id, mesage FROM event WHERE id = ?", 1i64)
  |               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: this error originates in the macro `$crate::sqlx_macros::expand_query` which comes from the expansion of the macro `sqlx::query` (in Nightly builds, run with -Z macro-backtrace for more info)
```

Code 1 is SQLite's generic SQL error, and the message after it came out of SQLite rather than out of sqlx. The second mistake is counting:

```console runnable
$ cat src/main.rs
//! store: two placeholders, one value.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let row = sqlx::query!("SELECT id FROM event WHERE level = ? AND id = ?", "warn")
        .fetch_one(&pool)
        .await?;
    println!("{}", row.id);
    Ok(())
}
$ cargo build 2>&1 | head -8
   Compiling store v0.1.0 (/home/learner/lab/store)
error: expected 2 parameters, got 1
 --> src/main.rs:5:15
  |
5 |     let row = sqlx::query!("SELECT id FROM event WHERE level = ? AND id = ?", "warn")
  |               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: this error originates in the macro `$crate::sqlx_macros::expand_query` which comes from the expansion of the macro `sqlx::query` (in Nightly builds, run with -Z macro-backtrace for more info)
```

Two placeholders and one expression is a build failure, and so is the opposite. The third mistake is a struct field the query does not fill, and the fourth is a type you insist on that the column does not have — both are further down this lesson, where the structs are.

Now the one that does not stop the build:

```console runnable
$ cat src/main.rs
//! store: a number bound to a column that holds text.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let rows = sqlx::query!("SELECT id FROM event WHERE level = ?", 7i64)
        .fetch_all(&pool)
        .await?;
    println!("{} rows", rows.len());
    Ok(())
}
$ cargo run -q 2>&1
0 rows
```

A number compared against a column of text is nonsense, and SQLite ran it anyway, matched nothing, and returned no rows. This is type affinity: SQLite's columns have preferences rather than types, a value of any class may be stored in any column, and a comparison between a number and a string is simply false. There is nothing for the macro to complain about, because the database did not complain either. PostgreSQL, in the fifth lesson of this module, has real column types and refuses the same query at build time. It is the clearest difference between the two databases this module uses, and the reason the macros are worth more against a server than against a file.

## The database is read while the crate compiles

Build time and run time are two different moments, and the macro only lives in the first one. The consequence is worth seeing once, because it looks like a bug the first time it happens:

```console runnable
$ cat src/main.rs
//! store: one query, against a table that is about to lose a column.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let row = sqlx::query!("SELECT id, message FROM event WHERE id = ?", 1i64)
        .fetch_one(&pool)
        .await?;
    println!("{} {}", row.id, row.message);
    Ok(())
}
$ cargo build -q 2>&1 && echo built
built
$ sqlite3 store.db "ALTER TABLE event DROP COLUMN message"
$ cargo build -q 2>&1 && echo built
built
$ touch src/main.rs && cargo build -q 2>&1 | head -4
error: error returned from database: (code: 1) no such column: message
 --> src/main.rs:5:15
  |
5 |     let row = sqlx::query!("SELECT id, message FROM event WHERE id = ?", 1i64)
```

The column went away, the program still built, and only touching the source made the error appear. Cargo rebuilds a crate when the crate's own inputs change, and a table in a file on disk is not one of them. After a change to the schema, the build that matters is the one that recompiles — `cargo clean -p` on the crate, or any edit to the file. Putting the column back and building again is enough to undo it:

```console runnable
$ sqlite3 store.db "ALTER TABLE event ADD COLUMN message TEXT NOT NULL DEFAULT 'disk is filling up'"
$ cargo build -q 2>&1 && echo built
built
$ cargo run -q
1 disk is filling up
```

The other half of the same idea: the database the macros read is not the database the program will open. `store` connects to `sqlite:store.db?mode=rwc` wherever it is run, and the macros read whatever `DATABASE_URL` pointed at while it compiled. They happen to be one file here because that is the simplest thing to set up, but all that has to match is the shape — the tables, the columns, the types. A team's development database, a database built fresh by the migrations in the next lesson, or the cached answers at the end of this one all serve equally well.

## One column, and structs of your own

A query that selects a single column does not need a struct at all. `query_scalar!` gives the value itself:

```console runnable
$ cat src/main.rs
//! store: a query with one column, read as the value itself.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let n = sqlx::query_scalar!("SELECT count(*) FROM event")
        .fetch_one(&pool)
        .await?;
    println!("{n} events");
    let levels = sqlx::query_scalar!("SELECT level FROM event ORDER BY id")
        .fetch_all(&pool)
        .await?;
    println!("{levels:?}");
    Ok(())
}
$ cargo run -q 2>&1
2 events
["warn", "error"]
```

`query_as!` is the other end: it takes a type of yours and fills it in.

```console runnable
$ cat src/main.rs
//! store: the rows as a struct of this program's own, filled in by name.
struct Event {
    id: i64,
    level: String,
    message: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let all = sqlx::query_as!(Event, "SELECT message, level, id FROM event ORDER BY id")
        .fetch_all(&pool)
        .await?;
    for e in &all {
        println!("{} {} {}", e.id, e.level, e.message);
    }
    Ok(())
}
$ cargo run -q 2>&1
1 warn disk is filling up
2 error the disk is full
```

The columns were selected in a different order from the fields and it made no difference, because this macro maps **by name**: it expands to a struct literal, setting each field from the column of the same name. That is worth holding beside the runtime `query_as` from the last lesson, which maps a tuple by position and a derived `FromRow` by name. Here, a name that matches nothing is not a silent empty value, and a field left out is not quietly skipped:

```console runnable
$ cat src/main.rs
//! store: a struct with a field the query does not select.
#[derive(Debug)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let all = sqlx::query_as!(Event, "SELECT id, level FROM event ORDER BY id")
        .fetch_all(&pool)
        .await?;
    println!("{all:?}");
    Ok(())
}
$ cargo build 2>&1 | head -8
   Compiling store v0.1.0 (/home/learner/lab/store)
error[E0063]: missing field `message` in initializer of `Event`
  --> src/main.rs:12:31
   |
12 |     let all = sqlx::query_as!(Event, "SELECT id, level FROM event ORDER BY id")
   |                               ^^^^^ missing `message`

For more information about this error, try `rustc --explain E0063`.
```

That is the third of the four mistakes, and it is E0063 — the same error as any other struct literal with a field missing, because that is what the macro wrote. The struct needs no `FromRow` derive, and the fields must be visible where the macro is used.

## NULL, and the names a column does not have

The macro decides on its own which columns can be NULL, and for a plain column it reads the schema. For a computed one it reasons about the expression:

```console runnable
$ cat src/main.rs
//! store: which columns the macro thinks can be NULL.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let row = sqlx::query!("SELECT max(id) AS biggest, count(*) AS n FROM event")
        .fetch_one(&pool)
        .await?;
    println!("{:?} {:?}", row.biggest, row.n);
    let forced = sqlx::query!("SELECT max(id) AS \"biggest!\" FROM event")
        .fetch_one(&pool)
        .await?;
    println!("{:?}", forced.biggest);
    Ok(())
}
$ cargo run -q 2>&1
Some(2) 2
2
```

`max(id)` over an empty table is NULL, so the macro made it an `Option<i64>` and the value printed as a `Some`. `count(*)` over an empty table is zero rather than NULL, so that one is a plain `i64`. When the macro is being careful and you know better, an alias ending in an exclamation mark says the value is never NULL and takes the `Option` away — the third line of that run is the same `max(id)`, forced.

The alias carries one more thing. After the exclamation mark, a colon and a type name tell the macro what Rust type to use instead of the one it would have chosen, which is how a computed column lands in a struct field whose type is yours to decide:

```console runnable
$ cat src/main.rs
//! store: a column renamed, and given a type, to land in a field.
struct Tally {
    level: String,
    events: i64,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let all = sqlx::query_as!(
        Tally,
        "SELECT level, count(*) AS \"events!: i64\" FROM event GROUP BY level ORDER BY level"
    )
    .fetch_all(&pool)
    .await?;
    for t in &all {
        println!("{} {}", t.level, t.events);
    }
    Ok(())
}
$ cargo run -q 2>&1
error 1
warn 1
```

An alias is also the only way a computed column gets a name at all. Without one its name is the expression itself, which is not a Rust identifier, and the macro has nothing to call the field.

## Building where there is no database

Every macro so far needed a reachable database. That is fine on the machine where the schema lives and unacceptable in a continuous integration job from [[tooling]], which has a checkout and nothing else. The answer is to record the answers the database gave and check them in. `cargo sqlx prepare` is in `sqlx-cli`, the command-line half of the crate:

```console runnable
$ cargo sqlx prepare
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 10.83s
query data written to .sqlx in the current directory; please check this into version control
$ ls .sqlx
query-c09f3f9cabc930fb7558f3f4a63d1b3129e49e01563cb68efe44640af15d9338.json
$ cat .sqlx/query-*.json
{
  "db_name": "SQLite",
  "query": "SELECT id, level FROM event WHERE id = ?",
  "describe": {
    "columns": [
      {
        "name": "id",
        "ordinal": 0,
        "type_info": "Integer",
        "origin": {
          "Table": {
            "table": "event",
            "name": "id"
          }
        }
      },
      {
        "name": "level",
        "ordinal": 1,
        "type_info": "Text",
        "origin": {
          "Table": {
            "table": "event",
            "name": "level"
          }
        }
      }
    ],
    "parameters": {
      "Right": 1
    },
    "nullable": [
      false,
      false
    ]
  },
  "hash": "c09f3f9cabc930fb7558f3f4a63d1b3129e49e01563cb68efe44640af15d9338"
}
```

One file per distinct query, named after a hash of the query text, holding what the database said: the columns with their types, how many parameters it wants, and which columns can be NULL. It is the macro's homework, written down. With `SQLX_OFFLINE` set, the macros read that instead of connecting:

```console runnable
$ mkdir /var/tmp/copy && cp -r src Cargo.toml Cargo.lock .sqlx /var/tmp/copy
$ ls -a /var/tmp/copy
.
..
.sqlx
Cargo.lock
Cargo.toml
src
$ cd /var/tmp/copy && SQLX_OFFLINE=true cargo build 2>&1 | tail -2
   Compiling store v0.1.0 (/var/tmp/copy)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.87s
```

The copy has no database and no `.env`, and it built. The cache is ordinary source — it belongs in the commit next to the query it describes, and it goes stale the same way a comment does. A query the cache has never seen is an error rather than a connection attempt:

```console runnable
$ sed -i "s/id, level/id, message/; s/row.level/row.message/" src/main.rs
$ cd /var/tmp/copy && SQLX_OFFLINE=true cargo build 2>&1 | head -8
   Compiling store v0.1.0 (/var/tmp/copy)
error: `SQLX_OFFLINE=true` but there is no cached data for this query, run `cargo sqlx prepare` to update the query cache or unset `SQLX_OFFLINE`
 --> src/main.rs:5:15
  |
5 |     let row = sqlx::query!("SELECT id, message FROM event WHERE id = ?", 1i64).fetch_one(&pool).await?;
  |               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: this error originates in the macro `$crate::sqlx_macros::expand_query` which comes from the expansion of the macro `sqlx::query` (in Nightly builds, run with -Z macro-backtrace for more info)
```

So `cargo sqlx prepare` is a step you re-run whenever a query or the schema changes, and the diff it produces is the review's chance to see that a query moved. Projects wire it into the same place they wire `cargo fmt`: a check in CI that runs prepare and fails if the working tree changed.

## The program so far

Here is `store` with every one of its queries read by the compiler — the two commands from the last lesson and the count you added, rewritten as macros:

```console runnable
$ cat src/main.rs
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
$ cargo run -q -- add warn "disk is filling up" 2>&1
event 3
```

```console runnable
$ cargo run -q -- add error "the disk is full"
event 4
$ cargo run -q -- list
  1 warn  disk is filling up
  2 error the disk is full
  3 warn  disk is filling up
  4 error the disk is full
$ cargo run -q -- count
4 events
```

The program does exactly what it did before. What changed is when a mistake in it is found: the file holds four statements, and all four of them have already been run by a database before the binary exists.

```quiz
id: what-the-macro-needs-when
question: "`cargo build` of a crate full of `sqlx::query!` succeeds on your machine and fails in CI with an error about `DATABASE_URL`. What is the macro asking for?"
options:
  - text: "A database it can connect to and describe statements against, at the moment the crate compiles"
    correct: true
  - text: "The database the program will connect to when it runs, so the two cannot differ"
    correct: false
  - text: "A `.env` file, which is the only place sqlx reads the URL from"
    correct: false
  - text: "A running sqlx-cli, which answers the macro's questions on the database's behalf"
    correct: false
explain: "The macro opens a connection during compilation and asks the database to describe each statement. Any database with the same schema will do — the one the program opens at run time is a separate decision, and `DATABASE_URL` may come from the environment as easily as from a `.env` file. CI's two ways out are a database service in the job, or the checked-in `.sqlx` cache and `SQLX_OFFLINE`."
```

```quiz
id: which-mistake-the-macro-misses
question: "Which of these mistakes does `sqlx::query!` against SQLite let through to run time?"
options:
  - text: "Binding an integer where the column holds text, which simply matches no rows"
    correct: true
  - text: "A column name spelled wrong"
    correct: false
  - text: "Three placeholders and two expressions after the statement"
    correct: false
  - text: "A `query_as!` struct with a field the statement does not select"
    correct: false
  - text: "Reading a field the statement does not select"
    correct: false
explain: "The other four are build failures: the database's own error for the unknown column, the macro's parameter count, E0063 for the missing field, and an ordinary unknown-field error for the last. The bind type is the gap, and it is SQLite's doing — type affinity means any value may be stored in any column, so comparing a number with text is a legal query that is always false. The same query against PostgreSQL fails while it compiles."
```

```quiz
id: what-offline-mode-reads
question: "A crate builds with `SQLX_OFFLINE=true` and no database. You change one query's SQL and build again, still offline. What happens?"
options:
  - text: "It fails: the new query text hashes to a file that is not in `.sqlx`, and the macro has nothing to read"
    correct: true
  - text: "It succeeds, using the cached entry for the old text, and the mismatch appears at run time"
    correct: false
  - text: "It succeeds: the cache holds the schema, so any query over those tables can be checked"
    correct: false
  - text: "It connects to `DATABASE_URL` as a fallback, and fails only if that is also missing"
    correct: false
explain: "Each file in `.sqlx` is named after a hash of one query's text, and offline mode is a lookup by that hash — there is no schema in there to reason from and no fallback to a connection. Changing a query means re-running `cargo sqlx prepare` against a real database, which is why the cache is checked in and reviewed like source."
```

```quiz
id: schema-change-no-rebuild
question: "A column the program queries is dropped from the database and `cargo build` says it is finished without compiling anything. Why, and what makes the error appear?"
options:
  - text: "A table in a file on disk is not one of the crate's inputs, so cargo saw nothing to redo — touching the source, or a clean build, is what makes the macro ask again"
    correct: true
  - text: "sqlx caches the schema in the target folder and refreshes it hourly"
    correct: false
  - text: "The macro only checks a query the first time it is written"
    correct: false
  - text: "The build did redo it, and the column is still there"
    correct: false
explain: "Build time and run time are two moments, and the macro only lives in the first. It is worth seeing once, because the first time it happens it looks like a bug."
```

```quiz
id: computed-column-null
question: "One query selects `max(id)` and another `count(*)`, both over an empty table. What types does the macro choose?"
options:
  - text: "`Option<i64>` for the max, because it is NULL over no rows, and a plain `i64` for the count, because it is zero"
    correct: true
  - text: "`Option<i64>` for both, because a computed column has no NOT NULL"
    correct: false
  - text: "`i64` for both, because an aggregate always produces a value"
    correct: false
  - text: "Neither: a computed column has no name, so the macro refuses the query"
    correct: false
explain: "The macro reasons about the expression rather than reading a schema. When its reasoning is wrong for your query, an alias with an exclamation mark overrides it."
```

```quiz
id: query-as-is-a-struct-literal
question: "`query_as!` is given a type whose fields the query does not all fill. What error comes out, and what does it tell you about the macro?"
options:
  - text: "E0063, missing field in a struct literal — because that is exactly what the macro expands to, which is also why the columns may be selected in any order and the type needs no `FromRow`"
    correct: true
  - text: "A sqlx error about a column that was not found, at run time"
    correct: false
  - text: "A trait bound error on `FromRow`, which the type is missing"
    correct: false
  - text: "No error: the unfilled fields take their default values"
    correct: false
explain: "Mapping by name falls out of the expansion: each field is set from the column of the same name, so order does not matter and a field with no column is an ordinary missing-field error."
```

```task
id: levels-checked
title: A tally the compiler has read
goal: |
  Give `store` a fourth command, `store levels`, that prints one line for each level in the table — the level, a space, and how many events have it — in alphabetical order by level, and nothing at all when the table is empty.

  The counting belongs in SQL, as it did when you wrote `store count` in the last lesson, and this time the query must be a macro: `query_as!` filling a struct of your own, over a statement that groups by level. The folder already has the `.env` and the database the macros read.
hints:
  - "`count(*)` needs an alias for the macro to have a field name to use: `SELECT level, count(*) AS events FROM event GROUP BY level ORDER BY level`."
  - "A count is never NULL, and the macro knows it, so the struct's field is a plain `i64`."
  - "The struct is two fields, `level: String` and `events: i64`, and needs no derive."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_checked levels
checks:
  - name: it tallies each level, in order
    run: |
      @include shared/lib.sh
      fresh || exit 0
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      $b add warn "disk is filling up again"
      $b levels
    expect: |
      event 1
      event 2
      event 3
      error 1
      warn 2
    timeout: 300
  - name: an empty table tallies nothing, and the database does the counting
    run: |
      @include shared/lib.sh
      fresh || exit 0
      $b levels
      echo "lines $($b levels | wc -l)"
      grep -q 'query_as!' /home/learner/lab/store/src/main.rs && echo checked || echo "no query_as! in the source"
      grep -qi 'group by' /home/learner/lab/store/src/main.rs && echo grouped || echo "no GROUP BY in the source"
    expect: |
      lines 0
      checked
      grouped
    timeout: 300
solution: |
  cd /home/learner/lab/store
  cat > src/main.rs <<'RS'
  //! store: add an event, list what is there, or count them — every query read by the compiler.
  use sqlx::SqlitePool;

  /// One row of `event`.
  #[derive(Debug)]
  struct Event {
      id: i64,
      level: String,
      message: String,
  }

  /// One line of the tally: a level, and how many events have it.
  struct Tally {
      level: String,
      events: i64,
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
          ["levels"] => {
              let tally = sqlx::query_as!(
                  Tally,
                  "SELECT level, count(*) AS events FROM event GROUP BY level ORDER BY level"
              )
              .fetch_all(&pool)
              .await?;
              for t in &tally {
                  println!("{} {}", t.level, t.events);
              }
          }
          _ => println!("usage: store add LEVEL MESSAGE | store list | store count | store levels"),
      }
      Ok(())
  }
  RS
```

```task
id: a-build-with-no-database
title: A build with no database
goal: |
  Make `store` buildable on a machine that has no database at all: write the query cache into the crate, so that a copy of the source with no `store.db` and no `.env` beside it still compiles with `SQLX_OFFLINE` set.

  Nothing in `src/main.rs` needs to change. The command that does it is part of `sqlx-cli`, which is installed in this machine, and it is run from the crate's folder with `DATABASE_URL` still pointing at a database it can read.
hints:
  - "`cargo sqlx prepare` — it builds the crate once with the macros recording what they asked."
  - "It writes a folder named `.sqlx` beside `Cargo.toml`, one JSON file per query."
  - "Check your own work the way the grader does: copy the crate somewhere without the database and build it with `SQLX_OFFLINE=true`."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_checked levels
checks:
  - name: the cache is there and the crate builds without a database
    run: |
      @include shared/lib.sh
      ls /home/learner/lab/store/.sqlx/query-*.json >/dev/null 2>&1 && echo cached || echo "there is no .sqlx cache"
      if offline_build; then echo "it builds with no database"; else grep -m 1 -E '^error' /var/cache/sy-grade/offline.err; fi
    expect: |
      cached
      it builds with no database
    timeout: 300
solution: |
  cd /home/learner/lab/store
  cargo sqlx prepare
```
