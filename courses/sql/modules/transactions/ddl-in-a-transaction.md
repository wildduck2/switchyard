---
id: ddl-in-a-transaction
title: "DDL in a transaction"
summary: "In PostgreSQL a schema change is an ordinary statement inside an ordinary transaction, so CREATE TABLE, ALTER TABLE, DROP TABLE and TRUNCATE all roll back, and a migration file can be all-or-nothing. A short list of statements refuse to run inside a transaction block at all, and CREATE INDEX CONCURRENTLY is the one that matters, because the tool wrapping your migration cannot wrap that. MySQL is the opposite: every DDL statement commits implicitly, which commits the rows you wrote before it and leaves a failed migration half applied."
minutes: 50
objectives:
  - Roll back CREATE TABLE, ALTER TABLE, DROP TABLE and TRUNCATE and show the catalog unchanged
  - Run a migration file as one transaction with psql -1 and read what a failure leaves
  - Name the statements that cannot run inside a transaction block and read their refusals
  - Explain what a failed CREATE INDEX CONCURRENTLY leaves behind and how to clean it up
  - Show that another session cannot see an uncommitted schema change and that the lock is held until commit
  - Measure what a rolled back schema change costs the catalog
  - Contrast PostgreSQL with MySQL implicit commits and with SQLite
sources:
  - title: "PostgreSQL CREATE INDEX, concurrent builds"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
  - title: "MySQL statements that cause an implicit commit"
    url: https://dev.mysql.com/doc/refman/8.4/en/implicit-commit.html
resources:
  - kind: reference
    title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
  - kind: reference
    title: "MySQL atomic data definition statement support"
    url: https://dev.mysql.com/doc/refman/8.4/en/atomic-ddl.html
  - kind: reference
    title: "SQLite transaction"
    url: https://www.sqlite.org/lang_transaction.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Most database engines treat a schema change as a thing apart. It happens outside your transaction, it
cannot be undone, and a migration that fails halfway leaves you to work out by hand what landed and
what did not. PostgreSQL does not work that way. Here `CREATE TABLE` is a statement like `INSERT`:
it writes rows to the catalog, those rows obey the same visibility rules as any other rows, and a
`ROLLBACK` discards them. That one fact changes how migrations are written, so this lesson proves it,
then finds the edges where it stops being true.

```console runnable
$ mkdir -p /home/learner/lab/dd-lab && cd /home/learner/lab/dd-lab && psql -q -c "drop table if exists dd_t" -c "drop table if exists dd_a" -c "drop table if exists dd_c" -c "drop table if exists dd_l" -c "drop table if exists dd_s" -c "drop table if exists dd_u" -c "drop type if exists dd_e" 2>/dev/null; mysql learner -N -B -e "drop table if exists dd_m; drop table if exists dd_m2; drop table if exists dd_p; drop table if exists dd_q; drop table if exists dd_s; drop table if exists dd_a" 2>/dev/null; rm -f dd.db dd2.db; echo ready
ready
```

## The schema change that did not happen

Four schema statements in one transaction, and a rollback at the end. Each statement reports its own
command tag, exactly as it would outside a transaction.

```console runnable
$ psql -c "BEGIN" -c "create table dd_t (id int primary key, n int)" -c "alter table dd_t add column w text" -c "create index dd_t_w on dd_t (w)" -c "comment on table dd_t is 'a table that will not exist'" -c "ROLLBACK"
BEGIN
CREATE TABLE
ALTER TABLE
CREATE INDEX
COMMENT
ROLLBACK
```

Nothing refused anything, and the tags say the work was done. Now look for it.

```console runnable
$ psql -q -tA -c "select count(*) from pg_class where relname like 'dd_t%'"
0
```

The table, its index and its primary key index are all gone, and so is the comment. `pg_class` is a
table, the `CREATE TABLE` inserted a row into it, and the rollback discarded that row the same way it
would discard a row you inserted yourself.

Inside the transaction the table is entirely real. It appears in the catalog and it takes rows.

```console runnable
$ psql -q -tA -c "BEGIN; create table dd_t (id int primary key, n int); insert into dd_t values (1, 1); select count(*) from dd_t; select count(*) from pg_class where relname = 'dd_t'; ROLLBACK"
1
1
```

One row in the table, one row in the catalog. After the rollback, neither.

```console runnable
$ psql -q -tA -c "select count(*) from pg_class where relname = 'dd_t'"
0
```

A `DROP TABLE` rolls back too, which is the direction people find harder to believe. Here is a real
table with a row in it, dropped inside a transaction that is then rolled back.

```console runnable
$ psql -q -c "create table dd_t (id int primary key, n int)" -c "insert into dd_t values (1, 1)" && psql -q -tA -c "BEGIN; drop table dd_t; select count(*) from pg_class where relname = 'dd_t'; ROLLBACK"
0
```

Inside the transaction the catalog row is gone. After the rollback the table is back, with its row,
and a `TRUNCATE` behaves the same way: empty inside the transaction, full again afterwards.

```console runnable
$ psql -q -tA -c "select count(*) from dd_t" && psql -q -tA -c "BEGIN; truncate dd_t; select count(*) from dd_t; ROLLBACK" && psql -q -tA -c "select count(*) from dd_t"
1
0
1
```

That last one is worth pausing on. `TRUNCATE` in MySQL is not transactional and in Oracle it is not
either; both implement it as something closer to a file operation. In PostgreSQL it replaces the
table's file and records the old one for deletion at commit, so a rollback simply keeps the old file.
This is the reason a test suite can truncate its tables inside a transaction it rolls back.

## A migration as one unit

