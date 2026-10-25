---
id: defaults-and-identity
title: "Defaults and identity"
summary: "A DEFAULT is an expression the server keeps as text and runs once per row at insert time, which is why now() and clock_timestamp() behave differently and why replacing a function changes every future default. Identity columns, the two kinds and the refusal that separates them, the sequence underneath, the serial spelling they replaced, and the missing value that lets a new column with a default skip the rewrite."
minutes: 30
objectives:
  - Attach a DEFAULT to a column and find the expression the server stored for it
  - Say which of an omitted column, the DEFAULT keyword and an explicit NULL takes the default
  - Show that the expression runs once per row at insert time, not when the table was created
  - Declare an identity column and explain what GENERATED ALWAYS refuses
  - Read the sequence behind an identity, restart it and watch it fall behind
  - Add a column with a default without rewriting the table
sources:
  - title: "PostgreSQL default values"
    url: https://www.postgresql.org/docs/18/ddl-default.html
  - title: "PostgreSQL identity columns"
    url: https://www.postgresql.org/docs/18/sql-createtable.html#SQL-CREATETABLE-PARMS-GENERATED-IDENTITY
resources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
  - title: "PostgreSQL pg_attrdef"
    url: https://www.postgresql.org/docs/18/catalog-pg-attrdef.html
    kind: reference
  - title: "MySQL data type default values"
    url: https://dev.mysql.com/doc/refman/8.4/en/data-type-defaults.html
    kind: reference
---

A column with no default has one anyway: null. A `DEFAULT` clause replaces that with an expression
of your choosing, and an identity column goes further and generates the value from a counter the
server owns. Both are small clauses with exact rules, and almost every surprise they produce comes
from the same two facts: a default is stored as an expression rather than a value, and it is only
consulted when the insert does not mention the column at all.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS note CASCADE"
$ psql -c "CREATE TABLE note (id int, body text DEFAULT 'empty', made date DEFAULT current_date, n int DEFAULT 0)"
CREATE TABLE
```

The describe output has a `Default` column that has been empty in every table so far:

```console runnable
$ psql -c "\d note"
                   Table "public.note"
 Column |  Type   | Collation | Nullable |    Default    
--------+---------+-----------+----------+---------------
 id     | integer |           |          | 
 body   | text    |           |          | 'empty'::text
 made   | date    |           |          | CURRENT_DATE
 n      | integer |           |          | 0

```

Three things to notice before going further. `id` has no default, so its cell is blank, and the
column will take null when an insert leaves it out. The default for `body` came back as
`'empty'::text` rather than as `'empty'` — the server parsed the literal, resolved its type, and
printed the result back. And `current_date` came back as `CURRENT_DATE`: it was not evaluated, it
was stored.

## Where the server keeps it

Defaults do not live in `pg_attribute` with the rest of the column definition. They live in
`pg_attrdef`, keyed by the table oid and the column number, and `pg_attribute` only carries a flag
saying whether a row is there to find:

```console runnable
$ psql -c "select a.attnum, a.attname, a.atthasdef, pg_get_expr(d.adbin, d.adrelid) as default_expr from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 'note'::regclass and a.attnum > 0 order by a.attnum"
 attnum | attname | atthasdef | default_expr  
--------+---------+-----------+---------------
      1 | id      | f         | 
      2 | body    | t         | 'empty'::text
      3 | made    | t         | CURRENT_DATE
      4 | n       | t         | 0
(4 rows)
```

`adbin` is the parsed expression tree, stored in an internal form that is unreadable on its own;
`pg_get_expr` turns it back into SQL text. That is the same function the describe command calls,
which is why the two agree exactly. The left join is what makes the `id` row appear at all — there
is no `pg_attrdef` row for a column without a default.

## The three ways a column takes its default

An insert that does not mention the column takes the default:

```console runnable
$ psql -q -c "INSERT INTO note (id) VALUES (1)"
$ psql -c "select * from note"
 id | body  |    made    | n 
----+-------+------------+---
  1 | empty | 2026-10-25 | 0
(1 row)
```

So does an insert that mentions the column and gives the `DEFAULT` keyword as its value. An insert
that gives `NULL` does not: null is a value, it is being supplied on purpose, and the default is
never consulted.

```console runnable
$ psql -q -c "INSERT INTO note (id, body, n) VALUES (2, DEFAULT, DEFAULT)"
$ psql -q -c "INSERT INTO note (id, body, n) VALUES (3, NULL, NULL)"
$ psql -c "select id, body, n from note order by id"
 id | body  | n 
----+-------+---
  1 | empty | 0
  2 | empty | 0
  3 |       |  
(3 rows)
```

Row 3 is the one to remember. Nothing was rejected and no warning was printed; the two columns are
simply null, because that is what the statement asked for. A client library that helpfully converts
a missing field to `NULL` before sending the insert has turned every default in the table off.

`INSERT ... DEFAULT VALUES` names no columns at all and takes every default there is:

```console runnable
$ psql -q -c "INSERT INTO note DEFAULT VALUES"
$ psql -c "select id, body, made, n from note order by id nulls last"
 id | body  |    made    | n 
----+-------+------------+---
  1 | empty | 2026-10-25 | 0
  2 | empty | 2026-10-25 | 0
  3 |       | 2026-10-25 |  
    | empty | 2026-10-25 | 0
(4 rows)
```

The fourth row has a null `id`, because `id` has no default and the statement supplied nothing. The
other three columns took theirs.

## The expression runs once per row, at insert time

`CURRENT_DATE` sitting in the catalog is the proof that nothing was evaluated when the table was
created. To see when it is evaluated, use two expressions that change every time they are called:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tick CASCADE"
$ psql -q -c "CREATE TABLE tick (a int, t timestamptz DEFAULT clock_timestamp(), r double precision DEFAULT random())"
$ psql -q -c "INSERT INTO tick (a) VALUES (1)"
$ psql -q -c "INSERT INTO tick (a) VALUES (2)"
$ psql -tA -F '|' -c "select count(distinct t), count(distinct r) from tick"
2|2
```

Two rows, two different timestamps, two different random numbers. The expression was called once
for each row. And the catalog still holds the call, not either result:

```console runnable
$ psql -tA -c "select pg_get_expr(adbin, adrelid) from pg_attrdef d join pg_class c on c.oid = d.adrelid where c.relname = 'tick' order by adnum"
clock_timestamp()
random()
```

That distinction matters most for the timestamp functions, because they do not all mean the same
moment. `now()` and `current_timestamp` are the time the transaction started and are frozen for its
whole life; `clock_timestamp()` is read from the clock at the moment of the call. Insert two rows in
one transaction with a third of a second between them and both defaults are visible at once:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS stamp CASCADE"
$ psql -q -c "CREATE TABLE stamp (a int, tx timestamptz DEFAULT now(), ct timestamptz DEFAULT clock_timestamp())"
$ psql -q -o /dev/null -c "BEGIN; INSERT INTO stamp (a) VALUES (1); SELECT pg_sleep(0.3); INSERT INTO stamp (a) VALUES (2); COMMIT;"
$ psql -tA -F '|' -c "select count(distinct tx) as tx_values, count(distinct ct) as ct_values from stamp"
1|2
$ psql -tA -c "select (max(ct) - min(ct)) > interval '0.2 second' as ct_moved from stamp"
t
```

The `-o /dev/null` sends result rows to a file instead of the terminal, which is how the sleep's one
empty row is kept out of the way; without it the block would print a `pg_sleep` header and nothing
under it. One transaction timestamp shared by both rows, two clock timestamps a third of a second
apart. If you want every row in a batch to carry the same stamp, `now()` is the one that promises
it.

## The expression is resolved when it runs, not when you wrote it

A default that calls a function stores the call. Replace the function and every insert after that
point gets the new behaviour, with no change to the table:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fn CASCADE"
$ psql -q -c "CREATE FUNCTION label() RETURNS text AS 'SELECT ''first''' LANGUAGE sql"
$ psql -q -c "CREATE TABLE fn (a int, l text DEFAULT label())"
$ psql -q -c "INSERT INTO fn (a) VALUES (1)"
$ psql -q -c "CREATE OR REPLACE FUNCTION label() RETURNS text AS 'SELECT ''second''' LANGUAGE sql"
$ psql -q -c "INSERT INTO fn (a) VALUES (2)"
$ psql -tA -F '|' -c "select a, l from fn order by a"
1|first
2|second
$ psql -tA -c "select pg_get_expr(adbin, adrelid) from pg_attrdef where adrelid = 'fn'::regclass"
label()
```

