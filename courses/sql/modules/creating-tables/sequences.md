---
id: sequences
title: "Sequences"
summary: "A sequence is a one-row relation with its own file, and nextval is the only function in SQL that changes the database and cannot be rolled back. The three state columns, setval with and without is_called, what a rollback does and does not undo, the cache that trades numbers for round trips, the WAL counter behind log_cnt, and the bounds, cycles and type that decide where a sequence stops."
minutes: 30
objectives:
  - Create a sequence and read its definition and its state out of two places
  - Use nextval, currval and lastval, and say which of them are per session
  - Move a sequence with setval, with and without is_called
  - Show what a rollback undoes on a sequence and what it leaves behind
  - Explain the gaps the cache and the WAL counter create
  - Set bounds, a cycle and a data type, and meet the error at each end
sources:
  - title: "PostgreSQL CREATE SEQUENCE"
    url: https://www.postgresql.org/docs/18/sql-createsequence.html
  - title: "PostgreSQL sequence manipulation functions"
    url: https://www.postgresql.org/docs/18/functions-sequence.html
resources:
  - title: "PostgreSQL ALTER SEQUENCE"
    url: https://www.postgresql.org/docs/18/sql-altersequence.html
    kind: reference
  - title: "PostgreSQL pg_sequence"
    url: https://www.postgresql.org/docs/18/catalog-pg-sequence.html
    kind: reference
---

The identity columns in the previous lesson all had a sequence behind them, created and dropped on
their behalf. A sequence is also an object in its own right, and worth understanding directly: it is
the one piece of the database that deliberately breaks the usual rules about transactions, and
almost every question about missing keys comes back to that.

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS ctr CASCADE"
$ psql -c "CREATE SEQUENCE ctr"
CREATE SEQUENCE
```

No column list, no type: a sequence counts, and the defaults cover the common case. The describe
command prints the whole definition in one line:

```console runnable
$ psql -c "\d ctr"
                            Sequence "public.ctr"
  Type  | Start | Minimum |       Maximum       | Increment | Cycles? | Cache 
--------+-------+---------+---------------------+-----------+---------+-------
 bigint |     1 |       1 | 9223372036854775807 |         1 | no      |     1

```

Seven properties, each of which can be set at creation and changed afterwards. The type is `bigint`,
which is worth noting because `serial` creates an `integer` sequence and will run out two billion
values earlier.

A sequence is a relation, like a table and an index. It has a row in `pg_class` with its own
relkind, it has three columns, and it occupies one page on disk:

```console runnable
$ psql -tA -F '|' -c "select relname, relkind, relnatts, relpages from pg_class where relname = 'ctr'"
ctr|S|3|1
$ psql -tA -F '|' -c "select pg_relation_size('ctr'), pg_relation_filepath('ctr') is not null as has_file from pg_class where relname = 'ctr'"
8192|t
```

Those three columns hold the whole of its state, and a plain `SELECT` reads them:

```console runnable
$ psql -c "select * from ctr"
 last_value | log_cnt | is_called 
------------+---------+-----------
          1 |       0 | f
(1 row)
```

`last_value` is 1 and `is_called` is false, which together mean the next value will be 1. Nothing
has been handed out yet. `log_cnt` is explained further down.

## nextval, currval and lastval

`nextval` advances the counter and returns the new value:

```console runnable
$ psql -c "select nextval('ctr')"
 nextval 
---------
       1
(1 row)
```

The argument is the sequence's name as a string, which the server resolves to the object. Several
calls in one statement each advance it, and `currval` reports what this session last got from that
sequence without advancing anything:

```console runnable
$ psql -c "select nextval('ctr'), nextval('ctr'), currval('ctr')"
 nextval | nextval | currval 
---------+---------+---------
       2 |       3 |       3
(1 row)
```

That `currval` is strictly per session, and the next command is a new session, so there is nothing
for it to report:

```console runnable
$ psql -c "select currval('ctr')"
ERROR:  currval of sequence "ctr" is not yet defined in this session
```

This is the single most useful property of `currval`. It cannot see another connection's value, so a
web request that inserts a row and then reads `currval` gets its own key back even while a thousand
other requests are inserting at the same time. The cost is that it is an error until this session has
called `nextval` at least once:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS one CASCADE"
$ psql -q -c "CREATE SEQUENCE one"
$ psql -c "select currval('one')"
ERROR:  currval of sequence "one" is not yet defined in this session
$ psql -c "select lastval()"
ERROR:  lastval is not yet defined in this session
$ psql -c "select nextval('one'), currval('one'), lastval()"
 nextval | currval | lastval 
---------+---------+---------
       1 |       1 |       1
(1 row)
```

