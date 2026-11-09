---
id: a-migration-file
title: "A migration file"
objective: "Write a numbered migration with its own transaction, and record it in a migrations table."
objectives:
  - "Write a migration as a numbered, ordered SQL file, and apply it inside a single transaction so the change and its record commit together."
  - "Keep a `schema_migrations` ledger, and build a runner that applies only the files whose version is not already recorded."
  - "Name the handful of statements that cannot run inside a transaction, and explain why zero-padding and a checksum matter."
---

## The lab, and what a migration is

Every schema change this course has made was typed at a prompt, run once, and forgotten. That works for one database you own. It does not work when the same change has to reach a developer's laptop, a staging server, and production, in that order, each exactly once, with a record of what has run and what has not. A **migration** is that change written down: a small SQL file, with a number in its name that fixes its place in an order, that is applied once to each database and never edited afterwards. The lab is one cluster called `mig` on port 6381 logging every statement, and a driver `mig.py` that writes real migration files to disk and applies them. Here is the set it works with, three files, each one change:

```console runnable
$ CPORT=6381 python3 mig.py files
three files, each one change, applied in the order of their numbers:
  001_create_authors.sql
  002_create_books.sql
  003_add_published.sql
003_add_published.sql is plain SQL:
alter table books add column published date;
```

Three files, named `001`, `002`, `003`, and a title. The number is the whole point of the name: it is what orders them, so `001_create_authors.sql` runs before `002_create_books.sql`, which matters because `books` has a foreign key to `authors` and cannot be created first. The body of a migration is just SQL, as the last two lines show: `003_add_published.sql` is a single `alter table`. Nothing about a migration is magic; the discipline is entirely in the numbering, the running-once, and the record of what has run, which is the next section.

## The ledger

A migration runner needs to know which migrations have already been applied, and the only reliable place to keep that is the database itself, in a table the runner owns. By convention it is called `schema_migrations`, and it is the first thing the runner creates, before any migration runs:

```console runnable
$ CPORT=6381 python3 mig.py ledger
the ledger that records what has run:
  version     text                       not null
  applied_at  timestamp with time zone   not null
it starts empty: 0 rows
```

Two columns. `version` is the number lifted from the file name, and it is the primary key, so the same migration can never be recorded twice. `applied_at` is a timestamp that defaults to `now()`, a note of when the row went in, useful when you are reading history but never used to decide what runs. The table starts empty, and every migration that succeeds adds exactly one row. This ledger, not the files on disk and not the shape of the schema, is what the runner reads to decide what to do, and the rest of the lesson keeps coming back to that.

## Applying one by hand, in a transaction

Applying a migration is two steps that must not come apart: make the change, and record that you made it. If the change runs and the record does not, the runner will run the change again next time; if the record is written and the change did not run, the runner will skip a change that never happened. PostgreSQL lets you bind the two together, because it can run data-definition statements inside a transaction. So a migration is applied as one transaction: begin, run the migration's SQL, insert its row into `schema_migrations`, commit.

```console runnable
$ CPORT=6381 python3 mig.py apply1
apply 001 as one transaction, the change and its record together:
  begin
    create table authors ...
    insert into schema_migrations (version) values ('001')
  commit
authors exists now: t
ledger holds: 001
```

The `create table authors` and the `insert into schema_migrations` committed together, as one unit. After the commit, `authors` exists and the ledger holds `001`: the change and the fact of the change are now both true, or, had the transaction failed, both would be false. This is the single most important property a migration runner relies on, and PostgreSQL gives it for free because, unlike some other engines, its DDL is transactional. The next section shows what that buys you when a migration is wrong.

## Transactional DDL

Because the change and its record share a transaction, a migration that fails partway through leaves the database exactly as it was. There is no half-applied state to clean up and no ledger row claiming a change that did not finish. The driver runs a migration whose first statement succeeds and whose second statement fails:

```console runnable
$ CPORT=6381 python3 mig.py txddl
a migration whose second statement fails, inside its transaction:
  begin
    create table t_tmp (id int)
    insert into nope values (1) -> 42P01 relation "nope" does not exist
  rollback
t_tmp exists afterwards: f
ledger holds: (empty)
```

