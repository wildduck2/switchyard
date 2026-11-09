---
id: not-null
title: "NOT NULL"
summary: "The smallest constraint in SQL and the only one checked on every column of every row. The error and the SQLSTATE a violation raises, the three places PostgreSQL 18 records it, how to tighten a column that already holds nulls without a table scan under an exclusive lock, what the planner does with the promise, and the three lookalikes that are not it."
minutes: 32
objectives:
  - Declare NOT NULL at creation and add it afterwards, and read the violation error and its SQLSTATE
  - Name the three catalog places a not-null column shows up, and what the standard views call it
  - Tighten a column that holds nulls, including the NOT VALID route and VALIDATE CONSTRAINT
  - Say what the change locks, what it does not rewrite, and what the planner does with the promise
  - Tell NOT NULL apart from a primary key, a CHECK and a domain
  - Predict what SQLite and MySQL do with the same declaration
sources:
  - title: "PostgreSQL not-null constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
  - title: "PostgreSQL error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
resources:
  - title: "PostgreSQL pg_constraint"
    url: https://www.postgresql.org/docs/18/catalog-pg-constraint.html
    kind: reference
  - title: "PostgreSQL CREATE DOMAIN"
    url: https://www.postgresql.org/docs/18/sql-createdomain.html
    kind: reference
  - title: "SQLite CREATE TABLE"
    url: https://www.sqlite.org/lang_createtable.html
    kind: reference
---

A constraint is a sentence the database will not let you contradict. This module is about all of
them, and it starts with the shortest one, because the shortest one is checked more often than every
other constraint put together: once per column per row, on every insert and every update, forever.

`NOT NULL` says the column always has a value. Not a non-empty value, not a sensible value, just a
value rather than the absence of one. It is two words at the end of a column definition and it is
the cheapest piece of correctness you will ever buy, which is why a column that should have it and
does not is the most common defect in a schema that otherwise looks careful.

The interesting part is not the declaration. It is what happens when you want it on a column that
has been accepting nulls for two years, on a table that is being written to right now. PostgreSQL 18
gives that job a name, a catalog row and a two-step route, and the rest of this lesson is mostly
about that.

## The word, and the row it refuses

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_t CASCADE"
$ psql -c "CREATE TABLE nn_t (id int, label text NOT NULL)"
CREATE TABLE
```

`\d` has a column for it, and the only thing it ever says there is `not null`:

```console runnable
$ psql -c "\d nn_t"
                Table "public.nn_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 label  | text    |           | not null |

```

Leave the column out of an insert and it is not a missing argument, it is a null, and the null is
what gets refused:

```console runnable
$ psql -c "INSERT INTO nn_t (id) VALUES (1)"
ERROR:  null value in column "label" of relation "nn_t" violates not-null constraint
DETAIL:  Failing row contains (1, null).
```

Three things in two lines. The column, the table, and the whole row as the server was about to write
it, with `null` in the place that failed. For a table with forty columns that detail line is how you
find out which value your application forgot to send.

The error has a number as well, and `VERBOSITY=verbose` prints it:

```console runnable
$ psql -v VERBOSITY=verbose -c "INSERT INTO nn_t (id) VALUES (1)"
ERROR:  23502: null value in column "label" of relation "nn_t" violates not-null constraint
DETAIL:  Failing row contains (1, null).
SCHEMA NAME:  public
TABLE NAME:  nn_t
COLUMN NAME:  label
LOCATION:  ReportNotNullViolationError, execMain.c:2213
```

`23502` is the SQLSTATE for a not-null violation, and it is the only part of this message you should
ever match on in code. The English sentence is written for people and has changed wording between
major versions; the five characters have not changed since the standard was written. The three
`NAME` lines are what a driver turns into fields on the exception object, which is how an
application can say *the label is required* in its own words instead of forwarding the server's.

## Where the server wrote it

In the column itself, first. `pg_attribute` has a boolean per column:

```console runnable
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='nn_t'::regclass and attnum>0 order by attnum"
id|f
label|t
```

That flag is what the executor checks on every row, and it is older than the rest of this lesson. As
of PostgreSQL 17 it was the whole story. In 18 the constraint also gets a row of its own in
`pg_constraint`, with a name, like every other constraint:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, connoinherit, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid='nn_t'::regclass order by conname"
nn_t_label_not_null|n|f|t|NOT NULL label
```

`contype` is `n` for not-null, next to `p` for primary key, `u` for unique, `c` for check and `f`
for foreign key, a list [[the-catalogs]] works through. The name follows the usual pattern of table,
column and kind. `convalidated` is
true, which will matter in a few sections. The definition is the two words and the column name.

Then there are the standard views, which were written before PostgreSQL had that row and describe
the same thing twice. `information_schema.columns` has the plain answer:

```console runnable
$ psql -tA -F '|' -c "select column_name, is_nullable from information_schema.columns where table_name='nn_t' order by ordinal_position"
id|YES
label|NO
```

And `table_constraints` has the constraint, under a type you may not expect:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, constraint_type from information_schema.table_constraints where table_name='nn_t' order by constraint_name"
nn_t_label_not_null|CHECK
```

The SQL standard, whose distance from any real server [[the-standard-and-the-versions]] measures,
has no not-null constraint. It defines `NOT NULL` as shorthand for a check
constraint, so the standard views report it as one, and the standard view for check constraints
spells out the clause it would be:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, check_clause from information_schema.check_constraints where constraint_name like 'nn_t%' order by constraint_name"
nn_t_label_not_null|label IS NOT NULL
```

That clause is a description, not an implementation. Nothing in PostgreSQL evaluates
`label IS NOT NULL` per row for this table; the executor reads one bit. Writing the check yourself
gets you a different thing with a different error, which is the last section but one of this lesson.

## One null stops the whole statement

Constraints are checked per row, but a statement is all or nothing. Two rows where the second one is
bad means no rows at all:

```console runnable
$ psql -c "INSERT INTO nn_t VALUES (1,'a'),(2,null)"
ERROR:  null value in column "label" of relation "nn_t" violates not-null constraint
DETAIL:  Failing row contains (2, null).
$ psql -tA -c "select count(*) from nn_t"
0
```

The detail line names the row that failed, and the count proves the good row went with it. A bulk
load of ten thousand rows behaves the same way, which is either exactly what you want or the reason
you reach for the per-row error handling in [[loading-and-unloading-data]].

