---
id: relations-and-queries
title: "Relations and queries"
summary: "One table is a list. Two tables with a key between them are a database, and the questions worth asking start there. This lesson gives `store` a `service` table and a foreign key from `event` to it, then works through what that buys: an inner join and the rows it leaves out, a left join and the `Option` the macro gives you for them, two columns that are both called id, counting across a join without counting the gaps, and the two inserts and deletes the foreign key refuses outright. It ends by turning one flat result into a shape of your own, and reading the plan the database made."
minutes: 55
objectives:
  - "Add a table and a foreign key to another table's primary key, with an index on it"
  - "Write an inner join and say which rows it drops"
  - "Write a left join, and read the `Option` the macro gives the far side's columns"
  - "Alias the columns of a join so that two ids do not collide"
  - "Count rows across a left join without counting the services that have none"
  - "Say what a foreign key refuses, and what `ON DELETE` would change"
  - "Turn one joined result into nested values in Rust, instead of a query per row"
sources:
  - title: "SQLite, Foreign key support"
    url: https://www.sqlite.org/foreignkeys.html
  - title: "SQLite, SELECT and the join clause"
    url: https://www.sqlite.org/lang_select.html
  - title: "SQLite, Aggregate functions"
    url: https://www.sqlite.org/lang_aggfunc.html
  - title: "SQLite, EXPLAIN QUERY PLAN"
    url: https://www.sqlite.org/eqp.html
  - title: "sqlx, Macro sqlx::query_as"
    url: https://docs.rs/sqlx/0.9.0/sqlx/macro.query_as.html
resources:
  - title: "SQLite, Query planning"
    url: https://www.sqlite.org/queryplanner.html
    kind: reference
    note: "How an index is chosen, and what a covering index is — the two words the plan in this lesson prints."
  - title: "SQLite, The ON CONFLICT clause"
    url: https://www.sqlite.org/lang_conflict.html
    kind: reference
    note: "What to do instead of failing when an insert hits a constraint, including the upsert the capstone uses."
  - title: "PostgreSQL, Foreign keys"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html#DDL-CONSTRAINTS-FK
    kind: reference
    note: "The same idea on the server the next lesson moves to, where the enforcement is never optional."
---

## A key that points at another table

Events come from somewhere, and until now `store` had nowhere to put that. The migration this lesson adds gives the database a second table and joins the two together:

```console runnable
$ cat migrations/20260101000003_service.sql
CREATE TABLE service (
    id   INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);
ALTER TABLE event ADD COLUMN service_id INTEGER REFERENCES service (id);
CREATE INDEX event_service ON event (service_id);
$ sqlite3 store.db "SELECT * FROM service"
1|api
2|worker
3|cron
$ sqlite3 store.db "SELECT id, level, service_id FROM event ORDER BY id"
1|warn|1
2|error|1
3|info|2
4|warn|
```

Three things in four lines of SQL. `service` has a primary key of its own and a name that cannot repeat, which is what UNIQUE means. `event.service_id` is an ordinary integer column with a REFERENCES clause on it: it holds the `id` of a row in `service`, and the database will not let it hold anything else. It is also nullable, which is deliberate — an event that belongs to no service is a real thing, and SQLite can only add a column to a table that already has rows if the new column's default is NULL anyway.

The index is not decoration. A foreign key is the column a join is written over, so it is the column the database will be searching by, and SQLite indexes a primary key automatically but never a column that points at one. Most slow joins are a missing index on this side of the relation.

One more thing is true of SQLite and of nowhere else: foreign keys are only enforced when the connection has asked for them. SQLite's own default is off, for compatibility with databases written before it supported them. sqlx turns the pragma on for every connection it opens, which the last lesson's settings printed, and that is why the rest of this lesson works at all.

## Joining

The question that needs two tables is the one about both: an event, and the name of the service it came from.

