---
id: migrations
title: "Migrations"
summary: "The schema `store` has been using was a `CREATE TABLE IF NOT EXISTS` run at startup, which can make a table and nothing else: it cannot add a column, it leaves no record of what the database has been through, and it gives a second developer nothing to read. This lesson replaces it with migrations — numbered files of SQL, a table in the database recording which of them have run, and a checksum that refuses to let a file change after the fact. By the end `store` builds its own schema from the folder, you have changed a live table twice, and you know why a migration a database has already applied is no longer yours to edit."
minutes: 50
objectives:
  - "Write a migration with `cargo sqlx migrate add` and apply it with `migrate run`"
  - "Read `_sqlx_migrations` and say what each of its columns records"
  - "Embed the folder in the program with `sqlx::migrate!()` and apply what is missing at startup"
  - "Say why a new migration file needs a rebuild before the program knows it exists"
  - "Explain the error a modified migration gives, and fix it the way the tool intends"
  - "Write a reversible migration, revert it, and say why down migrations are rarer than they look"
sources:
  - title: "sqlx, Macro sqlx::migrate"
    url: https://docs.rs/sqlx/0.9.0/sqlx/macro.migrate.html
  - title: "sqlx, Struct sqlx::migrate::Migrator"
    url: https://docs.rs/sqlx/0.9.0/sqlx/migrate/struct.Migrator.html
  - title: "sqlx-cli, the readme: the migrate commands"
    url: https://github.com/launchbadge/sqlx/blob/main/sqlx-cli/README.md
  - title: "SQLite, The ALTER TABLE command"
    url: https://www.sqlite.org/lang_altertable.html
  - title: "SQLite, CHECK constraints"
    url: https://www.sqlite.org/lang_createtable.html#check_constraints
resources:
  - title: "SQLite, Making other kinds of table schema changes"
    url: https://www.sqlite.org/lang_altertable.html#otheralter
    kind: reference
    note: "The twelve-step procedure for a change SQLite's own ALTER TABLE cannot make — the second task of this lesson is a short version of it."
  - title: "sqlx, Enum sqlx::migrate::MigrateError"
    url: https://docs.rs/sqlx/0.9.0/sqlx/migrate/enum.MigrateError.html
    kind: docs
    note: "Every way a migration run can fail, including the version mismatch a modified file gives."
  - title: "PostgreSQL, ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
    note: "The other database this module uses, where most schema changes are a single statement and the question is which of them lock the table."
---

## A schema with no history

`store` makes its own table. The first thing it does after connecting is a `CREATE TABLE IF NOT EXISTS`, which is why running it in an empty folder works, and the whole of the schema is that one statement:

```console runnable
$ sqlite3 store.db ".schema"
CREATE TABLE event (
            id      INTEGER PRIMARY KEY,
            level   TEXT NOT NULL,
            message TEXT NOT NULL
        );
```

That is enough for a program with one table that never changes, and nothing beyond it. Adding a column cannot be written that way — there is no ALTER TABLE IF THE COLUMN IS NOT THERE. Neither can a rename, an index, or a constraint. Worse, the database has no idea what it has been through: a file that came from a colleague and a file that came from last year's release look the same, and the only way to find out which is which is to read the tables and guess.

A **migration** is the other way round. The schema lives in a folder of small SQL files, each with a number; the database keeps a table of which numbers it has run; and bringing a database up to date means running the ones it has not. The history is the folder, it is in the commit, and it is reviewed like any other code.

## A numbered file of SQL

sqlx-cli writes the file and names it:

```console runnable
$ cargo sqlx migrate add create_event
Creating migrations/20261017060340_create_event.sql
$ wc -c migrations/*
29 migrations/20261017060340_create_event.sql
$ cat > migrations/20261017060340_create_event.sql
CREATE TABLE event (
    id      INTEGER PRIMARY KEY,
    level   TEXT NOT NULL,
    message TEXT NOT NULL
);
```

The name is a **version** and a **description**, split at the first underscore. The version is the moment the file was made, as a number — year, month, day, hour, minute, second — so that files sort into the order they were written no matter who wrote them or on which branch. The file arrives holding a single placeholder comment, which is the 29 bytes `wc` counted, and replacing it with the real statement is the whole of writing a migration.

