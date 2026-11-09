---
id: volatility-and-parallel-safety
title: Volatility and parallel safety
summary: Mark a function immutable, stable or volatile, mark it parallel safe, restricted or unsafe, and watch a wrong mark fold a plan, break an index and silence a worker.
minutes: 50
objectives:
  - Read provolatile and proparallel out of the catalogue and say what each value promises
  - Show that the server enforces neither promise and that a wrong mark is accepted in silence
  - Count how many times a function in a select list and in a where clause actually runs
  - Build an expression index on a function that lies about immutability and read the stale answer out of it
  - Explain why a user function is parallel unsafe by default and what the three parallel marks do to a plan
---

Every function in a Postgres database carries two labels that have nothing to
do with what it computes. One says how much the planner is allowed to assume
about repeating a call, and the other says whether the function may run inside
a parallel worker. Neither is checked. Both are promises the author makes, and
the server believes the author completely.

That is the whole lesson. The marks are cheap to write, they change plans
dramatically, and when one of them is wrong the server does not complain, it
simply gives you a different answer than the one you asked for. By the end you
will have built an index that answers a question with a number that was true
last week, and the server will have told you nothing about it.

The lab is the course database with a configuration table of one row and a
table of two hundred thousand rows, with every function body kept in a file
under the home directory so it can be read before it is created, beside the
course MySQL and a SQLite file for the two comparisons.

```console runnable
$ cd /home/learner/lab/vp
```

## The two attributes every function has

Before writing anything, read what the server already has. Volatility is a
single character in the function catalogue the module on [[the-catalogs]]
takes apart, and the tally of the three values is the first useful reading in
the lesson.

```console runnable
$ psql -c "select provolatile, count(*) from pg_proc group by 1 order by 1"
 provolatile | count 
-------------+-------
 i           |  2465
 s           |   665
 v           |   283
(3 rows)
```

Two thousand four hundred and sixty five functions are immutable, six hundred
and sixty five are stable and two hundred and eighty three are volatile. The
letters are the whole alphabet of the column. An immutable function returns the
same answer for the same arguments for ever and cannot look at the database. A
stable one returns the same answer for the same arguments within a single
statement, which allows it to read tables. A volatile one promises nothing at
all, which is also what a function that writes has to be.

The parallel attribute is a second character with its own three values.

```console runnable
$ psql -c "select proparallel, count(*) from pg_proc group by 1 order by 1"
 proparallel | count 
-------------+-------
 r           |   202
 s           |  3117
 u           |    94
(3 rows)
```

Three thousand one hundred and seventeen of them are parallel safe, two hundred
and two are parallel restricted and ninety four are parallel unsafe. Safe means
the function may run in a worker process. Restricted means it may run in the
query but only in the leader. Unsafe means a query containing it gets no
parallel plan at all.

The two attributes are independent, so the interesting reading is the
combination.

```console runnable
$ psql -c "select provolatile, proparallel, count(*) from pg_proc group by 1, 2 order by 1, 2"
 provolatile | proparallel | count 
-------------+-------------+-------
 i           | s           |  2465
 s           | r           |   134
 s           | s           |   524
 s           | u           |     7
 v           | r           |    68
 v           | s           |   128
 v           | u           |    87
(7 rows)
```

Seven of the nine possible pairs exist, and the shape tells you something about
how the two ideas relate. Every immutable function in the system is parallel
safe, which stands to reason, because a function that cannot read anything
cannot depend on where it runs. The volatile and unsafe corner holds eighty
seven functions, and that is where the sequence functions and the ones that
write live. The seven stable and unsafe ones are the surprise, and they are
mostly functions that touch session state a worker does not have.

A few functions by name make the abstraction concrete.

```console runnable
$ psql -c "select proname, count(*) as overloads, provolatile, proparallel from pg_proc where proname in ('abs', 'lower', 'to_char', 'age', 'now', 'statement_timestamp', 'clock_timestamp', 'timeofday', 'random', 'setseed', 'gen_random_uuid', 'nextval', 'currval') group by 1, 3, 4 order by 1, 3"
       proname       | overloads | provolatile | proparallel 
---------------------+-----------+-------------+-------------
 abs                 |         6 | i           | s
 age                 |         2 | i           | s
 age                 |         1 | s           | r
 age                 |         2 | s           | s
 clock_timestamp     |         1 | v           | s
 currval             |         1 | v           | u
 gen_random_uuid     |         1 | v           | s
 lower               |         3 | i           | s
 nextval             |         1 | v           | u
 now                 |         1 | s           | s
 random              |         4 | v           | r
 setseed             |         1 | v           | r
 statement_timestamp |         1 | s           | s
 timeofday           |         1 | v           | s
 to_char             |         8 | s           | s
(15 rows)
```

Read that table as a list of claims. The absolute value function and the
lower-casing one are immutable, because two plus two is four in every session.
The clock function is volatile because it moves while a statement runs, while
the statement timestamp and the now function are stable, because they are
frozen for the statement, which is exactly what stable means. The random
functions are volatile and also parallel restricted, because the seed is per
session and a worker would not share it. The sequence functions are volatile
and parallel unsafe, because a sequence is a write. The date formatting
function is stable rather than immutable, and the reason is the one most people
get wrong, which is that it reads the session locale and the time zone that the
module on [[localization]] is about, so the same arguments give different
answers in two sessions.

## What a function gets when you say nothing

Now write a function and say nothing about either attribute.

```console runnable
$ cat a1.sql
create function v_plain(q int) returns int language plpgsql as $$
begin
  return q * 2;
end;
$$;
```

```console runnable
$ psql -f a1.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select proname, provolatile, proparallel, procost, prorows from pg_proc where proname = 'v_plain'"
 proname | provolatile | proparallel | procost | prorows 
---------+-------------+-------------+---------+---------
 v_plain | v           | u           |     100 |       0
(1 row)
```

The function is volatile and parallel unsafe, with a cost of a hundred and a
row estimate of zero, which is what the row count means for a function that
does not return a set. Both marks are the most pessimistic value available.
That is the right default, because the server has no way of knowing what the
body does, and it is also the reason a brand new function quietly turns off
every optimisation in this lesson.

The printed definition shows the other half of the same fact.

```console runnable
$ psql -tAc "select pg_get_functiondef(oid) from pg_proc where proname = 'v_plain'"
CREATE OR REPLACE FUNCTION public.v_plain(q integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  return q * 2;
end;
$function$
```

There is no volatility line and no parallel line in the printed definition,
because the command prints only what differs from the default. A definition
with no such line is a volatile, parallel unsafe function, and if you are
reading somebody else's dump that silence is the thing to notice.

## The three volatility marks

Write the same body three times with the three marks.

```console runnable
$ cat a2.sql
create function v_imm(q int) returns int language plpgsql immutable as $$
begin
  return q * 2;
end;
$$;

create function v_sta(q int) returns int language plpgsql stable as $$
begin
  return q * 2;
end;
$$;

create function v_vol(q int) returns int language plpgsql volatile as $$
begin
  return q * 2;
end;
$$;
```

```console runnable
$ psql -f a2.sql
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -c "select proname, provolatile, proparallel from pg_proc where proname in ('v_imm', 'v_sta', 'v_vol') order by 1"
 proname | provolatile | proparallel 
---------+-------------+-------------
 v_imm   | i           | u
 v_sta   | s           | u
 v_vol   | v           | u
(3 rows)
```

The three functions compute exactly the same thing and differ only in the
character the catalogue holds. The printed definition of the immutable one now
carries its mark.

```console runnable
$ psql -tAc "select pg_get_functiondef(oid) from pg_proc where proname = 'v_imm'"
CREATE OR REPLACE FUNCTION public.v_imm(q integer)
 RETURNS integer
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
begin
  return q * 2;
end;
$function$
```

Now ask the planner what it does with each of them, with a constant argument,
which is the case where the difference shows.

```console runnable
$ psql -q -tA -c "explain (costs off, verbose) select v_imm(2)"
Result
  Output: 4
```

```console runnable
$ psql -q -tA -c "explain (costs off, verbose) select v_sta(2)"
Result
  Output: v_sta(2)
```

```console runnable
$ psql -q -tA -c "explain (costs off, verbose) select v_vol(2)"
Result
  Output: v_vol(2)
```

The immutable call is gone. The planner the module on
[[explain-and-the-planner]] describes evaluated it while planning and left
the number four in the plan, so the function will not run when the query runs.
The stable and volatile calls are still there as calls, and they will run at
execution time. This is the first thing the mark buys, and it is worth being
precise about what triggers it, which is an immutable function all of whose
arguments are constants. Give the same function a column and there is nothing
to fold.

The exception is the one the first lesson of this module measured from the
other side.

```console runnable
$ cat a8.sql
create function v_sqlimm(q int) returns int language sql immutable as $$
  select q * 2
$$;
```

```console runnable
$ psql -f a8.sql
CREATE FUNCTION
```

```console runnable
$ psql -q -tA -c "explain (costs off, verbose) select v_sqlimm(2)"
Result
  Output: 4
```

That function is written in plain SQL rather than the procedural language, so
it was inlined into the query before anything else happened, and the planner
then folded the inlined arithmetic. The lesson about [[extending-sql]] and the
first lesson of this module both turn on that difference. For the rest of this
lesson every function is written in the procedural language, so that the mark
is the only thing doing any work.

## How many times it actually runs

A mark that changes a plan is interesting. A mark that changes how many times
your code runs is the one that shows up in the sort of profile the module on
[[query-tuning]] builds. Write two functions that
announce every call.

```console runnable
$ cat a3.sql
create function v_sta_noisy() returns int language plpgsql stable as $$
begin
  raise notice 'the stable function ran';
  return 7;
end;
$$;

create function v_vol_noisy() returns int language plpgsql volatile as $$
begin
  raise notice 'the volatile function ran';
  return 7;
end;
$$;
```

```console runnable
$ psql -f a3.sql
CREATE FUNCTION
CREATE FUNCTION
```

In a select list, over three rows, the stable one runs once per row.