`lastval` takes no argument and reports the last value `nextval` produced in this session from any
sequence. That makes it convenient and fragile in equal measure: add a trigger that touches a second
sequence, and `lastval` starts answering about the wrong one.

```console runnable
$ psql -c "select nextval('one'), nextval('ctr'), lastval()"
 nextval | nextval | lastval 
---------+---------+---------
       2 |       4 |       4
(1 row)
```

Meanwhile the state row has been keeping up:

```console runnable
$ psql -c "select * from ctr"
 last_value | log_cnt | is_called 
------------+---------+-----------
          4 |      29 | t
(1 row)
```

`is_called` is now true, which is how the sequence remembers that `last_value` has been handed out
and the next call must add the increment before returning. In application code none of these three
functions is usually the right way to learn a new row's key: the insert can report it directly, which
is what [[writing-data]] covers.

## setval

`setval` puts the counter somewhere else. With two arguments it behaves as though that value had just
been returned by `nextval`:

```console runnable
$ psql -c "select setval('ctr', 100)"
 setval 
--------
    100
(1 row)
$ psql -tA -F '|' -c "select last_value, is_called from ctr"
100|t
$ psql -tA -c "select nextval('ctr')"
101
```

With a third argument of `false` it behaves as though the value had not been handed out yet, so the
next call returns it unchanged:

```console runnable
$ psql -c "select setval('ctr', 200, false)"
 setval 
--------
    200
(1 row)
$ psql -tA -F '|' -c "select last_value, is_called from ctr"
200|f
$ psql -tA -c "select nextval('ctr')"
200
```

That third argument is the one to get right when repairing a sequence after a bulk load. The usual
mistake is to run `setval` with the largest key already in the table and no third argument, which is
correct, and then to run it again with the same value after inserting one more row, which hands the
same key out twice. The safer habit is to pass the count plus one with `false`, or to let
`pg_get_serial_sequence` and `max` do it in one statement.

## The rule that makes sequences useful

A sequence is not transactional. `nextval` takes a value and keeps it, whatever happens to the
transaction that asked:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS nt CASCADE"
$ psql -q -c "CREATE SEQUENCE nt"
$ psql -c "BEGIN; SELECT nextval('nt'); SELECT nextval('nt'); ROLLBACK;"
BEGIN
 nextval 
---------
       1
(1 row)

 nextval 
---------
       2
(1 row)

ROLLBACK
$ psql -tA -F '|' -c "select last_value, is_called from nt"
2|t
$ psql -tA -c "select nextval('nt')"
3
```

Two values taken, the transaction abandoned, and the numbers 1 and 2 are gone for good. This is the
one exception to everything [[transactions]] says about a rollback putting the database back, and it
is not an oversight. If `nextval` were transactional, every concurrent insert would have to wait for the
previous transaction to finish before it could know its own key, and a sequence would serialise the
whole system. Giving up contiguity buys concurrency, and that trade is the reason sequences exist.

`setval` is in the same boat:

```console runnable
$ psql -c "BEGIN; SELECT setval('nt', 500); ROLLBACK;"
BEGIN
 setval 
--------
    500
(1 row)

ROLLBACK
$ psql -tA -c "select last_value from nt"
500
```

The statements that change a sequence's *definition* are ordinary DDL and roll back normally, which
makes a confusing pair of behaviours in the same object. `RESTART` is the clearest case: it looks
like `setval` and behaves like `ALTER`:

```console runnable
$ psql -c "BEGIN; ALTER SEQUENCE nt RESTART WITH 900; ROLLBACK;"
BEGIN
ALTER SEQUENCE
ROLLBACK
$ psql -tA -c "select last_value from nt"
500
$ psql -c "BEGIN; ALTER SEQUENCE nt INCREMENT BY 100; ROLLBACK;"
BEGIN
ALTER SEQUENCE
ROLLBACK
$ psql -tA -c "select increment_by from pg_sequences where sequencename = 'nt'"
1
```

Both were undone. So was the creation of a sequence inside a rolled-back transaction, like any other
`CREATE`:

```console runnable
$ psql -c "BEGIN; CREATE SEQUENCE ghost; ROLLBACK;"
BEGIN
CREATE SEQUENCE
ROLLBACK
$ psql -tA -c "select count(*) from pg_class where relname = 'ghost'"
0
```

The line to remember: the two functions, `nextval` and `setval`, are outside transaction control;
every statement that begins with `CREATE`, `ALTER` or `DROP` is inside it.

## The cache, and the gaps it buys

Every `nextval` has to make the new value durable, or a crash could hand the same number out twice.
That means a WAL record, and a WAL record per value would be expensive. Two mechanisms reduce the
cost, and both create gaps.

The first is the cache, which is per session and asked for by name:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS blk CASCADE"
$ psql -q -c "CREATE SEQUENCE blk CACHE 10"
$ psql -c "select nextval('blk'), nextval('blk'), nextval('blk')"
 nextval | nextval | nextval 
---------+---------+---------
       1 |       2 |       3
(1 row)
```

