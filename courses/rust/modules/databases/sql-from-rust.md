---
id: sql-from-rust
title: "SQL from Rust"
summary: "A database is the part of a program that outlives the process. This lesson opens one from Rust with sqlx — a pool over a SQLite file, a statement that changes rows, a query that brings them back, and the values that travel in and out as parameters rather than as text. By the end the `store` program this module keeps building can put an event in a file and read every one of them back, and you can name the three shapes a failure arrives in."
minutes: 50
objectives:
  - "Open a SQLite database as a `SqlitePool` and say what the URL's parts mean"
  - "Run a statement with `execute` and read how many rows it changed"
  - "Pass values as bound parameters, and say why sqlx will not compile a query built out of a `String`"
  - "Choose between `fetch_one`, `fetch_optional` and `fetch_all`, and take columns off a `Row`"
  - "Map rows straight into a struct of your own with `query_as` and `FromRow`"
  - "Tell sqlx's three kinds of failure apart: no row, no column, and the database's own refusal"
sources:
  - title: "sqlx, the crate page"
    url: https://docs.rs/sqlx/0.9.0/sqlx/
  - title: "sqlx, Function sqlx::query"
    url: https://docs.rs/sqlx/0.9.0/sqlx/fn.query.html
  - title: "sqlx, Function sqlx::query_as"
    url: https://docs.rs/sqlx/0.9.0/sqlx/fn.query_as.html
  - title: "sqlx, Struct sqlx::Pool"
    url: https://docs.rs/sqlx/0.9.0/sqlx/struct.Pool.html
  - title: "sqlx, Trait sqlx::Row"
    url: https://docs.rs/sqlx/0.9.0/sqlx/trait.Row.html
  - title: "sqlx, Enum sqlx::Error"
    url: https://docs.rs/sqlx/0.9.0/sqlx/enum.Error.html
  - title: "sqlx, Trait sqlx::SqlSafeStr"
    url: https://docs.rs/sqlx/0.9.0/sqlx/trait.SqlSafeStr.html
  - title: "SQLite, Result and error codes"
    url: https://www.sqlite.org/rescode.html
resources:
  - title: "sqlx, Struct sqlx::sqlite::SqliteConnectOptions"
    url: https://docs.rs/sqlx/0.9.0/sqlx/sqlite/struct.SqliteConnectOptions.html
    kind: docs
    note: "Every setting the URL can carry, as a builder: the journal mode, the busy timeout, foreign keys."
  - title: "SQLite, Datatypes in SQLite"
    url: https://www.sqlite.org/datatype3.html
    kind: reference
    note: "The five storage classes, and why a column's declared type is a suggestion rather than a rule."
  - title: "SQLite, SQL as understood by SQLite"
    url: https://www.sqlite.org/lang.html
    kind: reference
    note: "The statement-by-statement grammar, when a query does not do what the sentence in your head said."
---

## The part that outlives the process

Every program in this course so far has lost everything it knew the moment it ended. A `HashMap` in a `Mutex` is a fine place to keep a service's notes while it runs, and the lesson on state in [[web-services]] was careful to say that it is not a place to keep them afterwards. A database is the other half of that sentence: a file, or a server, that is still there tomorrow, that two processes can share, and that enforces rules about the data whether your program remembers them or not.

The crate this module uses is `sqlx`. It is not an ORM: it does not invent a query language, and it does not hide SQL behind method chains. You write SQL. What sqlx adds is everything around the SQL — a connection pool, async execution on the tokio runtime from [[tokio]], parameters that travel beside the statement rather than inside it, rows that turn into your own types, and, in the next lesson, a macro that checks your SQL against the real database while the program is compiling.

This module builds one small program across its seven lessons: `store`, which keeps log events. It starts here with a single table and two commands, grows a schema it can change safely, learns transactions, grows a second table, and in the sixth lesson moves from a file to a server without changing much. Start it the way every project starts:

```console runnable
$ cargo new store
    Creating binary (application) `store` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat >> Cargo.toml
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
$ cargo build 2>&1 | tail -1
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 24.05s
```

Two features of sqlx matter in this lesson and the rest need a word. `runtime-tokio` picks the async runtime; sqlx has no opinion of its own and will not compile without one. `sqlite` is the driver: it bundles SQLite itself, so there is no library to install and no server to start. `macros` is for the next lesson, `migrate` for the one after that. `default-features = false` is there because the defaults pull in a TLS stack and every driver, and a SQLite program needs neither.

