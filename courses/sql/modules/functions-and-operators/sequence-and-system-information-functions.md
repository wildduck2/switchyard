---
id: sequence-and-system-information-functions
title: "System information functions"
summary: "Sequences first: nextval, currval and lastval, the two forms of setval, why a sequence is the one thing in PostgreSQL a rollback cannot undo, the sequence hiding behind a serial column and how to find it with pg_get_serial_sequence, what a cache setting does to the order of ids across sessions, and the one-line recipe that resyncs a sequence after an import. Then the functions that describe the server to itself: current_database and current_user, current_setting and set_config, pg_typeof and format_type, and the pg_get family that reconstructs the SQL text of a view, an index, a constraint, a default and a function."
minutes: 25
objectives:
  - Take values from a sequence with nextval, and read the last one back with currval and lastval
  - Say why currval raises in a session that has not called nextval
  - Use both forms of setval, and predict the next value each leaves behind
  - Explain why a rolled-back transaction still consumes a sequence value, and what that means for id gaps
  - Find the sequence behind a serial column with pg_get_serial_sequence, and resync it after an import
  - Predict what a cache setting does to the ids two sessions hand out
  - Ask the server for the current database, schema, user, version and settings
  - Read a type back with pg_typeof, and reconstruct an object's SQL with the pg_get family
sources:
  - title: "PostgreSQL sequence manipulation functions"
    url: https://www.postgresql.org/docs/18/functions-sequence.html
  - title: "PostgreSQL system information functions and operators"
    url: https://www.postgresql.org/docs/18/functions-info.html
resources:
  - title: "PostgreSQL CREATE SEQUENCE"
    url: https://www.postgresql.org/docs/18/sql-createsequence.html
    kind: reference
    note: "Every parameter the functions here read back: increment, start, min, max, cache and cycle."
  - title: "SQLite autoincrement"
    url: https://www.sqlite.org/autoinc.html
    kind: reference
    note: "Why the SQLite docs advise against AUTOINCREMENT, and what rowid does without it."
---

Two families that have nothing to do with each other except that both ask the server a question rather than compute a value. Sequences are a counter the server hands out, and they are the only object in PostgreSQL that a rollback cannot take back. The system information functions describe the session, the settings and the objects in the database, and they are how `psql` itself answers `\d`.

## A sequence is a counter

```console runnable
$ psql -c "create sequence s"
CREATE SEQUENCE
```

```console runnable
$ psql -c "select nextval('s'), nextval('s'), currval('s'), lastval()"
 nextval | nextval | currval | lastval
---------+---------+---------+---------
       1 |       2 |       2 |       2
(1 row)
```

`nextval` advances the counter and returns the new value. `currval` returns the value `nextval` last gave **in this session**, without advancing anything, and `lastval` does the same without naming a sequence — it uses whichever one `nextval` touched most recently.

That "in this session" is the whole design. Ask a fresh session:

```console runnable
$ psql -c "select currval('s')"
ERROR:  currval of sequence "s" is not yet defined in this session
```

The error is not a bug to work around. `currval` is defined to return your own last value and nobody else's, which is what makes it safe to use after an insert: no other session's `nextval` can change what it returns. A function that returned "the global last value" would be useless, because by the time you read it another session would have moved it.

## setval, in two forms

```console runnable
$ psql -c "select setval('s', 100)"
 setval
--------
    100
(1 row)
```

```console runnable
$ psql -c "select nextval('s')"
 nextval
---------
     101
(1 row)
```

The two-argument form sets the counter to 100 and marks it as already used, so the next value is 101. The three-argument form takes a flag saying whether the value counts as used:

```console runnable
$ psql -c "select setval('s', 200, false)"
 setval
--------
    200
(1 row)
```

```console runnable
$ psql -c "select nextval('s')"
 nextval
---------
     200
(1 row)
```

With `false`, 200 has not been handed out yet, so `nextval` returns 200 itself. The mnemonic: `setval(seq, n)` means "n was the last value I used"; `setval(seq, n, false)` means "n is the next value to use". Getting these the wrong way round is how an import ends up with one duplicate-key error on the first insert after it.

## A rollback does not give the value back

```console runnable
$ psql -c "begin; select nextval('s'); rollback;"
BEGIN
 nextval
---------
     201
(1 row)

ROLLBACK
```

```console runnable
$ psql -c "select nextval('s')"
 nextval
---------
     202
(1 row)
```