Applying it is one more command. SQLite needs the file to exist before anything can connect to it, and `sqlx database create` is the command for that — it reads the same `DATABASE_URL` the macros read:

```console runnable
$ rm store.db
$ sqlx database create
$ sqlx migrate run
Applied 20261017060340/migrate create event (1.35325ms)
$ sqlx migrate info
20261017060340/installed create event
```

`migrate run` applies every version the database has not got yet, in order, and says what it did and how long each took. `migrate info` is the same list without the doing: one line per file, each marked installed or pending.

## The record the database keeps

The marking is not a guess. The first time sqlx applies anything to a database it makes itself a table:

```console runnable
$ sqlite3 store.db ".schema _sqlx_migrations"
CREATE TABLE _sqlx_migrations (
    version BIGINT PRIMARY KEY,
    description TEXT NOT NULL,
    installed_on TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    success BOOLEAN NOT NULL,
    checksum BLOB NOT NULL,
    execution_time BIGINT NOT NULL
);
$ sqlite3 store.db "SELECT version, description, success, length(checksum) FROM _sqlx_migrations"
20261017060340|create event|1|48
```

One row per applied migration. `version` is the number from the file name and the primary key, so the same version cannot be applied twice. `description` is the rest of the name, with the underscores turned back into spaces. `installed_on` and `execution_time` are for the person reading afterwards. `success` records whether the file ran to the end. And `checksum` is 48 bytes of hash over the file's contents, which is the column this lesson comes back to.

## The program applies its own

Running a command by hand before the program starts is one way to live. The other is for the program to do it, and `sqlx::migrate!()` is the macro for that: it reads the migrations folder while the crate compiles and bakes every file into the binary, as a `Migrator`.

```console runnable
$ cat src/main.rs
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
$ cargo build -q 2>&1 && echo built
built
```

The `schema` function is gone, and with it the `CREATE TABLE IF NOT EXISTS` that stood in for a schema. In its place one line, which applies whatever the database is missing and does nothing at all when it is up to date. Because the files are inside the binary, it works anywhere — a folder with nothing in it gets the whole schema:

```console runnable
$ cd /var/tmp/elsewhere && ls
$ ~/lab/store/target/debug/store add warn "disk is filling up"
event 1
$ ~/lab/store/target/debug/store list
  1 warn  disk is filling up
$ sqlite3 store.db "SELECT version, description FROM _sqlx_migrations"
20261017060340|create event
```

That is the right shape for a command-line program, where one copy runs at a time and the database is a file beside it. A service with several copies starting at once is a different question, and the usual answer there is to apply the migrations as their own step in the deployment, before the new code starts, rather than from inside every instance.

## A second migration

The point of the folder is the second file, and the hundredth. An index on the column `store list` sorts and filters by:

```console runnable
$ cargo sqlx migrate add index_by_level
Creating migrations/20261017060344_index_by_level.sql
$ echo "CREATE INDEX event_level ON event (level);" > migrations/20261017060344_index_by_level.sql
$ sqlx migrate run
Applied 20261017060344/migrate index by level (2.133083ms)
$ sqlx migrate info
20261017060340/installed create event
20261017060344/installed index by level
```

Two files, two rows, and a database that can be brought from nothing to here in one command.

## The folder is read while the crate compiles

`sqlx::migrate!()` is a macro, so everything the lesson before this one said about build time applies to it as well. The new file exists on disk and the running binary has never heard of it:

```console runnable
$ cargo build -q && echo built
built
$ cd /var/tmp/again && ~/lab/store/target/debug/store count
0 events
$ sqlite3 store.db "SELECT description FROM _sqlx_migrations"
create event
$ touch src/main.rs && cargo build -q && echo built
built
$ cd /var/tmp/again && ~/lab/store/target/debug/store count
0 events
$ sqlite3 store.db "SELECT description FROM _sqlx_migrations"
create event
index by level
```

The first build printed that it was finished without compiling anything — nothing cargo watches had changed, and a `.sql` file in a folder is not one of the crate's inputs. So the binary that ran was the one from before, with one migration in it, and it left the database one short. Touching the source made cargo rebuild, the macro read the folder again, and running the same binary against the same database applied what was missing. After adding a migration, build on purpose: touch the file the macro is in, or run `cargo clean -p` on the crate.

