---
id: intersect-and-except
title: "INTERSECT and EXCEPT"
summary: "Rows that two result sets share and rows that only one of them has, the ALL variants that count copies instead of removing them, the nulls that match each other here, a three-part diff of two tables built out of EXCEPT, how EXCEPT differs from NOT EXISTS in duplicates and in nulls, the HashSetOp nodes and the sorted fallback, and the precedence that makes INTERSECT bind tighter than UNION."
minutes: 25
objectives:
  - Find the rows two result sets share with INTERSECT
  - Find the rows only the first result set has with EXCEPT
  - Use INTERSECT ALL and EXCEPT ALL to count copies rather than drop them
  - Build a diff of two tables that separates added, removed and changed rows
  - Explain how EXCEPT differs from NOT EXISTS for duplicates and for nulls
  - Read the HashSetOp and SetOp nodes in the plan
  - Predict how a chain mixing UNION and INTERSECT is grouped
sources:
  - title: "PostgreSQL combining queries"
    url: https://www.postgresql.org/docs/18/queries-union.html
  - title: "PostgreSQL SELECT, INTERSECT and EXCEPT clauses"
    url: https://www.postgresql.org/docs/18/sql-select.html
resources:
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
    kind: reference
---

`UNION` adds two result sets together. The other two set operators compare them: `INTERSECT` keeps
the rows that appear in both, and `EXCEPT` keeps the rows of the first that do not appear in the
second. Between them they answer "what do these two queries agree on" and "what did this one have
that that one did not", which is the whole job of a diff.

They follow the same branch rules as `UNION` — same number of columns, compatible types, output
names from the first branch — and they remove duplicates the same way unless you write `ALL`. What
is new is that `EXCEPT` is not symmetric, that the `ALL` variants do arithmetic on copies, and that
the plan node is called something else.

## Two snapshots of one table

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS live CASCADE" -c "DROP TABLE IF EXISTS backup CASCADE" \
  -c "CREATE TABLE live (id int, name text, qty int)" \
  -c "CREATE TABLE backup (id int, name text, qty int)" \
  -c "INSERT INTO live VALUES (1,'bolt',10),(2,'nut',4),(3,'washer',7),(3,'washer',7),(5,'pin',1)" \
  -c "INSERT INTO backup VALUES (1,'bolt',10),(2,'nut',9),(3,'washer',7),(4,'clip',2)"
$ psql -q -c "ANALYZE live" -c "ANALYZE backup"
$ psql -c "select * from live order by id"
 id |  name  | qty 
----+--------+-----
  1 | bolt   |  10
  2 | nut    |   4
  3 | washer |   7
  3 | washer |   7
  5 | pin    |   1
(5 rows)
$ psql -c "select * from backup order by id"
 id |  name  | qty 
----+--------+-----
  1 | bolt   |  10
  2 | nut    |   9
  3 | washer |   7
  4 | clip   |   2
(4 rows)
```

Read the two tables as the same inventory at two moments. `bolt` is untouched. `nut` changed its
quantity. `washer` is unchanged but recorded twice in `live`. `pin` is new. `clip` is gone.

## INTERSECT: the rows both sides have

```console runnable
$ psql -c "select * from live intersect select * from backup order by id"
 id |  name  | qty 
----+--------+-----
  1 | bolt   |  10
  3 | washer |   7
(2 rows)
```

Two rows survive, and they are the two whose every column matches. `nut` is in both tables by name
and id, but `INTERSECT` compares the whole output row, and `4` is not `9`. The duplicate `washer`
collapsed into one row on the way through.

## EXCEPT: the rows only the first side has

```console runnable
$ psql -c "select * from live except select * from backup order by id"
 id | name | qty 
----+------+-----
  2 | nut  |   4
  5 | pin  |   1
(2 rows)
$ psql -c "select * from backup except select * from live order by id"
 id | name | qty 
----+------+-----
  2 | nut  |   9
  4 | clip |   2
(2 rows)
```

Swapping the branches gives a different answer, which is the point: `EXCEPT` is directional.
`live EXCEPT backup` is what was added or changed; `backup EXCEPT live` is what was removed or
changed. The changed row `nut` appears in both lists, once with each of its two quantities, and
that is the signature of a modification rather than an insertion.

## The ALL variants count copies

Without `ALL`, both operators work on sets: each side is reduced to its distinct rows first. With
`ALL` they work on multisets and do arithmetic on the number of copies.

```console runnable
$ psql -c "select * from live except all select * from backup order by id"
 id |  name  | qty 