## Tightening a column that has data

Give the table one honest row, then tighten the other column:

```console runnable
$ psql -q -c "INSERT INTO nn_t VALUES (1,'a')"
$ psql -c "ALTER TABLE nn_t ALTER COLUMN id SET NOT NULL"
ALTER TABLE
```

`\d` now says it for both columns:

```console runnable
$ psql -c "\d nn_t"
                Table "public.nn_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 label  | text    |           | not null |

```

And the catalog has a second row, named the same way as the first even though nobody asked for a
name:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid='nn_t'::regclass order by conname"
nn_t_id_not_null|n|NOT NULL id
nn_t_label_not_null|n|NOT NULL label
```

`DROP NOT NULL` is the other direction and takes the row away with it. Loosen the column again and
put a null in, the way the production table you are about to fix did:

```console runnable
$ psql -c "ALTER TABLE nn_t ALTER COLUMN id DROP NOT NULL"
ALTER TABLE
$ psql -q -c "INSERT INTO nn_t VALUES (null,'b')"
```

Now the tightening is refused, and the message is the one you will meet every time:

```console runnable
$ psql -c "ALTER TABLE nn_t ALTER COLUMN id SET NOT NULL"
ERROR:  column "id" of relation "nn_t" contains null values
```

It does not say how many or which. That is your job, and it is one query:

```console runnable
$ psql -tA -F '|' -c "select id is null, label from nn_t order by label"
f|a
t|b
```

Decide what those rows should say, say it, and the statement goes through. Here the honest answer is
that the row should not exist:

```console runnable
$ psql -q -c "DELETE FROM nn_t WHERE id IS NULL"
```

## The constraint you can name yourself

`SET NOT NULL` is the old spelling and it still works. PostgreSQL 18 also lets you add the
constraint the way you add every other constraint, with a name you chose. Note that the column list
has no parentheses, which is a one-column constraint being honest about itself:

```console runnable
$ psql -c "ALTER TABLE nn_t ADD CONSTRAINT nn_id_present NOT NULL id"
ALTER TABLE
```

The table looks exactly the same from the outside:

```console runnable
$ psql -c "\d nn_t"
                Table "public.nn_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 label  | text    |           | not null |

```

The difference is the name in the catalog, which is the name your migration tooling and your error
handling will see:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid='nn_t'::regclass order by conname"
nn_id_present|n|t|NOT NULL id
nn_t_label_not_null|n|t|NOT NULL label
```

And because it is a named constraint, it comes off by name, which `DROP NOT NULL` could never do
selectively:

```console runnable
$ psql -c "ALTER TABLE nn_t DROP CONSTRAINT nn_id_present"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='nn_t'::regclass and attnum>0 order by attnum"
id|f
label|t
```

Dropping the constraint cleared the flag on the column. The two are one thing recorded twice, not
two independent facts.

## Promising first and proving later

Here is the problem the named form was really added for. `SET NOT NULL` has to scan the whole table
before it can say yes, and it holds a lock that blocks everything while it does. On a table with a
hundred million rows that is an outage.

So you can add the constraint `NOT VALID`, which means *refuse new violations, do not look at the
old rows*. Build a table that already has a null in it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_v CASCADE"
$ psql -q -c "CREATE TABLE nn_v (id int, label text)"
$ psql -q -c "INSERT INTO nn_v VALUES (null,'old')"
$ psql -c "ALTER TABLE nn_v ADD CONSTRAINT nn_v_id NOT NULL id NOT VALID"
ALTER TABLE
```

That returned immediately without reading the table. From now on the column is closed:

```console runnable
$ psql -c "INSERT INTO nn_v VALUES (null,'new')"
ERROR:  null value in column "id" of relation "nn_v" violates not-null constraint
DETAIL:  Failing row contains (null, new).
```

And the row that was already there is still there:

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where id is null), count(*) from nn_v"
1|1
```

That is the whole trick, and it is worth saying slowly: the table has a not-null constraint and a
null in it at the same time. `\d+` is the only place that tells you so, in a section `\d` does not
print:

```console runnable
$ psql -c "\d+ nn_v"
                                           Table "public.nn_v"
 Column |  Type   | Collation | Nullable | Default | Storage  | Compression | Stats target | Description
--------+---------+-----------+----------+---------+----------+-------------+--------------+-------------
 id     | integer |           | not null |         | plain    |             |              |
 label  | text    |           |          |         | extended |             |              |
Not-null constraints:
    "nn_v_id" NOT NULL "id" NOT VALID
Access method: heap

```

The `Nullable` column says `not null` with no hint that the promise is unproven. The catalog has the
distinction in one boolean:

```console runnable
$ psql -tA -F '|' -c "select a.attnotnull, c.convalidated from pg_attribute a join pg_constraint c on c.conrelid = a.attrelid and c.conkey = array[a.attnum]::int2[] where a.attrelid='nn_v'::regclass and a.attname='id'"
t|f
```

`attnotnull` is true, which is why inserts are refused. `convalidated` is false, which is why the
old row survives. The standard view, which has nowhere to put this, rounds it off:

```console runnable
$ psql -tA -c "select is_nullable from information_schema.columns where table_name='nn_v' and column_name='id'"
NO
```

Anything reading `information_schema` to generate code or documentation will believe that column can
never be null, while a null sits in it. Trust `convalidated`.

Both ways of finishing the job refuse while the null is there, with the same message:

```console runnable
$ psql -c "ALTER TABLE nn_v ALTER COLUMN id SET NOT NULL"
ERROR:  column "id" of relation "nn_v" contains null values
$ psql -c "ALTER TABLE nn_v VALIDATE CONSTRAINT nn_v_id"
ERROR:  column "id" of relation "nn_v" contains null values
```

Clean the data at your own pace, in batches, over a week if that is what it takes, with the column
already closed against anything new. Then prove it:

```console runnable
$ psql -q -c "UPDATE nn_v SET id = 1 WHERE id IS NULL"
$ psql -c "ALTER TABLE nn_v VALIDATE CONSTRAINT nn_v_id"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='nn_v'::regclass"
nn_v_id|t
```

`VALIDATE CONSTRAINT` still scans the table, but it takes a weaker lock than `SET NOT NULL` does, so
readers and writers keep working while it reads. Two cheap statements and a data fix, instead of one
statement that stops the application.

