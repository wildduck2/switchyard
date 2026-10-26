---
id: adding-not-null-safely
title: "Adding NOT NULL safely"
summary: "A NOT NULL on a big table is a promise about every row that exists, so the server has to read them all to believe it, and the whole craft is in choosing which lock it holds while it does."
minutes: 45
objectives:
  - Read the refusal a NOT NULL gets from a column that has nulls in it
  - Measure what SET NOT NULL costs and name the lock it holds
  - Find the catalog row a NOT NULL constraint has of its own
  - Add a NOT NULL constraint as NOT VALID and validate it under a weaker lock
  - Use a validated check constraint to make SET NOT NULL skip its scan
  - Add a NOT NULL column to a large table in no time with a default
  - Fill a new column in batches and then make it NOT NULL
  - Explain what a default buys for code that does not name the column
  - Say what MySQL and SQLite do with the same request
sources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
  - title: "PostgreSQL pg_constraint"
    url: https://www.postgresql.org/docs/18/catalog-pg-constraint.html
resources:
  - title: "PostgreSQL not-null constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
    kind: reference
  - title: "MySQL ALTER TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/alter-table.html
    kind: reference
---

A `NOT NULL` is a statement about every row in the table, including the ones written years ago by
code nobody has read since. That is why it is the one constraint you cannot talk the server into
taking on trust the way it is usually written: it has to look. The looking is a sequential scan, the
scan happens under the strongest lock there is, and on a table of any size that is an outage with a
migration ticket attached to it.

There are three ways out, and this lesson measures all of them. PostgreSQL 17 gave `NOT NULL` a
catalog row of its own, and PostgreSQL 18 let that row be added as not valid, which separates the
moment the constraint starts applying from the moment the old rows are checked. The older trick, a
validated check constraint that the server accepts as proof, still works and still has to be known
because it works on every version anyone is still running. And for a column that does not exist yet,
there is no problem at all, as long as it is given a default.