```console runnable
$ cat src/main.rs
//! store: every event that belongs to a service, with the service's name.
struct Line {
    id: i64,
    level: String,
    service: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let lines = sqlx::query_as!(
        Line,
        "SELECT event.id, event.level, service.name AS service
         FROM event
         JOIN service ON service.id = event.service_id
         ORDER BY event.id"
    )
    .fetch_all(&pool)
    .await?;
    for l in &lines {
        println!("{} {} {}", l.id, l.level, l.service);
    }
    Ok(())
}
$ cargo run -q 2>&1
1 warn api
2 error api
3 info worker
```

`JOIN service ON service.id = event.service_id` tells the database how a row of one table finds its row in the other. The columns of both are then available to select, and `service.name AS service` renames one on the way out so the struct has a field it can fill.

Count the rows. There are four events in the table and three lines of output. Event 4 has no service, so there is no row in `service` for it to pair with, and an inner join — which is what a plain JOIN is — keeps only the pairs. The rows that have no partner are gone. That is the single most common surprise in SQL: a join is also a filter.

## The rows with nothing on the other side

When the rows with no partner matter, the join is an outer one:

```console runnable
$ cat src/main.rs
//! store: every event, whether or not it has a service.
struct Line {
    id: i64,
    service: Option<String>,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let lines = sqlx::query_as!(
        Line,
        "SELECT event.id, service.name AS service
         FROM event
         LEFT JOIN service ON service.id = event.service_id
         ORDER BY event.id"
    )
    .fetch_all(&pool)
    .await?;
    for l in &lines {
        println!("{} {:?}", l.id, l.service);
    }
    Ok(())
}
$ cargo run -q 2>&1
1 Some("api")
2 Some("api")
3 Some("worker")
4 None
```

LEFT JOIN keeps every row of the left table and fills the right-hand columns with NULL where there was no match. So `service` for event 4 is NULL, and the macro knew that before the program ran: the field is an `Option<String>` even though `service.name` is NOT NULL in its own table, because the join is what makes it missable. Declare it as a `String` and the mismatch is a compile error:

```console runnable
$ cat src/main.rs
//! store: the same query, with the name declared as a String.
struct Line {
    id: i64,
    service: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let lines = sqlx::query_as!(
        Line,
        "SELECT event.id, service.name AS service
         FROM event
         LEFT JOIN service ON service.id = event.service_id
         ORDER BY event.id"
    )
    .fetch_all(&pool)
    .await?;
    println!("{}", lines.len());
    Ok(())
}
$ cargo build 2>&1 | head -10
   Compiling store v0.1.0 (/home/learner/lab/store)
error[E0277]: the trait bound `String: From<Option<String>>` is not satisfied
  --> src/main.rs:10:17
   |
10 |       let lines = sqlx::query_as!(
   |  _________________^
11 | |         Line,
12 | |         "SELECT event.id, service.name AS service
13 | |          FROM event
14 | |          LEFT JOIN service ON service.id = event.service_id
```

The macro expands to a struct literal, so the field it is filling is `service: <the column's type>.into()` — and there is no conversion from an `Option<String>` to a `String`, which is what that trait bound says. The fix is either the `Option` the macro asked for, or, when a plain value is what the program wants, the SQL that supplies one:

```console runnable
$ cat src/main.rs
//! store: the missing name filled in by the database rather than by Rust.
struct Line {
    id: i64,
    service: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let lines = sqlx::query_as!(
        Line,
        "SELECT event.id, coalesce(service.name, 'none') AS service
         FROM event
         LEFT JOIN service ON service.id = event.service_id
         ORDER BY event.id"
    )
    .fetch_all(&pool)
    .await?;
    for l in &lines {
        println!("{} {}", l.id, l.service);
    }
    Ok(())
}
$ cargo run -q 2>&1
1 api
2 api
3 worker
4 none
```

`coalesce` gives the first of its arguments that is not NULL, and the macro follows that reasoning: the column can no longer be NULL, so the field is a `String` again. Doing it in SQL rather than with `unwrap_or` in Rust is a matter of taste for a single column, and not a matter of taste at all once the value is something the database can also sort or group by.

## Two columns with one name

