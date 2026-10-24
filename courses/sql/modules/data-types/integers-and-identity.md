---
id: integers-and-identity
title: Integers and identity
summary: "Three integer widths, what each one costs and where each one runs out, why an overflow is an error here and a float somewhere else, and the modern way to generate a key, with the serial it replaced and the four things that go wrong with both."
minutes: 35
objectives:
  - Choose between smallint, integer and bigint from the range a column needs
  - Explain what happens at the top of each range, and why nothing wraps
  - Declare a generated key with GENERATED AS IDENTITY, in both of its forms
  - Find the sequence behind a generated column and read its state
  - Say what serial does differently, and what breaks when it is altered
  - Repair a sequence after a load that supplied its own keys
sources:
  - title: "PostgreSQL numeric types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html
  - title: "PostgreSQL CREATE TABLE, identity columns"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL sequence manipulation functions"
    url: https://www.postgresql.org/docs/18/functions-sequence.html
resources:
  - title: "PostgreSQL wiki, Don't Do This"
    url: https://wiki.postgresql.org/wiki/Don%27t_Do_This
    kind: reference
    note: "The project's own list of things to avoid, which includes serial in favour of identity columns and is worth reading once in full."
  - title: "PostgreSQL pg_sequences view"
    url: https://www.postgresql.org/docs/18/view-pg-sequences.html
    kind: reference
    note: "One row per sequence with its last value, increment and bounds, which is where to look rather than selecting from the sequence itself."
---

## Three widths

```console runnable
$ psql -tAc "SELECT pg_column_size(1::smallint), pg_column_size(1::int), pg_column_size(1::bigint), pg_column_size(1::numeric)"
2|4|8|8
```