## A table, one clean column and one that is all nulls

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE nn_t (id int PRIMARY KEY, pad text, email text)"
$ psql -q -c "INSERT INTO nn_t SELECT g, repeat('x', 40), null FROM generate_series(1,500000) g"
$ psql -tA -F '|' -c "select count(*), count(pad), count(email), pg_size_pretty(pg_relation_size('nn_t')) from nn_t"
500000|500000|0|37 MB
```

Five hundred thousand rows, thirty-seven megabytes. `count(*)` counts rows and `count(pad)` counts
the rows where `pad` is not null, which is the cheapest way to ask how many nulls a column has: every
row has a `pad` and no row has an `email`. Those are the two cases a migration meets.

## The refusal

```console runnable
$ psql -c "ALTER TABLE nn_t ALTER COLUMN email SET NOT NULL" 2>&1 | head -2
ERROR:  column "email" of relation "nn_t" contains null values
```

No surprise and no damage. The column has nulls, the constraint says there are none, and the server
read enough of the table to find one and stop. Note what the error does not say: it does not tell you
how many rows are null, or which, and it stops at the first one. The query above is how you find that
out before asking.

## What SET NOT NULL costs

`pad` has no nulls, so the same statement on that column will be accepted. Time it, and watch the
file node.

```console runnable
$ A=$(psql -tAc "select pg_relation_filenode('nn_t')")
$ S=$(date +%s%N); psql -q -c "ALTER TABLE nn_t ALTER COLUMN pad SET NOT NULL"; T=$(( ($(date +%s%N) - S) / 1000000 ))
$ psql -tAc "select pg_relation_filenode('nn_t') = $A"
t
$ echo "set not null ${T}ms"
set not null 23ms
```

`t`: the file did not move. This is not a rewrite. Nothing about a row changes when a column becomes
`NOT NULL`, because the nulls that would have been a problem are not there; the only work is proving
it, which is a sequential scan of thirty-seven megabytes. Twenty-three milliseconds here, of which
about ten is starting `psql`, so call it thirteen milliseconds of scanning for half a million rows.
That is fine. Multiply it by two hundred for a hundred million rows and it is not fine, and the
reason it is not fine is the next command.

```console runnable
$ printf "BEGIN;\nALTER TABLE nn_t ALTER COLUMN pad SET NOT NULL;\nselect mode, granted from pg_locks where relation = 'nn_t'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -tA
BEGIN
ALTER TABLE
AccessExclusiveLock|t
ROLLBACK
```

`AccessExclusiveLock`, the lock that excludes everything, including a plain `SELECT`. For as long as
that scan runs, the table is unreadable to every other session, and every query that arrives queues
behind it. A scan that takes four seconds is a four-second outage for the table, and a scan behind a
lock queue is worse, as [[locking]] goes into.

## The constraint behind the flag

Before fixing that, look at what the statement wrote.

```console runnable
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid = 'nn_t'::regclass and attnum > 0 order by attnum"
id|t
pad|t
email|f
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid = 'nn_t'::regclass order by conname"
nn_t_id_not_null|n|t
nn_t_pad_not_null|n|t
nn_t_pkey|p|t
```

Two places. `pg_attribute.attnotnull` is the flag the executor checks on every insert, and
`pg_constraint` now has a row of type `n` with a name the server made up: `nn_t_pad_not_null`. That
row is new in PostgreSQL 17. Before then a `NOT NULL` was only the flag, which meant it could not be
named, dropped by name, deferred, or marked not valid; now it is a constraint like the others, and
[[constraints]] treats the whole family together.

```console runnable
$ psql -c "ALTER TABLE nn_t ALTER COLUMN pad DROP NOT NULL"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid = 'nn_t'::regclass order by conname"
nn_t_id_not_null|n|t
nn_t_pkey|p|t
```

`DROP NOT NULL` takes the row away again, and the primary key keeps its own `NOT NULL` for `id`,
which is where `nn_t_id_not_null` comes from: a primary key implies it, and the implication is a real
catalog row rather than a special case.

## The one that does not scan

Now the PostgreSQL 18 route. Add the constraint as a constraint, by name, and tell the server not to
check the existing rows.

```console runnable
$ psql -c "ALTER TABLE nn_t ADD CONSTRAINT nn_pad_nn NOT NULL pad NOT VALID"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid = 'nn_t'::regclass order by conname"
nn_pad_nn|n|f
nn_t_id_not_null|n|t
nn_t_pkey|p|t
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid = 'nn_t'::regclass and attname = 'pad'"
pad|t
```

`nn_pad_nn|n|f`: the row is there and `convalidated` is false. And `attnotnull` is already `t`, which
is the part worth stopping on. The constraint is not validated, meaning the server has made no claim
about the rows that are already there, but it is enforced from this moment for everything new.

```console runnable
$ psql -c "INSERT INTO nn_t VALUES (500001, null, 'a')" 2>&1 | head -2
ERROR:  null value in column "pad" of relation "nn_t" violates not-null constraint
DETAIL:  Failing row contains (500001, null, a).
```

That is the whole point of the two-step. The application cannot write a null from now on, which is
usually the urgent half of the problem, and the old rows can be checked later at a time of your
choosing.

```console runnable
$ printf "BEGIN;\nALTER TABLE nn_t DROP CONSTRAINT nn_pad_nn;\nALTER TABLE nn_t ADD CONSTRAINT nn_pad_nn NOT NULL pad NOT VALID;\nselect mode, granted from pg_locks where relation = 'nn_t'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -tA
BEGIN
ALTER TABLE
ALTER TABLE
AccessExclusiveLock|t
ROLLBACK
```

The add still takes an `AccessExclusiveLock`, because it is a catalog change to the table, but it
holds it for the time of a catalog write rather than the time of a scan. That is the difference
between a lock held for a millisecond and a lock held for four seconds, and it is why this form is
safe to run on a live table with a `lock_timeout` in front of it, which is the next lesson.

```console runnable
$ S=$(date +%s%N); psql -q -c "ALTER TABLE nn_t VALIDATE CONSTRAINT nn_pad_nn"; V=$(( ($(date +%s%N) - S) / 1000000 ))
$ echo "validate ${V}ms"
validate 22ms
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid = 'nn_t'::regclass order by conname"
nn_pad_nn|n|t
nn_t_id_not_null|n|t
nn_t_pkey|p|t
```

`VALIDATE CONSTRAINT` is the second step, and it is the one that reads the table. It costs the same
twenty-odd milliseconds the original statement did, because it is doing the same scan, and
`convalidated` is `t` afterwards: the constraint now covers every row, and the planner may use it.

## The older route, a check that proves it

On PostgreSQL 16 and earlier, a `NOT NULL` cannot be added as not valid, and the way round it has
been the same for years: a check constraint says the same thing, and a check constraint can be added
as not valid.

```console runnable
$ psql -q -c "ALTER TABLE nn_t DROP CONSTRAINT nn_pad_nn"
$ psql -c "ALTER TABLE nn_t ADD CONSTRAINT nn_pad_chk CHECK (pad IS NOT NULL) NOT VALID"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid = 'nn_t'::regclass order by conname"
nn_pad_chk|c|f
nn_t_id_not_null|n|t
nn_t_pkey|p|t
```

`nn_pad_chk|c|f`: a check constraint, not valid, holding the expression `pad IS NOT NULL`. New rows
are checked against it from the moment it exists, old rows are not.

```console runnable
$ printf "BEGIN;\nALTER TABLE nn_t DROP CONSTRAINT nn_pad_chk;\nALTER TABLE nn_t ADD CONSTRAINT nn_pad_chk CHECK (pad IS NOT NULL) NOT VALID;\nselect mode, granted from pg_locks where relation = 'nn_t'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -tA
BEGIN
ALTER TABLE
ALTER TABLE
AccessExclusiveLock|t
ROLLBACK
```

Same lock, same short hold. Now validate it, and read the lock the validation takes.

```console runnable
$ S=$(date +%s%N); psql -q -c "ALTER TABLE nn_t VALIDATE CONSTRAINT nn_pad_chk"; W=$(( ($(date +%s%N) - S) / 1000000 ))
$ echo "validate check ${W}ms"
validate check 23ms
$ printf "BEGIN;\nALTER TABLE nn_t VALIDATE CONSTRAINT nn_pad_chk;\nselect mode, granted from pg_locks where relation = 'nn_t'::regclass and locktype = 'relation' order by mode;\nCOMMIT;\n" | psql -tA
BEGIN
ALTER TABLE
ShareUpdateExclusiveLock|t
COMMIT
```

`ShareUpdateExclusiveLock`. This is the whole reason the trick exists. Validation does the scan under
a lock that conflicts only with other schema changes and with vacuum: ordinary readers and writers go
straight past it. A validation that takes four minutes on a huge table costs nobody anything except
the next migration.

```console runnable
$ S=$(date +%s%N); psql -q -c "ALTER TABLE nn_t ALTER COLUMN pad SET NOT NULL"; U=$(( ($(date +%s%N) - S) / 1000000 ))
$ echo "set not null with check ${U}ms first was ${T}ms"
set not null with check 11ms first was 23ms
$ test $U -lt $T && echo "the second one did not scan the table"
the second one did not scan the table
```

And now the part that makes the check constraint worth the detour: with a validated
`CHECK (pad IS NOT NULL)` in place, `SET NOT NULL` does not scan. The server reasons that a validated
check proving the column is never null is proof enough, so the statement is a catalog write. Eleven
milliseconds against twenty-three, and remember that about ten of each is starting `psql`: the second
statement did roughly a millisecond of work.

```console runnable
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid = 'nn_t'::regclass order by conname"
nn_pad_chk|c|t
nn_t_id_not_null|n|t
nn_t_pad_not_null|n|t
nn_t_pkey|p|t
$ psql -q -c "ALTER TABLE nn_t DROP CONSTRAINT nn_pad_chk"
```

Both constraints exist for a moment, saying the same thing in two ways, which is why the recipe ends
by dropping the check: the `NOT NULL` is the real constraint and the check was scaffolding. Drop it
after the `SET NOT NULL`, never before.

## A column that is not there yet

All of the above is for a column that already exists. A new column is a different problem, and an
easier one.

```console runnable
$ psql -c "ALTER TABLE nn_t ADD COLUMN flag boolean NOT NULL DEFAULT false"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('nn_t') = $A, count(*) filter (where not flag) from nn_t"
t|500000
```

`t|500000`: no rewrite, and every one of the five hundred thousand existing rows reads as `false`. A
`NOT NULL` with a `DEFAULT` on a new column is instant at any table size, because the default is
stored once in the catalog as the missing value and the rows are never touched. That mechanism is the
subject of the first lesson in this module, and it is the single most useful thing to know about
adding a column to a big table.

## Filling one in

The hard case is a new column that must be `NOT NULL` with no sensible default, where the value has
to be computed per row. That is three steps, and the middle one is the only slow one.

```console runnable
$ psql -q -c "ALTER TABLE nn_t ALTER COLUMN email SET DEFAULT 'none'"
$ L=0; while true; do N=$(psql -tAc "WITH u AS (UPDATE nn_t SET email = 'user' || id || '@example.com' WHERE id > $L AND id <= $L + 100000 AND email IS NULL RETURNING 1) SELECT count(*) FROM u"); echo "filled $N from $L"; L=$(( L + 100000 )); test "$N" -gt 0 || break; done
filled 100000 from 0
filled 100000 from 100000
filled 100000 from 200000
filled 100000 from 300000
filled 100000 from 400000
filled 0 from 500000
$ psql -tA -F '|' -c "select count(*), count(email) from nn_t"
500000|500000
```

A default for new rows, then a backfill in batches of a hundred thousand bounded by the key, each
batch its own transaction holding only row locks, exactly the pattern from the batching lesson in
[[writing-data]]. Five batches and a sixth that finds nothing and stops the loop. The `email IS NULL`
in the where clause makes the loop re-runnable: a batch that already ran finds nothing to do.

```console runnable
$ psql -c "ALTER TABLE nn_t ALTER COLUMN email SET NOT NULL" 2>&1 | head -2
ALTER TABLE
```

And now the constraint is accepted, because the backfill made it true. On a hundred-million-row table
you would use the two-step from earlier for this last statement as well, so that the only lock held
for any length of time is the validation's.

```console runnable
$ psql -c "ALTER TABLE nn_t ALTER COLUMN email SET NOT NULL"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid = 'nn_t'::regclass order by conname"
nn_t_email_not_null|n|t
nn_t_flag_not_null|n|t
nn_t_id_not_null|n|t
nn_t_pad_not_null|n|t
nn_t_pkey|p|t
```

Running it twice is harmless: a `SET NOT NULL` on a column that already has the constraint is a
catalog no-op, which is what makes a migration safe to re-run after a failure halfway. The final
catalog listing is five rows for a table with four columns: one `NOT NULL` each for `id`, `pad`,
`email` and `flag`, plus the primary key.

```console runnable
$ psql -c "INSERT INTO nn_t (id, pad) VALUES (500002, 'y')" 2>&1 | head -3
INSERT 0 1
```

This is what the default was for. The insert names two columns out of four, which is exactly what
code deployed before the migration does, and it succeeds because `email` and `flag` have defaults to
fall back on. A `NOT NULL` column with no default is a column every writer has to know about, and
adding one to a table that live code is writing to is how a deploy fails five minutes after the
migration passed.

## How a NOT NULL constraint reads

```console runnable
$ psql -q -c "CREATE TABLE nn_c (id int PRIMARY KEY, v text NOT NULL CHECK (v <> ''))"
$ psql -tA -F '|' -c "select conname, contype, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'nn_c'::regclass order by conname"
nn_c_id_not_null|n|t|NOT NULL id
nn_c_pkey|p|t|PRIMARY KEY (id)
nn_c_v_check|c|t|CHECK ((v <> ''::text))
nn_c_v_not_null|n|t|NOT NULL v
$ psql -tAc "select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'nn_c'::regclass and contype = 'n'"
NOT NULL id
NOT NULL v
```

Four constraints on a two-column table, all of them created by that one `CREATE TABLE`:
`pg_get_constraintdef` prints a not-null constraint as `NOT NULL v`, which is the syntax
PostgreSQL 18 accepts in an `ALTER TABLE ... ADD CONSTRAINT`, and the same text is what a dump will
contain. Filtering on `contype = 'n'` is how you list every not-null constraint in a schema, which
you could not do before the catalog row existed. [[the-catalogs]] has more of these queries.

## A partitioned table

```console runnable
$ psql -q -c "CREATE TABLE nn_p (id int PRIMARY KEY, v text) PARTITION BY RANGE (id)"
$ psql -q -c "CREATE TABLE nn_p1 PARTITION OF nn_p FOR VALUES FROM (1) TO (1000)"
$ psql -c "ALTER TABLE nn_p ALTER COLUMN v SET NOT NULL"
ALTER TABLE
$ psql -tA -F '|' -c "select attrelid::regclass::text as tab, attnotnull from pg_attribute where attrelid in ('nn_p'::regclass, 'nn_p1'::regclass) and attname = 'v' order by 1"
nn_p|t
nn_p1|t
```

`SET NOT NULL` on a partitioned table recurses: the parent gets the constraint and so does every
partition, each scanned in turn under the same lock. The two-step matters even more here, because the
statement that does the scanning holds the lock across all of them, and partitioning is usually a
sign the table is large, which [[large-tables]] takes up.

## SQLite and MySQL

```console runnable
$ rm -f ~/lab/nn.db
$ sqlite3 ~/lab/nn.db "create table t (id integer primary key, v text); insert into t (v) values ('a'), (null);"
$ sqlite3 ~/lab/nn.db "alter table t add column w text not null;"
Error: stepping, Cannot add a NOT NULL column with default value NULL
$ sqlite3 ~/lab/nn.db "alter table t add column w text not null default 'x'; select id, v, w from t;"
1|a|x
2||x
$ sqlite3 ~/lab/nn.db "alter table t alter column v set not null;"
Error: in prepare, near "alter": syntax error
  alter table t alter column v set not null;
                ^--- error here