## A pool over a file

A SQLite database is a file. Opening it from sqlx looks like opening a server, because sqlx gives every database the same shape: a **pool**, a set of connections it hands out and takes back.

```console runnable
$ cat src/main.rs
//! store: a few log events in a SQLite file.
use sqlx::SqlitePool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = SqlitePool::connect("sqlite:store.db?mode=rwc").await?;
    sqlx::query(
        "CREATE TABLE IF NOT EXISTS event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        )",
    )
    .execute(&pool)
    .await?;
    let done =
        sqlx::query("INSERT INTO event (level, message) VALUES ('warn', 'disk is filling up')")
            .execute(&pool)
            .await?;
    println!(
        "{} row, id {}",
        done.rows_affected(),
        done.last_insert_rowid()
    );
    Ok(())
}
$ rm -f store.db && cargo run -q 2>&1
1 row, id 1
```

`SqlitePool::connect` takes a URL and gives back a `Pool<Sqlite>` — `SqlitePool` is an alias for exactly that. The URL is `sqlite:` followed by the path, and the part after the question mark is SQLite's own list of options, the same one its C library reads. `mode=rwc` is three letters: read, write, create. Without the `c`, opening a file that is not there is an error rather than an invitation:

```console runnable
$ cat src/main.rs
//! store: the same file, asked for without the letters that allow it to be made.
#[tokio::main]
async fn main() {
    let opened = sqlx::SqlitePool::connect("sqlite:gone.db").await;
    println!("{:?}", opened.err().map(|e| e.to_string()));
}
$ rm -f gone.db && cargo run -q 2>&1
Some("error returned from database: (code: 14) unable to open database file")
```

Code 14 is SQLite's `SQLITE_CANTOPEN`. It is worth meeting now, because it is also what a typo in a directory name looks like, and what a file the program cannot write looks like.

`sqlx::query(...)` builds a statement. Nothing happens until it is given an executor and awaited — here `.execute(&pool)`, which is the method for a statement whose answer is a count rather than rows. A `&Pool` is an executor: it takes a connection out of the pool, runs the statement on it, and puts it back. What comes back for SQLite is a `SqliteQueryResult`, with two numbers on it: `rows_affected()`, how many rows the statement changed, and `last_insert_rowid()`, the id SQLite gave the row just inserted.

The table is created with `CREATE TABLE IF NOT EXISTS`, so running the program twice is not an error. `id INTEGER PRIMARY KEY` is special in SQLite: a column declared exactly that way is an alias for the hidden `rowid`, which means an insert that leaves it out gets the next number automatically. `TEXT NOT NULL` on the other two says what they hold and that they must hold something.

The file is on disk, and nothing about it is sqlx's:

```console runnable
$ ls -l store.db
-rw-r--r-- learner learner 8192 store.db
$ sqlite3 store.db ".schema event"
CREATE TABLE event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        );
$ sqlite3 store.db "SELECT * FROM event"
1|warn|disk is filling up
```

That is the whole point of the lesson in one block. The `sqlite3` command-line tool, which has never heard of Rust, reads the same file, sees the same table — whitespace and all, because SQLite keeps the text of the statement that made it — and prints the same row. A database is not a serialization format for one program; it is a thing other programs can also open.

## Values do not go in the text

The second statement above has its values written into the SQL: `VALUES ('warn', 'disk is filling up')`. That is fine for a constant. The moment a value comes from outside the program — an argument, a request body, a line of a file — writing it into the text is the oldest mistake in the trade. Try it, with a message that has an apostrophe in it, and sqlx refuses before the program ever runs:

```console runnable
$ cat src/main.rs
//! store: what a name with an apostrophe in it does to a query glued together by hand.
use sqlx::SqlitePool;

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
    let pool = SqlitePool::connect("sqlite:store.db?mode=rwc").await?;
    schema(&pool).await?;
    let message = "O'Brien logged in";
    let sql = format!("INSERT INTO event (level, message) VALUES ('info', '{message}')");
    println!("{sql}");
    println!("{:?}", sqlx::query(&sql).execute(&pool).await.err());
    Ok(())
}
$ rm -f store.db && cargo run -q 2>&1
error[E0277]: dynamic SQL strings should be audited for possible injections
   --> src/main.rs:24:34
    |
 24 |     println!("{:?}", sqlx::query(&sql).execute(&pool).await.err());
    |                      ----------- ^^^^ dynamic SQL string
    |                      |
    |                      required by a bound introduced by this call
    |
    = help: the trait `SqlSafeStr` is not implemented for `&String`
    = note: prefer literal SQL strings with bind parameters or `QueryBuilder` to add dynamic data to a query.
            
            To bypass this error, manually audit for potential injection vulnerabilities and wrap with `AssertSqlSafe()`.
            For details, see the docs for `SqlSafeStr`.
            
    = note: this trait is only implemented for `&'static str`, not all `&str` like the compiler error may suggest
note: required by a bound in `sqlx::query`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/sqlx-core-0.9.0/src/query.rs:653:32
    |
653 | pub fn query<'a, DB>(sql: impl SqlSafeStr) -> Query<'a, DB, <DB as Database>::Arguments>
    |                                ^^^^^^^^^^ required by this bound in `query`
help: consider dereferencing here
    |
 24 |     println!("{:?}", sqlx::query(&*sql).execute(&pool).await.err());
    |                                   +

For more information about this error, try `rustc --explain E0277`.
error: could not compile `store` (bin "store") due to 1 previous error
```

The error is a trait bound, not a runtime check. `sqlx::query` takes `impl SqlSafeStr`, and `SqlSafeStr` is implemented for `&'static str` — a literal, written in the source, that no input can have reached — and not for `&String`. The note spells out the reasoning and the escape hatch: `AssertSqlSafe` exists for the cases where you have genuinely audited the string, and `QueryBuilder` exists for queries whose *shape* changes, which the relations lesson comes back to. The default, though, is that the compiler will not let a value become part of a statement.

Values go beside the statement instead, as parameters:

```console runnable
$ cat src/main.rs
//! store: the same two values, handed over as parameters instead of glued into the text.
use sqlx::SqlitePool;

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
    let pool = SqlitePool::connect("sqlite:store.db?mode=rwc").await?;
    schema(&pool).await?;
    let done = sqlx::query("INSERT INTO event (level, message) VALUES (?, ?)")
        .bind("info")
        .bind("O'Brien logged in")
        .execute(&pool)
        .await?;
    println!(
        "{} row, id {}",
        done.rows_affected(),
        done.last_insert_rowid()
    );
    let done = sqlx::query("INSERT INTO event (level, message) VALUES (?, ?), (?, ?)")
        .bind("warn")
        .bind("disk is filling up")
        .bind("error")
        .bind("the disk is full")
        .execute(&pool)
        .await?;
    println!(
        "{} rows, id {}",
        done.rows_affected(),
        done.last_insert_rowid()
    );
    println!(
        "{:?}",
        sqlx::query("INSERT INTO event (level, message) VALUES (?, ?)")
            .bind("info")
            .execute(&pool)
            .await
            .err()
    );
    Ok(())
}
$ rm -f store.db && cargo run -q 2>&1
1 row, id 1
2 rows, id 3
Some(Database(SqliteError { code: 1299, message: "NOT NULL constraint failed: event.message" }))
```

`?` is SQLite's placeholder. Each `.bind(...)` fills the next one, in order, and the value travels to SQLite as a value: typed, length-known, never parsed as SQL. The apostrophe in `O'Brien` is now just a character in a string, and the insert works. Nothing about the text of the statement depends on the data, which is why the statement can be a `&'static str` in the first place.

Three things in that output are worth naming:

- The first insert reports `1 row, id 1`.
- The second inserts two rows in one statement, with four binds for its four placeholders, and reports `2 rows, id 3` — `rows_affected` counts them both, and `last_insert_rowid` is the id of the last one.
- The third binds one value for two placeholders. sqlx does not complain about the count; the unbound `?` is NULL, and it is the `NOT NULL` on the column that catches it, at the database, with code 1299. That is a useful thing to know about this family of bugs: the arity of your binds is not checked by the compiler here. The next lesson makes it checked.

## One row, maybe a row, every row

A statement that brings data back is the same `sqlx::query`, finished with a different method. There are three that matter, and choosing between them is a decision about what the program believes:

```console runnable
$ cat src/main.rs
//! store: the three ways a query comes back — one row, maybe a row, every row.
use sqlx::{Row, SqlitePool};

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = SqlitePool::connect("sqlite:store.db").await?;

    let row = sqlx::query("SELECT id, level, message FROM event WHERE id = ?")
        .bind(2i64)
        .fetch_one(&pool)
        .await?;
    let id: i64 = row.get("id");
    let level: String = row.get("level");
    println!("{id} {level}");
    println!("{:?}", row.try_get::<String, _>("at"));

    let maybe = sqlx::query("SELECT message FROM event WHERE id = ?")
        .bind(99i64)
        .fetch_optional(&pool)
        .await?;
    println!("{}", maybe.is_none());

    let rows = sqlx::query("SELECT id, message FROM event ORDER BY id")
        .fetch_all(&pool)
        .await?;
    println!("{} rows", rows.len());
    for row in &rows {
        println!("{} {}", row.get::<i64, _>("id"), row.get::<String, _>(1));
    }

    let count: i64 = sqlx::query("SELECT count(*) FROM event")
        .fetch_one(&pool)
        .await?
        .get(0);
    println!("count {count}");
    Ok(())
}
$ cargo run -q 2>&1
2 warn
Err(ColumnNotFound("at"))
true
3 rows
1 O'Brien logged in
2 disk is filling up
3 the disk is full
count 3
```

`fetch_one` believes there is exactly one row and fails if there is none. `fetch_optional` believes there may or may not be one and gives back an `Option<Row>`. `fetch_all` collects every row into a `Vec`. There is a fourth, `fetch`, which gives a stream to walk through without holding all the rows at once; it belongs in the relations lesson, with the queries big enough to need it.

What comes back is a `SqliteRow`, and the `Row` trait — which has to be in scope, hence the `use sqlx::Row` — is how values come off it. `row.get("id")` takes a column by name, `row.get(1)` by position, and in both cases the type you ask for decides how the bytes are read; that is why the turbofish or an annotation is needed when the compiler cannot work it out from what you do next. `get` panics when the column is not there or the type does not fit. `try_get` is the same thing with a `Result`, and asking for a column this table does not have shows what that failure says: `ColumnNotFound("at")`.

The last query is the common shape for a count: one row, one column, no name worth using, read by position straight off the `fetch_one`.

## Rows as your own type

Reading columns by name is fine for one value and tedious for twenty. `query_as` does the whole row at once, into a type that knows how to be built from one:

```console runnable
$ cat src/main.rs
//! store: the rows as a type of this program's own, and not as rows at all.
use sqlx::{FromRow, SqlitePool};

/// One row of `event`, by the names the columns have.
#[derive(Debug, FromRow)]
struct Event {
    id: i64,
    level: String,
    message: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = SqlitePool::connect("sqlite:store.db").await?;

    let events: Vec<Event> = sqlx::query_as("SELECT id, level, message FROM event ORDER BY id")
        .fetch_all(&pool)
        .await?;
    for event in &events {
        println!("{event:?}");
    }

    let one: Event = sqlx::query_as("SELECT id, level, message FROM event WHERE id = ?")
        .bind(1i64)
        .fetch_one(&pool)
        .await?;
    println!("{} {} {}", one.id, one.level, one.message);

    let counted: (String, i64) =
        sqlx::query_as("SELECT level, count(*) FROM event GROUP BY level ORDER BY level LIMIT 1")
            .fetch_one(&pool)
            .await?;
    println!("{counted:?}");

    let short: Result<Vec<Event>, _> = sqlx::query_as("SELECT id, level FROM event")
        .fetch_all(&pool)
        .await;
    println!("{:?}", short.err());
    Ok(())
}
$ cargo run -q 2>&1
Event { id: 1, level: "info", message: "O'Brien logged in" }
Event { id: 2, level: "warn", message: "disk is filling up" }
Event { id: 3, level: "error", message: "the disk is full" }
1 info O'Brien logged in
("error", 1)
Some(ColumnNotFound("message"))
```

`#[derive(FromRow)]` writes that implementation. The rule it uses is the simplest one available: a field is filled from the column with the same name. The struct's fields are `id`, `level` and `message`, the query selects `id, level, message`, and the three line up. The order they come back in does not matter, only the names; a column the struct has no field for is ignored.

A tuple also implements `FromRow`, by position rather than by name, which is why `(String, i64)` works for the grouped count. Tuples are good for a query whose columns are expressions, where there are no names worth matching.

