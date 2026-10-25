---
id: top-n-per-group
title: "Top N per group"
summary: "The newest three rows of every account, written twice: numbered by a window and filtered in an outer query, and fetched three at a time by a LATERAL subquery. Both answers checked against each other, both plans measured with and without the index that decides which one is cheap, plus the tie at third place and the accounts with nothing to show."
minutes: 30
objectives:
  - Number rows per group and filter the numbering in an outer query
  - Write the same query with CROSS JOIN LATERAL and a LIMIT
  - Prove the two forms return the same rows
  - Read both plans and say which work each one does
  - Explain why an index on the group and sort keys changes the answer
  - Keep groups that have no rows, with LEFT JOIN LATERAL
  - Choose between cutting a tie at N and keeping it with FETCH FIRST WITH TIES
sources:
  - title: "PostgreSQL window functions"
    url: https://www.postgresql.org/docs/18/functions-window.html
  - title: "PostgreSQL SELECT and LATERAL"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-LATERAL
resources:
  - title: "PostgreSQL LIMIT and OFFSET"
    url: https://www.postgresql.org/docs/18/queries-limit.html
    kind: reference
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
    kind: reference
---

"The three most recent movements for every account" is the most-asked window question after the
running total, and it is the one where a window function is not automatically the right answer. This
lesson writes it both ways, checks them against each other, and then reads the two plans — because
the choice between them is a question about indexes, not about taste.

Ten movements across three accounts, with two on the same day in account `a`:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mv CASCADE" \
    -c "CREATE TABLE mv (id int primary key, acct text, at date, amt int)" \
    -c "INSERT INTO mv VALUES (1,'a','2026-04-05',50),(2,'a','2026-04-04',40),(3,'a','2026-04-03',30),(4,'a','2026-04-03',31),(5,'a','2026-04-01',10),(6,'b','2026-04-03',25),(7,'b','2026-04-02',15),(8,'b','2026-04-01',5),(9,'c','2026-04-02',8),(10,'c','2026-04-01',7)" \
    -c "ANALYZE mv"
$ psql -c "select * from mv order by acct, at desc, id"
 id | acct |     at     | amt 
----+------+------------+-----
  1 | a    | 2026-04-05 |  50
  2 | a    | 2026-04-04 |  40
  3 | a    | 2026-04-03 |  30
  4 | a    | 2026-04-03 |  31
  5 | a    | 2026-04-01 |  10
  6 | b    | 2026-04-03 |  25
  7 | b    | 2026-04-02 |  15
  8 | b    | 2026-04-01 |   5
  9 | c    | 2026-04-02 |   8
 10 | c    | 2026-04-01 |   7
(10 rows)
```

Account `a` has five movements, `b` has three and `c` has only two — so a correct answer returns
eight rows, not nine.

## Number, then filter

```console runnable
$ psql -c "select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mv order by acct, rn"
 acct |     at     | amt | rn 
------+------------+-----+----
 a    | 2026-04-05 |  50 |  1
 a    | 2026-04-04 |  40 |  2
 a    | 2026-04-03 |  31 |  3
 a    | 2026-04-03 |  30 |  4
 a    | 2026-04-01 |  10 |  5
 b    | 2026-04-03 |  25 |  1
 b    | 2026-04-02 |  15 |  2
 b    | 2026-04-01 |   5 |  3
 c    | 2026-04-02 |   8 |  1
 c    | 2026-04-01 |   7 |  2
(10 rows)
```

Every row now carries its position within its account, newest first. The three newest are the rows
whose position is 1, 2 or 3 — and that filter has to happen one level up:

```console runnable
$ psql -c "select acct, at, amt, rn from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mv) s where rn <= 3 order by acct, rn"
 acct |     at     | amt | rn 
------+------------+-----+----
 a    | 2026-04-05 |  50 |  1
 a    | 2026-04-04 |  40 |  2
 a    | 2026-04-03 |  31 |  3
 b    | 2026-04-03 |  25 |  1
 b    | 2026-04-02 |  15 |  2
 b    | 2026-04-01 |   5 |  3
 c    | 2026-04-02 |   8 |  1
 c    | 2026-04-01 |   7 |  2
(8 rows)
```

Eight rows: three, three and two. Account `c` was not padded out to three, which is right — there is
no third movement to show.

The subquery is not decoration. WHERE runs before the window functions do, so the numbering does not
exist yet when the filter is evaluated:

```console runnable
$ psql -c "select acct, at, row_number() over (partition by acct order by at desc) as rn from mv where row_number() over (partition by acct order by at desc) <= 3"
ERROR:  window functions are not allowed in WHERE
LINE 1: ...ion by acct order by at desc) as rn from mv where row_number...
                                                             ^
```

A CTE works just as well as a subquery and reads better in a long query. Either way there is one
more level of nesting than people expect the first time.

## Third place, and the tie

Account `a` has two movements on April 3rd. Which of them is the third newest? The three numbering
functions disagree, exactly as the ranking lesson measured — here it decides how many rows come
back:

```console runnable
$ psql -c "select at, amt, row_number() over (partition by acct order by at desc, id desc) as rn, rank() over (partition by acct order by at desc) as rnk, dense_rank() over (partition by acct order by at desc) as dns from mv where acct = 'a' order by at desc, id desc"
     at     | amt | rn | rnk | dns 