----+--------+-----
  2 | nut    |   4
  3 | washer |   7
  5 | pin    |   1
(3 rows)
```

`washer` is back. `live` holds two copies of it and `backup` holds one, so `EXCEPT ALL` returns the
one copy that has no partner. The rule for each distinct row is `max(0, left - right)` copies out,
and for `INTERSECT ALL` it is `min(left, right)`. A pair of tiny tables makes the arithmetic
visible:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS m1 CASCADE" -c "DROP TABLE IF EXISTS m2 CASCADE" \
  -c "CREATE TABLE m1 (x int)" -c "CREATE TABLE m2 (x int)" \
  -c "INSERT INTO m1 VALUES (1),(1),(1),(2)" -c "INSERT INTO m2 VALUES (1),(2),(2)"
$ psql -tA -F '|' -c "select x, count(*) from (select x from m1 intersect all select x from m2) s group by x order by x"
1|1
2|1
$ psql -tA -F '|' -c "select x, count(*) from (select x from m1 except all select x from m2) s group by x order by x"
1|2
```

Three ones against one one: `INTERSECT ALL` returns `min(3,1)` = one copy, `EXCEPT ALL` returns
`max(0, 3-1)` = two copies. One two against two twos: `min(1,2)` = one copy intersected, and
`max(0, 1-2)` = nothing left over.

Note what that means for the plain forms on this fixture — `INTERSECT` and `INTERSECT ALL` gave the
same two rows for `live` and `backup`, because no row had copies on *both* sides. The `ALL` only
shows itself when both branches hold duplicates of the same row.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from (select * from live intersect select * from backup) a), (select count(*) from (select * from live intersect all select * from backup) b), (select count(*) from (select * from live except select * from backup) c), (select count(*) from (select * from live except all select * from backup) d)"
2|2|2|3
```

## Two nulls are the same row here

As with `UNION`, duplicate removal treats nulls as not distinct, so a null in one branch cancels a
null in the other:

```console runnable
$ psql -tAc "select count(*) from (select null::int intersect select null::int) s"
1
$ psql -tAc "select count(*) from (select null::int except select null::int) s"
0
```

One row from the intersection and nothing from the difference. Hold on to that; it is the first of
the two reasons `EXCEPT` and `NOT EXISTS` are not interchangeable.

## A diff of two tables

The symmetric difference — everything the two sides disagree about, labelled with which side it came
from — is two `EXCEPT`s stacked with `UNION ALL`:

```console runnable
$ psql -c "select 'only in live' as side, id, name, qty from (select * from live except select * from backup) a union all select 'only in backup', id, name, qty from (select * from backup except select * from live) b order by side, id"
      side      | id | name | qty 
----------------+----+------+-----
 only in backup |  2 | nut  |   9
 only in backup |  4 | clip |   2
 only in live   |  2 | nut  |   4
 only in live   |  5 | pin  |   1
(4 rows)
```

Four rows for three facts, because the changed row is listed on both sides. To separate a change
from an insertion, ask whether the key still exists on the other side:

```console runnable
$ psql -c "select l.* from (select * from live except select * from backup) l join backup b on b.id = l.id order by l.id"
 id | name | qty 
----+------+-----
  2 | nut  |   4
(1 row)
$ psql -tA -F '|' -c "with gone as (select * from live except select * from backup), added as (select * from backup except select * from live) select (select count(*) from gone g where exists (select 1 from backup b where b.id = g.id)) as changed, (select count(*) from gone g where not exists (select 1 from backup b where b.id = g.id)) as only_live, (select count(*) from added a where not exists (select 1 from live l where l.id = a.id)) as only_backup"
1|1|1
```

One changed, one added, one removed — the three numbers a diff is made of, from one statement.

Comparing a subset of the columns answers a different question, and it is worth being deliberate
about which one you asked. On ids and names alone, `nut` matches and drops out:

```console runnable
$ psql -c "select id, name from live except select id, name from backup order by id"
 id | name 
----+------
  5 | pin