The last query is the mistake this arrangement makes easy, and it is worth looking straight at: the struct asks for three columns, the SQL selects two, and nothing says so until the row arrives and `FromRow` goes looking for `message`. `ColumnNotFound("message")`, at runtime, in the one code path that was not exercised. Hold that thought until the next lesson.

`Option<T>` is how a nullable column is read: a `tag TEXT` column that is sometimes NULL is a `tag: Option<String>` field, and reading NULL into a plain `String` is a type error at runtime, not a silent empty string. SQLite's own type rules are looser than that — a column's declared type is an affinity, not a constraint, and a `TEXT` column will cheerfully store a number — which is one more reason the Rust side is worth being strict about.

## The three shapes of a failure

Everything above returns `Result<_, sqlx::Error>`. `sqlx::Error` is an enum with a dozen variants, and three of them account for nearly every failure a program like this meets:

```console runnable
$ cat src/main.rs
//! store: the three shapes a failure comes back in.
use sqlx::SqlitePool;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = SqlitePool::connect("sqlite:store.db").await?;

    let missing = sqlx::query("SELECT id FROM event WHERE id = ?")
        .bind(99i64)
        .fetch_one(&pool)
        .await;
    println!("{:?}", missing.err());

    let null = sqlx::query("INSERT INTO event (level, message) VALUES (?, ?)")
        .bind("info")
        .bind(None::<String>)
        .execute(&pool)
        .await;
    match null {
        Err(sqlx::Error::Database(e)) => println!(
            "{} / {} / {:?}",
            e.code().unwrap_or_default(),
            e,
            e.is_check_violation()
        ),
        other => println!("{other:?}"),
    }

    let nowhere = SqlitePool::connect("sqlite:/no/such/place.db").await;
    println!("{:?}", nowhere.err().map(|e| e.to_string()));
    Ok(())
}
$ cargo run -q 2>&1
Some(RowNotFound)
1299 / (code: 1299) NOT NULL constraint failed: event.message / false
Some("error returned from database: (code: 14) unable to open database file")
```

`RowNotFound` is `fetch_one` finding nothing. It has no payload: the query is not an error, the expectation was. When a missing row is an ordinary outcome rather than a bug, `fetch_optional` says so in the type and this variant never appears.

`Database(..)` wraps the database's own refusal, and that is the one to look inside. The boxed value behind it is a `DatabaseError` trait object: `code()` gives the driver's code as a string, `message()` the text, and a handful of question methods — `is_unique_violation`, `is_foreign_key_violation`, `is_check_violation` — ask what kind of rule was broken without matching on codes that differ between databases. Here the code is 1299, SQLite's extended `SQLITE_CONSTRAINT_NOTNULL`, and it is none of the three kinds asked about, so `is_check_violation` is false. Extended codes are the useful ones: the plain code is 19, `SQLITE_CONSTRAINT`, for every rule there is.

The third is the pool failing to give a connection at all, which for SQLite means the file could not be opened. Note where it surfaces: on `connect`, before any statement exists. A program that opens its database at startup finds out at startup.

`ColumnNotFound` is the fourth worth naming, met twice already: from `try_get` with a name the row does not have, and from `FromRow` with a field the query did not select.

## The program this module keeps

Put it together into something with a command line, because the rest of the module grows this program rather than starting over:

```console runnable
$ cat src/main.rs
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
$ rm -f store.db && cargo run -q -- add warn "disk is filling up" 2>&1
event 1
```

It is the same five pieces: a pool over a file that may need creating, a `schema` function that makes the table if it is not there, a match on the arguments, a bound insert, and a `query_as` that fills `Vec<Event>`. The slice pattern on `args` is the one from [[cli-and-io]]: collect the arguments into a `Vec<&str>` and match on `[..]`, so each command names exactly the shape it takes.

```console runnable
$ cargo run -q -- list
  1 warn  disk is filling up
$ cargo run -q -- add error "the disk is full"
event 2
$ cargo run -q -- list
  1 warn  disk is filling up
  2 error the disk is full
```

Two commands, one file, and a program that remembers. The next lesson takes the same SQL and makes the compiler read it.