201 is gone. Sequences live outside transactions on purpose: if `nextval` were transactional, every session wanting an id would have to wait for every other session's transaction to finish, and a sequence would be the slowest object in the database. The price is that **sequence-generated ids have gaps**, and there is no setting that removes them.

So an id column is an identifier, not a count and not a position. A query that assumes `max(id)` equals the number of rows, or that ids are contiguous, is wrong the first time a transaction rolls back.

```console runnable
$ psql -x -c "select * from pg_sequences where sequencename = 's'"
-[ RECORD 1 ]-+--------------------
schemaname    | public
sequencename  | s
sequenceowner | learner
data_type     | bigint
start_value   | 1
min_value     | 1
max_value     | 9223372036854775807
increment_by  | 1
cycle         | f
cache_size    | 1
last_value    | 202
```

`pg_sequences` is a view over the catalog that shows every parameter without a `nextval` call. [[the-catalogs]] has the tables underneath it.

## The sequence behind a serial column

```console runnable
$ psql -c "create table tickets (id serial primary key, item text)"
CREATE TABLE
```

`serial` is not a type. It is shorthand that creates an `integer` column, creates a sequence, sets the column's default to `nextval` of that sequence, and makes the sequence owned by the column so that dropping the table drops it too. Finding its name is a function rather than a guess:

```console runnable
$ psql -c "select pg_get_serial_sequence('tickets', 'id')"
 pg_get_serial_sequence
------------------------
 public.tickets_id_seq
(1 row)
```

The naming convention is `<table>_<column>_seq`, but a renamed table keeps the old sequence name, so hard-coding it is how a maintenance script breaks a year later. Ask the function.

```console runnable
$ psql -c "insert into tickets (item) values ('pen'), ('ink') returning id, item"
 id | item
----+------
  1 | pen
  2 | ink
(2 rows)

INSERT 0 2
```

`RETURNING` is the right way to learn the ids you just inserted: it gives you all of them, for a multi-row insert, without a second query and without `currval`. Now roll one back:

```console runnable
$ psql -c "begin; insert into tickets (item) values ('lost'); rollback;"
BEGIN
INSERT 0 1
ROLLBACK
```

```console runnable
$ psql -c "insert into tickets (item) values ('nib') returning id"
 id
----
  4
(1 row)

INSERT 0 1
```

```console runnable
$ psql -c "select id, item from tickets order by id"
 id | item
----+------
  1 | pen
  2 | ink
  4 | nib
(3 rows)
```

Three rows, highest id 4. That is the gap from the previous section, arriving in real data.

An identity column — the standard-SQL spelling, and the one [[creating-tables]] recommends — uses the same machinery with a stricter door:

```console runnable
$ psql -q -c "CREATE TABLE badges (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, who text)"
$ psql -c "insert into badges (id, who) values (7, 'x')"
ERROR:  cannot insert a non-DEFAULT value into column "id"
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
```

```console runnable
$ psql -c "insert into badges (id, who) overriding system value values (7, 'bo') returning id"
 id
----
  7
(1 row)

INSERT 0 1
```

`GENERATED ALWAYS` refuses a supplied value unless you say `OVERRIDING SYSTEM VALUE` in so many words. That is the whole difference from `serial`, which accepts any value you hand it and then collides with the sequence later.

## cache, and ids that arrive out of order

A sequence with a cache hands each session a block of values at once, so most `nextval` calls need no lock at all:

```console runnable
$ psql -c "create sequence cs cache 10"
CREATE SEQUENCE
```

```console runnable
$ psql -c "select nextval('cs'), nextval('cs')"
 nextval | nextval
---------+---------
       1 |       2
(1 row)
```

That session took the block 1 to 10 and used two of them. It then exited, and the other eight are gone. A second session:

```console runnable
$ psql -c "select nextval('cs')"
 nextval
---------
      11
(1 row)
```

```console runnable
$ psql -c "select last_value from pg_sequences where sequencename = 'cs'"
 last_value
------------
         20
(1 row)
```

Two sessions, two values actually used, and the counter already stands at 20. With a cache above 1 the values a session hands out are still increasing, but across sessions they interleave: a row inserted later can have a lower id than one inserted earlier. If your code sorts by id to mean "in insertion order", a cache breaks it — and so, more quietly, does any concurrent insert. Sort by a timestamp if you mean time.

The default cache is 1, which is why `pg_sequences` showed `cache_size | 1` for `s` and why its values had no holes beyond the rolled-back one.

## Resyncing after an import

A bulk load that carries its own ids leaves the sequence behind, and the next ordinary insert collides:

```console runnable
$ psql -c "insert into tickets (id, item) values (100, 'imported')"
INSERT 0 1
```

```console runnable
$ psql -c "select nextval(pg_get_serial_sequence('tickets','id'))"
 nextval
---------
       5
(1 row)
```

The sequence is still at 5 while the table holds 100. The one-line fix pushes it past the largest id in the table:

```console runnable
$ psql -c "select setval(pg_get_serial_sequence('tickets','id'), (select max(id) from tickets))"
 setval
--------
    100
(1 row)
```

```console runnable
$ psql -c "insert into tickets (item) values ('after') returning id"
 id
-----
 101
(1 row)

INSERT 0 1
```

Two-argument `setval`, because 100 *has* been used. On an empty table `max(id)` is null and `setval` of null does nothing at all — quietly, with no error — so a script that may run against an empty table wants `coalesce(max(id), 1)` and the three-argument form.

That silence is worth knowing in general: `pg_get_serial_sequence` returns null for a column with no sequence, and the sequence functions accept null and return null rather than complaining.

```console runnable
$ psql -c "select pg_get_serial_sequence('tickets','item') is null, nextval(null::regclass) is null"
 ?column? | ?column?
----------+----------
 t        | t
(1 row)
```

## Who am I, where am I

```console runnable
$ psql -x -c "select current_catalog, current_database(), current_schema(), current_schemas(true), current_user, session_user, current_role, user"
-[ RECORD 1 ]----+--------------------
current_catalog  | learner
current_database | learner
current_schema   | public
current_schemas  | {pg_catalog,public}
current_user     | learner
session_user     | learner
current_role     | learner
user             | learner
```

Several of those are the same thing under different spellings, and the duplication is historical: `current_catalog`, `current_schema`, `current_user`, `session_user` and `user` are standard SQL and take no parentheses, while `current_database()` and `current_schemas()` are PostgreSQL's own and do. `current_schemas(true)` includes the implicitly-searched `pg_catalog`; with `false` it would not.

`current_user` and `session_user` differ only after a `SET ROLE` or inside a `SECURITY DEFINER` function: `session_user` is who logged in, `current_user` is who the server is checking privileges against right now. [[roles-and-security]] is where that distinction earns its keep.

```console runnable
$ psql -tAc "select version()"
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
```

```console runnable
$ psql -tAc "select pg_backend_pid() > 0, inet_server_addr() is null, current_setting('server_version')"
t|t|18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

`inet_server_addr()` is null here because this connection came in over a Unix socket, which has no IP address. `version()` is a sentence for humans; `current_setting('server_version')` and the integer `server_version_num` are what a program should compare.

## current_setting and set_config

```console runnable
$ psql -tAc "select current_setting('search_path'), current_setting('TimeZone')"
"$user", public|Etc/UTC
```

Every setting in [[configuration]] is readable this way, and the name is case-insensitive. An unknown name is an error:

```console runnable
$ psql -tAc "select current_setting('nosuch.setting')"
ERROR:  unrecognized configuration parameter "nosuch.setting"
```

unless you pass the second argument, which turns a missing setting into null:

```console runnable
$ psql -tAc "select current_setting('nosuch.setting', true) is null"
t
```

`set_config` is the function spelling of `SET`, and it returns the value it set:

```console runnable
$ psql -tAc "select set_config('statement_timeout', '5s', false), current_setting('statement_timeout')"
5s|5s
```

The third argument is `is_local`: `true` makes the change last until the end of the current transaction, `false` until the end of the session. Being a function rather than a statement, `set_config` can take a computed value and can be called from inside another query — which is how a dotted custom name like `app.user_id` gets set for a row-level security policy to read.

## pg_typeof and format_type

`pg_typeof` answers what a value's type actually is, which is how you settle an argument about integer division or an unexpected cast:

```console runnable
$ psql -tA -F '|' -c "select pg_typeof(1), pg_typeof(1.0), pg_typeof('a'), pg_typeof('a'::text), pg_typeof(now()), pg_typeof(array[1,2]), pg_typeof(null)"
integer|numeric|unknown|text|timestamp with time zone|integer[]|unknown
```

Two of those read `unknown`, and that is the real lesson: a bare quoted literal has no type yet. PostgreSQL resolves it from context — the column it is compared against, the function it is passed to — and only falls back to `text` when nothing else decides. The same is true of a bare `null`. When an error message says a function does not exist for your arguments, `pg_typeof` on each argument is the first thing to run.

`format_type` goes the other way, turning a type's internal identifier and modifier back into the name you would write:

```console runnable
$ psql -tA -F '|' -c "select format_type('numeric'::regtype, 655366), format_type('varchar'::regtype, 24), format_type('int4'::regtype, null)"
numeric(10,2)|character varying(20)|integer
```

The second argument is the packed type modifier the catalog stores, and the third call shows what a null modifier means: no modifier, so the plain type name. It is the function the catalog views use to print a column's type, and `int4` coming back as `integer` is the same translation `\d` does.

## The pg_get family

These reconstruct SQL text from the catalog. They are how `psql` builds its output, and they are available to you for the same purpose:

```console runnable
$ psql -q -c "CREATE TABLE t1 (id serial PRIMARY KEY, v text)" \
  -c "CREATE VIEW v1 AS SELECT id, v FROM t1 WHERE id > 1" \
  -c "CREATE FUNCTION add2(a int, b int) RETURNS int LANGUAGE sql IMMUTABLE AS \$\$select a + b\$\$" \
  -c "COMMENT ON TABLE t1 IS 'a demo table'" \
  -c "COMMENT ON COLUMN t1.v IS 'the value'"