The `create table t_tmp` ran, then `insert into nope` failed with `42P01`, because `nope` does not exist. The transaction rolled back, and afterwards `t_tmp` does not exist and the ledger is empty: the successful first statement was undone along with the failed second one. This is **transactional DDL**, and it is why a migration can contain several statements without fear. If any statement fails, the whole file is rolled back as a unit, the ledger row is never written, and the next run will try the same file again from a clean start. A migration is all-or-nothing, which is exactly what you want from a change you are applying unattended. (A few statements cannot take part in this, which is the ninth section.)

## The runner

Applying migrations by hand does not scale past the first one. The runner automates it: it reads the set of versions already in `schema_migrations`, walks the files in order, and for each file whose version is *not* in that set, applies it in its own transaction and records it. Everything already recorded is skipped. Run against an empty ledger, it applies all three:

```console runnable
$ CPORT=6381 python3 mig.py run
the runner applies every file whose version is not in the ledger, in order:
  applied 001_create_authors.sql
  applied 002_create_books.sql
  applied 003_add_published.sql
ledger holds: 001, 002, 003
```

The runner applied `001`, `002`, `003` in order, each in its own transaction, and the ledger now holds all three. The order is not an accident of the file system: the runner sorts the file names, and because they are numbered it sorts them into the intended sequence. Each file is a separate transaction, not one transaction around the whole run, so if `003` had failed, `001` and `002` would stay applied and recorded and only `003` would be retried next time. The unit of atomicity is the single migration, not the batch.

## Running it twice

The runner reads the ledger to decide what to do, which means running it again when nothing has changed does nothing at all. This is what makes a migration runner safe to invoke from a deploy script that runs on every release, whether or not there is anything new to apply:

```console runnable
$ CPORT=6381 python3 mig.py again
the ledger is full; a second run has nothing to do:
  applied this run: 0
ledger still holds: 001, 002, 003
```

The second run found every version already in the ledger, so it applied nothing, and the ledger is unchanged. This is the property that lets the same command run on a fresh database, which needs every migration, and on an up-to-date one, which needs none, with no flag and no human deciding which case it is. A migration runner is **idempotent** at the level of the run: applying the pending set and then applying it again is the same as applying it once. The migrations themselves are not idempotent and do not need to be, because the ledger guarantees each runs exactly once.

## Numbering and order

The numbers in the file names carry the ordering, and the runner gets that ordering by sorting the names as text. That only matches the order you mean if the numbers are zero-padded, because text sorting compares character by character, not by numeric value:

```console runnable
$ CPORT=6381 python3 mig.py order
unpadded names sort lexically, which puts 10 before 2:
  1, 10, 2
zero-padded names sort the same by text and by number:
  001, 002, 010
```

Unpadded, the names sort `1, 10, 2`, because `"10"` sorts before `"2"` the way `"ba"` sorts before `"c"`: the first character decides it. Zero-padded to the same width, they sort `001, 002, 010`, which is both the text order and the numeric order at once. This is why migration tools pad their numbers, whether to three digits or to a full timestamp like `20240115093000`: a fixed width makes lexical order and numeric order the same, so the runner's simple string sort is also the correct sequence. A timestamp prefix has a second virtue, that two people adding migrations on different branches are unlikely to collide on the same number, which a plain counter invites.

## A checksum catches an edit

The one rule a migration must obey is that it is never changed after it has been applied anywhere. A runner can enforce this by recording a checksum of each file's contents alongside its version, and comparing the recorded checksum against the file on every run:

```console runnable
$ CPORT=6381 python3 mig.py checksum
a checksum recorded when a file is applied pins its content:
  001_create_authors.sql da033e71aeb68a22e23b9202c79eebd8
after an edit to an already-applied file, the checksum no longer matches:
  001_create_authors.sql recorded da033e71aeb68a22e23b9202c79eebd8 now 931e9acc11fa5ac4b268925448405dce
```

When `001` was applied, the runner recorded the checksum of its bytes. After someone edits that already-applied file, its checksum no longer matches the recorded one, and the runner can refuse to continue instead of silently ignoring a change that will never be applied. This matters because an edited migration has already run on some databases and not others: changing it means two databases that both report `001` as applied actually have different schemas. The checksum turns a silent divergence into a loud error. The forward-only rule and this check are the same idea from two sides, and the next lesson, on [[changing-a-live-schema]], depends on it: once a migration is out, the only way to change its effect is a new migration, never an edit.