Two bytes, four, eight, and a `numeric` for comparison, which takes eight here and a different number for a different value because it is variable length:

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('int2','int4','int8','numeric') ORDER BY typlen"
numeric|-1
int2|2
int4|4
int8|8
```

A `typlen` of -1 means variable length. Those internal names are also the aliases you can write in SQL:

```console runnable
$ psql -tAc "SELECT pg_typeof(1::int2), pg_typeof(1::int4), pg_typeof(1::int8), pg_typeof(1::integer)"
smallint|integer|bigint|integer
```

Six spellings, three types. The documentation uses `smallint`, `integer` and `bigint`, the standard has those three and `int`, and the numbered forms are Postgres's own. Pick one spelling and keep to it.

The ranges are what actually decides the choice:

```console runnable
$ psql -tAc "SELECT (-32768)::smallint, 32767::smallint, (-2147483648)::int, 2147483647::int"
-32768|32767|-2147483648|2147483647
```

```console runnable
$ psql -tAc "SELECT (-9223372036854775808)::bigint, 9223372036854775807::bigint"
-9223372036854775808|9223372036854775807
```

Two billion sounds like a lot until it is a row count. An `integer` primary key on a table that takes a few thousand rows a second runs out in under a month, and the fix, once the column is full, is a rewrite of the table and every table that references it while nobody can write to any of them. Use `bigint` for anything that counts rows or identifies them, and `integer` for a quantity that has a real-world bound. `smallint` saves two bytes that the row's alignment will usually eat anyway, so reach for it only in a wide table of small numbers.

## Nothing wraps

```console runnable
$ psql -c "SELECT 2147483647::int + 1"
ERROR:  integer out of range
```

That is the whole behaviour at the limit, in every operation, in every one of the three widths. It is a hard error with no position attached, because the planner reached it while folding the constant, and it never silently becomes a negative number the way C would. Two of the three other engines in this course do something else, and the end of this lesson shows what.

## A generated key, the modern way

```console runnable
$ psql -c "CREATE TABLE t1 (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, n text)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO t1 (n) VALUES ('a'),('b')"
INSERT 0 2
```

```console runnable
$ psql -tAc "SELECT id, n FROM t1 ORDER BY id"
1|a
2|b
```

`GENERATED ALWAYS AS IDENTITY` is the standard's spelling, and `ALWAYS` means what it says:

```console runnable
$ psql -c "INSERT INTO t1 (id, n) VALUES (99,'c')"
ERROR:  cannot insert a non-DEFAULT value into column "id"
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
```

The HINT is the escape hatch, and it is deliberately wordy so that it shows up in a code review:

```console runnable
$ psql -c "INSERT INTO t1 (id, n) OVERRIDING SYSTEM VALUE VALUES (99,'c')"
INSERT 0 1
```

```console runnable
$ psql -tAc "SELECT id FROM t1 ORDER BY id"
1
2
99
```

That is the restore case, where a dump has to go back in with the keys it came out with. For everything else, the refusal is the point: an application that supplies its own key is an application that will eventually supply one that already exists.

The other form lets it through without a word:

```console runnable
$ psql -q -c "CREATE TABLE t2 (id int GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, n text)"
```

```console runnable
$ psql -c "INSERT INTO t2 (id, n) VALUES (5,'x')"
INSERT 0 1
```

```console runnable
$ psql -c "INSERT INTO t2 (n) VALUES ('y')"
INSERT 0 1
```

```console runnable
$ psql -tAc "SELECT id, n FROM t2 ORDER BY id"
1|y
5|x
```

Read that result carefully. The explicit 5 went in, and the generated value after it was 1, because the sequence behind the column knows nothing about values it did not hand out. Four more inserts and the fifth will collide with the row that is already there, and the error will arrive a long way from the insert that caused it. `BY DEFAULT` is for when a loader genuinely needs both behaviours, and `ALWAYS` is the default choice.

## The sequence behind the column

```console runnable
$ psql -tAc "SELECT pg_get_serial_sequence('t1','id')"
public.t1_id_seq
```

Despite the name, that function answers for an identity column as well as a serial one, and it is the right way to find the sequence rather than guessing at the name:

```console runnable
$ psql -tAc "SELECT last_value, increment_by FROM pg_sequences WHERE sequencename = 't1_id_seq'"
2|1
```

The sequence is not transactional, by design, because two sessions inserting at once must not block each other for a number. The consequence is gaps:

```console runnable
$ psql -q -c "BEGIN; INSERT INTO t2 (n) VALUES ('rolled'); ROLLBACK"
```

```console runnable
$ psql -c "INSERT INTO t2 (n) VALUES ('after')"
INSERT 0 1
```

```console runnable
$ psql -tAc "SELECT id, n FROM t2 ORDER BY id"
1|y
3|after
5|x
```

Value 2 was handed out to a transaction that rolled back, and it is gone. A generated key is unique and ascending; it is not a count, not a row number, and not dense. Any requirement that says the numbers must have no gaps is a requirement for something other than a sequence, and [[writing-data]] has the pattern for it.

Three functions read and advance a sequence directly:

```console runnable
$ psql -tAc "SELECT nextval('t2_id_seq'), currval('t2_id_seq'), lastval()"
4|4|4
```

`nextval` advances it, `currval` repeats what this session last got from that sequence, and `lastval` repeats what this session last got from any sequence. The last two are per-session, so they are safe to use right after an insert and useless for finding out what another session did. In practice `INSERT ... RETURNING id` is better than all three.

## Identity has options

```console runnable
$ psql -c "CREATE TABLE t4 (id bigint GENERATED ALWAYS AS IDENTITY (START WITH 100 INCREMENT BY 10) PRIMARY KEY, n text)"
CREATE TABLE
```

```console runnable
$ psql -q -c "INSERT INTO t4 (n) VALUES ('a'),('b')"
```

```console runnable
$ psql -tAc "SELECT id FROM t4 ORDER BY id"
100
110
```

Anything `CREATE SEQUENCE` accepts goes in those parentheses, including `MINVALUE`, `MAXVALUE`, `CACHE` and `CYCLE`. The column and its sequence are one object as far as the catalog is concerned, which is why this is refused:

```console runnable
$ psql -c "ALTER TABLE t4 ALTER COLUMN id DROP DEFAULT"
ERROR:  column "id" of relation "t4" is an identity column
HINT:  Use ALTER TABLE ... ALTER COLUMN ... DROP IDENTITY instead.
```

And why dropping the table takes the sequence with it:

```console runnable
$ psql -tAc "SELECT count(*) FROM pg_class WHERE relname = 't4_id_seq'"
1
```

```console runnable
$ psql -q -c "DROP TABLE t4"
```

```console runnable
$ psql -tAc "SELECT count(*) FROM pg_class WHERE relname = 't4_id_seq'"
0
```

The catalog records which of the two forms a column has in a single character:

```console runnable
$ psql -tAc "SELECT attname, attidentity FROM pg_attribute WHERE attrelid = 't2'::regclass AND attnum > 0"
id|d
n|
```

`a` for always, `d` for by default, and empty for a column that is not an identity at all.

## What serial does instead

```console runnable
$ psql -c "CREATE TABLE t3 (id serial PRIMARY KEY, n text)"
CREATE TABLE
```

`serial` is not a type. It is a macro that creates an `integer` column, creates a sequence, sets the column's default to draw from it, and makes the sequence owned by the column. The difference is visible immediately:

```console runnable
$ psql -tAc "SELECT column_name, column_default, is_identity FROM information_schema.columns WHERE table_name = 't3' ORDER BY ordinal_position"
id|nextval('t3_id_seq'::regclass)|NO
n||NO
```

```console runnable
$ psql -tAc "SELECT column_name, column_default, is_identity, identity_generation FROM information_schema.columns WHERE table_name = 't1' ORDER BY ordinal_position"
id||YES|ALWAYS
n||NO|
```

One is an ordinary column with a default; the other is an identity column. That matters for four reasons. It is a default, so anyone can write any value over it, including a null. It is not in the standard, so no other engine understands the word. Any tool that reads `information_schema` sees a column whose default mentions a sequence rather than a column that generates itself. And the default can be removed without removing anything else:

```console runnable
$ psql -q -c "ALTER TABLE t3 ALTER COLUMN id DROP DEFAULT"
```

```console runnable
$ psql -tAc "SELECT count(*) FROM pg_class WHERE relname = 't3_id_seq'"
1
```

```console runnable
$ psql -c "INSERT INTO t3 (n) VALUES ('z')"
ERROR:  null value in column "id" of relation "t3" violates not-null constraint
DETAIL:  Failing row contains (null, z).
```

The sequence is still there, the column is still not null because it is a primary key, and inserts have stopped. One statement did that, and the equivalent statement against an identity column is refused with a hint. There are also `smallserial` and `bigserial`, which expand the same way over the other two widths:

```console runnable
$ psql -q -c "CREATE TABLE t6 (a smallserial, b bigserial)"
```

```console runnable
$ psql -tAc "SELECT column_name, data_type, column_default FROM information_schema.columns WHERE table_name = 't6' ORDER BY ordinal_position"
a|smallint|nextval('t6_a_seq'::regclass)
b|bigint|nextval('t6_b_seq'::regclass)
```

Use identity in new tables. `serial` is in a great deal of existing SQL and in most tutorials, so recognising it matters more than writing it.

## Adding identity to a column that already exists

```console runnable
$ psql -q -c "CREATE TABLE t5 (id int, n text)" -c "INSERT INTO t5 VALUES (7,'x')"
```

```console runnable
$ psql -c "ALTER TABLE t5 ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY"
ERROR:  column "id" of relation "t5" must be declared NOT NULL before identity can be added
```

```console runnable
$ psql -q -c "ALTER TABLE t5 ALTER COLUMN id SET NOT NULL"
```

```console runnable
$ psql -c "ALTER TABLE t5 ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY"
ALTER TABLE
```

The new sequence starts at one, which is behind the data that is already in the column:

```console runnable
$ psql -c "INSERT INTO t5 (n) VALUES ('y')"
INSERT 0 1
```

```console runnable
$ psql -tAc "SELECT setval(pg_get_serial_sequence('t5','id'), (SELECT max(id) FROM t5))"
7
```

```console runnable
$ psql -c "INSERT INTO t5 (n) VALUES ('z')"
INSERT 0 1
```

```console runnable
$ psql -tAc "SELECT id, n FROM t5 ORDER BY id"
1|y
7|x
8|z
```

That `setval` line is the one to remember. After any load that supplied its own keys, from a dump, a migration or a copy, the sequence has to be moved past the data or the next insert will collide. [[loading-and-unloading-data]] does this at the end of every import.

## What the aggregates do to the width

```console runnable
$ psql -q -c "CREATE TABLE sizes (a smallint, b int, c bigint)" -c "INSERT INTO sizes VALUES (1,1,1)"
```

```console runnable
$ psql -tAc "SELECT pg_typeof(sum(a)), pg_typeof(sum(b)), pg_typeof(sum(c)), pg_typeof(avg(b)) FROM sizes"
bigint|bigint|numeric|numeric
```

Summing a `smallint` or an `integer` gives a `bigint`, so a total cannot overflow the column it came from. Summing a `bigint` gives a `numeric`, which has no limit at all and is slower. An average is always `numeric`, which is why `avg` of an integer column is not an integer. And the division of two integers stays an integer:

```console runnable
$ psql -tAc "SELECT 5 / 2, 5 % 2, pg_typeof(5 / 2), 5::numeric / 2"
2|1|integer|2.5000000000000000
```

## The other two engines

SQLite's `INTEGER PRIMARY KEY` is special: it is an alias for the hidden row id, so it generates keys with no sequence anywhere:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (id INTEGER PRIMARY KEY, n text); INSERT INTO t (n) VALUES ('a'),('b'); SELECT id, n FROM t; SELECT 9223372036854775807 + 1;"
1|a
2|b
9.22337203685478e+18
```