## What the change costs

The lock is the reason all of that machinery exists. Build a table with a thousand rows, remember
which file it lives in, and rehearse the tightening inside a transaction so you can read the lock
while it is held:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_lock CASCADE"
$ psql -q -c "CREATE TABLE nn_lock (a int)"
$ psql -q -c "INSERT INTO nn_lock SELECT g FROM generate_series(1,1000) g"
$ NLF=$(psql -tAc "select relfilenode from pg_class where relname='nn_lock'")
```

```console runnable
$ printf "BEGIN;\nALTER TABLE nn_lock ALTER COLUMN a SET NOT NULL;\nselect mode, granted from pg_locks where relation = 'nn_lock'::regclass and locktype = 'relation';\nROLLBACK;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
(1 row)

```

`AccessExclusiveLock` is the strongest of the modes [[locking]] ranks. While it is held nothing else can read the
table, let alone write to it, and the statement holds it for as long as the scan takes. That is the
outage, and it is proportional to the size of the table.

The rollback undid the whole thing, flag and all, which is the second useful fact about DDL here:

```console runnable
$ psql -tA -F '|' -c "select relfilenode = $NLF as same_file, (select attnotnull from pg_attribute where attrelid='nn_lock'::regclass and attname='a') from pg_class where relname='nn_lock'"
t|f
```

The file is the same one, because a not-null constraint is not a rewrite. Compare that with adding a
column with a volatile default, or changing a type, which copy every row into a new file. Do it for
real and the file still does not move:

```console runnable
$ psql -q -c "ALTER TABLE nn_lock ALTER COLUMN a SET NOT NULL"
$ psql -tA -F '|' -c "select relfilenode = $NLF as same_file from pg_class where relname='nn_lock'"
t
```

So the cost is a read of every row under the strongest lock, and nothing else. The `VALIDATE` route
pays the same read under a much weaker one:

```console runnable
$ printf "BEGIN;\nALTER TABLE nn_v VALIDATE CONSTRAINT nn_v_id;\nselect mode, granted from pg_locks where relation = 'nn_v'::regclass and locktype = 'relation';\nROLLBACK;\n" | psql -q
           mode           | granted
--------------------------+---------
 ShareUpdateExclusiveLock | t
(1 row)

```

`ShareUpdateExclusiveLock` conflicts with other schema changes and with `VACUUM FULL`, and with
nothing else. Selects, inserts, updates and deletes all run through it. On a large table that
difference is the whole argument for adding the constraint `NOT VALID` first even when you have no
nulls to clean up at all, and it is the shape every migration in [[changing-a-live-schema]] takes.

## What the planner does with the promise

A constraint is also information, and the planner reads it. Ask for the rows where a not-null column
is null:

```console runnable
$ psql -q -c "ANALYZE nn_lock"
$ psql -c "explain (costs off) select * from nn_lock where a is null"
        QUERY PLAN
--------------------------
 Result
   One-Time Filter: false
(2 rows)

```

There is no scan in that plan. The planner proved from the catalog that no row can satisfy the
condition and replaced the whole query with a node that returns nothing. Loosen the column and ask
again:

```console runnable
$ psql -q -c "ALTER TABLE nn_lock ALTER COLUMN a DROP NOT NULL"
$ psql -c "explain (costs off) select * from nn_lock where a is null"
      QUERY PLAN
-----------------------
 Seq Scan on nn_lock
   Filter: (a IS NULL)
(2 rows)

```

Every row, read and tested. The same reasoning lets the planner skip null handling inside joins and
aggregates, use an index for a count, and trust that `NOT IN` on that column cannot surprise it.
Correctness is the reason to add `NOT NULL`; the plans are a refund, and
[[explain-and-the-planner]] reads one of these line by line.

```console runnable
$ psql -q -c "ALTER TABLE nn_lock ALTER COLUMN a SET NOT NULL"
```

## The primary key brings its own

A primary key is a not-null constraint and a unique index wearing one name. In PostgreSQL 18 you can
see the parts:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_pk CASCADE"
$ psql -c "CREATE TABLE nn_pk (id int PRIMARY KEY, a int UNIQUE)"
CREATE TABLE
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='nn_pk'::regclass and attnum>0 order by attnum"
id|t
a|f
```

The primary key column is not null and nobody typed the words. The unique column is not, which is
the single most important difference between the two: a unique constraint permits nulls, and permits
more than one of them, because no null equals any other null. Three catalog rows for the two
declarations:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid='nn_pk'::regclass order by conname"
nn_pk_a_key|u|UNIQUE (a)
nn_pk_id_not_null|n|NOT NULL id
nn_pk_pkey|p|PRIMARY KEY (id)
```

The not-null part has its own row and its own name, and you still cannot take it off while the key
is there:

```console runnable
$ psql -c "ALTER TABLE nn_pk ALTER COLUMN id DROP NOT NULL"
ERROR:  column "id" is in a primary key
```

## The check that looks the same

The standard says `NOT NULL` is a check constraint. So write the check and compare:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_chk CASCADE"
$ psql -c "CREATE TABLE nn_chk (a int CHECK (a IS NOT NULL))"
CREATE TABLE
$ psql -c "INSERT INTO nn_chk VALUES (null)"
ERROR:  new row for relation "nn_chk" violates check constraint "nn_chk_a_check"
DETAIL:  Failing row contains (null).
```

The null is refused, so the data is as safe. Everything else is different. The error names a
constraint rather than a column, and the SQLSTATE is the one for a check violation:

```console runnable
$ psql -v VERBOSITY=verbose -c "INSERT INTO nn_chk VALUES (null)" 2>&1 | head -2
ERROR:  23514: new row for relation "nn_chk" violates check constraint "nn_chk_a_check"
DETAIL:  Failing row contains (null).
```

`\d` puts it in a section instead of the `Nullable` column, which now says nothing about this
column:

```console runnable
$ psql -c "\d nn_chk"
               Table "public.nn_chk"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 a      | integer |           |          |
Check constraints:
    "nn_chk_a_check" CHECK (a IS NOT NULL)

```

And both the flag and the standard view say the column is nullable:

```console runnable
$ psql -tA -F '|' -c "select attnotnull from pg_attribute where attrelid='nn_chk'::regclass and attname='a'"
f
$ psql -tA -F '|' -c "select is_nullable from information_schema.columns where table_name='nn_chk' and column_name='a'"
YES
```

So every tool that reads nullability, every code generator, every ORM introspection pass and the
planner itself will treat that column as optional. The check is an expression evaluated per row; the
flag is a bit. Use `NOT NULL` for *has a value* and save `CHECK` for the conditions it is good at,
which the next lesson is about.

## Every way a null can arrive

The constraint does not care which statement brought the null, and [[writing-data]] has more to say
about each of these statements. Four doors, one refusal. Start with
an insert that supplies nothing at all:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_def CASCADE"
$ psql -q -c "CREATE TABLE nn_def (a int NOT NULL, b text)"
$ psql -c "INSERT INTO nn_def DEFAULT VALUES"
ERROR:  null value in column "a" of relation "nn_def" violates not-null constraint
DETAIL:  Failing row contains (null, null).
```

A column with no default has the default default, which is null. Then an update on a row that was
fine when it was written:

```console runnable
$ psql -q -c "INSERT INTO nn_def VALUES (1,'x')"
$ psql -c "UPDATE nn_def SET a = NULL"
ERROR:  null value in column "a" of relation "nn_def" violates not-null constraint
DETAIL:  Failing row contains (null, x).
```

Then a bulk load. An empty field in a CSV is a null, and `COPY` adds a line of its own to the error
so you can find it in the file. Note that psql does not expand a tilde inside the quotes, so the
path is spelled out:

```console runnable
$ printf '1,x\n,y\n' > ~/lab/nn.csv
$ psql -c "\copy nn_def FROM '/home/learner/lab/nn.csv' WITH (FORMAT csv)"
ERROR:  null value in column "a" of relation "nn_def" violates not-null constraint
DETAIL:  Failing row contains (null, y).
CONTEXT:  COPY nn_def, line 2: ",y"
```

`COPY` is one statement too, so the good first line of the file was not loaded either:

```console runnable
$ psql -tA -c "select count(*) from nn_def"
1
```

One row, the one the earlier insert put there.

## Adding a column that cannot be null

The fourth door is a schema change. Adding a not-null column to a table with rows in it asks the
server to invent values it does not have:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_add CASCADE"
$ psql -q -c "CREATE TABLE nn_add (a int)"
$ psql -q -c "INSERT INTO nn_add VALUES (1),(2)"
$ psql -c "ALTER TABLE nn_add ADD COLUMN b text NOT NULL"
ERROR:  column "b" of relation "nn_add" contains null values
```

The same message as `SET NOT NULL`, about a column that does not exist yet. Give it a default and
the server has something to write:

```console runnable
$ psql -c "ALTER TABLE nn_add ADD COLUMN b text NOT NULL DEFAULT 'x'"
ALTER TABLE
$ psql -tA -F '|' -c "select a, b from nn_add order by a"
1|x
2|x
```

Both existing rows now claim a value they never had, which is a decision about your data disguised
as a migration. It is the right move when the default is genuinely what those rows mean and a lie
otherwise.

The default and the constraint are separate things, so you can take the default away afterwards and
leave the requirement behind:

```console runnable
$ psql -c "ALTER TABLE nn_add ALTER COLUMN b DROP DEFAULT"
ALTER TABLE
$ psql -c "INSERT INTO nn_add (a) VALUES (3)"
ERROR:  null value in column "b" of relation "nn_add" violates not-null constraint
DETAIL:  Failing row contains (3, null).
```

Old rows keep the backfilled value, new rows must say what they mean. That pair of statements is the
standard way to make a column required without granting the application a default forever.

## Renaming it, and the row that comes and goes