## What cannot run in a transaction

Transactional DDL is the rule, but a few statements are the exception, and they are exactly the ones a migration most wants to use. The clearest is `CREATE INDEX CONCURRENTLY`, the form from [[indexes]] that builds an index without locking the table against writes. It works by scanning the table twice with a wait in between, and that cannot happen inside a transaction:

```console runnable
$ CPORT=6381 python3 mig.py nontxn
create index concurrently is one statement a migration cannot wrap:
  inside a transaction -> 25001 CREATE INDEX CONCURRENTLY cannot run inside a transaction block
  on its own, outside a transaction -> ok
```

Inside a transaction the statement is refused with `25001`, *active SQL transaction*, and the message says plainly that `CREATE INDEX CONCURRENTLY cannot run inside a transaction block`. On its own, with no transaction around it, it succeeds. This is a real problem for a runner that wraps every migration in a transaction, and the answer is a migration marked as non-transactional, which the runner applies without a `BEGIN`. The cost is that the all-or-nothing guarantee is gone for that one migration: if a concurrent index build fails, it leaves an invalid index behind that must be dropped by hand. The others in this family are `VACUUM`, `CREATE DATABASE`, `ALTER SYSTEM`, and a handful more; each needs the same escape hatch.

## The ledger is the source of truth

Pulling the lesson together: what a database needs next is decided by the ledger and nothing else, not by inspecting the schema and not by trusting the files. The runner reads the applied versions, compares them against the files it can see, and the difference is the work. Add a new file, and only it is pending:

```console runnable
$ CPORT=6381 python3 mig.py state
what runs next is decided by the ledger, nothing else:
  ledger holds: 001, 002, 003
a new 004 file appears; only the version missing from the ledger is pending:
  pending 004_add_isbn.sql
```

The ledger holds `001, 002, 003`, a `004` file appears, and the runner reports only `004` as pending, because `004` is the one version the ledger does not have. This is the whole model: the files are the catalogue of every change that has ever been written, the ledger is the record of which of them this database has, and the runner's only job is to apply the set difference, in order, each in its own transaction. Everything else in this module, forward-only changes, safe and unsafe operations, expand and contract, backfills, is built on this one file plus this one table. A migration is a numbered SQL file; a migration runner is a loop over the files the ledger does not yet list.

```quiz
id: q-am-numbering
question: "A migration file is named `002_create_books.sql`. What is the `002` for?"
options:
  - text: "It fixes the file's place in an order, so the runner applies it after `001` and before `003`; the ordering is what lets a later migration depend on an earlier one."
    correct: true
    explain: "The number is the ordering key. `books` references `authors`, so `001_create_authors` must run first, and the numbers are how the runner knows that."
  - text: "It is the number of statements in the file, which the runner uses to allocate a transaction of the right size."
    why: "The number is a sequence position, not a statement count. A migration's transaction size has nothing to do with its name."
  - text: "It is a priority, so higher-numbered migrations run first."
    why: "Lower numbers run first, not higher, and it is a sequence rather than a priority: each runs once, in order."
  - text: "It is cosmetic; the runner applies files in whatever order the file system returns them."
    why: "The runner sorts the names precisely so the number decides the order; the file system's order is not relied on."
```

```quiz
id: q-am-one-transaction
question: "Why does a runner apply a migration's SQL and the `insert into schema_migrations` row in the same transaction?"
options:
  - text: "So the change and the record of the change commit together or not at all; otherwise the runner could apply a change without recording it, or record one that did not run."
    correct: true
    explain: "Binding the two in one transaction is what keeps the ledger honest: after the commit, the change is made and recorded, or neither is true."
  - text: "So the migration runs faster, because one transaction has less overhead than two."
    why: "Performance is not the reason. The reason is atomicity: the change and its record must not come apart."
  - text: "Because `schema_migrations` can only be written inside the same transaction as a DDL statement."
    why: "There is no such restriction; `schema_migrations` is an ordinary table. They share a transaction by choice, for atomicity."
  - text: "So that the `applied_at` timestamp exactly matches the moment the table was created."
    why: "The timestamp is incidental. The point of the shared transaction is that the change and its record are atomic, not the precision of `applied_at`."
```