The last line is the thing to notice. At the top of its integer range SQLite converts to a floating point number and carries on, so a count that overflows there becomes approximate rather than failing. Postgres raises, and that is the better behaviour by a wide margin.

MySQL has `AUTO_INCREMENT`, one per table, which behaves like `BY DEFAULT` identity:

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS g; CREATE TABLE g (id int AUTO_INCREMENT PRIMARY KEY, n varchar(4)) ENGINE=InnoDB; INSERT INTO g (n) VALUES ('a'); START TRANSACTION; INSERT INTO g (n) VALUES ('b'); ROLLBACK; INSERT INTO g (n) VALUES ('c'); SELECT id, n FROM g"
1	a
3	c
```

The same gap after the same rollback, for the same reason. Its arithmetic does not overflow at the integer limit, though, because its literals are already the wider type:

```console runnable
$ mysql learner -N -B -e "SELECT 2147483647 + 1"
2147483648
```

```quiz
id: int-which-width
question: Which width should a primary key on a table that will grow be?
options:
  - text: bigint, because widening the column later rewrites the table and every table that references it
    correct: true
  - integer, because eight bytes per row is wasteful and two billion is plenty
  - smallint, with a second column for the overflow
  - numeric, because it has no limit at all
explain: Four bytes a row is a real cost in a very large table, and it is small against an outage. numeric would also never overflow, and it is variable length, slower to compare and a poor fit for an index.
```

```quiz
id: int-identity-always
question: What does GENERATED ALWAYS AS IDENTITY refuse that GENERATED BY DEFAULT allows?
options:
  - text: An insert that supplies its own value for the column, unless the statement says OVERRIDING SYSTEM VALUE
    correct: true
  - An update to the column
  - An insert that omits the column
  - A null in the column