A migration is a file of statements, and the only interesting question about one is what happens when
a statement in the middle fails. Here is a file that fails on purpose: the third line creates a table
that the first line already created.

```console runnable
$ printf 'create table dd_a (id int primary key);\nalter table dd_a add column w text;\ncreate table dd_a (id int);\ninsert into dd_a values (1);\n' > m1.sql && cat m1.sql
create table dd_a (id int primary key);
alter table dd_a add column w text;
create table dd_a (id int);
insert into dd_a values (1);
```

Run it the plain way. Each statement is its own transaction, so the failure is reported and the run
carries straight on.

```console runnable
$ psql -q -f m1.sql
psql:m1.sql:3: ERROR:  relation "dd_a" already exists
```

The error names the file and the line. What it does not say is that the migration is now half
applied.

```console runnable
$ psql -q -tA -F '|' -c "select count(*) from pg_class where relname = 'dd_a'" -c "select count(*) from information_schema.columns where table_name = 'dd_a'" -c "select count(*) from dd_a"
1
2
1
```

The table exists, it has the extra column the second line added, and it has the row the fourth line
inserted after the failure. Nothing here is wrong in any individual statement's terms, and the schema
is in a state no version of the migration intended. Now the same file wrapped in one transaction,
with the `-1` flag from the autocommit lesson.

```console runnable
$ psql -q -c "drop table dd_a" && psql -q -1 -f m1.sql
psql:m1.sql:3: ERROR:  relation "dd_a" already exists
psql:m1.sql:4: ERROR:  current transaction is aborted, commands ignored until end of transaction block
```

Two errors now. The first is the real one; the second is the aborted state refusing the fourth
statement, which is what you want it to do. At the end of input psql rolls back, and the schema is
untouched.

```console runnable
$ psql -q -tA -c "select count(*) from pg_class where relname = 'dd_a'"
0
```

That is the whole argument for transactional DDL. A migration either happened or it did not, and
there is no third state to diagnose at two in the morning. Every migration tool worth using runs
each migration this way on PostgreSQL, and most of them cannot on MySQL, for reasons the last section
gets to. See [[migrations]] for what a tool builds on top of this.

## The statements that refuse to be wrapped

A short list of statements cannot run inside a transaction block. The one that will actually come up
in your work is `CREATE INDEX CONCURRENTLY`, which builds an index without locking out writers, and
which needs several transactions of its own to do it.

```console runnable
$ psql -q -c "BEGIN" -c "create index concurrently dd_t_n on dd_t (n)" -c "ROLLBACK"
ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
```

Outside a transaction block the same statement is fine.

```console runnable
$ psql -q -c "create index concurrently dd_t_n on dd_t (n)" && psql -q -tA -c "select count(*) from pg_class where relname = 'dd_t_n'"
1
```

The refusal is about the transaction, not about the keyword `BEGIN`. Two statements in one string
share one implicit transaction, which is enough to earn the same answer with no `BEGIN` written
anywhere.

```console runnable
$ psql -q -tA -c "create index concurrently dd_t_n2 on dd_t (n); select 1"
ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
```

That is the rule from the autocommit lesson doing real damage: the packaging decided the answer. The
rest of the list earns the same kind of refusal, each in its own words.

```console runnable
$ for s in "VACUUM" "VACUUM FULL dd_t" "CLUSTER" "REINDEX TABLE CONCURRENTLY dd_t" "DROP INDEX CONCURRENTLY dd_t_n" "CREATE DATABASE dd_db" "DROP DATABASE dd_db" "ALTER SYSTEM SET work_mem = '5MB'" "CREATE TABLESPACE dd_ts LOCATION '/var/tmp'" "DISCARD ALL"; do printf '%-36s ' "$s"; psql -q -c "BEGIN" -c "$s" -c "ROLLBACK" 2>&1 | head -1; done
VACUUM                               ERROR:  VACUUM cannot run inside a transaction block
VACUUM FULL dd_t                     ERROR:  VACUUM cannot run inside a transaction block
CLUSTER                              ERROR:  CLUSTER cannot run inside a transaction block
REINDEX TABLE CONCURRENTLY dd_t      ERROR:  REINDEX CONCURRENTLY cannot run inside a transaction block
DROP INDEX CONCURRENTLY dd_t_n       ERROR:  DROP INDEX CONCURRENTLY cannot run inside a transaction block
CREATE DATABASE dd_db                ERROR:  CREATE DATABASE cannot run inside a transaction block
DROP DATABASE dd_db                  ERROR:  DROP DATABASE cannot run inside a transaction block
ALTER SYSTEM SET work_mem = '5MB'    ERROR:  ALTER SYSTEM cannot run inside a transaction block
CREATE TABLESPACE dd_ts LOCATION '/var/tmp' ERROR:  CREATE TABLESPACE cannot run inside a transaction block
DISCARD ALL                          ERROR:  DISCARD ALL cannot run inside a transaction block
```

They refuse for three different reasons. `VACUUM` and `CLUSTER` and the concurrent builds need to
manage their own transaction boundaries. `CREATE DATABASE` and `CREATE TABLESPACE` create files and
directories whose creation nothing can undo. `ALTER SYSTEM` writes a configuration file, and
`DISCARD ALL` throws away session state that a rollback would have to restore. Notice that plain
`REINDEX` and plain `ANALYZE` are not on this list; both are transactional, and it is only the
`CONCURRENTLY` form of a rebuild that is not.

The same refusal reaches you through a function, with a different message, because a function body
always runs inside the calling transaction.

```console runnable
$ psql -q -tA -c "do \$\$ begin execute 'create index concurrently dd_t_n3 on dd_t (n)'; end \$\$"
ERROR:  CREATE INDEX CONCURRENTLY cannot be executed from a function
CONTEXT:  SQL statement "create index concurrently dd_t_n3 on dd_t (n)"
PL/pgSQL function inline_code_block line 1 at EXECUTE
```