(1 row)
```

`EXCEPT` with no rows in it is also the cheapest way to assert that one result set is contained in
another:

```console runnable
$ psql -tAc "select not exists (select * from backup except select * from live) as backup_is_subset"
f
$ psql -tAc "select not exists (select id, name from backup except select id, name from live) as keys_are_subset"
f
$ psql -tAc "select count(*) from (select * from live except select * from live) s"
0
$ psql -tAc "select count(*) from (select * from live except all select * from live) s"
0
```

A table minus itself is empty, with or without `ALL`, which is the sanity check to run first when a
diff surprises you.

The join-based alternative is worth knowing because it answers the key question directly instead of
the row question, and it can show both sides of a change on one line:

```console runnable
$ psql -c "select coalesce(l.id, b.id) as id, l.qty as live_qty, b.qty as backup_qty from (select distinct * from live) l full join backup b on l.id = b.id and l.name = b.name where l.id is null or b.id is null order by id"
 id | live_qty | backup_qty 
----+----------+------------
  4 |          |          2
  5 |        1 |           
(2 rows)
```

That found the two rows whose key is missing on one side, and it did *not* find `nut`, whose key
matches on both. Neither shape is the right one in general: `EXCEPT` compares rows, the full join
compares keys. [[joins]] has the join side of this in detail.

## EXCEPT against NOT EXISTS

`EXCEPT` and an anti-join with `NOT EXISTS` are often described as two spellings of one thing. They
are not, and the differences are easy to measure. Start with duplicates:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS d1 CASCADE" -c "DROP TABLE IF EXISTS d2 CASCADE" \
  -c "CREATE TABLE d1 (x int)" -c "CREATE TABLE d2 (x int)" \
  -c "INSERT INTO d1 VALUES (1),(1),(2)" -c "INSERT INTO d2 VALUES (3)"
$ psql -tA -F '|' -c "select (select count(*) from (select x from d1 except select x from d2) a), (select count(*) from d1 where not exists (select 1 from d2 where d2.x = d1.x))"
2|3
```

`EXCEPT` returned the two distinct values; `NOT EXISTS` returned three rows, because it filters the
left table and keeps every copy. Now add a null to each side:

```console runnable
$ psql -q -c "INSERT INTO d2 VALUES (null)" -c "INSERT INTO d1 VALUES (null)"
$ psql -tA -F '|' -c "select (select count(*) from (select x from d1 except select x from d2) a), (select count(*) from d1 where not exists (select 1 from d2 where d2.x = d1.x))"
2|4
$ psql -tAc "select count(*) from (select x from d1 intersect select x from d2) a"
1
```

`EXCEPT` still says two: the null on the left was cancelled by the null on the right. `NOT EXISTS`
says four, because `d2.x = d1.x` is unknown for a null and no match was found, so the null row
survived the filter. The `INTERSECT` confirms the other half — those two nulls met in the
intersection.

So: `EXCEPT` compares whole rows, removes duplicates, and treats nulls as equal. `NOT EXISTS`
filters rows of the left side, keeps duplicates, and compares with whatever operator you wrote. Pick
the one whose answer you want, not the one whose plan you remember.

The plans are different too, and on sets with no duplicates and no nulls, where the two agree, the
anti-join is the leaner shape:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ca CASCADE" -c "DROP TABLE IF EXISTS cb CASCADE" \
  -c "CREATE TABLE ca (n int, tag text)" -c "CREATE TABLE cb (n int, tag text)" \
  -c "INSERT INTO ca SELECT g, 'x' FROM generate_series(1, 20000) g" \
  -c "INSERT INTO cb SELECT g, 'x' FROM generate_series(10001, 30000) g"
$ psql -q -c "VACUUM ANALYZE ca" -c "VACUUM ANALYZE cb"
$ psql -tA -F '|' -c "select (select count(*) from (select * from ca except select * from cb) x), (select count(*) from ca a where not exists (select 1 from cb b where b.n = a.n and b.tag = a.tag))"
10000|10000
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select * from ca a where not exists (select 1 from cb b where b.n = a.n and b.tag = a.tag)"
Hash Anti Join (actual rows=10000.00 loops=1)
  Hash Cond: ((a.n = b.n) AND (a.tag = b.tag))
  ->  Seq Scan on ca a (actual rows=20000.00 loops=1)
  ->  Hash (actual rows=20000.00 loops=1)
        Buckets: 32768  Batches: 1  Memory Usage: 999kB
        ->  Seq Scan on cb b (actual rows=20000.00 loops=1)
```

One hash table of 999kB over the right-hand table, and the left side streamed past it.

## The plans

Each operator is one node, with the two branches as its children:

```console runnable
$ psql -tAq -c "explain (costs off) select * from live intersect select * from backup"
HashSetOp Intersect
  ->  Seq Scan on live
  ->  Seq Scan on backup
$ psql -tAq -c "explain (costs off) select * from live except select * from backup"
HashSetOp Except
  ->  Seq Scan on live
  ->  Seq Scan on backup