Rows already written keep what they were given — a default is applied at insert, never retroactively
— but the stored expression is `label()`, and `label()` means whatever the function means today.

## Putting a row back to its default

`UPDATE` accepts the same `DEFAULT` keyword, which re-runs the expression for the row being updated:

```console runnable
$ psql -q -c "UPDATE fn SET l = DEFAULT WHERE a = 1"
$ psql -tA -F '|' -c "select a, l from fn order by a"
1|second
2|second
$ psql -q -c "DROP TABLE fn CASCADE"
$ psql -q -c "DROP FUNCTION label()"
```

Row 1 was written when the function said `first` and now says `second`, which is the clearest
demonstration there is that the default is a live expression. On a column with no default, the same
update succeeds and writes null, because null is the default when there is no other:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nd CASCADE"
$ psql -q -c "CREATE TABLE nd (a int, b int)"
$ psql -q -c "INSERT INTO nd VALUES (1, 5)"
$ psql -c "UPDATE nd SET b = DEFAULT"
UPDATE 1
$ psql -tA -F '|' -c "select a, b from nd"
1|
```

## What a default cannot be

The expression is evaluated for one row in isolation, with no access to the rest of that row, so it
cannot mention another column:

```console runnable
$ psql -c "CREATE TABLE bad (a int, b int DEFAULT a + 1)"
ERROR:  cannot use column reference in DEFAULT expression
LINE 1: CREATE TABLE bad (a int, b int DEFAULT a + 1)
                                               ^
```

That is what the `generated-columns` lesson in this module is for. Nor can it be a value the column
could never hold — the literal is cast at create time, and a cast that fails fails the statement:

```console runnable
$ psql -c "CREATE TABLE bad (a int DEFAULT 'x')"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: CREATE TABLE bad (a int DEFAULT 'x')
                                        ^
```

A literal that does cast is accepted and stored in the column's own type, so `DEFAULT '5'` on an
`int` column becomes the number 5, not the string:

```console runnable
$ psql -q -c "CREATE TABLE ok1 (a int DEFAULT '5')"
$ psql -tA -c "select pg_get_expr(adbin, adrelid) from pg_attrdef d join pg_class c on c.oid = d.adrelid where c.relname = 'ok1'"
5
$ psql -q -c "DROP TABLE ok1"
```

And a column gets one default, not a list:

```console runnable
$ psql -c "CREATE TABLE two_def (a int DEFAULT 1 DEFAULT 2)"
ERROR:  multiple default values specified for column "a" of table "two_def"
LINE 1: CREATE TABLE two_def (a int DEFAULT 1 DEFAULT 2)
                                              ^
```

One more context refuses the keyword outright. `DEFAULT` is a part of the `VALUES` syntax, not an
expression, so it cannot appear in the select list of an `INSERT ... SELECT`:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ds CASCADE"
$ psql -q -c "CREATE TABLE ds (a int, b int DEFAULT 7)"
$ psql -c "INSERT INTO ds SELECT 1, DEFAULT"
ERROR:  DEFAULT is not allowed in this context
LINE 1: INSERT INTO ds SELECT 1, DEFAULT
                                 ^
$ psql -c "INSERT INTO ds (a) SELECT 1"
INSERT 0 1
$ psql -tA -F '|' -c "select a, b from ds"
1|7
```

Leaving the column out of the column list is how a select-driven insert takes a default.

## Adding and removing a default later

A default is not part of the column's type, so it can be attached and detached at any time with no
effect on the rows already there:

```console runnable
$ psql -c "ALTER TABLE note ALTER COLUMN n SET DEFAULT 99"
ALTER TABLE
$ psql -q -c "INSERT INTO note (id) VALUES (5)"
$ psql -c "select id, n from note order by id nulls last"
 id | n  
----+----
  1 |  0
  2 |  0
  3 |   
  5 | 99
    |  0
(5 rows)
```

The three rows inserted under the old default still read 0. Only the new row saw 99. `DROP DEFAULT`
is the reverse, and puts the column back to taking null:

```console runnable
$ psql -c "ALTER TABLE note ALTER COLUMN n DROP DEFAULT"
ALTER TABLE
$ psql -q -c "INSERT INTO note (id) VALUES (6)"
$ psql -tA -F '|' -c "select id, coalesce(n::text, 'null') from note where id in (5,6) order by id"
5|99
6|null
```

Both statements are catalog-only: they insert, update or delete one `pg_attrdef` row and touch no
table data at all, which is why they finish instantly on a table of any size. The describe output
now shows an empty cell for `n` again:

```console runnable
$ psql -c "\d note"
                   Table "public.note"
 Column |  Type   | Collation | Nullable |    Default    
--------+---------+-----------+----------+---------------
 id     | integer |           |          | 
 body   | text    |           |          | 'empty'::text
 made   | date    |           |          | CURRENT_DATE
 n      | integer |           |          | 

```

## Adding a column with a default, without rewriting the table

`ADD COLUMN` is the interesting case. Every existing row is missing the new column, and the obvious
implementation is to rewrite the whole table filling it in. PostgreSQL avoids that when the default
is not volatile: it stores the computed value once, in the catalog, as the column's missing value,
and any row older than the column reads that value instead.

Build a table of a thousand rows and note its file number:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mm CASCADE"
$ psql -q -c "CREATE TABLE mm (a int)"
$ psql -q -c "INSERT INTO mm SELECT g FROM generate_series(1,1000) g"
$ B=$(psql -tAc "select relfilenode from pg_class where relname = 'mm'")
```

`relfilenode` is the number of the file the table's rows live in, and a rewrite gives the table a new
one. Keeping it in a shell variable lets the next query compare against it, which is better than
reading two numbers off the screen:

```console runnable
$ psql -q -c "ALTER TABLE mm ADD COLUMN tag text DEFAULT 'new'"
$ psql -tA -F '|' -c "select relfilenode = $B as same_file, pg_relation_size('mm') as bytes from pg_class where relname = 'mm'"
t|40960
```

Same file, same forty kilobytes: a thousand rows gained a column and not one of them was touched.
The value went into `pg_attribute` instead:

```console runnable
$ psql -c "select attname, atthasmissing, attmissingval from pg_attribute where attrelid = 'mm'::regclass and attnum > 0 order by attnum"
 attname | atthasmissing | attmissingval 
---------+---------------+---------------
 a       | f             | 
 tag     | t             | {new}