Now put the two halves of this lesson together, because that is where people get stuck. A migration
file that both creates a table and indexes it concurrently cannot be run as one transaction.

```console runnable
$ printf 'create table dd_c (n int);\ncreate index concurrently dd_c_n on dd_c (n);\n' > m2.sql && cat m2.sql
create table dd_c (n int);
create index concurrently dd_c_n on dd_c (n);
```

```console runnable
$ psql -q -1 -f m2.sql; psql -q -tA -c "select count(*) from pg_class where relname like 'dd_c%'"
psql:m2.sql:2: ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
0
```

The `-1` that made the previous migration safe is exactly what makes this one impossible. Without it
both statements run, each in its own transaction.

```console runnable
$ psql -q -f m2.sql && psql -q -tA -c "select count(*) from pg_class where relname like 'dd_c%'"
2
```

This is why migration tools have a flag that says this migration is not transactional - `disable_ddl_transaction`
in Rails, `atomic = False` in Django, `-- +goose NO TRANSACTION` in goose. It is not an optimisation.
It is the only way to issue a concurrent index build, and the price is that this one migration has no
all-or-nothing guarantee. See [[indexes]] for what the concurrent build is buying you in exchange.

## The index a failed concurrent build leaves behind

Because the concurrent build is not in your transaction, nothing rolls it back when it fails. Build a
unique index concurrently over a column that has duplicates in it.

```console runnable
$ psql -q -c "create table dd_u (n int)" -c "insert into dd_u values (1), (1)" && psql -q -c "create unique index concurrently dd_u_n on dd_u (n)"
ERROR:  could not create unique index "dd_u_n"
DETAIL:  Key (n)=(1) is duplicated.
```

The statement failed. The index is still there.

```console runnable
$ psql -q -tA -F '|' -c "select indisvalid, indisready, pg_size_pretty(pg_relation_size('dd_u_n')) from pg_index where indexrelid = 'dd_u_n'::regclass" && psql -q -c "drop index dd_u_n" -c "drop table dd_u" && echo "dropped by hand"
f|f|0 bytes
dropped by hand
```

An empty index that the planner will never use and that every write to the table must still
maintain. Nothing removes it for you, and the next attempt to create an index with that name will
fail because the name is taken. A failed concurrent build is a mess you clean up with
`DROP INDEX CONCURRENTLY`, and finding these invalid indexes - `indisvalid` is false - is worth a
line in whatever you use to watch the database. Everything else in this lesson rolls back; this one
thing does not, and that is a direct consequence of it not being in a transaction.

## Part of a schema change

Since DDL is ordinary, savepoints work on it. Here a table is created, a savepoint planted, a column
added, and then the column alone is rewound away.

```console runnable
$ psql -q -tA -c "BEGIN; create table dd_s (id int); savepoint a; alter table dd_s add column w text; select count(*) from information_schema.columns where table_name = 'dd_s'; rollback to a; select count(*) from information_schema.columns where table_name = 'dd_s'; COMMIT" && psql -q -tA -c "select count(*) from information_schema.columns where table_name = 'dd_s'"
2
1
1
```

Two columns, then one, then one after the commit. The `CREATE TABLE` was before the savepoint and
survived; the `ALTER TABLE` was after it and did not.

One type of change is allowed inside a transaction but comes with a rule of its own. Adding a value
to an enum rolls back like anything else.

```console runnable
$ psql -q -c "create type dd_e as enum ('a', 'b')" && psql -c "BEGIN" -c "alter type dd_e add value 'c'" -c "ROLLBACK" && psql -q -tA -c "select enum_range(null::dd_e)"
BEGIN
ALTER TYPE
ROLLBACK
{a,b}
```

But the new value cannot be used in the same transaction that added it.

```console runnable
$ psql -q -tA -c "BEGIN; alter type dd_e add value 'c'; select 'c'::dd_e; COMMIT"
ERROR:  unsafe use of new value "c" of enum type dd_e
LINE 1: BEGIN; alter type dd_e add value 'c'; select 'c'::dd_e; COMM...
                                                     ^
HINT:  New enum values must be committed before they can be used.
```

So a migration that adds an enum value and then backfills rows with it needs two transactions, which
means two migrations. The one exception to all of this is a sequence: `nextval` is the only thing in
SQL that changes the database and cannot be rolled back, which [[creating-tables]] goes through.

## What another session sees

A catalog row obeys the same visibility rules as any other row, so an uncommitted schema change is
invisible to everyone else. Start a transaction in the background that creates a table and then
waits.

```console runnable
$ (printf "BEGIN;\ncreate table dd_v (id int);\nselect pg_sleep(6);\nROLLBACK;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where locktype = 'relation' and mode = 'AccessExclusiveLock' and pid <> pg_backend_pid()" | grep -qx 1; do sleep 0.1; done; psql -q -tA -F '|' -c "select count(*) from pg_class where relname = 'dd_v'" -c "select count(*) from pg_stat_activity where xact_start is not null and pid <> pg_backend_pid() and backend_type = 'client backend'"
0
1
```

The poll waits for the other session's lock to appear rather than betting a fixed sleep against a
loaded machine. Once it is there, this session can see that a transaction is open and cannot see the
table it created. After the rollback the table never existed for anybody.

```console runnable
$ wait; psql -q -tA -c "select count(*) from pg_class where relname = 'dd_v'"
0
```

## The lock is held for the transaction, not the statement