Three values, as expected. The sequence's own state tells a different story:

```console runnable
$ psql -c "select last_value, log_cnt, is_called from blk"
 last_value | log_cnt | is_called 
------------+---------+-----------
         10 |      32 | t
(1 row)
```

The session took all ten values at once and handed out three of them before it ended. The other
seven are gone with it, as the next session discovers:

```console runnable
$ psql -tA -c "select nextval('blk')"
11
$ psql -tA -c "select nextval('blk')"
21
```

Each of those is a new connection, so each takes a block of ten and uses one. A cache of ten has
turned a tidy counter into multiples of ten, and that is the documented behaviour: cached values are
reserved by the session, not shared, and are lost when it disconnects. The default cache of 1 is the
right choice unless a measured bottleneck says otherwise.

The second mechanism is always on. PostgreSQL logs a range of values ahead of what has been used, so
that most calls need no WAL record at all, and `log_cnt` is how many of that range are left:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS nocache CASCADE"
$ psql -q -c "CREATE SEQUENCE nocache"
$ psql -tA -c "select nextval('nocache')"
1
$ psql -tA -F '|' -c "select last_value, log_cnt from nocache"
1|32
$ psql -tA -c "select nextval('nocache')"
2
$ psql -tA -F '|' -c "select last_value, log_cnt from nocache"
2|31
```

The first call wrote a record covering the next thirty-two values; the second spent one of them
without writing anything. When the counter runs the range down, another record is written and the
count starts again:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS wal CASCADE"
$ psql -q -c "CREATE SEQUENCE wal"
$ psql -tA -c "select max(nextval('wal')) from generate_series(1,40)"
40
$ psql -tA -F '|' -c "select last_value, log_cnt from wal"
40|26
```

Forty values used, and the counter is partway through its second logged range. The consequence is
the one gap nobody controls: if the server crashes, the values in the logged range that were never
handed out are still considered used, because the record said so. A sequence recovers to a value at
or above where it was, never below, and that is exactly the guarantee a key column needs.

## Where a sequence stops

The bounds are four separate options, and the error at the end names the one that was hit:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS opt CASCADE"
$ psql -c "CREATE SEQUENCE opt START WITH 10 INCREMENT BY 5 MINVALUE 10 MAXVALUE 25"
CREATE SEQUENCE
$ psql -tA -c "select nextval('opt') from generate_series(1,4)"
10
15
20
25
$ psql -c "select nextval('opt')"
ERROR:  nextval: reached maximum value of sequence "opt" (25)
```

Note that `generate_series` is how to call `nextval` several times in one statement without writing
it out four times, and that the values come back in order. Hitting the ceiling is an error, not a
wrap, unless the sequence was told to cycle:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS cyc CASCADE"
$ psql -q -c "CREATE SEQUENCE cyc MINVALUE 1 MAXVALUE 3 CYCLE"
$ psql -tA -c "select nextval('cyc') from generate_series(1,7)"
1
2
3
1
2
3
1
```

A cycling sequence is no longer a source of unique values, so it is wrong for a key and right for
things like a round-robin slot number. A negative increment counts down, and then the floor is the
end:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS down CASCADE"
$ psql -c "CREATE SEQUENCE down INCREMENT BY -1 START WITH 3 MINVALUE 1 MAXVALUE 3"
CREATE SEQUENCE
$ psql -tA -c "select nextval('down') from generate_series(1,3)"
3
2
1
$ psql -c "select nextval('down')"
ERROR:  nextval: reached minimum value of sequence "down" (1)
```

A descending sequence needs its `MAXVALUE` set as well, because the default maximum for a descending
sequence is -1 and `START WITH 3` would be outside it.

The data type is the outer limit, and it is checked when the sequence is created:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS small CASCADE"
$ psql -c "CREATE SEQUENCE small AS smallint"
CREATE SEQUENCE
$ psql -tA -F '|' -c "select data_type, min_value, max_value from pg_sequences where sequencename = 'small'"
smallint|1|32767
$ psql -c "CREATE SEQUENCE toobig AS smallint MAXVALUE 100000"
ERROR:  MAXVALUE (100000) is out of range for sequence data type smallint
```

`AS smallint` does not save space — the sequence is one page whatever its type — it only caps the
counter, which is occasionally what you want and is otherwise a trap waiting for the table to grow.

## Restarting