```quiz
id: q-am-transactional-ddl
question: "A migration creates a table and then runs a second statement that fails. What does the database look like afterwards, on PostgreSQL?"
options:
  - text: "Unchanged: the created table is gone and no ledger row was written, because DDL is transactional and the whole migration rolled back as a unit."
    correct: true
    explain: "PostgreSQL's transactional DDL rolls back the successful first statement along with the failed second one, so the migration is all-or-nothing."
  - text: "The table exists but has no ledger row, so the next run will try to create it again and fail."
    why: "The table does not survive. The create rolled back with the rest of the transaction, so the next run starts clean."
  - text: "The table exists and a ledger row was written, because the first statement had already committed."
    why: "Statements inside a transaction do not commit individually. The failure rolled back everything, including the create and any ledger row."
  - text: "The database is left in a half-applied state that must be repaired by hand before the runner will proceed."
    why: "That is exactly what transactional DDL prevents on PostgreSQL. There is no half-applied state to repair."
```

```quiz
id: q-am-ledger-truth
question: "A runner is deciding which migrations to apply to a database. What does it read to decide?"
options:
  - text: "The `schema_migrations` ledger: the versions already recorded there, compared against the files, and it applies the difference in order."
    correct: true
    explain: "The ledger is the source of truth. The runner applies every file whose version is not already a row in `schema_migrations`."
  - text: "The current shape of the schema, by inspecting which tables and columns exist."
    why: "Inspecting the schema cannot tell a migration that was applied from one whose effect was later undone. The ledger records what ran, not what the schema looks like."
  - text: "A timestamp file on disk recording when migrations were last run."
    why: "The record lives in the database, in `schema_migrations`, not in a file beside the migrations. That is what makes it travel with the database."
  - text: "Whichever files are newer than the last-modified time of the migrations directory."
    why: "File modification times are not consulted. The runner compares recorded versions against file versions, by version, not by mtime."
```

```quiz
id: q-am-idempotent-run
question: "A deploy script runs the migration runner on every release, even when no migration has been added. Why is that safe?"
options:
  - text: "The runner reads the ledger and applies only versions not already recorded, so a run with nothing pending applies nothing and leaves the ledger unchanged."
    correct: true
    explain: "A migration runner is idempotent at the level of the run: applying the pending set twice is the same as applying it once, because the ledger gates each migration."
  - text: "Because each migration is written to be idempotent, so re-running them all is harmless."
    why: "The migrations are not idempotent and do not need to be. The ledger, not the migration, guarantees each runs exactly once."
  - text: "Because the runner wraps the whole run in one transaction and rolls it back when nothing changed."
    why: "Nothing needs rolling back: the runner simply finds no pending versions and does no work. Each migration is its own transaction, not the batch."
  - text: "It is not safe; the runner must be told whether there is a new migration before each run."
    why: "No such flag is needed. The runner decides from the ledger, which is the whole point of keeping one."
```

```quiz
id: q-am-padding
question: "Migration files are numbered `1`, `2`, `10` without zero-padding, and the runner sorts their names as text. What order does it apply them in?"
options:
  - text: "`1`, `10`, `2`, because text sorting compares character by character, so `\"10\"` sorts before `\"2\"`; zero-padding to a fixed width is what makes lexical and numeric order agree."
    correct: true
    explain: "Lexical order puts `10` before `2` the way `ba` sorts before `c`. Padding to `001`, `002`, `010` makes the string sort equal the numeric sort."
  - text: "`1`, `2`, `10`, because the runner parses the numbers and sorts them numerically."
    why: "The runner sorts the names as text, not as parsed integers, which is exactly why padding matters."
  - text: "`10`, `2`, `1`, in reverse, because text sorting is descending by default."
    why: "Text sorting is ascending; the issue is not direction but that `10` sorts before `2` character by character."
  - text: "The order is undefined, because text sorting of numbers is random."
    why: "It is not random; it is deterministic lexical order, which simply differs from numeric order when widths vary."
