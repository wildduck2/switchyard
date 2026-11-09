---
id: natural-and-surrogate-keys
title: "Natural and surrogate keys"
summary: "Every table needs a primary key, and there are only two kinds to choose from: one made of the data itself, and one the table invents. This lesson builds both, breaks both, and measures both. It watches a book identifier change and drag every child row with it, finds two spellings of one email address living happily in a unique column, walks the whole life of an identity column and the sequence behind it - the gaps, the collisions, the restarts and the two ways to get the number back - converts a serial column to an identity and finds the leftover sequence that makes the next two inserts fail, runs a sequence and then an integer out of numbers, compares a random uuid key against a time-ordered one by index density, and ends with the shape nearly every schema wants: a generated key for the joins and a unique constraint on the real one."
minutes: 50
objectives:
  - Say what makes a candidate key a key, and what disqualifies a value that looks like one
  - Predict what a natural key change does to every table that references it
  - Normalise a nearly unique natural key so the database can enforce what you mean
  - Declare an identity column, and read the sequence behind it out of the catalog
  - Explain where the gaps in a generated key come from, and why closing them is not worth it
  - Recover a sequence whose position no longer matches the rows in the table
  - Convert a serial column to an identity column without breaking the next insert
  - Measure the cost of a random key against a time-ordered one in index pages
  - Combine a surrogate primary key with a unique constraint on the natural key
  - Name what each engine gives you instead of a sequence, and what it refuses
sources:
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL sequence manipulation functions"
    url: https://www.postgresql.org/docs/18/functions-sequence.html
resources:
  - kind: reference
    title: "PostgreSQL uuid type"
    url: https://www.postgresql.org/docs/18/datatype-uuid.html
  - kind: reference
    title: "SQLite autoincrement"
    url: https://www.sqlite.org/autoinc.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A primary key has one job: to name a row, once, forever. Everything else people argue about - whether it should be readable, whether it should be short, whether it should mean anything - is a consequence of that one job, and the argument has exactly two sides. A natural key is made of the data: the book's international number, the country's two letters, the pairing of an order and a stock code. A surrogate key is a number or a uuid the table hands out, meaning nothing, pointing at nothing, existing only to be referenced.

The natural key is the one you want to want. It is readable, it is already there, it needs no extra column, and a child row that carries it can answer a question without a join. The trouble is that the data belongs to the world and the world changes its mind. Publishers reissue identifiers. People change their email address. A country splits in two and its two letters are reassigned. Every one of those events is an update to a primary key, and an update to a primary key is an update to every row in every table that references it.

The surrogate key is the one you usually end up with, and it has the opposite failing: it promises nothing about the data. A table keyed on a generated number will happily hold the same country twice, the same person three times, the same invoice line four times, because nothing in the key says those are the same thing. The key stops you writing one row twice and does nothing about writing one fact twice, and the fix - a unique constraint on the natural key, beside the surrogate primary key - is the shape most schemas settle into, which is why this lesson ends there rather than starting there.

This lesson is all in one database, and a lot of it is the behaviour of sequences, which is where the surprises live. Start from a clean slate.

## A key made of data

Here is a table keyed on a real identifier. The thirteen digits of an international book number are unique by construction, assigned by an authority, printed on the object, and known to everyone - as good as a natural key ever gets.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nk_grand, nk_wide_fk, nk_lines, nk_books, nk_people, nk_orders, nk_s1, nk_s2, nk_small, nk_u4, nk_u7, nk_b8, nk_iso, nk_cc" -c "DROP SEQUENCE IF EXISTS nk_free"
$ psql -c "CREATE TABLE nk_books (isbn text primary key, title text, published date)"
CREATE TABLE
$ psql -c "INSERT INTO nk_books VALUES ('9780201038019', 'The Art of Computer Programming', '1968-01-01'), ('9780131103627', 'The C Programming Language', '1978-02-22'), ('9781593272283', 'Learn You a Haskell', '2011-04-15')"
INSERT 0 3
$ psql -c "\d nk_books"
              Table "public.nk_books"
  Column   | Type | Collation | Nullable | Default
-----------+------+-----------+----------+---------
 isbn      | text |           | not null |
 title     | text |           |          |
 published | date |           |          |
Indexes:
    "nk_books_pkey" PRIMARY KEY, btree (isbn)
```


Three facts in that box. The key column is `not null` without being asked, because a primary key implies it. The index was created for you and named after the table and the word key. And the type is `text`, which is the right choice for a number you will never do arithmetic on, and also the first cost of the decision: look at what each value weighs beside the two integer widths you might have used instead.

```console runnable
$ psql -tA -F '|' -c "select pg_column_size(isbn), pg_column_size(1::bigint), pg_column_size(1::int) from nk_books order by isbn limit 1"
14|8|4
```


Fourteen bytes against eight and four. One byte of that fourteen is the length header every variable-length value carries, and the thirteen that remain are the digits as characters. It is not much on three rows. It is the same fourteen bytes in every index entry, in every child row, and in every index on every child row, which is where it stops being a rounding error - see [[physical-storage]] for how a row and an index entry are laid out, and [[indexes]] for what the width does to the depth of a tree.

The child table is the part that matters. A line of an order that references a book has to carry the book's key, and the key is the thirteen characters.

```console runnable
$ psql -c "CREATE TABLE nk_lines (isbn text references nk_books, qty int)"
CREATE TABLE
$ psql -c "INSERT INTO nk_lines VALUES ('9780201038019', 1), ('9780131103627', 2), ('9780201038019', 3)"
INSERT 0 3
$ psql -tA -F '|' -c "select count(*), sum(pg_column_size(isbn)) from nk_lines"
3|42
```


Three lines, forty-two bytes of key. The same three lines keyed on a generated integer would carry twelve. Hold that thought while the more important thing happens: the publisher reissues the first book under a new number, and you do what anyone would do, which is update it.

```console runnable
$ psql -c "UPDATE nk_books SET isbn = '9780201896831' WHERE isbn = '9780201038019'" 2>&1 | head -3
ERROR:  update or delete on table "nk_books" violates foreign key constraint "nk_lines_isbn_fkey" on table "nk_lines"
DETAIL:  Key (isbn)=(9780201038019) is still referenced from table "nk_lines".
```


Refused, and the refusal is the foreign key doing its job. The lines still point at the old number; changing the book without changing the lines would leave them pointing at nothing, so the server will not let the update through. This is not a limitation of the key being natural. It is the first consequence of it: the value is in two places, and the world just changed it in one.

There is a documented way to ask for the other behaviour. A foreign key can be declared to follow its parent, and then the same update rewrites every child row with it.

```console runnable
$ psql -c "ALTER TABLE nk_lines DROP CONSTRAINT nk_lines_isbn_fkey" -c "ALTER TABLE nk_lines ADD FOREIGN KEY (isbn) REFERENCES nk_books ON UPDATE CASCADE"
ALTER TABLE
ALTER TABLE
$ psql -c "UPDATE nk_books SET isbn = '9780201896831' WHERE isbn = '9780201038019'"
UPDATE 1
$ psql -c "select * from nk_lines order by isbn, qty"
     isbn      | qty
---------------+-----
 9780131103627 |   2
 9780201896831 |   1
 9780201896831 |   3
(3 rows)
$ psql -tA -F '|' -c "select count(*) filter (where isbn = '9780201038019'), count(*) filter (where isbn = '9780201896831') from nk_lines"
0|2
```


One update statement, three rows changed: one book and two lines. The cascade did exactly what was wanted, and it is worth being precise about what it cost. It rewrote every referencing row in every referencing table - here two, in a real schema possibly millions, each one a new row version and an index entry in every index that covers the column, all inside the one transaction holding the locks. It also silently changed history: any report, cache, log line or printed invoice that captured the old number no longer agrees with the database. A surrogate key makes this event a single-row update of a non-key column, and nothing else in the database notices. That asymmetry is the whole argument, and it is worth more than the twelve bytes.

Three more things a natural key has to survive before you choose one. It has to be known at insert time, which rules out anything assigned later. It has to be unique in the real world rather than in the data you happen to have, which rules out names and telephone numbers. And it has to be stable, which rules out almost everything people are tempted by.

## The key that is nearly unique

An email address is the most common bad key, and the reason is more interesting than the usual one. It is not that addresses change, although they do. It is that a unique column is only as unique as the comparison behind it.

```console runnable
$ psql -c "CREATE TABLE nk_people (email text primary key, name text)"
CREATE TABLE
$ psql -c "INSERT INTO nk_people VALUES ('ada@example.com', 'Ada'), ('Ada@Example.com', 'Ada again')"
INSERT 0 2
$ psql -c "select * from nk_people order by email"
      email      |   name