```console runnable
$ psql -c "select v_sta_noisy() from v_t1 where id <= 3" 2>/dev/null
 v_sta_noisy 
-------------
           7
           7
           7
(3 rows)
```

```console runnable
$ psql -c "select v_sta_noisy() from v_t1 where id <= 3" 2>&1 > /dev/null | grep -c NOTICE
3
```

So does the volatile one.

```console runnable
$ psql -c "select v_vol_noisy() from v_t1 where id <= 3" 2>&1 > /dev/null | grep -c NOTICE
3
```

And a limit cuts the calls, because the function runs as rows are produced and
the limit stops asking for rows.

```console runnable
$ psql -c "select v_vol_noisy() from v_t1 limit 3" 2>&1 > /dev/null | grep -c NOTICE
3
```

Three notices each, which is the first thing to get straight, because people
expect stable to mean once. Stable means the answer would be the same if it
were asked again within the statement. It does not mean the server remembers
the answer. There is no cache.

Where the difference does show is a where clause, because a comparison against
something the planner can treat as fixed is a thing an index can be used for.

```console runnable
$ psql -q -tA -c "explain (costs off) select count(*) from v_t1 where id = v_sta_noisy()" 2>/dev/null
Aggregate
  ->  Index Only Scan using v_t1_pkey on v_t1
        Index Cond: (id = v_sta_noisy())
```

```console runnable
$ psql -q -tA -c "explain (costs off) select count(*) from v_t1 where id = v_sta_noisy()" 2>&1 > /dev/null | grep -c NOTICE
1
```

The stable function became an index condition, and look at the second reading,
because the plan alone produced one notice. The planner called the function
while planning, to work out how selective the comparison would be. Running the
query for real calls it again.

```console runnable
$ psql -c "select count(*) from v_t1 where id = v_sta_noisy()" 2>&1 > /dev/null | grep -c NOTICE
2
```

Two calls for the whole statement over two hundred thousand rows, one of them
made by the planner. Now the volatile twin.

```console runnable
$ psql -q -tA -c "explain (costs off) select count(*) from v_t1 where id = v_vol_noisy()" 2>&1 | grep -v NOTICE
Aggregate
  ->  Seq Scan on v_t1
        Filter: (id = v_vol_noisy())
```

```console runnable
$ psql -c "select count(*) from v_t1 where id = v_vol_noisy()" 2>&1 > /dev/null | grep -c NOTICE
200000
```

A sequential scan with the comparison as a filter, and two hundred thousand
calls, one per row. The function cannot be hoisted out of the loop, because
nothing says its answer would be the same twice, so the server has to ask it
again for every row. That is a two hundred thousand to two ratio bought by one
word in a declaration.

## The lie the server believes

Nothing above proves the server checks anything, and it does not. Write an
immutable function whose body is a sequence call, which is the least immutable
thing in the database.

```console runnable
$ cat a5.sql
create function v_imseq() returns int language plpgsql immutable as $$
begin
  return nextval('v_s')::int;
end;
$$;

create function v_vlseq() returns int language plpgsql volatile as $$
begin
  return nextval('v_s')::int;
end;
$$;
```

```console runnable
$ psql -f a5.sql
CREATE FUNCTION
CREATE FUNCTION
```

The creation is accepted without a word. Now set the sequence to one and call
the immutable one three times in a single query.

```console runnable
$ psql -c "select setval('v_s', 1, false)" > /dev/null
```

```console runnable
$ psql -tAc "select v_imseq() from generate_series(1, 3)"
1
1
1
```

One, one, one. The planner folded the call once, at plan time, and handed the
same number to all three rows. The sequence shows exactly one value consumed.

```console runnable
$ psql -tAc "select last_value, is_called from v_s"
1|t
```

The volatile twin, from the same sequence, does what a sequence is for.

```console runnable
$ psql -c "select setval('v_s', 1, false)" > /dev/null
```

```console runnable
$ psql -tAc "select v_vlseq() from generate_series(1, 3)"
1
2
3
```

One, two, three. The same body, the same sequence, a different answer, and the
only difference between the two functions is a word nobody validated.

The plan makes the mechanism visible, and it is worth seeing because it means
asking for a plan is not a read-only operation.

```console runnable
$ psql -c "select setval('v_s', 1, false)" > /dev/null
```

```console runnable
$ psql -q -tA -c "explain (costs off, verbose) select v_imseq() from generate_series(1, 3)"
Function Scan on pg_catalog.generate_series
  Output: 1
  Function Call: generate_series(1, 3)
```

```console runnable
$ psql -tAc "select last_value, is_called from v_s"
1|t
```

The plan holds the number one rather than the call, and the sequence was
advanced by the act of planning. Asking the server to explain a query with an
immutable function in it ran that function. The volatile one behaves the way
you would hope.

```console runnable
$ psql -c "select setval('v_s', 1, false)" > /dev/null
```

```console runnable
$ psql -q -tA -c "explain (costs off, verbose) select v_vlseq() from generate_series(1, 3)"
Function Scan on pg_catalog.generate_series
  Output: v_vlseq()
  Function Call: generate_series(1, 3)
```

```console runnable
$ psql -tAc "select last_value, is_called from v_s"
1|f
```

The call is still a call in the plan, and the sequence was not touched, which
the is-called flag reports as false. Keep that pair in mind the next time you
explain a query in production and something changes.

## Where immutability is required

There are three places where the server does insist on the mark, and they are
the three places where the answer is written down rather than computed. The
first is an index on an expression, which the module on [[indexes]] introduces.

```console runnable
$ psql -c "create index v_t1_x on v_t1 (v_sta(qty))" 2>&1; echo "exit $?"
ERROR:  functions in index expression must be marked IMMUTABLE
exit 1
```

```console runnable
$ psql -c "create index v_t1_x on v_t1 (v_imm(qty))" 2>&1; echo "exit $?"
CREATE INDEX
exit 0
```

```console runnable
$ psql -c "drop index v_t1_x"
DROP INDEX
```

The stable function is refused in as many words, and the immutable one is
accepted. The second place is an index predicate, which is the where clause of
a partial index.

```console runnable
$ psql -c "create index v_t1_p on v_t1 (qty) where v_sta(qty) > 5" 2>&1; echo "exit $?"
ERROR:  functions in index predicate must be marked IMMUTABLE
exit 1
```

```console runnable
$ psql -c "create index v_t1_p on v_t1 (qty) where v_imm(qty) > 5" 2>&1; echo "exit $?"
CREATE INDEX
exit 0
```

```console runnable
$ psql -c "drop index v_t1_p"
DROP INDEX
```

The same rule with a different message naming the predicate. The third is a
generated column.

```console runnable
$ psql -c "create table v_g1 (a int, b int generated always as (v_sta(a)) stored)" 2>&1; echo "exit $?"
ERROR:  generation expression is not immutable
exit 1
```

```console runnable
$ psql -c "create table v_g2 (a int, b int generated always as (v_imm(a)) stored)" 2>&1; echo "exit $?"
CREATE TABLE
exit 0
```

The refusal here does not even name a function, it just says the generation
expression is not immutable, because the column's value will be stored on disk
and there is nothing to recompute it from.

Now the two places where you might expect the same insistence and do not get
it.

```console runnable
$ psql -c "create table v_c1 (a int check (a < v_vol(a)))" 2>&1; echo "exit $?"
CREATE TABLE
exit 0
```

```console runnable
$ psql -c "create table v_d1 (a int default v_vol(1))" 2>&1; echo "exit $?"
CREATE TABLE
exit 0
```

```console runnable
$ psql -c "drop table v_g2, v_c1, v_d1"
DROP TABLE
```

A check constraint and a column default both accept a volatile function with
no complaint at all. For the default that is obviously right, because a default
is evaluated once per inserted row and a random number or a sequence value is
the usual thing to want there. For the check constraint it is a real hole, and
the reason is worth stating plainly, which is that a check constraint is
evaluated when a row is written and never again, so a volatile constraint lets
a row in today that the same constraint would reject tomorrow, and nothing will
ever re-examine it. The lesson on [[constraints]] is where that bites.

## The wrong mark, and the index that remembers it

Here is the failure the whole lesson exists for. Write a function that is
marked immutable and reads a table, which the server accepts.

```console runnable
$ cat a4.sql
create function v_scaled(q int) returns int language sql immutable as $$
  select q * (select factor from public.v_cfg where k = 'rate')
$$;
```

```console runnable
$ psql -f a4.sql
CREATE FUNCTION
```

Build an index on it.

```console runnable
$ psql -c "create index v_t1_s on v_t1 (v_scaled(qty))"
CREATE INDEX
```

The index is accepted, which it would not have been if the function had been
honest about reading a table, because a stable function is refused in an index
expression. Confirm the index is used and that the answer is right.

```console runnable
$ psql -q -tA -c "explain (costs off) select count(*) from v_t1 where v_scaled(qty) = 20"
Aggregate
  ->  Bitmap Heap Scan on v_t1
        Recheck Cond: (v_scaled(qty) = 20)
        ->  Bitmap Index Scan on v_t1_s
              Index Cond: (v_scaled(qty) = 20)
```

```console runnable
$ psql -tAc "select count(*) from v_t1 where v_scaled(qty) = 20"
2000
```

Two thousand rows. Now change the configuration row the function reads, which
is a perfectly ordinary update of a perfectly ordinary table.

```console runnable
$ psql -c "update v_cfg set factor = 3 where k = 'rate'"
UPDATE 1
```

The index has not been touched, because nothing in the server connects a row in
one table to an index on another. Ask the question again with the index.

```console runnable
$ psql -q -tA -c "set enable_seqscan = off; select count(*) from v_t1 where v_scaled(qty) = 20"
2000
```

```console runnable
$ psql -q -tA -c "set enable_indexscan = off; set enable_bitmapscan = off; set enable_indexonlyscan = off; select count(*) from v_t1 where v_scaled(qty) = 20"
0
```

Two thousand with the index and zero without it. The same query, the same
transaction, two different answers, chosen by a planner setting. The zero is
the right answer, and the arithmetic says so.

```console runnable
$ psql -tAc "select count(*) from v_t1 where qty * 3 = 20"
0
```