```

```quiz
id: q-am-checksum
question: "A runner records a checksum of each migration's contents. On a later run it finds an already-applied file whose checksum no longer matches. What has gone wrong, and why does it matter?"
options:
  - text: "An already-applied migration was edited; it matters because the edit has run on some databases and not others, so databases that both report that version now have different schemas."
    correct: true
    explain: "A migration is never edited after it is applied anywhere. The checksum turns a silent divergence between databases into a loud error."
  - text: "The file was corrupted in transit and should be re-downloaded from source control."
    why: "A changed checksum means the content differs from what was applied; the fix is to stop and investigate the edit, not to re-fetch, because the edit will never be applied to databases that already ran the old version."
  - text: "Nothing is wrong; the runner recomputes the checksum and continues, since the version is already applied."
    why: "Continuing silently is the failure the checksum exists to prevent. The mismatch means an applied migration was changed, which must not happen."
  - text: "The `applied_at` timestamp drifted, which changed the checksum."
    why: "The checksum is of the file's bytes, not of the ledger row. A mismatch means the file changed, not the timestamp."
```

```quiz
id: q-am-nontxn
question: "A migration contains `CREATE INDEX CONCURRENTLY`, and the runner wraps every migration in a transaction. What happens, and what is the fix?"
options:
  - text: "It is refused with `25001`, because the statement cannot run inside a transaction block; the fix is to mark that migration non-transactional so the runner applies it without a `BEGIN`."
    correct: true
    explain: "Concurrent index builds, like `VACUUM` and `CREATE DATABASE`, cannot run in a transaction. The runner needs an escape hatch, and the cost is losing all-or-nothing for that one migration."
  - text: "It succeeds, because `CREATE INDEX CONCURRENTLY` opens its own nested transaction automatically."
    why: "There is no automatic nesting; the statement is refused outright inside a transaction block with SQLSTATE 25001."
  - text: "It runs but silently builds an ordinary, non-concurrent index instead."
    why: "It does not downgrade silently; it errors. The concurrent build genuinely cannot occur inside a transaction."
  - text: "The runner must be rewritten to never use transactions for any migration."
    why: "Only the handful of non-transactional statements need the escape hatch. Ordinary migrations keep their transaction and its all-or-nothing guarantee."
```

```quiz
id: q-am-version-pk
question: "In `schema_migrations`, the `version` column is the primary key. What does that buy the runner?"
options:
  - text: "The same version can never be recorded twice; if two runs raced to apply the same migration, the second insert would fail rather than record a duplicate."
    correct: true
    explain: "A primary key on `version` makes the ledger's one-row-per-migration rule a database constraint, not just a convention the runner hopes to uphold."
  - text: "It makes the ledger sort itself by `applied_at` automatically."
    why: "A primary key constrains uniqueness, not ordering, and it is on `version`, not `applied_at`. Sorting is done by the query, not the key."
  - text: "It lets the runner store the migration's SQL in the key for replay."
    why: "The key holds only the version string. The SQL lives in the file on disk, not in the ledger."
  - text: "It allows the same migration to be applied again by updating its row."
    why: "The opposite: the primary key prevents a second row for the same version, which is what keeps each migration applied exactly once."