The other side of putting a schema change in a transaction is the lock. `ALTER TABLE` takes
`ACCESS EXCLUSIVE` on the table, which conflicts with everything including a plain `SELECT`, and like
every lock it is held until the transaction ends - not until the statement ends.

```console runnable
$ psql -q -c "create table dd_l (id int)" && echo "the table exists"
the table exists
```

```console runnable
$ (printf "BEGIN;\nalter table dd_l add column w text;\nselect 1;\nselect pg_sleep(6);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'dd_l'::regclass and mode = 'AccessExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -q -tA -F '|' -c "select mode, granted from pg_locks where relation = 'dd_l'::regclass"
AccessExclusiveLock|t
```

The `ALTER TABLE` finished long before this reading; the transaction went on to run a select and then
to sleep. The lock is still held, and granted. Every reader of that table is now queued behind a
transaction that is not even touching it.

```console runnable
$ wait; psql -q -tA -c "select count(*) from pg_locks where relation = 'dd_l'::regclass"
0
```

Nothing until the commit. This is the cost of the guarantee: putting five `ALTER TABLE` statements in
one transaction makes them atomic, and also holds five `ACCESS EXCLUSIVE` locks for as long as the
slowest of them takes. A migration that rebuilds a large table inside the same transaction as a
trivial rename holds the lock on the renamed table for the whole rebuild. [[changing-a-live-schema]]
is about how to do this without stopping the application, and the short version is that the
transaction should contain the smallest set of changes that must be atomic, and nothing else.

## What a rolled back schema change costs

A rollback does not erase anything. The catalog rows the schema change wrote are still there, marked
dead, waiting for a vacuum - exactly like the rows a rolled back `INSERT` leaves in a table. Start
from a vacuumed `pg_class`.

```console runnable
$ psql -q -c "vacuum pg_class" && psql -q -tAc "select n_dead_tup from pg_stat_sys_tables where relname = 'pg_class'"
0
```

Now ten transactions, each creating a three-column table and rolling it back.

```console runnable
$ psql -q -c "$(for i in 1 2 3 4 5 6 7 8 9 10; do printf 'BEGIN; create table dd_z%s (a int, b int, c int); ROLLBACK; ' "$i"; done)" && psql -q -tA -F '|' -c "select n_dead_tup from pg_stat_sys_tables where relname = 'pg_class'" -c "select count(*) from pg_class where relname like 'dd_z%'"
10
0
```

Ten dead rows in `pg_class`, no tables. Each of those transactions also consumed one transaction id,
and wrote rows into `pg_attribute` and `pg_type` as well. For ten this is nothing. For a test suite
that creates and rolls back a schema thousands of times per run, or a deploy that retries a failing
migration in a loop, the catalog bloats like any other table and starts to need the autovacuum
attention that nobody has configured for it. A `SELECT` that resolves a table name reads those pages
too, which is how catalog bloat turns into slow planning for every query in the database.

## From a driver

A driver that opens a transaction for you - which is most of them, as the autocommit lesson showed -
cannot issue a concurrent index build at all.

```console runnable
$ cd /home/learner/lab/dd-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nprint("autocommit", c.autocommit)\ntry:\n    c.execute("create index concurrently dd_t_n4 on dd_t (n)")\nexcept Exception as e:\n    print(type(e).__name__, str(e).splitlines()[0])\nc.rollback()\nc.close()\n' > drv1.py && python3 drv1.py
autocommit False
ActiveSqlTransaction CREATE INDEX CONCURRENTLY cannot run inside a transaction block
```

The exception class is `ActiveSqlTransaction`, which names the problem precisely: there is a
transaction open and the driver opened it. Turn autocommit on and the same statement works.

```console runnable
$ cd /home/learner/lab/dd-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner", autocommit=True)\nc.execute("create index concurrently dd_t_n4 on dd_t (n)")\nprint("created with autocommit on")\nc.execute("drop index dd_t_n4")\nc.close()\n' > drv2.py && python3 drv2.py
created with autocommit on
```

Everything else is as transactional from a driver as it is from psql. A `CREATE TABLE` with the
default settings leaves the connection in a transaction, and a rollback discards the table.

```console runnable
$ cd /home/learner/lab/dd-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nc.execute("create table dd_py (id int)")\nprint("status", c.info.transaction_status.name)\nc.rollback()\nprint("rows in pg_class", c.execute("select count(*) from pg_class where relname = $$dd_py$$").fetchone()[0])\nc.close()\n' > drv3.py && python3 drv3.py
status INTRANS
rows in pg_class 0
```

`INTRANS` after a `CREATE TABLE` is the whole lesson in one word. For an application that runs its
own migrations this is the pattern to use: one connection, autocommit off, the whole migration in the
transaction, and a separate autocommit connection for the concurrent index builds. [[from-application-code]]
goes into the connection handling.

## Other engines

MySQL made the other choice, and the difference is not a detail. Every DDL statement commits the
transaction it finds itself in, before doing its own work. Here one row is committed, a second row is
inserted inside a transaction, a table is created, and the transaction is rolled back.

```console runnable
$ mysql learner -N -B -e "create table dd_m (id int primary key) engine=innodb; insert into dd_m values (1); start transaction; insert into dd_m values (2); create table dd_m2 (id int); rollback; select count(*) from dd_m" && mysql learner -N -B -e "show tables like 'dd_m%'"
2
dd_m
dd_m2
```

Two rows. The `ROLLBACK` had nothing to undo, because the `CREATE TABLE` committed the insert on its
way past. And the new table is of course still there, since there was never a transaction around it
to roll back. `ALTER TABLE` does the same thing.

```console runnable
$ mysql learner -N -B -e "start transaction; insert into dd_m values (3); alter table dd_m add column w varchar(10); rollback; select count(*) from dd_m"
3
```