Nothing is logged, nothing is marked invalid, and none of the statistics views
the module on [[monitoring]] collects will tell you. The only cure is to rebuild the index, which recomputes every entry from
the function as it behaves now.

```console runnable
$ psql -c "reindex index v_t1_s"
REINDEX
```

```console runnable
$ psql -q -tA -c "set enable_seqscan = off; select count(*) from v_t1 where v_scaled(qty) = 20"
0
```

Zero from the index as well. Put the configuration back and drop the index.

```console runnable
$ psql -c "update v_cfg set factor = 2 where k = 'rate'"
UPDATE 1
```

```console runnable
$ psql -c "drop index v_t1_s"
DROP INDEX
```

The thing to take from this is not that the function was badly written, because
it was not, it was the obvious way to write that function. It is that the word
immutable has a technical meaning and the server trusted it. Any function that
reads a table, reads a setting, or depends on the locale or the time zone is
stable at best, and the day somebody indexes it is the day the index starts
drifting away from the data.

## Changing the mark under an index

One more turn of the same screw. Build an index on an honest immutable
function.

```console runnable
$ psql -c "create index v_t1_i on v_t1 (v_imm(qty))"
CREATE INDEX
```

Then change your mind about the function.

```console runnable
$ psql -c "alter function v_imm(int) volatile"
ALTER FUNCTION
```

```console runnable
$ psql -tAc "select provolatile from pg_proc where proname = 'v_imm'"
v
```

The alter succeeded, the function is now volatile, and the index on it is still
sitting there. Ask the planner.

```console runnable
$ psql -q -tA -c "explain (costs off) select count(*) from v_t1 where v_imm(qty) = 20"
Aggregate
  ->  Bitmap Heap Scan on v_t1
        Recheck Cond: (v_imm(qty) = 20)
        ->  Bitmap Index Scan on v_t1_i
              Index Cond: (v_imm(qty) = 20)
```

```console runnable
$ psql -tAc "select indexdef from pg_indexes where indexname = 'v_t1_i'"
CREATE INDEX v_t1_i ON public.v_t1 USING btree (v_imm(qty))
```

The index is still used, and the index definition still names the function. The
planner matched the expression in the query against the expression recorded in
the index and never re-asked whether that expression is still allowed to be
indexed. So the server will not let you build an index on a volatile function
and will quite happily keep using one you created and then made volatile. Put
the mark back and drop the index.

```console runnable
$ psql -c "alter function v_imm(int) immutable"
ALTER FUNCTION
```

```console runnable
$ psql -c "drop index v_t1_i"
DROP INDEX
```

## The second attribute, which is about workers

Parallel safety answers a different question, which is not whether the planner
may repeat a call but whether the call may happen in one of the worker
processes the module on [[parallel-query-and-jit]] is about rather than in the
process your client is talking to. Write the same body three times with the three
marks.

```console runnable
$ cat a6.sql
create function v_psafe(q int) returns int language plpgsql immutable parallel safe as $$
begin
  return q * 2;
end;
$$;

create function v_prest(q int) returns int language plpgsql immutable parallel restricted as $$
begin
  return q * 2;
end;
$$;

create function v_puns(q int) returns int language plpgsql immutable parallel unsafe as $$
begin
  return q * 2;
end;
$$;
```

```console runnable
$ psql -f a6.sql
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -c "select proname, provolatile, proparallel from pg_proc where proname in ('v_psafe', 'v_prest', 'v_puns', 'v_imm') order by 1"
 proname | provolatile | proparallel 
---------+-------------+-------------
 v_imm   | i           | u
 v_prest | i           | r
 v_psafe | i           | s
 v_puns  | i           | u
(4 rows)
```

Four functions, all immutable, with the three parallel marks and the default
sitting beside them. Now ask for a plan over two hundred thousand rows with the
cost of starting workers set to nothing, so that a parallel plan is available
if the function allows one. Start with the default.

```console runnable
$ psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(v_imm(qty)) from v_t1"
Aggregate
  ->  Seq Scan on v_t1
```

No parallel plan. The function is immutable and perfectly computable in a
worker, and the plan is a plain sequential scan, because nobody told the server
the function was safe. This is the single most common reason a query that
should go parallel does not, and it costs one clause in a declaration to fix.

```console runnable
$ psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(v_psafe(qty)) from v_t1"
Finalize Aggregate
  ->  Gather
        Workers Planned: 2
        ->  Partial Aggregate
              ->  Parallel Seq Scan on v_t1
```

The safe one gets the full shape, which is a partial aggregate inside each
worker, a gather that collects their results and a final aggregate that
combines them. The function ran in the workers.

```console runnable
$ psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(v_prest(qty)) from v_t1"
Aggregate
  ->  Gather
        Workers Planned: 2
        ->  Parallel Seq Scan on v_t1
```

The restricted one gets a parallel plan with a difference worth looking at
closely. The workers still scan, but the aggregate is no longer partial and no
longer below the gather. The rows come back to the leader and the function runs
there. That is exactly what restricted means, and it is the mark for a function
that touches something a worker has no access to, such as a temporary table or
a cursor.

```console runnable
$ psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(v_puns(qty)) from v_t1"
Aggregate
  ->  Seq Scan on v_t1
```

The unsafe one gets no parallel plan at all, which is the whole difference
between restricted and unsafe. One moves the work to the leader, the other
removes the parallel plan from consideration.

That difference is easier to see when the function is already above the gather
by construction.

```console runnable
$ psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select v_prest(c) from (select count(*)::int as c from v_t1) x"
Subquery Scan on x
  ->  Finalize Aggregate
        ->  Gather
              Workers Planned: 2
              ->  Partial Aggregate
                    ->  Parallel Seq Scan on v_t1
```

```console runnable
$ psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select v_puns(c) from (select count(*)::int as c from v_t1) x"
Subquery Scan on x
  ->  Aggregate
        ->  Seq Scan on v_t1
```

Both queries put the function in the outer select list, above a subquery that
aggregates the whole table, so the function is already in the leader and
nothing needs to move. The restricted one still gets a full parallel plan. The
unsafe one does not, because unsafe is a judgement about the whole query rather
than about one node of it.

There is a setting that forces a gather wherever one is legal, which is the
quickest way to find out which of your functions are blocking parallelism.

```console runnable
$ psql -q -tA -c "set debug_parallel_query = on; explain (costs off) select max(v_psafe(qty)) from v_t1"
Finalize Aggregate
  ->  Gather
        Workers Planned: 1
        ->  Partial Aggregate
              ->  Parallel Seq Scan on v_t1
```

```console runnable
$ psql -q -tA -c "set debug_parallel_query = on; explain (costs off) select max(v_puns(qty)) from v_t1"
Aggregate
  ->  Seq Scan on v_t1
```

With that setting on the safe function gets a gather with a single worker even
though the planner would never have chosen one on cost, and the unsafe function
still does not, which makes the setting a yes or no test for the mark rather
than for the cost.

## A parallel safe function that writes

The last reading in the Postgres half is what happens when the parallel mark is
wrong rather than merely pessimistic. Make a table to write into and a function
that is marked safe and writes to it.

```console runnable
$ psql -c "create table v_log (id int)"
CREATE TABLE
```

```console runnable
$ cat a7.sql
create function v_writer(q int) returns int language plpgsql parallel safe as $$
begin
  insert into v_log values (q);
  return q * 2;
end;
$$;
```

```console runnable
$ psql -f a7.sql
CREATE FUNCTION
```

Now run it in a query the planner will parallelise.

```console runnable
$ psql -q -c "set parallel_setup_cost = 0; set min_parallel_table_scan_size = 0; select count(*) from v_t1 where v_writer(qty) = 20" 2>&1; echo "exit $?"
ERROR:  cannot execute INSERT during a parallel operation
CONTEXT:  SQL statement "insert into v_log values (q)"
PL/pgSQL function v_writer(integer) line 3 at SQL statement
exit 1
```

```console runnable
$ psql -tAc "select count(*) from v_log"
0
```

The error is clear about what happened, it names the statement inside the body
and the line of the function, and the status is one. No rows were written. This
is the pleasant case, because the server caught the lie instead of believing it.
A parallel worker runs in a transaction it did not start and cannot write, so
the attempt is refused rather than silently dropped. Fix the mark and the same
query works.

```console runnable
$ psql -c "alter function v_writer(int) parallel unsafe"
ALTER FUNCTION
```

```console runnable
$ psql -tAc "select count(*) from v_t1 where id <= 500 and v_writer(qty) = 20"
5
```

```console runnable
$ psql -tAc "select count(*) from v_log"
500
```

Five matching rows and five hundred log rows, because the where clause reached
five hundred rows through the primary key and the function ran for each of
them. Both numbers are the point. The function runs once per row it is asked
about and not once per row it matches, which is the other thing people get
wrong about putting a function in a where clause.

## The same job in MySQL

MySQL has one attribute rather than two, it is a word rather than a letter, and
it carries a second declaration beside it about what the body does with data.

```console runnable
$ cat m1.sql
delimiter $$
create function m_det(q int) returns int deterministic no sql
begin
  return q * 2;
end$$

create function m_nd() returns int not deterministic reads sql data
begin
  return (select count(*) from m_t1);
end$$
delimiter ;
```

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "select routine_name, is_deterministic, sql_data_access, security_type from information_schema.routines where routine_schema = 'learner' order by 1"
+--------------+------------------+-----------------+---------------+
| ROUTINE_NAME | IS_DETERMINISTIC | SQL_DATA_ACCESS | SECURITY_TYPE |
+--------------+------------------+-----------------+---------------+
| m_det        | YES              | NO SQL          | DEFINER       |
| m_nd         | NO               | READS SQL DATA  | DEFINER       |
+--------------+------------------+-----------------+---------------+
```

The catalogue row holds the determinism as a yes or no and the data access as
one of four phrases, which are no SQL, contains SQL, reads SQL data and
modifies SQL data. The second one is the one the server actually enforces at
creation time, and it enforces it only because binary logging is on.

```console runnable
$ cat m3.sql
delimiter $$
create function m_bad(q int) returns int not deterministic modifies sql data
begin
  return q * 2;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m3.sql 2>&1; echo "exit $?"