```

SQLite will not add a `NOT NULL` column without a default, and the error says exactly why: the column
would be null in every existing row, and that is the one thing the constraint forbids. With a default
it works and the rows read as the default, the same instant answer PostgreSQL gives. Making an
existing column `NOT NULL` is not possible at all: there is no `ALTER COLUMN`, and the recipe is to
rebuild the table.

```console runnable
$ mysql learner -e "drop table if exists nn_m;"
$ mysql learner -e "create table nn_m (id int primary key, v varchar(20));"
$ mysql learner -e "insert into nn_m values (1, 'a'), (2, null); select count(*), count(v) from nn_m;"
count(*)	count(v)
2	1
$ mysql learner -e "alter table nn_m modify column v varchar(20) not null;" 2>&1 | head -2
ERROR 1138 (22004) at line 1: Invalid use of NULL value
```

MySQL refuses the change while the data contradicts it, and the error is the terse one it gives for
every null problem. In a non-strict configuration the same statement would have succeeded by turning
the nulls into empty strings and warning about it, which is a good illustration of why the strict
mode this server runs in is the only sane choice.

```console runnable
$ mysql learner -e "update nn_m set v = '' where v is null; alter table nn_m modify column v varchar(20) not null; describe nn_m;"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL
v	varchar(20)	NO		NULL
$ mysql learner -e "alter table nn_m add column w int not null, algorithm=instant;" 2>&1 | head -2
$ mysql learner -e "drop table if exists nn_m;"
```

Clean the data and the statement is accepted, through a table copy under a metadata lock; `describe`
shows the column as not nullable. And a new `NOT NULL` column with no default is accepted instantly,
which looks generous until you ask what MySQL put in the existing rows: zero for a number, the empty
string for text, because the implicit default is part of the type. PostgreSQL refuses that statement
rather than invent a value, which is the difference in philosophy between the two in one line. More
in [[other-engines]].

## Putting it away

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ rm -f ~/lab/nn.db
```