Three rows now. A statement that was written to be undone was committed by a statement two lines
later, and no warning was raised at any point. Now the migration file from earlier, in MySQL, with an
explicit transaction around it.

```console runnable
$ printf 'start transaction;\ncreate table dd_p (id int) engine=innodb;\ncreate table dd_q (id int) engine=innodb;\ncreate table dd_p (id int) engine=innodb;\ncreate table dd_s (id int) engine=innodb;\nrollback;\n' > m3.sql && mysql learner -N -B < m3.sql; mysql learner -N -B -e "select table_name from information_schema.tables where table_schema = 'learner' and table_name in ('dd_p', 'dd_q', 'dd_s') order by table_name"
ERROR 1050 (42S01) at line 4: Table 'dd_p' already exists
dd_p
dd_q
```

Two of the three tables exist. The `start transaction` and the `rollback` are decoration: each
`CREATE TABLE` committed itself, the fourth statement failed, the client stopped, and the schema is
left in the state that the first half of the file produced. This is the thing transactional DDL
exists to prevent, and no flag in MySQL turns it off.

What MySQL 8.0 did add is atomicity for a single DDL statement, which is a smaller promise but a real
one. A `DROP TABLE` naming two tables, one of which does not exist, now drops neither.

```console runnable
$ mysql learner -e "create table dd_a (i int) engine=innodb; drop table dd_a, dd_nope"; mysql learner -N -B -e "show tables like 'dd_a'"
ERROR 1051 (42S02) at line 1: Unknown table 'learner.dd_nope'
dd_a
```

Before 8.0 that statement dropped `dd_a` and then complained. One statement is now all-or-nothing;
a file of statements still is not.

SQLite is on PostgreSQL's side of this, and more thoroughly than you might expect for a library that
writes to a single file. A created table rolls back, and so does a dropped one.

```console runnable
$ sqlite3 dd.db "create table t (id int); insert into t values (1); begin; create table t2 (id int); rollback; select count(*) from sqlite_master where name = 't2'; begin; drop table t; rollback; select count(*) from t"
0
1
```

The catch is the command line tool rather than the engine, and it is the same catch as in the
autocommit lesson. Run the four-statement migration through it and the parse error is reported, the
tool carries on, and the `commit` at the end commits everything that worked.

```console runnable
$ printf 'begin;\ncreate table p (id int);\ncreate table q (id int);\ncreate table p (id int);\ncreate table s (id int);\ncommit;\n' > m4.sql && sqlite3 dd.db < m4.sql; sqlite3 dd.db "select name from sqlite_master where type = 'table' and name in ('p', 'q', 's') order by name"
Parse error near line 4: table p already exists
  create table p (id int);
               ^--- error here
p
q
s
```

All three tables, from a file that failed. With `-bail` the tool stops at the error, never reaches
the `commit`, and the open transaction is rolled back when the process exits.

```console runnable
$ sqlite3 -bail dd2.db < m4.sql; sqlite3 dd2.db "select count(*) from sqlite_master"
Parse error near line 4: table p already exists
  create table p (id int);
               ^--- error here
0
```

Nothing at all, which is what the file asked for. SQLite has its own short list of statements that
cannot be wrapped, and the obvious member of it is the one that rewrites the whole file.

```console runnable
$ sqlite3 dd.db "begin; vacuum;"
Error: stepping, cannot VACUUM from within a transaction
```

Three engines, two answers. PostgreSQL and SQLite put schema changes inside transactions and keep a
short list of exceptions; MySQL puts them outside, which means a MySQL migration has to be written so
that every prefix of it leaves a working schema, because any prefix of it is a state you can end up
in.

```quiz
id: dd-what-rolls-back
question: "A PostgreSQL transaction creates one table, drops another, truncates a third and calls nextval on a sequence, then rolls back. What is the state afterwards?"
options:
  - text: The first table does not exist, the second and third are exactly as they were, and the sequence has moved
    correct: true
  - text: Everything is exactly as it was, including the sequence
    correct: false
  - text: The schema changes are undone but the truncate is not, because TRUNCATE replaces the file
    correct: false
  - text: The drop and the truncate are undone, but the created table remains because creating a file cannot be undone
    correct: false
explain: "CREATE TABLE, DROP TABLE and TRUNCATE are all transactional, so all three are undone. nextval is the one operation in SQL that changes the database and cannot be rolled back, so the sequence keeps its new value."
```

```quiz
id: dd-the-tag
question: "Inside a transaction that will be rolled back, what does CREATE TABLE report?"
options:
  - text: CREATE TABLE, the same tag it reports outside a transaction
    correct: true
  - text: Nothing, because the statement is deferred until the commit
    correct: false
  - text: A warning that the statement will be undone
    correct: false
  - text: ROLLBACK, because the enclosing transaction decides the tag
    correct: false
explain: "Each statement reports its own tag as it runs. The tags tell you the statements were executed, and tell you nothing about whether the transaction will commit."
```

```quiz
id: dd-cic-in-string
question: "Why is CREATE INDEX CONCURRENTLY refused when it is sent in the same string as a second statement, with no BEGIN anywhere?"
options:
  - text: Because several statements in one message share one implicit transaction, and the statement cannot run in a transaction block
    correct: true
  - text: Because the concurrent build needs to be the only statement the connection ever runs
    correct: false
  - text: Because psql rewrites a multi-statement string into an explicit transaction
    correct: false
  - text: Because the second statement would see a half-built index
    correct: false
explain: "The protocol rule is about messages, not about the keyword BEGIN. One message is one transaction, so a string with two statements in it is a transaction block as far as the server is concerned."
```