$ psql -c "select pg_get_viewdef('v1'::regclass, true)"
 pg_get_viewdef
-----------------
  SELECT id,    +
     v          +
    FROM t1     +
   WHERE id > 1;
(1 row)
```

The `true` asks for the pretty-printed form, and the trailing `+` marks a line continuation inside one value, not part of the text. Note that the definition has been re-rendered from the parse tree rather than stored verbatim: your original formatting and any comments are gone, which is why a view definition belongs in version control rather than only in the database.

```console runnable
$ psql -c "select pg_get_indexdef('t1_pkey'::regclass)"
                      pg_get_indexdef
-----------------------------------------------------------
 CREATE UNIQUE INDEX t1_pkey ON public.t1 USING btree (id)
(1 row)
```

```console runnable
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 't1'::regclass"
t1_id_not_null|NOT NULL id
t1_pkey|PRIMARY KEY (id)
```

```console runnable
$ psql -tA -F '|' -c "select a.attname, pg_get_expr(d.adbin, d.adrelid) from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where d.adrelid = 't1'::regclass"
id|nextval('t1_id_seq'::regclass)
```

`pg_get_expr` is the general one: the catalog stores expressions — defaults, check conditions, index expressions, partition bounds — as a parse tree, and `pg_get_expr` turns that tree back into text given the relation it belongs to. The default above is the `nextval` call `serial` installed, read straight out of the catalog.

For functions there are four:

```console runnable
$ psql -tA -F '|' -c "select pg_get_function_arguments('add2'::regproc), pg_get_function_result('add2'::regproc), pg_get_function_identity_arguments('add2'::regproc)"
a integer, b integer|integer|a integer, b integer
```

```console runnable
$ psql -c "select pg_get_functiondef('add2'::regproc)"
                      pg_get_functiondef
--------------------------------------------------------------
 CREATE OR REPLACE FUNCTION public.add2(a integer, b integer)+
  RETURNS integer                                            +
  LANGUAGE sql                                               +
  IMMUTABLE                                                  +
 AS $function$select a + b$function$                         +