Four things to carry out of this lesson. A `NOT NULL` costs a sequential scan and no rewrite, so the
problem is never the disk and always the lock, and the lock is the strongest one there is. The way
out of the lock is to separate enforcement from proof: add the constraint without checking the old
rows, so new rows are covered from that instant, then validate under a lock that readers and writers
walk past. On PostgreSQL 18 that is one constraint added as not valid and then validated; before 18
it is a check constraint doing the same job, validated, and then a `SET NOT NULL` that the check lets
through without a scan. And a column that does not exist yet is never the hard case: given a default
it arrives instantly at any table size, and the default is also what keeps code that was deployed
before the migration from failing on its next insert.

```quiz
id: nn-cost
question: "ALTER TABLE t ALTER COLUMN c SET NOT NULL on a column with no nulls in it. What does it cost?"
options:
  - text: A sequential scan of the table, with no rewrite, under a lock that excludes even a plain SELECT
    correct: true
  - text: A rewrite of the table, since the row layout records which columns can be null
    correct: false
  - text: One catalog row, because the column already satisfies the constraint
    correct: false
  - text: A scan under a lock that only conflicts with other schema changes
    correct: false
explain: "Nothing about a row changes, so there is no rewrite and the file node stays the same. But the server has to prove there are no nulls, which is a scan, and the whole scan happens while the statement holds AccessExclusiveLock."
```

