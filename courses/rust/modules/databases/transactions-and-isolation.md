---
id: transactions-and-isolation
title: "Transactions and isolation"
summary: "Some changes are only correct together. Moving a row from one table to another is two statements, and a program that runs them one at a time has a moment in the middle where the row is in both tables, or in neither — and a failure in that moment leaves it there for good. This lesson wraps statements in a transaction with `pool.begin`, commits it, watches a dropped one roll back, and looks at what another connection can see while it is open. It ends with the other half of the subject: what SQLite does when two writers meet, why the second one waits five seconds and then gives up, and what the settings are that decide it."
minutes: 50
objectives:
  - "Begin a transaction with `pool.begin`, run statements on it, and commit or roll back"
  - "Say what happens to a transaction that is dropped without either"
  - "Pass the transaction as the executor, and say what a query given the pool instead would do"
  - "Write a function that works the same inside a transaction and outside one"
  - "Read the pragmas sqlx sets on a SQLite connection, and change them with `SqliteConnectOptions`"
  - "Explain the error a second writer gets, how long it waits first, and what actually fixes it"
sources:
  - title: "sqlx, Struct sqlx::Transaction"
    url: https://docs.rs/sqlx/0.9.0/sqlx/struct.Transaction.html
  - title: "sqlx, Trait sqlx::Acquire"
    url: https://docs.rs/sqlx/0.9.0/sqlx/trait.Acquire.html
  - title: "sqlx, Struct sqlx::sqlite::SqliteConnectOptions"
    url: https://docs.rs/sqlx/0.9.0/sqlx/sqlite/struct.SqliteConnectOptions.html
  - title: "SQLite, File locking and concurrency"
    url: https://www.sqlite.org/lockingv3.html
  - title: "SQLite, Write-ahead logging"
    url: https://www.sqlite.org/wal.html
resources:
  - title: "SQLite, Transactions"
    url: https://www.sqlite.org/lang_transaction.html
    kind: reference
    note: "What BEGIN, COMMIT and ROLLBACK mean to SQLite, and the difference between a deferred and an immediate transaction."
  - title: "PostgreSQL, Transaction isolation"
    url: https://www.postgresql.org/docs/18/transaction-iso.html
    kind: reference
    note: "The four isolation levels and the three anomalies they rule out, on the database the fifth lesson of this module moves to."
  - title: "sqlx, Enum sqlx::sqlite::SqliteJournalMode"
    url: https://docs.rs/sqlx/0.9.0/sqlx/sqlite/enum.SqliteJournalMode.html
    kind: docs
    note: "The journal modes a SQLite connection can be opened in, including the WAL this lesson turns on."
---

## Two statements, one change

`store` now has a second table. The migration that came with this lesson added `archive`, which holds the same three columns, and the idea is the ordinary one: events that are no longer interesting move out of `event` so that the table people read stays small.

Moving a row is two statements — copy it in, then take it out — and here is a database where one event has been archived already:

```console runnable
$ sqlite3 store.db "SELECT id FROM event ORDER BY id" | tr "\n" " "
1 2 3 
$ sqlite3 store.db "SELECT id FROM archive ORDER BY id" | tr "\n" " "
2 
```

Doing the move one statement at a time, over the pool, reads perfectly well:

```console runnable
$ cat src/main.rs
//! store: move three events to the archive, one statement at a time.
use sqlx::SqlitePool;

async fn archive_one(pool: &SqlitePool, id: i64) -> Result<(), sqlx::Error> {
    sqlx::query!(
        "INSERT INTO archive (id, level, message) SELECT id, level, message FROM event WHERE id = ?",
        id
    )
    .execute(pool)
    .await?;
    sqlx::query!("DELETE FROM event WHERE id = ?", id)
        .execute(pool)
        .await?;
    Ok(())
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = SqlitePool::connect("sqlite:store.db").await?;
    for id in [1, 2, 3] {
        match archive_one(&pool, id).await {
            Ok(()) => println!("archived {id}"),
            Err(e) => {
                println!("event {id} failed: {e}");
                break;
            }
        }
    }
    Ok(())
}
$ cargo run -q 2>&1
archived 1
event 2 failed: error returned from database: (code: 1555) UNIQUE constraint failed: archive.id
$ sqlite3 store.db "SELECT id FROM event ORDER BY id" | tr "\n" " "
2 3 
$ sqlite3 store.db "SELECT id FROM archive ORDER BY id" | tr "\n" " "
1 2 
```