(2 rows)
```

`attmissingval` is a one-element array holding the value to use, and `atthasmissing` says there is
one. The rows still read correctly:

```console runnable
$ psql -tA -F '|' -c "select count(*), count(*) filter (where tag = 'new') from mm"
1000|1000
```

A volatile default cannot work that way, because every row needs its own value. Add one and the
table is rewritten:

```console runnable
$ psql -q -c "ALTER TABLE mm ADD COLUMN r double precision DEFAULT random()"
$ psql -tA -F '|' -c "select relfilenode = $B as same_file, pg_relation_size('mm') as bytes from pg_class where relname = 'mm'"
f|65536
$ psql -tA -F '|' -c "select count(distinct tag), count(distinct r) from mm"
1|1000
```

A new file, a bigger one, and a thousand distinct random numbers. The rewrite also materialised the
`tag` column into every row, so the missing value is no longer needed:

```console runnable
$ psql -c "select attname, atthasmissing from pg_attribute where attrelid = 'mm'::regclass and attnum > 0 order by attnum"
 attname | atthasmissing 
---------+---------------
 a       | f
 tag     | f
 r       | f
(3 rows)
```

Dropping the default does not undo a missing value. The default is what new inserts use; the missing
value is what old rows read, and the two are independent:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mv2 CASCADE"
$ psql -q -c "CREATE TABLE mv2 (a int)"
$ psql -q -c "INSERT INTO mv2 SELECT g FROM generate_series(1,100) g"
$ psql -q -c "ALTER TABLE mv2 ADD COLUMN tag text DEFAULT 'old'"
$ psql -q -c "ALTER TABLE mv2 ALTER COLUMN tag DROP DEFAULT"
$ psql -tA -F '|' -c "select atthasmissing, attmissingval from pg_attribute where attrelid = 'mv2'::regclass and attname = 'tag'"
t|{old}
$ psql -q -c "INSERT INTO mv2 (a) VALUES (999)"
$ psql -tA -F '|' -c "select coalesce(tag, 'null'), count(*) from mv2 group by tag order by tag nulls last"
old|100
null|1
```

A hundred rows that predate the column read `old`; the one row inserted after the default was
dropped is null.

A default is also the only way to add a `NOT NULL` column to a table that already has rows, because
without one every existing row would violate the constraint on the spot. The constraint itself is
the subject of [[constraints]]; here it is only the reason the default is required:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS anc CASCADE"
$ psql -q -c "CREATE TABLE anc (a int)"
$ psql -q -c "INSERT INTO anc VALUES (1)"
$ psql -c "ALTER TABLE anc ADD COLUMN b int NOT NULL"
ERROR:  column "b" of relation "anc" contains null values
$ psql -c "ALTER TABLE anc ADD COLUMN b int NOT NULL DEFAULT 0"
ALTER TABLE
$ psql -tA -F '|' -c "select a, b from anc"
1|0
```

## Identity columns

A default of `0` or `'empty'` is the same for every row. A key has to be different for every row,
and that needs a counter the server keeps on the side. `GENERATED ALWAYS AS IDENTITY` declares one:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS al CASCADE"
$ psql -c "CREATE TABLE al (id int GENERATED ALWAYS AS IDENTITY, label text)"
CREATE TABLE
$ psql -c "\d al"
                           Table "public.al"
 Column |  Type   | Collation | Nullable |           Default            
--------+---------+-----------+----------+------------------------------
 id     | integer |           | not null | generated always as identity
 label  | text    |           |          | 

```

Two things came with the clause that were not asked for: the column is `not null`, and the `Default`
cell says `generated always as identity` rather than an expression. Inserts leave the column out:

```console runnable
$ psql -q -c "INSERT INTO al (label) VALUES ('a')" -c "INSERT INTO al (label) VALUES ('b')"
$ psql -c "select * from al order by id"
 id | label 
----+-------
  1 | a
  2 | b
(2 rows)
```

`ALWAYS` is a promise that the server decides, and it is enforced:

```console runnable
$ psql -c "INSERT INTO al (id, label) VALUES (50, 'c')"
ERROR:  cannot insert a non-DEFAULT value into column "id"
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
```

The hint is the escape, and it is deliberately verbose — a loader restoring a dump needs it, and
ordinary application code should never say it:

```console runnable
$ psql -c "INSERT INTO al (id, label) OVERRIDING SYSTEM VALUE VALUES (50, 'c')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, label from al order by id"
1|a
2|b
50|c
```

## The other kind, and what it costs

`GENERATED BY DEFAULT AS IDENTITY` generates a value when the insert leaves the column out, and
accepts one when the insert supplies it. No error, no keyword:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS bd CASCADE"
$ psql -q -c "CREATE TABLE bd (id int GENERATED BY DEFAULT AS IDENTITY, label text)"
$ psql -q -c "INSERT INTO bd (label) VALUES ('a')"
$ psql -c "INSERT INTO bd (id, label) VALUES (50, 'b')"
INSERT 0 1
$ psql -q -c "INSERT INTO bd (label) VALUES ('c')"
$ psql -tA -F '|' -c "select id, label from bd order by id"
1|a
2|c
50|b
```

Row `c` got 2, not 51. The supplied 50 went into the table without going through the counter, so the
counter never learned about it, and it will keep handing out 3, 4, 5 until it reaches 50 again. With
a primary key on the column, that is a collision waiting to happen:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS beh CASCADE"
$ psql -q -c "CREATE TABLE beh (id int GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, label text)"
$ psql -q -c "INSERT INTO beh (id, label) VALUES (1, 'manual')"
$ psql -c "INSERT INTO beh (label) VALUES ('auto')"
ERROR:  duplicate key value violates unique constraint "beh_pkey"
DETAIL:  Key (id)=(1) already exists.
```

One manual insert of the value 1 was enough to break the next automatic one. This is the whole
argument for `ALWAYS`: it is not stricter for its own sake, it stops the counter and the table from
disagreeing. `BY DEFAULT` has its own override in the opposite direction, which throws your value
away and uses the counter anyway:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ov CASCADE"
$ psql -q -c "CREATE TABLE ov (id int GENERATED BY DEFAULT AS IDENTITY, label text)"
$ psql -c "INSERT INTO ov (id, label) OVERRIDING USER VALUE VALUES (900, 'ignored')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, label from ov"
1|ignored
```

## The counter underneath

The counter is not a hidden field on the table. It is an ordinary sequence object, created with the
table, named after the table and column, and findable:

```console runnable
$ psql -tA -F '|' -c "select pg_get_serial_sequence('al','id'), pg_get_serial_sequence('bd','id')"
public.al_id_seq|public.bd_id_seq
$ psql -c "select sequencename, data_type, start_value, increment_by, last_value from pg_sequences where sequencename like 'al_%' or sequencename like 'bd_%' order by sequencename"
 sequencename | data_type | start_value | increment_by | last_value 
--------------+-----------+-------------+--------------+------------
 al_id_seq    | integer   |           1 |            1 |          2
 bd_id_seq    | integer   |           1 |            1 |          2