------------+-----+----+-----+-----
 2026-04-05 |  50 |  1 |   1 |   1
 2026-04-04 |  40 |  2 |   2 |   2
 2026-04-03 |  31 |  3 |   3 |   3
 2026-04-03 |  30 |  4 |   3 |   3
 2026-04-01 |  10 |  5 |   5 |   4
(5 rows)
```

`row_number` hands out 3 and 4, so one of the two April 3rd rows is in the answer and the other is
not. `rank` gives both of them 3, so both are in. Count the rows each filter returns:

```console runnable
$ psql -tA -F '|' -c "select 'row_number', count(*) from (select row_number() over (partition by acct order by at desc, id desc) as n from mv) s where n <= 3"
row_number|8
$ psql -tA -F '|' -c "select 'rank', count(*) from (select rank() over (partition by acct order by at desc) as n from mv) s where n <= 3"
rank|9
$ psql -tA -F '|' -c "select 'dense_rank', count(*) from (select dense_rank() over (partition by acct order by at desc) as n from mv) s where n <= 3"
dense_rank|9
```

Eight against nine. Pick deliberately: `row_number` for "no more than three rows, I do not mind
which", `rank` for "the top three places, however many rows that is". And whichever you pick, give
the window's ORDER BY a tiebreaker — the numbering above uses `id desc`, so the newer of the two
April 3rd rows wins the third slot every time. Without one, which row gets cut is whatever the sort
felt like.

## The LATERAL version

The other way to read the question is "for each account, run a query that returns its three newest
rows". That is literally what `LATERAL` does — a subquery that may refer to the row of the table
beside it:

```console runnable
$ psql -c "select g.acct, x.at, x.amt from (select distinct acct from mv) g cross join lateral (select at, amt from mv where mv.acct = g.acct order by at desc, id desc limit 3) x order by g.acct, x.at desc"
 acct |     at     | amt 
------+------------+-----
 a    | 2026-04-05 |  50
 a    | 2026-04-04 |  40
 a    | 2026-04-03 |  31
 b    | 2026-04-03 |  25
 b    | 2026-04-02 |  15
 b    | 2026-04-01 |   5
 c    | 2026-04-02 |   8
 c    | 2026-04-01 |   7
(8 rows)
```

The same eight rows. Read it inside out: `g` is the list of groups, the lateral subquery is an
ordinary "newest three" query with a WHERE that joins it to the current group, and `CROSS JOIN
LATERAL` runs it once per group. No window function anywhere. [[joins]] has the LATERAL mechanics in
full.

Nothing stops you proving the two forms equal rather than believing it:

```console runnable
$ psql -tA -c "select count(*) from (select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mv) s where rn <= 3) w full join (select g.acct, x.at, x.amt from (select distinct acct from mv) g cross join lateral (select at, amt from mv where mv.acct = g.acct order by at desc, id desc limit 3) x) l on l.acct = w.acct and l.at = w.at and l.amt = w.amt where w.acct is null or l.acct is null"
0
```

A FULL JOIN on every column, counting the rows that matched on only one side: zero means the two
result sets are the same set of rows. It is the cheapest regression test there is for a rewrite.

## The group list matters

`select distinct acct from mv` is a list of the accounts that have movements. If you have a real
table of accounts, use it — and then the two forms stop agreeing, in a way that is usually a
feature:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ac CASCADE" \
    -c "CREATE TABLE ac (acct text primary key, name text)" \
    -c "INSERT INTO ac VALUES ('a','alpha'),('b','bravo'),('c','charlie'),('d','delta')" \
    -c "ANALYZE ac"
$ psql -c "select a.acct, x.at, x.amt from ac a cross join lateral (select at, amt from mv where mv.acct = a.acct order by at desc, id desc limit 2) x order by a.acct, x.at desc"
 acct |     at     | amt 
------+------------+-----
 a    | 2026-04-05 |  50
 a    | 2026-04-04 |  40
 b    | 2026-04-03 |  25
 b    | 2026-04-02 |  15
 c    | 2026-04-02 |   8
 c    | 2026-04-01 |   7
(6 rows)
```

Account `d` has no movements, and `CROSS JOIN` drops it: a lateral subquery that returns no rows
removes its outer row, just as an inner join would. Swap in a LEFT JOIN and it survives:

```console runnable
$ psql -c "select a.acct, x.at, x.amt from ac a left join lateral (select at, amt from mv where mv.acct = a.acct order by at desc, id desc limit 2) x on true order by a.acct, x.at desc"
 acct |     at     | amt 
------+------------+-----
 a    | 2026-04-05 |  50
 a    | 2026-04-04 |  40
 b    | 2026-04-03 |  25
 b    | 2026-04-02 |  15
 c    | 2026-04-02 |   8
 c    | 2026-04-01 |   7
 d    |            |    
(7 rows)
```

`ON TRUE` is the idiom — a lateral join has its condition inside the subquery, so there is nothing
left to put in the ON clause, and `LEFT JOIN ... ON TRUE` means "keep the outer row whatever the
subquery says". Delta comes back with nulls.

The window version cannot do this at all:

```console runnable
$ psql -c "select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mv) s where rn <= 2 order by acct, at desc"
 acct |     at     | amt 
------+------------+-----
 a    | 2026-04-05 |  50
 a    | 2026-04-04 |  40
 b    | 2026-04-03 |  25
 b    | 2026-04-02 |  15
 c    | 2026-04-02 |   8
 c    | 2026-04-01 |   7
(6 rows)
```