$ psql -tAq -c "explain (costs off) select * from live except all select * from backup"
HashSetOp Except All
  ->  Seq Scan on live
  ->  Seq Scan on backup
$ psql -tAq -c "explain (costs off) select * from live intersect all select * from backup"
HashSetOp Intersect All
  ->  Seq Scan on live
  ->  Seq Scan on backup
```

The node names the operator, including the `ALL`, which makes a plan the quickest place to check
which one a long query actually used. At scale the shape does not change:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select * from ca except select * from cb"
HashSetOp Except (actual rows=10000.00 loops=1)
  ->  Seq Scan on ca (actual rows=20000.00 loops=1)
  ->  Seq Scan on cb (actual rows=20000.00 loops=1)
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select * from ca intersect select * from cb"
HashSetOp Intersect (actual rows=10000.00 loops=1)
  ->  Seq Scan on ca (actual rows=20000.00 loops=1)
  ->  Seq Scan on cb (actual rows=20000.00 loops=1)
```

Both branches are read in full: 40000 rows in, 10000 out. When the hash will not fit in `work_mem`,
the planner falls back to the sorted algorithm, which is called `SetOp` without the `Hash`:

```console runnable
$ psql -tAq -c "set work_mem = '64kB'; explain (analyze, timing off, summary off, costs off, buffers off) select * from ca except select * from cb"
SetOp Except (actual rows=10000.00 loops=1)
  ->  Sort (actual rows=20000.00 loops=1)
        Sort Key: ca.n, ca.tag
        Sort Method: external merge  Disk: 352kB
        ->  Seq Scan on ca (actual rows=20000.00 loops=1)
  ->  Sort (actual rows=10001.00 loops=1)
        Sort Key: cb.n, cb.tag
        Sort Method: external merge  Disk: 352kB
        ->  Seq Scan on cb (actual rows=20000.00 loops=1)
```

Two sorts, 352kB each on disk, and one detail worth noticing: the second sort emitted 10001 rows,
not 20000. `SetOp` merges two ordered streams, so once the left side is exhausted the right side
stops being read — `cb` sorted all 20000 rows but only the first 10001 were ever pulled out.

One thing neither operator does is use an index to avoid the work. And one thing they should not be
used for is combining conditions on a single table:

```console runnable
$ psql -tAq -c "explain (costs off) select n from ca where n < 100 intersect select n from ca where n > 50"
HashSetOp Intersect
  ->  Seq Scan on ca
        Filter: (n < 100)
  ->  Seq Scan on ca ca_1
        Filter: (n > 50)
$ psql -tAq -c "explain (costs off) select n from ca where n < 100 and n > 50"
Seq Scan on ca
  Filter: ((n < 100) AND (n > 50))
```

Two scans of one table against one scan with two conditions. `INTERSECT` is for comparing result
sets, and `AND` is for comparing columns of a row.

## Precedence

`INTERSECT` binds tighter than `UNION` and `EXCEPT`, which are equal to each other and group to the
left. So this chain intersects the last two branches and unions the result with the first:

```console runnable
$ psql -tAq -c "select 1 union select 2 intersect select 2"
1
2
$ psql -tAq -c "(select 1 union select 2) intersect select 2"
2
$ psql -tAq -c "select 1 except select 2 except select 1"
```

The last one is empty: `(1 EXCEPT 2)` is `1`, and `1 EXCEPT 1` is nothing. Parenthesise anything you
would have to explain.

## What carries over from UNION

The branch rules are identical, errors included — the operator's name is simply substituted into the
message:

```console runnable
$ psql -c "select id from live intersect select id, name from backup"
ERROR:  each INTERSECT query must have the same number of columns
LINE 1: select id from live intersect select id, name from backup
                                             ^
$ psql -c "select name from live except select qty from backup"
ERROR:  EXCEPT types text and integer cannot be matched
LINE 1: select name from live except select qty from backup
                                            ^
$ psql -c "select '{\"a\":1}'::json intersect select '{\"a\":1}'::json"
ERROR:  could not identify an equality operator for type json
LINE 1: select '{"a":1}'::json intersect select '{"a":1}'::json
               ^
```

`ORDER BY` still attaches to the whole statement and still accepts only output column names, which
come from the first branch:

```console runnable
$ psql -c "select id, name from live except select id, name from backup order by name"
 id | name 
----+------
  5 | pin
(1 row)
$ psql -c "select id as code, name from live except select id, name from backup order by id"
ERROR:  column "id" does not exist
LINE 1: ...ame from live except select id, name from backup order by id
                                                                     ^
DETAIL:  There is a column named "id" in table "*SELECT* 2", but it cannot be referenced from this part of the query.
```

And a branch gets its own `ORDER BY` or `LIMIT` only inside parentheses:

```console runnable
$ psql -c "(select id, name from live order by id limit 3) intersect (select id, name from backup order by id limit 3) order by id"
 id |  name  
----+--------
  1 | bolt
  2 | nut
  3 | washer
(3 rows)
```

Three rows: each branch's first three by id are `bolt`, `nut` and `washer`, and the comparison is on
`id` and `name` only — which is why `nut` survives here although its quantities differ.

## The other two engines

SQLite has `INTERSECT` and `EXCEPT` with the same meanings, but not the `ALL` forms:

```console runnable
$ sqlite3 ":memory:" "create table s1 (x int); create table s2 (x int); insert into s1 values (1),(1),(2); insert into s2 values (1),(3); select group_concat(x) from (select x from s1 intersect select x from s2); select group_concat(x) from (select x from s1 except select x from s2);"
1
2
$ sqlite3 ":memory:" "create table s1 (x int); insert into s1 values (1),(1); select x from s1 intersect all select 1;"
Error: in prepare, near "all": syntax error
  select x from s1 intersect all select 1;
               error here ---^
```

MySQL added both operators in 8.0.31 and does have the `ALL` forms:

```console runnable
$ mysql learner -N -B -e "drop table if exists y1; drop table if exists y2; create table y1 (x int); create table y2 (x int); insert into y1 values (1),(1),(2); insert into y2 values (1),(3); select group_concat(x) from (select x from y1 intersect select x from y2) a; select group_concat(x) from (select x from y1 except select x from y2) b; select group_concat(x) from (select x from y1 intersect all select x from y2) c; drop table y1; drop table y2;"
1
2
1
```

Older MySQL has neither, which is why so much code in the wild diffs with `LEFT JOIN ... IS NULL`
instead. [[other-engines]] lists what each engine supports.

```quiz
id: ie-intersect-whole-row
question: "`live` and `backup` both hold a row with id 2 and name nut, but the quantities differ. Does `select * from live intersect select * from backup` return it?"
options:
  - text: "No — INTERSECT compares every column of the output row, and the quantities differ"
    correct: true
  - text: "Yes, because the id and the name match"
  - text: "Yes, and it returns the row from the first branch"
  - text: "No, because INTERSECT compares only the first column"
explain: "To compare on a subset of the columns, select only those columns in both branches. Then id 2 matches and drops out of an EXCEPT."
```

```quiz
id: ie-except-direction
question: "What is the difference between `live except backup` and `backup except live`?"
options:
  - text: "The first lists what live has and backup does not; the second lists what backup has and live does not — a changed row appears in both"
    correct: true
  - text: "Nothing — EXCEPT is symmetric"
  - text: "The second is an error, since EXCEPT only runs in the order the tables were created"
  - text: "The first removes duplicates and the second does not"
explain: "A row whose key exists on both sides with different values appears once in each direction, with its own version of the data. That is how you spot a modification rather than an insertion."
```

```quiz
id: ie-all-arithmetic
question: "The left side holds three copies of a row and the right side holds one. How many copies come out of EXCEPT ALL and out of INTERSECT ALL?"
options:
  - text: "Two from EXCEPT ALL and one from INTERSECT ALL"
    correct: true
  - text: "Three from EXCEPT ALL and one from INTERSECT ALL"
  - text: "One from each"
  - text: "Nothing from EXCEPT ALL and three from INTERSECT ALL"
explain: "EXCEPT ALL returns max(0, left - right) copies and INTERSECT ALL returns min(left, right). Without ALL each side is reduced to distinct rows first, so both would return one."
```

```quiz
id: ie-nulls
question: "`select null::int except select null::int` returns how many rows?"
options:
  - text: "None — duplicate removal treats two nulls as the same row, so the left null is cancelled"
    correct: true
  - text: "One, since NULL = NULL is unknown and nothing was removed"
  - text: "One, containing NULL"
  - text: "An error, since null has no type to compare"
explain: "Set operations use not-distinct comparison, like GROUP BY and DISTINCT. This is exactly where EXCEPT and NOT EXISTS part company."
```