(2 rows)
```

Both say 2, and both tables contain a 50 that the counter never issued. `data_type` is `integer`
because the columns are `int`; declaring the column `bigint` gets a `bigint` sequence, which is the
usual choice for a table expected to outgrow two billion rows.

The sequence belongs to the column. `pg_depend` records that as an internal dependency, which is
stronger than the dependency a plain default gets, and it makes the sequence un-droppable on its
own:

```console runnable
$ psql -c "DROP SEQUENCE al_id_seq"
ERROR:  cannot drop sequence al_id_seq because column id of table al requires it
HINT:  You can drop column id of table al instead.
```

The error names the column rather than suggesting `CASCADE`, because there is no sensible cascade: a
`GENERATED ALWAYS` column with no sequence could not produce a value for the next insert.

## Restarting, and the numbers that go missing

`ALTER TABLE ... ALTER COLUMN ... RESTART WITH` moves the counter. It does not look at the table, so
it is the caller's job to pick a number that will not collide:

```console runnable
$ psql -c "ALTER TABLE al ALTER COLUMN id RESTART WITH 100"
ALTER TABLE
$ psql -q -c "INSERT INTO al (label) VALUES ('d')"
$ psql -tA -F '|' -c "select id, label from al order by id"
1|a
2|b
50|c
100|d
```

Numbers go missing in normal use, and not only from restarts. A sequence hands out a value and keeps
no memory of whether the transaction that took it committed:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS gap CASCADE"
$ psql -q -c "CREATE TABLE gap (id int GENERATED ALWAYS AS IDENTITY, a int)"
$ psql -q -c "INSERT INTO gap (a) VALUES (1)"
$ psql -c "BEGIN; INSERT INTO gap (a) VALUES (2); ROLLBACK;"
BEGIN
INSERT 0 1
ROLLBACK
$ psql -q -c "INSERT INTO gap (a) VALUES (3)"
$ psql -tA -F '|' -c "select id, a from gap order by id"
1|1
3|3
```

The row with 2 was rolled back and the number 2 went with it, permanently. An identity column
promises values that are unique and increasing, never values without gaps. The `sequences` lesson in
this module takes that apart; what matters here is not to build anything on the assumption of a
contiguous range.

`TRUNCATE` is the one statement that can put the counter back, and only when asked:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS rs CASCADE"
$ psql -q -c "CREATE TABLE rs (id int GENERATED ALWAYS AS IDENTITY (START WITH 50), a int)"
$ psql -q -c "INSERT INTO rs (a) VALUES (1)" -c "INSERT INTO rs (a) VALUES (2)"
$ psql -q -c "TRUNCATE rs RESTART IDENTITY"
$ psql -q -c "INSERT INTO rs (a) VALUES (9)"
$ psql -tA -F '|' -c "select id, a from rs"
50|9
$ psql -q -c "DROP TABLE IF EXISTS rs2 CASCADE"
$ psql -q -c "CREATE TABLE rs2 (id int GENERATED ALWAYS AS IDENTITY, a int)"
$ psql -q -c "INSERT INTO rs2 (a) VALUES (1)" -c "INSERT INTO rs2 (a) VALUES (2)"
$ psql -q -c "TRUNCATE rs2"
$ psql -q -c "INSERT INTO rs2 (a) VALUES (9)"
$ psql -tA -F '|' -c "select id, a from rs2"
3|9
```

An empty table whose next id is 3 is correct, not broken. `RESTART IDENTITY` is the opt-in.

The `START WITH 50` above is one of the sequence options the identity clause accepts, and
`INCREMENT BY` is the other one worth knowing:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS si CASCADE"
$ psql -c "CREATE TABLE si (id int GENERATED ALWAYS AS IDENTITY (START WITH 100 INCREMENT BY 10), a text)"
CREATE TABLE
$ psql -q -c "INSERT INTO si (a) VALUES ('x')" -c "INSERT INTO si (a) VALUES ('y')"
$ psql -tA -F '|' -c "select id, a from si order by id"
100|x
110|y
```

The describe output does not mention either of them:

```console runnable
$ psql -c "\d si"
                           Table "public.si"
 Column |  Type   | Collation | Nullable |           Default            
--------+---------+-----------+----------+------------------------------
 id     | integer |           | not null | generated always as identity
 a      | text    |           |          | 

```

`information_schema.columns` does, under names from the SQL standard:

```console runnable
$ psql -x -c "select column_name, is_identity, identity_generation, identity_start, identity_increment, identity_maximum, identity_cycle from information_schema.columns where table_name = 'rs' and column_name = 'id'"
-[ RECORD 1 ]-------+-----------
column_name         | id
is_identity         | YES
identity_generation | ALWAYS
identity_start      | 50
identity_increment  | 1
identity_maximum    | 2147483647
identity_cycle      | NO

```

`identity_maximum` is the ceiling an `int` identity runs into: a little over two billion. Past that
the insert fails rather than wrapping, because `identity_cycle` is `NO`.

## What an identity column refuses

The counter and a default are two answers to the same question, so a column may not have both:

```console runnable
$ psql -c "CREATE TABLE clash (a int GENERATED ALWAYS AS IDENTITY DEFAULT 5)"
ERROR:  both default and identity specified for column "a" of table "clash"
LINE 1: ...E TABLE clash (a int GENERATED ALWAYS AS IDENTITY DEFAULT 5)
                                                             ^
```

Nor can one be added later to a column that already has the other:

```console runnable
$ psql -c "ALTER TABLE al ALTER COLUMN id SET DEFAULT 7"
ERROR:  column "id" of relation "al" is an identity column
```

The type has to be something a sequence can count in:

```console runnable
$ psql -c "CREATE TABLE txtid (id text GENERATED ALWAYS AS IDENTITY)"
ERROR:  identity column type must be smallint, integer, or bigint
```

An identity can be attached to a column that already exists, but only to one already declared
`NOT NULL`, since the clause will not write that constraint for you on a table that may hold
nulls:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn CASCADE"
$ psql -q -c "CREATE TABLE nn (id int, a int)"
$ psql -c "ALTER TABLE nn ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY"
ERROR:  column "id" of relation "nn" must be declared NOT NULL before identity can be added
```

With the constraint in place it works, and `DROP IDENTITY` takes the sequence away again:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS later CASCADE"
$ psql -q -c "CREATE TABLE later (id int NOT NULL, a int)"
$ psql -c "ALTER TABLE later ALTER COLUMN id ADD GENERATED BY DEFAULT AS IDENTITY"
ALTER TABLE
$ psql -q -c "INSERT INTO later (a) VALUES (1)"
$ psql -tA -F '|' -c "select id, a from later"
1|1
$ psql -c "ALTER TABLE later ALTER COLUMN id DROP IDENTITY"
ALTER TABLE
$ psql -tA -c "select count(*) from pg_class where relname = 'later_id_seq'"
0
```

The sequence is gone with it. A second `DROP IDENTITY` complains, and has the usual `IF EXISTS`
spelling for scripts that should not care:

```console runnable
$ psql -c "ALTER TABLE later ALTER COLUMN id DROP IDENTITY"
ERROR:  column "id" of relation "later" is not an identity column
$ psql -c "ALTER TABLE later ALTER COLUMN id DROP IDENTITY IF EXISTS"
NOTICE:  column "id" of relation "later" is not an identity column, skipping
ALTER TABLE
```

Switching between the two kinds needs neither a rewrite nor a new sequence:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sg CASCADE"
$ psql -q -c "CREATE TABLE sg (id int GENERATED BY DEFAULT AS IDENTITY, a int)"
$ psql -q -c "INSERT INTO sg (id, a) VALUES (5, 1)"
$ psql -c "ALTER TABLE sg ALTER COLUMN id SET GENERATED ALWAYS"
ALTER TABLE
$ psql -c "INSERT INTO sg (id, a) VALUES (6, 2)"
ERROR:  cannot insert a non-DEFAULT value into column "id"
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
$ psql -tA -c "select attidentity from pg_attribute where attrelid = 'sg'::regclass and attnum = 1"
a
```

The row with 5 that was inserted under the old rule stays. `attidentity` is the single catalog letter
that carries all of this: `a` for always, `d` for by default, empty for neither.

## serial, the spelling identity replaced

Before the standard identity syntax arrived in PostgreSQL 10, the same job was done by a pseudo-type
called `serial`:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sr CASCADE"
$ psql -c "CREATE TABLE sr (id serial, a int)"
CREATE TABLE
$ psql -c "\d sr"
                            Table "public.sr"
 Column |  Type   | Collation | Nullable |            Default             
--------+---------+-----------+----------+--------------------------------
 id     | integer |           | not null | nextval('sr_id_seq'::regclass)
 a      | integer |           |          | 

```