-----------------+-----------
 Ada@Example.com | Ada again
 ada@example.com | Ada
(2 rows)
```


Two rows. One address. The primary key is doing exactly what it promised - those two strings are different strings, byte for byte - and the database now holds one person twice, because the key was declared on the characters and the meaning lives in the local mail system's rules about case. [[localization]] goes into what a collation does and does not fold; the lesson here is that the value has to be normalised before the constraint can mean what you want.

The repair is a unique index on an expression rather than on the column, and running into the existing duplicate first is instructive.

```console runnable
$ psql -c "CREATE UNIQUE INDEX nk_people_email_lower ON nk_people (lower(email))" 2>&1 | head -3
ERROR:  could not create unique index "nk_people_email_lower"
DETAIL:  Key (lower(email))=(ada@example.com) is duplicated.
```


It cannot build the index because the data already breaks the rule, and the detail prints the duplicated value in the form the index would have stored it. Clear out the duplicate and the index builds, and then the second spelling is refused on the way in.

```console runnable
$ psql -c "DELETE FROM nk_people WHERE email = 'Ada@Example.com'" -c "CREATE UNIQUE INDEX nk_people_email_lower ON nk_people (lower(email))"
DELETE 1
CREATE INDEX
$ psql -c "INSERT INTO nk_people VALUES ('ADA@EXAMPLE.COM', 'Ada shouting')" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nk_people_email_lower"
DETAIL:  Key (lower(email))=(ada@example.com) already exists.
```


That is a natural key properly declared: the column holds what the user typed and the constraint is on the folded form. The `citext` type from the supplied modules does the same job inside the type system if you prefer it that way - [[the-supplied-modules]] covers it. Either way, the other half of the problem is still there.

```console runnable
$ psql -c "UPDATE nk_people SET email = 'ada@newplace.example' WHERE email = 'ada@example.com'"
UPDATE 1
```


One row changed, and every row anywhere else in the database that recorded who placed an order is now pointing at an address that belongs to nobody, or worse, that will later belong to somebody else. This is the event the surrogate key exists for.

## A number the table generates

The modern spelling of a generated key is an identity column. It is standard SQL, it is declarative, and it owns the sequence behind it rather than merely having a default that calls one.

```console runnable
$ psql -c "CREATE TABLE nk_orders (order_id bigint generated always as identity primary key, customer text not null, placed date not null)"
CREATE TABLE
$ psql -c "\d nk_orders"
                        Table "public.nk_orders"
  Column  |  Type  | Collation | Nullable |           Default
----------+--------+-----------+----------+------------------------------
 order_id | bigint |           | not null | generated always as identity
 customer | text   |           | not null |
 placed   | date   |           | not null |
Indexes:
    "nk_orders_pkey" PRIMARY KEY, btree (order_id)
```


The default column shows `generated always as identity` rather than a function call, which is the visible difference from the older spelling we will get to. Insert two rows without mentioning the key and ask for it back.

```console runnable
$ psql -c "INSERT INTO nk_orders (customer, placed) VALUES ('ada', '2026-06-01'), ('bob', '2026-06-01') RETURNING order_id"
 order_id
----------
        1
        2
(2 rows)

INSERT 0 2
```


`RETURNING` is how you learn the key you just created, and it is the only reliable way: the value was decided by the server, inside the statement, and there is no other place it is written down. [[writing-data]] covers the clause in general.

Now try to supply one yourself.

```console runnable
$ psql -c "INSERT INTO nk_orders (order_id, customer, placed) VALUES (99, 'cyd', '2026-06-02')" 2>&1 | head -4
ERROR:  cannot insert a non-DEFAULT value into column "order_id"
DETAIL:  Column "order_id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
```


Three lines, each doing work. The error says the column will not take a non-default value. The detail says why, naming the exact flavour of identity the column was declared with. And the hint names the escape hatch, which exists because data loads need it.

```console runnable
$ psql -c "INSERT INTO nk_orders (order_id, customer, placed) OVERRIDING SYSTEM VALUE VALUES (99, 'cyd', '2026-06-02')"
INSERT 0 1
$ psql -tA -F '|' -c "select order_id, customer from nk_orders order by order_id"
1|ada
2|bob
99|cyd
```


That is the point of `GENERATED ALWAYS`: not that the value can never be supplied, but that supplying it has to be deliberate and visible in the statement. The row went in with the key ninety-nine, and the sequence behind the column knows nothing about it - which is a trap we will walk into shortly, on purpose.

The sequence is a real object with a name you can find and read.

```console runnable
$ psql -tAc "select pg_get_serial_sequence('nk_orders', 'order_id')"
public.nk_orders_order_id_seq
$ psql -x -c "select * from pg_sequences where sequencename = 'nk_orders_order_id_seq'"
-[ RECORD 1 ]-+-----------------------
schemaname    | public
sequencename  | nk_orders_order_id_seq
sequenceowner | learner
data_type     | bigint
start_value   | 1
min_value     | 1
max_value     | 9223372036854775807
increment_by  | 1
cycle         | f
cache_size    | 1
last_value    | 2
$ psql -tA -F '|' -c "select last_value, is_called from nk_orders_order_id_seq"
2|t
```


`pg_get_serial_sequence` is the supported way to get from a table and column to the sequence feeding it; the name follows a convention but reading the convention is not the same as asking. The catalog view gives every property at once: the type, where it starts, the bounds, the step, whether it wraps, how many values each session grabs at a time, and where it has got to. The two columns that matter day to day are the last value handed out and whether it has been handed out at all, which is why the second query reads them straight from the sequence itself.

Note what `last_value` says: two. The row with ninety-nine exists and the sequence has never heard of it.

### Where the gaps come from

A generated key is not a count, and the fastest way to see that is to roll a transaction back.

```console runnable
$ psql -c "BEGIN" -c "INSERT INTO nk_orders (customer, placed) VALUES ('rolled', '2026-06-03') RETURNING order_id" -c "ROLLBACK"
BEGIN
 order_id
----------
        3
(1 row)

INSERT 0 1
ROLLBACK
$ psql -c "INSERT INTO nk_orders (customer, placed) VALUES ('after', '2026-06-03') RETURNING order_id"
 order_id
----------
        4
(1 row)

INSERT 0 1
```


The rolled-back insert consumed the number three, and the next successful insert got four. Nothing is wrong. A sequence is deliberately outside transaction control: if `nextval` took its value back on rollback, every session would have to wait for every other session's transaction to end before it could have a number, and inserts would stop being concurrent. The price of that concurrency is a gap, and the gaps are permanent.

They arrive from more directions than rollbacks. A crash loses the values that were cached. A conflicting insert that was skipped rather than performed has already taken its number. A deleted row never gives one back. If anything in your application treats the key as a count, or as a sequence with no holes, or as a number it may show to a user who will notice the jump, that is a bug waiting for traffic - and the repair is a second column, not a cleverer key.

Two more sequence functions are worth knowing, and one of them has a famous error.

```console runnable
$ psql -tAc "select currval('nk_orders_order_id_seq')" 2>&1 | head -2
ERROR:  currval of sequence "nk_orders_order_id_seq" is not yet defined in this session
$ psql -tA -F '|' -c "select nextval('nk_orders_order_id_seq'), currval('nk_orders_order_id_seq')"
5|5
$ psql -c "INSERT INTO nk_orders (customer, placed) VALUES ('six', '2026-06-04') RETURNING order_id"
 order_id
----------
        6
(1 row)

INSERT 0 1
```


`currval` reports what this session last got, so in a fresh session it has nothing to report and says so rather than guessing. The second command asks for a number and then asks what it was, in one session, and gets the same value twice - and because it took number five, the next insert took six. Calling `nextval` by hand consumes a value exactly like an insert does.

### Moving a sequence

A sequence can be repositioned, both through the table and directly.

```console runnable
$ psql -c "ALTER TABLE nk_orders ALTER COLUMN order_id RESTART WITH 1000"
ALTER TABLE
$ psql -c "INSERT INTO nk_orders (customer, placed) VALUES ('thousand', '2026-06-05') RETURNING order_id"
 order_id
----------
     1000
(1 row)