```quiz
id: nn-refuse
question: "The statement is refused with a message saying the column contains null values. What has it told you?"
options:
  - text: That at least one null exists, and nothing else - not how many, and not which rows
    correct: true
  - text: The number of rows that would have violated the constraint
    correct: false
  - text: The primary key of the first offending row
    correct: false
  - text: That the column has nulls now, but the scan will be resumed in the background
    correct: false
explain: "It stops at the first null it meets. Before running the statement, count(c) against count(*) tells you how many there are, and a SELECT with a WHERE clause tells you which, which is the work the error will not do for you."
```

```quiz
id: nn-catalog
question: "Where does a NOT NULL live in the catalog on PostgreSQL 17 and later?"
options:
  - text: In pg_attribute as attnotnull, and in pg_constraint as a row of type n with a name
    correct: true
  - text: Only in pg_attribute, as attnotnull
    correct: false
  - text: Only in pg_constraint, as a check constraint with an IS NOT NULL expression
    correct: false
  - text: In pg_attrdef, beside the column's default
    correct: false
explain: "The flag is what the executor checks on every insert; the constraint row is what makes it nameable, droppable by name and markable as not valid. Before PostgreSQL 17 there was only the flag, which is why the older recipes all go through a check constraint."
```

```quiz
id: nn-notvalid
question: "ADD CONSTRAINT c NOT NULL col NOT VALID has just run. What is true?"
options:
  - text: New rows with a null are refused immediately, and the existing rows have not been looked at
    correct: true
  - text: Nothing is enforced until the constraint is validated
    correct: false
  - text: Existing nulls are rejected lazily, as the rows are next updated
    correct: false
  - text: The column is nullable until VALIDATE CONSTRAINT runs, then not
    correct: false
explain: "attnotnull is set the moment the constraint exists, so the application cannot write another null, which is usually the urgent half of the problem. convalidated is false, meaning the server makes no claim about the rows that were already there."
```

```quiz
id: nn-validate
question: "Why is VALIDATE CONSTRAINT the safe half of the two-step?"
options:
  - text: It scans under ShareUpdateExclusiveLock, which lets ordinary readers and writers through
    correct: true
  - text: It does not scan at all, it only flips a catalog flag
    correct: false
  - text: It runs in the background and can be cancelled without losing work
    correct: false
  - text: It takes the same lock but holds it for a shorter time
    correct: false
explain: "The scan is the same scan; the lock is the difference. ShareUpdateExclusiveLock conflicts with other schema changes and with vacuum, not with SELECT, INSERT, UPDATE or DELETE, so a validation that runs for minutes costs the application nothing."
```

```quiz
id: nn-check
question: "On PostgreSQL 16, what makes SET NOT NULL skip its scan?"
options:
  - text: A validated check constraint on the same column saying it is not null
    correct: true
  - text: Running ANALYZE first, so the planner knows there are no nulls
    correct: false
  - text: A partial index on the column where it is null
    correct: false
  - text: Nothing - the scan cannot be avoided before PostgreSQL 18
    correct: false
explain: "A validated CHECK (col IS NOT NULL) is proof the server accepts, so the SET NOT NULL is a catalog write. The order matters: add the check as not valid, validate it under the weak lock, then SET NOT NULL, then drop the check."
```