ERROR 1418 (HY000) at line 2: This function has none of DETERMINISTIC, NO SQL, or READS SQL DATA in its declaration and binary logging is enabled (you *might* want to use the less safe log_bin_trust_function_creators variable)
exit 1
```

The refusal names three declarations that would have satisfied it, and the
function it refused had two of its own, which were not deterministic and
modifies SQL data. Neither counts. The rule is about the replication the module on
[[replication]] covers rather than about optimisation, because a statement that
calls a function whose answer depends on the server cannot be replayed on
another server and get the same result.

```console runnable
$ mysql learner -t -e "select variable_name, variable_value from performance_schema.global_variables where variable_name in ('log_bin', 'binlog_format', 'log_bin_trust_function_creators', 'innodb_parallel_read_threads') order by 1"
+---------------------------------+----------------+
| variable_name                   | variable_value |
+---------------------------------+----------------+
| binlog_format                   | ROW            |
| innodb_parallel_read_threads    | 4              |
| log_bin                         | ON             |
| log_bin_trust_function_creators | OFF            |
+---------------------------------+----------------+
```

Binary logging is on, the format is row based, and the setting that would turn
the refusal off is off, which is the configuration a production server has. The
last variable in that list is the only thing in MySQL that corresponds to the
second half of this lesson, and it is a server setting rather than a function
attribute, which is the honest summary of parallelism in MySQL.

What the determinism declaration buys is measurable, and the way to measure it
is a function that counts its own calls in a session variable.

```console runnable
$ cat m2.sql
delimiter $$
create function m_cd(q int) returns int deterministic reads sql data
begin
  set @n = ifnull(@n, 0) + 1;
  return q * 2;
end$$

create function m_cn(q int) returns int not deterministic reads sql data
begin
  set @n = ifnull(@n, 0) + 1;
  return q * 2;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m2.sql; echo "exit $?"
exit 0
```

With a constant argument, over three rows, the deterministic one runs once.

```console runnable
$ mysql learner -NB -e "set @n = 0; select count(*) as matched from m_t1 where qty = m_cd(5); select @n as calls"
1
1
```

The twin that differs only in the declaration runs three times.

```console runnable
$ mysql learner -NB -e "set @n = 0; select count(*) as matched from m_t1 where qty = m_cn(5); select @n as calls"
1
3
```

Give the deterministic one a column instead of a constant and there is nothing
to reuse.

```console runnable
$ mysql learner -NB -e "set @n = 0; select count(*) as matched from m_t1 where qty = m_cd(id); select @n as calls"
0
3
```

And in a select list rather than a where clause, with the same constant
argument, the deterministic function runs once per row.

```console runnable
$ mysql learner -NB -e "set @n = 0; select m_cd(5) as doubled from m_t1; select @n as calls"
10
10
10
3
```

So the declaration buys one thing, which is permission to evaluate the call
once when every argument is constant and the call is being compared against
something. That is the same idea as the Postgres folding, arriving one step
later, at execution rather than at planning.

Where MySQL is stricter than Postgres is the places this lesson calls the
written-down ones, because MySQL does not let a stored function near any of
them at all.

```console runnable
$ mysql learner -e "alter table m_t1 add index mi ((m_det(qty)))" 2>&1; echo "exit $?"
ERROR 3758 (HY000) at line 1: Expression of functional index 'mi' contains a disallowed function.
exit 1
```

```console runnable
$ mysql learner -e "alter table m_t1 add index mr ((rand()))" 2>&1; echo "exit $?"
ERROR 3758 (HY000) at line 1: Expression of functional index 'mr' contains a disallowed function.
exit 1
```

```console runnable
$ mysql learner -e "alter table m_t1 add index mi ((qty * 2))"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "select index_name, seq_in_index, column_name, expression from information_schema.statistics where table_schema = 'learner' and table_name = 'm_t1' order by 1, 2"
+------------+--------------+-------------+-------------+
| INDEX_NAME | SEQ_IN_INDEX | COLUMN_NAME | EXPRESSION  |
+------------+--------------+-------------+-------------+
| mi         |            1 | NULL        | (`qty` * 2) |
| PRIMARY    |            1 | id          | NULL        |
+------------+--------------+-------------+-------------+
```

The deterministic stored function is refused from a functional index with the
same message that the random built-in gets, so the determinism declaration
buys nothing there. A plain expression is accepted and the catalogue shows it
in the expression column with no column name. Generated columns are the same
story.

```console runnable
$ mysql learner -e "create table m_g (a int, b int generated always as (rand()))" 2>&1; echo "exit $?"
ERROR 3763 (HY000) at line 1: Expression of generated column 'b' contains a disallowed function: rand.
exit 1
```

```console runnable
$ mysql learner -e "create table m_g (a int, b int generated always as (m_det(a)))" 2>&1; echo "exit $?"
ERROR 3763 (HY000) at line 1: Expression of generated column 'b' contains a disallowed function: `m_det`.
exit 1
```

```console runnable
$ mysql learner -e "create table m_g (a int, b int generated always as (a * 2))"; echo "exit $?"
exit 0
```

The second refusal is the one to notice, because it names the function in
backticks and that function is declared deterministic. MySQL bans every stored
function from a generated column regardless of its declaration, which means the
whole failure mode of the Postgres half of this lesson cannot happen here, at
the cost of not being able to index a function at all.

## The same job in SQLite

SQLite has the attribute too, and it is not reachable from SQL at all, because
a function is registered by the program that opened the file rather than
declared in it. The pragma that lists functions exposes the flag.

```console runnable
$ sqlite3 vp.db "select count(*) as all_functions from pragma_function_list"
211
```

```console runnable
$ sqlite3 vp.db "select count(*) as deterministic from pragma_function_list where flags & 2048 <> 0"
133
```

```console runnable
$ sqlite3 -table vp.db "select name, narg, flags, flags & 2048 <> 0 as deterministic from pragma_function_list where name in ('abs', 'lower', 'date', 'julianday', 'random', 'randomblob', 'changes') order by name, narg"
+------------+------+---------+---------------+
|    name    | narg |  flags  | deterministic |
+------------+------+---------+---------------+
| abs        | 1    | 2099200 | 1             |
| changes    | 0    | 2097152 | 0             |
| date       | -1   | 2099200 | 1             |
| julianday  | -1   | 2099200 | 1             |
| lower      | 1    | 2099200 | 1             |
| random     | 0    | 2097152 | 0             |
| randomblob | 1    | 2097152 | 0             |
+------------+------+---------+---------------+
```

Two hundred and eleven functions, of which a hundred and thirty three are
deterministic, and the flag is a single bit of an integer. The two values in
that column differ by exactly two thousand and forty eight, which is the bit,
and the rest of the number is the encoding and the argument handling. The
absolute value function and the two date functions carry it, while the random
functions and the one that reports how many rows the last statement changed do
not.

Where SQLite enforces it is the same list Postgres enforces, with the same
three refusals.

```console runnable
$ sqlite3 vp.db "create index i1 on t1 (random())" 2>&1; echo "exit $?"
Error: in prepare, non-deterministic functions prohibited in index expressions
  create index i1 on t1 (random())
                         ^--- error here
exit 1
```

```console runnable
$ sqlite3 vp.db "create index i2 on t1 (lower(b))"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 vp.db "create index i3 on t1 (a) where random() > 0" 2>&1; echo "exit $?"
Error: in prepare, non-deterministic functions prohibited in partial index WHERE clauses
  create index i3 on t1 (a) where random() > 0
                    error here ---^
exit 1
```

```console runnable
$ sqlite3 vp.db "create table g1 (a int, b int generated always as (random()))" 2>&1; echo "exit $?"
Error: in prepare, non-deterministic functions prohibited in generated columns
  reate table g1 (a int, b int generated always as (random()))
                                      error here ---^
exit 1
```

```console runnable
$ sqlite3 vp.db "create table g2 (a int, b int generated always as (a * 2))"; echo "exit $?"
exit 0
```

An index expression, a partial index predicate and a generated column all
refuse a non-deterministic function in so many words, and the plain expressions
are all accepted. SQLite is also the engine that reports this most clearly, by
naming the context in the message rather than the attribute.

And the two holes are the same two holes.

```console runnable
$ sqlite3 vp.db "create table g3 (a int check (a < random()))"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 vp.db "create table g4 (a int default (random()))"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table vp.db "select name, type from sqlite_master order by type, name"
+------+-------+
| name | type  |
+------+-------+
| i2   | index |
| g2   | table |
| g3   | table |
| g4   | table |
| t1   | table |
+------+-------+
```

A check constraint and a column default both take the random function without
complaint, exactly as Postgres did, and the listing confirms that the two
tables and the one index that were allowed are there while the three that were
refused are not. Three engines, two of them with an attribute nobody validates,
one with an attribute that is not even visible from SQL, and all three
enforcing it in the same three places and letting it through in the same two.

## What to remember

Every Postgres function carries a volatility mark and a parallel mark, and the server validates neither, so both are promises you make on the author's behalf.

A new function is volatile and parallel unsafe, which is the most pessimistic pair available and the reason a brand new function turns off folding, index conditions and parallelism all at once.

Immutable means the answer never changes for the same arguments and the function cannot read the database; stable means it does not change within one statement, which is what any function reading a table or a setting is at best.

An immutable function with constant arguments is evaluated while planning, so asking for a plan runs it, which is why explaining a query that calls one can have side effects.

Stable does not mean cached; in a select list a stable function runs once per row, and the thing it buys is being usable as an index condition rather than a per-row filter.

A function in a where clause runs once for every row the plan asks about rather than once for every row that matches, so two hundred thousand calls and two calls can be the same query with one word changed.

The three places immutability is required are an expression index, an index predicate and a generated column; a check constraint and a column default take a volatile function in every engine, which makes a volatile check constraint a real hole.

An index built on a function that lies about being immutable keeps the answers it computed when it was built, so changing the data the function reads makes the index and a sequential scan disagree with nothing logged anywhere.

Altering a function to volatile does not invalidate an index on it and does not stop the planner using that index, so the only moment the rule is enforced is the moment the index is created.

Parallel safe lets the function run in a worker, restricted keeps it in the leader while the workers still scan, and unsafe removes every parallel plan for the whole query rather than for one node.

A parallel safe function that writes is caught at run time with a clear refusal rather than silently losing the write, which is the one place in this lesson where a wrong mark fails loudly.

MySQL has one declaration rather than two, it is enforced only because binary logging is on, it buys a single evaluation for constant arguments in a comparison, and it buys nothing at all for indexes, since no stored function may appear in a functional index or a generated column.

SQLite keeps the same flag outside SQL, in the function registration, and enforces it in exactly the three places Postgres does while allowing it in exactly the two Postgres allows.

```quiz
id: vp-q1
question: A function is created with no volatility clause and no parallel clause. What does the catalogue hold for it?
options:
  - text: Volatile and parallel unsafe, the most pessimistic pair available
    correct: true
    explain: The server has no way to inspect a body and work out what it does, so it assumes the worst of both attributes. The practical consequence is that a brand new function gets no plan-time folding, cannot be an index condition, cannot be indexed as an expression and blocks every parallel plan, all at once.
  - text: Volatile and parallel safe, because volatility is the only thing that matters
    why: The two attributes are independent and both default to the pessimistic value. Parallel safety has to be declared.
  - text: Stable and parallel restricted, inferred from the body
    why: Nothing in the server reads the body to infer either attribute. There is no inference at any point.
  - text: It depends on the language, with plain SQL getting immutable
    why: The language changes whether the body can be inlined, which the first lesson of this module measured. It does not change either default.