`RESTART` with no value goes back to the sequence's `START`, which is why `START` is worth setting
even when the first value does not matter:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS rst CASCADE"
$ psql -q -c "CREATE SEQUENCE rst START WITH 7"
$ psql -tA -c "select nextval('rst') from generate_series(1,3)"
7
8
9
$ psql -c "ALTER SEQUENCE rst RESTART"
ALTER SEQUENCE
$ psql -tA -c "select nextval('rst')"
7
$ psql -c "ALTER SEQUENCE rst RESTART WITH 50"
ALTER SEQUENCE
$ psql -tA -c "select nextval('rst')"
50
```

Neither form looks at the table the sequence feeds, so both can produce a value that already exists
there. That is the caller's problem to avoid.

## Ownership

A sequence created by hand belongs to nobody and outlives every table. `OWNED BY` ties it to a
column, which is what `serial` and the identity clause do for you:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS own CASCADE"
$ psql -q -c "DROP SEQUENCE IF EXISTS own_seq CASCADE"
$ psql -q -c "CREATE TABLE own (id int, a int)"
$ psql -q -c "CREATE SEQUENCE own_seq OWNED BY own.id"
$ psql -tA -F '|' -c "select c.relname, d.deptype from pg_depend d join pg_class c on c.oid = d.objid where d.refobjid = 'own'::regclass and c.relkind = 'S'"
own_seq|a
$ psql -q -c "DROP TABLE own"
$ psql -tA -c "select count(*) from pg_class where relname = 'own_seq'"
0
```

Dropping the table took the sequence with it. Without the clause the sequence would still be there,
counting for nothing, which is the usual way a schema accumulates orphans.

## The two catalogs

`pg_sequences` is a view with the definition and the current value side by side, and it is the one to
reach for:

```console runnable
$ psql -x -c "select * from pg_sequences where sequencename = 'ctr'"
-[ RECORD 1 ]-+--------------------
schemaname    | public
sequencename  | ctr
sequenceowner | learner
data_type     | bigint
start_value   | 1
min_value     | 1
max_value     | 9223372036854775807
increment_by  | 1
cycle         | f
cache_size    | 1
last_value    | 200

```

`pg_sequence` is the underlying catalog table, with the definition only and the column names the
server uses internally:

```console runnable
$ psql -x -c "select seqtypid::regtype as type, seqstart, seqincrement, seqmax, seqmin, seqcache, seqcycle from pg_sequence where seqrelid = 'ctr'::regclass"
-[ RECORD 1 ]+--------------------
type         | bigint
seqstart     | 1
seqincrement | 1
seqmax       | 9223372036854775807
seqmin       | 1
seqcache     | 1
seqcycle     | f

```

The difference matters when the sequence is one you cannot read: `last_value` in the view requires
`SELECT` or `USAGE` on the sequence itself, while `pg_sequence` is readable by anyone and holds no
current value at all. `\ds` lists them like any other relation:

```console runnable
$ psql -c "\ds ctr"
         List of sequences
 Schema | Name |   Type   |  Owner  
--------+------+----------+---------
 public | ctr  | sequence | learner
(1 row)
```

## Two errors worth recognising

`nextval` resolves its argument as a relation name, so a name that does not exist fails as a missing
relation rather than as a missing sequence:

```console runnable
$ psql -c "select nextval('nosuch')"
ERROR:  relation "nosuch" does not exist
LINE 1: select nextval('nosuch')
                       ^
```

And a name that exists but is a table fails on the operation, not the lookup:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS plain CASCADE"
$ psql -q -c "CREATE TABLE plain (a int)"
$ psql -c "select nextval('plain')"
ERROR:  cannot open relation "plain"
DETAIL:  This operation is not supported for tables.
```

## Unlogged sequences

A sequence can be `UNLOGGED`, which skips the WAL entirely and resets to its start value after a
crash:

```console runnable
$ psql -q -c "DROP SEQUENCE IF EXISTS ul CASCADE"
$ psql -c "CREATE UNLOGGED SEQUENCE ul"
CREATE SEQUENCE
$ psql -tA -F '|' -c "select relname, relpersistence from pg_class where relname = 'ul'"
ul|u
```

`relpersistence` is `u` for unlogged, `p` for the usual permanent, and `t` for temporary; the
`temporary-and-unlogged` lesson in this module measures what each one trades away. For a sequence the
trade is stark: an unlogged sequence must never feed a key column in a logged table, because after a
crash it will start handing out values that are already in use.

## The other two engines

Neither of the other two has sequences at all, which is one of the larger gaps between them and is
revisited in [[other-engines]]. Both refuse the statement outright:

```console runnable
$ sqlite3 ":memory:" "create sequence s;"
Error: in prepare, near "sequence": syntax error
  create sequence s;
         ^--- error here