```quiz
id: ie-vs-not-exists
question: "The left table holds (1),(1),(2) and a NULL; the right holds (3) and a NULL. `except` returns 2 rows and `NOT EXISTS (... where r.x = l.x)` returns 4. Why?"
options:
  - text: "EXCEPT removes duplicates and cancels the null against the right-hand null; NOT EXISTS keeps both copies of 1 and keeps the null, since x = NULL never matches"
    correct: true
  - text: "NOT EXISTS is simply wrong here and should be avoided"
  - text: "EXCEPT ignores nulls entirely"
  - text: "The two counts differ only because of the duplicate 1"
explain: "Both behaviours are correct; they answer different questions. EXCEPT compares whole distinct rows; NOT EXISTS filters the left side with the operator you wrote."
```

```quiz
id: ie-plan-nodes
question: "What node does `explain` show for `a except all b`?"
options:
  - text: "HashSetOp Except All, with the two branches as its children — or SetOp Except All over sorted inputs when the hash would not fit"
    correct: true
  - text: "Append, like UNION ALL"
  - text: "Hash Anti Join"
  - text: "Nested Loop Anti Join"
explain: "The node name spells out the operator and the ALL, which is the fastest way to confirm what a long statement really did. The sorted variant stops reading the right-hand input once the left is exhausted."
```

```quiz
id: ie-precedence
question: "How is `select 1 union select 2 intersect select 2` grouped?"
options:
  - text: "The INTERSECT binds tighter, so it is 1 UNION (2 INTERSECT 2), and two rows come back"
    correct: true
  - text: "Left to right, so it is (1 UNION 2) INTERSECT 2, and one row comes back"
  - text: "Postgres rejects a chain that mixes the operators"
  - text: "UNION binds tighter, so one row comes back"
explain: "INTERSECT has higher precedence than UNION and EXCEPT, which are equal and group to the left. Parentheses make either reading explicit."
```

```mistakes
- mistake: "Expecting EXCEPT to be symmetric"
  fix: "It is directional. A full diff is two EXCEPTs, one in each direction, usually stacked with UNION ALL and labelled."
- mistake: "Reading a changed row as two unrelated changes"
  fix: "A modified row appears in both directions of a diff, once per version. Join back to the other table on the key to tell a change from an insertion."
- mistake: "Using EXCEPT where you wanted NOT EXISTS"
  fix: "EXCEPT removes duplicates, compares whole rows and treats nulls as equal. NOT EXISTS keeps duplicates and compares with your operator. They give different counts on the same data."
- mistake: "Expecting INTERSECT to match rows that agree on the key"
  fix: "It compares every column in the select list. Select just the key columns in both branches if that is the question."
- mistake: "Writing ALL out of habit, or leaving it off out of habit"
  fix: "ALL does arithmetic on copies — min for INTERSECT, max(0, left - right) for EXCEPT. Without it each side is reduced to distinct rows first. Decide which you mean."
- mistake: "Combining two conditions on one table with INTERSECT"
  fix: "That reads the table twice. AND inside one WHERE clause reads it once; set operators are for comparing result sets."
- mistake: "Assuming the operators exist everywhere"
  fix: "SQLite has no INTERSECT ALL or EXCEPT ALL, and MySQL only gained the operators in 8.0.31. Portable code falls back to joins or NOT EXISTS."
```

## Practice