```

```quiz
id: vp-q2
question: A function marked stable is called in the select list of a query that returns three rows. How many times does it run?
options:
  - text: Three times, because stable is a promise about the answer rather than a cache
    correct: true
    explain: Stable means the answer would be the same if the question were asked again inside the same statement. It does not mean the server remembers the answer, and there is no setting that makes it remember. What the mark buys is the right to be used as an index condition, which is a different thing from being called fewer times.
  - text: Once, because the answer is the same for the whole statement
    why: That is what people expect the word to mean and it is not what it does. There is no result cache anywhere in the server.
  - text: Once per row only if the arguments are constant
    why: Constant arguments matter for an immutable function at plan time. A stable function is not folded whatever its arguments are.
  - text: Three times for plain SQL and once for the procedural language
    why: The language decides inlining, not the number of calls of a function that was not inlined.
```

```quiz
id: vp-q3
question: Why can asking for the plan of a query change the state of the database?
options:
  - text: An immutable function with constant arguments is evaluated while planning, so the plan carries its result and the call has already happened
    correct: true
    explain: Plan-time folding is the whole point of the immutable mark. If the function lies about immutability and has a side effect, such as consuming a sequence value, the side effect happens when you explain the query and not when you run it. The volatile twin of the same body is left as a call in the plan and is not touched.
  - text: Every plan runs the query once to collect row counts
    why: A plain plan does not execute the query. Only the analyze option does, and that is a different thing from folding.
  - text: The planner calls every function in the query to estimate selectivity
    why: It does call a stable function in a comparison for selectivity, which is a real effect, but the folding of an immutable call is what rewrites the plan.
  - text: Only with the analyze option, which is why the plain form is safe
    why: The plain form folded the call and consumed the sequence value in the reading. The analyze option is not what made it happen.
```

```quiz
id: vp-q4
question: Which of these refuses a function that is not marked immutable?
options:
  - text: An index expression, an index predicate and a generated column
    correct: true
    explain: Those are the three places where the answer is written to disk and never recomputed from the function, so the server insists the function promise never to change its mind. All three refuse a stable function in as many words, and the generated column refusal does not even name the function, it just says the generation expression is not immutable.
  - text: A check constraint, because a constraint has to hold for ever
    why: A check constraint accepts a volatile function with no complaint in all three engines, which is a real hole, since the constraint is evaluated once when the row is written and never again.
  - text: A column default, because the default is stored with the table
    why: A default takes a volatile function deliberately, since a sequence value or a random number is the usual thing to want there.
  - text: A view definition, because a view is recomputed per query
    why: A view is recomputed every time it is read, so there is nothing stored that could go stale and nothing to refuse.
```

```quiz
id: vp-q5
question: A function marked immutable reads one row of a configuration table, and an index was built on it. The configuration row is then updated. What happens?
options:
  - text: Nothing is logged and the index keeps the answers it computed when it was built, so the index and a sequential scan disagree
    correct: true
    explain: The index entries were computed from the function as it behaved at build time, and nothing in the server connects a row of one table to an index on another, so no invalidation happens. The reading in the lesson is two thousand rows through the index and zero rows from a sequential scan of the same table in the same transaction, with the sequential scan being right. Only a rebuild of the index fixes it.
  - text: The index is marked invalid and the planner stops using it
    why: There is no mechanism that could notice. Index validity is about failed concurrent builds, not about an expression whose meaning changed.
  - text: The update is refused because an index depends on the function
    why: The dependency recorded is between the index and the function, not between the index and the table the function happens to read.
  - text: The index is rebuilt automatically at the next vacuum
    why: Vacuum removes dead entries. It never recomputes an index expression from the function, so a reindex is the only cure.
```

```quiz
id: vp-q6
question: An index exists on an immutable function, and the function is then altered to volatile. What does the planner do?
options:
  - text: It keeps using the index, because the rule is only checked when the index is created
    correct: true
    explain: The alter is accepted, the catalogue shows the function as volatile, the index definition still names it, and the plan still shows a bitmap index scan with the function call as the index condition. The planner matches the expression in the query against the expression recorded in the index and never re-asks whether that expression is still allowed to be indexed.
  - text: The alter is refused because an index depends on the function
    why: The alter succeeds with no warning. Nothing in the dependency machinery looks at volatility.
  - text: The index becomes unusable and the planner falls back to a sequential scan
    why: The reading shows the index still being chosen and still being used after the mark changed.
  - text: The index is silently dropped
    why: The index definition can still be read out of the catalogue after the alter, unchanged.
```

```quiz
id: vp-q7
question: What is the difference between a parallel restricted function and a parallel unsafe one?
options:
  - text: Restricted keeps the function in the leader while the workers still scan, and unsafe removes every parallel plan for the whole query
    correct: true
    explain: With the restricted mark the plan in the lesson still has a gather and a parallel sequential scan, but the aggregate is no longer partial and no longer below the gather, so the rows come back to the leader and the function runs there. With the unsafe mark there is no gather anywhere, even when the function sits above a subquery and nothing would have needed to move.
  - text: Restricted allows one worker and unsafe allows none
    why: The worker count comes from the per-gather setting and the plan shape, not from the mark. The restricted plan in the lesson still planned two workers.
  - text: Restricted is checked at run time and unsafe at plan time
    why: Both are plan-time decisions. The only run-time check in this area is the refusal a worker gives a function that tries to write.
  - text: They are the same thing, with restricted being the older spelling
    why: They produce visibly different plans for the same query, which is the whole reading of that section.
```

```quiz
id: vp-q8
question: An immutable function over a two hundred thousand row table gets a plain sequential scan with no gather, even with the cost of starting workers set to zero. Why?
options:
  - text: Parallel safety is a separate attribute that defaults to unsafe, and nothing about being immutable sets it
    correct: true
    explain: The two attributes are independent. Every immutable function that ships with the server is also parallel safe, which makes the pair look connected, but a function you create is immutable only if you say so and parallel safe only if you say so separately. This is the most common reason a query that should go parallel does not, and it costs one clause to fix.
  - text: The table is too small for a parallel plan whatever the settings say
    why: The minimum table size for a parallel scan was set to zero along with the costs, and the same query with a parallel safe function did get a parallel plan.
  - text: An aggregate cannot be computed in parallel
    why: The parallel safe version of the same query shows a partial aggregate inside each worker and a final aggregate above the gather.
  - text: Immutable functions are folded at plan time, so there is nothing left to parallelise
    why: Folding needs constant arguments. Here the argument is a column of every row, so the call stays in the plan.
```

```quiz
id: vp-q9
question: What does declaring a MySQL function deterministic actually buy?
options:
  - text: Permission to evaluate the call once when every argument is constant and it is being compared against something, and nothing at all for indexes
    correct: true
    explain: The measured readings are one call for a constant argument in a where clause, three calls for the same thing without the declaration, three calls for a column argument, and three calls in a select list. The declaration is also one of the three that satisfy the binary logging requirement. For a functional index or a generated column it buys nothing, because MySQL refuses every stored function in both places whatever its declaration says.
  - text: Permission to build a functional index on the function
    why: The deterministic function and the random built-in are refused from a functional index with exactly the same message.
  - text: A result cache for the function across statements
    why: The call counts show re-evaluation in the next statement every time. Nothing is remembered between statements.
  - text: Nothing, since the declaration exists only for binary logging
    why: Binary logging is why the declaration is demanded, but the call counts prove it also changes how many times the function runs.
```

```task
id: p-vp-marks
title: "The marks, what they fold and how often they run"
folder: /home/learner/lab/vp-marks
timeout: 300
setup: |
  mkdir -p /home/learner/lab/vp-marks
  rm -f /home/learner/lab/vp-marks/marks.txt /home/learner/lab/vp-marks/folding.txt /home/learner/lab/vp-marks/calls.txt /home/learner/lab/vp-marks/places.txt
goal: |
  Build a table `w_t1` of a thousand rows and the same two-line body five
  times with different marks, then read what each mark changes. Write four
  files.

  1. `marks.txt` -- the tally of the two attributes over the system catalogue
     alone, the catalogue row of four of your own functions giving the two
     marks and the cost and the row estimate, and the printed definition of
     the one with no mark beside the printed definition of the immutable one.
  2. `folding.txt` -- the verbose plan of a select of each of the immutable,
     stable and volatile functions with a constant argument, and of the same
     body written in plain SQL rather than the procedural language.
  3. `calls.txt` -- the number of notices a stable and then a volatile
     function raises from a select list over three rows, the number the plan
     of a stable function in a where clause raises on its own, the number
     running that query raises, the number the volatile twin raises over a
     thousand rows, and the two plans.
  4. `places.txt` -- six attempts with their statuses, which are an expression
     index on a stable function and then on an immutable one, an index
     predicate on a stable function, a generated column from a stable
     function and then from an immutable one, and a check constraint and a
     column default built from a volatile function.