## A migration that has run is not yours to edit

Here is what the checksum is for. Change a file the database has already applied, by as little as one comment, and the next run refuses:

```console runnable
$ echo "-- the first table" >> migrations/20261017060340_create_event.sql
$ sqlx migrate run
error: migration 20261017060340 was previously applied but has been modified
$ sed -i '$ d' migrations/20261017060340_create_event.sql
$ sqlx migrate run
$ echo "nothing to apply, nothing printed"
nothing to apply, nothing printed
```

The database recorded a hash of what it ran. The file no longer hashes to that, so sqlx cannot tell whether the change is harmless or a schema it never applied, and it stops rather than guess. Taking the line back out makes the hashes agree again, and the run goes back to doing nothing.

This is a rule about everyone else, not about you. Your own database could be dropped and rebuilt in a second. The colleague who applied that file last week, and the server that applied it in March, cannot be — they have the old version and no way to learn about the new one. So a migration is append-only once it has left your machine: the fix for a mistake in an applied migration is another migration, and the fix for a mistake in one you have not pushed yet is to edit it and rebuild your database.

## Undoing one

A migration added with `-r` is written in two halves, and the second half says how to take it back:

```console runnable
$ cargo sqlx migrate add -r add_note
Creating migrations/20261017060347_add_note.up.sql
Creating migrations/20261017060347_add_note.down.sql
$ ls migrations
20261017060347_add_note.down.sql
20261017060347_add_note.up.sql
$ cat migrations/*_add_note.up.sql migrations/*_add_note.down.sql
CREATE TABLE note (id INTEGER PRIMARY KEY, body TEXT NOT NULL);
DROP TABLE note;
$ export DATABASE_URL=sqlite:notes.db
$ sqlx database create && sqlx migrate run
Applied 20261017060347/migrate add note (851.375µs)
$ sqlite3 notes.db ".tables"
_sqlx_migrations  note            
$ sqlx migrate revert
Applied 20261017060347/revert add note (4.404042ms)
$ sqlite3 notes.db ".tables"
_sqlx_migrations
$ sqlx migrate info
20261017060347/pending add note
```

`migrate revert` runs the down file of the last applied migration and takes its row out of `_sqlx_migrations`, which is why `info` then shows it pending again. Revert undoes one migration per command, newest first.

Down migrations are worth less than they look. A down file that drops a column loses the data in that column, which makes it a destructive operation dressed as an undo, and the last thing a service with real traffic wants is an automated way to run it. In practice they are a development convenience — a way to test a migration twice without rebuilding the database — and production goes forward: a mistake in a deployed schema is fixed by writing the next migration.

## What SQLite will and will not alter

The last thing to know is what the SQL in these files can say, and it depends on the database. SQLite's `ALTER TABLE` can rename a table, rename a column, add a column and drop a column, and that is the whole list. There is no way to add a constraint, change a column's type, or make an existing column NOT NULL.

What SQLite's own documentation prescribes instead is a rebuild: create a new table with the schema you want, copy the rows across with an INSERT from a SELECT, drop the old table, and rename the new one into its place. Everything attached to the old table — its indexes above all — goes with it and has to be made again. It is four or five statements in one migration file, and because they are in one file they either all run or, if one fails, the run stops with the row never written. The second task of this lesson is exactly that rebuild.

PostgreSQL, in the fifth lesson of this module, alters tables properly, and the question there becomes which alterations take a lock that blocks every reader while they run.

```quiz
id: what-the-migrations-table-is-for
question: "What does sqlx use the `_sqlx_migrations` table for?"
options:
  - text: "To record which versions a database has applied, and a hash of each file as it was when it ran"
    correct: true
  - text: "To store the schema, so that `migrate run` can compare it against the tables and generate the difference"
    correct: false
  - text: "To hold the migrations themselves, so the folder is only needed the first time"
    correct: false
  - text: "To lock the database while a migration runs, so two programs cannot apply the same file"
    correct: false
explain: "It is a list of what has happened: one row per applied version, with the description, when it ran, whether it succeeded, how long it took, and the checksum. sqlx never reads your tables to work out what is missing — it compares the folder against that list, and the checksum is what lets it notice that a file has changed since it ran."
```