(1 row)
```

`pg_get_function_identity_arguments` is the one to use when building a `DROP FUNCTION` statement, because it omits default values and `OUT` parameters — exactly the list that identifies an overload.

## Names, privileges and comments

A `regclass` cast turns a name into an object and raises if it does not exist. `to_regclass` is the same lookup that returns null instead:

```console runnable
$ psql -tA -F '|' -c "select to_regclass('t1'), to_regclass('nosuch') is null, 't1'::regclass::oid > 0"
t1|t|t
```

That makes `to_regclass('x') is not null` the clean way to ask whether a table exists, with no catalog query and no exception handling.

```console runnable
$ psql -tA -F '|' -c "select has_table_privilege('t1','select'), has_table_privilege('t1','truncate'), has_schema_privilege('public','create'), pg_has_role(current_user,'member')"
t|t|t|t
```

These answer the question an application actually has — "may I do this?" — including privileges inherited through roles, which reading `pg_class.relacl` by hand would miss.

```console runnable
$ psql -tA -F '|' -c "select obj_description('t1'::regclass, 'pg_class'), col_description('t1'::regclass, 2)"
a demo table|the value
```

`obj_description` and `col_description` read back what `COMMENT ON` stored, which is where a data dictionary generator gets its text.

```console runnable
$ psql -tA -F '|' -c "select catcode, catdesc from pg_get_keywords() where word = 'select'"
R|reserved
```

`pg_get_keywords()` lists every word this server treats as a keyword and how reserved each one is — the authoritative answer to "do I have to quote this column name", for this exact version.

## The other two engines

SQLite's counter is the rowid, and `AUTOINCREMENT` adds a stricter version that never reuses a value, recorded in a table you can read:

```console runnable
$ sqlite3 ":memory:" "create table t (id integer primary key autoincrement, v text); insert into t (v) values ('a'),('b'); select last_insert_rowid(); select name, seq from sqlite_sequence;"
2
t|2
```

```console runnable
$ sqlite3 ":memory:" "select typeof(1), typeof(1.0), typeof('a'), typeof(null), typeof(x'00');"
integer|real|text|null|blob
```

SQLite's `typeof` reports the *value's* storage class rather than the column's declared type, which is the visible face of its dynamic typing.

MySQL uses `AUTO_INCREMENT` and `LAST_INSERT_ID()`, and the difference from the other two is worth memorising:

```console runnable
$ mysql learner -N -B -e "drop table if exists t; create table t (id int auto_increment primary key, v text); insert into t (v) values ('a'),('b'); select last_insert_id()"
1
```

Two rows inserted, and `LAST_INSERT_ID()` returns **1** — the *first* id the statement generated, not the last. SQLite's `last_insert_rowid()` returned 2, the last. PostgreSQL sidesteps the question by returning every id with `RETURNING`, which is why that is the form to reach for in portable code.

The gap after a rollback is universal:

```console runnable
$ mysql learner -N -B -e "insert into t (v) values ('c'); start transaction; insert into t (v) values ('x'); rollback; insert into t (v) values ('d'); select id, v from t order by id"
1	a
2	b
3	c
5	d
```

```console runnable
$ mysql learner -N -B -e "select version(), database(), user(), current_user()"
8.4.11-0ubuntu0.26.04.1	learner	learner@localhost	learner@localhost
```

MySQL's `user()` is who connected and `current_user()` is the account row the server matched, which is the same split PostgreSQL spells `session_user` and `current_user`.

```quiz
id: seq-currval-session
question: "A fresh session runs `select currval('s')` and gets 'currval of sequence s is not yet defined in this session'. What is the correct reading?"
options:
  - text: "currval reports this session's own last nextval, so a session that has not called nextval has nothing to report — that scoping is what makes it safe after an insert"
    correct: true
  - text: "The sequence has never been used by anyone and must be primed with setval"
  - text: "currval needs a transaction; it works inside BEGIN"
  - text: "The session lacks USAGE on the sequence, and the message is a disguised permission error"
explain: "currval is per-session by design: another session's nextval can never change what it returns. A function reporting the global last value would be racy and useless. Call nextval first, or better, use RETURNING to get the ids from the insert itself."
```

```quiz
id: seq-setval-forms
question: "After `setval('s', 100)` and after `setval('s', 100, false)`, what does the next nextval return?"
options:
  - text: "101 and 100 — the two-argument form means 100 was already used, the false flag means 100 is still to be handed out"
    correct: true
  - text: "100 and 101 — the flag advances the counter by one"
  - text: "101 in both cases; the third argument only controls logging"
  - text: "100 in both cases; setval always sets the next value"
explain: "setval(seq, n) says n was the last value used, so the next is n+1. setval(seq, n, false) says n has not been used, so the next is n. Getting them backwards gives exactly one duplicate-key error, on the first insert after an import."
```

```quiz
id: seq-rollback-gap
question: "A transaction calls nextval and rolls back. Why is the value gone, and what follows for your schema?"
options:
  - text: "Sequences are deliberately non-transactional so sessions never block each other for an id; ids therefore have gaps and must not be treated as a count or a position"
    correct: true
  - text: "The value returns to the sequence on rollback; the gap comes from the cache setting only"
  - text: "It is a bug fixed by setting cache to 1"
  - text: "Only an explicit ROLLBACK loses the value; a failed statement returns it"
explain: "If nextval were transactional every session wanting an id would wait on every other open transaction. The cost is gaps, from rollbacks, from errors, from cached blocks and from crashes, and no setting removes them. Sort by a timestamp when you mean time, and count rows when you mean a count."
```

```quiz
id: seq-cache-order
question: "A sequence has `cache 10`. Session A takes id 1 and session B takes id 11. Session B commits first. What has gone wrong if the application sorts by id to show newest rows first?"
options:
  - text: "Nothing is broken in the database — with a cache, ids across sessions do not follow commit order, so sorting by id is not sorting by time"
    correct: true
  - text: "Session A's block was corrupted and must be resynced with setval"
  - text: "The cache must be a multiple of the number of sessions"
  - text: "Nothing, because PostgreSQL reorders cached blocks at commit"