A window function only ever decorates rows that exist. There is no row for delta anywhere in `mv`,
so no partition for delta, so no output — and no amount of frame or filter will invent one. If the
answer has to list every account, the group list has to come from the accounts table, which means a
join, which means LATERAL is already most of the way there.

## LIMIT has the same tie, and a cure

Inside the lateral subquery, `LIMIT 3` is doing the job `row_number() <= 3` did, and it cuts a tie
the same arbitrary way:

```console runnable
$ psql -c "select at, amt from mv where acct = 'a' order by at desc, id desc limit 3"
     at     | amt 
------------+-----
 2026-04-05 |  50
 2026-04-04 |  40
 2026-04-03 |  31
(3 rows)
```

With the `id desc` tiebreaker that is pinned down. Drop the tiebreaker and you can have the other
behaviour on purpose:

```console runnable
$ psql -c "select at, amt from mv where acct = 'a' order by at desc fetch first 3 rows with ties"
     at     | amt 
------------+-----
 2026-04-05 |  50
 2026-04-04 |  40
 2026-04-03 |  30
 2026-04-03 |  31
(4 rows)
```

`FETCH FIRST n ROWS WITH TIES` is `LIMIT n` that refuses to split a tie in the ORDER BY — the `rank`
of the LIMIT family, and four rows come back. Across all four accounts the two forms differ by
exactly the tie:

```console runnable
$ psql -tA -F '|' -c "select 'limit 3', count(*) from (select a.acct from ac a cross join lateral (select at from mv where mv.acct = a.acct order by at desc, id desc limit 3) x) s"
limit 3|8
$ psql -tA -F '|' -c "select 'with ties 3', count(*) from (select a.acct from ac a cross join lateral (select at from mv where mv.acct = a.acct order by at desc fetch first 3 rows with ties) x) s"
with ties 3|9
```

Eight and nine again, the same two numbers the numbering functions gave. In the plan it is still the
same `Limit` node:

```console runnable
$ psql -tAq -c "explain (costs off) select at, amt from mv where acct = 'a' order by at desc fetch first 3 rows with ties"
Limit
  ->  Sort
        Sort Key: at DESC
        ->  Seq Scan on mv
              Filter: (acct = 'a'::text)
```

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ac CASCADE"
```

## The plans

Ten rows cannot tell you which form is faster. Twenty thousand movements across fifty accounts can:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mvb CASCADE" \
    -c "CREATE TABLE mvb (id int primary key, acct int, at date, amt int)" \
    -c "INSERT INTO mvb SELECT g, g % 50, date '2026-01-01' + (g % 400), g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE mvb"
$ psql -tA -F '|' -c "select count(*), count(distinct acct) from mvb"
20000|50
```

The window form, with no index to help it:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mvb) s where rn <= 3"
Subquery Scan on s (actual rows=150.00 loops=1)
  ->  WindowAgg (actual rows=150.00 loops=1)
        Window: w1 AS (PARTITION BY mvb.acct ORDER BY mvb.at, mvb.id ROWS UNBOUNDED PRECEDING)
        Run Condition: (row_number() OVER w1 <= 3)
        Storage: Memory  Maximum Storage: 17kB
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: mvb.acct, mvb.at DESC, mvb.id DESC
              Sort Method: quicksort  Memory: 1394kB
              ->  Seq Scan on mvb (actual rows=20000.00 loops=1)
```

One pass: read 20000 rows, sort them all in 1394kB of memory, then walk them and stop numbering each
account after three thanks to the `Run Condition`. The window node emitted 150 rows. The
`DESC` keywords are missing from the `Window:` line and present on the `Sort Key`, which is how
PostgreSQL always prints it.

The LATERAL form, with no index either:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select g.acct, x.at, x.amt from (select distinct acct from mvb) g cross join lateral (select at, amt from mvb where mvb.acct = g.acct order by at desc, id desc limit 3) x"
Nested Loop (actual rows=150.00 loops=1)
  ->  HashAggregate (actual rows=50.00 loops=1)
        Group Key: mvb.acct
        Batches: 1  Memory Usage: 32kB
        ->  Seq Scan on mvb (actual rows=20000.00 loops=1)
  ->  Limit (actual rows=3.00 loops=50)
        ->  Sort (actual rows=3.00 loops=50)
              Sort Key: mvb_1.at DESC, mvb_1.id DESC
              Sort Method: top-N heapsort  Memory: 25kB
              ->  Seq Scan on mvb mvb_1 (actual rows=400.00 loops=50)
                    Filter: (acct = mvb.acct)
                    Rows Removed by Filter: 19600
```

This is the bad case. `loops=50` on a `Seq Scan` that removes 19600 rows each time: the table was
read fifty times, a million rows in all, to find 150. Without an index, numbering everything once
beats scanning everything per group — which is the opposite of what people expect from a query with
`LIMIT 3` in it.

Now add the index the lateral form has been asking for:

```console runnable
$ psql -q -c "CREATE INDEX mvb_acct_at ON mvb (acct, at desc, id desc)" -c "ANALYZE mvb"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select g.acct, x.at, x.amt from (select distinct acct from mvb) g cross join lateral (select at, amt from mvb where mvb.acct = g.acct order by at desc, id desc limit 3) x"
Nested Loop (actual rows=150.00 loops=1)
  ->  HashAggregate (actual rows=50.00 loops=1)
        Group Key: mvb.acct
        Batches: 1  Memory Usage: 32kB
        ->  Seq Scan on mvb (actual rows=20000.00 loops=1)
  ->  Limit (actual rows=3.00 loops=50)
        ->  Index Scan using mvb_acct_at on mvb mvb_1 (actual rows=3.00 loops=50)
              Index Cond: (acct = mvb.acct)
              Index Searches: 50
```