That is the whole of it. `serial` is a macro: the column is an ordinary `integer`, a sequence named
`sr_id_seq` was created, the column got `NOT NULL`, and its default is an ordinary expression that
calls `nextval` on that sequence. There is no such type in the catalog:

```console runnable
$ psql -tA -F '|' -c "select attname, atttypid::regtype from pg_attribute where attrelid = 'sr'::regclass and attnum > 0 order by attnum"
id|integer
a|integer
$ psql -c "select typname from pg_type where typname = 'serial'"
 typname 
---------
(0 rows)
```

The family has three members, differing only in the width of the integer and therefore in how far
the counter can go:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fam CASCADE"
$ psql -q -c "CREATE TABLE fam (s smallserial, m serial, b bigserial)"
$ psql -c "select attname, atttypid::regtype as type, pg_get_expr(d.adbin, d.adrelid) as default_expr from pg_attribute a join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 'fam'::regclass order by attnum"
 attname |   type   |          default_expr          
---------+----------+--------------------------------
 s       | smallint | nextval('fam_s_seq'::regclass)
 m       | integer  | nextval('fam_m_seq'::regclass)
 b       | bigint   | nextval('fam_b_seq'::regclass)
(3 rows)
$ psql -tA -F '|' -c "select sequencename, data_type, max_value from pg_sequences where sequencename like 'fam_%' order by sequencename"
fam_b_seq|bigint|9223372036854775807
fam_m_seq|integer|2147483647
fam_s_seq|smallint|32767
```

Because a serial column's default is an ordinary default, nothing stops an insert from supplying its
own value — a serial column behaves like `GENERATED BY DEFAULT`, with the same silent drift between
the table and the counter and no `ALWAYS` available. The dependency is weaker too:

```console runnable
$ psql -c "select c.relname, d.deptype from pg_depend d join pg_class c on c.oid = d.objid where d.refobjid in ('sr'::regclass, 'al'::regclass) and c.relkind = 'S' order by c.relname"
  relname  | deptype 
-----------+---------
 al_id_seq | i
 sr_id_seq | a
(2 rows)
```

`i` is internal and `a` is automatic. The practical difference shows up in the error when you try to
drop the sequence: the identity's cannot be dropped at all, while the serial's offers `CASCADE`,
which would leave the column in place with no default:

```console runnable
$ psql -c "DROP SEQUENCE sr_id_seq"
ERROR:  cannot drop sequence sr_id_seq because other objects depend on it
DETAIL:  default value for column id of table sr depends on sequence sr_id_seq
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Both kinds do clean up after themselves when the table goes, since the sequence depends on the
column either way:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sr2 CASCADE"
$ psql -q -c "CREATE TABLE sr2 (id serial, a int)"
$ psql -tA -c "select count(*) from pg_class where relname = 'sr2_id_seq'"
1
$ psql -q -c "DROP TABLE sr2"
$ psql -tA -c "select count(*) from pg_class where relname = 'sr2_id_seq'"
0
```

`serial` is still accepted and still works, and plenty of existing schemas use it. For new tables
the identity syntax is the better choice: it is in the SQL standard, it can refuse a supplied value,
and the catalog records it as a property of the column rather than as a default that anything may
overwrite.

## What the catalog says about all three

One letter separates the three, and `pg_attribute` holds it:

```console runnable
$ psql -c "select attname, attidentity, attgenerated from pg_attribute where attrelid in ('al'::regclass,'bd'::regclass,'sr'::regclass) and attnum > 0 order by attrelid, attnum"
 attname | attidentity | attgenerated 
---------+-------------+--------------
 id      | a           | 
 label   |             | 
 id      | d           | 
 label   |             | 
 id      |             | 
 a       |             | 
(6 rows)
```

`attgenerated` is the neighbouring column for stored generated columns, empty for all six here;
`generated-columns` in this module is where it earns its keep. The standard view is clearer about
which table is which, and shows that the serial column has a default while the identity columns do
not:

```console runnable
$ psql -c "select table_name, column_name, is_identity, identity_generation, column_default from information_schema.columns where table_name in ('al','bd','sr') and table_schema = 'public' order by table_name, ordinal_position"
 table_name | column_name | is_identity | identity_generation |         column_default         
------------+-------------+-------------+---------------------+--------------------------------
 al         | id          | YES         | ALWAYS              | 
 al         | label       | NO          |                     | 
 bd         | id          | YES         | BY DEFAULT          | 
 bd         | label       | NO          |                     | 
 sr         | id          | NO          |                     | nextval('sr_id_seq'::regclass)
 sr         | a           | NO          |                     | 
(6 rows)
```

## Keys that are not counters

A counter is not the only way to fill a key column by default. A random or time-ordered identifier
needs no shared state at all, which is why it suits a client that wants to know the key before the
insert happens. The type itself belongs to [[data-types]]; what matters here is the default:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS uu CASCADE"
$ psql -c "CREATE TABLE uu (a int, id uuid DEFAULT gen_random_uuid(), v uuid DEFAULT uuidv7())"
CREATE TABLE
$ psql -q -c "INSERT INTO uu (a) VALUES (1)" -c "INSERT INTO uu (a) VALUES (2)"
$ psql -tA -F '|' -c "select count(distinct id), count(distinct v), count(*) from uu"
2|2|2
$ psql -tA -F '|' -c "select length(id::text), substr(id::text, 15, 1) as id_version, substr(v::text, 15, 1) as v_version from uu limit 1"
36|4|7
```

Both are ordinary volatile defaults, called once per row like any other. The digit in the middle is
the UUID version, and it is the difference that matters: version 4 is random, so consecutive rows
land in unrelated places in an index, while version 7 begins with a timestamp, so rows inserted in
order sort in order and carry their insertion time:

```console runnable
$ psql -tA -c "select (select v from uu where a = 2) > (select v from uu where a = 1) as v7_in_order"
t
$ psql -tA -c "select uuid_extract_timestamp((select v from uu where a = 1)) > now() - interval '1 minute' as v7_carries_time"
t
```

`uuidv7` and `uuid_extract_timestamp` are new in PostgreSQL 18; before it, `gen_random_uuid` was the
only one built in. The cost of either over an identity is sixteen bytes a row instead of four, and a
key no human will read out over a phone.

## The other two engines

Both of the other engines have defaults and both have a counter, with enough differences to be worth
seeing side by side; [[other-engines]] is where the wider comparison lives. SQLite's `DEFAULT`
behaves the same way, and `pragma table_info` shows the stored text in its fifth
field:

```console runnable
$ sqlite3 ":memory:" "create table note (id integer primary key, body text default 'empty', made text default current_timestamp, n int default 0); insert into note (id) values (1); select id, body, n, length(made) from note; pragma table_info(note);"
1|empty|0|19
0|id|INTEGER|0||1
1|body|TEXT|0|'empty'|0
2|made|TEXT|0|current_timestamp|0
3|n|INT|0|0|0
```

A function call has to be wrapped in parentheses, which is a syntax rule rather than a restriction
on what the default may do:

```console runnable
$ sqlite3 ":memory:" "create table t (a int, b text default date('now'));"
Error: in prepare, near "(": syntax error
  create table t (a int, b text default date('now'));
                              error here ---^
$ sqlite3 ":memory:" "create table t (a int, b text default (date('now'))); insert into t (a) values (1); select length(b) from t;"
10
```