explain: "Each session reserves a block and hands values out from it, so the global order of ids reflects when each session grabbed a block, not when it committed. Even with cache 1 two concurrent inserts can commit in the opposite order to their ids. Sort by a timestamp column."
```

```quiz
id: seq-resync
question: "An import inserted rows with explicit ids up to 100 while the sequence sat at 5. Which resync is correct, and what breaks it?"
options:
  - text: "`setval(pg_get_serial_sequence(t, c), (select max(id) from t))` — and it silently does nothing on an empty table, because max is null"
    correct: true
  - text: "`setval(pg_get_serial_sequence(t, c), (select max(id) from t), false)` — the false flag is required after an import"
  - text: "`alter sequence … restart with 100` — setval cannot move a sequence forwards"
  - text: "`select nextval(…)` in a loop until it passes the maximum id"
explain: "Two-argument setval is right because the maximum id HAS been used. The trap is an empty table: max(id) is null, setval of null returns null and changes nothing, with no error. Write coalesce(max(id), 1) and the three-argument form if the script may run against an empty table."
```

```quiz
id: info-unknown-type
question: "`pg_typeof('a')` reports `unknown` while `pg_typeof('a'::text)` reports `text`. What is `unknown`?"
options:
  - text: "A literal that has not been resolved yet — PostgreSQL decides its type from context, falling back to text only when nothing else does"
    correct: true
  - text: "An error value meaning the parser failed on that literal"
  - text: "A type for values the current user may not see"
  - text: "The type of any value that is null"
explain: "A bare quoted literal, and a bare null, have no type until something gives them one: the column they are compared against, the parameter they are passed to. That is why 'function does not exist' errors so often clear up with an explicit cast, and why pg_typeof on each argument is the first diagnostic to run."
```

```quiz
id: info-pg-get
question: "You need to script a DROP for an overloaded function. Which function gives the right argument list, and why that one?"
options:
  - text: "pg_get_function_identity_arguments — it omits default values and OUT parameters, which is exactly the list that identifies one overload"
    correct: true
  - text: "pg_get_function_arguments, because it is the complete signature"
  - text: "pg_get_functiondef, parsed for the text between the parentheses"
  - text: "format_type over each entry of proargtypes"
explain: "pg_get_function_arguments includes defaults and OUT parameters, which DROP FUNCTION does not accept. The identity form is built for exactly this: naming one overload unambiguously. The pg_get family exists so you reconstruct SQL from the catalog rather than parsing text."
```

```mistakes
- **Using `currval` to find the id you just inserted.** It works, but `RETURNING` is one query shorter, gives every id of a multi-row insert, and cannot be broken by a trigger that calls `nextval` on another sequence in between.
- **Expecting ids to be contiguous.** Rollbacks, errors, caches and crashes all leave gaps. An id is an identifier, not a count and not a position.
- **Sorting by id to mean "in insertion order".** With a cache, or with any concurrency, commit order and id order differ. Sort by a timestamp.
- **Mixing up the two `setval` forms.** `setval(s, n)` means n is used; `setval(s, n, false)` means n is next. The wrong one gives exactly one duplicate-key error.
- **Resyncing with `max(id)` on a table that might be empty.** `max` is null, `setval` of null does nothing and says nothing. Use `coalesce(max(id), 1)` with the three-argument form.
- **Hard-coding `<table>_<column>_seq`.** A renamed table keeps its old sequence name. Call `pg_get_serial_sequence`.
- **Calling `current_setting` on a name that may not exist.** One argument raises; pass `true` as a second argument to get null instead.
- **Comparing `version()` to decide what a server supports.** It is a sentence. Compare `current_setting('server_version_num')` as an integer.
- **Treating a `pg_get_viewdef` result as your source.** It is re-rendered from the parse tree: your formatting and your comments are gone. Keep definitions in version control.
```

## Practice

```task
id: info-sequence-basics
title: "A counter and its two setvals"
goal: |
  In `/home/learner/lab/functions-and-operators/sequences`, work a sequence called `batch` by hand.
  The setup has already created it.

  1. Write `first.txt`: one line, `a|b`, the first two values `nextval` hands out.
  2. Write `fresh.txt`: the number of lines reporting that `currval` is not yet defined, from running
     `select currval('batch')` in a session that has not called `nextval`.
  3. Write `setval.txt`: one line, `a|b`. For `a`, run `setval('batch', 50)` and then `nextval`.
     For `b`, run `setval('batch', 50, false)` and then `nextval`.
  4. Restart the sequence at 1, then write `rollback.txt`: three lines, the value from a plain
     `nextval`, the value from a `nextval` inside a transaction that is rolled back, and the value
     from the next plain `nextval` — showing that the rolled-back value is not handed out again.