A join puts two tables' columns side by side, and tables have columns with the same names:

```console runnable
$ cat src/main.rs
//! store: two columns that are both called id.
struct Line {
    id: i64,
    name: String,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let lines = sqlx::query_as!(
        Line,
        "SELECT event.id, service.id, service.name
         FROM event
         JOIN service ON service.id = event.service_id"
    )
    .fetch_all(&pool)
    .await?;
    println!("{}", lines.len());
    Ok(())
}
$ cargo build 2>&1 | head -12
   Compiling store v0.1.0 (/home/learner/lab/store)
error[E0062]: field `id` specified more than once
  --> src/main.rs:10:17
   |
10 |       let lines = sqlx::query_as!(
   |  _________________^
11 | |         Line,
12 | |         "SELECT event.id, service.id, service.name
13 | |          FROM event
14 | |          JOIN service ON service.id = event.service_id"
15 | |     )
   | |     ^
```

Both tables have an `id`, so the macro wrote a struct literal that sets `id` twice, and E0062 is the ordinary error for exactly that. It is not a special case: a macro that expands to a struct literal gets the struct literal's errors. The fix is to name the columns as the struct wants them — `event.id AS id, service.id AS service_id` — and the habit worth forming in a query over more than one table is to alias every column that is not obviously one table's own.

## Counting without counting the gaps

Aggregates and joins together are where most reporting lives, and the gaps matter here too:

```console runnable
$ cat src/main.rs
//! store: how many events each service has, counting the ones that have none.
struct Tally {
    name: String,
    events: i64,
    rows: i64,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let tally = sqlx::query_as!(
        Tally,
        "SELECT service.name, count(event.id) AS events, count(*) AS rows
         FROM service
         LEFT JOIN event ON event.service_id = service.id
         GROUP BY service.id
         ORDER BY service.name"
    )
    .fetch_all(&pool)
    .await?;
    for t in &tally {
        println!("{:<7} events {} rows {}", t.name, t.events, t.rows);
    }
    Ok(())
}
$ cargo run -q 2>&1
api     events 2 rows 2
cron    events 0 rows 1
worker  events 1 rows 1
```

`GROUP BY service.id` makes one output row per service, and the aggregate functions then work over each group. `cron` has no events at all, and the left join gave it one row with every event column NULL — so `count(*)`, which counts rows, says 1, while `count(event.id)`, which counts non-NULL values of that column, says 0. The second is the number anyone asking the question meant. Across a left join, count the far table's key, not the rows.

Grouping by `service.id` rather than by `service.name` is the other habit: the id is the key, two services could one day share a name in a database without that UNIQUE, and SQLite will let you select `service.name` beside it because it is functionally dependent on the key.

## What the key refuses

With the pragma on, the foreign key is enforced in both directions:

```console runnable
$ cat src/main.rs
//! store: what the foreign key refuses.
#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let orphan = sqlx::query(
        "INSERT INTO event (level, message, service_id) VALUES ('warn', 'nowhere', 999)",
    )
    .execute(&pool)
    .await;
    println!(
        "an event for a service that is not there: {:?}",
        orphan.err().map(|e| e.to_string())
    );
    let busy = sqlx::query("DELETE FROM service WHERE name = 'api'")
        .execute(&pool)
        .await;
    println!(
        "a service that still has events:          {:?}",
        busy.err().map(|e| e.to_string())
    );
    let empty = sqlx::query("DELETE FROM service WHERE name = 'cron'")
        .execute(&pool)
        .await?;
    println!("a service with none: {} row deleted", empty.rows_affected());
    Ok(())
}
$ cargo run -q 2>&1
an event for a service that is not there: Some("error returned from database: (code: 787) FOREIGN KEY constraint failed")
a service that still has events:          Some("error returned from database: (code: 787) FOREIGN KEY constraint failed")
a service with none: 1 row deleted
```

An event cannot point at a service that is not there, and a service cannot be deleted while events still point at it. Code 787 is SQLite's foreign key violation, and the message is the same for both because the constraint is the same.