```quiz
id: why-a-new-migration-needs-a-build
question: "You add a migration file and run the program again without touching any Rust. It starts, says nothing, and the new table is not there. Why?"
options:
  - text: "`sqlx::migrate!()` reads the folder while the crate compiles, and cargo does not rebuild for a new `.sql` file"
    correct: true
  - text: "The file has a version older than one already applied, so it was skipped"
    correct: false
  - text: "`migrate!()` only applies migrations the first time a database is created"
    correct: false
  - text: "The program needs `DATABASE_URL` set at run time to find the folder"
    correct: false
  - text: "A migration added after the program was built has to be applied with the command-line tool"
    correct: false
explain: "The macro bakes the folder's contents into the binary, so the binary you ran is the one built before the file existed. Touch the source or `cargo clean -p` the crate, and the next build reads the folder again. Nothing is wrong with the file, and running the command-line tool would apply it — to the database, not to the binary, which would still be one migration short the next time it ran somewhere new."
```

```quiz
id: an-applied-migration-changed
question: "`sqlx migrate run` fails with a message that a migration was previously applied but has been modified. Which is the right fix?"
options:
  - text: "Put the file back as it was and write the change as a new migration"
    correct: true
  - text: "Edit the checksum in `_sqlx_migrations` to match the new file"
    correct: false
  - text: "Delete the file's row from `_sqlx_migrations` so it is applied again"
    correct: false
  - text: "Run with the flag that ignores checksums, since the schema in the file is the one you want"
    correct: false
explain: "Every other database that applied the old file is unreachable from your terminal, and all three of the other answers quietly make your database disagree with those. Appending is the only change that reaches them too. On a database only you have — your own development copy — there is a fourth way out: drop it and let the migrations build it again from nothing."
```

```quiz
id: revert-is-destructive
question: "`sqlx migrate revert` is run on a database where the last migration added a column. What happens, and why is this worth less than it looks?"
options:
  - text: "The down file runs and the row leaves `_sqlx_migrations`, so `info` shows the migration pending again — but a down file that drops a column loses what was in it, which is a destructive operation dressed as an undo"
    correct: true
  - text: "Every migration is reverted, newest first, until the folder is empty"
    correct: false
  - text: "The column is hidden but kept, so the revert can itself be undone"
    correct: false
  - text: "Nothing: a migration that has been applied cannot be taken back"
    correct: false
explain: "Revert undoes one migration per command. For a service with real traffic, the way back from a bad schema change is usually another migration forward."
```

```quiz
id: sqlite-alter-limits
question: "A migration needs to change a column's type in SQLite. What does the file have to say?"
options:
  - text: "The rebuild SQLite's documentation prescribes: create a new table with the schema you want, INSERT from a SELECT, drop the old table, rename the new one into its place"
    correct: true
  - text: "`ALTER TABLE … ALTER COLUMN`, the same as PostgreSQL"
    correct: false
  - text: "Nothing: SQLite columns have no types to change"
    correct: false
  - text: "A pragma that rewrites the schema in place"
    correct: false
explain: "SQLite's `ALTER TABLE` can rename a table, rename a column, add a column and drop a column. Everything else is the rebuild, which is also why migrations for it are longer than they look."
```

```quiz
id: migrate-macro-at-start-up
question: "The program calls `sqlx::migrate!().run(&pool)` at start-up instead of running the command by hand. What does that line do on a database that is already up to date, and where does the shape stop working?"
options:
  - text: "Nothing at all — and it stops being obviously right once several copies of the program start at the same time, each wanting to apply the same files"
    correct: true
  - text: "It reapplies every migration, which is why the files have to be idempotent"
    correct: false
  - text: "It fails, because every version is already in `_sqlx_migrations`"
    correct: false
  - text: "It rebuilds the schema from scratch each run"
    correct: false
explain: "For a command-line program with a file beside it, applying its own migrations is the right shape. A service with several copies starting at once needs one of them to do it, or a step that runs before any of them does."
```