Event 1 moved. Event 2 was already in the archive, the insert hit the primary key, and the program stopped. Read the two listings again: `event` holds 2 and 3, `archive` holds 1 and 2. For the event that finished, that is right — and it is also a database left half way through a job nobody is coming back to, with three events to move, one moved and two not. Had the delete been the statement that failed rather than the insert, event 1 would now be in both tables instead. Either way the database spent a moment in a state the program never meant, and a crash in that moment would have made it permanent.

## One transaction

A transaction is the database's answer: a group of statements that either all happen or none of them do. sqlx starts one from the pool, and the value it gives back is the thing statements run on:

```console runnable
$ cat src/main.rs
//! store: the same three moves, inside one transaction.
use sqlx::SqliteConnection;

/// Move one event into the archive, over whichever connection the caller hands in.
async fn archive_one(conn: &mut SqliteConnection, id: i64) -> Result<(), sqlx::Error> {
    sqlx::query!(
        "INSERT INTO archive (id, level, message) SELECT id, level, message FROM event WHERE id = ?",
        id
    )
    .execute(&mut *conn)
    .await?;
    sqlx::query!("DELETE FROM event WHERE id = ?", id)
        .execute(&mut *conn)
        .await?;
    Ok(())
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let mut tx = pool.begin().await?;
    for id in [1, 2, 3] {
        if let Err(e) = archive_one(&mut tx, id).await {
            println!("event {id} failed: {e}");
            println!("the transaction is dropped without a commit");
            return Ok(());
        }
        println!("archived {id} so far");
    }
    tx.commit().await?;
    println!("committed");
    Ok(())
}
$ cargo run -q 2>&1
archived 1 so far
event 2 failed: error returned from database: (code: 1555) UNIQUE constraint failed: archive.id
the transaction is dropped without a commit
$ sqlite3 store.db "SELECT id FROM event ORDER BY id" | tr "\n" " "
1 2 3 
$ sqlite3 store.db "SELECT id FROM archive ORDER BY id" | tr "\n" " "
2 
```

The first move ran. The second failed. Nothing changed. `pool.begin()` takes a connection out of the pool, sends BEGIN on it, and gives back a `Transaction`. Every statement inside is given `&mut *tx` instead of `&pool` — the star takes the transaction's connection out of the wrapper, and the `&mut` is sqlx's way of saying that a connection runs one statement at a time.

The ending is the part worth remembering. A `Transaction` that is dropped rolls back: its `Drop` sends the rollback for you, so an early return, a `?` that propagates, or a panic all leave the database as it was. There is no path out of the function that forgets. What there is no default for is the other ending — a transaction only commits if you say so:

```console runnable
$ cat src/main.rs
//! store: the two events that can be moved, in one transaction, committed.
use sqlx::SqliteConnection;

async fn archive_one(conn: &mut SqliteConnection, id: i64) -> Result<(), sqlx::Error> {
    sqlx::query!(
        "INSERT INTO archive (id, level, message) SELECT id, level, message FROM event WHERE id = ?",
        id
    )
    .execute(&mut *conn)
    .await?;
    sqlx::query!("DELETE FROM event WHERE id = ?", id)
        .execute(&mut *conn)
        .await?;
    Ok(())
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let mut tx = pool.begin().await?;
    for id in [1, 3] {
        archive_one(&mut tx, id).await?;
    }
    tx.commit().await?;
    println!("committed");
    Ok(())
}
$ cargo run -q 2>&1
committed
$ sqlite3 store.db "SELECT id FROM event ORDER BY id" | tr "\n" " "
2 
$ sqlite3 store.db "SELECT id FROM archive ORDER BY id" | tr "\n" " "
1 2 3 
```

`tx.commit()` consumes the transaction, so there is no using it afterwards, and `tx.rollback()` is the same ending written out loud for when you mean it rather than merely allow it.

## What the rest of the program sees

An open transaction is private to the connection it is on. Anything else holding a connection — another task, another process, the pool handing one to the next caller — sees the database as it was before:

```console runnable
$ cat src/main.rs
//! store: what the rest of the program sees while a transaction is open.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let mut tx = pool.begin().await?;
    sqlx::query!("DELETE FROM event WHERE id = 1")
        .execute(&mut *tx)
        .await?;
    let inside = sqlx::query_scalar!("SELECT count(*) FROM event")
        .fetch_one(&mut *tx)
        .await?;
    let outside = sqlx::query_scalar!("SELECT count(*) FROM event")
        .fetch_one(&pool)
        .await?;
    println!("inside the transaction {inside}, from another connection {outside}");
    tx.rollback().await?;
    let after = sqlx::query_scalar!("SELECT count(*) FROM event")
        .fetch_one(&pool)
        .await?;
    println!("after the rollback {after}");
    Ok(())
}
$ cargo run -q 2>&1
inside the transaction 2, from another connection 3
after the rollback 3
```

That is why `&mut *tx` matters so much. A query handed `&pool` while a transaction is open goes out over a different connection, so it reads the old data and writes outside the transaction, where no rollback will reach it. It compiles, it looks the same, and it is the one mistake in this lesson that produces no error at all.

```diagram pool-connections
One pool and three connections: one lent for a single statement, one held by a transaction until it commits, and the one a stray &pool reaches for.
```

## A function that does not care

The functions above took `&SqlitePool` or a transaction and so could only be called one way. The type to write instead is the connection itself:

```console runnable
$ cat src/main.rs
//! store: one function, called over a pooled connection and inside a transaction.
use sqlx::{Acquire, SqliteConnection};

/// How many events there are, over whichever connection the caller hands in.
async fn count(conn: &mut SqliteConnection) -> Result<i64, sqlx::Error> {
    sqlx::query_scalar!("SELECT count(*) FROM event")
        .fetch_one(conn)
        .await
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let mut held = pool.acquire().await?;
    println!("over a pooled connection: {}", count(&mut held).await?);

    let mut tx = held.begin().await?;
    sqlx::query!("DELETE FROM event").execute(&mut *tx).await?;
    println!("inside the transaction: {}", count(&mut tx).await?);
    tx.rollback().await?;
    println!("after the rollback: {}", count(&mut held).await?);
    Ok(())
}
$ cargo run -q 2>&1
over a pooled connection: 3
inside the transaction: 0
after the rollback: 3
```

`&mut SqliteConnection` is what both sides can produce. A pooled connection derefs to one; a transaction derefs to one; so the same function serves a caller who wants a single statement and a caller who is in the middle of five. That `held.begin()` is the other half of it — the `Acquire` trait puts `begin` on a connection as well as on the pool, so a function given a connection can start a transaction of its own.

This is the shape to reach for when the work spreads over several functions: pass the connection, let the caller decide whether there is a transaction around it, and keep `begin` and `commit` in one place at the top where the unit of work is actually known.

## One writer at a time

The other half of transactions is what happens when two of them meet. That depends on the database, and SQLite's answer is the simplest one there is: one writer, for the whole file. What sqlx has set up for you is worth reading before anything else:

```console runnable
$ cat src/main.rs
//! store: what a sqlx SQLite connection is set to, and what it can be set to instead.
use sqlx::{Row, sqlite::SqliteConnectOptions};
use std::str::FromStr;

async fn settings(pool: &sqlx::SqlitePool) -> Result<String, sqlx::Error> {
    let j: String = sqlx::query("PRAGMA journal_mode")
        .fetch_one(pool)
        .await?
        .get(0);
    let b: i64 = sqlx::query("PRAGMA busy_timeout")
        .fetch_one(pool)
        .await?
        .get(0);
    let f: i64 = sqlx::query("PRAGMA foreign_keys")
        .fetch_one(pool)
        .await?
        .get(0);
    Ok(format!(
        "journal {j}, busy timeout {b} ms, foreign keys {f}"
    ))
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let plain = sqlx::SqlitePool::connect("sqlite:plain.db?mode=rwc").await?;
    println!("as sqlx connects:   {}", settings(&plain).await?);
    println!("max connections {}", plain.options().get_max_connections());

    let options = SqliteConnectOptions::from_str("sqlite:tuned.db")?
        .create_if_missing(true)
        .journal_mode(sqlx::sqlite::SqliteJournalMode::Wal)
        .busy_timeout(std::time::Duration::from_secs(10));
    let tuned = sqlx::SqlitePool::connect_with(options).await?;
    println!("with options:       {}", settings(&tuned).await?);
    Ok(())
}
$ cargo run -q 2>&1
as sqlx connects:   journal delete, busy timeout 5000 ms, foreign keys 1
max connections 10
with options:       journal wal, busy timeout 10000 ms, foreign keys 1
```