The second half of that is a policy, and a REFERENCES clause can state a different one. `ON DELETE SET NULL` would null the events' `service_id` and let the delete through; `ON DELETE CASCADE` would delete the events with the service. Written as it is, with neither, the policy is NO ACTION — the delete fails, and the application has to say what should happen to the events first. For a log that is the right default: deleting a service should not quietly delete its history, and the choice of what to do with the rows belongs in a command the user ran on purpose, which is what the first lesson's archive is for.

## One query, a shape of your own

A join gives back a flat table: the service's name is repeated on every one of its events. Programs usually want the other shape — a service with its events inside it — and the way to get it is one query and a fold in Rust:

```console runnable
$ cat src/main.rs
//! store: one query, turned into a service with its events inside it.
struct Row {
    service: String,
    id: i64,
    message: String,
}

/// A service, and what it has logged.
struct Service {
    name: String,
    events: Vec<(i64, String)>,
}

#[tokio::main]
async fn main() -> Result<(), sqlx::Error> {
    let pool = sqlx::SqlitePool::connect("sqlite:store.db").await?;
    let rows = sqlx::query_as!(
        Row,
        "SELECT service.name AS service, event.id, event.message
         FROM service
         JOIN event ON event.service_id = service.id
         ORDER BY service.name, event.id"
    )
    .fetch_all(&pool)
    .await?;

    let mut services: Vec<Service> = Vec::new();
    for row in rows {
        match services.last_mut() {
            Some(s) if s.name == row.service => s.events.push((row.id, row.message)),
            _ => services.push(Service {
                name: row.service,
                events: vec![(row.id, row.message)],
            }),
        }
    }
    for s in &services {
        println!("{} ({} events)", s.name, s.events.len());
        for (id, message) in &s.events {
            println!("  {id} {message}");
        }
    }
    Ok(())
}
$ cargo run -q 2>&1
api (2 events)
  1 disk is filling up
  2 the disk is full
worker (1 events)
  3 started
```

Ordering by the grouping column is what makes that loop a single pass: rows of the same service arrive together, so the code only ever looks at the last service it built. The temptation this avoids is the one with a name — the **N+1 query**: fetch the services, then run one query per service to fetch its events. It reads beautifully and it costs one round trip per row, which on a database over a network is the difference between a page that loads and a page that does not. One query that returns a hundred rows beats a hundred queries that return one.

## What the database actually does

The last thing worth being able to read is the plan. Prefix any query with EXPLAIN QUERY PLAN and SQLite says how it means to answer it:

```console runnable
$ sqlite3 store.db "EXPLAIN QUERY PLAN SELECT event.id FROM event JOIN service ON service.id = event.service_id WHERE service.name = \"api\""
QUERY PLAN
|--SEARCH service USING COVERING INDEX sqlite_autoindex_service_1 (name=?)
`--SEARCH event USING COVERING INDEX event_service (service_id=?)
```

Two searches, each using an index: the unique index behind `service.name` to find the service, and `event_service` — the index the migration created on the foreign key — to find its events. SEARCH means it jumped to the rows it needed. The word to look for in a plan that is too slow is SCAN, which means it read the whole table, and the fix for a SCAN on a join column is usually the index that was never created.

```quiz
id: what-a-left-join-gives-the-macro
question: "A query left-joins `service` and selects `service.name`, a column declared TEXT NOT NULL. What type does `query_as!` give that field?"
options:
  - text: "`Option<String>`, because the join can leave it with no row to take a name from"
    correct: true
  - text: "`String`, because the column is NOT NULL in the table it comes from"
    correct: false
  - text: "`Option<String>`, but only if the struct declares it that way"
    correct: false
  - text: "`String`, with an empty string for the rows that had no match"
    correct: false