```task
id: ie-both-and-only-one
title: "What they share, and what only one of them has"
goal: |
  In `/home/learner/lab/subqueries/ie`, the setup has created `now_t (id, name, qty)` and
  `then_t (id, name, qty)` — two snapshots of one list. One row is unchanged, one changed its
  quantity, one is new and one is gone.

  1. Write `both.txt`: `id|name|qty` for the rows both snapshots hold, ordered by id.
  2. Write `added.txt`: the rows `now_t` has that `then_t` does not, ordered by id.
  3. Write `removed.txt`: the rows `then_t` has that `now_t` does not, ordered by id.
  4. Write `counts.txt`: one line, `both|added|removed` — the three row counts.
folder: /home/learner/lab/subqueries/ie
setup: |
  mkdir -p /home/learner/lab/subqueries/ie
  rm -f /home/learner/lab/subqueries/ie/*.txt
  psql -q -c "DROP TABLE IF EXISTS now_t CASCADE" -c "DROP TABLE IF EXISTS then_t CASCADE" \
    -c "CREATE TABLE now_t (id int, name text, qty int)" \
    -c "CREATE TABLE then_t (id int, name text, qty int)" \
    -c "INSERT INTO now_t VALUES (1,'bolt',10),(2,'nut',4),(5,'pin',1)" \
    -c "INSERT INTO then_t VALUES (1,'bolt',10),(2,'nut',9),(4,'clip',2)"
hints:
  - "INTERSECT keeps the rows both branches have; EXCEPT keeps the rows of the first that the second lacks."
  - "EXCEPT is directional — swapping the branches answers the other question."
  - "The changed row shows up in both EXCEPT directions, once with each quantity."
checks:
  - name: "The rows both snapshots hold"
    run: cat /home/learner/lab/subqueries/ie/both.txt
    expect: "1|bolt|10"
  - name: "What the newer snapshot added or changed"
    run: cat /home/learner/lab/subqueries/ie/added.txt
    expect: |
      2|nut|4
      5|pin|1
  - name: "What the older snapshot had"
    run: cat /home/learner/lab/subqueries/ie/removed.txt
    expect: |
      2|nut|9
      4|clip|2
  - name: "The three counts"
    run: cat /home/learner/lab/subqueries/ie/counts.txt
    expect: "1|2|2"
solution: |
  cd /home/learner/lab/subqueries/ie
  psql -tA -F '|' -c "select * from now_t intersect select * from then_t order by id" > both.txt
  psql -tA -F '|' -c "select * from now_t except select * from then_t order by id" > added.txt
  psql -tA -F '|' -c "select * from then_t except select * from now_t order by id" > removed.txt
  psql -tA -F '|' -c "select (select count(*) from (select * from now_t intersect select * from then_t) a), (select count(*) from (select * from now_t except select * from then_t) b), (select count(*) from (select * from then_t except select * from now_t) c)" > counts.txt
  cat both.txt added.txt removed.txt counts.txt
```

```task
id: ie-counting-copies
title: "Arithmetic on copies"
goal: |
  In `/home/learner/lab/subqueries/ieall`, the setup has created `k1 (x int)` holding
  `1,1,1,2,null` and `k2 (x int)` holding `1,2,2,null`.

  1. Write `plain.txt`: one line, `intersect|except` — the row counts of `k1` against `k2` with the
     plain operators.
  2. Write `alls.txt`: one line, `intersect_all|except_all` — the same two counts with `ALL`.
  3. Write `copies.txt`: `x|count` for `k1 except all k2`, grouped by x and ordered by x with nulls
     last.
  4. Write `nulls.txt`: one line, the number of rows of `k1 intersect k2` whose `x` is null — that
     is, whether the two nulls met each other.
folder: /home/learner/lab/subqueries/ieall
setup: |
  mkdir -p /home/learner/lab/subqueries/ieall
  rm -f /home/learner/lab/subqueries/ieall/*.txt
  psql -q -c "DROP TABLE IF EXISTS k1 CASCADE" -c "DROP TABLE IF EXISTS k2 CASCADE" \
    -c "CREATE TABLE k1 (x int)" -c "CREATE TABLE k2 (x int)" \
    -c "INSERT INTO k1 VALUES (1),(1),(1),(2),(null)" \
    -c "INSERT INTO k2 VALUES (1),(2),(2),(null)"
hints:
  - "Without ALL each side is reduced to its distinct rows first."
  - "EXCEPT ALL returns max(0, left - right) copies of each row; INTERSECT ALL returns min(left, right)."
  - "For the null row, remember that set operations treat two nulls as the same row."
checks:
  - name: "The plain counts"
    run: cat /home/learner/lab/subqueries/ieall/plain.txt
    expect: "3|0"
  - name: "The ALL counts"
    run: cat /home/learner/lab/subqueries/ieall/alls.txt
    expect: "3|2"
  - name: "How many copies of each row survive"
    run: cat /home/learner/lab/subqueries/ieall/copies.txt
    expect: "1|2"
  - name: "The two nulls met"
    run: cat /home/learner/lab/subqueries/ieall/nulls.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/ieall
  psql -tA -F '|' -c "select (select count(*) from (select x from k1 intersect select x from k2) a), (select count(*) from (select x from k1 except select x from k2) b)" > plain.txt
  psql -tA -F '|' -c "select (select count(*) from (select x from k1 intersect all select x from k2) a), (select count(*) from (select x from k1 except all select x from k2) b)" > alls.txt
  psql -tA -F '|' -c "select x, count(*) from (select x from k1 except all select x from k2) s group by x order by x nulls last" > copies.txt
  psql -tAc "select count(*) from (select x from k1 intersect select x from k2) s where x is null" > nulls.txt
  cat plain.txt alls.txt copies.txt nulls.txt
```