explain: BY DEFAULT accepts the value silently and leaves the sequence behind the data, which is how a collision arrives several inserts later. ALWAYS is the better default, and the override exists for restoring a dump.
```

```quiz
id: int-sequence-gaps
question: A transaction inserted a row and rolled back. Why is the number it used gone for good?
options:
  - text: A sequence is deliberately not transactional, so that two sessions asking for a number at once do not block each other
    correct: true
  - Because the rollback failed to run
  - Because the sequence is cached in the session and the cache was discarded
  - Because the row was written and then deleted, leaving the number used
explain: A generated key is unique and ascending, not dense. A requirement for numbers with no gaps is a requirement for something other than a sequence.
```

```quiz
id: int-serial-drop-default
question: "What does `ALTER TABLE t ALTER COLUMN id DROP DEFAULT` do to a serial column, and to an identity column?"
options:
  - text: It silently stops the serial column generating values, and it is refused on the identity column with a hint
    correct: true
  - It drops the sequence in both cases
  - It is refused in both cases
  - It converts the serial column to an identity column
explain: The serial column is an ordinary column with a default, so removing the default is an ordinary operation that leaves inserts failing on the not-null constraint. The identity column is one object with its sequence, so the server points you at DROP IDENTITY.
```

```mistakes
- **An integer primary key on a table that grows.** Widening it later rewrites the table and its references while nobody can write.
- **Expecting an overflow to wrap.** It raises, in every width and every operation.
- **Using BY DEFAULT identity and inserting your own keys.** The sequence does not learn about them, and the collision comes later.
- **Forgetting setval after a load.** Any import that supplied its own keys leaves the sequence behind the data.
- **Reading currval to find out what another session inserted.** Both currval and lastval are per-session. Use INSERT ... RETURNING.
- **Treating a generated key as a count.** Rolled-back transactions leave gaps, permanently.
- **Writing serial in new tables.** It is not in the standard, it is a default rather than a generated column, and it can be removed with one statement that leaves the table unwritable.
```

## Practice

```task
id: int-the-three-widths
title: Three widths, three limits
goal: |
  The button below empties the working folder. No table is needed.

  Write three files, as bare lines:

  - `sizes.txt`: one line, the storage in bytes of the value 1 as a smallint, an integer, a bigint and a numeric, pipe separated in that order.
  - `limits.txt`: one line, the largest value each of the three integer widths can hold, pipe separated from narrowest to widest.
  - `over.txt`: the first line of what the server says when one is added to the largest integer.