```quiz
id: what-mode-rwc-does
question: "`SqlitePool::connect(\"sqlite:store.db\")` on a machine where `store.db` does not exist gives an error with code 14. What does adding `?mode=rwc` change?"
options:
  - text: "It allows sqlx to create the file, so the connection succeeds and the database starts empty"
    correct: true
  - text: "It creates the file and the tables the program's structs describe"
  - text: "It makes the connection read-write; without it a database can only be read"
  - text: "It retries the open until the file appears"
explain: "`rwc` is read, write, create: the three things the connection is allowed to do, and the `c` is the one that makes a missing file into a new empty database. Tables are still yours to create — nothing in sqlx reads your structs and writes SQL from them."
```

```quiz
id: why-string-sql-will-not-compile
question: "Why does `sqlx::query(&sql)`, where `sql` is a `String` built with `format!`, fail to compile?"
options:
  - text: "`sqlx::query` takes `impl SqlSafeStr`, which is implemented for `&'static str` and not for a `String` built at runtime"
    correct: true
  - text: "`String` is not `Send`, and the query has to cross an await point"
  - text: "The macro cannot check a query it cannot see at compile time"
  - text: "`sqlx::query` borrows the string for `'static`, and a local `String` does not live that long"
explain: "It is a trait bound chosen on purpose: a literal cannot contain anything an attacker typed, so `SqlSafeStr` is implemented for literals. Values belong in `.bind(..)`; a query whose shape really is dynamic uses `QueryBuilder`, or `AssertSqlSafe` after you have audited it."
```

```quiz
id: which-fetch-for-maybe
question: "A function looks up an event by id and should tell its caller, without an error, that there is no such event. Which is right?"
options:
  - text: "`fetch_optional`, which gives `Option<Row>` and leaves `Err` for things that really went wrong"
    correct: true
  - text: "`fetch_one`, and treat `Err(RowNotFound)` as the no-row case"
  - text: "`fetch_all`, and check whether the `Vec` is empty"
  - text: "`fetch`, and see whether the stream yields anything"
explain: "All four can be made to work, and only the first says in the type what the function means. `fetch_one` turns an ordinary outcome into an error the caller has to unpick; `fetch_all` allocates a `Vec` to hold at most one row."
```

```quiz
id: unbound-placeholder
question: "A statement has two `?` placeholders and the program calls `.bind` once. Who catches it?"
options:
  - text: "The database: sqlx does not count them, the unbound placeholder goes as NULL, and the `NOT NULL` on the column refuses it with code 1299"
    correct: true
  - text: "The compiler, because `bind` is typed"
    correct: false
  - text: "sqlx, before the statement is sent, with an error naming the missing parameter"
    correct: false
  - text: "Nobody: the second placeholder is filled with the first value again"
    correct: false
explain: "That is the shape of a mistake in this lesson's style of query — the SQL is a string and the checking happens at the far end. The next lesson moves the counting to the compiler."
```

```quiz
id: fromrow-by-name
question: "A struct derives `FromRow` with fields `id`, `level` and `message`, and a query selects only `id` and `level`. When does the program find out?"
options:
  - text: "When the row arrives: the derive fills each field from the column of the same name, and the missing one is a `ColumnNotFound` at run time"
    correct: true
  - text: "At compile time, because the derive reads the query"
    correct: false
  - text: "Never: the third field is left at its default"
    correct: false
  - text: "At connect time, when sqlx reads the schema"
    correct: false
explain: "The derive writes a by-name mapping and nothing more; it has never seen the SQL. This is the mistake the arrangement makes easy, and the reason the next lesson exists."
```

```quiz
id: nullable-is-option
question: "A `tag TEXT` column is sometimes NULL. What does reading it into a `tag: String` field do?"
options:
  - text: "Fails at run time with a type error: NULL is read as `Option<T>`, and a plain `String` is a promise the column does not keep"
    correct: true
  - text: "Gives an empty string, which is SQLite's representation of NULL"
    correct: false
  - text: "Gives the string NULL, in four characters"
    correct: false
  - text: "Skips the row"
    correct: false
explain: "A nullable column is an `Option<String>` field. Rust has no silent empty value to fall back on, which is the behaviour you want from a database that does."
```

```task
id: count-by-level
title: A count for each level
goal: |
  Give `store` a third command, `store count`, that prints one line for each level that appears in the table — the level, a space, and how many events have it — in alphabetical order by level, and nothing at all when the table is empty.

  Use one query that does the counting in SQL rather than reading every row and counting in Rust: `SELECT level, count(*) FROM event GROUP BY level ORDER BY level`. Fetch it as a `Vec<(String, i64)>`.
hints:
  - "A tuple implements `FromRow` by position, so `query_as::<_, (String, i64)>` needs no struct."
  - "`count(*)` comes back as an INTEGER, which is an `i64` on the Rust side."
  - "The new arm is `[\"count\"] => { .. }`, beside the two that are there."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_main count
checks:
  - name: it counts each level, in order
    run: |
      @include shared/lib.sh
      fresh || exit 0
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      $b add warn "disk is filling up again"
      $b count
    expect: |
      event 1
      event 2
      event 3
      error 1
      warn 2
    timeout: 300
  - name: an empty table counts nothing
    run: |
      @include shared/lib.sh
      fresh || exit 0
      $b count
      echo "lines $($b count | wc -l)"
      $b list
      echo done
    expect: |
      lines 0
      done
    timeout: 300
  - name: the counting is done by the database
    run: |
      @include shared/lib.sh
      grep -qi 'count(\*)' /home/learner/lab/store/src/main.rs && echo "in SQL" || echo "no count(*) in the source"
      grep -qi 'group by' /home/learner/lab/store/src/main.rs && echo grouped || echo "no GROUP BY in the source"
    expect: |
      in SQL
      grouped
    timeout: 120
solution: |
  cd /home/learner/lab/store
  cat > src/main.rs <<'RS'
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
          ["count"] => {
              let counts: Vec<(String, i64)> =
                  sqlx::query_as("SELECT level, count(*) FROM event GROUP BY level ORDER BY level")
                      .fetch_all(&pool)
                      .await?;
              for (level, n) in &counts {
                  println!("{level} {n}");
              }
          }
          _ => println!("usage: store add LEVEL MESSAGE | store list | store count"),
      }
      Ok(())
  }
  RS