hints:
  - 'Tally the catalogue by schema so that your own functions do not change the numbers.'
  - 'A function with no volatility clause and no parallel clause prints neither in its definition, because only a difference from the default is printed.'
  - 'Count notices by sending them through a pipe, since psql writes a notice to the error stream and a result table to the output stream.'
  - 'An immutable call is folded only when every argument is a constant, so pass a number rather than a column.'
solution: |
  cd /home/learner/lab/vp-marks
  rm -f marks.txt folding.txt calls.txt places.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'w\_%'" > wdrop.sql
  psql -q -f wdrop.sql
  psql -q -c "drop table if exists w_t1 cascade" 2>/dev/null
  psql -q -c "create table w_t1 (id int primary key, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into w_t1 select g, g % 100 from generate_series(1, 1000) g"
  psql -q -c "analyze w_t1"
  cat > w1.sql <<'SW1'
  create function w_plain(q int) returns int language plpgsql as $$
  begin
    return q * 2;
  end;
  $$;

  create function w_imm(q int) returns int language plpgsql immutable as $$
  begin
    return q * 2;
  end;
  $$;

  create function w_sta(q int) returns int language plpgsql stable as $$
  begin
    return q * 2;
  end;
  $$;

  create function w_vol(q int) returns int language plpgsql volatile as $$
  begin
    return q * 2;
  end;
  $$;

  create function w_sqlimm(q int) returns int language sql immutable as $$
    select q * 2
  $$;
  SW1
  psql -q -f w1.sql
  cat > w2.sql <<'SW2'
  create function w_sta_noisy() returns int language plpgsql stable as $$
  begin
    raise notice 'the stable function ran';
    return 7;
  end;
  $$;

  create function w_vol_noisy() returns int language plpgsql volatile as $$
  begin
    raise notice 'the volatile function ran';
    return 7;
  end;
  $$;
  SW2
  psql -q -f w2.sql
  psql -tA -F '|' -c "select provolatile, proparallel, count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'pg_catalog' group by 1, 2 order by 1, 2" > marks.txt
  psql -tA -F '|' -c "select proname, provolatile, proparallel, procost, prorows from pg_proc where proname in ('w_plain', 'w_imm', 'w_sta', 'w_vol') order by 1" >> marks.txt
  psql -tAc "select pg_get_functiondef(oid) from pg_proc where proname = 'w_plain'" >> marks.txt
  psql -tAc "select pg_get_functiondef(oid) from pg_proc where proname = 'w_imm'" >> marks.txt
  psql -q -tA -c "explain (costs off, verbose) select w_imm(2)" > folding.txt
  psql -q -tA -c "explain (costs off, verbose) select w_sta(2)" >> folding.txt
  psql -q -tA -c "explain (costs off, verbose) select w_vol(2)" >> folding.txt
  psql -q -tA -c "explain (costs off, verbose) select w_sqlimm(2)" >> folding.txt
  echo "notices from a stable function in a select list over three rows:" > calls.txt
  psql -c "select w_sta_noisy() from w_t1 where id <= 3" 2>&1 > /dev/null | grep -c NOTICE >> calls.txt
  echo "notices from a volatile function in a select list over three rows:" >> calls.txt
  psql -c "select w_vol_noisy() from w_t1 where id <= 3" 2>&1 > /dev/null | grep -c NOTICE >> calls.txt
  echo "notices from the plan of a stable function in a where clause:" >> calls.txt
  psql -q -tA -c "explain (costs off) select count(*) from w_t1 where id = w_sta_noisy()" 2>&1 > /dev/null | grep -c NOTICE >> calls.txt
  echo "notices from running it:" >> calls.txt
  psql -c "select count(*) from w_t1 where id = w_sta_noisy()" 2>&1 > /dev/null | grep -c NOTICE >> calls.txt
  echo "notices from running the volatile one over a thousand rows:" >> calls.txt
  psql -c "select count(*) from w_t1 where id = w_vol_noisy()" 2>&1 > /dev/null | grep -c NOTICE >> calls.txt
  psql -q -tA -c "explain (costs off) select count(*) from w_t1 where id = w_sta_noisy()" 2>/dev/null >> calls.txt
  psql -q -tA -c "explain (costs off) select count(*) from w_t1 where id = w_vol_noisy()" 2>&1 | grep -v NOTICE >> calls.txt
  psql -c "create index w_t1_x on w_t1 (w_sta(qty))" > places.txt 2>&1
  echo "exit $?" >> places.txt
  psql -c "create index w_t1_x on w_t1 (w_imm(qty))" >> places.txt 2>&1
  echo "exit $?" >> places.txt
  psql -q -c "drop index w_t1_x"
  psql -c "create index w_t1_p on w_t1 (qty) where w_sta(qty) > 5" >> places.txt 2>&1
  echo "exit $?" >> places.txt
  psql -q -c "drop index if exists w_t1_p" 2>/dev/null
  psql -c "create table w_g1 (a int, b int generated always as (w_sta(a)) stored)" >> places.txt 2>&1
  echo "exit $?" >> places.txt
  psql -c "create table w_g2 (a int, b int generated always as (w_imm(a)) stored)" >> places.txt 2>&1
  echo "exit $?" >> places.txt
  psql -c "create table w_c1 (a int check (a < w_vol(a)))" >> places.txt 2>&1
  echo "exit $?" >> places.txt
  psql -c "create table w_d1 (a int default w_vol(1))" >> places.txt 2>&1
  echo "exit $?" >> places.txt
  psql -q -c "drop table if exists w_g2 cascade"
  psql -q -c "drop table if exists w_c1 cascade"
  psql -q -c "drop table if exists w_d1 cascade"
checks:
  - name: "The two attributes in the catalogue"
    run: cd /home/learner/lab/vp-marks && test -s marks.txt && cat marks.txt
    expect: |
      i|s|2455
      s|r|134
      s|s|524
      s|u|6
      v|r|68
      v|s|128
      v|u|87
      w_imm|i|u|100|0
      w_plain|v|u|100|0
      w_sta|s|u|100|0
      w_vol|v|u|100|0
      CREATE OR REPLACE FUNCTION public.w_plain(q integer)
       RETURNS integer
       LANGUAGE plpgsql
      AS $function$
      begin
        return q * 2;
      end;
      $function$

      CREATE OR REPLACE FUNCTION public.w_imm(q integer)
       RETURNS integer
       LANGUAGE plpgsql
       IMMUTABLE
      AS $function$
      begin
        return q * 2;
      end;
      $function$
  - name: "What the planner folds"
    run: cd /home/learner/lab/vp-marks && test -s folding.txt && cat folding.txt
    expect: |
      Result
        Output: 4
      Result
        Output: w_sta(2)
      Result
        Output: w_vol(2)
      Result
        Output: 4
  - name: "How many times each one runs"
    run: cd /home/learner/lab/vp-marks && test -s calls.txt && cat calls.txt
    expect: |
      notices from a stable function in a select list over three rows:
      3
      notices from a volatile function in a select list over three rows:
      3
      notices from the plan of a stable function in a where clause:
      1
      notices from running it:
      2
      notices from running the volatile one over a thousand rows:
      1000
      Aggregate
        ->  Index Only Scan using w_t1_pkey on w_t1
              Index Cond: (id = w_sta_noisy())
      Aggregate
        ->  Seq Scan on w_t1
              Filter: (id = w_vol_noisy())
  - name: "The places immutability is required"
    run: cd /home/learner/lab/vp-marks && test -s places.txt && cat places.txt
    expect: |
      ERROR:  functions in index expression must be marked IMMUTABLE
      exit 1
      CREATE INDEX
      exit 0
      ERROR:  functions in index predicate must be marked IMMUTABLE
      exit 1
      ERROR:  generation expression is not immutable
      exit 1
      CREATE TABLE
      exit 0
      CREATE TABLE
      exit 0
      CREATE TABLE
      exit 0
```

```task
id: p-vp-stale
title: "A function that lies, and the index that remembers"
folder: /home/learner/lab/vp-stale
timeout: 300
setup: |
  mkdir -p /home/learner/lab/vp-stale
  rm -f /home/learner/lab/vp-stale/lie.txt /home/learner/lab/vp-stale/stale.txt /home/learner/lab/vp-stale/altered.txt /home/learner/lab/vp-stale/fixed.txt
goal: |
  Build a table `x_t1` of a thousand rows, a configuration table of one
  row and a sequence, then write two functions that lie about being immutable
  and watch what the server does with them. Write four files.

  1. `lie.txt` -- the three values an immutable function whose body is a
     sequence call returns from one query and the sequence state afterwards,
     the three the volatile twin returns, then the verbose plan of each of
     them with the sequence state after each plan.
  2. `stale.txt` -- the creation of an expression index on an immutable
     function that reads the configuration table, the plan that uses it, the
     rows it answers with, the status of changing the configuration row, then
     the rows the index answers with, the rows a sequential scan answers with
     and the rows the plain arithmetic answers with.
  3. `altered.txt` -- the creation of an index on an honest immutable
     function, the status of altering that function to volatile, the
     catalogue letter afterwards, the plan still using the index, the index
     definition, and the refusal a second index on the same function now
     meets with its status.
  4. `fixed.txt` -- the rebuild of the stale index and the rows it answers
     with, then the rebuild after the configuration row is put back and the
     rows it answers with then.
hints:
  - 'A sequence call is the least immutable thing in the database, and the server will accept it in an immutable function without a word.'
  - 'Turn off sequential scans to force the index, and turn off every index scan to force the sequential one.'
  - 'The is-called flag of the sequence tells you whether anything consumed a value, which is how to prove that asking for a plan ran the function.'
  - 'Only a rebuild of the index recomputes its entries from the function as it behaves now.'