SQLite has no identity clause. A column declared exactly `integer primary key` becomes an alias for
the table's internal rowid and fills itself, but it reuses numbers from deleted rows; adding
`autoincrement` keeps a high-water mark in a table called `sqlite_sequence` and stops the reuse:

```console runnable
$ sqlite3 ":memory:" "create table r (id integer primary key, a text); insert into r (a) values ('x'),('y'); delete from r where id = 2; insert into r (a) values ('z'); select id, a from r;"
1|x
2|z
$ sqlite3 ":memory:" "create table r (id integer primary key autoincrement, a text); insert into r (a) values ('x'),('y'); delete from r where id = 2; insert into r (a) values ('z'); select id, a from r; select name, seq from sqlite_sequence;"
1|x
3|z
r|3
```

MySQL spells the counter `auto_increment`, allows one per table, and keeps its next value in the
table definition rather than in a separate object:

```console runnable
$ mysql learner -e "drop table if exists note; create table note (id int auto_increment primary key, body text, n int default 0, made timestamp default current_timestamp); insert into note (n) values (default); insert into note () values (); select id, n, length(made) from note; show create table note\G"
id	n	length(made)
1	0	19
2	0	19
*************************** 1. row ***************************
       Table: note
Create Table: CREATE TABLE `note` (
  `id` int NOT NULL AUTO_INCREMENT,
  `body` text,
  `n` int DEFAULT '0',
  `made` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

`AUTO_INCREMENT=3` in the dumped definition is the counter itself. `insert into note () values ()`
is MySQL's spelling of `DEFAULT VALUES`. An explicit null behaves as it does in PostgreSQL, taking
the null rather than the default:

```console runnable
$ mysql learner -e "insert into note (n) values (null);"
$ mysql learner -N -B -e "select id, n from note;"
1	0
2	0
3	NULL
```

Expression defaults arrived late in MySQL and need parentheses, like SQLite's:

```console runnable
$ mysql learner -e "drop table if exists e1; create table e1 (a int, b date default curdate());"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'curdate())' at line 1
$ mysql learner -e "drop table if exists e1; create table e1 (a int, b date default (curdate())); insert into e1 (a) values (1); select a, length(b) from e1;"
a	length(b)
1	10
```

MySQL also has one trick neither of the others does: a timestamp column can be told to refresh
itself on every update, which is a default for `UPDATE` as well as for `INSERT`:

```console runnable
$ mysql learner -N -B -e "drop table if exists tt; create table tt (a int, t timestamp default current_timestamp on update current_timestamp); insert into tt (a) values (1); select sleep(1.1) into @x; update tt set a = 2; select a, t > now() - interval 1 second from tt;"
2	1
```

The column was written a second earlier and the update moved it. Both halves show up in
`information_schema`, the generated default as a flag in `extra` rather than in `column_default`:

```console runnable
$ mysql learner -N -B -e "select column_name, column_default, extra from information_schema.columns where table_schema = 'learner' and table_name = 'tt' order by ordinal_position;"
a	NULL	
t	CURRENT_TIMESTAMP	DEFAULT_GENERATED on update CURRENT_TIMESTAMP
$ mysql learner -N -B -e "select column_name, extra from information_schema.columns where table_schema = 'learner' and table_name = 'note' order by ordinal_position;"
id	auto_increment
body	
n	
made	DEFAULT_GENERATED
```

PostgreSQL has no equivalent; refreshing a column on update is a trigger there, and [[writing-data]]
comes back to it.

## Check yourself

```quiz
id: di-explicit-null
question: "A column has DEFAULT 0. An insert names the column and supplies NULL for it. What is stored in that row?"
options:
  - text: "Null, because a value was supplied and the default was never consulted"
    correct: true
  - text: "Zero, because null is not a real value and the default fills in"
  - text: "Zero, with a notice saying the null was replaced"
  - text: "Nothing, because the insert is refused"
explain: "The default applies when the column is left out of the statement, or when the DEFAULT keyword is given as its value. An explicit null is an ordinary value, so it wins. A client library that turns a missing field into NULL before sending the insert has disabled every default in the table."
```

```quiz
id: di-stored-expression
question: "A table is created with a column declared DEFAULT current_date. What does the server store for that default?"
options:
  - text: "The expression CURRENT_DATE, which is evaluated at every insert"
    correct: true
  - text: "The date the table was created"
  - text: "The date of the first insert, cached from then on"
  - text: "A pointer to a hidden column holding the date"
explain: "pg_attrdef holds a parsed expression tree, and pg_get_expr prints it back as CURRENT_DATE. Nothing is evaluated by the CREATE TABLE statement, so a table created last year still stamps today's date on a row inserted today."
```

```quiz
id: di-now-vs-clock
question: "Two rows are inserted in one transaction, a second apart, into a column with DEFAULT now(). How many distinct values does the column hold?"
options:
  - text: "One, because now() is the transaction's start time and does not move"
    correct: true
  - text: "Two, because the default is evaluated separately for each row"
  - text: "Two, because every insert is its own transaction"
  - text: "One, because the second insert reused the first row's value"
explain: "now() and current_timestamp are frozen for the life of the transaction. clock_timestamp() reads the clock at the moment of the call and would give two values here. Which one you want depends on whether a batch should share a stamp."
```

```quiz
id: di-function-replace
question: "A column's default calls a function. The function is replaced with CREATE OR REPLACE. What happens?"
options:
  - text: "Inserts from then on use the new function, and rows already written are untouched"
    correct: true
  - text: "The default breaks until the table is altered"
  - text: "Rows already written are recomputed with the new function"
  - text: "The replace is refused while a default depends on the function"
explain: "The stored default is the call, not the result. Every insert resolves it again, so the new body takes effect immediately. Existing rows keep the value they were given, which is what UPDATE ... SET column = DEFAULT is for when you want them refreshed."
```

```quiz
id: di-always-refusal
question: "An insert supplies a value for a GENERATED ALWAYS AS IDENTITY column. What does the server do?"
options:
  - text: "Refuses it, and the hint names OVERRIDING SYSTEM VALUE as the way through"
    correct: true
  - text: "Accepts it and advances the counter past it"
  - text: "Accepts it and ignores the counter"
  - text: "Replaces it with the counter's next value, silently"
explain: "ALWAYS means the server decides. The override exists for restoring a dump, where the old keys have to be preserved; application code that reaches for it is usually working around a design problem. Silently replacing the value is what OVERRIDING USER VALUE does on a BY DEFAULT column."
```

```quiz
id: di-by-default-drift
question: "A table has id GENERATED BY DEFAULT AS IDENTITY as its primary key. One row is inserted with id 1 supplied by hand. What breaks?"
options:
  - text: "The next insert that lets the server choose, because the counter still issues 1"
    correct: true
  - text: "Nothing, the counter was advanced past 1 by the manual insert"
  - text: "The manual insert itself, since BY DEFAULT forbids supplied values"
  - text: "Every later insert, because the counter is now unusable"
explain: "A supplied value bypasses the sequence entirely, so the sequence never learns about it. The next generated value is 1, which collides with the primary key. One failed insert advances the counter and the following one succeeds, which makes the problem intermittent and confusing."
```

```quiz
id: di-missing-value
question: "ADD COLUMN with DEFAULT 'new' is run on a table of a million rows. What happens to the table's file?"
options:
  - text: "Nothing, the value goes into the catalog as the column's missing value"
    correct: true
  - text: "Every row is rewritten with the new column filled in"
  - text: "The rows are rewritten in the background after the statement returns"
  - text: "The file is replaced by an empty one and refilled on the next read"