INSERT 0 1
```


Through the table is the form to prefer: it says which column you mean and works whether the sequence was named by you or by the server. The next insert started at a thousand, as asked.

The direct form takes a number, and this is where the row we forced in earlier comes back.

```console runnable
$ psql -c "select setval('nk_orders_order_id_seq', 98)"
 setval
--------
     98
(1 row)
$ psql -c "INSERT INTO nk_orders (customer, placed) VALUES ('collide', '2026-06-06') RETURNING order_id" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nk_orders_pkey"
DETAIL:  Key (order_id)=(99) already exists.
```


The sequence was told to carry on from ninety-eight, handed out ninety-nine, and the primary key refused it, because the row with ninety-nine has been sitting there since we overrode the identity. This is the single most common way a generated key breaks in practice: somebody loaded rows with explicit keys - a restore, a migration, a fixture file - and left the sequence where it was. The symptom is a duplicate key error on an insert that mentions no key at all, and the repair is to move the sequence past the largest value in the table.

Truncation is the one operation that offers to reset the sequence for you.

```console runnable
$ psql -c "TRUNCATE nk_orders RESTART IDENTITY"
TRUNCATE TABLE
$ psql -c "INSERT INTO nk_orders (customer, placed) VALUES ('fresh', '2026-06-07') RETURNING order_id"
 order_id
----------
        1
(1 row)

INSERT 0 1
```


`RESTART IDENTITY` is part of the truncate, so the empty table starts again from one. Without it the table would be empty and the next key would be one thousand and one, which is sometimes what you want and never what you expect.

Finally, the catalog records the identity as a single character per column.

```console runnable
$ psql -tA -F '|' -c "select attname, attidentity, atttypid::regtype, attnotnull from pg_attribute where attrelid = 'nk_orders'::regclass and attnum > 0 order by attnum"
order_id|a|bigint|t
customer||text|t
placed||date|t
```


`a` is always, `d` is by default, and an empty string is neither. Note the second fact in that output: the identity column is `not null` and so are the two columns that were declared that way, which means the flag and the nullability are stored separately - the identity does not imply the constraint, the primary key does. [[the-catalogs]] has the rest of the column.

## By default, and the values a sequence loses

The other flavour of identity accepts a value when it is given one, and generates one when it is not. It is the right choice for a table that has to accept rows from somewhere that already assigned keys.

```console runnable
$ psql -c "CREATE TABLE nk_s1 (id int generated by default as identity primary key, code text unique)"
CREATE TABLE
$ psql -c "INSERT INTO nk_s1 (code) VALUES ('x') RETURNING id"
 id
----
  1
(1 row)

INSERT 0 1
$ psql -c "INSERT INTO nk_s1 (code) VALUES ('x') ON CONFLICT DO NOTHING RETURNING id"
 id
----
(0 rows)

INSERT 0 0
$ psql -c "INSERT INTO nk_s1 (code) VALUES ('y') RETURNING id"
 id
----
  3
(1 row)

INSERT 0 1
```


Look at the numbers: one, then nothing, then three. The middle statement conflicted with the unique constraint on the code and was skipped, and it had already taken number two on its way to finding that out. Values are consumed by the attempt, not by the success. This is the second source of gaps, and on a table that absorbs a daily feed with `ON CONFLICT DO NOTHING` it is the dominant one.

Because this column is `by default`, an explicit key is simply accepted.

```console runnable
$ psql -c "INSERT INTO nk_s1 (id, code) VALUES (50, 'z')"
INSERT 0 1
```


And a column can be switched from one flavour to the other without being rewritten, which is how you tighten a table that was loaded loosely.

```console runnable
$ psql -c "ALTER TABLE nk_s1 ALTER COLUMN id SET GENERATED ALWAYS"
ALTER TABLE
$ psql -c "INSERT INTO nk_s1 (id, code) VALUES (51, 'w')" 2>&1 | head -3
ERROR:  cannot insert a non-DEFAULT value into column "id"
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
```


Same refusal as before, same hint. The flag is all that changed.

One more property of an identity column: the sequence belongs to it. Drop the column and the sequence goes with it.

```console runnable
$ psql -tAc "select count(*) from pg_class where relname = 'nk_s1_id_seq'"
1
$ psql -c "ALTER TABLE nk_s1 DROP COLUMN id"
ALTER TABLE
$ psql -tAc "select count(*) from pg_class where relname = 'nk_s1_id_seq'"
0
```


One sequence before, none after. Nothing else in the database owned it, so nothing else had to be told. Keep that in mind for the next section, where exactly the same arrangement is made by hand and leaves a mess behind.

## Serial, the older spelling

Before identity columns, PostgreSQL offered `serial`, and a great deal of existing SQL still says it. It is not a type. It is an instruction to create an integer column, create a sequence, and set the column's default to draw from it.

```console runnable
$ psql -c "CREATE TABLE nk_s2 (id serial primary key, x text)"
CREATE TABLE
$ psql -c "\d nk_s2"
                            Table "public.nk_s2"
 Column |  Type   | Collation | Nullable |              Default
--------+---------+-----------+----------+-----------------------------------
 id     | integer |           | not null | nextval('nk_s2_id_seq'::regclass)
 x      | text    |           |          |
Indexes:
    "nk_s2_pkey" PRIMARY KEY, btree (id)
$ psql -tA -F '|' -c "select column_name, column_default, is_identity, identity_generation from information_schema.columns where table_name = 'nk_s2' order by ordinal_position"
id|nextval('nk_s2_id_seq'::regclass)|NO|
x||NO|
```


The difference is right there in the default: a function call on the sequence instead of the words generated always as identity. The information schema agrees - the column has a default and is not an identity column. Which means the column has no opinion about who supplies its value.

```console runnable
$ psql -c "INSERT INTO nk_s2 (id, x) VALUES (2, 'explicit')"
INSERT 0 1
$ psql -c "INSERT INTO nk_s2 (x) VALUES ('first') RETURNING id"
 id
----
  1
(1 row)

INSERT 0 1
$ psql -c "INSERT INTO nk_s2 (x) VALUES ('second') RETURNING id" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nk_s2_pkey"
DETAIL:  Key (id)=(2) already exists.
```


The explicit insert put a two in the table without touching the sequence. The next insert drew one, which was free. The one after that drew two, which was not, and the primary key refused it. A serial column cannot tell you that you are about to do this; the default is only a default, and a supplied value silently replaces it. This is the same break as the identity collision earlier, reached without any override syntax at all - which is the practical argument for identity columns over serial.

So convert it. The first attempt fails for a reason worth seeing.

```console runnable
$ psql -c "ALTER TABLE nk_s2 ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY" 2>&1 | head -3
ERROR:  column "id" of relation "nk_s2" already has a default value
$ psql -c "ALTER TABLE nk_s2 ALTER COLUMN id DROP DEFAULT" -c "ALTER TABLE nk_s2 ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY"
ALTER TABLE
ALTER TABLE
$ psql -tA -F '|' -c "select attidentity from pg_attribute where attrelid = 'nk_s2'::regclass and attname = 'id'"
a
```


A column cannot have both a default and an identity, so the recipe is two statements: drop the default, then add the identity. The catalog now says `a`, and the column is a proper identity column.

What it does not say is what happened to the sequences.

```console runnable
$ psql -tA -F '|' -c "select relname, relkind from pg_class where relname like 'nk_s2%' order by relname"
nk_s2|r
nk_s2_id_seq|S
nk_s2_id_seq1|S
nk_s2_pkey|i
$ psql -tA -F '|' -c "select pg_get_serial_sequence('nk_s2', 'id')"
public.nk_s2_id_seq
```
```console runnable
$ psql -tA -F '|' -c "select objid::regclass::text from pg_depend where refobjid = 'nk_s2'::regclass and refobjsubid = 1 and deptype = 'i'"
nk_s2_id_seq1
$ psql -tA -F '|' -c "select 'nk_s2_id_seq' as seq, last_value, is_called from nk_s2_id_seq union all select 'nk_s2_id_seq1', last_value, is_called from nk_s2_id_seq1"
nk_s2_id_seq|2|t
nk_s2_id_seq1|1|f
```


There are two. The serial's sequence is still there, still owned by the column - dropping the default did not change that - and `ADD GENERATED` created a second one, named the same way with a one on the end. The supported lookup function returns the older of the two, which is now the wrong answer: the internal dependency recorded in the catalog names the new sequence as the one the identity draws from. And look at where each stands. The old one is at two, having been called. The new one is at one, never called, which means the next insert will try to write the key one.

```console runnable
$ psql -c "INSERT INTO nk_s2 (x) VALUES ('third') RETURNING id" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nk_s2_pkey"
DETAIL:  Key (id)=(1) already exists.
$ psql -c "INSERT INTO nk_s2 (x) VALUES ('fourth') RETURNING id" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nk_s2_pkey"
DETAIL:  Key (id)=(2) already exists.
$ psql -tA -F '|' -c "select id, x from nk_s2 order by id"
1|first
2|explicit
```


Two inserts, two collisions, and the table is exactly as it was. Both of the keys the new sequence is about to hand out are already in the table, because the new sequence started from scratch and nobody looked at the rows. This is what a migration that converts serial columns to identity columns does if it stops at the two statements that make the schema look right.

The repair is the one from the earlier section, and then the leftover sequence can go.

```console runnable
$ psql -c "ALTER TABLE nk_s2 ALTER COLUMN id RESTART WITH 3"
ALTER TABLE
$ psql -c "INSERT INTO nk_s2 (x) VALUES ('third') RETURNING id"
 id