```

A migration is a schema change written down as a numbered SQL file, applied once to each database and never edited afterwards. The number in the name fixes the order, so a migration that depends on an earlier one is numbered after it. The body is ordinary SQL; nothing about the file is magic. The discipline is in the numbering, the running-once, and the record of what has run.

That record is a `schema_migrations` table the runner owns and creates first. Its `version` column is the primary key, lifted from the file name, so a migration can never be recorded twice; an `applied_at` timestamp notes when, but is never used to decide what runs. This ledger, not the files and not the shape of the schema, is what the runner reads to decide what to apply.

A migration is applied as one transaction: begin, run the migration's SQL, insert the ledger row, commit. The change and the record of the change commit together or not at all. Because PostgreSQL's DDL is transactional, a migration whose later statement fails rolls back as a unit, leaving no half-applied table and no ledger row, so the next run retries it from a clean start. A migration is all-or-nothing.

The runner reads the applied versions, walks the files in sorted order, and applies each file whose version is not yet recorded, each in its own transaction. Everything already recorded is skipped, so running the runner again when nothing has changed does nothing: it is idempotent at the level of the run, which is what lets a deploy script invoke it on every release. The migrations themselves are not idempotent and do not need to be, because the ledger guarantees each runs exactly once.

The numbers must be zero-padded, because the runner sorts the names as text and `"10"` sorts before `"2"`. A fixed width, whether `003` or a full timestamp, makes lexical order and numeric order the same; a timestamp prefix also keeps two branches from colliding on one number. A runner can record a checksum of each file and refuse to continue when an already-applied file has changed, because an edited migration has run on some databases and not others, so the same version would mean different schemas.

A few statements cannot run inside a transaction, and they are often the ones you most want: `CREATE INDEX CONCURRENTLY` is refused with `25001` inside a transaction block, as are `VACUUM`, `CREATE DATABASE`, and `ALTER SYSTEM`. The runner applies these as non-transactional migrations, without a `BEGIN`, and the cost is that the all-or-nothing guarantee is gone for that one file, so a failed concurrent index leaves an invalid index to drop by hand.

The whole model is one file plus one table: the files are the catalogue of every change ever written, the ledger is the record of which this database has, and the runner applies the difference, in order, each in its own transaction. Everything later in this module, forward-only migrations, safe and unsafe changes, expand and contract, and backfills, is built on exactly this.

## Practical tasks

```task
id: am-t1
title: "A migration file and its ledger"
folder: /home/learner/lab/mig-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mig-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6382
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mig-t1'
  fsync = off
  cluster_name = 'migl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/mig.py $W/mig.py
  echo "setup done"
goal: |
  A cluster is running on port 6382 logging every statement, and `mig.py` is already written and reads the port from `CPORT`. It writes real migration files to disk and applies them, resetting its own state each run. Record the shape of a migration and the ledger that tracks it.
  files.txt: the set of numbered migration files, in order, and the plain SQL one of them holds.
  ledger.txt: the columns of the `schema_migrations` table, and that it starts empty.
  apply1.txt: one migration applied as a single transaction, the change and its ledger row together.
  txddl.txt: a migration whose second statement fails, leaving no table and no ledger row.
hints:
  - 'Set CPORT to 6382 so mig.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are files for files.txt, ledger for ledger.txt, apply1 for apply1.txt, txddl for txddl.txt.'
  - 'A migration is a numbered SQL file; its number fixes its place in the order.'
  - 'The change and the insert into schema_migrations share one transaction, so they commit together.'
  - 'PostgreSQL DDL is transactional, so a migration that fails partway rolls back as a unit.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mig-t1
  W=/home/learner/lab/mig-t1
  export CPORT=6382
  echo "=== a migration is a numbered SQL file, applied in order" > $W/files.txt
  python3 mig.py files >> $W/files.txt
  echo "=== the schema_migrations ledger, and that it starts empty" > $W/ledger.txt
  python3 mig.py ledger >> $W/ledger.txt
  echo "=== one migration applied as a single transaction" > $W/apply1.txt
  python3 mig.py apply1 >> $W/apply1.txt
  echo "=== transactional DDL: a failed migration leaves nothing" > $W/txddl.txt
  python3 mig.py txddl >> $W/txddl.txt
  cd $W
  for F in files.txt ledger.txt apply1.txt txddl.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' files.txt ledger.txt apply1.txt txddl.txt
  ls -1 files.txt ledger.txt apply1.txt txddl.txt
checks:
  - name: "a migration is a numbered SQL file, applied in order"
    run: cd /home/learner/lab/mig-t1 && test -s files.txt && cat files.txt
    expect: |
      === a migration is a numbered SQL file, applied in order
      three files, each one change, applied in the order of their numbers:
        001_create_authors.sql
        002_create_books.sql
        003_add_published.sql
      003_add_published.sql is plain SQL:
      alter table books add column published date;
  - name: "the schema_migrations ledger, and that it starts empty"
    run: cd /home/learner/lab/mig-t1 && test -s ledger.txt && cat ledger.txt
    expect: |
      === the schema_migrations ledger, and that it starts empty
      the ledger that records what has run:
        version     text                       not null
        applied_at  timestamp with time zone   not null
      it starts empty: 0 rows
  - name: "one migration applied as a single transaction"
    run: cd /home/learner/lab/mig-t1 && test -s apply1.txt && cat apply1.txt
    expect: |
      === one migration applied as a single transaction
      apply 001 as one transaction, the change and its record together:
        begin
          create table authors ...
          insert into schema_migrations (version) values ('001')
        commit
      authors exists now: t
      ledger holds: 001
  - name: "transactional DDL: a failed migration leaves nothing"
    run: cd /home/learner/lab/mig-t1 && test -s txddl.txt && cat txddl.txt
    expect: |
      === transactional DDL: a failed migration leaves nothing
      a migration whose second statement fails, inside its transaction:
        begin
          create table t_tmp (id int)
          insert into nope values (1) -> 42P01 relation "nope" does not exist
        rollback
      t_tmp exists afterwards: f
      ledger holds: (empty)