explain: "A non-volatile default is computed once and stored in attmissingval, and rows older than the column read it from there. A volatile default such as random() needs a distinct value per row, so that form does rewrite the table and gives it a new relfilenode."
```

```quiz
id: di-serial-is-a-macro
question: "What does declaring a column serial actually create?"
options:
  - text: "An integer column, a sequence, a NOT NULL constraint, and a default calling nextval"
    correct: true
  - text: "A column of a special serial type that manages its own counter"
  - text: "An integer column with an identity property recorded in pg_attribute"
  - text: "An integer column and a trigger that fills it in"
explain: "There is no serial type in pg_type. Because the counter is wired in as an ordinary default, any insert may supply its own value, and the sequence can be dropped with CASCADE leaving the column behind. An identity column records the property on the column itself and can refuse."
```

```mistakes
- mistake: "Sending NULL for a column you wanted the default to fill"
  fix: "Leave the column out of the insert, or give the DEFAULT keyword as its value. A supplied null is a value and the default is not consulted."
- mistake: "Expecting every row in a batch to get its own timestamp from DEFAULT now()"
  fix: "now() and current_timestamp are the transaction's start time and are the same for every row it writes. Use clock_timestamp() when the rows should differ."
- mistake: "Running SET DEFAULT and expecting the existing rows to change"
  fix: "A default is consulted at insert time only. Existing rows keep what they were given; UPDATE ... SET column = DEFAULT is the statement that re-runs the expression for them."
- mistake: "Treating identity values as a gapless range"
  fix: "A rolled back insert keeps the number it took, and so does a failed one. The promise is unique and increasing, not contiguous. Never derive a row count or an ordering position from the key."
- mistake: "Supplying your own value into a BY DEFAULT identity column"
  fix: "The sequence is bypassed, not advanced, so it will hand the same number out again later. Use GENERATED ALWAYS if the server should own the column, and let the override be the exception a restore needs."
- mistake: "Expecting TRUNCATE to put the counter back to the start"
  fix: "A plain TRUNCATE empties the table and leaves the sequence where it was. TRUNCATE ... RESTART IDENTITY is the opt-in, and ALTER TABLE ... ALTER COLUMN ... RESTART does it without emptying anything."
- mistake: "Assuming ADD COLUMN with a default always rewrites the table"
  fix: "A constant or stable default is stored once as the column's missing value and costs nothing per row. Only a volatile default, such as random() or clock_timestamp(), forces the rewrite."
- mistake: "Trying to cast to serial or alter a column to serial"
  fix: "serial is syntax accepted in a column definition, not a type. The column is an integer; to add the counter afterwards use ALTER COLUMN ... ADD GENERATED, which needs the column to be NOT NULL first."
```

## Practice

```task
id: di-defaults-and-the-null
title: "Three ways in, and the one that skips the default"
goal: |
  Work in `/home/learner/lab/creating-tables/defaults-and-identity/defaults`. The setup has removed
  any table called `xd_note`.

  Create `xd_note` with four columns in this order: `id` of type `int` with no default, `body` of
  type `text` defaulting to the string `empty`, `n` of type `int` defaulting to `0`, and `made` of
  type `date` defaulting to `current_date`. Then, using `psql -tA -F '|'`, write four files:

  1. `defs.txt`: one line per declared column, `attnum|attname|atthasdef|default_expr`, in attnum
     order, where the fourth field is the stored expression from `pg_attrdef` and the word `none`
     when the column has no default.
  2. `rows.txt`: insert three rows and then report `id|body|n` for them in id order, printing the
     word `null` in place of a null in either of the last two fields. Row 1 names only `id`. Row 2
     names `id`, `body` and `n` and supplies the `DEFAULT` keyword for the last two. Row 3 names the
     same three columns and supplies `NULL` for the last two.
  3. `today.txt`: one line, `a|b` - how many rows the table holds, and how many of them have `made`
     equal to `current_date`.
  4. `reset.txt`: one line, `id|body|n` for row 3 after putting its `body` and `n` back to their
     defaults with a single `UPDATE`.
folder: /home/learner/lab/creating-tables/defaults-and-identity/defaults
setup: |
  mkdir -p /home/learner/lab/creating-tables/defaults-and-identity/defaults
  rm -f /home/learner/lab/creating-tables/defaults-and-identity/defaults/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_note CASCADE"
hints:
  - "A left join from pg_attribute to pg_attrdef on adrelid and adnum keeps the column that has no default in the result."
  - "coalesce around pg_get_expr gives you the word none, and coalesce(n::text, 'null') prints null without turning the whole line into text."
  - "UPDATE accepts the DEFAULT keyword on the right of an assignment, and accepts two of them in one SET."
checks:
  - name: "Four columns, three of them with a stored expression"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/defaults && test -s defs.txt && cat defs.txt
    expect: |
      1|id|f|none
      2|body|t|'empty'::text
      3|n|t|0
      4|made|t|CURRENT_DATE
  - name: "The omitted column and the DEFAULT keyword agree, the explicit null does not"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/defaults && test -s rows.txt && cat rows.txt
    expect: |
      1|empty|0
      2|empty|0
      3|null|null
  - name: "Every row was stamped with today"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/defaults && test -s today.txt && cat today.txt
    expect: "3|3"
  - name: "The update put row three back"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/defaults && test -s reset.txt && cat reset.txt
    expect: "3|empty|0"
solution: |
  cd ~/lab/creating-tables/defaults-and-identity/defaults
  psql -q -c "CREATE TABLE xd_note (id int, body text DEFAULT 'empty', n int DEFAULT 0, made date DEFAULT current_date)"
  psql -tA -F '|' -c "select a.attnum, a.attname, a.atthasdef, coalesce(pg_get_expr(d.adbin, d.adrelid), 'none') from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 'xd_note'::regclass and a.attnum > 0 order by a.attnum" > defs.txt
  psql -q -c "INSERT INTO xd_note (id) VALUES (1)"
  psql -q -c "INSERT INTO xd_note (id, body, n) VALUES (2, DEFAULT, DEFAULT)"
  psql -q -c "INSERT INTO xd_note (id, body, n) VALUES (3, NULL, NULL)"
  psql -tA -F '|' -c "select id, coalesce(body, 'null'), coalesce(n::text, 'null') from xd_note order by id" > rows.txt
  psql -tA -F '|' -c "select count(*), count(*) filter (where made = current_date) from xd_note" > today.txt
  psql -q -c "UPDATE xd_note SET body = DEFAULT, n = DEFAULT WHERE id = 3"
  psql -tA -F '|' -c "select id, body, n from xd_note where id = 3" > reset.txt
  cat defs.txt rows.txt today.txt reset.txt
```

```task
id: di-two-kinds-of-identity
title: "The identity that refuses and the identity that drifts"
goal: |
  Work in `/home/learner/lab/creating-tables/defaults-and-identity/identity`. The setup has removed
  any tables called `xd_al` and `xd_bd`.

  Create both: `xd_al` with `id` as `int GENERATED ALWAYS AS IDENTITY` and `label` of type `text`,
  and `xd_bd` with the same two columns but `GENERATED BY DEFAULT`. Then write four files:

  1. `refusal.txt`: insert two rows into `xd_al` naming only `label`, with the values `a` and `b`,
     then capture everything the server prints - standard output and standard error together - from
     a third insert that names `id` and `label` and supplies 50 and `c`.
  2. `override.txt`: get that third row in anyway, keeping the 50, then report `id|label` for the
     table in id order.
  3. `bydefault.txt`: into `xd_bd`, insert a row naming `id` and `label` with 50 and `b`, then a row
     naming only `label` with the value `c`, then report `id|label` in id order.
  4. `kinds.txt`: one line per table, `relname|attidentity|sequence`, ordered by table name, where
     the second field is the catalog letter for the `id` column and the third is the sequence name
     as `pg_get_serial_sequence` reports it.