----
  3
(1 row)

INSERT 0 1
$ psql -tA -F '|' -c "select last_value, is_called from nk_s2_id_seq1"
3|t
```


Restart past the largest key in the table and the next insert is fine. Now the orphan.

```console runnable
$ psql -c "DROP SEQUENCE nk_s2_id_seq" 2>&1 | head -3
DROP SEQUENCE
$ psql -tA -F '|' -c "select relname, relkind from pg_class where relname like 'nk_s2%' order by relname"
nk_s2|r
nk_s2_id_seq1|S
nk_s2_pkey|i
$ psql -tA -F '|' -c "select pg_get_serial_sequence('nk_s2', 'id')"
public.nk_s2_id_seq1
```


The old sequence drops cleanly - nothing depends on it in the direction that would block the drop - and with it out of the way the lookup function finally names the right object. The complete recipe for a serial column, then, is four statements: drop the default, add the identity, restart it past the maximum, drop the old sequence. [[changing-a-live-schema]] and [[migrations]] cover the rest of what a conversion like this has to be careful about.

## A sequence that runs out

A sequence has bounds, and they are worth seeing hit, because the error is distinctive and the first time you meet it will be in production at two in the morning.

```console runnable
$ psql -c "CREATE SEQUENCE nk_free AS smallint MAXVALUE 3"
CREATE SEQUENCE
$ psql -tA -F '|' -c "select nextval('nk_free'), nextval('nk_free'), nextval('nk_free')"
1|2|3
$ psql -tAc "select nextval('nk_free')" 2>&1 | head -2
ERROR:  nextval: reached maximum value of sequence "nk_free" (3)
```


Three values and then a refusal that names the sequence and prints the maximum it reached. The type here was declared as `smallint` with a maximum of three to make it quick; the principle is the same at two billion.

A sequence can also be told to wrap.

```console runnable
$ psql -c "ALTER SEQUENCE nk_free CYCLE"
ALTER SEQUENCE
$ psql -tAc "select nextval('nk_free')"
1
```


Back to one. `CYCLE` is right for a sequence that generates something genuinely cyclic - a slot, a rotation, a bucket - and catastrophic for a primary key, where it turns an obvious error into a duplicate key on a row that looks innocent. The default is the refusal, and that is the correct default.

## An integer that runs out

The famous version of this is the four-byte key, and the detail everybody gets wrong is which object runs out first.

```console runnable
$ psql -c "CREATE TABLE nk_small (id serial primary key, x text)"
CREATE TABLE
$ psql -tAc "select setval('nk_small_id_seq', 2147483646)"
2147483646
$ psql -c "INSERT INTO nk_small (x) VALUES ('nearly') RETURNING id"
     id
------------
 2147483647
(1 row)

INSERT 0 1
```


The sequence was positioned one short of the largest signed four-byte integer, and the insert took the last legal value. Now the next one.

```console runnable
$ psql -c "INSERT INTO nk_small (x) VALUES ('over') RETURNING id" 2>&1 | head -3
ERROR:  nextval: reached maximum value of sequence "nk_small_id_seq" (2147483647)
$ psql -tA -F '|' -c "select data_type, max_value from pg_sequences where sequencename = 'nk_small_id_seq'"
integer|2147483647
```


Read the error carefully: it is not the column complaining about its width, it is the sequence refusing to go past its maximum, because a serial's sequence is created with the type of the column. The column is still an `integer` and would also have failed, but the sequence failed first.

Which means widening the column is not enough.

```console runnable
$ psql -c "ALTER TABLE nk_small ALTER COLUMN id TYPE bigint"
ALTER TABLE
$ psql -c "INSERT INTO nk_small (x) VALUES ('over again') RETURNING id" 2>&1 | head -3
ERROR:  nextval: reached maximum value of sequence "nk_small_id_seq" (2147483647)
```


The column is now a `bigint`, the table was rewritten to make it so, and the insert fails with exactly the same error as before, because nothing told the sequence.

```console runnable
$ psql -c "ALTER SEQUENCE nk_small_id_seq AS bigint"
ALTER SEQUENCE
$ psql -c "INSERT INTO nk_small (x) VALUES ('roomy') RETURNING id"
     id
------------
 2147483648
(1 row)

INSERT 0 1
$ psql -tA -F '|' -c "select atttypid::regtype from pg_attribute where attrelid = 'nk_small'::regclass and attname = 'id'"
bigint
```


`ALTER SEQUENCE ... AS bigint` raises the bound, and the insert gets the first value past the four-byte limit. Two statements, not one, and on a large table the first of them rewrites every row and every index while holding an exclusive lock - which is why the column is declared `bigint` from the start by anyone who has done this once. Eight bytes instead of four, against a two-billion-row ceiling you cannot raise cheaply, is not a close decision.

An identity column declared as `bigint` has none of this problem: its sequence is created with the column's type, so the bound is already nine quintillion.

## Keys that are not numbers

The third option is a uuid: sixteen bytes of mostly random data, generated anywhere, needing no coordination with the server at all. That last property is the point - a client, a queue consumer or an offline device can make keys without asking anyone, and two of them will not collide.

PostgreSQL 18 generates two versions and can take them apart.

```console runnable
$ psql -tA -F '|' -c "select length(uuidv4()::text), uuid_extract_version(uuidv4()), uuid_extract_version(uuidv7()), uuid_extract_version(gen_random_uuid())"
36|4|7|4
$ psql -tA -F '|' -c "select uuid_extract_timestamp(uuidv4()) is null, uuid_extract_timestamp(uuidv7()) > now() - interval '1 minute'"
t|t
```


Thirty-six characters as text, and the version is readable from the value itself. Version four is random. Version seven starts with a millisecond timestamp, which is why the extraction function returns a time for it and nothing for version four. `gen_random_uuid` is the older name for the version four generator and is still there.

Sizes first, because they are the easy part.

```console runnable
$ psql -tA -F '|' -c "select pg_column_size(uuidv4()), pg_column_size(1::bigint), pg_column_size(1::int), pg_column_size('9780201038019'::text)"
16|8|4|17
```


Sixteen bytes against eight for a `bigint` and four for an `integer`, and seventeen for the thirteen-character book number - so a uuid key is twice a `bigint` and about the same as a short text key. [[data-types]] has the type itself.

The interesting difference is not size, it is order.

```console runnable
$ psql -tAc "with s as (select n, uuidv7() as u from generate_series(1, 100) n) select array_agg(u order by u) = array_agg(u order by n) from s"
t
$ psql -tAc "with s as (select n, uuidv4() as u from generate_series(1, 100) n) select array_agg(u order by u) = array_agg(u order by n) from s"
f
```


A hundred version seven values generated in sequence sort into the order they were generated. A hundred version four values do not. That is the whole story about index behaviour, and it is measurable: insert the same number of rows into three tables keyed three ways.

```console runnable
$ psql -c "CREATE TABLE nk_u4 (id uuid primary key, pad text)"
CREATE TABLE
$ psql -c "INSERT INTO nk_u4 select uuidv4(), 'x' from generate_series(1, 200000)"
INSERT 0 200000
$ psql -c "CREATE TABLE nk_u7 (id uuid primary key, pad text)"
CREATE TABLE
$ psql -c "INSERT INTO nk_u7 select uuidv7(), 'x' from generate_series(1, 200000)"
INSERT 0 200000
$ psql -c "CREATE TABLE nk_b8 (id bigint generated always as identity primary key, pad text)"
CREATE TABLE
$ psql -c "INSERT INTO nk_b8 (pad) select 'x' from generate_series(1, 200000)"
INSERT 0 200000
```


Two hundred thousand rows each. Now the indexes.

```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_relation_size('nk_u4_pkey')), pg_size_pretty(pg_relation_size('nk_u7_pkey')), pg_size_pretty(pg_relation_size('nk_b8_pkey'))"
8552 kB|6184 kB|4408 kB
$ psql -tA -F '|' -c "select pg_size_pretty(pg_table_size('nk_u4')), pg_size_pretty(pg_table_size('nk_b8'))"
10224 kB|8688 kB
```


The random uuid index is the largest by a wide margin, the time-ordered uuid index is noticeably smaller, and the `bigint` index is the smallest of the three - which is partly the eight bytes against sixteen and partly something else. The supplied module `pgstattuple` can show the something else.

```console runnable
$ psql -c "CREATE EXTENSION IF NOT EXISTS pgstattuple"
CREATE EXTENSION
$ psql -tA -F '|' -c "select leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('nk_u4_pkey')"
1061|65.09|49.67
$ psql -tA -F '|' -c "select leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('nk_u7_pkey')"
767|89.91|0
$ psql -tA -F '|' -c "select leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('nk_b8_pkey')"
547|89.95|0
```


There it is. The two ordered indexes are over ninety percent full with no fragmentation, because every new key belonged at the right-hand edge of the tree and filled a page before moving on. The random index is sixty-five percent full with half its leaf pages out of physical order, because every insert landed on a random page, split it when it was full, and left two half-empty pages behind. More pages, less of each page used, and a working set that does not fit in memory as well as it should. The same effect shows up in write-ahead log volume and in cache behaviour; this is the reason a time-ordered uuid exists.

So: a uuid when keys must be made away from the server, version seven unless you need the unguessability of version four, and a `bigint` identity otherwise.

## Both keys at once

Now the shape that nearly every schema wants. A generated primary key for the joins and the foreign keys, and a unique constraint on the natural key so the database still knows what a duplicate is.

```console runnable
$ psql -c "CREATE TABLE nk_iso (id int generated always as identity primary key, code text not null unique, name text not null)"
CREATE TABLE
$ psql -c "INSERT INTO nk_iso (code, name) VALUES ('gb', 'United Kingdom'), ('de', 'Germany'), ('cz', 'Czechia') RETURNING id, code"
 id | code