$ mysql learner -e "create sequence s;"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'sequence s' at line 1
```

SQLite's counter is the rowid, with `sqlite_sequence` holding the high-water mark for a table
declared `autoincrement`; MySQL's is `AUTO_INCREMENT`, stored in the table definition. Neither can be
read or advanced independently of its table, so there is no equivalent of `nextval` to call before an
insert, and no way to share one counter between two tables. MariaDB, which forked from MySQL, does
have `CREATE SEQUENCE`; MySQL itself does not.

## Check yourself

```quiz
id: sq-nextval-rollback
question: "A transaction calls nextval twice and then rolls back. What is the sequence's state afterwards?"
options:
  - text: "Advanced by two, and both values are gone for good"
    correct: true
  - text: "Unchanged, because the transaction was rolled back"
  - text: "Advanced by two, but the values are reissued to the next caller"
  - text: "Advanced by one, since only the committed call counts"
explain: "nextval is outside transaction control. Rolling it back would mean every concurrent insert waiting on the one before it to learn its own key, which would turn the sequence into a global lock. Gaps are the price of that concurrency."
```

```quiz
id: sq-currval-session
question: "Two connections are inserting into the same table through the same sequence. One of them calls currval. What does it get?"
options:
  - text: "The last value nextval returned in that same connection"
    correct: true
  - text: "The highest value the sequence has issued to anyone"
  - text: "The sequence's last_value, whichever session advanced it"
  - text: "An error, because the sequence is in use elsewhere"
explain: "currval is per session, which is what makes it safe to read your own key back after an insert. The cost is that it raises an error until that session has called nextval at least once, and lastval has the same scope with no argument at all."
```

```quiz
id: sq-setval-is-called
question: "A sequence is repaired with setval on a value of 500. What does the next nextval return?"
options:
  - text: "501, because two-argument setval marks the value as already issued"
    correct: true
  - text: "500, because setval sets the value nextval will return"
  - text: "501 only if the increment is 1, and 500 otherwise"
  - text: "Whatever the sequence's start value is"
explain: "The two-argument form sets is_called to true, so the next call adds the increment first. Passing false as a third argument sets is_called to false and makes the next call return the value unchanged, which is the form to use when the number you have is the next one you want, not the last one you used."
```

```quiz
id: sq-cache-gaps
question: "A sequence has CACHE 10. A session calls nextval three times and then disconnects. What does the next session's first nextval return?"
options:
  - text: "11, because the first session reserved all ten and lost the seven it did not use"
    correct: true
  - text: "4, because the sequence only advanced by three"
  - text: "4, because unused cached values are returned to the sequence on disconnect"
  - text: "11, and the seven unused values are reissued later"
explain: "A cache is reserved per session, never shared, and never given back. With a cache of ten the keys come out in multiples of ten per connection, which is the trade for one WAL write per ten values instead of per value. The default cache of 1 is the right default."
```

```quiz
id: sq-restart-transactional
question: "Inside a transaction that then rolls back, one statement calls setval and another runs ALTER SEQUENCE ... RESTART. Which of them survives?"
options:
  - text: "setval, because it is a function outside transaction control, while the ALTER is ordinary DDL"
    correct: true
  - text: "Both, because sequences are never transactional"
  - text: "Neither, because the rollback undoes every change to the sequence"
  - text: "The RESTART, because it rewrites the sequence's definition"
explain: "This is the confusing pair: the two functions, nextval and setval, ignore the transaction, and everything spelled CREATE, ALTER or DROP obeys it. RESTART looks like setval and behaves like ALTER."
```

```quiz
id: sq-default-type
question: "CREATE SEQUENCE with no options, and a serial column's sequence. How do the two differ?"
options:
  - text: "The bare sequence is bigint, while serial creates an integer one"
    correct: true
  - text: "They are identical, since serial just calls CREATE SEQUENCE"
  - text: "The bare sequence has no maximum, while serial's stops at two billion"
  - text: "The bare sequence has a cache of 32 and serial's has 1"
explain: "A sequence with no AS clause counts in bigint, up to about nine quintillion. serial makes an integer column and an integer sequence, so it stops a little past two billion; bigserial, or an explicit bigint identity, is the version that does not."
```

```quiz
id: sq-cycle-key
question: "What is wrong with pointing a key column's default at a CYCLE sequence?"
options:
  - text: "After the wrap it reissues values that are already in the table"
    correct: true
  - text: "Nothing, as long as the maximum is large enough"
  - text: "Cycling sequences cannot be used as a column default at all"
  - text: "The wrap raises an error instead of returning a value"