```quiz
id: nn-newcol
question: "ADD COLUMN flag boolean NOT NULL DEFAULT false on a table of two hundred million rows?"
options:
  - text: Instant, because the default is stored once in the catalog as the column's missing value
    correct: true
  - text: A rewrite, because every row needs the false written into it
    correct: false
  - text: Refused, because the existing rows would be null
    correct: false
  - text: A scan, to prove that no row is null
    correct: false
explain: "This is the one case where the hard problem does not exist. A constant default is kept in pg_attribute as attmissingval and served to every row too short to contain the column, so the statement writes one catalog row whatever the table size."
```

```quiz
id: nn-default
question: "A new NOT NULL column has no default, and the application that writes to the table has not been deployed yet. What happens?"
options:
  - text: Every insert from the old code fails, because it does not name the column
    correct: true
  - text: Nothing, the old code keeps working and the column is null in its rows
    correct: false
  - text: Nothing, because a NOT NULL column with no default gets the type's zero value
    correct: false
  - text: The inserts succeed and are rejected later by the constraint
    correct: false
explain: "An insert that does not name a column uses its default, and a column with no default has none to use, so the row is a null in a not-null column and the insert is refused. Give the column a default, or deploy the writer first, or both."
```

```quiz
id: nn-engines
question: "ALTER TABLE t ADD COLUMN w int NOT NULL, with no default, on MySQL?"
options:
  - text: Accepted, with zero in every existing row, because the implicit default comes with the type
    correct: true
  - text: Refused, the same way PostgreSQL refuses it
    correct: false
  - text: Accepted, with null in every existing row and the constraint unenforced
    correct: false
  - text: Refused unless the table is empty
    correct: false
explain: "MySQL fills in the type's implicit default, zero for numbers and the empty string for text, which is why the statement is instant and why nobody can tell afterwards which rows were real. PostgreSQL refuses rather than invent a value, and SQLite refuses with an error naming the null default."
```

```mistakes
- mistake: "Running SET NOT NULL on a large table in one statement"
  fix: "The scan holds AccessExclusiveLock, so every reader and writer queues behind it for the whole scan. Add the constraint as NOT VALID, or add a not-valid check constraint, and do the scanning half under the weak lock that VALIDATE CONSTRAINT takes."
- mistake: "Dropping the scaffolding check before the SET NOT NULL"
  fix: "The check is what lets the SET NOT NULL skip the scan, so dropping it first brings the full scan back under the full lock. Order is add not valid, validate, SET NOT NULL, drop the check, and nothing else."
- mistake: "Reading NOT VALID as not enforced"
  fix: "A not-valid constraint applies to every row written from the moment it exists; what it does not do is make a claim about the rows that were there before. That is the entire point: the leak is closed immediately and the history is checked at leisure."
- mistake: "Expecting VALIDATE CONSTRAINT to fix the data"
  fix: "Validation only checks. With one null left it fails with the same message the one-step statement gives, and the constraint stays not valid. Find the rows with a SELECT, decide what their value should be, write it, then validate."
- mistake: "Adding a NOT NULL column with no default while old code is writing"
  fix: "Every insert that does not name the new column fails, which is most of them, and the failure arrives in the application rather than in the migration. Give the column a default, deploy the writer first, or add the column nullable and tighten it in a later migration."
- mistake: "Backfilling the new column in one UPDATE"
  fix: "One UPDATE over a hundred million rows is one transaction, one long lock queue on the rows it has touched, and a rollback that undoes hours of work if anything goes wrong. Loop in batches bounded by the key, each its own transaction, with a predicate that lets the loop be re-run."
- mistake: "Forgetting what a partitioned table multiplies"
  fix: "SET NOT NULL on a partitioned parent recurses into every partition, each scanned in turn while the one statement holds its lock on all of them. Do the partitions one at a time with the two-step, then the parent, which is also the only way to make progress visible."
- mistake: "Planning disk space for the scan"
  fix: "There is none to plan: a NOT NULL adds nothing to a row and the file node does not change. If a migration that only adds constraints doubled the table on disk, something else in it is doing a rewrite, and that is the statement to find."
- mistake: "Not counting the nulls first"
  fix: "count(c) beside count(*) is one cheap query that tells you whether this is a one-step migration or a three-step one, and a SELECT with a WHERE clause tells you what the rows with nulls actually are. The error message will tell you neither."
- mistake: "Trusting a non-strict MySQL to tell you no"
  fix: "Outside strict mode, MODIFY COLUMN ... NOT NULL turns existing nulls into empty strings and zeros with a warning, and ADD COLUMN ... NOT NULL does the same for every row in the table. The data is then indistinguishable from data someone meant. Check the SQL mode before migrating anything there."
```

## Practice