```task
id: ie-diff-and-plan
title: "A three-part diff, and the node that does it"
goal: |
  In `/home/learner/lab/subqueries/iediff`, the setup has created the same two snapshots as the
  first task, plus `big_a` and `big_b` of 20000 rows each that overlap in 10000.

  1. Write `diff.txt`: `side|id|name|qty` for the symmetric difference of the two snapshots,
     labelled `only in now` and `only in then`, ordered by side then id.
  2. Write `parts.txt`: one line, `changed|only_now|only_then` — of the rows `now_t EXCEPT then_t`
     returns, how many have a key that still exists in `then_t` and how many do not, and then how
     many rows of `then_t EXCEPT now_t` have a key that is not in `now_t`.
  3. Write `subset.txt`: one line, `t` or `f` — whether every row of `now_t` also appears in
     `then_t`.
  4. Write `node.txt`: two lines — the top plan node of `big_a EXCEPT big_b` and then of
     `big_a INTERSECT ALL big_b`, from `explain (costs off)`.
folder: /home/learner/lab/subqueries/iediff
setup: |
  mkdir -p /home/learner/lab/subqueries/iediff
  rm -f /home/learner/lab/subqueries/iediff/*.txt
  psql -q -c "DROP TABLE IF EXISTS now_t CASCADE" -c "DROP TABLE IF EXISTS then_t CASCADE" \
    -c "DROP TABLE IF EXISTS big_a CASCADE" -c "DROP TABLE IF EXISTS big_b CASCADE" \
    -c "CREATE TABLE now_t (id int, name text, qty int)" \
    -c "CREATE TABLE then_t (id int, name text, qty int)" \
    -c "INSERT INTO now_t VALUES (1,'bolt',10),(2,'nut',4),(5,'pin',1)" \
    -c "INSERT INTO then_t VALUES (1,'bolt',10),(2,'nut',9),(4,'clip',2)" \
    -c "CREATE TABLE big_a (n int, tag text)" -c "CREATE TABLE big_b (n int, tag text)" \
    -c "INSERT INTO big_a SELECT g, 'x' FROM generate_series(1, 20000) g" \
    -c "INSERT INTO big_b SELECT g, 'x' FROM generate_series(10001, 30000) g"
  psql -q -c "VACUUM ANALYZE now_t" -c "VACUUM ANALYZE then_t" -c "VACUUM ANALYZE big_a" -c "VACUUM ANALYZE big_b"
hints:
  - "Two EXCEPTs in opposite directions, each with a constant label column, stacked with UNION ALL."
  - "A row whose key exists on the other side is a change; a row whose key does not is an insertion or a deletion."
  - "not exists (select * from a except select * from b) is true when a is contained in b."
checks:
  - name: "The symmetric difference"
    run: cat /home/learner/lab/subqueries/iediff/diff.txt
    expect: |
      only in now|2|nut|4
      only in now|5|pin|1
      only in then|2|nut|9
      only in then|4|clip|2
  - name: "Changed, added and removed"
    run: cat /home/learner/lab/subqueries/iediff/parts.txt
    expect: "1|1|1"
  - name: "The newer snapshot is not contained in the older"
    run: cat /home/learner/lab/subqueries/iediff/subset.txt
    expect: "f"
  - name: "The two plan nodes"
    run: cat /home/learner/lab/subqueries/iediff/node.txt
    expect: |
      HashSetOp Except
      HashSetOp Intersect All
solution: |
  cd /home/learner/lab/subqueries/iediff
  psql -tA -F '|' -c "select 'only in now' as side, id, name, qty from (select * from now_t except select * from then_t) a union all select 'only in then', id, name, qty from (select * from then_t except select * from now_t) b order by side, id" > diff.txt
  psql -tA -F '|' -c "with gone as (select * from now_t except select * from then_t), added as (select * from then_t except select * from now_t) select (select count(*) from gone g where exists (select 1 from then_t t where t.id = g.id)), (select count(*) from gone g where not exists (select 1 from then_t t where t.id = g.id)), (select count(*) from added a where not exists (select 1 from now_t n where n.id = a.id))" > parts.txt
  psql -tAc "select not exists (select * from now_t except select * from then_t)" > subset.txt
  psql -tAq -c "explain (costs off) select * from big_a except select * from big_b" | head -1 > node.txt
  psql -tAq -c "explain (costs off) select * from big_a intersect all select * from big_b" | head -1 >> node.txt
  cat diff.txt parts.txt subset.txt node.txt
```