`actual rows=3.00 loops=50`: three rows read per account, 150 rows in total, fifty index searches.
The inner side of the loop now does the least work any plan could do for this question. The window
form with the same index available:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mvb) s where rn <= 3"
Subquery Scan on s (actual rows=150.00 loops=1)
  ->  WindowAgg (actual rows=150.00 loops=1)
        Window: w1 AS (PARTITION BY mvb.acct ORDER BY mvb.at, mvb.id ROWS UNBOUNDED PRECEDING)
        Run Condition: (row_number() OVER w1 <= 3)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using mvb_acct_at on mvb (actual rows=20000.00 loops=1)
              Index Searches: 1
```

The sort is gone — the index already has the rows in `(acct, at desc, id desc)` order — but the scan
still reads all 20000 of them. It cannot skip: a window function has to walk its partitions in order,
and the `Run Condition` only lets it stop *numbering*, not stop reading. One index search against
fifty; 20000 rows against 150.

So the rule, and it is not about elegance:

- **Few groups, many rows each, and an index on `(group, sort keys)`** — the LATERAL form wins,
  often by orders of magnitude, because it never touches the rows it does not return.
- **No such index, or groups as numerous as the rows** — the window form wins: one scan and one
  sort beats one scan per group.
- **You need the numbering anyway** (a rank column in the output, or "number 4 onwards") — the
  window form, because it already computed what you want.

[[indexes]] is where the index above belongs, and [[explain-and-the-planner]] is where `loops` and
`Rows Removed by Filter` get read properly.

One more small win for the group list. When the groups come from their own table, the whole
`HashAggregate` over the big table disappears:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS accts CASCADE" \
    -c "CREATE TABLE accts (acct int primary key)" \
    -c "INSERT INTO accts SELECT DISTINCT acct FROM mvb" \
    -c "VACUUM ANALYZE accts"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select a.acct, x.at, x.amt from accts a cross join lateral (select at, amt from mvb where mvb.acct = a.acct order by at desc, id desc limit 3) x"
Nested Loop (actual rows=150.00 loops=1)
  ->  Seq Scan on accts a (actual rows=50.00 loops=1)
  ->  Limit (actual rows=3.00 loops=50)
        ->  Index Scan using mvb_acct_at on mvb (actual rows=3.00 loops=50)
              Index Cond: (acct = a.acct)
              Index Searches: 50
```

Fifty rows read from a fifty-row table, then three index rows per account. That plan reads 200 rows
to answer a question about 20000, and it is the one to aim for.

And the two forms still agree on the big table:

```console runnable
$ psql -tA -c "select count(*) from (select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mvb) s where rn <= 3) w full join (select a.acct, x.at, x.amt from accts a cross join lateral (select at, amt from mvb where mvb.acct = a.acct order by at desc, id desc limit 3) x) l on l.acct = w.acct and l.at = w.at and l.amt = w.amt where w.acct is null or l.acct is null"
0
```

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mvb CASCADE" -c "DROP TABLE IF EXISTS accts CASCADE"
```

## One row per group, and no rows at all

For N = 1 there is a third form, and it is the shortest:

```console runnable
$ psql -c "select distinct on (acct) acct, at, amt from mv order by acct, at desc, id desc"
 acct |     at     | amt 
------+------------+-----
 a    | 2026-04-05 |  50
 b    | 2026-04-03 |  25
 c    | 2026-04-02 |   8
(3 rows)
$ psql -c "select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mv) s where rn = 1 order by acct"
 acct |     at     | amt 
------+------------+-----
 a    | 2026-04-05 |  50
 b    | 2026-04-03 |  25
 c    | 2026-04-02 |   8
(3 rows)
$ psql -c "select g.acct, x.at, x.amt from (select distinct acct from mv) g cross join lateral (select at, amt from mv where mv.acct = g.acct order by at desc, id desc limit 1) x order by g.acct"
 acct |     at     | amt 
------+------------+-----
 a    | 2026-04-05 |  50
 b    | 2026-04-03 |  25
 c    | 2026-04-02 |   8
(3 rows)
```

`DISTINCT ON (acct)` keeps the first row of each account in the ORDER BY it is given, which must
start with the same expressions. It is PostgreSQL-only, it does not generalise to N = 3, and for
N = 1 it is the clearest of the three.

Sometimes you do not want rows at all, and then the answer is not top-N but an aggregate:

```console runnable
$ psql -c "select acct, (array_agg(amt order by at desc, id desc))[1:3] as newest3 from mv group by acct order by acct"
 acct |  newest3   
------+------------
 a    | {50,40,31}
 b    | {25,15,5}
 c    | {8,7}