```quiz
id: dd-single-transaction
question: "A migration file of four statements fails on the third. What does the -1 flag change about the outcome?"
options:
  - text: Nothing is applied, because the whole file ran in one transaction that was rolled back
    correct: true
  - text: The first two statements are applied and the rest are skipped
    correct: false
  - text: The run stops at the error instead of continuing, but what was applied stays
    correct: false
  - text: The failing statement is retried once before the file is abandoned
    correct: false
explain: "Without -1 each statement is its own transaction, so the first two land and the fourth runs after the error. With -1 the file is one transaction, the aborted state refuses the fourth statement, and the end of input rolls everything back."
```

```quiz
id: dd-failed-cic
question: "A CREATE UNIQUE INDEX CONCURRENTLY fails because the column has duplicates. What is left behind?"
options:
  - text: An index marked invalid and not ready, which must be dropped by hand
    correct: true
  - text: Nothing, because a failed statement leaves no trace
    correct: false
  - text: A complete index that is simply not unique
    correct: false
  - text: Nothing, but the table is left locked until the session ends
    correct: false
explain: "The concurrent build is not inside your transaction, so nothing rolls it back. The invalid index costs write time, holds its name, and is only found by looking for indisvalid being false."
```

```quiz
id: dd-the-lock
question: "A transaction runs ALTER TABLE on a table, then several statements that do not touch it, then commits. When is the ACCESS EXCLUSIVE lock on that table released?"
options:
  - text: At the commit, after all the other statements have run
    correct: true
  - text: When the ALTER TABLE statement finishes
    correct: false
  - text: When the first statement that does not reference the table runs
    correct: false
  - text: At the commit, unless the lock was taken implicitly rather than with LOCK TABLE
    correct: false
explain: "Locks live for the transaction, not the statement. That is why a transaction should hold the smallest group of changes that must be atomic, and nothing slow after them."
```

```quiz
id: dd-enum
question: "A transaction runs ALTER TYPE ... ADD VALUE and then uses the new value in an INSERT. What happens?"
options:
  - text: An error about unsafe use of the new value, because new enum values must be committed before use
    correct: true
  - text: It works, because the transaction can see its own catalog changes
    correct: false
  - text: The ALTER TYPE is refused, because it cannot run in a transaction block at all
    correct: false
  - text: It works, but the inserted row disappears if the transaction rolls back
    correct: false
explain: "Adding the value is transactional and rolls back like anything else, but using it in the same transaction is refused. A migration that adds a value and backfills with it needs two transactions."
```

```quiz
id: dd-mysql-rollback
question: "In MySQL, a committed row exists, then a transaction inserts a second row, creates a table, and rolls back. How many rows does the table have?"
options:
  - text: Two, because the CREATE TABLE committed the insert before doing its own work
    correct: true
  - text: One, because the rollback undid the insert
    correct: false
  - text: One, and the created table is also gone
    correct: false
  - text: Two, and a warning was raised about the implicit commit
    correct: false
explain: "Every DDL statement in MySQL commits the open transaction implicitly. The ROLLBACK then has nothing to undo, and nothing warns you."
```

```quiz
id: dd-sqlite-file
question: "A SQLite file of statements wrapped in begin and commit has a failing statement in the middle. What does sqlite3 leave in the database by default?"
options:
  - text: Everything that worked, because the tool carries on past the error and reaches the commit
    correct: true
  - text: Nothing, because the failing statement rolls the transaction back
    correct: false
  - text: Everything up to the failing statement, because the tool stops there
    correct: false
  - text: Nothing, because SQLite refuses DDL inside a transaction
    correct: false
explain: "SQLite DDL is transactional, but its command line tool does not stop at an error unless you pass -bail. Without it the commit at the end of the file commits the statements that succeeded."
```

```mistakes
- mistake: Adding a concurrent index build to a migration that the tool runs in a transaction.
  fix: CREATE INDEX CONCURRENTLY cannot run inside a transaction block, so the migration fails before it starts. Put the build in a migration of its own and mark that migration non-transactional.
- mistake: Leaving the invalid index behind after a concurrent build failed.
  fix: Nothing rolls it back. Drop it with DROP INDEX CONCURRENTLY and add a check for indisvalid being false to whatever watches the database, because the name stays taken and every write still maintains it.
- mistake: Putting a long table rewrite in the same transaction as a quick rename.
  fix: Both locks are held until the commit, so the rename blocks its table for the whole rewrite. Keep one transaction per group of changes that genuinely has to be atomic.
- mistake: Carrying a MySQL habit into PostgreSQL and writing each schema change as its own deploy step.
  fix: Here the whole migration can be one transaction, and making it one is the only way to avoid a half applied schema. Run migrations with psql -1 or with a tool that does the same.
- mistake: Carrying a PostgreSQL habit into MySQL and wrapping a migration in START TRANSACTION.
  fix: Every DDL statement commits implicitly, so the wrapper does nothing. Write the migration so that every prefix of it leaves a schema the application can run on.
- mistake: Adding an enum value and backfilling rows with it in one migration.
  fix: The new value cannot be used until the transaction that added it has committed. Split it into two migrations, or use a text column with a check constraint instead.
- mistake: Assuming TRUNCATE cannot be rolled back because it cannot be in other engines.
  fix: In PostgreSQL it is transactional. A test suite can truncate inside a transaction it rolls back, and a migration that truncates the wrong table can be undone if it has not committed.
- mistake: Putting CREATE DATABASE or ALTER SYSTEM in a file run with psql -1.
  fix: Both refuse to run inside a transaction block, so the file fails on that line. These belong in a separate script that runs without the flag.
- mistake: Expecting a rolled back transaction to leave the sequence where it was.
  fix: nextval is not transactional. A rolled back insert still consumed its id, which is why identity columns have gaps and why a gap is not evidence of deleted rows.
- mistake: Treating a rolled back schema change as free because nothing was created.
  fix: The catalog rows were written and are left dead until a vacuum. A test suite or a retry loop that does this thousands of times bloats pg_class and pg_attribute, and slow planning for every query follows.
```

