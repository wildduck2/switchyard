---
id: union-and-union-all
title: "UNION and UNION ALL"
summary: "Stacking two result sets with UNION ALL and with UNION, the rules the branches have to obey, the error when the column counts or the types do not line up, the type UNION needs an equality operator for, where ORDER BY and LIMIT really attach, what the duplicate removal costs in memory and in sorts at 40000 rows, the plans that stream instead of hashing, and the precedence of a three-branch chain."
minutes: 25
objectives:
  - Stack two result sets with UNION ALL and with UNION
  - State the rules the branches must satisfy, and read the error when they do not
  - Explain why UNION needs an equality operator and UNION ALL does not
  - Attach ORDER BY and LIMIT to the whole statement or to one branch on purpose
  - Measure what the duplicate removal costs in memory, in sorts and on disk
  - Recognise the Append, HashAggregate, Unique and Merge Append nodes
  - Predict how a chain of three branches is grouped
sources:
  - title: "PostgreSQL combining queries"
    url: https://www.postgresql.org/docs/18/queries-union.html
  - title: "PostgreSQL SELECT, UNION clause"
    url: https://www.postgresql.org/docs/18/sql-select.html
resources:
  - title: "PostgreSQL type conversion for UNION, CASE and related constructs"
    url: https://www.postgresql.org/docs/18/typeconv-union-case.html
    kind: reference
---

Every query so far produced one result set. `UNION` and `UNION ALL` stack two of them on top of
each other: same columns, more rows. It is how you read from two tables that hold the same shape of
row, how you add a computed row to a result, and how you build a small list of literals to join
against.

The two spellings differ in exactly one thing. `UNION ALL` concatenates. `UNION` concatenates and
then throws duplicate rows away, which costs a hash table or a sort over everything both branches
produced. That cost is the whole reason to know which one you typed.

## Two lists

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS east CASCADE" -c "DROP TABLE IF EXISTS west CASCADE" \
  -c "CREATE TABLE east (city text, pop int)" \
  -c "CREATE TABLE west (city text, pop int)" \
  -c "INSERT INTO east VALUES ('cairo',10),('tunis',6),('cairo',10)" \
  -c "INSERT INTO west VALUES ('lagos',15),('cairo',10),('accra',2)"
$ psql -q -c "ANALYZE east" -c "ANALYZE west"
$ psql -c "select * from east"
 city  | pop 
-------+-----
 cairo |  10
 tunis |   6
 cairo |  10
(3 rows)
$ psql -c "select * from west"
 city  | pop 
-------+-----
 lagos |  15
 cairo |  10
 accra |   2
(3 rows)
```

Six rows in total, and `cairo | 10` appears three times — twice inside `east` and once in `west`.
That is deliberate: duplicates inside one branch matter as much as duplicates across the two.

## UNION ALL stacks, UNION deduplicates

```console runnable
$ psql -c "select city, pop from east union all select city, pop from west"
 city  | pop 
-------+-----
 cairo |  10
 tunis |   6
 cairo |  10
 lagos |  15
 cairo |  10
 accra |   2
(6 rows)
$ psql -c "select city, pop from east union select city, pop from west"
 city  | pop 
-------+-----
 cairo |  10
 lagos |  15
 tunis |   6
 accra |   2
(4 rows)
```

Six rows against four. `UNION` kept one `cairo | 10` out of the three, and it does that by comparing
whole rows — every column in the output list, not just the first.

Look at the order of the second result, though: `cairo`, `lagos`, `tunis`, `accra`. That is not
sorted, and it is not the order the branches were written in either. It is whatever order the
duplicate removal happened to produce, and the next release may produce another. A set operation
promises you a set of rows and nothing about their sequence — if you want an order, write one.

The duplicate removal is not limited to pairs of branches. One branch against itself still collapses:

```console runnable
$ psql -c "select city from east union select city from east"
 city  
-------
 cairo
 tunis
(2 rows)
```

And the counts in one statement, which is the clearest way to see what the keyword bought:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from (select city, pop from east union all select city, pop from west) s), (select count(*) from (select city, pop from east union select city, pop from west) t)"
6|4
```

## What the branches must agree on

Two rules, and both produce an error rather than a surprise. The branches need the same number of
columns:

```console runnable
$ psql -c "select city from east union all select city, pop from west"
ERROR:  each UNION query must have the same number of columns
LINE 1: select city from east union all select city, pop from west
                                               ^
```

And matching columns need a common type:

```console runnable
$ psql -c "select city from east union all select pop from west"
ERROR:  UNION types text and integer cannot be matched
LINE 1: select city from east union all select pop from west
                                               ^
```

Where a common type exists, Postgres resolves to it the same way `CASE` does — the wider of the two
wins — and the result has that type throughout:

```console runnable
$ psql -tA -F '|' -c "select 1 union select 1.5"
1
1.5
$ psql -c "select pg_typeof(x) from (select 1 as x union select 1.5) s limit 1"
 pg_typeof 
-----------
 numeric
(1 row)
$ psql -c "select pg_typeof(x) from (select 1::bigint as x union all select 2::int) s limit 1"
 pg_typeof 
-----------
 bigint
(1 row)
```

A `NULL` with no type of its own takes the type of the branch that has one:

```console runnable
$ psql -c "select pg_typeof(x) from (select null as x union select 1) s where x is not null"
 pg_typeof 
-----------
 integer
(1 row)
```

Column *names*, on the other hand, are not negotiated: the first branch supplies them and the
others are ignored.

```console runnable
$ psql -c "select city as town, pop from east union all select city, pop from west limit 2"
 town  | pop 
-------+-----
 cairo |  10
 tunis |   6
(2 rows)
```

## The types UNION cannot compare

Removing duplicates means comparing rows, so `UNION` needs an equality operator for every column in
the list. Some types do not have one — `json` is the one you will meet, since two differently
spelled documents can mean the same thing and Postgres declines to guess:

```console runnable
$ psql -c "select '{\"a\":1}'::json union select '{\"a\":1}'::json"
ERROR:  could not identify an equality operator for type json
LINE 1: select '{"a":1}'::json union select '{"a":1}'::json
               ^
```

`UNION ALL` compares nothing, so it has no such requirement:

```console runnable
$ psql -c "select '{\"a\":1}'::json union all select '{\"a\":1}'::json"
  json   
---------
 {"a":1}
 {"a":1}
(2 rows)
```

The fix for the first one is `jsonb`, which does have equality — or `UNION ALL`, if you know there
are no duplicates to remove.

Equality here is the type's own, not a character-by-character comparison, which decides cases like
this one:

```console runnable
$ psql -c "select 1.0 union select 1"
 ?column? 
----------
      1.0
(1 row)
$ psql -c "select 1.0 union all select 1"
 ?column? 
----------
      1.0
        1
(2 rows)
```

And `NULL`s are treated as not distinct from each other for this purpose, unlike almost everywhere
else in SQL:

```console runnable
$ psql -c "select x from (select null::int as x union select null::int) s"
 x 
---
  
(1 row)
$ psql -tAc "select count(*) from (select null::int as x union all select null::int) s"
2
```

One row out of two nulls. `=` would have said nothing at all; duplicate removal says they are the
same row, which is the same rule GROUP BY and DISTINCT use.

## Where ORDER BY and LIMIT attach

A trailing `ORDER BY` belongs to the whole statement, not to the last branch:

```console runnable
$ psql -c "select city, pop from east union all select city, pop from west order by pop desc, city"
 city  | pop 
-------+-----
 lagos |  15
 cairo |  10
 cairo |  10
 cairo |  10
 tunis |   6
 accra |   2
(6 rows)
$ psql -c "select city, pop from east union select city, pop from west order by 2 desc limit 3"
 city  | pop 
-------+-----
 lagos |  15
 cairo |  10
 tunis |   6
(3 rows)
```

An ordinal works, as does the name of an output column — but *only* an output column name, and the
output names came from the first branch. Order by the second branch's spelling and the message is
unusually specific about why:

```console runnable
$ psql -c "select city as town, pop from east union all select city, pop from west order by city"
ERROR:  column "city" does not exist
LINE 1: ...from east union all select city, pop from west order by city
                                                                   ^
DETAIL:  There is a column named "city" in table "*SELECT* 2", but it cannot be referenced from this part of the query.
```

Expressions are refused too, in either spelling, and the hint tells you both ways out:

```console runnable
$ psql -c "select city from east union select city from west order by lower(city)"
ERROR:  invalid UNION/INTERSECT/EXCEPT ORDER BY clause
LINE 1: ...ty from east union select city from west order by lower(city...
                                                             ^
DETAIL:  Only result column names can be used, not expressions or functions.
HINT:  Add the expression/function to every SELECT, or move the UNION into a FROM clause.
```

`LIMIT` attaches the same way — to the statement:

```console runnable
$ psql -c "select city from east union all select city from west limit 2"
 city  
-------
 cairo
 tunis
(2 rows)
```