explain: "CYCLE replaces the error at the end with a wrap back to the start, which means the sequence stops being a source of unique values. It is the right setting for something like a rotating slot number and the wrong one for anything a unique constraint depends on."
```

```quiz
id: sq-owned-by
question: "A sequence is created by hand and used as a column's default, without OWNED BY. What happens when the table is dropped?"
options:
  - text: "The sequence stays behind, counting for nothing"
    correct: true
  - text: "The sequence is dropped with the table"
  - text: "The drop is refused while a sequence points at the table"
  - text: "The sequence is dropped only with DROP TABLE CASCADE"
explain: "Ownership is what ties a sequence's lifetime to a column, and it is what serial and the identity clause set up automatically. OWNED BY adds it after the fact; without it, the sequence is an independent object and dropping the table leaves an orphan."
```

```mistakes
- mistake: "Reading a new key back with lastval"
  fix: "lastval reports the last sequence this session touched, whichever one that was. A trigger that advances a second sequence changes the answer. Name the sequence with currval, or better, read the value back with the INSERT statement's own RETURNING clause."
- mistake: "Repairing a sequence with setval on the table's largest key, twice"
  fix: "The two-argument form means that value has been issued, so running it again after one more insert hands the same number out twice. Use max plus one with a third argument of false, or compute it in one statement from pg_get_serial_sequence."
- mistake: "Treating a key column as a row count or an ordering of inserts"
  fix: "Rolled back transactions keep the numbers they took, cached blocks are lost with their session, and a crash discards whatever a logged range had not handed out. Unique and increasing is the promise; contiguous is not."
- mistake: "Raising CACHE to speed up inserts"
  fix: "Each session reserves the whole block and loses what it does not use, so the keys come out in multiples of the cache size. The WAL already covers a range ahead, so a cache above 1 earns its keep only against a measured bottleneck."
- mistake: "Expecting RESTART or setval to notice the rows in the table"
  fix: "Neither looks at the table the sequence feeds. Both will happily set the counter back to a value that already exists in a key column, and the error only appears later, on the insert."
- mistake: "Using a CYCLE sequence for anything unique"
  fix: "The wrap reissues every value from the start. Keep CYCLE for counters that are meant to repeat, and leave the error at the end in place for keys."
- mistake: "Creating a sequence by hand for a column and leaving it unowned"
  fix: "Add OWNED BY table.column, or declare the column as an identity and let the server do it. An unowned sequence outlives its table and nothing will ever clean it up."
- mistake: "Declaring AS smallint to make a sequence smaller"
  fix: "Every sequence is one page on disk regardless of type. The AS clause only caps the counter, so the sole effect is an error once the table passes thirty-two thousand rows."
```

## Practice

```task
id: sq-state-and-setval
title: "Read a sequence's definition, its state, and move it"
goal: |
  Work in `/home/learner/lab/creating-tables/sequences/state`. The setup has removed any sequence
  called `xs_ctr`.

  Create `xs_ctr` counting in `integer`, starting at 100, stepping by 10, with a maximum of 200 and
  nothing else set. Then write four files:

  1. `def.txt`: one line from `pg_sequences`, `data_type|start_value|min_value|max_value|increment_by|cycle|cache_size`.
  2. `state.txt`: two lines, each `last_value|is_called` read straight from the sequence - the first
     before any value has been handed out, the second after the calls in `calls.txt`.
  3. `calls.txt`: one line, `a|b|c` - two `nextval` calls and a `currval`, all three in one
     statement.
  4. `setval.txt`: two lines. Move the sequence to 150 so that 150 counts as already issued, and
     write the next value. Then move it to 150 again so that 150 has not been issued, and write the
     next value.