```

```task
id: am-t2
title: "The runner over the ledger"
folder: /home/learner/lab/mig-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mig-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6383
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mig-t2'
  fsync = off
  cluster_name = 'migl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/mig.py $W/mig.py
  echo "setup done"
goal: |
  A cluster is running on port 6383 logging every statement, and `mig.py` reads the port from `CPORT`. Show the runner that applies the files the ledger does not yet list, and why order and the ledger are what it depends on.
  run.txt: the runner applying every file whose version is not in the ledger, in order.
  again.txt: a second run, with the ledger already full, doing nothing.
  order.txt: unpadded names sorting wrongly, and zero-padded names sorting in the intended order.
  state.txt: the ledger deciding what is pending when a new file appears.
hints:
  - 'Set CPORT to 6383 so mig.py reaches this task cluster.'
  - 'The subcommands are run for run.txt, again for again.txt, order for order.txt, state for state.txt.'
  - 'The runner reads the applied versions, then applies every file whose version is not among them, in sorted order.'
  - 'Running the runner again when nothing has changed applies nothing: it is idempotent at the level of the run.'
  - 'Zero-padding makes text order and numeric order the same, which is why 002 sorts before 010.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mig-t2
  W=/home/learner/lab/mig-t2
  export CPORT=6383
  echo "=== the runner applies every file not yet in the ledger, in order" > $W/run.txt
  python3 mig.py run >> $W/run.txt
  echo "=== a second run with a full ledger does nothing" > $W/again.txt
  python3 mig.py again >> $W/again.txt
  echo "=== zero-padded numbers sort in the intended order" > $W/order.txt
  python3 mig.py order >> $W/order.txt
  echo "=== the ledger alone decides what is pending" > $W/state.txt
  python3 mig.py state >> $W/state.txt
  cd $W
  for F in run.txt again.txt order.txt state.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' run.txt again.txt order.txt state.txt
  ls -1 run.txt again.txt order.txt state.txt
checks:
  - name: "the runner applies every file not yet in the ledger, in order"
    run: cd /home/learner/lab/mig-t2 && test -s run.txt && cat run.txt
    expect: |
      === the runner applies every file not yet in the ledger, in order
      the runner applies every file whose version is not in the ledger, in order:
        applied 001_create_authors.sql
        applied 002_create_books.sql
        applied 003_add_published.sql
      ledger holds: 001, 002, 003
  - name: "a second run with a full ledger does nothing"
    run: cd /home/learner/lab/mig-t2 && test -s again.txt && cat again.txt
    expect: |
      === a second run with a full ledger does nothing
      the ledger is full; a second run has nothing to do:
        applied this run: 0
      ledger still holds: 001, 002, 003
  - name: "zero-padded numbers sort in the intended order"
    run: cd /home/learner/lab/mig-t2 && test -s order.txt && cat order.txt
    expect: |
      === zero-padded numbers sort in the intended order
      unpadded names sort lexically, which puts 10 before 2:
        1, 10, 2
      zero-padded names sort the same by text and by number:
        001, 002, 010
  - name: "the ledger alone decides what is pending"
    run: cd /home/learner/lab/mig-t2 && test -s state.txt && cat state.txt
    expect: |
      === the ledger alone decides what is pending
      what runs next is decided by the ledger, nothing else:
        ledger holds: 001, 002, 003
      a new 004 file appears; only the version missing from the ledger is pending:
        pending 004_add_isbn.sql