Because it is a constraint with a name, it renames:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_name CASCADE"
$ psql -q -c "CREATE TABLE nn_name (a int NOT NULL)"
$ psql -c "ALTER TABLE nn_name RENAME CONSTRAINT nn_name_a_not_null TO nn_a_required"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid='nn_name'::regclass"
nn_a_required|NOT NULL a
```

Asking for the constraint again when it is already there is not an error and does not make a second
one:

```console runnable
$ psql -c "ALTER TABLE nn_name ALTER COLUMN a SET NOT NULL"
ALTER TABLE
$ psql -tA -c "select count(*) from pg_constraint where conrelid='nn_name'::regclass"
1
```

And `DROP NOT NULL` removes the row whatever it is called:

```console runnable
$ psql -c "ALTER TABLE nn_name ALTER COLUMN a DROP NOT NULL"
ALTER TABLE
$ psql -tA -c "select count(*) from pg_constraint where conrelid='nn_name'::regclass"
0
```

One flag, one row, one name, and three spellings that all reach it.

## The domain that refuses for you

A domain is a type with constraints attached, and `NOT NULL` is one of the constraints it can carry.
It looks like the same thing from the application side and is a different thing in the catalog:

```console runnable
$ psql -q -c "DROP DOMAIN IF EXISTS nn_code CASCADE"
$ psql -c "CREATE DOMAIN nn_code AS text NOT NULL"
CREATE DOMAIN
$ psql -q -c "DROP TABLE IF EXISTS nn_dom CASCADE"
$ psql -q -c "CREATE TABLE nn_dom (c nn_code)"
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='nn_dom'::regclass and attnum>0"
c|f
```

The column is nullable as far as the table is concerned, and there is no constraint row on the table
either:

```console runnable
$ psql -tA -F '|' -c "select conname, contype from pg_constraint where conrelid='nn_dom'::regclass"
```

The refusal comes from the type, and says so:

```console runnable
$ psql -c "INSERT INTO nn_dom VALUES (null)"
ERROR:  domain nn_code does not allow null values
```

That is a different error with a different SQLSTATE and no column name in it, from a rule that lives
in one place and applies to every column of that type in every table. Useful for a code or an
identifier used in forty tables, and surprising for everyone reading the table definition, which
does not mention it. [[data-types]] measures the rest of the trade.

## The same job in SQLite

SQLite, which [[other-engines]] takes up properly, has the same two words and a different error. Build the table and break it twice, once with
an explicit null and once by leaving the column out:

```console runnable
$ rm -f ~/lab/nn.db
$ sqlite3 ~/lab/nn.db "create table t (id integer, label text not null); insert into t values (1, null);"
Error: stepping, NOT NULL constraint failed: t.label (19)
$ sqlite3 ~/lab/nn.db "insert into t (id) values (1);"
Error: stepping, NOT NULL constraint failed: t.label (19)
```

One message for both doors, naming the table and the column in one string. The number in brackets is
the result code, and 19 is the one for every constraint failure in SQLite, so a program that wants to
know which kind asks for the extended code instead and reads the message for the rest. There is no
SQLSTATE here.

`pragma table_info` is where the declaration shows up, in the fourth field:

```console runnable
$ sqlite3 ~/lab/nn.db "pragma table_info(t);"
0|id|INTEGER|0||0
1|label|TEXT|1||0
```

Column number, name, type, the not-null flag, the default and whether it is part of the primary key.
Which brings us to the famous exception. A column declared `integer primary key` is an alias for the
rowid, and inserting a null into it means *choose one for me*, even when you have written the two
words yourself:

```console runnable
$ sqlite3 ~/lab/nn.db "create table p (id integer primary key, label text not null); insert into p values (null, 'a'); select id, label from p;"
1|a
```

The null went in, the row came out with 1 in it, and nothing was reported. That is documented and
deliberate, and it is the one place in SQLite where `NOT NULL` does not mean what it says.

Adding a required column follows PostgreSQL in spirit and differs in the details. With rows in the
table there is nothing to write:

```console runnable
$ sqlite3 ~/lab/nn.db "create table r (a int); insert into r values (1); alter table r add column b text not null;"
Error: stepping, Cannot add a NOT NULL column with default value NULL
$ sqlite3 ~/lab/nn.db "alter table r add column b text not null default 'x'; select a, b from r;"
1|x
```

On an empty table the same statement is allowed, which PostgreSQL also allows, and leaves you with a
column no plain insert can satisfy:

```console runnable
$ sqlite3 ~/lab/nn.db "create table e (a int); alter table e add column b text not null; pragma table_info(e);"
0|a|INT|0||0
1|b|TEXT|1||0
$ sqlite3 ~/lab/nn.db "insert into e (a) values (1); select a, b is null from e;"
Error: stepping, NOT NULL constraint failed: e.b (19)
```

## The same job in MySQL

MySQL raises two different errors for the same missing value, depending on how you managed to omit
it. Leave the column out of the insert and it is a missing default:

```console runnable
$ mysql learner -e "drop table if exists nn_t;"
$ mysql learner -e "create table nn_t (id int, label text not null); insert into nn_t (id) values (1);"
ERROR 1364 (HY000) at line 1: Field 'label' doesn't have a default value
```

Name it and pass a null and it is a null in a column that cannot take one:

```console runnable
$ mysql learner -e "insert into nn_t values (1, null);"
ERROR 1048 (23000) at line 1: Column 'label' cannot be null
```

Only the second one has an SQLSTATE in the standard range. `describe` is where the declaration shows
up, as a `Null` column with the answer spelled the other way round from PostgreSQL:

```console runnable
$ mysql learner -e "describe nn_t;"
Field	Type	Null	Key	Default	Extra
id	int	YES		NULL
label	text	NO		NULL
```

Whether the first of those two errors happens at all is a server setting. The session mode here
includes strict mode:

```console runnable
$ mysql learner -N -B -e "select @@session.sql_mode;"
ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
```

Take strict mode away and the error becomes a warning, and the row goes in with the type's implicit
default, which for text is the empty string:

```console runnable
$ mysql learner -e "drop table if exists nn_w; create table nn_w (id int, label text not null);"
$ mysql learner -e "set session sql_mode=''; insert into nn_w (id) values (1); show warnings;"
Level	Code	Message
Warning	1364	Field 'label' doesn't have a default value
$ mysql learner -e "select id, label = '' as empty_string, length(label) from nn_w;"
id	empty_string	length(label)
1	1	0
```

That is the behaviour that gave MySQL its reputation, and it is why the mode matters more than the
declaration. The row satisfies `NOT NULL` and says nothing true. An explicit null is still refused in
either mode, which is the one guarantee you get for free:

```console runnable
$ mysql learner -e "set session sql_mode=''; insert into nn_w values (2, null);"
ERROR 1048 (23000) at line 1: Column 'label' cannot be null
```

A column with a default of its own is never in this argument, because there is always something to
write:

```console runnable
$ mysql learner -e "drop table if exists nn_s; create table nn_s (a int not null, b int not null default 0); insert into nn_s () values ();"
ERROR 1364 (HY000) at line 1: Field 'a' doesn't have a default value
$ mysql learner -e "insert into nn_s (a) values (1); select a, b from nn_s;"
a	b
1	0
```

MySQL has `CHECK` constraints too, and one thing PostgreSQL does not have: a constraint it will
record and not enforce, which is a different idea from `NOT VALID` and easy to mistake for it:

```console runnable
$ mysql learner -e "alter table nn_s add constraint c1 check (a is not null) not enforced;"
$ mysql learner -e "show create table nn_s\G"
*************************** 1. row ***************************
       Table: nn_s