```task
id: xn-scan
title: "What the one-step statement costs"
goal: |
  Work in `/home/learner/lab/schema/notnull/scan`. The table
  `xn_t (id int PRIMARY KEY, pad text, email text)` holds a hundred thousand rows, every `pad`
  filled in and every `email` null.

  Ask for `email` to be `NOT NULL` and keep the refusal. Count the nulls in both columns. Read the
  lock that the same statement takes on `pad`, inside a transaction you roll back. Then run it on
  `pad` for real and show that the table did not move.

  Write four files:

  1. `refused.txt`: one line, the refusal for `email`.
  2. `nulls.txt`: one line, `rows|pads|emails` as three counts.
  3. `lock.txt`: four lines, the whole transaction, with the lock the statement is holding on the
     table in the middle of it.
  4. `node.txt`: one line, `t` or `f` for whether the file node survived the change to `pad`.
folder: /home/learner/lab/schema/notnull/scan
setup: |
  mkdir -p /home/learner/lab/schema/notnull/scan
  rm -f /home/learner/lab/schema/notnull/scan/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xn_t (id int PRIMARY KEY, pad text, email text)" 2>/dev/null
  psql -q -c "INSERT INTO xn_t SELECT g, repeat('x', 40), null FROM generate_series(1,100000) g" 2>/dev/null
hints:
  - "count of a column counts the rows where it is not null, which is what makes the comparison with count of star useful."
  - "pg_locks has a row per lock, and the ones on a table have locktype relation."
  - "A transaction that rolls back still shows you what it was holding while it ran."
checks:
  - name: The column with nulls is refused
    run: cd /home/learner/lab/schema/notnull/scan && test -s refused.txt && cat refused.txt
    expect: 'ERROR:  column "email" of relation "xn_t" contains null values'
  - name: One column is full and one is empty
    run: cd /home/learner/lab/schema/notnull/scan && test -s nulls.txt && cat nulls.txt
    expect: "100000|100000|0"
  - name: The scan runs under the strongest lock there is
    run: cd /home/learner/lab/schema/notnull/scan && test -s lock.txt && cat lock.txt
    expect: |
      BEGIN
      ALTER TABLE
      AccessExclusiveLock
      ROLLBACK
  - name: Nothing was rewritten
    run: cd /home/learner/lab/schema/notnull/scan && test -s node.txt && cat node.txt
    expect: "t"
solution: |
  cd /home/learner/lab/schema/notnull/scan
  psql -c "ALTER TABLE xn_t ALTER COLUMN email SET NOT NULL" 2>&1 | head -1 > refused.txt
  psql -q -tA -F '|' -c "select count(*), count(pad), count(email) from xn_t" > nulls.txt
  printf "BEGIN;\nALTER TABLE xn_t ALTER COLUMN pad SET NOT NULL;\nselect mode from pg_locks where relation = 'xn_t'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -tA > lock.txt
  A=$(psql -tAc "select pg_relation_filenode('xn_t')")
  psql -q -c "ALTER TABLE xn_t ALTER COLUMN pad SET NOT NULL"
  psql -q -tAc "select pg_relation_filenode('xn_t') = $A" > node.txt
  cat refused.txt nulls.txt lock.txt node.txt
```

```task
id: xn-twostep
title: "Not valid, then valid"
goal: |
  Work in `/home/learner/lab/schema/notnull/twostep`. The table `xn_s (id int PRIMARY KEY, v text)`
  holds fifty thousand rows, of which exactly one, row 777, has a null `v`.

  Add a not-null constraint called `xn_s_v_nn` on `v` without checking the rows that are there. Show
  that it refuses a new null anyway. Try to validate it, which will fail on row 777. Fix that row,
  validate again, and read the constraint back.

  Write four files:

  1. `addnv.txt`: one line, `conname|contype|convalidated` just after the constraint is added.
  2. `refused.txt`: two lines, the error and detail from inserting row 50001 with a null `v`.
  3. `validate.txt`: one line, the error from the validation that fails.
  4. `done.txt`: one line, `conname|contype|convalidated` after the successful validation.
folder: /home/learner/lab/schema/notnull/twostep
setup: |
  mkdir -p /home/learner/lab/schema/notnull/twostep
  rm -f /home/learner/lab/schema/notnull/twostep/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_s CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xn_s (id int PRIMARY KEY, v text)" 2>/dev/null
  psql -q -c "INSERT INTO xn_s SELECT g, case when g = 777 then null else 'v' || g end FROM generate_series(1,50000) g" 2>/dev/null
hints:
  - "The constraint form that takes a name also takes a clause that says not to check the old rows."
  - "The insert that is refused names the constraint kind in its first line and the row in its second."
  - "The failing validation says the same thing the one-step statement would have said."
checks:
  - name: The constraint exists and is not validated
    run: cd /home/learner/lab/schema/notnull/twostep && test -s addnv.txt && cat addnv.txt
    expect: "xn_s_v_nn|n|f"
  - name: A new null is refused all the same
    run: cd /home/learner/lab/schema/notnull/twostep && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  null value in column "v" of relation "xn_s" violates not-null constraint
      DETAIL:  Failing row contains (50001, null).
  - name: The old row stops the validation
    run: cd /home/learner/lab/schema/notnull/twostep && test -s validate.txt && cat validate.txt
    expect: 'ERROR:  column "v" of relation "xn_s" contains null values'
  - name: Validated once the data agrees
    run: cd /home/learner/lab/schema/notnull/twostep && test -s done.txt && cat done.txt
    expect: "xn_s_v_nn|n|t"
solution: |
  cd /home/learner/lab/schema/notnull/twostep
  psql -q -c "ALTER TABLE xn_s ADD CONSTRAINT xn_s_v_nn NOT NULL v NOT VALID"
  psql -q -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conname = 'xn_s_v_nn'" > addnv.txt
  psql -c "INSERT INTO xn_s VALUES (50001, null)" 2>&1 | head -2 > refused.txt
  psql -c "ALTER TABLE xn_s VALIDATE CONSTRAINT xn_s_v_nn" 2>&1 | head -1 > validate.txt
  psql -q -c "UPDATE xn_s SET v = 'fixed' WHERE v IS NULL"
  psql -q -c "ALTER TABLE xn_s VALIDATE CONSTRAINT xn_s_v_nn"
  psql -q -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conname = 'xn_s_v_nn'" > done.txt
  cat addnv.txt refused.txt validate.txt done.txt
```