```

```task
id: am-t3
title: "The rules a migration lives by"
folder: /home/learner/lab/mig-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mig-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6384
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mig-t3'
  fsync = off
  cluster_name = 'migl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/mig.py $W/mig.py
  echo "setup done"
goal: |
  A cluster is running on port 6384 logging every statement, and `mig.py` reads the port from `CPORT`. Show the rules that keep a set of migrations honest: a repeatable setup, a checksum, the statements that cannot run in a transaction, and what a failed run leaves behind.
  bootstrap.txt: the ledger setup built with create-table-if-not-exists, safe to run twice.
  checksum.txt: a file's checksum recorded, then no longer matching after the file is edited.
  nontxn.txt: `CREATE INDEX CONCURRENTLY` refused inside a transaction, and succeeding outside one.
  failrun.txt: a run where the second migration fails, keeping the first applied and resuming once it is fixed.
hints:
  - 'Set CPORT to 6384 so mig.py reaches this task cluster.'
  - 'The subcommands are bootstrap for bootstrap.txt, checksum for checksum.txt, nontxn for nontxn.txt, failrun for failrun.txt.'
  - 'The ledger setup is create table if not exists, so running it a second time changes nothing.'
  - 'An edited migration that has already been applied is the thing a checksum exists to catch.'
  - 'CREATE INDEX CONCURRENTLY is refused with 25001 inside a transaction block; a non-transactional migration runs it without a BEGIN.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mig-t3
  W=/home/learner/lab/mig-t3
  export CPORT=6384
  echo "=== the ledger setup is safe to run twice" > $W/bootstrap.txt
  python3 mig.py bootstrap >> $W/bootstrap.txt
  echo "=== a checksum catches an edited migration" > $W/checksum.txt
  python3 mig.py checksum >> $W/checksum.txt
  echo "=== a statement that cannot run inside a transaction" > $W/nontxn.txt
  python3 mig.py nontxn >> $W/nontxn.txt
  echo "=== a failed run keeps what applied, and resumes" > $W/failrun.txt
  python3 mig.py failrun >> $W/failrun.txt
  cd $W
  for F in bootstrap.txt checksum.txt nontxn.txt failrun.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' bootstrap.txt checksum.txt nontxn.txt failrun.txt
  ls -1 bootstrap.txt checksum.txt nontxn.txt failrun.txt
checks:
  - name: "the ledger setup is safe to run twice"
    run: cd /home/learner/lab/mig-t3 && test -s bootstrap.txt && cat bootstrap.txt
    expect: |
      === the ledger setup is safe to run twice
      the ledger setup is create table if not exists, so it is safe to repeat:
        first bootstrap: schema_migrations exists -> t
        second bootstrap: no error, still one table
      ledger rows: 0
  - name: "a checksum catches an edited migration"
    run: cd /home/learner/lab/mig-t3 && test -s checksum.txt && cat checksum.txt
    expect: |
      === a checksum catches an edited migration
      a checksum recorded when a file is applied pins its content:
        001_create_authors.sql da033e71aeb68a22e23b9202c79eebd8
      after an edit to an already-applied file, the checksum no longer matches:
        001_create_authors.sql recorded da033e71aeb68a22e23b9202c79eebd8 now 931e9acc11fa5ac4b268925448405dce
  - name: "a statement that cannot run inside a transaction"
    run: cd /home/learner/lab/mig-t3 && test -s nontxn.txt && cat nontxn.txt
    expect: |
      === a statement that cannot run inside a transaction
      create index concurrently is one statement a migration cannot wrap:
        inside a transaction -> 25001 CREATE INDEX CONCURRENTLY cannot run inside a transaction block
        on its own, outside a transaction -> ok
  - name: "a failed run keeps what applied, and resumes"
    run: cd /home/learner/lab/mig-t3 && test -s failrun.txt && cat failrun.txt
    expect: |
      === a failed run keeps what applied, and resumes
      a run where 002 fails stops there, with 001 applied and recorded:
        applied 001_create_authors.sql
        002_create_books.sql -> 42P01 relation "authors_typo" does not exist
      ledger after the failed run: 001
      with 002 fixed, the next run resumes at 002:
        applied 002_create_books.sql
        applied 003_add_published.sql
      ledger now: 001, 002, 003
```