## Practice

```task
id: xd-the-change-that-did-not-happen
title: The schema change that did not happen
goal: |
  Work in `/home/learner/lab/dd-lab/one`. The table `xd_a (id int primary key)` holds one row, `1`.

  Send one transaction that creates a table `xd_b`, adds a column to it, creates an index on that
  column, puts a comment on the table, and then rolls back. Collect the command tags, and then count
  what the catalog holds for that name afterwards.

  Then send a transaction that drops `xd_a`, counts the catalog rows for it while still inside the
  transaction, and rolls back. Afterwards count the rows in the table.

  Then write a file of four statements where the third one creates a table the first one already
  created, and the fourth inserts a row. Run it the plain way and count the catalog rows for that
  table. Drop the table, run the same file as one transaction, and count again.

  Write four files:

  - `tags.txt`: the command tags from the rolled back transaction, one per line, in order.
  - `gone.txt`: one line, the catalog rows matching the created table and its indexes afterwards.
  - `drop.txt`: two lines, the catalog count inside the transaction that dropped the table, then the
    rows in the table after the rollback.
  - `single.txt`: two lines, the catalog count after the plain run, then after the single transaction
    run.
folder: /home/learner/lab/dd-lab/one
setup: |
  mkdir -p /home/learner/lab/dd-lab/one
  rm -f /home/learner/lab/dd-lab/one/*.txt /home/learner/lab/dd-lab/one/*.sql
  psql -q -c "DROP TABLE IF EXISTS xd_a" -c "DROP TABLE IF EXISTS xd_b" -c "DROP TABLE IF EXISTS xd_c" -c "create table xd_a (id int primary key)" -c "insert into xd_a values (1)" 2>/dev/null
hints:
  - 'Separate -c options share one session, and each one prints its own command tag unless -q is given.'
  - 'relname like with a trailing percent sign counts a table and the indexes named after it.'
  - 'The -1 flag wraps a whole file in one transaction, and psql rolls back at the end of input after an error.'
checks:
  - name: Every statement reported its own tag
    run: cd /home/learner/lab/dd-lab/one && test -s tags.txt && cat tags.txt
    expect: |
      BEGIN
      CREATE TABLE
      ALTER TABLE
      CREATE INDEX
      COMMENT
      ROLLBACK
  - name: The rollback left nothing in the catalog
    run: cd /home/learner/lab/dd-lab/one && test -s gone.txt && cat gone.txt
    expect: |
      0
  - name: A dropped table came back with its row
    run: cd /home/learner/lab/dd-lab/one && test -s drop.txt && cat drop.txt
    expect: |
      0
      1
  - name: The same file left a table one way and nothing the other
    run: cd /home/learner/lab/dd-lab/one && test -s single.txt && cat single.txt
    expect: |
      1
      0
solution: |
  cd /home/learner/lab/dd-lab/one
  psql -c "BEGIN" -c "create table xd_b (id int primary key)" -c "alter table xd_b add column w text" -c "create index xd_b_w on xd_b (w)" -c "comment on table xd_b is 'this will not exist'" -c "ROLLBACK" > tags.txt
  psql -q -tAc "select count(*) from pg_class where relname like 'xd_b%'" > gone.txt
  psql -q -tA -c "BEGIN; drop table xd_a; select count(*) from pg_class where relname = 'xd_a'; ROLLBACK" > drop.txt
  psql -q -tAc "select count(*) from xd_a" >> drop.txt
  printf 'create table xd_c (id int primary key);\nalter table xd_c add column w text;\ncreate table xd_c (id int);\ninsert into xd_c values (1);\n' > m.sql
  psql -q -f m.sql 2>/dev/null; psql -q -tAc "select count(*) from pg_class where relname = 'xd_c'" > single.txt
  psql -q -c "drop table xd_c"; psql -q -1 -f m.sql 2>/dev/null; psql -q -tAc "select count(*) from pg_class where relname = 'xd_c'" >> single.txt
  cat tags.txt gone.txt drop.txt single.txt
```