```

```task
id: one-event-or-none
title: One event, or none
goal: |
  Give `store` a fourth command, `store get ID`, which prints the one event with that id in the same three columns `store list` uses, and prints `no event with id ID` when there is none. Neither case is an error: the program ends normally either way.

  The query must ask for the one row, not read the table and search it in Rust, and a missing row must not arrive as an `Err`.
hints:
  - "`fetch_optional` gives `Option<Event>`: `Some` is the row, `None` is the sentence."
  - "The id comes in as a `String`; `parse::<i64>()` makes it a number to bind, and an id that is not a number can simply be the sentence as well."
  - "The printing of a found event is the same `{:>3} {:<5} {}` the list arm uses."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_main count
checks:
  - name: an event that is there, and one that is not
    run: |
      @include shared/lib.sh
      fresh || exit 0
      $b add warn "disk is filling up"
      $b get 1
      $b get 9
      echo "status $?"
    expect: |
      event 1
        1 warn  disk is filling up
      no event with id 9
      status 0
    timeout: 300
  - name: the row is chosen by the database
    run: |
      @include shared/lib.sh
      fresh || exit 0
      $b add warn "one"
      $b add error "two"
      $b add info "three"
      $b get 2
      grep -q 'fetch_optional' /home/learner/lab/store/src/main.rs && echo optional || echo "no fetch_optional in the source"
    expect: |
      event 1
      event 2
      event 3
        2 error two
      optional
    timeout: 300
solution: |
  cd /home/learner/lab/store
  cat > src/main.rs <<'RS'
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
          ["count"] => {
              let counts: Vec<(String, i64)> =
                  sqlx::query_as("SELECT level, count(*) FROM event GROUP BY level ORDER BY level")
                      .fetch_all(&pool)
                      .await?;
              for (level, n) in &counts {
                  println!("{level} {n}");
              }
          }
          ["get", id] => {
              let found: Option<Event> = match id.parse::<i64>() {
                  Ok(id) => {
                      sqlx::query_as("SELECT id, level, message FROM event WHERE id = ?")
                          .bind(id)
                          .fetch_optional(&pool)
                          .await?
                  }
                  Err(_) => None,
              };
              match found {
                  Some(e) => println!("{:>3} {:<5} {}", e.id, e.level, e.message),
                  None => println!("no event with id {id}"),
              }
          }
          _ => println!("usage: store add LEVEL MESSAGE | store list | store count | store get ID"),
      }
      Ok(())
  }
  RS
```