To order or limit *one* branch, parenthesise it. Without the parentheses it is a syntax error,
because the parser has no way to tell where the branch ended:

```console runnable
$ psql -c "select city from east order by city union all select city from west"
ERROR:  syntax error at or near "union"
LINE 1: select city from east order by city union all select city fr...
                                            ^
$ psql -c "(select city from east order by city limit 1) union all (select city from west order by city limit 1)"
 city  
-------
 cairo
 accra
(2 rows)
```

One row from each branch, each branch's own first — a shape no single `LIMIT` on the whole statement
can produce.

## What the duplicate removal costs

Two 20000-row tables that overlap in 10000 rows make the cost visible:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS aa CASCADE" -c "DROP TABLE IF EXISTS bb CASCADE" \
  -c "CREATE TABLE aa (n int, tag text)" \
  -c "CREATE TABLE bb (n int, tag text)" \
  -c "INSERT INTO aa SELECT g, 'a' FROM generate_series(1, 20000) g" \
  -c "INSERT INTO bb SELECT g, 'b' FROM generate_series(10001, 30000) g"
$ psql -q -c "VACUUM ANALYZE aa" -c "VACUUM ANALYZE bb"
$ psql -tA -F '|' -c "select (select count(*) from (select n from aa union all select n from bb) s), (select count(*) from (select n from aa union select n from bb) t)"
40000|30000
```

`UNION ALL` is an `Append` and nothing else — it reads both inputs and passes the rows through:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select n from aa union all select n from bb"
Append (actual rows=40000.00 loops=1)
  ->  Seq Scan on aa (actual rows=20000.00 loops=1)
  ->  Seq Scan on bb (actual rows=20000.00 loops=1)
```

`UNION` puts a `HashAggregate` on top of that same `Append`, and the plan reports what the hash
table cost:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select n from aa union select n from bb"
HashAggregate (actual rows=30000.00 loops=1)
  Group Key: aa.n
  Batches: 1  Memory Usage: 1817kB
  ->  Append (actual rows=40000.00 loops=1)
        ->  Seq Scan on aa (actual rows=20000.00 loops=1)
        ->  Seq Scan on bb (actual rows=20000.00 loops=1)
```

1817kB of `work_mem` to remove 10000 duplicate integers, in one batch because the default 4MB had
room. Take the room away and the planner picks a different strategy altogether rather than spilling
the hash:

```console runnable
$ psql -tAq -c "set work_mem = '64kB'; explain (analyze, timing off, summary off, costs off, buffers off) select n from aa union select n from bb"
Unique (actual rows=30000.00 loops=1)
  ->  Merge Append (actual rows=40000.00 loops=1)
        Sort Key: aa.n
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: aa.n
              Sort Method: external merge  Disk: 280kB
              ->  Seq Scan on aa (actual rows=20000.00 loops=1)
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: bb.n
              Sort Method: external merge  Disk: 280kB
              ->  Seq Scan on bb (actual rows=20000.00 loops=1)
```

Two sorts, each spilling 280kB to disk, merged into one stream, with `Unique` dropping the adjacent
equal rows. That is the other way to remove duplicates, and the planner will choose it whenever the
hash looks too big — forcing it by hand shows the same shape with room to sort in memory:

```console runnable
$ psql -tAq -c "set enable_hashagg = off; explain (analyze, timing off, summary off, costs off, buffers off) select n from aa union select n from bb"
Unique (actual rows=30000.00 loops=1)
  ->  Merge Append (actual rows=40000.00 loops=1)
        Sort Key: aa.n
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: aa.n
              Sort Method: quicksort  Memory: 769kB
              ->  Seq Scan on aa (actual rows=20000.00 loops=1)
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: bb.n
              Sort Method: quicksort  Memory: 769kB
              ->  Seq Scan on bb (actual rows=20000.00 loops=1)
```

Either way, `UNION` pays for every row both branches produce. The price does not depend on there
being any duplicates to find — here the two branches cannot overlap at all, and the sort happens
anyway:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select n from aa where n < 100 union select n from bb where n > 29900"
Unique (actual rows=199.00 loops=1)
  ->  Sort (actual rows=199.00 loops=1)
        Sort Key: aa.n
        Sort Method: quicksort  Memory: 25kB
        ->  Append (actual rows=199.00 loops=1)
              ->  Seq Scan on aa (actual rows=99.00 loops=1)
                    Filter: (n < 100)
                    Rows Removed by Filter: 19901
              ->  Seq Scan on bb (actual rows=100.00 loops=1)
                    Filter: (n > 29900)
                    Rows Removed by Filter: 19900
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select n from aa where n < 100 union all select n from bb where n > 29900"
Append (actual rows=199.00 loops=1)
  ->  Seq Scan on aa (actual rows=99.00 loops=1)
        Filter: (n < 100)
        Rows Removed by Filter: 19901
  ->  Seq Scan on bb (actual rows=100.00 loops=1)
        Filter: (n > 29900)
        Rows Removed by Filter: 19900
```