folder: /home/learner/lab/data-types/widths
setup: |
  mkdir -p /home/learner/lab/data-types/widths
  rm -f /home/learner/lab/data-types/widths/*.txt
hints:
  - 'pg_column_size takes any value and answers how many bytes it occupies.'
  - 'The limits can be written as literals and cast, and a literal that does not fit the type it is cast to will raise rather than print.'
  - 'The error goes to standard error, so the redirection has to take both streams.'
checks:
  - name: The three widths are two, four and eight bytes
    run: cd /home/learner/lab/data-types/widths && test -s sizes.txt && cat sizes.txt
    expect: "2|4|8|8"
  - name: The limits are the ones the type system enforces
    run: cd /home/learner/lab/data-types/widths && test -s limits.txt && test "$(cat limits.txt)" = "$(psql -tAc "SELECT 32767::smallint, 2147483647::int, 9223372036854775807::bigint")" && cat limits.txt
    expect: "32767|2147483647|9223372036854775807"
  - name: One past the limit is an error and not a negative number
    run: cd /home/learner/lab/data-types/widths && test -s over.txt && head -1 over.txt
    expect: "ERROR:  integer out of range"
solution: |
  cd ~/lab/data-types/widths
  psql -tAc "SELECT pg_column_size(1::smallint), pg_column_size(1::int), pg_column_size(1::bigint), pg_column_size(1::numeric)" > sizes.txt
  psql -tAc "SELECT 32767::smallint, 2147483647::int, 9223372036854775807::bigint" > limits.txt
  psql -c "SELECT 2147483647::int + 1" > over.txt 2>&1
  cat sizes.txt limits.txt over.txt
```

```task
id: int-identity-and-the-override
title: The key the application may not choose
goal: |
  The button below empties a second folder and drops any table called `items`.

  - Create `items (id, n)` where `id` is a `bigint` that always generates its own value and is the primary key, and `n` is text.
  - Insert two rows, `a` and `b`, supplying only the name.
  - `refused.txt`: the first line of what the server says to `INSERT INTO items (id, n) VALUES (99,'c')`.
  - Then get that same row in, keeping its id, with the clause the server's hint names.
  - `rows.txt`: every row, as `id|n`, in id order.
  - `catalog.txt`: one line, the one-character code the catalog records for that column's identity, read from `pg_attribute`.
folder: /home/learner/lab/data-types/identity
setup: |
  mkdir -p /home/learner/lab/data-types/identity
  rm -f /home/learner/lab/data-types/identity/*.txt
  psql -q -c "DROP TABLE IF EXISTS items CASCADE"
hints:
  - 'The standard spelling is GENERATED ALWAYS AS IDENTITY, written where a default would go.'
  - 'The refusal names the clause that overrides it, and the clause goes between the column list and the VALUES keyword.'
  - 'pg_attribute has a column called attidentity, and the rows for a table are found through its attrelid matching the table name cast to regclass.'
checks:
  - name: The column generates its own value and refuses one from outside
    run: psql -tAc "SELECT is_identity, identity_generation, data_type FROM information_schema.columns WHERE table_name = 'items' AND column_name = 'id'"
    expect: "YES|ALWAYS|bigint"
  - name: The plain insert was refused
    run: cd /home/learner/lab/data-types/identity && test -s refused.txt && head -1 refused.txt
    expect: 'ERROR:  cannot insert a non-DEFAULT value into column "id"'
  - name: The override got the row in with its own id
    run: cd /home/learner/lab/data-types/identity && test -s rows.txt && test "$(cat rows.txt)" = "$(psql -tAc "SELECT id, n FROM items ORDER BY id")" && cat rows.txt
    expect: |
      1|a
      2|b
      99|c
  - name: The catalog says always
    run: cd /home/learner/lab/data-types/identity && test -s catalog.txt && cat catalog.txt
    expect: "a"
solution: |
  cd ~/lab/data-types/identity
  psql -c "CREATE TABLE items (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, n text)"
  psql -c "INSERT INTO items (n) VALUES ('a'),('b')"
  psql -c "INSERT INTO items (id, n) VALUES (99,'c')" > refused.txt 2>&1
  psql -c "INSERT INTO items (id, n) OVERRIDING SYSTEM VALUE VALUES (99,'c')"
  psql -tAc "SELECT id, n FROM items ORDER BY id" > rows.txt
  psql -tAc "SELECT attidentity FROM pg_attribute WHERE attrelid = 'items'::regclass AND attname = 'id'" > catalog.txt
  cat refused.txt rows.txt catalog.txt
```

```task
id: int-the-sequence-after-a-load
title: The sequence that is behind the data
goal: |
  The button below empties a third folder and creates `loaded (id int NOT NULL PRIMARY KEY, n text)` with three rows whose ids are 10, 11 and 12, as a load from somewhere else would have left it.

  - Turn `id` into an identity column that still accepts a value from outside, without dropping or recreating the table.
  - `first.txt`: one line, the id of a row inserted straight afterwards giving only the name `a`, which will not be what the application expects.
  - Move the sequence past the data that is already there, using the table's own maximum rather than a number typed in.
  - `second.txt`: one line, the id of a row inserted after that, giving only the name `b`.
  - `seq.txt`: one line, the name of the sequence behind the column, as the server reports it.
folder: /home/learner/lab/data-types/after-load
setup: |
  mkdir -p /home/learner/lab/data-types/after-load
  rm -f /home/learner/lab/data-types/after-load/*.txt
  psql -q -c "DROP TABLE IF EXISTS loaded CASCADE" \
    -c "CREATE TABLE loaded (id int NOT NULL PRIMARY KEY, n text)" \
    -c "INSERT INTO loaded VALUES (10,'x'),(11,'y'),(12,'z')"
hints:
  - 'ALTER TABLE ... ALTER COLUMN ... ADD GENERATED BY DEFAULT AS IDENTITY adds one to a column that already exists, and the column has to be NOT NULL first, which this one already is.'
  - 'A new sequence starts at one, whatever is already in the column.'
  - 'setval takes the sequence and a value, and pg_get_serial_sequence finds the name of the sequence for a column.'
  - 'An insert can report the id it generated with a RETURNING clause, and the -q flag keeps psql from printing the INSERT tag above it.'
checks:
  - name: The column generates values and still accepts them
    run: psql -tAc "SELECT is_identity, identity_generation FROM information_schema.columns WHERE table_name = 'loaded' AND column_name = 'id'"
    expect: "YES|BY DEFAULT"
  - name: The first generated id was behind the data
    run: cd /home/learner/lab/data-types/after-load && test -s first.txt && head -1 first.txt
    expect: "1"
  - name: After setval the generated id is past the data
    run: cd /home/learner/lab/data-types/after-load && test -s second.txt && head -1 second.txt
    expect: "13"
  - name: The sequence was found rather than guessed
    run: cd /home/learner/lab/data-types/after-load && test -s seq.txt && test "$(cat seq.txt)" = "$(psql -tAc "SELECT pg_get_serial_sequence('loaded','id')")" && cat seq.txt
    expect: "public.loaded_id_seq"
solution: |
  cd ~/lab/data-types/after-load
  psql -c "ALTER TABLE loaded ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY"
  psql -q -tAc "INSERT INTO loaded (n) VALUES ('a') RETURNING id" > first.txt
  psql -q -tAc "SELECT setval(pg_get_serial_sequence('loaded','id'), (SELECT max(id) FROM loaded))"
  psql -q -tAc "INSERT INTO loaded (n) VALUES ('b') RETURNING id" > second.txt
  psql -tAc "SELECT pg_get_serial_sequence('loaded','id')" > seq.txt
  cat first.txt second.txt seq.txt
```