----+------
  1 | gb
  2 | de
  3 | cz
(3 rows)

INSERT 0 3
```


Three countries, three generated keys, and the real identifier beside them.

```console runnable
$ psql -c "INSERT INTO nk_iso (code, name) VALUES ('de', 'Germany again')" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nk_iso_code_key"
DETAIL:  Key (code)=(de) already exists.
```


The duplicate is refused by name: the constraint created for the unique column, not the primary key. That is the database enforcing the fact rather than the application remembering to check - see [[constraints]] for the rest of what a unique constraint will and will not do.

And the natural key can now change without disturbing anything.

```console runnable
$ psql -c "UPDATE nk_iso SET code = 'uk' WHERE code = 'gb'"
UPDATE 1
```


One row, one column, no cascade, no child rows rewritten, because nothing references the code. Every foreign key in the schema points at the generated number.

```console runnable
$ psql -c "\d nk_iso"
                         Table "public.nk_iso"
 Column |  Type   | Collation | Nullable |           Default
--------+---------+-----------+----------+------------------------------
 id     | integer |           | not null | generated always as identity
 code   | text    |           | not null |
 name   | text    |           | not null |
Indexes:
    "nk_iso_pkey" PRIMARY KEY, btree (id)
    "nk_iso_code_key" UNIQUE CONSTRAINT, btree (code)
```


Both keys are visible in the table description: the primary key index on the generated column and the unique constraint on the natural one. That is the whole pattern.

Leave the unique constraint off and the surrogate key stops protecting anything.

```console runnable
$ psql -c "CREATE TABLE nk_cc (id int generated always as identity primary key, code text, name text)"
CREATE TABLE
$ psql -c "INSERT INTO nk_cc (code, name) VALUES ('de', 'Germany'), ('de', 'Germany')"
INSERT 0 2
$ psql -tA -F '|' -c "select code, count(*), string_agg(id::text, ',' order by id) from nk_cc group by code having count(*) > 1"
de|2|1,2
```


Two rows, two keys, one country. The table is doing what it was told; nobody told it that two countries with the same code are the same country. A surrogate primary key is a promise about rows and says nothing about facts, which is why the natural key still has to be declared even when it is not the primary key.

## A composite key that grows downwards

One more argument for the generated key, and it is the one that bites in practice rather than in principle. A natural key made of several columns does not stay the same size as it travels down the schema.

```console runnable
$ psql -c "CREATE TABLE nk_wide_fk (order_no text, sku text, qty int, primary key (order_no, sku))"
CREATE TABLE
$ psql -c "CREATE TABLE nk_grand (order_no text, sku text, serial_no text, primary key (order_no, sku, serial_no), foreign key (order_no, sku) references nk_wide_fk)"
CREATE TABLE
$ psql -c "\d nk_grand"
              Table "public.nk_grand"
  Column   | Type | Collation | Nullable | Default
-----------+------+-----------+----------+---------
 order_no  | text |           | not null |
 sku       | text |           | not null |
 serial_no | text |           | not null |
Indexes:
    "nk_grand_pkey" PRIMARY KEY, btree (order_no, sku, serial_no)
Foreign-key constraints:
    "nk_grand_order_no_sku_fkey" FOREIGN KEY (order_no, sku) REFERENCES nk_wide_fk(order_no, sku)
```


The parent is keyed on two columns, so the child's foreign key is two columns, and because the child needs its own identity within the parent its primary key is three. A grandchild would carry four. Every join in that tree is a multi-column join, every index entry carries all of it, and every piece of application code that handles one of these rows has to pass three values around to say which row it means.

The foreign key still works exactly as it should, naming both columns when it refuses.

```console runnable
$ psql -c "INSERT INTO nk_wide_fk VALUES ('ORD-2026-0001', 'tea', 2)" -c "INSERT INTO nk_grand VALUES ('ORD-2026-0001', 'tea', 'SN-1'), ('ORD-2026-0001', 'tea', 'SN-2')"
INSERT 0 1
INSERT 0 2
$ psql -c "INSERT INTO nk_grand VALUES ('ORD-2026-0002', 'tea', 'SN-3')" 2>&1 | head -3
ERROR:  insert or update on table "nk_grand" violates foreign key constraint "nk_grand_order_no_sku_fkey"
DETAIL:  Key (order_no, sku)=(ORD-2026-0002, tea) is not present in table "nk_wide_fk".
```


And the bytes add up.

```console runnable
$ psql -tA -F '|' -c "select sum(pg_column_size(order_no) + pg_column_size(sku) + pg_column_size(serial_no)) from nk_grand"
46
```


Forty-six bytes of key for two rows. The same two rows under a generated key would carry eight each, and the child would reference the parent with one column. This is the cost people underestimate, because it does not appear until the third table.

## Other engines

MySQL has no sequences at all. What it has is a per-table counter attached to a column.

```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS nk_a, nk_b, nk_c"
$ mysql learner -e "create table nk_a (id int auto_increment primary key, x text); insert into nk_a (x) values ('a'), ('b'); select id, x from nk_a; select last_insert_id();"
id	x
1	a
2	b
last_insert_id()
1
```


`AUTO_INCREMENT` on an integer column, and `LAST_INSERT_ID` to read back what the last statement generated for this connection - the equivalent of `RETURNING` and, importantly, it returns the first value a multi-row insert generated rather than the last.

The restrictions come from the counter being per table rather than an object in its own right.

```console runnable
$ mysql learner -e "create table nk_b (a int auto_increment, b int auto_increment, primary key (a));" 2>&1 | head -3
ERROR 1075 (42000) at line 1: Incorrect table definition; there can be only one auto column and it must be defined as a key
$ mysql learner -e "create table nk_b (a int auto_increment, b int);" 2>&1 | head -3
ERROR 1075 (42000) at line 1: Incorrect table definition; there can be only one auto column and it must be defined as a key
```


The same error twice, from two different mistakes: a table can have only one such column, and the column has to be a key. Both facts fall out of the counter being stored with the table and maintained by the index.

Supplying a value does more than it does in PostgreSQL.

```console runnable
$ mysql learner -e "insert into nk_a (id, x) values (10, 'ten'); insert into nk_a (x) values ('eleven'); select id, x from nk_a order by id;"
id	x
1	a
2	b
10	ten
11	eleven
$ mysql learner -e "show create table nk_a\G" 2>&1 | head -12
*************************** 1. row ***************************
       Table: nk_a