folder: /home/learner/lab/functions-and-operators/sequences
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/sequences
  rm -f /home/learner/lab/functions-and-operators/sequences/*.txt
  psql -q -c "DROP SEQUENCE IF EXISTS batch" -c "CREATE SEQUENCE batch"
hints:
  - "Each `psql` invocation is a new session, which is what makes step 2 possible at all."
  - "Redirect stderr with `2>&1` and count the error with `grep -c 'not yet defined'`."
  - "`begin; select nextval('batch'); rollback;` runs as one `-c` argument, with `-q` so the BEGIN and ROLLBACK tags stay out of the file."
  - "`alter sequence batch restart with 1` resets the counter without handing a value out."
checks:
  - name: "The first two values"
    run: cat /home/learner/lab/functions-and-operators/sequences/first.txt
    expect: "1|2"
  - name: "One not-yet-defined report"
    run: cat /home/learner/lab/functions-and-operators/sequences/fresh.txt
    expect: "1"
  - name: "Both setval forms"
    run: cat /home/learner/lab/functions-and-operators/sequences/setval.txt
    expect: "51|50"
  - name: "The rolled-back value is gone"
    run: cat /home/learner/lab/functions-and-operators/sequences/rollback.txt
    expect: |
      1
      2
      3
solution: |
  cd /home/learner/lab/functions-and-operators/sequences
  psql -tA -F '|' -c "select nextval('batch'), nextval('batch')" > first.txt
  psql -c "select currval('batch')" 2>&1 | grep -c 'not yet defined' > fresh.txt
  psql -q -c "select setval('batch', 50)" > /dev/null
  a=$(psql -tAc "select nextval('batch')")
  psql -q -c "select setval('batch', 50, false)" > /dev/null
  b=$(psql -tAc "select nextval('batch')")
  printf '%s|%s\n' "$a" "$b" > setval.txt
  psql -q -c "alter sequence batch restart with 1"
  psql -tAc "select nextval('batch')" > rollback.txt
  psql -q -tAc "begin; select nextval('batch'); rollback;" >> rollback.txt
  psql -tAc "select nextval('batch')" >> rollback.txt
```

```task
id: info-serial-resync
title: "The sequence behind a column"
goal: |
  In `/home/learner/lab/functions-and-operators/serial`, the setup has created
  `tickets (id serial primary key, item text)`, empty.

  1. Write `name.txt`: the sequence name `pg_get_serial_sequence` reports for `tickets.id`.
  2. Insert `pen` and `ink` in one statement, roll back an insert of `lost` in its own transaction,
     then insert `nib`. Write `ids.txt`: one id per line, in ascending order, from the table.
  3. Insert a row with an explicit id of 100, resync the sequence past the largest id in the table
     with one `setval` call that does not mention 100 as a literal, then insert one more row and
     write its id to `after.txt`.
  4. Write `nulls.txt`: one line, `a|b`, holding whether `pg_get_serial_sequence('tickets','item')`
     is null, and whether `nextval(null::regclass)` is null.
folder: /home/learner/lab/functions-and-operators/serial
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/serial
  rm -f /home/learner/lab/functions-and-operators/serial/*.txt
  psql -q -c "DROP TABLE IF EXISTS tickets CASCADE" \
    -c "CREATE TABLE tickets (id serial primary key, item text)"
hints:
  - "`insert … returning id` prints the ids, but step 2 asks for them from the table afterwards."
  - "The rolled-back insert still consumes a value, so the ids are not contiguous."
  - "`setval(pg_get_serial_sequence('tickets','id'), (select max(id) from tickets))` is the whole resync."
  - "Two-argument `setval`, because the largest id has already been used."
  - "`insert … returning id` also prints an `INSERT 0 1` tag; `-q` suppresses it."
checks:
  - name: "The sequence behind the column"
    run: cat /home/learner/lab/functions-and-operators/serial/name.txt
    expect: "public.tickets_id_seq"
  - name: "Three rows with a gap"
    run: cat /home/learner/lab/functions-and-operators/serial/ids.txt
    expect: |
      1
      2
      4
  - name: "The first id after the resync"
    run: cat /home/learner/lab/functions-and-operators/serial/after.txt
    expect: "101"
  - name: "Two quiet nulls"
    run: cat /home/learner/lab/functions-and-operators/serial/nulls.txt
    expect: "t|t"
solution: |
  cd /home/learner/lab/functions-and-operators/serial
  psql -tAc "select pg_get_serial_sequence('tickets', 'id')" > name.txt
  psql -q -c "insert into tickets (item) values ('pen'), ('ink')"
  psql -q -c "begin; insert into tickets (item) values ('lost'); rollback;"
  psql -q -c "insert into tickets (item) values ('nib')"
  psql -tAc "select id from tickets order by id" > ids.txt
  psql -q -c "insert into tickets (id, item) values (100, 'imported')"
  psql -q -c "select setval(pg_get_serial_sequence('tickets','id'), (select max(id) from tickets))" > /dev/null
  psql -q -tAc "insert into tickets (item) values ('after') returning id" > after.txt
  psql -tA -F '|' -c "select pg_get_serial_sequence('tickets','item') is null, nextval(null::regclass) is null" > nulls.txt
```

```task
id: info-ask-the-server
title: "Asking the server about itself"
goal: |
  In `/home/learner/lab/functions-and-operators/info`, the setup has created
  `notes (id int primary key, body text)`.

  1. Write `who.txt`: one line, `database|schema|user|schemas`, from `current_database()`,
     `current_schema()`, `current_user` and `current_schemas(true)`.
  2. Write `typeof.txt`: one line, `|`-separated, the `pg_typeof` of `1`, `1.0`, `'a'::text`,
     `now()` and `array[1,2]`.
  3. Write `setting.txt`: one line, `a|b|c`, holding the result of
     `set_config('statement_timeout', '5s', false)`, then `current_setting('statement_timeout')`,
     then whether `current_setting('nosuch.setting', true)` is null — all in one statement, since
     the setting lasts only for the session that set it.
  4. Write `defs.txt`: two lines, the `pg_get_indexdef` of the table's primary-key index and the
     `pg_get_constraintdef` of its primary-key constraint.
folder: /home/learner/lab/functions-and-operators/info
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/info
  rm -f /home/learner/lab/functions-and-operators/info/*.txt
  psql -q -c "DROP TABLE IF EXISTS notes CASCADE" \
    -c "CREATE TABLE notes (id int primary key, body text)"
hints:
  - "`psql -tA -F '|'` gives one unaligned line with the separator you want."
  - "The primary-key index is named `notes_pkey`, and `'notes_pkey'::regclass` turns that into an object."
  - "`pg_constraint` rows for a table are those whose `conrelid` is `'notes'::regclass`; the primary key has `contype = 'p'`."
checks:
  - name: "Session identity"
    run: cat /home/learner/lab/functions-and-operators/info/who.txt
    expect: "learner|public|learner|{pg_catalog,public}"
  - name: "Five resolved types"
    run: cat /home/learner/lab/functions-and-operators/info/typeof.txt
    expect: "integer|numeric|text|timestamp with time zone|integer[]"
  - name: "A setting set, read back, and one that is missing"
    run: cat /home/learner/lab/functions-and-operators/info/setting.txt
    expect: "5s|5s|t"
  - name: "Two definitions from the catalog"
    run: cat /home/learner/lab/functions-and-operators/info/defs.txt
    expect: |
      CREATE UNIQUE INDEX notes_pkey ON public.notes USING btree (id)
      PRIMARY KEY (id)
solution: |
  cd /home/learner/lab/functions-and-operators/info
  psql -tA -F '|' -c "select current_database(), current_schema(), current_user, current_schemas(true)" > who.txt
  psql -tA -F '|' -c "select pg_typeof(1), pg_typeof(1.0), pg_typeof('a'::text), pg_typeof(now()), pg_typeof(array[1,2])" > typeof.txt
  psql -tA -F '|' -c "select set_config('statement_timeout', '5s', false), current_setting('statement_timeout'), current_setting('nosuch.setting', true) is null" > setting.txt
  psql -tAc "select pg_get_indexdef('notes_pkey'::regclass)" > defs.txt
  psql -tAc "select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'notes'::regclass and contype = 'p'" >> defs.txt
```