Three of those come from sqlx rather than from SQLite's own defaults. The journal is `delete`, SQLite's traditional rollback journal. The busy timeout is five seconds — SQLite's own default is zero. Foreign keys are on, which SQLite leaves off for compatibility, and which the next lesson depends on. The pool holds up to ten connections, all to the same file.

Now two writers, both from that pool:

```console runnable
$ cat src/main.rs
//! store: a second writer while the first transaction is still open.
use std::time::Instant;

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:plain.db?mode=rwc").await?;
    sqlx::query("CREATE TABLE IF NOT EXISTS t (id INTEGER PRIMARY KEY)")
        .execute(&pool)
        .await?;
    let mut first = pool.begin().await?;
    sqlx::query("INSERT INTO t DEFAULT VALUES")
        .execute(&mut *first)
        .await?;

    let start = Instant::now();
    let mut second = pool.begin().await?;
    let tried = sqlx::query("INSERT INTO t DEFAULT VALUES")
        .execute(&mut *second)
        .await;
    println!(
        "the second writer: {:?}",
        tried.err().map(|e| e.to_string())
    );
    println!("it waited about {} seconds", start.elapsed().as_secs());
    first.commit().await?;
    Ok(())
}
$ cargo run -q 2>&1
the second writer: Some("error returned from database: (code: 5) database is locked")
it waited about 5 seconds
```

The second transaction waited the whole busy timeout and then failed with code 5. The timeout is not a queue: it is SQLite retrying for five seconds in the hope that the other writer finishes, and the first writer here was never going to, because the program was blocking on the second one. Deadlock is the right word for it, and the database broke it by giving up.

Three things follow, and they are the practical content of this lesson:

- **Hold a write transaction for as little time as possible.** Everything that can be prepared before BEGIN should be. Never await something slow — a network call, a prompt, a sleep — with a transaction open.
- **Never open a second transaction while holding the first**, on the same database, in the same task. It cannot work and the timeout turns it into a five-second pause before the error.
- **Turn WAL on** for anything with more than one process, as the second half of the settings example does. It does not make two writers possible, but it stops readers and the writer from blocking each other, which is where most of the contention in a read-heavy program actually is.

## Isolation, in one paragraph

Isolation is the rule for what one transaction may see of another's unfinished work, and the names come from SQL's four levels: read uncommitted, read committed, repeatable read, and serializable. SQLite has effectively one — a transaction sees the database as it was when it started, and writers do not overlap, which is serializable by having nothing to interleave. PostgreSQL, where many transactions really do run at once, defaults to read committed, where each statement sees everything committed before it began; asks for repeatable read when a transaction needs the same answer twice; and offers serializable, which detects the cases where concurrent transactions would have produced a result no serial order could, and makes one of them fail so it can be retried. The fifth lesson of this module is where that becomes real. The rule it brings with it is already visible here: a transaction that can fail for reasons outside your code is a transaction the program has to be able to run again.

```quiz
id: a-dropped-transaction
question: "A function begins a transaction, runs two statements, and returns early with `?` on the second because it failed. What is in the database?"
options:
  - text: "Neither statement's work: dropping the transaction rolls it back"
    correct: true
  - text: "The first statement's work, because it succeeded before the error"
    correct: false
  - text: "Neither, but only because sqlx noticed the error — a plain early return would have committed"
    correct: false
  - text: "It is undefined until the connection is returned to the pool and reused"
    correct: false
explain: "`Transaction` rolls back in its `Drop`, so every way out of the function that is not an explicit `commit` leaves the database as it was — the error path, an early `return`, a panic. Committing is the only ending you have to write."
```