```task
id: xd-what-cannot-be-wrapped
title: What cannot be wrapped
goal: |
  Work in `/home/learner/lab/dd-lab/two`. The table `xd_d (n int)` holds five rows.

  Try to build an index concurrently on `xd_d (n)` inside an explicit transaction block, and record
  the one line the server answers with.

  Then build the same index with no transaction block, and count what the catalog holds for its name.

  Then send the same concurrent build as the first of two statements in one string, with no `BEGIN`
  written anywhere, and record the one line that comes back.

  Then make a table `xd_e (n int)` holding the value `1` twice, try to build a unique index
  concurrently on it, and read the two validity flags the catalog keeps for the index that attempt
  left behind.

  Write four files:

  - `refused.txt`: one line, the server answer to the build inside a transaction block.
  - `works.txt`: one line, the catalog rows matching the index name after the build outside one.
  - `string.txt`: one line, the server answer to the build sent with a second statement in one string.
  - `invalid.txt`: one line, the two flags of the index left by the failed unique build, separated by
    a pipe.
folder: /home/learner/lab/dd-lab/two
setup: |
  mkdir -p /home/learner/lab/dd-lab/two
  rm -f /home/learner/lab/dd-lab/two/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_d" -c "DROP TABLE IF EXISTS xd_e" -c "create table xd_d (n int)" -c "insert into xd_d select g from generate_series(1, 5) g" 2>/dev/null
hints:
  - 'Redirecting with 2>&1 and taking the first line keeps the ERROR line and drops the rest.'
  - 'Two statements separated by a semicolon in one -c option are one message and therefore one transaction.'
  - 'The flags are indisvalid and indisready in pg_index, and -F sets the separator.'
checks:
  - name: A transaction block refuses the concurrent build
    run: cd /home/learner/lab/dd-lab/two && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
  - name: Outside a transaction block it works
    run: cd /home/learner/lab/dd-lab/two && test -s works.txt && cat works.txt
    expect: |
      1
  - name: Two statements in one string earn the same refusal
    run: cd /home/learner/lab/dd-lab/two && test -s string.txt && cat string.txt
    expect: |
      ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
  - name: The failed build left an index that is neither valid nor ready
    run: cd /home/learner/lab/dd-lab/two && test -s invalid.txt && cat invalid.txt
    expect: |
      f|f
solution: |
  cd /home/learner/lab/dd-lab/two
  psql -q -c "BEGIN" -c "create index concurrently xd_d_n on xd_d (n)" -c "ROLLBACK" 2>&1 | head -1 > refused.txt
  psql -q -c "create index concurrently xd_d_n on xd_d (n)" && psql -q -tAc "select count(*) from pg_class where relname = 'xd_d_n'" > works.txt
  psql -q -tA -c "create index concurrently xd_d_n2 on xd_d (n); select 1" 2>&1 | head -1 > string.txt
  psql -q -c "create table xd_e (n int)" -c "insert into xd_e values (1), (1)"; psql -q -c "create unique index concurrently xd_e_n on xd_e (n)" 2>/dev/null; psql -q -tA -F '|' -c "select indisvalid, indisready from pg_index where indexrelid = 'xd_e_n'::regclass" > invalid.txt
  cat refused.txt works.txt string.txt invalid.txt
```

```task
id: xd-the-other-engines
title: The other engines
goal: |
  Work in `/home/learner/lab/dd-lab/three`.

  In MySQL, create `xd_m (id int primary key)` with one row, then in a transaction insert a second
  row, create a table `xd_m2`, and roll back. Count the rows in `xd_m`, and count how many tables
  named `xd_m2` the catalog holds.

  Then write a file that opens a transaction, creates `xd_p`, creates `xd_q`, creates `xd_p` again,
  creates `xd_s`, and rolls back. Run it through the MySQL client and list which of the three tables
  exist afterwards.

  Then in SQLite create a table with one row in it, and in two separate transactions create a second
  table and roll back, then drop the first table and roll back. Report the catalog count for the
  created table and the row count of the dropped one.

  Write four files:

  - `mysql.txt`: one line, the rows in `xd_m` after the rollback.
  - `survived.txt`: one line, the number of tables named `xd_m2`.
  - `half.txt`: the names of the tables the file left behind, one per line, in order.
  - `sqlite.txt`: two lines, the catalog count for the rolled back creation, then the rows in the
    rolled back drop.
folder: /home/learner/lab/dd-lab/three
setup: |
  mkdir -p /home/learner/lab/dd-lab/three
  rm -f /home/learner/lab/dd-lab/three/*.txt /home/learner/lab/dd-lab/three/*.sql /home/learner/lab/dd-lab/three/xd.db
  mysql learner -N -B -e "drop table if exists xd_m; drop table if exists xd_m2; drop table if exists xd_p; drop table if exists xd_q; drop table if exists xd_s" 2>/dev/null
hints:
  - 'mysql -N -B prints values with no header and no box drawing.'
  - 'information_schema.tables answers both the count and the list, and table_schema is learner.'
  - 'One sqlite3 argument can hold several statements, including two transactions.'
checks:
  - name: The DDL committed the insert the rollback was meant to undo
    run: cd /home/learner/lab/dd-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      2
  - name: The table created inside the rolled back transaction is still there
    run: cd /home/learner/lab/dd-lab/three && test -s survived.txt && cat survived.txt
    expect: |
      1
  - name: The failed file left two of its three tables
    run: cd /home/learner/lab/dd-lab/three && test -s half.txt && cat half.txt
    expect: |
      xd_p
      xd_q
  - name: SQLite rolled back both the creation and the drop
    run: cd /home/learner/lab/dd-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      0
      1
solution: |
  cd /home/learner/lab/dd-lab/three
  mysql learner -N -B -e "create table xd_m (id int primary key) engine=innodb; insert into xd_m values (1); start transaction; insert into xd_m values (2); create table xd_m2 (id int); rollback; select count(*) from xd_m" > mysql.txt
  mysql learner -N -B -e "select count(*) from information_schema.tables where table_schema = 'learner' and table_name = 'xd_m2'" > survived.txt
  printf 'start transaction;\ncreate table xd_p (id int) engine=innodb;\ncreate table xd_q (id int) engine=innodb;\ncreate table xd_p (id int) engine=innodb;\ncreate table xd_s (id int) engine=innodb;\nrollback;\n' > m.sql
  mysql learner -N -B < m.sql 2>/dev/null; mysql learner -N -B -e "select table_name from information_schema.tables where table_schema = 'learner' and table_name in ('xd_p', 'xd_q', 'xd_s') order by table_name" > half.txt
  sqlite3 xd.db "create table t (id int); insert into t values (1); begin; create table t2 (id int); rollback; select count(*) from sqlite_master where name = 't2'; begin; drop table t; rollback; select count(*) from t" > sqlite.txt
  cat mysql.txt survived.txt half.txt sqlite.txt
```