solution: |
  cd /home/learner/lab/vp-stale
  rm -f lie.txt stale.txt altered.txt fixed.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'x\_%'" > xdrop.sql
  psql -q -f xdrop.sql
  psql -q -c "drop table if exists x_t1 cascade" 2>/dev/null
  psql -q -c "drop table if exists x_cfg cascade" 2>/dev/null
  psql -q -c "drop sequence if exists x_s cascade" 2>/dev/null
  psql -q -c "create table x_cfg (k text primary key, factor int)"
  psql -q -c "insert into x_cfg values ('rate', 2)"
  psql -q -c "create table x_t1 (id int primary key, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into x_t1 select g, g % 100 from generate_series(1, 1000) g"
  psql -q -c "create sequence x_s"
  psql -q -c "analyze x_t1; analyze x_cfg"
  cat > x1.sql <<'SX1'
  create function x_imseq() returns int language plpgsql immutable as $$
  begin
    return nextval('x_s')::int;
  end;
  $$;

  create function x_vlseq() returns int language plpgsql volatile as $$
  begin
    return nextval('x_s')::int;
  end;
  $$;
  SX1
  psql -q -f x1.sql
  cat > x2.sql <<'SX2'
  create function x_scaled(q int) returns int language sql immutable as $$
    select q * (select factor from public.x_cfg where k = 'rate')
  $$;

  create function x_imm(q int) returns int language plpgsql immutable as $$
  begin
    return q * 2;
  end;
  $$;
  SX2
  psql -q -f x2.sql
  psql -q -c "select setval('x_s', 1, false)" > /dev/null
  echo "the immutable function three times:" > lie.txt
  psql -tAc "select x_imseq() from generate_series(1, 3)" >> lie.txt
  psql -tA -F '|' -c "select last_value, is_called from x_s" >> lie.txt
  psql -q -c "select setval('x_s', 1, false)" > /dev/null
  echo "the volatile function three times:" >> lie.txt
  psql -tAc "select x_vlseq() from generate_series(1, 3)" >> lie.txt
  psql -q -c "select setval('x_s', 1, false)" > /dev/null
  psql -q -tA -c "explain (costs off, verbose) select x_imseq() from generate_series(1, 3)" >> lie.txt
  psql -tA -F '|' -c "select last_value, is_called from x_s" >> lie.txt
  psql -q -c "select setval('x_s', 1, false)" > /dev/null
  psql -q -tA -c "explain (costs off, verbose) select x_vlseq() from generate_series(1, 3)" >> lie.txt
  psql -tA -F '|' -c "select last_value, is_called from x_s" >> lie.txt
  psql -c "create index x_t1_s on x_t1 (x_scaled(qty))" > stale.txt 2>&1
  psql -q -tA -c "explain (costs off) select count(*) from x_t1 where x_scaled(qty) = 20" >> stale.txt
  echo "rows the index answers with before the change:" >> stale.txt
  psql -tAc "select count(*) from x_t1 where x_scaled(qty) = 20" >> stale.txt
  psql -c "update x_cfg set factor = 3 where k = 'rate'" >> stale.txt
  echo "rows the index answers with after it:" >> stale.txt
  psql -q -tA -c "set enable_seqscan = off; select count(*) from x_t1 where x_scaled(qty) = 20" >> stale.txt
  echo "rows a sequential scan answers with:" >> stale.txt
  psql -q -tA -c "set enable_indexscan = off; set enable_bitmapscan = off; set enable_indexonlyscan = off; select count(*) from x_t1 where x_scaled(qty) = 20" >> stale.txt
  echo "rows the arithmetic answers with:" >> stale.txt
  psql -tAc "select count(*) from x_t1 where qty * 3 = 20" >> stale.txt
  psql -c "reindex index x_t1_s" > fixed.txt 2>&1
  echo "rows the rebuilt index answers with:" >> fixed.txt
  psql -q -tA -c "set enable_seqscan = off; select count(*) from x_t1 where x_scaled(qty) = 20" >> fixed.txt
  psql -q -c "update x_cfg set factor = 2 where k = 'rate'"
  psql -c "reindex index x_t1_s" >> fixed.txt 2>&1
  echo "rows it answers with once the configuration is back:" >> fixed.txt
  psql -q -tA -c "set enable_seqscan = off; select count(*) from x_t1 where x_scaled(qty) = 20" >> fixed.txt
  psql -q -c "drop index x_t1_s"
  psql -c "create index x_t1_i on x_t1 (x_imm(qty))" > altered.txt 2>&1
  psql -c "alter function x_imm(int) volatile" >> altered.txt 2>&1
  psql -tAc "select provolatile from pg_proc where proname = 'x_imm'" >> altered.txt
  psql -q -tA -c "explain (costs off) select count(*) from x_t1 where x_imm(qty) = 20" >> altered.txt
  psql -tAc "select indexdef from pg_indexes where indexname = 'x_t1_i'" >> altered.txt
  psql -c "create index x_t1_j on x_t1 (x_imm(qty))" >> altered.txt 2>&1
  echo "exit $?" >> altered.txt
  psql -q -c "alter function x_imm(int) immutable"
  psql -q -c "drop index x_t1_i"
checks:
  - name: "The immutable sequence call and its plan"
    run: cd /home/learner/lab/vp-stale && test -s lie.txt && cat lie.txt
    expect: |
      the immutable function three times:
      1
      1
      1
      1|t
      the volatile function three times:
      1
      2
      3
      Function Scan on pg_catalog.generate_series
        Output: 1
        Function Call: generate_series(1, 3)
      1|t
      Function Scan on pg_catalog.generate_series
        Output: x_vlseq()
        Function Call: generate_series(1, 3)
      1|f
  - name: "The index that answers with yesterday"
    run: cd /home/learner/lab/vp-stale && test -s stale.txt && cat stale.txt
    expect: |
      CREATE INDEX
      Aggregate
        ->  Bitmap Heap Scan on x_t1
              Recheck Cond: (x_scaled(qty) = 20)
              ->  Bitmap Index Scan on x_t1_s
                    Index Cond: (x_scaled(qty) = 20)
      rows the index answers with before the change:
      10
      UPDATE 1
      rows the index answers with after it:
      10
      rows a sequential scan answers with:
      0
      rows the arithmetic answers with:
      0
  - name: "Changing the mark under an index"
    run: cd /home/learner/lab/vp-stale && test -s altered.txt && cat altered.txt
    expect: |
      CREATE INDEX
      ALTER FUNCTION
      v
      Aggregate
        ->  Bitmap Heap Scan on x_t1
              Recheck Cond: (x_imm(qty) = 20)
              ->  Bitmap Index Scan on x_t1_i
                    Index Cond: (x_imm(qty) = 20)
      CREATE INDEX x_t1_i ON public.x_t1 USING btree (x_imm(qty))
      ERROR:  functions in index expression must be marked IMMUTABLE
      exit 1
  - name: "What a rebuild fixes"
    run: cd /home/learner/lab/vp-stale && test -s fixed.txt && cat fixed.txt
    expect: |
      REINDEX
      rows the rebuilt index answers with:
      0
      REINDEX
      rows it answers with once the configuration is back:
      10
```

```task
id: p-vp-parallel
title: "The three parallel marks, and the other two engines"
folder: /home/learner/lab/vp-parallel
timeout: 300
setup: |
  mkdir -p /home/learner/lab/vp-parallel
  rm -f /home/learner/lab/vp-parallel/plans.txt /home/learner/lab/vp-parallel/worker.txt /home/learner/lab/vp-parallel/mysql.txt /home/learner/lab/vp-parallel/sqlite.txt
goal: |
  Build a table `y_t1` of fifty thousand rows and the same body four times
  with the three parallel marks and the default, then ask the other two
  engines for the same thing. Write four files.

  1. `plans.txt` -- the catalogue row of each function, then the plan of an
     aggregate over the whole table for the default mark and for each of the
     three marks with the cost of starting workers set to nothing, then the
     plan with the restricted and the unsafe function sitting above a
     subquery, then the plan of the safe and the unsafe one with the setting
     that forces a gather wherever one is legal.
  2. `worker.txt` -- the refusal a function marked parallel safe gets when it
     writes inside a parallel query, with its status, the number of rows it
     managed to write, the status of correcting the mark, the matching rows
     the query then returns and the number of rows the function logged on the
     way.
  3. `mysql.txt` -- the refusal a function with no accepted declaration meets
     with its status, the catalogue row of two functions differing only in
     determinism, the number of calls each makes for a constant argument and
     for a column argument and in a select list, and the two refusals a
     stored function meets from a functional index and a generated column
     with their statuses beside a plain expression that is accepted.
  4. `sqlite.txt` -- the count of functions in the build and of the
     deterministic ones, the flag of four of them, the three refusals a
     non-deterministic function meets with their statuses, the two places it
     is accepted, and the listing of what survived.
hints:
  - 'A new function is parallel unsafe whatever its volatility, which is the most common reason a query that should go parallel does not.'
  - 'Set the cost of starting workers and the minimum table size to nothing in the same client call as the plan, or the setting is gone before the plan is asked for.'
  - 'A parallel worker runs in a transaction it did not start, so a write from inside one is refused rather than lost.'
  - 'MySQL bans every stored function from a functional index and a generated column whatever its determinism says, so the two refusals are the same for both kinds.'