```quiz
id: the-executor-inside
question: "Inside an open transaction, a query is run with `.execute(&pool)` instead of `.execute(&mut *tx)`. What happens?"
options:
  - text: "It runs on a different connection, outside the transaction, and a later rollback does not undo it"
    correct: true
  - text: "sqlx detects the open transaction on the pool and routes the query into it"
    correct: false
  - text: "It fails to compile, because a pool is not an executor while a transaction is open"
    correct: false
  - text: "It blocks until the transaction commits, then runs"
    correct: false
explain: "The pool hands out whatever connection is free, and the transaction lives on one particular connection. The second query is simply a different session: it cannot see the transaction's uncommitted rows, its own writes are not covered by the rollback, and on SQLite a write from it can collide with the open transaction's lock. Nothing complains, which is what makes it worth knowing."
```

```quiz
id: the-second-writer
question: "A SQLite program fails with code 5, database is locked, about five seconds after it asked. What does that tell you?"
options:
  - text: "Another write transaction was open the whole time, and the busy timeout ran out waiting for it"
    correct: true
  - text: "The file is open by another process in a mode that excludes writers, and no amount of waiting would help"
    correct: false
  - text: "The pool ran out of connections, so the query never reached the database"
    correct: false
  - text: "WAL mode is off, and in WAL mode two writers can proceed at once"
    correct: false
explain: "The five seconds is the busy timeout sqlx sets, spent retrying. The fix is to stop having two write transactions open at the same time — shorten them, and never begin one while holding another. WAL is worth turning on, but it separates readers from the writer; two writers still take turns."
```

```quiz
id: connection-as-the-parameter
question: "A function does one step of the work and should be callable both on its own and inside a transaction. What should it take?"
options:
  - text: "`&mut SqliteConnection`: a pooled connection derefs to one and a transaction derefs to one, so both callers can produce it"
    correct: true
  - text: "`&SqlitePool`, and the caller begins a transaction on it when it wants one"
    correct: false
  - text: "A generic over `Executor`, which is the only way to accept both"
    correct: false
  - text: "Two functions, because the two cases cannot share code"
    correct: false
explain: "That is the shape for work spread over several functions: pass the connection, let the caller decide whether there is a transaction around it, and keep `begin` and `commit` in one place at the top."
```

```quiz
id: wal-does-not-add-writers
question: "A SQLite database is switched to WAL. What changes about two tasks writing at the same time?"
options:
  - text: "Nothing: there is still one writer for the whole file — what WAL buys is that readers and the writer stop blocking each other"
    correct: true
  - text: "Both writes proceed, because WAL gives each writer its own log"
    correct: false
  - text: "The second writer fails immediately instead of waiting for the busy timeout"
    correct: false
  - text: "Writes are serialized by the pool rather than by SQLite"
    correct: false
explain: "Turn WAL on for anything with more than one process — most of what looks like contention in a mixed read-and-write program is a reader and the writer, and that is the part it fixes."
```

```quiz
id: isolation-in-sqlite
question: "Where does SQLite sit among the four isolation levels — read uncommitted, read committed, repeatable read, serializable?"
options:
  - text: "Effectively serializable, and it gets there the blunt way: one writer at a time for the whole database, so there is no unfinished work of another writer to see"
    correct: true
  - text: "Read committed, like most servers by default"
    correct: false
  - text: "Read uncommitted, because a transaction on the same connection sees its own writes"
    correct: false
  - text: "It has no isolation level, because it has no transactions"
    correct: false
explain: "The levels are a rule for what one transaction may see of another's unfinished work. With a single writer the question barely arises — which is also why the server in the next lesson has more to say about it."
```