```task
id: xn-newcol
title: "Two new columns, one of them the hard way"
goal: |
  Work in `/home/learner/lab/schema/notnull/newcol`. The table `xn_b (id int PRIMARY KEY, pad text)`
  holds a hundred thousand rows.

  Add `flag boolean NOT NULL DEFAULT false`, reading the file node before and after. Then add
  `email text` with no default, fill it in batches of twenty-five thousand bounded by the key, give
  it a default, make it `NOT NULL`, and insert a row that names neither of the new columns.

  Write four files:

  1. `node.txt`: one line, `same|falses` - whether the file node survived the first column, and how
     many rows read as false.
  2. `batches.txt`: one line per batch, each `filled N from L` where `N` is the number of rows the
     batch updated and `L` is the key it started above, including the last batch that finds nothing.
  3. `then.txt`: one line, `rows|emails` as two counts after the backfill.
  4. `insert.txt`: one line, the tag from inserting row 100001 with only `id` and `pad`.
folder: /home/learner/lab/schema/notnull/newcol
setup: |
  mkdir -p /home/learner/lab/schema/notnull/newcol
  rm -f /home/learner/lab/schema/notnull/newcol/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_b CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xn_b (id int PRIMARY KEY, pad text)" 2>/dev/null
  psql -q -c "INSERT INTO xn_b SELECT g, repeat('x', 40) FROM generate_series(1,100000) g" 2>/dev/null
hints:
  - "A column added with a constant default does not touch the rows, so the file node is the test."
  - "The loop needs a variable for the low end of each batch, and a predicate that skips what is already filled."
  - "An insert that names neither new column works only because both have something to fall back on."
checks:
  - name: The first column cost one catalog row
    run: cd /home/learner/lab/schema/notnull/newcol && test -s node.txt && cat node.txt
    expect: "t|100000"
  - name: Four batches and one that found nothing
    run: cd /home/learner/lab/schema/notnull/newcol && test -s batches.txt && cat batches.txt
    expect: |
      filled 25000 from 0
      filled 25000 from 25000
      filled 25000 from 50000
      filled 25000 from 75000
      filled 0 from 100000
  - name: Every row has an email now
    run: cd /home/learner/lab/schema/notnull/newcol && test -s then.txt && cat then.txt
    expect: "100000|100000"
  - name: Old code can still insert
    run: cd /home/learner/lab/schema/notnull/newcol && test -s insert.txt && cat insert.txt
    expect: "INSERT 0 1"
solution: |
  cd /home/learner/lab/schema/notnull/newcol
  A=$(psql -tAc "select pg_relation_filenode('xn_b')")
  psql -q -c "ALTER TABLE xn_b ADD COLUMN flag boolean NOT NULL DEFAULT false"
  psql -q -tA -F '|' -c "select pg_relation_filenode('xn_b') = $A, count(*) filter (where not flag) from xn_b" > node.txt
  psql -q -c "ALTER TABLE xn_b ADD COLUMN email text"
  L=0; while true; do N=$(psql -tAc "WITH u AS (UPDATE xn_b SET email = 'user' || id WHERE id > $L AND id <= $L + 25000 AND email IS NULL RETURNING 1) SELECT count(*) FROM u"); echo "filled $N from $L"; L=$(( L + 25000 )); test "$N" -gt 0 || break; done > batches.txt
  psql -q -tA -F '|' -c "select count(*), count(email) from xn_b" > then.txt
  psql -q -c "ALTER TABLE xn_b ALTER COLUMN email SET DEFAULT 'none'"
  psql -q -c "ALTER TABLE xn_b ALTER COLUMN email SET NOT NULL"
  psql -c "INSERT INTO xn_b (id, pad) VALUES (100001, 'y')" > insert.txt
  cat node.txt batches.txt then.txt insert.txt
```