folder: /home/learner/lab/creating-tables/sequences/state
setup: |
  mkdir -p /home/learner/lab/creating-tables/sequences/state
  rm -f /home/learner/lab/creating-tables/sequences/state/*.txt
  psql -q -c "DROP SEQUENCE IF EXISTS xs_ctr CASCADE"
hints:
  - "A sequence answers a plain select of last_value, log_cnt and is_called, with no from-clause tricks needed beyond its name."
  - "Write the first line of state.txt before the calls, because is_called is false only until the first nextval."
  - "setval takes an optional third argument, and false is the one that leaves the value unissued."
checks:
  - name: "The definition, with the two bounds that were not set"
    run: cd /home/learner/lab/creating-tables/sequences/state && test -s def.txt && cat def.txt
    expect: "integer|100|1|200|10|f|1"
  - name: "Not yet called, then called"
    run: cd /home/learner/lab/creating-tables/sequences/state && test -s state.txt && cat state.txt
    expect: |
      100|f
      110|t
  - name: "Two values and the session's own view of the last one"
    run: cd /home/learner/lab/creating-tables/sequences/state && test -s calls.txt && cat calls.txt
    expect: "100|110|110"
  - name: "The third argument decides whether 150 comes back"
    run: cd /home/learner/lab/creating-tables/sequences/state && test -s setval.txt && cat setval.txt
    expect: |
      160
      150
solution: |
  cd ~/lab/creating-tables/sequences/state
  psql -q -c "CREATE SEQUENCE xs_ctr AS integer START WITH 100 INCREMENT BY 10 MAXVALUE 200"
  psql -tA -F '|' -c "select data_type, start_value, min_value, max_value, increment_by, cycle, cache_size from pg_sequences where sequencename = 'xs_ctr'" > def.txt
  psql -tA -F '|' -c "select last_value, is_called from xs_ctr" > state.txt
  psql -tA -F '|' -c "select nextval('xs_ctr'), nextval('xs_ctr'), currval('xs_ctr')" > calls.txt
  psql -tA -F '|' -c "select last_value, is_called from xs_ctr" >> state.txt
  psql -q -o /dev/null -c "select setval('xs_ctr', 150)"
  psql -tA -c "select nextval('xs_ctr')" > setval.txt
  psql -q -o /dev/null -c "select setval('xs_ctr', 150, false)"
  psql -tA -c "select nextval('xs_ctr')" >> setval.txt
  cat def.txt state.txt calls.txt setval.txt
```

```task
id: sq-what-a-rollback-undoes
title: "Four changes, one rollback each, two survivors"
goal: |
  Work in `/home/learner/lab/creating-tables/sequences/rollback`. The setup has removed any sequence
  called `xs_nt`.

  Create `xs_nt` with no options. Then run four separate transactions, each of which makes one kind
  of change and then rolls back, and record what survived in four files of one line each:

  1. `nextval.txt`: a transaction that calls `nextval` twice and rolls back; write the value the
     next `nextval` returns afterwards.
  2. `setval.txt`: a transaction that calls `setval` with 500 and rolls back; write the sequence's
     `last_value` afterwards.
  3. `restart.txt`: a transaction that runs `ALTER SEQUENCE ... RESTART WITH 900` and rolls back;
     write the sequence's `last_value` afterwards.
  4. `increment.txt`: a transaction that runs `ALTER SEQUENCE ... INCREMENT BY 100` and rolls back;
     write `increment_by` from `pg_sequences` afterwards.
folder: /home/learner/lab/creating-tables/sequences/rollback
setup: |
  mkdir -p /home/learner/lab/creating-tables/sequences/rollback
  rm -f /home/learner/lab/creating-tables/sequences/rollback/*.txt
  psql -q -c "DROP SEQUENCE IF EXISTS xs_nt CASCADE"
hints:
  - "A whole transaction fits in one psql argument: BEGIN, the statements and ROLLBACK separated by semicolons."
  - "Adding -o /dev/null to that call keeps the rolled-back statements' own output off the screen."
  - "Two of the four leave the sequence exactly where it was; work out which two before you run them."
checks:
  - name: "The two values the rollback did not give back"
    run: cd /home/learner/lab/creating-tables/sequences/rollback && test -s nextval.txt && cat nextval.txt
    expect: "3"
  - name: "setval ignored the rollback"
    run: cd /home/learner/lab/creating-tables/sequences/rollback && test -s setval.txt && cat setval.txt
    expect: "500"
  - name: "RESTART did not"
    run: cd /home/learner/lab/creating-tables/sequences/rollback && test -s restart.txt && cat restart.txt
    expect: "500"
  - name: "Nor did the change to the increment"
    run: cd /home/learner/lab/creating-tables/sequences/rollback && test -s increment.txt && cat increment.txt
    expect: "1"
solution: |
  cd ~/lab/creating-tables/sequences/rollback
  psql -q -c "CREATE SEQUENCE xs_nt"
  psql -q -o /dev/null -c "BEGIN; SELECT nextval('xs_nt'); SELECT nextval('xs_nt'); ROLLBACK;"
  psql -tA -c "select nextval('xs_nt')" > nextval.txt
  psql -q -o /dev/null -c "BEGIN; SELECT setval('xs_nt', 500); ROLLBACK;"
  psql -tA -c "select last_value from xs_nt" > setval.txt
  psql -q -o /dev/null -c "BEGIN; ALTER SEQUENCE xs_nt RESTART WITH 900; ROLLBACK;"
  psql -tA -c "select last_value from xs_nt" > restart.txt
  psql -q -o /dev/null -c "BEGIN; ALTER SEQUENCE xs_nt INCREMENT BY 100; ROLLBACK;"
  psql -tA -c "select increment_by from pg_sequences where sequencename = 'xs_nt'" > increment.txt
  cat nextval.txt setval.txt restart.txt increment.txt
```

```task
id: sq-bounds-and-cycles
title: "Walk three sequences to their ends"
goal: |
  Work in `/home/learner/lab/creating-tables/sequences/bounds`. The setup has removed the four
  sequences this task creates.

  Build three sequences and a fourth that will be refused, and write four files:

  1. `vals.txt`: `xs_cap` starts at 10, steps by 5, has a minimum of 10 and a maximum of 25. Write
     the four values it can produce, one per line, then one more call with its standard error folded
     into the file as a fifth line.
  2. `cycle.txt`: `xs_cyc` has a minimum of 1, a maximum of 3, and cycles. Write seven values, one
     per line.
  3. `down.txt`: `xs_dn` steps by -1, starts at 3, with a minimum of 1 and a maximum of 3. Write
     three values and then a fourth call with its error folded in, four lines in all.
  4. `type.txt`: two lines - `data_type|min_value|max_value` from `pg_sequences` for `xs_sm`, a
     sequence declared as `smallint` with nothing else set, and then the error from an attempt to
     create `xs_big` as `smallint` with a maximum of 100000.
folder: /home/learner/lab/creating-tables/sequences/bounds
setup: |
  mkdir -p /home/learner/lab/creating-tables/sequences/bounds
  rm -f /home/learner/lab/creating-tables/sequences/bounds/*.txt
  psql -q -c "DROP SEQUENCE IF EXISTS xs_cap CASCADE" -c "DROP SEQUENCE IF EXISTS xs_cyc CASCADE" -c "DROP SEQUENCE IF EXISTS xs_dn CASCADE" -c "DROP SEQUENCE IF EXISTS xs_sm CASCADE" -c "DROP SEQUENCE IF EXISTS xs_big CASCADE"
hints:
  - "select nextval(...) from generate_series(1,4) calls it four times in one statement and prints the values in order."
  - "Folding standard error into the file needs 2>&1 after the redirect, and the redirect has to be the appending kind to keep the lines already there."
  - "A descending sequence needs its maximum set too, because the default maximum for one is -1."
checks:
  - name: "Four values and the ceiling"
    run: cd /home/learner/lab/creating-tables/sequences/bounds && test -s vals.txt && cat vals.txt
    expect: |
      10
      15
      20
      25
      ERROR:  nextval: reached maximum value of sequence "xs_cap" (25)
  - name: "Round and round"
    run: cd /home/learner/lab/creating-tables/sequences/bounds && test -s cycle.txt && cat cycle.txt
    expect: |
      1
      2
      3
      1
      2
      3
      1
  - name: "Down to the floor"
    run: cd /home/learner/lab/creating-tables/sequences/bounds && test -s down.txt && cat down.txt
    expect: |
      3
      2
      1
      ERROR:  nextval: reached minimum value of sequence "xs_dn" (1)
  - name: "The type caps it, and says so at creation"
    run: cd /home/learner/lab/creating-tables/sequences/bounds && test -s type.txt && cat type.txt
    expect: |
      smallint|1|32767
      ERROR:  MAXVALUE (100000) is out of range for sequence data type smallint
solution: |
  cd ~/lab/creating-tables/sequences/bounds
  psql -q -c "CREATE SEQUENCE xs_cap START WITH 10 INCREMENT BY 5 MINVALUE 10 MAXVALUE 25"
  psql -tA -c "select nextval('xs_cap') from generate_series(1,4)" > vals.txt
  psql -tA -c "select nextval('xs_cap')" >> vals.txt 2>&1
  psql -q -c "CREATE SEQUENCE xs_cyc MINVALUE 1 MAXVALUE 3 CYCLE"
  psql -tA -c "select nextval('xs_cyc') from generate_series(1,7)" > cycle.txt
  psql -q -c "CREATE SEQUENCE xs_dn INCREMENT BY -1 START WITH 3 MINVALUE 1 MAXVALUE 3"
  psql -tA -c "select nextval('xs_dn') from generate_series(1,3)" > down.txt
  psql -tA -c "select nextval('xs_dn')" >> down.txt 2>&1
  psql -q -c "CREATE SEQUENCE xs_sm AS smallint"
  psql -tA -F '|' -c "select data_type, min_value, max_value from pg_sequences where sequencename = 'xs_sm'" > type.txt
  psql -tA -c "CREATE SEQUENCE xs_big AS smallint MAXVALUE 100000" >> type.txt 2>&1
  cat vals.txt cycle.txt down.txt type.txt
```