explain: "Nullability is a property of the result, not of the table: an outer join invents a row of NULLs for every left-hand row with no partner, so the column can arrive missing however it was declared. The macro follows the database's description of the query, and declaring the field as a `String` gives a trait bound error about converting from `Option<String>`."
```

```quiz
id: counting-across-a-left-join
question: "`SELECT service.name, count(*) FROM service LEFT JOIN event ON event.service_id = service.id GROUP BY service.id` reports 1 for a service with no events. Why, and what counts them properly?"
options:
  - text: "The left join gives that service one all-NULL row, and `count(*)` counts rows; `count(event.id)` counts non-NULL ids, which is 0"
    correct: true
  - text: "`count(*)` includes the service's own row; `count(event.id) - 1` is the number of events"
    correct: false
  - text: "The GROUP BY is on the wrong column; grouping by `event.service_id` gives 0"
    correct: false
  - text: "A left join cannot be counted; the query needs an inner join and a separate query for the empty services"
    correct: false
explain: "`count(*)` asks how many rows are in the group, and there is one — the row the outer join made up. `count(expr)` asks how many of them have a value in that column, and the made-up row has none. Counting the far table's key is the habit; the inner join would also give the right number, by dropping the empty services entirely, which is usually not what the question wanted."
```

```quiz
id: n-plus-one
question: "A page shows twenty services and each one's events. Why is one joined query better than one query for the services and twenty more for their events?"
options:
  - text: "Each query is a round trip to the database, and twenty-one of them cost twenty-one waits instead of one"
    correct: true
  - text: "The joined query transfers less data, since the service's name is sent once"
    correct: false
  - text: "Twenty-one queries cannot be made consistent, while one query sees a single moment"
    correct: false
  - text: "sqlx opens a new connection per query, so the pool runs out"
    correct: false
explain: "Latency is what the N+1 pattern spends. The joined query actually transfers more bytes — the service's name repeats on every event row — and that is nearly always a trade worth making. The consistency point is real but secondary, and solvable with a transaction; the connection one is not true, since the pool hands the same connection back."
```

```quiz
id: foreign-keys-off-by-default
question: "The migration declares `REFERENCES service(id)` and a program inserts an event pointing at a service that does not exist. SQLite accepts it. Why?"
options:
  - text: "SQLite enforces foreign keys only when the connection has asked for them: the default is off, for compatibility with databases written before it supported them"
    correct: true
  - text: "A REFERENCES clause on a nullable column is advisory"
    correct: false
  - text: "The key is enforced on delete only, never on insert"
    correct: false
  - text: "The index on the column has to exist first, and it does not"
    correct: false
explain: "Turn it on per connection and the same insert is refused with code 787 — as is deleting a service that events still point at, because both are the same rule read from the two ends."
```

```quiz
id: two-ids-one-literal
question: "A `query_as!` joins two tables that each have an `id` column and selects both. What does the compiler say?"
options:
  - text: "E0062, a field specified more than once — the macro expands to a struct literal and the literal sets `id` twice; an alias on one of them is the fix"
    correct: true
  - text: "A sqlx error about an ambiguous column name"
    correct: false
  - text: "Nothing: the second column overwrites the first"
    correct: false
  - text: "E0063, a missing field, because neither `id` could be matched"
    correct: false
explain: "It is not a special case in the macro. Every error it produces is the ordinary error for the code it wrote, which is why they read the way they do."
```

```quiz
id: explain-query-plan
question: "`EXPLAIN QUERY PLAN` on the join prints SEARCH for both tables. What would SCAN have meant?"
options:
  - text: "That SQLite reads every row of that table: SEARCH means it jumps straight to the rows it wants through an index, and SCAN means it has no index to jump with"
    correct: true
  - text: "That the query was answered from a cache rather than the table"
    correct: false
  - text: "That the table was locked for the duration of the query"
    correct: false
  - text: "That the rows came back in the order they were inserted"
    correct: false
explain: "A SCAN on a table of four rows is nothing. A SCAN on the foreign-key column of a table that grows is the reason the migration created an index on it."
```

```task
id: by-service
title: Events by service
goal: |
  Give `store` a command `store by-service` that prints one line per service — its name, a space, and how many events it has — in alphabetical order by name, with a service that has no events printed as 0 rather than left out.

  One query does it. The lesson's counting example is the shape; the output here is just the name and the number.