solution: |
  cd /home/learner/lab/vp-parallel
  rm -f plans.txt worker.txt mysql.txt sqlite.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'y\_%'" > ydrop.sql
  psql -q -f ydrop.sql
  psql -q -c "drop table if exists y_t1 cascade" 2>/dev/null
  psql -q -c "drop table if exists y_log cascade" 2>/dev/null
  psql -q -c "create table y_t1 (id int primary key, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into y_t1 select g, g % 100 from generate_series(1, 50000) g"
  psql -q -c "create table y_log (id int)"
  psql -q -c "analyze y_t1"
  cat > y1.sql <<'SY1'
  create function y_def(q int) returns int language plpgsql immutable as $$
  begin
    return q * 2;
  end;
  $$;

  create function y_safe(q int) returns int language plpgsql immutable parallel safe as $$
  begin
    return q * 2;
  end;
  $$;

  create function y_rest(q int) returns int language plpgsql immutable parallel restricted as $$
  begin
    return q * 2;
  end;
  $$;

  create function y_uns(q int) returns int language plpgsql immutable parallel unsafe as $$
  begin
    return q * 2;
  end;
  $$;
  SY1
  psql -q -f y1.sql
  cat > y2.sql <<'SY2'
  create function y_writer(q int) returns int language plpgsql parallel safe as $$
  begin
    insert into y_log values (q);
    return q * 2;
  end;
  $$;
  SY2
  psql -q -f y2.sql
  psql -tA -F '|' -c "select proname, provolatile, proparallel from pg_proc where proname like 'y\_%' order by 1" > plans.txt
  echo "the default mark:" >> plans.txt
  psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(y_def(qty)) from y_t1" >> plans.txt
  echo "parallel safe:" >> plans.txt
  psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(y_safe(qty)) from y_t1" >> plans.txt
  echo "parallel restricted:" >> plans.txt
  psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(y_rest(qty)) from y_t1" >> plans.txt
  echo "parallel unsafe:" >> plans.txt
  psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select max(y_uns(qty)) from y_t1" >> plans.txt
  echo "restricted above a subquery:" >> plans.txt
  psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select y_rest(c) from (select count(*)::int as c from y_t1) z" >> plans.txt
  echo "unsafe above a subquery:" >> plans.txt
  psql -q -tA -c "set parallel_setup_cost = 0; set parallel_tuple_cost = 0; set min_parallel_table_scan_size = 0; explain (costs off) select y_uns(c) from (select count(*)::int as c from y_t1) z" >> plans.txt
  echo "with the forcing setting on, safe and then unsafe:" >> plans.txt
  psql -q -tA -c "set debug_parallel_query = on; explain (costs off) select max(y_safe(qty)) from y_t1" >> plans.txt
  psql -q -tA -c "set debug_parallel_query = on; explain (costs off) select max(y_uns(qty)) from y_t1" >> plans.txt
  psql -q -c "set parallel_setup_cost = 0; set min_parallel_table_scan_size = 0; select count(*) from y_t1 where y_writer(qty) = 20" > worker.txt 2>&1
  echo "exit $?" >> worker.txt
  echo "rows the function managed to log:" >> worker.txt
  psql -tAc "select count(*) from y_log" >> worker.txt
  psql -c "alter function y_writer(int) parallel unsafe" >> worker.txt
  echo "matching rows once the mark is honest:" >> worker.txt
  psql -tAc "select count(*) from y_t1 where id <= 500 and y_writer(qty) = 20" >> worker.txt
  echo "rows it logged on the way:" >> worker.txt
  psql -tAc "select count(*) from y_log" >> worker.txt
  mysql learner -NB -e "select concat('drop ', routine_type, ' if exists ', routine_name, ';') from information_schema.routines where routine_schema = 'learner' and routine_name like 'n\_%'" > ndrop.sql
  mysql learner < ndrop.sql
  mysql learner -e "drop table if exists n_t1; drop table if exists n_g"
  mysql learner -e "create table n_t1 (id int primary key, qty int); insert into n_t1 values (1, 10), (2, 25), (3, 5)"
  cat > n1.sql <<'SN1'
  delimiter $$
  create function n_cd(q int) returns int deterministic reads sql data
  begin
    set @n = ifnull(@n, 0) + 1;
    return q * 2;
  end$$

  create function n_cn(q int) returns int not deterministic reads sql data
  begin
    set @n = ifnull(@n, 0) + 1;
    return q * 2;
  end$$
  delimiter ;
  SN1
  mysql learner < n1.sql
  cat > n2.sql <<'SN2'
  delimiter $$
  create function n_bad(q int) returns int not deterministic modifies sql data
  begin
    return q * 2;
  end$$
  delimiter ;
  SN2
  mysql learner < n2.sql > mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select routine_name, is_deterministic, sql_data_access from information_schema.routines where routine_schema = 'learner' and routine_name like 'n\_%' order by 1" >> mysql.txt
  echo "calls for a deterministic function with a constant argument:" >> mysql.txt
  mysql learner -NB -e "set @n = 0; select count(*) as matched from n_t1 where qty = n_cd(5); select @n as calls" >> mysql.txt
  echo "calls for the same thing not deterministic:" >> mysql.txt
  mysql learner -NB -e "set @n = 0; select count(*) as matched from n_t1 where qty = n_cn(5); select @n as calls" >> mysql.txt
  echo "calls for a deterministic function with a column argument:" >> mysql.txt
  mysql learner -NB -e "set @n = 0; select count(*) as matched from n_t1 where qty = n_cd(id); select @n as calls" >> mysql.txt
  echo "calls for a deterministic function in a select list:" >> mysql.txt
  mysql learner -NB -e "set @n = 0; select n_cd(5) as doubled from n_t1; select @n as calls" >> mysql.txt
  mysql learner -e "alter table n_t1 add index ni ((n_cd(qty)))" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "create table n_g (a int, b int generated always as (n_cd(a)))" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "create table n_g (a int, b int generated always as (a * 2))" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  rm -f vq.db
  sqlite3 vq.db "create table t1 (a int, b text); insert into t1 values (1, 'x'), (2, 'y')"
  echo "functions in the build and the deterministic ones:" > sqlite.txt
  sqlite3 vq.db "select count(*) from pragma_function_list" >> sqlite.txt
  sqlite3 vq.db "select count(*) from pragma_function_list where flags & 2048 <> 0" >> sqlite.txt
  sqlite3 -table vq.db "select name, narg, flags & 2048 <> 0 as deterministic from pragma_function_list where name in ('abs', 'lower', 'random', 'changes') order by name, narg" >> sqlite.txt
  sqlite3 vq.db "create index i1 on t1 (random())" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 vq.db "create index i2 on t1 (lower(b))" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 vq.db "create index i3 on t1 (a) where random() > 0" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 vq.db "create table g1 (a int, b int generated always as (random()))" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 vq.db "create table g3 (a int check (a < random()))" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 vq.db "create table g4 (a int default (random()))" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 -table vq.db "select name, type from sqlite_master order by type, name" >> sqlite.txt
checks:
  - name: "The three marks and the plans they allow"
    run: cd /home/learner/lab/vp-parallel && test -s plans.txt && cat plans.txt
    expect: |
      y_def|i|u
      y_rest|i|r
      y_safe|i|s
      y_uns|i|u
      y_writer|v|s
      the default mark:
      Aggregate
        ->  Seq Scan on y_t1
      parallel safe:
      Finalize Aggregate
        ->  Gather
              Workers Planned: 2
              ->  Partial Aggregate
                    ->  Parallel Seq Scan on y_t1
      parallel restricted:
      Aggregate
        ->  Gather
              Workers Planned: 2
              ->  Parallel Seq Scan on y_t1
      parallel unsafe:
      Aggregate
        ->  Seq Scan on y_t1
      restricted above a subquery:
      Subquery Scan on z
        ->  Finalize Aggregate
              ->  Gather
                    Workers Planned: 2
                    ->  Partial Aggregate
                          ->  Parallel Seq Scan on y_t1
      unsafe above a subquery:
      Subquery Scan on z
        ->  Aggregate
              ->  Seq Scan on y_t1
      with the forcing setting on, safe and then unsafe:
      Gather
        Workers Planned: 1
        Single Copy: true
        ->  Aggregate
              ->  Seq Scan on y_t1
      Aggregate
        ->  Seq Scan on y_t1
  - name: "A parallel safe function that writes"
    run: cd /home/learner/lab/vp-parallel && test -s worker.txt && cat worker.txt
    expect: |
      ERROR:  cannot execute INSERT during a parallel operation
      CONTEXT:  SQL statement "insert into y_log values (q)"
      PL/pgSQL function y_writer(integer) line 3 at SQL statement
      exit 1
      rows the function managed to log:
      0
      ALTER FUNCTION
      matching rows once the mark is honest:
      5
      rows it logged on the way:
      500
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/vp-parallel && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1418 (HY000) at line 2: This function has none of DETERMINISTIC, NO SQL, or READS SQL DATA in its declaration and binary logging is enabled (you *might* want to use the less safe log_bin_trust_function_creators variable)
      exit 1
      n_cd	YES	READS SQL DATA
      n_cn	NO	READS SQL DATA
      calls for a deterministic function with a constant argument:
      1
      1
      calls for the same thing not deterministic:
      1
      3
      calls for a deterministic function with a column argument:
      0
      3
      calls for a deterministic function in a select list:
      10
      10
      10
      3
      ERROR 3758 (HY000) at line 1: Expression of functional index 'ni' contains a disallowed function.
      exit 1
      ERROR 3763 (HY000) at line 1: Expression of generated column 'b' contains a disallowed function: `n_cd`.
      exit 1
      exit 0
  - name: "The same job in SQLite"
    run: cd /home/learner/lab/vp-parallel && test -s sqlite.txt && cat sqlite.txt
    expect: |
      functions in the build and the deterministic ones:
      211
      133
      +---------+------+---------------+
      |  name   | narg | deterministic |
      +---------+------+---------------+
      | abs     | 1    | 1             |
      | changes | 0    | 0             |
      | lower   | 1    | 1             |
      | random  | 0    | 0             |
      +---------+------+---------------+
      Error: in prepare, non-deterministic functions prohibited in index expressions
        create index i1 on t1 (random())
                               ^--- error here
      exit 1
      exit 0
      Error: in prepare, non-deterministic functions prohibited in partial index WHERE clauses
        create index i3 on t1 (a) where random() > 0
                          error here ---^
      exit 1
      Error: in prepare, non-deterministic functions prohibited in generated columns
        reate table g1 (a int, b int generated always as (random()))
                                            error here ---^
      exit 1
      exit 0
      exit 0
      +------+-------+
      | name | type  |
      +------+-------+
      | i2   | index |
      | g3   | table |
      | g4   | table |
      | t1   | table |
      +------+-------+
```