Create Table: CREATE TABLE `nn_s` (
  `a` int NOT NULL,
  `b` int NOT NULL DEFAULT '0',
  CONSTRAINT `c1` CHECK ((`a` is not null)) /*!80016 NOT ENFORCED */
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

`NOT VALID` in PostgreSQL means *enforced from now on, old rows unexamined*. `NOT ENFORCED` in MySQL
means *written down and never checked at all*. The comment markers around it are MySQL's way of
keeping the dump loadable on a server too old to know the syntax.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn_t, nn_v, nn_lock, nn_pk, nn_chk, nn_def, nn_add, nn_name, nn_dom CASCADE"
$ psql -q -c "DROP DOMAIN IF EXISTS nn_code CASCADE"
$ psql -tA -c "select count(*) from pg_class where relname like 'nn\_%'"
0
$ psql -tA -c "select count(*) from pg_type where typname like 'nn\_%'"
0
$ mysql learner -e "drop table if exists nn_t; drop table if exists nn_s; drop table if exists nn_w;"
$ rm -f ~/lab/nn.db ~/lab/nn.csv
```

Two words, one bit per column, one catalog row per column in PostgreSQL 18, one error code worth
matching on, and a two-step route for the day you need it on a table you cannot stop. The next
lesson takes the same shape and puts an expression in it.

```quiz
id: nn-sqlstate
question: "Your application needs to turn a not-null violation into a message about a required field. What should it match on?"
options:
  - text: "The SQLSTATE 23502, from the exception the driver raises"
    correct: true
  - text: "The text of the ERROR line, which names the column"
    correct: false
  - text: "The DETAIL line, which contains the failing row"
    correct: false
  - text: "The exit status of the statement, which is unique per constraint kind"
    correct: false
explain: "The five character SQLSTATE is defined by the standard and does not change between versions or translations. The English sentence is written for people and has been reworded more than once. Drivers also expose the schema, table and column names from the verbose fields, which is how you say which field was required without parsing anything."
```

```quiz
id: nn-standard-view
question: "You query information_schema.table_constraints for a table whose only constraint is NOT NULL on one column. What constraint_type comes back?"
options:
  - text: "CHECK, because the standard defines NOT NULL as a check constraint"
    correct: true
  - text: "NOT NULL, which is one of the four standard types"
    correct: false
  - text: "Nothing. The view has no row for a not-null constraint"
    correct: false
  - text: "PRIMARY KEY, if the column is also indexed"
    correct: false
explain: "The standard has no separate kind for it, so the view reports CHECK and information_schema.check_constraints shows the clause it would be, such as label IS NOT NULL. PostgreSQL does not evaluate that expression per row; the executor reads the attnotnull bit. The clause is a description for tools that only speak standard SQL."
```

```quiz
id: nn-notvalid
question: "What does ALTER TABLE t ADD CONSTRAINT c NOT NULL col NOT VALID do?"
options:
  - text: "Refuses nulls from now on, without reading the existing rows, so a null already in the table survives"
    correct: true
  - text: "Records the constraint and enforces nothing until you validate it"
    correct: false
  - text: "Scans the table and fails if any row has a null, like SET NOT NULL"
    correct: false
  - text: "Deletes the rows that hold nulls and then enforces the constraint"
    correct: false
explain: "NOT VALID is about the past, not the present. New and updated rows are checked immediately, which is why an insert of a null is refused the moment the statement returns, and the old rows are left alone, which is why the table can hold a not-null column and a null at the same time. VALIDATE CONSTRAINT later does the scan under a weaker lock."
```

```quiz
id: nn-isnullable
question: "A column has a NOT VALID not-null constraint and one existing null row. What does information_schema.columns say about it, and what should you read instead?"
options:
  - text: "is_nullable is NO, which is wrong about the data. pg_constraint.convalidated is the field that distinguishes the two states"
    correct: true
  - text: "is_nullable is YES until the constraint is validated, so the view is the safe thing to read"
    correct: false
  - text: "The column is missing from the view until the constraint is validated"
    correct: false
  - text: "is_nullable is NO and it is correct, because the null row was removed when the constraint was added"
    correct: false
explain: "The standard view has one boolean and no place to record an unproven promise, so it rounds the answer off to NO. Anything generating code or documentation from it will believe that column can never be null while a null sits in it. attnotnull tells you inserts are refused; convalidated tells you whether the existing rows were ever checked."
```

```quiz
id: nn-lock
question: "What does ALTER TABLE t ALTER COLUMN c SET NOT NULL cost on a large table?"
options:
  - text: "A scan of every row while holding AccessExclusiveLock, with no rewrite of the table"
    correct: true
  - text: "A rewrite of the whole table into a new file, like a type change"
    correct: false
  - text: "Nothing but a catalog update. The rows are checked lazily as they are read"
    correct: false
  - text: "A scan under a lock that permits readers but blocks writers"
    correct: false
explain: "The file on disk is untouched, which you can prove by comparing relfilenode before and after, but the scan runs under the strongest lock there is and nothing else can touch the table while it does. VALIDATE CONSTRAINT does the same scan under ShareUpdateExclusiveLock, which selects, inserts, updates and deletes all pass through, which is the whole reason to add the constraint NOT VALID first."
```

```quiz
id: nn-pk-unique
question: "A table has id int PRIMARY KEY and a int UNIQUE. Which columns can hold a null?"
options:
  - text: "Only a. A primary key implies NOT NULL, and a unique constraint permits nulls, including several of them"
    correct: false
  - text: "Only a, and only one null, because the second one would be a duplicate"
    correct: false
  - text: "Only a, with as many nulls as you like, since no null is equal to any other null"
    correct: true
  - text: "Neither. Both constraints require a value"
    correct: false
explain: "The primary key gets its own not-null constraint row in PostgreSQL 18, named after the table and column, and you cannot drop it while the key is there. The unique constraint does not: uniqueness is defined by equality and a null is never equal to anything, so any number of null rows can coexist. That difference is the reason so many nullable unique columns end up with thousands of nulls in them."
```

```quiz
id: nn-check-vs-flag
question: "You write CHECK (a IS NOT NULL) instead of NOT NULL on column a. What is different?"
options:
  - text: "The null is still refused, but the error names a constraint and raises 23514, and every tool that reads nullability still calls the column nullable"
    correct: true
  - text: "Nothing. PostgreSQL rewrites it into a not-null constraint"
    correct: false
  - text: "The check runs only on insert, so an update can still write a null"
    correct: false
  - text: "The column is reported as not nullable but nulls are accepted"
    correct: false
explain: "attnotnull stays false and information_schema reports is_nullable YES, so ORMs, code generators and the planner all treat the column as optional. The planner in particular can no longer prove that a IS NULL matches nothing. The data is as safe and everything built on top of the schema is worse informed, which is why the two words beat the expression every time they both apply."
```

```quiz
id: nn-add-column
question: "A table has two rows. You run ALTER TABLE t ADD COLUMN b text NOT NULL. What happens, and what is the usual fix?"
options:
  - text: "It is refused because column b of the table would contain null values; adding a DEFAULT lets it through and writes that value into both existing rows"
    correct: true
  - text: "It succeeds and the existing rows get an empty string"
    correct: false
  - text: "It succeeds and the existing rows get a null, because the constraint applies only to new rows"
    correct: false
  - text: "It is refused and the only fix is to rebuild the table"
    correct: false
explain: "The error is the same one SET NOT NULL gives, about a column that does not exist yet. A DEFAULT gives the server something to write, and the two old rows then claim a value they never had, which is a decision about your data rather than a formality. The default and the constraint are separate, so DROP DEFAULT afterwards leaves the requirement in place for new rows."
```

```mistakes
- mistake: "Matching the text of the error to detect a missing required field"
  fix: "Match the SQLSTATE 23502. The wording of the message has changed between major versions and is translated on some servers, while the five characters are fixed by the standard. The verbose fields also give you the schema, table and column separately, which most drivers expose as attributes on the exception."
- mistake: "Trusting is_nullable from information_schema to mean the column has no nulls"
  fix: "It reports NO for an unvalidated not-null constraint, and it reports YES for a column whose domain forbids nulls. Read pg_attribute.attnotnull for whether inserts are refused and pg_constraint.convalidated for whether the existing rows were ever checked."
- mistake: "Running SET NOT NULL on a large live table during a deployment"
  fix: "It scans every row under AccessExclusiveLock, so the table is unavailable for the length of the scan. Add the constraint NOT VALID instead, which closes the column immediately and returns at once, clean the old rows at your own pace, then VALIDATE CONSTRAINT under a lock that lets ordinary traffic through."
- mistake: "Writing CHECK (col IS NOT NULL) because the standard says they are the same"
  fix: "They are the same for the data and nothing else. You get the check SQLSTATE 23514, an error that names a constraint rather than a column, a column every tool still reports as nullable, and a planner that can no longer prove an IS NULL test matches nothing. Use the two words."
- mistake: "Expecting a UNIQUE column to be required"
  fix: "Uniqueness is defined by equality and no null equals any other null, so a nullable unique column accepts any number of nulls. If the value must be present and distinct, say NOT NULL as well, or make it the primary key, which brings its own not-null constraint."
- mistake: "Adding a NOT NULL column with a default to get past the error"
  fix: "The default is written into every existing row, so those rows now assert something about the past. That is right when the default is genuinely what they meant and a quiet corruption otherwise. Decide first, and if there is no honest default, keep the column nullable or backfill it per row from somewhere that knows."
- mistake: "Assuming one bad row in a bulk load leaves the good ones behind"
  fix: "A multi-row insert and a COPY are each one statement, so a single null in a not-null column throws the whole batch away. COPY prints a CONTEXT line with the line number from the file, which is how you find it. If partial success is what you want, load into a staging table with no constraints and move the rows that pass."
- mistake: "Believing SQLite enforces NOT NULL everywhere"
  fix: "A column declared integer primary key is an alias for the rowid, and a null inserted into it means choose a value for me, even when NOT NULL is spelled out. The insert succeeds and the row comes back with a number in it. Every other column behaves, with the error naming table and column and carrying result code 19."
- mistake: "Assuming MySQL refuses a missing value for a NOT NULL column"
  fix: "Only in strict mode. Without STRICT_TRANS_TABLES an insert that omits the column gets a warning and the type's implicit default, so a text column ends up holding an empty string that satisfies the constraint and means nothing. An explicit null is refused in either mode with error 1048. Check sql_mode before trusting the schema."
```

## Practice

```task
id: xn-refuse-the-blank
title: "Read the refusal, then find it in the catalog"
goal: |
  Work in `/home/learner/lab/constraints/not-null/refuse`. The setup has built `xn_entry` with an
  identity primary key, a `body` column that cannot be null, and a nullable `note`.

  Try to insert a row whose body is null, twice, and write four files:

  1. `plain.txt`: the first line of the error, and nothing else.
  2. `verbose.txt`: the first line of the same error with verbose messages turned on, which carries
     the SQLSTATE.
  3. `cols.txt`: one line per column of the table as `attname|attnotnull|conname`, ordered by column
     number, where the name is the not-null constraint row for that column and is empty for a column
     that has none.
  4. `std.txt`: one line per column as `column_name|is_nullable`, in column order, from
     `information_schema`.

  Use `-tA` with the pipe separator for the last two so there are no borders and no row counts.
folder: /home/learner/lab/constraints/not-null/refuse
setup: |
  mkdir -p /home/learner/lab/constraints/not-null/refuse
  rm -f /home/learner/lab/constraints/not-null/refuse/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_entry CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xn_entry (id int GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, body text NOT NULL, note text)"
hints:
  - "The error goes to standard error, so redirect it into standard output before you pipe it to head."
  - "Verbose messages come from -v VERBOSITY=verbose on the psql command line."
  - "Join pg_attribute to pg_constraint on conrelid and conkey = array[attnum]::int2[] with contype = 'n', and make it a left join so the nullable column still gets a line."
checks:
  - name: "The error line is there"
    run: cd /home/learner/lab/constraints/not-null/refuse && test -s plain.txt && cat plain.txt
    expect: 'ERROR:  null value in column "body" of relation "xn_entry" violates not-null constraint'
  - name: "The verbose line carries the SQLSTATE"
    run: cd /home/learner/lab/constraints/not-null/refuse && test -s verbose.txt && cat verbose.txt
    expect: 'ERROR:  23502: null value in column "body" of relation "xn_entry" violates not-null constraint'
  - name: "Two columns are flagged, and both have a constraint row"
    run: cd /home/learner/lab/constraints/not-null/refuse && test -s cols.txt && cat cols.txt
    expect: |
      id|t|xn_entry_id_not_null
      body|t|xn_entry_body_not_null
      note|f|
  - name: "The standard view agrees"
    run: cd /home/learner/lab/constraints/not-null/refuse && test -s std.txt && cat std.txt
    expect: |
      id|NO
      body|NO
      note|YES
solution: |
  cd /home/learner/lab/constraints/not-null/refuse
  psql -c "INSERT INTO xn_entry (body) VALUES (null)" 2>&1 | head -1 > plain.txt
  psql -v VERBOSITY=verbose -c "INSERT INTO xn_entry (body) VALUES (null)" 2>&1 | head -1 > verbose.txt
  psql -tA -F '|' -c "select a.attname, a.attnotnull, c.conname from pg_attribute a left join pg_constraint c on c.conrelid = a.attrelid and c.contype = 'n' and c.conkey = array[a.attnum]::int2[] where a.attrelid = 'xn_entry'::regclass and a.attnum > 0 order by a.attnum" > cols.txt
  psql -tA -F '|' -c "select column_name, is_nullable from information_schema.columns where table_name = 'xn_entry' order by ordinal_position" > std.txt
```

```task
id: xn-tighten-a-column
title: "Tighten a column that already has data"
goal: |
  Work in `/home/learner/lab/constraints/not-null/tighten`. The setup has built `xn_old` with three
  rows, one of which has a null `code`.

  Make `code` required, and prove what it cost. Write four files:

  1. `refused.txt`: the first line of the error the tightening gives you before you fix anything.
  2. `nulls.txt`: one line, the number of rows whose `code` is null.
  3. `same.txt`: one line, `attnotnull|same_file`, read after the tightening succeeds: the column's
     flag, and whether the table still lives in the file it lived in before you started.
  4. `con.txt`: one line, `conname|definition`, the constraint row the server wrote.

  Fill the missing code with the word `unknown` rather than deleting the row.
folder: /home/learner/lab/constraints/not-null/tighten
setup: |
  mkdir -p /home/learner/lab/constraints/not-null/tighten
  rm -f /home/learner/lab/constraints/not-null/tighten/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_old CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xn_old (id int, code text)"
  psql -q -c "INSERT INTO xn_old VALUES (1,'a'), (2,null), (3,'c')"
hints:
  - "Read relfilenode out of pg_class into a shell variable before the first ALTER, then compare against it afterwards."
  - "Two scalar subqueries in one select, or a subquery and a comparison, give you both fields of same.txt on one line."
  - "pg_get_constraintdef on the constraint oid prints the definition the way the server stores it."
checks:
  - name: "The first attempt was refused"
    run: cd /home/learner/lab/constraints/not-null/tighten && test -s refused.txt && cat refused.txt
    expect: 'ERROR:  column "code" of relation "xn_old" contains null values'
  - name: "One row was in the way"
    run: cd /home/learner/lab/constraints/not-null/tighten && test -s nulls.txt && cat nulls.txt
    expect: "1"
  - name: "The column is flagged and the table was not rewritten"
    run: cd /home/learner/lab/constraints/not-null/tighten && test -s same.txt && cat same.txt
    expect: "t|t"
  - name: "The constraint row has the name the server chose"
    run: cd /home/learner/lab/constraints/not-null/tighten && test -s con.txt && cat con.txt
    expect: "xn_old_code_not_null|NOT NULL code"
solution: |
  cd /home/learner/lab/constraints/not-null/tighten
  XF=$(psql -tAc "select relfilenode from pg_class where relname='xn_old'")
  psql -c "ALTER TABLE xn_old ALTER COLUMN code SET NOT NULL" 2>&1 | head -1 > refused.txt
  psql -tA -c "select count(*) from xn_old where code is null" > nulls.txt
  psql -q -c "UPDATE xn_old SET code = 'unknown' WHERE code IS NULL"
  psql -q -c "ALTER TABLE xn_old ALTER COLUMN code SET NOT NULL"
  psql -tA -F '|' -c "select (select attnotnull from pg_attribute where attrelid='xn_old'::regclass and attname='code'), relfilenode = $XF from pg_class where relname='xn_old'" > same.txt
  psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid='xn_old'::regclass" > con.txt
```

```task
id: xn-close-the-column-first
title: "Close the column now, prove it later"
goal: |
  Work in `/home/learner/lab/constraints/not-null/live`. The setup has built `xn_live` with two rows,
  one of which has a null `seen`. Pretend the table is far too large to scan under an exclusive lock.

  Close the column against new nulls without reading the existing rows, then finish the job. Name the
  constraint `xn_live_seen_present`. Write four files:

  1. `refused.txt`: the first line of the error from inserting a third row with a null `seen`, after
     the constraint is in place.
  2. `kept.txt`: one line, `nulls|rows`, the number of null `seen` values and the number of rows, both
     after that refusal.
  3. `validate.txt`: the first line of the error from validating the constraint while the old null is
     still there.
  4. `done.txt`: one line, `conname|convalidated`, after you have given the old row a value and
     validated the constraint.

  Set the missing timestamp with `now()`.
folder: /home/learner/lab/constraints/not-null/live
setup: |
  mkdir -p /home/learner/lab/constraints/not-null/live
  rm -f /home/learner/lab/constraints/not-null/live/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_live CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xn_live (id int, seen timestamptz)"
  psql -q -c "INSERT INTO xn_live VALUES (1, now()), (2, null)"
hints:
  - "The column list of a not-null constraint has no parentheses, and NOT VALID goes at the end."
  - "count(*) filter (where seen is null) and count(*) in one select give you both numbers on one line."
  - "VALIDATE CONSTRAINT is its own ALTER TABLE action and takes the constraint name."
checks:
  - name: "The new null was refused while the old one sat there"
    run: cd /home/learner/lab/constraints/not-null/live && test -s refused.txt && cat refused.txt
    expect: 'ERROR:  null value in column "seen" of relation "xn_live" violates not-null constraint'
  - name: "Nothing was deleted and nothing was added"
    run: cd /home/learner/lab/constraints/not-null/live && test -s kept.txt && cat kept.txt
    expect: "1|2"
  - name: "Validating refused for the same reason"
    run: cd /home/learner/lab/constraints/not-null/live && test -s validate.txt && cat validate.txt
    expect: 'ERROR:  column "seen" of relation "xn_live" contains null values'
  - name: "The constraint is validated at the end"
    run: cd /home/learner/lab/constraints/not-null/live && test -s done.txt && cat done.txt
    expect: "xn_live_seen_present|t"
solution: |
  cd /home/learner/lab/constraints/not-null/live
  psql -q -c "ALTER TABLE xn_live ADD CONSTRAINT xn_live_seen_present NOT NULL seen NOT VALID"
  psql -c "INSERT INTO xn_live VALUES (3, null)" 2>&1 | head -1 > refused.txt
  psql -tA -F '|' -c "select count(*) filter (where seen is null), count(*) from xn_live" > kept.txt
  psql -c "ALTER TABLE xn_live VALIDATE CONSTRAINT xn_live_seen_present" 2>&1 | head -1 > validate.txt
  psql -q -c "UPDATE xn_live SET seen = now() WHERE seen IS NULL"
  psql -q -c "ALTER TABLE xn_live VALIDATE CONSTRAINT xn_live_seen_present"
  psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='xn_live'::regclass" > done.txt
```