folder: /home/learner/lab/creating-tables/defaults-and-identity/identity
setup: |
  mkdir -p /home/learner/lab/creating-tables/defaults-and-identity/identity
  rm -f /home/learner/lab/creating-tables/defaults-and-identity/identity/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_al CASCADE" -c "DROP TABLE IF EXISTS xd_bd CASCADE"
hints:
  - "Redirecting with a plain greater-than sign catches only standard output; the error needs 2>&1 after it."
  - "The hint in the refusal names the clause that lets the insert through, and it goes between the column list and VALUES."
  - "pg_get_serial_sequence takes the table name and the column name as strings and works on identity columns too."
checks:
  - name: "GENERATED ALWAYS refused the supplied value"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/identity && test -s refusal.txt && cat refusal.txt
    expect: |
      ERROR:  cannot insert a non-DEFAULT value into column "id"
      DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
      HINT:  Use OVERRIDING SYSTEM VALUE to override.
  - name: "The override put the fifty in"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/identity && test -s override.txt && cat override.txt
    expect: |
      1|a
      2|b
      50|c
  - name: "BY DEFAULT took the fifty and then handed out one anyway"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/identity && test -s bydefault.txt && cat bydefault.txt
    expect: |
      1|c
      50|b
  - name: "One letter apart, with a sequence each"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/identity && test -s kinds.txt && cat kinds.txt
    expect: |
      xd_al|a|public.xd_al_id_seq
      xd_bd|d|public.xd_bd_id_seq
solution: |
  cd ~/lab/creating-tables/defaults-and-identity/identity
  psql -q -c "CREATE TABLE xd_al (id int GENERATED ALWAYS AS IDENTITY, label text)"
  psql -q -c "CREATE TABLE xd_bd (id int GENERATED BY DEFAULT AS IDENTITY, label text)"
  psql -q -c "INSERT INTO xd_al (label) VALUES ('a')" -c "INSERT INTO xd_al (label) VALUES ('b')"
  psql -c "INSERT INTO xd_al (id, label) VALUES (50, 'c')" > refusal.txt 2>&1
  psql -q -c "INSERT INTO xd_al (id, label) OVERRIDING SYSTEM VALUE VALUES (50, 'c')"
  psql -tA -F '|' -c "select id, label from xd_al order by id" > override.txt
  psql -q -c "INSERT INTO xd_bd (id, label) VALUES (50, 'b')"
  psql -q -c "INSERT INTO xd_bd (label) VALUES ('c')"
  psql -tA -F '|' -c "select id, label from xd_bd order by id" > bydefault.txt
  psql -tA -F '|' -c "select c.relname, a.attidentity, pg_get_serial_sequence(c.relname, 'id') from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'id' where c.relname in ('xd_al','xd_bd') order by c.relname" > kinds.txt
  cat refusal.txt override.txt bydefault.txt kinds.txt
```

```task
id: di-adding-defaults-later
title: "Add a column to a thousand rows without touching one of them"
goal: |
  Work in `/home/learner/lab/creating-tables/defaults-and-identity/altering`. The setup has removed
  any table called `xd_mm`.

  Create `xd_mm` with a single `int` column `a` and fill it with the numbers 1 to 1000 from
  `generate_series`. Then write four files:

  1. `before.txt`, `after.txt` and `after2.txt`: the table's `relfilenode` from `pg_class`, captured
     three times - once before adding any column, once after adding `tag` of type `text` with a
     default of the string `new`, and once after adding `r` of type `double precision` with a
     default of `random()`.
  2. `samefile.txt`: two lines, each the word `same` or `different`, from comparing `before.txt`
     with `after.txt` and then `after.txt` with `after2.txt`.
  3. `missing.txt`: taken between the two column additions, one line per declared column,
     `attname|atthasmissing|attmissingval`, in attnum order, with the word `none` where the array is
     null.
  4. `counts.txt`: one line, `a|b|c` - the number of rows, the number of distinct `tag` values and
     the number of distinct `r` values.
  5. `tags.txt`: set the default of `tag` to the string `later` and insert a row whose `a` is 2000,
     then drop the default of `tag` and insert a row whose `a` is 3000; report `a|tag` for the two
     new rows in `a` order, printing `null` for a null tag.
folder: /home/learner/lab/creating-tables/defaults-and-identity/altering
setup: |
  mkdir -p /home/learner/lab/creating-tables/defaults-and-identity/altering
  rm -f /home/learner/lab/creating-tables/defaults-and-identity/altering/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_mm CASCADE"
hints:
  - "cmp -s a.txt b.txt succeeds silently when the files match, so it chains into echo with and-and and or-or."
  - "Write missing.txt before the second ALTER, because the rewrite clears every missing value."
  - "attmissingval is an array, so coalesce needs its text form to put a word in its place."
checks:
  - name: "A constant default keeps the file, a volatile one replaces it"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/altering && test -s samefile.txt && cat samefile.txt
    expect: |
      same
      different
  - name: "The value went into the catalog instead of the rows"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/altering && test -s missing.txt && cat missing.txt
    expect: |
      a|f|none
      tag|t|{new}
  - name: "One tag for every row, a thousand random numbers"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/altering && test -s counts.txt && cat counts.txt
    expect: "1000|1|1000"
  - name: "The new default, and then no default"
    run: cd /home/learner/lab/creating-tables/defaults-and-identity/altering && test -s tags.txt && cat tags.txt
    expect: |
      2000|later
      3000|null
solution: |
  cd ~/lab/creating-tables/defaults-and-identity/altering
  psql -q -c "CREATE TABLE xd_mm (a int)"
  psql -q -c "INSERT INTO xd_mm SELECT g FROM generate_series(1,1000) g"
  psql -tA -c "select relfilenode from pg_class where relname = 'xd_mm'" > before.txt
  psql -q -c "ALTER TABLE xd_mm ADD COLUMN tag text DEFAULT 'new'"
  psql -tA -c "select relfilenode from pg_class where relname = 'xd_mm'" > after.txt
  psql -tA -F '|' -c "select attname, atthasmissing, coalesce(attmissingval::text, 'none') from pg_attribute where attrelid = 'xd_mm'::regclass and attnum > 0 order by attnum" > missing.txt
  cmp -s before.txt after.txt && echo same > samefile.txt || echo different > samefile.txt
  psql -q -c "ALTER TABLE xd_mm ADD COLUMN r double precision DEFAULT random()"
  psql -tA -c "select relfilenode from pg_class where relname = 'xd_mm'" > after2.txt
  cmp -s after.txt after2.txt && echo same >> samefile.txt || echo different >> samefile.txt
  psql -tA -F '|' -c "select count(*), count(distinct tag), count(distinct r) from xd_mm" > counts.txt
  psql -q -c "ALTER TABLE xd_mm ALTER COLUMN tag SET DEFAULT 'later'"
  psql -q -c "INSERT INTO xd_mm (a) VALUES (2000)"
  psql -q -c "ALTER TABLE xd_mm ALTER COLUMN tag DROP DEFAULT"
  psql -q -c "INSERT INTO xd_mm (a) VALUES (3000)"
  psql -tA -F '|' -c "select a, coalesce(tag, 'null') from xd_mm where a >= 2000 order by a" > tags.txt
  cat samefile.txt missing.txt counts.txt tags.txt
```