Create Table: CREATE TABLE `nk_a` (
  `id` int NOT NULL AUTO_INCREMENT,
  `x` text,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB AUTO_INCREMENT=12 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```


Inserting ten moved the counter past it, so the next row got eleven rather than colliding - MySQL keeps the counter at least one above the largest value it has seen. The table definition carries the counter as a table option, which is why a dump of the table includes where the counter stands.

The gaps are there too.

```console runnable
$ mysql learner -e "start transaction; insert into nk_a (x) values ('rolled'); rollback; insert into nk_a (x) values ('after'); select id, x from nk_a order by id;"
id	x
1	a
2	b
10	ten
11	eleven
13	after
```


The rolled-back insert consumed twelve. And the counter can be set directly, with the same statement that creates tables and columns.

```console runnable
$ mysql learner -e "alter table nk_a auto_increment = 100; insert into nk_a (x) values ('hundred'); select max(id) from nk_a;"
max(id)
100
```


For keys that are not numbers, MySQL has a uuid function and a pair of conversions to and from the sixteen-byte form.

```console runnable
$ mysql learner -e "select length(uuid()), length(uuid_to_bin(uuid()));"
length(uuid())	length(uuid_to_bin(uuid()))
36	16
```


Thirty-six characters or sixteen bytes. The binary form matters more here than it does in PostgreSQL, because InnoDB clusters the table on its primary key - the rows are physically stored in primary key order and every secondary index carries the primary key as its pointer. A random uuid primary key in InnoDB therefore pays the fragmentation cost on the table itself rather than just on an index, and pays the width in every secondary index.

Which also means a natural primary key is a more consequential choice there than here.

```console runnable
$ mysql learner -e "create table nk_c (code char(2) primary key, name text) engine=innodb; insert into nk_c values ('de', 'Germany'); select code, name from nk_c;"
code	name
de	Germany
$ mysql learner -e "DROP TABLE nk_a, nk_c"
```


The two-character country code is the physical order of that table, and any secondary index on it would carry those two characters in every entry. Short natural keys suit a clustered engine better than long ones do, and this is the one place where the natural key argument has a storage reason behind it rather than a philosophical one.

SQLite starts from somewhere else entirely: every ordinary table already has a sixty-four-bit integer key called the rowid, and the only question is whether one of your columns is an alias for it.

```console runnable
$ mkdir -p /home/learner/lab/nk ; rm -f /home/learner/lab/nk/nk.db
$ sqlite3 /home/learner/lab/nk/nk.db "create table nk_t (id integer primary key, x text); insert into nk_t (x) values ('a'), ('b'); select id, x from nk_t; select last_insert_rowid();"
1|a
2|b
2
```


The exact spelling `integer primary key` makes the column the rowid, which is why it filled itself in without a default, and `last_insert_rowid` reads it back. Nothing was generated by a sequence; the value is one past the largest rowid in the table.

One past the largest, which is not the same as never repeating.

```console runnable
$ sqlite3 /home/learner/lab/nk/nk.db "delete from nk_t where id = 2; insert into nk_t (x) values ('c'); select id, x from nk_t;"
1|a
2|c
```


The second row was deleted and the next insert took its number back. For a key that has been handed out to anything outside the database that is a real hazard, and the fix is a keyword.

```console runnable
$ sqlite3 /home/learner/lab/nk/nk.db "create table nk_u (id integer primary key autoincrement, x text); insert into nk_u (x) values ('a'), ('b'); delete from nk_u where id = 2; insert into nk_u (x) values ('c'); select id, x from nk_u; select name, seq from sqlite_sequence;"
1|a
3|c
nk_u|3
```


With `AUTOINCREMENT` the deleted number is not reused, and the reason is visible: SQLite keeps the high-water mark in a table of its own, one row per table that asked for it. That table is the closest thing SQLite has to a sequence.

The spelling really is exact, and getting it wrong is quiet.

```console runnable
$ sqlite3 /home/learner/lab/nk/nk.db "create table nk_v (id int primary key, x text); insert into nk_v (x) values ('a'); select typeof(id), id is null, x from nk_v;"
null|1|a
```


`int primary key` is not `integer primary key`, so the column is not the rowid, so nothing filled it in, so the primary key is null - which SQLite allows, because in an ordinary table a primary key is implemented as a unique index and a unique index tolerates nulls. The typeof function reports null and the comparison confirms it. One missing letter and the key is gone.

For a genuine natural key there is a table form that drops the rowid entirely.

```console runnable
$ sqlite3 /home/learner/lab/nk/nk.db "create table nk_w (code text primary key, name text) without rowid; insert into nk_w values ('de', 'Germany'); select rowid from nk_w;" 2>&1 | head -3
Error: in prepare, no such column: rowid
  select rowid from nk_w;
         ^--- error here
$ sqlite3 /home/learner/lab/nk/nk.db ".schema nk_w"
CREATE TABLE nk_w (code text primary key, name text) without rowid;
```


`WITHOUT ROWID` stores the table in primary key order with no hidden integer at all, which is the right choice for a small lookup table keyed on a short text code - and, as the error shows, there is then no rowid to ask for. It is SQLite's clustered table, with the same trade-offs InnoDB has.

Finally, the pragma that tells you which columns are in the key.

```console runnable
$ sqlite3 /home/learner/lab/nk/nk.db "pragma table_info(nk_t);"
0|id|INTEGER|0||1
1|x|TEXT|0||0
```


The last column of each row is the position in the primary key, which is one for the rowid alias and zero for everything else. There is no uuid function anywhere in the shell, so a uuid key in SQLite is a string your application generates.

## Check yourself

```quiz
id: nk-candidate-key
question: "Which of these disqualifies a value from being a primary key?"
options:
  - text: It is assigned by something outside the database after the row is created
    correct: true
  - text: It is text rather than a number
    correct: false
  - text: It is longer than eight bytes
    correct: false
  - text: It is also stored in another table
    correct: false
explain: "A key has to exist when the row does, be unique in the world rather than in today's data, and never change. Width and type are costs; they do not disqualify anything."
```

```quiz
id: nk-cascade-cost
question: "A foreign key is declared ON UPDATE CASCADE and the parent's key changes. What does that one statement do?"
options:
  - text: Rewrites every referencing row in every referencing table, with an index entry for each
    correct: true
  - text: Nothing until the child rows are next read
    correct: false
  - text: Updates the parent and marks the children for a later background fix
    correct: false
  - text: Updates the parent only, since the children hold a reference rather than a copy
    correct: false
explain: "A child row holds a copy of the parent's key, so the cascade has to write all of them, inside the same transaction. It also leaves every report, cache and printed document that captured the old value disagreeing with the database."
```

```quiz
id: nk-email-unique
question: "A primary key on an email column holds both ada@example.com and Ada@Example.com. Why?"
options:
  - text: They are different strings, and the constraint compares strings
    correct: true
  - text: The primary key was created without a unique index
    correct: false
  - text: The default collation ignores case when sorting but not when comparing for uniqueness
    correct: false
  - text: The column is nullable, so duplicates are allowed
    correct: false
explain: "Uniqueness is only as meaningful as the comparison behind it. The repair is to normalise what is compared - a unique index on lower of the column, or a case-insensitive type - so the constraint enforces what you meant."
```

```quiz
id: nk-returning
question: "You insert a row into a table with an identity column. How do you learn the key that was generated?"
options:
  - text: RETURNING the column in the insert, or currval of its sequence in the same session
    correct: true
  - text: Select the maximum of the column afterwards
    correct: false
  - text: Read it from the row count the insert reports
    correct: false
  - text: Select the row back by its other columns
    correct: false
explain: "The maximum is wrong under concurrency - another session may have inserted a larger one - and the row may not be identifiable by its other columns at all. RETURNING is the reliable answer; currval works because it is per session."
```

```quiz
id: nk-gaps
question: "Which of these leaves a permanent gap in a generated key?"
options:
  - text: A rolled-back insert, a skipped conflicting insert, a crash, and a deleted row
    correct: true
  - text: Only a deleted row
    correct: false
  - text: Only a crash, since a rollback returns the value
    correct: false
  - text: None of them; a sequence is transactional like everything else
    correct: false
explain: "A sequence is deliberately outside transaction control, because a value that came back on rollback would make every session wait for every other one. The gaps are the price of concurrent inserts, and a key that must have no holes needs a second column."
```

```quiz
id: nk-collision
question: "An insert that mentions no key at all fails with a duplicate key error. What happened?"
options:
  - text: Rows were loaded with explicit keys and the sequence was left where it was
    correct: true
  - text: Two sessions inserted at the same moment and both got the same number
    correct: false
  - text: The sequence wrapped around past its maximum
    correct: false
  - text: The primary key index is corrupt and has to be rebuilt
    correct: false
explain: "A restore, a migration or a fixture file that supplies keys does not move the sequence, so it hands out numbers the table already holds. The repair is to restart the sequence past the largest value in the column."
```

```quiz
id: nk-serial-convert
question: "A serial column has its default dropped and an identity added. What is left behind?"
options:
  - text: The old sequence, still owned by the column, and a new one that starts from scratch
    correct: true
  - text: Nothing; the identity adopts the existing sequence and its position
    correct: false
  - text: The old sequence, renamed to match the identity
    correct: false
  - text: A new sequence positioned at the largest value in the column
    correct: false
explain: "Both sequences exist afterwards, the supported lookup function names the older one, and the new one begins at its start value - so the next inserts collide with rows that are already there. The conversion needs four statements, not two."
```

```quiz
id: nk-int-ceiling
question: "A table with a serial integer key reaches two billion rows. Which object refuses the next insert first?"
options:
  - text: The sequence, because a serial's sequence is created with the type of the column
    correct: true
  - text: The column, with an integer out of range error
    correct: false
  - text: The primary key index, which cannot hold more entries
    correct: false
  - text: Neither; the value silently wraps to a negative number
    correct: false
explain: "The error names the sequence and prints the maximum it reached. Widening the column does not change it, because the sequence has a maximum of its own - which is why both have to be altered, and why a growing table is declared bigint from the start."
```

```quiz
id: nk-uuid-order
question: "Why is an index on a time-ordered uuid denser than one on a random uuid?"
options:
  - text: Every new key belongs at the right-hand edge of the tree, so pages fill before the next one is used
    correct: true
  - text: Time-ordered uuids are shorter, so more of them fit on a page
    correct: false
  - text: The random index stores the values compressed, which costs space
    correct: false
  - text: The planner vacuums an ordered index more often
    correct: false
explain: "Both values are sixteen bytes. The difference is where they land: a random key splits a random page and leaves two half-empty ones behind, which shows up as a lower leaf density, more leaf pages and fragmentation."
```

```mistakes
- mistake: Making an email address or a phone number the primary key
  fix: Give the table a generated key and put a unique constraint on the address. The constraint keeps the fact enforced; the generated key keeps the change from spreading.
- mistake: Treating a generated key as a count, or renumbering rows to close the gaps
  fix: Accept the gaps and add a separate numbering column if a user has to see consecutive numbers. Renumbering rewrites every child row and every reference anybody has already recorded.
- mistake: Restoring or migrating rows with explicit keys and leaving the sequence behind
  fix: Restart the sequence past the largest value in the column as the last step of the load. The symptom otherwise is a duplicate key error on an insert that mentions no key.
- mistake: Declaring a growing table's key as an integer to save four bytes
  fix: Declare it bigint. The ceiling is two billion, the fix is a table rewrite under an exclusive lock, and the saving is four bytes a row.
- mistake: Widening the column when a serial key runs out and expecting that to be enough
  fix: Alter the sequence as well. The column's type and the sequence's maximum are separate, and the sequence is the one that refused first.
- mistake: Using a random uuid as the primary key of a clustered table
  fix: Measure it first, and prefer a time-ordered uuid. In an engine that stores rows in primary key order the random key fragments the table itself, not just an index, and every secondary index carries the key.
- mistake: Dropping the natural key's unique constraint because the table has a surrogate primary key
  fix: Keep it. A generated key promises that no row is written twice; only the unique constraint promises that no fact is.
- mistake: Hard coding a sequence name built from the table and column
  fix: Ask for it with pg_get_serial_sequence, which returns the sequence actually feeding the column - and check the result after a conversion, when two sequences may exist.
- mistake: Writing int primary key in SQLite and expecting the rowid alias
  fix: Write integer primary key, exactly. Anything else is an ordinary column, so nothing fills it in and the key ends up null.
- mistake: Reading LAST_INSERT_ID after a multi-row insert in MySQL and treating it as the last key
  fix: It is the first value the statement generated. Compute the rest from the row count, or insert one row at a time when you need each key.
```

## Practice

```task
id: xk-the-key-that-changed
title: "Change a key that is made of data"
goal: |
  Work in `/home/learner/lab/nk-lab/natural`. The setup has built `xk_books (isbn text primary
  key, title text)` with three rows and `xk_lines (isbn text references xk_books, qty int)` with
  three lines, two of which point at the same book.

  The publisher reissues `9780201038019` as `9780201896831`. Collect the refusal that comes back,
  make the change happen properly, measure what the key costs in the child table, and then build
  the same pair of tables with a generated key and a unique constraint on the number instead.

  Write four files:

  1. `blocked.txt`: two lines, the error and its detail when the book's number is updated while
     the plain foreign key is in force.
  2. `cascade.txt`: one line, pipe separated - the number of lines carrying the old number and the
     number carrying the new one, after the foreign key has been redeclared to follow its parent
     and the update has gone through.
  3. `bytes.txt`: one line, pipe separated - the total bytes the three lines spend on the book
     number, and what the same three rows would spend on an eight byte integer.
  4. `dup.txt`: two lines, the error and its detail when the same number is inserted twice into
     the surrogate keyed table `xk_books2 (book_id bigint generated always as identity primary
     key, isbn text not null unique, title text)`.
folder: /home/learner/lab/nk-lab/natural
setup: |
  mkdir -p /home/learner/lab/nk-lab/natural
  rm -f /home/learner/lab/nk-lab/natural/*.txt
  psql -q -c "DROP TABLE IF EXISTS xk_lines, xk_books, xk_lines2, xk_books2" 2>/dev/null
  psql -q -c "CREATE TABLE xk_books (isbn text primary key, title text)" 2>/dev/null
  psql -q -c "INSERT INTO xk_books VALUES ('9780201038019', 'Art of Programming'), ('9780131103627', 'The C Book'), ('9781593272283', 'Learn Haskell')" 2>/dev/null
  psql -q -c "CREATE TABLE xk_lines (isbn text references xk_books, qty int)" 2>/dev/null
  psql -q -c "INSERT INTO xk_lines VALUES ('9780201038019', 1), ('9780131103627', 2), ('9780201038019', 3)" 2>/dev/null
hints:
  - "The refusal is two lines on standard error, so redirect it and keep the first two."
  - "A foreign key cannot be altered in place: drop the constraint and add it again with the on update clause."
  - "pg_column_size reports the bytes a single value occupies, header included, and it takes an expression as well as a column."
checks:
  - name: The foreign key refuses the change
    run: cd /home/learner/lab/nk-lab/natural && test -s blocked.txt && cat blocked.txt
    expect: |
      ERROR:  update or delete on table "xk_books" violates foreign key constraint "xk_lines_isbn_fkey" on table "xk_lines"
      DETAIL:  Key (isbn)=(9780201038019) is still referenced from table "xk_lines".
  - name: The cascade rewrote both lines
    run: cd /home/learner/lab/nk-lab/natural && test -s cascade.txt && cat cascade.txt
    expect: "0|2"
  - name: The key costs forty-two bytes where an integer would cost twenty-four
    run: cd /home/learner/lab/nk-lab/natural && test -s bytes.txt && cat bytes.txt
    expect: "42|24"
  - name: The unique constraint keeps the fact enforced
    run: cd /home/learner/lab/nk-lab/natural && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xk_books2_isbn_key"
      DETAIL:  Key (isbn)=(9780201038019) already exists.
solution: |
  cd ~/lab/nk-lab/natural
  psql -c "UPDATE xk_books SET isbn = '9780201896831' WHERE isbn = '9780201038019'" 2>&1 | head -2 > blocked.txt
  psql -q -c "ALTER TABLE xk_lines DROP CONSTRAINT xk_lines_isbn_fkey"
  psql -q -c "ALTER TABLE xk_lines ADD FOREIGN KEY (isbn) REFERENCES xk_books ON UPDATE CASCADE"
  psql -q -c "UPDATE xk_books SET isbn = '9780201896831' WHERE isbn = '9780201038019'"
  psql -q -tA -F '|' -c "select count(*) filter (where isbn = '9780201038019'), count(*) filter (where isbn = '9780201896831') from xk_lines" > cascade.txt
  psql -q -tA -F '|' -c "select sum(pg_column_size(isbn)), sum(pg_column_size(1::bigint)) from xk_lines" > bytes.txt
  psql -q -c "CREATE TABLE xk_books2 (book_id bigint generated always as identity primary key, isbn text not null unique, title text)"
  psql -q -c "INSERT INTO xk_books2 (isbn, title) VALUES ('9780201038019', 'Art of Programming')"
  psql -c "INSERT INTO xk_books2 (isbn, title) VALUES ('9780201038019', 'Art of Programming again')" 2>&1 | head -2 > dup.txt
  cat blocked.txt cascade.txt bytes.txt dup.txt
```

```task
id: xk-sequence-repair
title: "Repair a sequence that was left behind"
goal: |
  Work in `/home/learner/lab/nk-lab/seq`. The setup has built `xk_t (id int generated by default
  as identity primary key, x text)` and loaded three rows with their keys supplied, exactly as a
  restore or a fixture file would.

  Read where the sequence stands before you touch anything, collect the failure that arrangement
  causes, repair it, and then prove that a rolled back insert still takes a number with it.

  Write four files:

  1. `broken.txt`: two lines, the error and its detail from an insert that supplies no key.
  2. `seq.txt`: one line, pipe separated - the sequence's last value and whether it has been
     called, read before any insert is attempted.
  3. `fixed.txt`: one line, the key the same insert receives after the sequence has been moved
     past the largest value in the table.
  4. `ids.txt`: one key per line, in order, after a further insert has been rolled back and one
     more has been committed.
folder: /home/learner/lab/nk-lab/seq
setup: |
  mkdir -p /home/learner/lab/nk-lab/seq
  rm -f /home/learner/lab/nk-lab/seq/*.txt
  psql -q -c "DROP TABLE IF EXISTS xk_t" 2>/dev/null
  psql -q -c "CREATE TABLE xk_t (id int generated by default as identity primary key, x text)" 2>/dev/null
  psql -q -c "INSERT INTO xk_t (id, x) VALUES (1, 'one'), (2, 'two'), (3, 'three')" 2>/dev/null
hints:
  - "A sequence can be read like a one row table, and the column that says whether it has been called is next to the one that says where it is."
  - "Moving the sequence through the table names the column rather than the sequence, and takes the value the next insert should receive."
  - "A single psql invocation can hold several commands, which is how a transaction that ends in a rollback fits on one line."
checks:
  - name: The insert collides although it supplies no key
    run: cd /home/learner/lab/nk-lab/seq && test -s broken.txt && cat broken.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xk_t_pkey"
      DETAIL:  Key (id)=(1) already exists.
  - name: The sequence has never been called
    run: cd /home/learner/lab/nk-lab/seq && test -s seq.txt && cat seq.txt
    expect: "1|f"
  - name: The repaired sequence hands out the next free key
    run: cd /home/learner/lab/nk-lab/seq && test -s fixed.txt && cat fixed.txt
    expect: "4"
  - name: The rolled back insert left a gap
    run: cd /home/learner/lab/nk-lab/seq && test -s ids.txt && cat ids.txt
    expect: |
      1
      2
      3
      4
      6
solution: |
  cd ~/lab/nk-lab/seq
  psql -q -tA -F '|' -c "select last_value, is_called from xk_t_id_seq" > seq.txt
  psql -c "INSERT INTO xk_t (x) VALUES ('four')" 2>&1 | head -2 > broken.txt
  psql -q -c "ALTER TABLE xk_t ALTER COLUMN id RESTART WITH 4"
  psql -q -tAc "INSERT INTO xk_t (x) VALUES ('four') RETURNING id" > fixed.txt
  psql -q -c "BEGIN" -c "INSERT INTO xk_t (x) VALUES ('rolled')" -c "ROLLBACK"
  psql -q -c "INSERT INTO xk_t (x) VALUES ('six')"
  psql -q -tAc "select id from xk_t order by id" > ids.txt
  cat broken.txt seq.txt fixed.txt ids.txt
```

```task
id: xk-keys-that-are-not-numbers
title: "Weigh a random key against a time ordered one"
goal: |
  Work in `/home/learner/lab/nk-lab/uuid`. Nothing has been built for you except the extension
  that reports on index pages.

  Read what the two uuid generators produce, show that one of them sorts into the order it was
  generated and the other does not, then build `xk_u4` and `xk_u7`, each with a uuid primary key
  and fifty thousand rows from the matching generator, and compare the two indexes.

  Write four files:

  1. `versions.txt`: one line, pipe separated - the length of a uuid as text, the version of a
     value from each generator in turn, whether a timestamp can be extracted from the random one,
     and whether the timestamp extracted from the other one is within the last minute.
  2. `order.txt`: one line, pipe separated - for a hundred values from each generator in turn,
     whether sorting them by value gives the same order as generating them.
  3. `dense.txt`: one line, pipe separated - whether the time ordered index has the higher average
     leaf density, and whether it occupies fewer leaf pages.
  4. `dup.txt`: one line, the error alone when an existing key is inserted into `xk_u7` a second
     time.
folder: /home/learner/lab/nk-lab/uuid
setup: |
  mkdir -p /home/learner/lab/nk-lab/uuid
  rm -f /home/learner/lab/nk-lab/uuid/*.txt
  psql -q -c "DROP TABLE IF EXISTS xk_u4, xk_u7" 2>/dev/null
  psql -q -c "CREATE EXTENSION IF NOT EXISTS pgstattuple" 2>/dev/null
hints:
  - "uuid_extract_version reads the version out of the value itself, and uuid_extract_timestamp returns nothing for a version that has none."
  - "Collect the values with a generated series, keep the series number beside each one, and compare an array ordered by value with an array ordered by that number."
  - "pgstatindex reports avg_leaf_density and leaf_pages for an index named as a string."
checks:
  - name: The two generators are what they claim
    run: cd /home/learner/lab/nk-lab/uuid && test -s versions.txt && cat versions.txt
    expect: "36|4|7|t|t"
  - name: Only one of them keeps its order
    run: cd /home/learner/lab/nk-lab/uuid && test -s order.txt && cat order.txt
    expect: "t|f"
  - name: The ordered index is denser and smaller
    run: cd /home/learner/lab/nk-lab/uuid && test -s dense.txt && cat dense.txt
    expect: "t|t"
  - name: The key is still a key
    run: cd /home/learner/lab/nk-lab/uuid && test -s dup.txt && cat dup.txt
    expect: 'ERROR:  duplicate key value violates unique constraint "xk_u7_pkey"'
solution: |
  cd ~/lab/nk-lab/uuid
  psql -q -tA -F '|' -c "select length(uuidv4()::text), uuid_extract_version(uuidv4()), uuid_extract_version(uuidv7()), uuid_extract_timestamp(uuidv4()) is null, uuid_extract_timestamp(uuidv7()) > now() - interval '1 minute'" > versions.txt
  psql -q -tA -F '|' -c "with a as (select n, uuidv7() as u from generate_series(1, 100) n), b as (select n, uuidv4() as u from generate_series(1, 100) n) select (select array_agg(u order by u) = array_agg(u order by n) from a), (select array_agg(u order by u) = array_agg(u order by n) from b)" > order.txt
  psql -q -c "CREATE TABLE xk_u4 (id uuid primary key, pad text)"
  psql -q -c "INSERT INTO xk_u4 select uuidv4(), 'x' from generate_series(1, 50000)"
  psql -q -c "CREATE TABLE xk_u7 (id uuid primary key, pad text)"
  psql -q -c "INSERT INTO xk_u7 select uuidv7(), 'x' from generate_series(1, 50000)"
  psql -q -tA -F '|' -c "select (select avg_leaf_density from pgstatindex('xk_u7_pkey')) > (select avg_leaf_density from pgstatindex('xk_u4_pkey')), (select leaf_pages from pgstatindex('xk_u7_pkey')) < (select leaf_pages from pgstatindex('xk_u4_pkey'))" > dense.txt
  psql -c "INSERT INTO xk_u7 select id, 'again' from xk_u7 limit 1" 2>&1 | head -1 > dup.txt
  cat versions.txt order.txt dense.txt dup.txt
```