hints:
  - "`FROM service LEFT JOIN event ON event.service_id = service.id` keeps the services with nothing."
  - "`count(event.id) AS events`, not `count(*)` — the outer join gives an empty service one row of NULLs."
  - "`GROUP BY service.id ORDER BY service.name`."
  - "A struct of `name: String` and `events: i64`, filled by `query_as!`."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_rel by-service
checks:
  - name: every service is counted, including the empty one
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b service api
      $b service cron
      $b add warn "disk is filling up" api
      $b add error "the disk is full" api
      $b by-service
    expect: |
      service 1
      service 2
      event 1
      event 2
      api 2
      cron 0
    timeout: 300
  - name: the counting is one query over a join
    run: |
      @include shared/lib.sh
      grep -qi 'left join' /home/learner/lab/store/src/main.rs && echo joined || echo "no LEFT JOIN in the source"
      grep -qi 'group by' /home/learner/lab/store/src/main.rs && echo grouped || echo "no GROUP BY in the source"
    expect: |
      joined
      grouped
    timeout: 120
solution: |
  cd /home/learner/lab/store
  cat > src/main.rs <<'RS'
  //! store: events that may belong to a service.
  use sqlx::SqlitePool;

  /// One line of the tally: a service, and how many events it has.
  struct Tally {
      name: String,
      events: i64,
  }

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
          ["by-service"] => {
              let tally = sqlx::query_as!(
                  Tally,
                  "SELECT service.name, count(event.id) AS events
                   FROM service
                   LEFT JOIN event ON event.service_id = service.id
                   GROUP BY service.id
                   ORDER BY service.name"
              )
              .fetch_all(&pool)
              .await?;
              for t in &tally {
                  println!("{} {}", t.name, t.events);
              }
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
          _ => println!("usage: store service NAME | store add LEVEL MESSAGE [SERVICE] | store list | store count | store by-service"),
      }
      Ok(())
  }
  RS
```

```task
id: events-of-a-service
title: The events of one service
goal: |
  Give `store` a command `store events NAME` that prints that service's events in the same three-column shape `store list` uses, oldest first.

  A name no service has is not the same thing as a service with nothing logged: an unknown name prints `no service NAME`, and a service with no events prints nothing at all.
hints:
  - "Look the name up first: `SELECT id FROM service WHERE name = ?` with `fetch_optional`."
  - "`let Some(service_id) = found else { .. }` is the shape — print the message and return."
  - "Then the events: `SELECT id, level, message FROM event WHERE service_id = ? ORDER BY id`."
  - "The line is the one `list` prints: `{:>3} {:<5} {}`."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_rel '"events"'
checks:
  - name: a service's events, an empty service, and a name nobody has
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b service api
      $b service cron
      $b add warn "disk is filling up" api
      $b add error "the disk is full"
      $b events api
      echo --
      $b events cron
      echo --
      $b events nope
    expect: |
      service 1
      service 2
      event 1
      event 2
        1 warn  disk is filling up
      --
      --
      no service nope
    timeout: 300
solution: |
  cd /home/learner/lab/store
  cat > src/main.rs <<'RS'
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
          ["events", name] => {
              let found = sqlx::query_scalar!("SELECT id FROM service WHERE name = ?", name)
                  .fetch_optional(&pool)
                  .await?;
              let Some(service_id) = found else {
                  println!("no service {name}");
                  return Ok(());
              };
              let events = sqlx::query_as!(
                  Event,
                  "SELECT id, level, message FROM event WHERE service_id = ? ORDER BY id",
                  service_id
              )
              .fetch_all(&pool)
              .await?;
              for e in &events {
                  println!("{:>3} {:<5} {}", e.id, e.level, e.message);
              }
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
          _ => println!("usage: store service NAME | store add LEVEL MESSAGE [SERVICE] | store list | store count | store events SERVICE"),
      }
      Ok(())
  }
  RS
```