```task
id: a-column-for-the-source
title: Where the event came from
goal: |
  Events will soon arrive from more than one place, so `event` needs a column saying where each one came from: `source`, text, never NULL, and `cli` when nothing says otherwise — which is every row that exists today and every row `store add` writes.

  Do it as a migration, not by editing the migration that made the table: that one has been applied already. Nothing in `src/main.rs` has to change.
hints:
  - "`cargo sqlx migrate add add_source` writes the file; the SQL goes in it."
  - "`ALTER TABLE event ADD COLUMN source TEXT NOT NULL DEFAULT 'cli';` — a default is what makes NOT NULL possible on a table that already has rows."
  - "To try it against your own database, `sqlx migrate run`. The grader builds a fresh one from the folder."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_migrated zzz-never
checks:
  - name: a fresh database has the column, and the default fills it
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b add warn "disk is filling up"
      sqlite3 store.db "SELECT name FROM pragma_table_info('event')" | tr '\n' ' '
      echo
      sqlite3 store.db "SELECT level, source FROM event"
    expect: |
      event 1
      id level message source
      warn|cli
    timeout: 300
  - name: the column arrived in a migration
    run: |
      @include shared/lib.sh
      grep -rqiE 'alter +table' /home/learner/lab/store/migrations && echo altered || echo "no ALTER TABLE in the migrations"
      grep -rqi 'source' /home/learner/lab/store/migrations && echo named || echo "no column named source in the migrations"
    expect: |
      altered
      named
    timeout: 120
solution: |
  cd /home/learner/lab/store
  cargo sqlx migrate add add_source
  f=$(ls migrations/*_add_source.sql)
  echo "ALTER TABLE event ADD COLUMN source TEXT NOT NULL DEFAULT 'cli';" > $f
```

```task
id: levels-the-database-will-accept
title: A level the database will accept
goal: |
  `store add` will write any level at all, including nonsense. Make the database refuse one: after your migration, `level` may only be `info`, `warn` or `error`, and an insert with anything else must fail.

  SQLite cannot add a constraint to a table that exists, so this is the rebuild its documentation prescribes: a new table with the constraint on it, the old rows copied across, the old table dropped, the new one renamed into its place — and the index on `level` made again, because dropping a table takes its indexes with it. All of it in one migration file.
hints:
  - "`CHECK (level IN ('info', 'warn', 'error'))` goes on the column in the new table's CREATE TABLE."
  - "`INSERT INTO event_new (id, level, message) SELECT id, level, message FROM event;` carries the rows, ids and all."
  - "`DROP TABLE event;` then `ALTER TABLE event_new RENAME TO event;` — and then `CREATE INDEX event_level ON event (level);` again."
  - "The program needs no change: a refused insert comes back as a database error, which `main` already returns."
folder: /home/learner/lab/store
setup: |
  @include shared/lib.sh
  store_migrated zzz-never
checks:
  - name: a known level goes in, an unknown one is refused, and the index is still there
    run: |
      @include shared/lib.sh
      fresh_migrated || exit 0
      $b add warn "disk is filling up"
      $b add bogus "nonsense" 2>&1 | grep -qi constraint && echo refused || echo "bogus was allowed"
      $b list
      sqlite3 store.db "SELECT name FROM sqlite_master WHERE type = 'index' AND name NOT LIKE 'sqlite_%'"
    expect: |
      event 1
      refused
        1 warn  disk is filling up
      event_level
    timeout: 300
  - name: the rebuild carries the rows across
    run: |
      @include shared/lib.sh
      grep -rqiE 'insert +into .*select' /home/learner/lab/store/migrations && echo copied || echo "the rebuild does not copy the rows it replaces"
    expect: |
      copied
    timeout: 120
solution: |
  cd /home/learner/lab/store
  cargo sqlx migrate add level_must_be_known
  f=$(ls migrations/*_level_must_be_known.sql)
  cat > $f <<'SQL'
  CREATE TABLE event_new (
      id      INTEGER PRIMARY KEY,
      level   TEXT NOT NULL CHECK (level IN ('info', 'warn', 'error')),
      message TEXT NOT NULL
  );
  INSERT INTO event_new (id, level, message) SELECT id, level, message FROM event;
  DROP TABLE event;
  ALTER TABLE event_new RENAME TO event;
  CREATE INDEX event_level ON event (level);
  SQL
```