199 rows out either way; one plan sorted them for nothing. Multiply that by a column list wide
enough to be unique on its own and the waste is the whole of it:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select n, tag from aa union select n, tag from bb"
HashAggregate (actual rows=40000.00 loops=1)
  Group Key: aa.n, aa.tag
  Batches: 1  Memory Usage: 2073kB
  ->  Append (actual rows=40000.00 loops=1)
        ->  Seq Scan on aa (actual rows=20000.00 loops=1)
        ->  Seq Scan on bb (actual rows=20000.00 loops=1)
```

40000 rows in and 40000 out, for 2073kB — the `tag` column makes every row distinct, so nothing can
ever be removed. `UNION ALL` is the correct keyword for this query, and the only way to know that is
to look.

For the avoidance of doubt about what `UNION` is: it is `UNION ALL` with a `DISTINCT` on top, and
the planner produces exactly the same node for both spellings.

```console runnable
$ psql -tAq -c "explain (costs off) select distinct n from (select n from aa union all select n from bb) s"
HashAggregate
  Group Key: aa.n
  ->  Append
        ->  Seq Scan on aa
        ->  Seq Scan on bb
```

## The plans that stream

An `Append` has to read all of both inputs, but a `Merge Append` can read them lazily, in order,
stopping when the consumer stops. With an index on each branch's sort key, `ORDER BY` over a
`UNION ALL` becomes a streaming merge rather than a sort:

```console runnable
$ psql -c "CREATE INDEX aa_n_idx ON aa (n)" -c "CREATE INDEX bb_n_idx ON bb (n)"
CREATE INDEX
CREATE INDEX
$ psql -q -c "VACUUM ANALYZE aa" -c "VACUUM ANALYZE bb"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select n from aa union all select n from bb order by n limit 5"
Limit (actual rows=5.00 loops=1)
  ->  Merge Append (actual rows=5.00 loops=1)
        Sort Key: aa.n
        ->  Index Only Scan using aa_n_idx on aa (actual rows=5.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
        ->  Index Only Scan using bb_n_idx on bb (actual rows=1.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
```

Five rows read from `aa`, one from `bb`, and the other 39994 never touched. The `UNION` version of
the same query keeps that shape and adds `Unique` on top, so it streams too:

```console runnable
$ psql -tAq -c "set enable_hashagg = off; explain (analyze, timing off, summary off, costs off, buffers off) select n from aa union select n from bb order by n limit 5"
Limit (actual rows=5.00 loops=1)
  ->  Unique (actual rows=5.00 loops=1)
        ->  Merge Append (actual rows=5.00 loops=1)
              Sort Key: aa.n
              ->  Index Only Scan using aa_n_idx on aa (actual rows=5.00 loops=1)
                    Heap Fetches: 0
                    Index Searches: 1
              ->  Index Only Scan using bb_n_idx on bb (actual rows=1.00 loops=1)
                    Heap Fetches: 0
                    Index Searches: 1
```

A `WHERE` clause applied outside the union is pushed into each branch, so stacking two tables does
not cost you their indexes:

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from (select n, tag from aa union all select n, tag from bb) s where n = 12345"
Aggregate
  ->  Append
        ->  Index Only Scan using aa_n_idx on aa
              Index Cond: (n = 12345)
        ->  Index Only Scan using bb_n_idx on bb
              Index Cond: (n = 12345)
$ psql -tA -F '|' -c "select n, tag from (select n, tag from aa union all select n, tag from bb) s where n = 12345 order by tag"
12345|a
12345|b
```

One last thing worth seeing: `UNION ALL` of two conditions on the *same* table is not the way to use
an index. Postgres already handles alternatives in one scan, and the union version reads the index
twice:

```console runnable
$ psql -tAq -c "explain (costs off) select n from aa where n = 5 union all select n from aa where n = 7"
Append
  ->  Index Only Scan using aa_n_idx on aa
        Index Cond: (n = 5)
  ->  Index Only Scan using aa_n_idx on aa aa_1
        Index Cond: (n = 7)
$ psql -tAq -c "explain (costs off) select n from aa where n = 5 or n = 7"
Index Only Scan using aa_n_idx on aa
  Index Cond: (n = ANY ('{5,7}'::integer[]))
```

## Three branches, and which ones get deduplicated

More than two branches are allowed, and the planner flattens the chain into one `Append`:

```console runnable
$ psql -tAq -c "explain (costs off) select city from east union all select city from west union all select city from east"
Append
  ->  Seq Scan on east
  ->  Seq Scan on west
  ->  Seq Scan on east east_1
```

Mixing the two keywords is where people get caught. `UNION` and `UNION ALL` have the same
precedence and group to the left, so a single `UNION` anywhere in the chain deduplicates everything
to its left as well:

```console runnable
$ psql -tAq -c "select 1 union all select 1 union select 1"
1
$ psql -tAq -c "explain (costs off) select 1 union all select 1 union select 1"
HashAggregate
  Group Key: (1)
  ->  Append
        ->  Result
        ->  Result
        ->  Result
```

Three branches, one row out, one hash over all of them. Parentheses are how you say what you meant:

```console runnable
$ psql -tAq -c "select 1 union all (select 1 union select 1)"
1
1
```

## Branches that are not tables

A branch is any query, which includes a `VALUES` list — the usual way to append a row that is not
in any table — and a set-returning function:

```console runnable
$ psql -c "select city from east union all values ('oslo'),('rabat')"
 city  
-------
 cairo
 tunis
 cairo
 oslo
 rabat
(5 rows)
$ psql -c "select city from east union all select 'row ' || g from generate_series(1,2) g"
 city  
-------
 cairo
 tunis
 cairo
 row 1
 row 2
(5 rows)
```

The last lesson of this module goes into what else a `VALUES` list can be used for. A branch that
returns nothing contributes nothing and is not an error:

```console runnable
$ psql -tA -F '|' -c "select count(*) from (select city from east where false union all select city from west) s"
3
```

## The other two engines

Both of the other engines on this machine have `UNION` and `UNION ALL` with the same meanings:

```console runnable
$ sqlite3 ":memory:" "create table e (c text); insert into e values ('a'),('a'),('b'); select group_concat(c) from (select c from e union all select c from e); select group_concat(c) from (select c from e union select c from e);"
a,a,b,a,a,b
a,b
$ mysql learner -N -B -e "drop table if exists me; create table me (c varchar(4)); insert into me values ('a'),('a'),('b'); select group_concat(c) from (select c from me union all select c from me) s; select group_concat(c) from (select c from me union select c from me) t; drop table me;"
a,a,b,a,a,b
a,b
```

The differences show up in the operators around them, not in these two: `INTERSECT` and `EXCEPT`
are where the engines part company, and [[other-engines]] has that comparison.

```quiz
id: un-all-vs-not
question: "Two tables of three rows each share one identical row. How many rows does UNION ALL return, and how many does UNION return?"
options:
  - text: "6 and 5"
    correct: true
  - text: "6 and 6"
  - text: "5 and 5"
  - text: "6 and 3"
explain: "UNION ALL concatenates: 3 + 3. UNION removes duplicate rows, and the shared row collapses into one — but only if the rest of each branch is distinct too, since UNION also removes duplicates that live inside a single branch."
```

```quiz
id: un-order-of-rows
question: "A UNION returns its rows in an order you did not ask for. What can you rely on?"
options:
  - text: "Nothing — a set operation makes no promise about order, and the duplicate removal decides it"
    correct: true
  - text: "The rows come back sorted, since removing duplicates requires a sort"
  - text: "The first branch's rows come first, then the second branch's"
  - text: "The order the rows were inserted in"
explain: "Removing duplicates may be a hash or a sort, and which one the planner picks depends on work_mem and the row count. Write ORDER BY if the order matters."
```

```quiz
id: un-column-names
question: "`select city as town, pop from east union all select city, pop from west order by city` fails. Why?"
options:
  - text: "The output column is named town, because output names come from the first branch"
    correct: true
  - text: "ORDER BY is not allowed on a UNION ALL"
  - text: "The second branch has to repeat the alias"
  - text: "ORDER BY has to use an ordinal on a set operation"
explain: "The error even says there is a column named city in table *SELECT* 2 that cannot be referenced here. Order by town, or by the ordinal 1."
```

```quiz
id: un-json-equality
question: "Why does `select '{}'::json union select '{}'::json` fail while the UNION ALL version works?"
options:
  - text: "UNION has to compare rows to remove duplicates, and type json has no equality operator"
    correct: true
  - text: "json may not appear in a set operation at all"
  - text: "The two documents are spelled identically, which UNION rejects as ambiguous"
  - text: "json needs an explicit cast in every branch"
explain: "Use jsonb, which has equality, or UNION ALL if there is nothing to deduplicate. The same limitation applies to any type without an equality operator."
```

```quiz
id: un-limit-attaches
question: "Where does the LIMIT in `select a from x union all select a from y limit 2` apply?"
options:
  - text: "To the whole statement — two rows out of the combined result"
    correct: true
  - text: "To the second branch only"
  - text: "To each branch, giving up to four rows"
  - text: "It is a syntax error without parentheses"
explain: "ORDER BY and LIMIT after the last branch belong to the statement. To limit one branch, parenthesise it: (select ... limit 1) union all (select ... limit 1)."
```

```quiz
id: un-dedup-cost
question: "In the plan of a UNION over two 20000-row tables, what reports the cost of the duplicate removal?"
options:
  - text: "The HashAggregate above the Append, with Batches and Memory Usage — or a Sort plus Unique when the hash would not fit"
    correct: true
  - text: "The Append node, which counts the rows it discarded"
  - text: "Rows Removed by Filter on each Seq Scan"
  - text: "Nothing in the plan shows it; only timing does"
explain: "The measured run showed Memory Usage: 1817kB in one batch, and with work_mem set to 64kB the planner switched to two external-merge sorts of 280kB each under a Merge Append and a Unique."
```

```quiz
id: un-mixed-chain
question: "How is `select 1 union all select 1 union select 1` grouped?"
options:
  - text: "Left to right, so the final UNION deduplicates all three branches and one row comes back"
    correct: true
  - text: "The UNION ALL wins, so three rows come back"
  - text: "Right to left, so two rows come back"
  - text: "It is ambiguous and Postgres rejects it"
explain: "UNION and UNION ALL share a precedence and associate left. The plan is one HashAggregate over an Append of three branches. Parenthesise to get the other grouping."
```

```mistakes
- mistake: "Writing UNION out of habit when the branches cannot overlap"
  fix: "You pay a hash or a sort over every row of both branches for nothing. UNION ALL is the default to reach for; type UNION when you actually want duplicates removed."
- mistake: "Assuming UNION returns sorted rows because duplicates were removed"
  fix: "The order is a side effect of the hash or sort the planner chose. Add ORDER BY."
- mistake: "Ordering a set operation by a column name from the second branch, or by an expression"
  fix: "Only output column names and ordinals work, and the names come from the first branch. For an expression, wrap the whole statement in a subquery and order outside it, as the HINT says."
- mistake: "Putting ORDER BY or LIMIT on one branch without parentheses"
  fix: "A bare ORDER BY before UNION is a syntax error, and a bare LIMIT after the last branch silently applies to the whole statement. Parenthesise the branch you meant."
- mistake: "Mixing UNION and UNION ALL in one chain and expecting the ALL to protect its branch"
  fix: "The chain groups to the left, so one UNION anywhere deduplicates everything before it. Use parentheses."
- mistake: "Expecting UNION to keep both of two NULLs"
  fix: "For duplicate removal two nulls count as the same row, even though NULL = NULL is unknown. UNION ALL keeps both."
- mistake: "Using UNION ALL of two conditions on one table to make an index work"
  fix: "A single scan already handles alternatives as n = ANY (...). The union version scans the index twice for the same rows."
```

## Practice

```task
id: un-stack-two-lists
title: "Stack two lists, with and without the duplicates"
goal: |
  In `/home/learner/lab/subqueries/un`, the setup has created `north (city, pop)` and
  `south (city, pop)`. They share one identical row, and `north` holds one duplicate of its own.

  1. Write `all.txt`: `city|pop` for every row of both tables stacked without removing anything,
     ordered by city then pop.
  2. Write `dedup.txt`: the same stack with duplicate rows removed, ordered by city.
  3. Write `counts.txt`: one line, `all|dedup` — the number of rows each of the two shapes returns.
  4. Write `name.txt`: one line, the name of the first output column of a stack whose first branch
     aliases `city` to `town` and whose second branch does not. Read it from
     `information_schema.columns` after creating a view over that statement.
folder: /home/learner/lab/subqueries/un
setup: |
  mkdir -p /home/learner/lab/subqueries/un
  rm -f /home/learner/lab/subqueries/un/*.txt
  psql -q -c "DROP VIEW IF EXISTS stacked" -c "DROP TABLE IF EXISTS north CASCADE" -c "DROP TABLE IF EXISTS south CASCADE" \
    -c "CREATE TABLE north (city text, pop int)" \
    -c "CREATE TABLE south (city text, pop int)" \
    -c "INSERT INTO north VALUES ('oslo',7),('riga',6),('oslo',7)" \
    -c "INSERT INTO south VALUES ('lima',11),('oslo',7),('quito',3)"
hints:
  - "UNION ALL concatenates; UNION removes duplicate rows, including duplicates inside one branch."
  - "A set operation's ORDER BY goes after the last branch and uses output column names or ordinals."
  - "CREATE VIEW stacked AS <statement>, then query information_schema.columns for its column names."
checks:
  - name: "Everything, stacked"
    run: cat /home/learner/lab/subqueries/un/all.txt
    expect: |
      lima|11
      oslo|7
      oslo|7
      oslo|7
      quito|3
      riga|6
  - name: "The same stack, deduplicated"
    run: cat /home/learner/lab/subqueries/un/dedup.txt
    expect: |
      lima|11
      oslo|7
      quito|3
      riga|6
  - name: "The two counts"
    run: cat /home/learner/lab/subqueries/un/counts.txt
    expect: "6|4"
  - name: "The first branch names the column"
    run: cat /home/learner/lab/subqueries/un/name.txt
    expect: "town"
solution: |
  cd /home/learner/lab/subqueries/un
  psql -tA -F '|' -c "select city, pop from north union all select city, pop from south order by city, pop" > all.txt
  psql -tA -F '|' -c "select city, pop from north union select city, pop from south order by city" > dedup.txt
  psql -tA -F '|' -c "select (select count(*) from (select city, pop from north union all select city, pop from south) s), (select count(*) from (select city, pop from north union select city, pop from south) t)" > counts.txt
  psql -q -c "CREATE VIEW stacked AS select city as town, pop from north union all select city, pop from south"
  psql -tAc "select column_name from information_schema.columns where table_name = 'stacked' order by ordinal_position limit 1" > name.txt
  cat all.txt dedup.txt counts.txt name.txt
```

```task
id: un-the-rules
title: "Four refusals"
goal: |
  In `/home/learner/lab/subqueries/unrules`, the setup has created `north (city, pop)` and
  `south (city, pop)`. Each step below counts the lines of one error message, so psql's stderr has
  to be redirected into the pipe.

  1. Write `cols.txt`: the number of lines mentioning `same number of columns` in the error from
     stacking one column onto two.
  2. Write `types.txt`: the number of lines mentioning `cannot be matched` in the error from
     stacking `city` onto `pop`.
  3. Write `expr.txt`: the number of lines mentioning `Only result column names` in the error from
     ordering a stack by `lower(city)`.
  4. Write `inner.txt`: one line holding the alphabetically first row of each table as `city|pop`,
     taken by ordering and limiting each branch separately and joining the two result lines with a
     space, north first.
folder: /home/learner/lab/subqueries/unrules
setup: |
  mkdir -p /home/learner/lab/subqueries/unrules
  rm -f /home/learner/lab/subqueries/unrules/*.txt
  psql -q -c "DROP TABLE IF EXISTS north CASCADE" -c "DROP TABLE IF EXISTS south CASCADE" \
    -c "CREATE TABLE north (city text, pop int)" \
    -c "CREATE TABLE south (city text, pop int)" \
    -c "INSERT INTO north VALUES ('oslo',7),('riga',6),('oslo',7)" \
    -c "INSERT INTO south VALUES ('lima',11),('oslo',7),('quito',3)"
hints:
  - "psql writes errors to stderr; 2>&1 before the pipe puts them where grep can see them."
  - "The ORDER BY error's DETAIL line is the one that mentions result column names."
  - "A branch of its own needs parentheses before it can carry ORDER BY and LIMIT."
checks:
  - name: "The column counts must match"
    run: cat /home/learner/lab/subqueries/unrules/cols.txt
    expect: "1"
  - name: "The types must match"
    run: cat /home/learner/lab/subqueries/unrules/types.txt
    expect: "1"
  - name: "Only output column names may be ordered by"
    run: cat /home/learner/lab/subqueries/unrules/expr.txt
    expect: "1"
  - name: "One row from each branch"
    run: cat /home/learner/lab/subqueries/unrules/inner.txt
    expect: "oslo|7 lima|11"
solution: |
  cd /home/learner/lab/subqueries/unrules
  psql -c "select city from north union all select city, pop from south" 2>&1 | grep -c 'same number of columns' > cols.txt
  psql -c "select city from north union all select pop from south" 2>&1 | grep -c 'cannot be matched' > types.txt
  psql -c "select city from north union select city from south order by lower(city)" 2>&1 | grep -c 'Only result column names' > expr.txt
  psql -tA -F '|' -c "(select city, pop from north order by city limit 1) union all (select city, pop from south order by city limit 1)" | paste -sd' ' - > inner.txt
  cat cols.txt types.txt expr.txt inner.txt
```

```task
id: un-what-dedup-costs
title: "Price the duplicate removal"
goal: |
  In `/home/learner/lab/subqueries/uncost`, the setup has created `pa (n int, tag text)` with
  `n` from 1 to 20000 and `pb (n int, tag text)` with `n` from 10001 to 30000, both analyzed, with
  an index on each table's `n`.

  1. Write `counts.txt`: one line, `all|dedup` — the row counts of `select n` stacked both ways.
  2. Write `top.txt`: two lines, the top plan node of the UNION ALL version and then of the UNION
     version, from `explain (costs off)`.
  3. Write `nodedup.txt`: two lines — the number of duplicate-removing nodes (`HashAggregate`,
     `Unique` or `Sort`) in the plan of a UNION of two branches that cannot overlap
     (`n < 100` against `n > 29900`), and then the same number for the UNION ALL of those branches.
  4. Write `stream.txt`: one line, the number of `Merge Append` nodes in the plan of
     `select n from pa union all select n from pb order by n limit 5`.
folder: /home/learner/lab/subqueries/uncost
setup: |
  mkdir -p /home/learner/lab/subqueries/uncost
  rm -f /home/learner/lab/subqueries/uncost/*.txt
  psql -q -c "DROP TABLE IF EXISTS pa CASCADE" -c "DROP TABLE IF EXISTS pb CASCADE" \
    -c "CREATE TABLE pa (n int, tag text)" \
    -c "CREATE TABLE pb (n int, tag text)" \
    -c "INSERT INTO pa SELECT g, 'a' FROM generate_series(1, 20000) g" \
    -c "INSERT INTO pb SELECT g, 'b' FROM generate_series(10001, 30000) g" \
    -c "CREATE INDEX pa_n_idx ON pa (n)" \
    -c "CREATE INDEX pb_n_idx ON pb (n)"
  psql -q -c "VACUUM ANALYZE pa" -c "VACUUM ANALYZE pb"
hints:
  - "explain (costs off) with -tAq prints the plan as plain lines, and head -1 takes the top node."
  - "grep -c -E counts matching lines; the dedup nodes are HashAggregate, Unique and Sort."
  - "A Merge Append reads sorted inputs lazily, which is what makes ORDER BY ... LIMIT cheap."
checks:
  - name: "The two row counts"
    run: cat /home/learner/lab/subqueries/uncost/counts.txt
    expect: |
      40000|30000
  - name: "The top node of each plan"
    run: cat /home/learner/lab/subqueries/uncost/top.txt
    expect: |
      Append
      HashAggregate
  - name: "The dedup still happens with nothing to remove"
    run: cat /home/learner/lab/subqueries/uncost/nodedup.txt
    match: "^[1-9][0-9]*\n0$"
  - name: "The ordered stack streams"
    run: cat /home/learner/lab/subqueries/uncost/stream.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/uncost
  psql -tA -F '|' -c "select (select count(*) from (select n from pa union all select n from pb) s), (select count(*) from (select n from pa union select n from pb) t)" > counts.txt
  psql -tAq -c "explain (costs off) select n from pa union all select n from pb" | head -1 > top.txt
  psql -tAq -c "explain (costs off) select n from pa union select n from pb" | head -1 >> top.txt
  psql -tAq -c "explain (costs off) select n from pa where n < 100 union select n from pb where n > 29900" | grep -c -E 'HashAggregate|Unique|Sort' > nodedup.txt
  psql -tAq -c "explain (costs off) select n from pa where n < 100 union all select n from pb where n > 29900" | grep -c -E 'HashAggregate|Unique|Sort' >> nodedup.txt
  psql -tAq -c "explain (costs off) select n from pa union all select n from pb order by n limit 5" | grep -c 'Merge Append' > stream.txt
  cat counts.txt top.txt nodedup.txt stream.txt
```