```task
id: archive-a-level
title: Archive a level
goal: |
  Give `store` a command `store archive LEVEL` that moves every event of that level into the `archive` table — inserting them there and deleting them from `event` — and prints `archived N`, where N is how many rows moved.

  The two statements are one change: if either fails, the database must look exactly as it did before. The folder's migrations already made `archive`, with the same three columns as `event` and the same primary key.
hints:
  - "`let mut tx = pool.begin().await?;`, statements on `&mut *tx`, and `tx.commit().await?;` at the end."
  - "One INSERT moves them all: `INSERT INTO archive (id, level, message) SELECT id, level, message FROM event WHERE level = ?`."
  - "`execute` gives back a result with `rows_affected()` on it, which is the number to print."
  - "The delete is the same WHERE clause, on `event`."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_tx archive
checks:
  - name: the events of that level move, and the others stay
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      $b add warn "disk is filling up again"
      $b archive warn
      $b list
      sqlite3 store.db "SELECT id, level FROM archive ORDER BY id"
    expect: |
      event 1
      event 2
      event 3
      archived 2
        2 error the disk is full
      1|warn
      3|warn
    timeout: 300
  - name: a move that cannot finish leaves everything where it was
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b add warn "disk is filling up"
      $b add error "the disk is full"
      sqlite3 store.db "INSERT INTO archive (id, level, message) VALUES (1, 'warn', 'already there')"
      $b archive warn 2>&1 | grep -qi constraint && echo refused || echo "the clash was not reported"
      $b list
    expect: |
      event 1
      event 2
      refused
        1 warn  disk is filling up
        2 error the disk is full
    timeout: 300
  - name: the move is one transaction
    run: |
      @include shared/lib.sh
      grep -q 'begin()' /home/learner/lab/store/src/main.rs && echo "one transaction" || echo "no pool.begin() in the source"
      grep -q 'commit()' /home/learner/lab/store/src/main.rs && echo committed || echo "no commit() in the source"
    expect: |
      one transaction
      committed
    timeout: 120
solution: |
  cd /home/learner/lab/store
  cat > src/main.rs <<'RS'
  //! store: add an event, list what is there, count them, or archive a level.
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
          ["archive", level] => {
              let mut tx = pool.begin().await?;
              let moved = sqlx::query!(
                  "INSERT INTO archive (id, level, message)
                   SELECT id, level, message FROM event WHERE level = ?",
                  level
              )
              .execute(&mut *tx)
              .await?;
              sqlx::query!("DELETE FROM event WHERE level = ?", level)
                  .execute(&mut *tx)
                  .await?;
              tx.commit().await?;
              println!("archived {}", moved.rows_affected());
          }
          _ => println!("usage: store add LEVEL MESSAGE | store list | store count | store archive LEVEL"),
      }
      Ok(())
  }
  RS
```

```task
id: all-or-nothing
title: All of them or none of them
goal: |
  Give `store` a command `store add-many LEVEL:MESSAGE ...` that takes any number of pairs and writes them all in one transaction, then prints `added N`.

  An argument with no colon in it is a mistake, and a mistake must cost nothing: print `bad pair: ARGUMENT` and leave the database exactly as it was, including the pairs that came before the bad one and were already inserted.
hints:
  - "`[\"add-many\", ref pairs @ ..] => { .. }` matches the command and binds the rest as a slice."
  - "`pair.split_once(':')` gives `Option<(&str, &str)>`; `let Some((level, message)) = .. else { .. }` is the shape that handles the mistake and leaves."
  - "Returning from inside the loop drops the transaction, which rolls it back — there is nothing to undo by hand."
  - "The commit goes after the loop, and `added N` after that."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_tx add-many
checks:
  - name: every pair goes in
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b add-many warn:one error:two
      $b list
    expect: |
      added 2
        1 warn  one
        2 error two
    timeout: 300
  - name: a bad pair costs the ones before it
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b add-many warn:one nope error:two
      $b count
    expect: |
      bad pair: nope
      0 events
    timeout: 300
solution: |
  cd /home/learner/lab/store
  cat > src/main.rs <<'RS'
  //! store: add an event, add several at once, list what is there, or count them.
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
          ["add-many", ref pairs @ ..] => {
              let mut tx = pool.begin().await?;
              let mut added = 0;
              for pair in pairs {
                  let Some((level, message)) = pair.split_once(':') else {
                      println!("bad pair: {pair}");
                      return Ok(());
                  };
                  sqlx::query!(
                      "INSERT INTO event (level, message) VALUES (?, ?)",
                      level,
                      message
                  )
                  .execute(&mut *tx)
                  .await?;
                  added += 1;
              }
              tx.commit().await?;
              println!("added {added}");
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
          _ => println!("usage: store add LEVEL MESSAGE | store add-many LEVEL:MESSAGE... | store list | store count"),
      }
      Ok(())
  }
  RS
```