(3 rows)
```

One row per account with the three newest amounts in an array, built by an ordered aggregate and
sliced. `c` has two elements rather than three padded with nulls. This is the shape an API response
usually wants, and it is a plain GROUP BY — no window, no lateral, one pass.

## The other engines

SQLite does the window form exactly as PostgreSQL does:

```console runnable
$ sqlite3 ":memory:" "create table m (acct text, at text, amt int); insert into m values ('a','2026-04-05',50),('a','2026-04-04',40),('a','2026-04-03',30),('b','2026-04-03',25),('b','2026-04-02',15); select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc) as rn from m) where rn <= 2 order by acct, at desc;"
a|2026-04-05|50
a|2026-04-04|40
b|2026-04-03|25
b|2026-04-02|15
```

It has no `LATERAL` at all:

```console runnable
$ sqlite3 ":memory:" "create table m (acct text, at text, amt int); insert into m values ('a','2026-04-05',50); select g.acct, x.at from (select distinct acct from m) g cross join lateral (select at from m where m.acct = g.acct limit 1) x;"
Error: in prepare, near "select": syntax error
  elect distinct acct from m) g cross join lateral (select at from m where m.acc
                                      error here ---^
```

MySQL has both:

```console runnable
$ mysql learner -N -B -e "drop table if exists m; create table m (acct varchar(4), at date, amt int); insert into m values ('a','2026-04-05',50),('a','2026-04-04',40),('a','2026-04-03',30),('b','2026-04-03',25),('b','2026-04-02',15); select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc) as rn from m) s where rn <= 2 order by acct, at desc; drop table m;"
a	2026-04-05	50
a	2026-04-04	40
b	2026-04-03	25
b	2026-04-02	15
$ mysql learner -N -B -e "drop table if exists m; create table m (acct varchar(4), at date, amt int); insert into m values ('a','2026-04-05',50),('a','2026-04-04',40),('b','2026-04-03',25); select g.acct, x.at, x.amt from (select distinct acct from m) g join lateral (select at, amt from m where m.acct = g.acct order by at desc limit 2) x on true order by g.acct, x.at desc; drop table m;"
a	2026-04-05	50
a	2026-04-04	40
b	2026-04-03	25
```

Note MySQL's subquery in the FROM clause needs the alias `s` that PostgreSQL also requires, and that
its lateral join is spelled the same way. Neither engine has `WITH TIES`:

```console runnable
$ mysql learner -N -B -e "drop table if exists m; create table m (acct varchar(4), at date, amt int); insert into m values ('a','2026-04-05',50),('a','2026-04-04',40); select at from m order by at desc fetch first 1 rows with ties; drop table m;"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'fetch first 1 rows with ties' at line 1
$ sqlite3 ":memory:" "create table m (at text); insert into m values ('2026-04-05'); select at from m order by at desc fetch first 1 rows with ties;"
Error: in prepare, near "fetch": syntax error
  select at from m order by at desc fetch first 1 rows with ties;
                      error here ---^
```

So the portable top-N is the window form, and the portable "keep the ties" is `rank() <= n`.
[[other-engines]] has the rest.

```quiz
id: tn-why-subquery
question: "Why must the rn <= 3 filter live in an outer query rather than beside the window function?"
options:
  - text: "WHERE is evaluated before window functions, so the numbering does not exist yet"
    correct: true
  - text: "Window functions cannot appear in a subquery"
  - text: "The planner would otherwise compute the window twice"
  - text: "row_number returns a bigint, which WHERE cannot compare"
explain: "The error is explicit: window functions are not allowed in WHERE. Windows are computed after WHERE, GROUP BY and HAVING and before ORDER BY and LIMIT, so filtering on their output needs one more query level - a subquery or a CTE."
```

```quiz
id: tn-row-count
question: "Three accounts have 5, 3 and 2 movements. How many rows does the row_number() <= 3 form return?"
options:
  - text: "Eight - three, three and two"
    correct: true
  - text: "Nine - three from each account"
  - text: "Ten - every row is numbered"
  - text: "Nine, with one null row padding the short account"
explain: "A group with fewer than N rows contributes what it has; nothing is padded. If the answer has to show three rows per group whatever happens, the padding has to be generated, usually with a generate_series joined to the groups."
```

```quiz
id: tn-ties
question: "Two rows tie for third place in a group. Which filter keeps both?"
options:
  - text: "rank() over (...) <= 3"
    correct: true
  - text: "row_number() over (...) <= 3"
  - text: "LIMIT 3 inside a lateral subquery"
  - text: "dense_rank() over (...) < 3"
explain: "rank gives both tied rows 3, so both pass. row_number numbers them 3 and 4 and cuts one arbitrarily, as does LIMIT 3. FETCH FIRST 3 ROWS WITH TIES is the LIMIT form that behaves like rank. dense_rank also keeps both, but its numbering counts distinct values, so a filter on it means something different."
```

```quiz
id: tn-empty-group
question: "An accounts table has a row with no movements at all. Which form can still produce a line for it?"
options:
  - text: "LEFT JOIN LATERAL ... ON TRUE against the accounts table"
    correct: true
  - text: "The window form, with a frame of unbounded preceding and following"
  - text: "CROSS JOIN LATERAL against the accounts table"
  - text: "Any of them, since a partition is created for every group"
explain: "A window function decorates rows that exist, and there are no rows for that account to decorate. CROSS JOIN LATERAL drops an outer row whose subquery returned nothing. LEFT JOIN LATERAL ... ON TRUE keeps it with nulls in the subquery's columns."
```

```quiz
id: tn-no-index
question: "Twenty thousand rows, fifty groups, no index. The lateral plan shows a Seq Scan with loops=50 and Rows Removed by Filter: 19600. What does that mean?"
options:
  - text: "The whole table was scanned once per group - a million rows read to return 150"
    correct: true
  - text: "The planner read 19600 rows once and discarded them"
  - text: "Fifty rows were read fifty times"
  - text: "The LIMIT 3 stopped each scan after three rows"
explain: "A nested loop runs its inner side once per outer row, and the inner side here is a full scan filtered to one account. The LIMIT cannot stop it early because the rows have to be sorted by date before the top three are known. This is the case where the window form, with its single sort, wins."
```

```quiz
id: tn-with-index
question: "With an index on (acct, at desc, id desc), the lateral form reads 3 rows per group and the window form reads all 20000. Why can the window form not skip rows too?"
options:
  - text: "It has to walk each partition in order; the Run Condition stops the numbering, not the scan"
    correct: true
  - text: "A window function cannot use an index at all"
  - text: "The Run Condition is only an estimate"
  - text: "The index is in the wrong order for the window"
explain: "The index removes the sort - that is the win the window form gets from it - but the WindowAgg node still consumes every row of every partition. The Run Condition lets it stop evaluating row_number once the answer cannot pass the filter, which saves work per row, not rows."
```

```quiz
id: tn-array
question: "You need one row per account carrying its three newest amounts. Which is the simplest?"
options:
  - text: "GROUP BY with an ordered array_agg, sliced to the first three elements"
    correct: true
  - text: "The window form, with the rows pivoted afterwards"
  - text: "Three correlated subqueries, one per position"
  - text: "LATERAL with LIMIT 3, then DISTINCT"
explain: "(array_agg(amt order by at desc, id desc))[1:3] is one aggregate over one GROUP BY, and a group with fewer than three rows simply yields a shorter array. If what you want is rows rather than arrays, go back to the window or lateral form."
```

```mistakes
- mistake: "Putting the rn <= 3 filter in the same WHERE as the window function"
  fix: "Window functions are not allowed in WHERE. Wrap the numbering in a subquery or a CTE and filter outside it."
- mistake: "Expecting every group to contribute N rows"
  fix: "A group with fewer rows contributes fewer. Padding has to be generated deliberately, and a group with no rows needs an outer list and a LEFT JOIN LATERAL."
- mistake: "Numbering with row_number over an ORDER BY that has ties"
  fix: "Which tied row lands inside the cut is then the sort's choice. Add a unique tiebreaker, or use rank if both tied rows belong in the answer."
- mistake: "Assuming the LATERAL form is faster because it says LIMIT 3"
  fix: "Without an index on the group and sort keys it scans the whole table once per group. Measure it: loops and Rows Removed by Filter tell you immediately."
- mistake: "Assuming the window form is faster because it is one pass"
  fix: "One pass over everything can be far more work than three index rows per group. With few groups and the right index, LATERAL wins by orders of magnitude."
- mistake: "Taking the group list from the fact table when a dimension table exists"
  fix: "select distinct acct from mv costs a whole scan and an aggregate. Joining the accounts table instead removes that step, and lets the query show accounts with no rows."
- mistake: "Reaching for DISTINCT ON to get the top three"
  fix: "DISTINCT ON keeps one row per group, not N, and it is PostgreSQL-only. For N = 1 it is the clearest form; beyond that use the window or lateral version."
- mistake: "Using LIMIT where the question asks for the top three places"
  fix: "LIMIT cuts a tie at the boundary. FETCH FIRST n ROWS WITH TIES keeps it in PostgreSQL, and rank() <= n keeps it everywhere."
```

## Practice

```task
id: tn-number-and-cut
title: "Three per group, and the tie at third place"
goal: |
  In `/home/learner/lab/window/tn`, the setup has created `mv (id, acct, at, amt)` - five movements
  for account `a`, three for `b` and two for `c`, with two of `a`'s on the same day.

  Use `psql -tA -F '|'` for every file.

  1. Write `top3.txt`: `acct|at|amt|rn`, the three newest movements per account, numbered newest
     first with `id desc` as the tiebreaker. Order by account then number.
  2. Write `counts.txt`: three lines, each a label and a count - how many rows a filter of at most
     three keeps when the numbering is `row_number`, `rank` and `dense_rank`. Use `at desc` alone
     as the order for the last two.
  3. Write `boundary.txt`: `at|amt|rn|rnk|dns` for account `a` only, ordered newest first with
     `id desc` as the tiebreaker - the row number with that tiebreaker, and the rank and dense rank
     over `at desc` alone.
  4. Write `ties.txt`: `at|amt` for account `a`, the three newest rows but keeping any row tied with
     the third. Order the file by date descending then amount.
folder: /home/learner/lab/window/tn
setup: |
  mkdir -p /home/learner/lab/window/tn
  rm -f /home/learner/lab/window/tn/*.txt
  psql -q -c "DROP TABLE IF EXISTS mv CASCADE" \
    -c "CREATE TABLE mv (id int primary key, acct text, at date, amt int)" \
    -c "INSERT INTO mv VALUES (1,'a','2026-04-05',50),(2,'a','2026-04-04',40),(3,'a','2026-04-03',30),(4,'a','2026-04-03',31),(5,'a','2026-04-01',10),(6,'b','2026-04-03',25),(7,'b','2026-04-02',15),(8,'b','2026-04-01',5),(9,'c','2026-04-02',8),(10,'c','2026-04-01',7)" \
    -c "ANALYZE mv"
hints:
  - "The filter on a window function needs one more query level."
  - "A group with fewer than three rows contributes what it has."
  - "FETCH FIRST n ROWS WITH TIES is the LIMIT that will not split a tie."
checks:
  - name: "The three newest per account"
    run: cd /home/learner/lab/window/tn && test -s top3.txt && cat top3.txt
    expect: |
      a|2026-04-05|50|1
      a|2026-04-04|40|2
      a|2026-04-03|31|3
      b|2026-04-03|25|1
      b|2026-04-02|15|2
      b|2026-04-01|5|3
      c|2026-04-02|8|1
      c|2026-04-01|7|2
  - name: "What each numbering keeps"
    run: cd /home/learner/lab/window/tn && test -s counts.txt && cat counts.txt
    expect: |
      row_number|8
      rank|9
      dense_rank|9
  - name: "The three numberings at the boundary"
    run: cd /home/learner/lab/window/tn && test -s boundary.txt && cat boundary.txt
    expect: |
      2026-04-05|50|1|1|1
      2026-04-04|40|2|2|2
      2026-04-03|31|3|3|3
      2026-04-03|30|4|3|3
      2026-04-01|10|5|5|4
  - name: "Keeping the tie instead of cutting it"
    run: cd /home/learner/lab/window/tn && test -s ties.txt && cat ties.txt
    expect: |
      2026-04-05|50
      2026-04-04|40
      2026-04-03|30
      2026-04-03|31
solution: |
  cd ~/lab/window/tn
  psql -tA -F '|' -c "select acct, at, amt, rn from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mv) s where rn <= 3 order by acct, rn" > top3.txt
  psql -tA -F '|' -c "select 'row_number', count(*) from (select row_number() over (partition by acct order by at desc, id desc) as n from mv) s where n <= 3" > counts.txt
  psql -tA -F '|' -c "select 'rank', count(*) from (select rank() over (partition by acct order by at desc) as n from mv) s where n <= 3" >> counts.txt
  psql -tA -F '|' -c "select 'dense_rank', count(*) from (select dense_rank() over (partition by acct order by at desc) as n from mv) s where n <= 3" >> counts.txt
  psql -tA -F '|' -c "select at, amt, row_number() over (partition by acct order by at desc, id desc), rank() over (partition by acct order by at desc), dense_rank() over (partition by acct order by at desc) from mv where acct = 'a' order by at desc, id desc" > boundary.txt
  psql -tA -F '|' -c "select * from (select at, amt from mv where acct = 'a' order by at desc fetch first 3 rows with ties) s order by at desc, amt" > ties.txt
  cat top3.txt counts.txt boundary.txt ties.txt
```

```task
id: tn-lateral-and-empty
title: "The same answer with LATERAL, and the account with nothing"
goal: |
  Still in `/home/learner/lab/window/tn`. The setup has added `ac (acct, name)` with four accounts -
  `d` has no movements at all.

  Use `psql -tA -F '|'`.

  1. Write `lat.txt`: `acct|at|amt`, the two newest movements per account, using the accounts table
     and a lateral subquery that drops accounts with nothing. Order by account then date descending.
  2. Write `left.txt`: the same with the accounts that have no movements kept, their columns empty.
  3. Write `agree.txt`: a single number - how many rows the window form and the lateral form of the
     two-newest query disagree about, counted with a FULL JOIN on all three columns. It is zero.
  4. Write `one.txt`: `acct|at|amt`, one line per account with movements, its newest movement, using
     DISTINCT ON.
  5. Write `oneagree.txt`: a single number again - the disagreement between that DISTINCT ON answer
     and a lateral subquery with LIMIT 1.
folder: /home/learner/lab/window/tn
setup: |
  mkdir -p /home/learner/lab/window/tn
  rm -f /home/learner/lab/window/tn/lat.txt /home/learner/lab/window/tn/left.txt /home/learner/lab/window/tn/agree.txt /home/learner/lab/window/tn/one.txt /home/learner/lab/window/tn/oneagree.txt
  psql -q -c "DROP TABLE IF EXISTS mv CASCADE" \
    -c "CREATE TABLE mv (id int primary key, acct text, at date, amt int)" \
    -c "INSERT INTO mv VALUES (1,'a','2026-04-05',50),(2,'a','2026-04-04',40),(3,'a','2026-04-03',30),(4,'a','2026-04-03',31),(5,'a','2026-04-01',10),(6,'b','2026-04-03',25),(7,'b','2026-04-02',15),(8,'b','2026-04-01',5),(9,'c','2026-04-02',8),(10,'c','2026-04-01',7)" \
    -c "DROP TABLE IF EXISTS ac CASCADE" \
    -c "CREATE TABLE ac (acct text primary key, name text)" \
    -c "INSERT INTO ac VALUES ('a','alpha'),('b','bravo'),('c','charlie'),('d','delta')" \
    -c "ANALYZE mv"
hints:
  - "A lateral subquery sees the columns of the table listed before it."
  - "A lateral join puts its condition inside the subquery, so the ON clause is just TRUE."
  - "A FULL JOIN with a count of the unmatched rows on either side is the cheapest equality test."
checks:
  - name: "Two newest per account, the lateral way"
    run: cd /home/learner/lab/window/tn && test -s lat.txt && cat lat.txt
    expect: |
      a|2026-04-05|50
      a|2026-04-04|40
      b|2026-04-03|25
      b|2026-04-02|15
      c|2026-04-02|8
      c|2026-04-01|7
  - name: "The empty account survives a left join"
    run: cd /home/learner/lab/window/tn && test -s left.txt && cat left.txt
    expect: |
      a|2026-04-05|50
      a|2026-04-04|40
      b|2026-04-03|25
      b|2026-04-02|15
      c|2026-04-02|8
      c|2026-04-01|7
      d||
  - name: "The two forms agree"
    run: cd /home/learner/lab/window/tn && test -s agree.txt && cat agree.txt
    expect: |
      0
  - name: "The newest of each, with DISTINCT ON"
    run: cd /home/learner/lab/window/tn && test -s one.txt && cat one.txt
    expect: |
      a|2026-04-05|50
      b|2026-04-03|25
      c|2026-04-02|8
  - name: "And it agrees with a LIMIT 1 lateral"
    run: cd /home/learner/lab/window/tn && test -s oneagree.txt && cat oneagree.txt
    expect: |
      0
solution: |
  cd ~/lab/window/tn
  psql -tA -F '|' -c "select a.acct, x.at, x.amt from ac a cross join lateral (select at, amt from mv where mv.acct = a.acct order by at desc, id desc limit 2) x order by a.acct, x.at desc" > lat.txt
  psql -tA -F '|' -c "select a.acct, x.at, x.amt from ac a left join lateral (select at, amt from mv where mv.acct = a.acct order by at desc, id desc limit 2) x on true order by a.acct, x.at desc" > left.txt
  psql -tA -c "select count(*) from (select acct, at, amt from (select acct, at, amt, row_number() over (partition by acct order by at desc, id desc) as rn from mv) s where rn <= 2) w full join (select a.acct, x.at, x.amt from ac a cross join lateral (select at, amt from mv where mv.acct = a.acct order by at desc, id desc limit 2) x) l on l.acct = w.acct and l.at = w.at and l.amt = w.amt where w.acct is null or l.acct is null" > agree.txt
  psql -tA -F '|' -c "select distinct on (acct) acct, at, amt from mv order by acct, at desc, id desc" > one.txt
  psql -tA -c "select count(*) from (select distinct on (acct) acct, at, amt from mv order by acct, at desc, id desc) d full join (select a.acct, x.at, x.amt from ac a cross join lateral (select at, amt from mv where mv.acct = a.acct order by at desc, id desc limit 1) x) l on l.acct = d.acct and l.at = d.at and l.amt = d.amt where d.acct is null or l.acct is null" > oneagree.txt
  cat lat.txt left.txt agree.txt one.txt oneagree.txt
```

```task
id: tn-arrays-and-one-group
title: "Arrays instead of rows, and one group at a time"
goal: |
  Still in `/home/learner/lab/window/tn`, with `psql -tA -F '|'`.

  1. Write `arr.txt`: `acct|newest3`, one line per account, the three newest amounts as an array,
     newest first with `id desc` as the tiebreaker. The short account gets a shorter array.
  2. Write `arrlen.txt`: `acct|n`, the length of each of those arrays.
  3. Write `single.txt`: `at|amt`, the three newest movements of account `b` only - no window
     function and no lateral join.
  4. Write `nth.txt`: `acct|third`, one line per account, the third newest amount or nothing if the
     account has fewer than three movements. Use the array form.
folder: /home/learner/lab/window/tn
setup: |
  mkdir -p /home/learner/lab/window/tn
  rm -f /home/learner/lab/window/tn/arr.txt /home/learner/lab/window/tn/arrlen.txt /home/learner/lab/window/tn/single.txt /home/learner/lab/window/tn/nth.txt
  psql -q -c "DROP TABLE IF EXISTS mv CASCADE" \
    -c "CREATE TABLE mv (id int primary key, acct text, at date, amt int)" \
    -c "INSERT INTO mv VALUES (1,'a','2026-04-05',50),(2,'a','2026-04-04',40),(3,'a','2026-04-03',30),(4,'a','2026-04-03',31),(5,'a','2026-04-01',10),(6,'b','2026-04-03',25),(7,'b','2026-04-02',15),(8,'b','2026-04-01',5),(9,'c','2026-04-02',8),(10,'c','2026-04-01',7)" \
    -c "ANALYZE mv"
hints:
  - "array_agg takes its own ORDER BY inside the parentheses."
  - "A slice of an array is written with a colon between the two positions."
  - "For a single group, ORDER BY and LIMIT are the whole query."
checks:
  - name: "The three newest as an array"
    run: cd /home/learner/lab/window/tn && test -s arr.txt && cat arr.txt
    expect: |
      a|{50,40,31}
      b|{25,15,5}
      c|{8,7}
  - name: "How long each array is"
    run: cd /home/learner/lab/window/tn && test -s arrlen.txt && cat arrlen.txt
    expect: |
      a|3
      b|3
      c|2
  - name: "One group needs no window at all"
    run: cd /home/learner/lab/window/tn && test -s single.txt && cat single.txt
    expect: |
      2026-04-03|25
      2026-04-02|15
      2026-04-01|5
  - name: "The third newest, or nothing"
    run: cd /home/learner/lab/window/tn && test -s nth.txt && cat nth.txt
    expect: |
      a|31
      b|5
      c|
solution: |
  cd ~/lab/window/tn
  psql -tA -F '|' -c "select acct, (array_agg(amt order by at desc, id desc))[1:3] from mv group by acct order by acct" > arr.txt
  psql -tA -F '|' -c "select acct, cardinality((array_agg(amt order by at desc, id desc))[1:3]) from mv group by acct order by acct" > arrlen.txt
  psql -tA -F '|' -c "select at, amt from mv where acct = 'b' order by at desc, id desc limit 3" > single.txt
  psql -tA -F '|' -c "select acct, (array_agg(amt order by at desc, id desc))[3] from mv group by acct order by acct" > nth.txt
  cat arr.txt arrlen.txt single.txt nth.txt
```
