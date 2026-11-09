---
id: a-user-defined-aggregate
title: "An aggregate of your own"
summary: "A transition function and a state type make an aggregate, and the eleven other columns of its row decide whether it goes parallel, whether it works in a sliding window frame, and whether the planner may hash its groups."
minutes: 45
objectives:
  - Write an aggregate from a transition function and a state type, and read back the twenty two column row it made
  - Say what a strict transition function with no initial condition does with nulls and with no rows at all
  - Add a combine function so the aggregate can be computed by parallel workers, and see the plan change
  - Use a composite state type with a final function so the state and the answer are different types
  - Add a moving transition pair so a sliding window frame does not recompute, and see what a wrong inverse costs
  - Explain why a sort operator, a group by over your type, and a distinct inside the call all wait on the same thing
---

# An aggregate of your own

The lesson before this one gave the type six operators and ended with a list of things six operators do not buy: an ordering, a maximum, a distinct, a grouping, an index. Three of those five are aggregates, so this is the lesson that asks the obvious question. If `max` over our type does not exist, can we write it?

The answer is yes, and it takes one function and one statement. What takes the rest of the lesson is the twenty two column row that statement makes, because two of those columns are the aggregate and twenty are promises, permissions and spare parts: whether two partial results can be merged, whether a row can be taken back out of the state, how big the state is likely to get, whether the final function is allowed to wreck the state on its way out, and which operator orders the values. Each one changes something you can see in a plan or in an answer, and one of them changes an answer silently when you get it wrong.

The lab is the same type as the last two lessons, built and dropped on the way through, beside the course MySQL and a SQLite file.

## Where we left off

The type is twelve bytes, a base type in the user defined category, with three comparison operators over it.

```console runnable
$ psql -w -X -d learner -tAc "select typname, typlen, typtype, typcategory from pg_type where typname = 'ag_v'"
ag_v|12|b|U
```

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprcode::regproc, oprresult::regtype from pg_operator where oprleft = 'ag_v'::regtype order by oprname"
<|ag_lt|boolean
=|ag_eq|boolean
>|ag_gt|boolean
```

Two thousand rows with two hundred and seventy three distinct versions, in four packages.

```console runnable
$ psql -w -X -d learner -c "create table ag_rel (id int, pkg text, v ag_v) with (autovacuum_enabled = false)"
CREATE TABLE
```

```console runnable
$ psql -w -X -q -d learner -c "insert into ag_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::ag_v from generate_series(1, 2000) g" -c "analyze ag_rel"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*), count(distinct v::text), count(distinct pkg) from ag_rel"
2000|273|4
```

And the thing we want does not exist, because `max` is a name that resolves by argument type like any other.

```console runnable
$ psql -w -X -d learner -c "select max(v) from ag_rel"
ERROR:  function max(ag_v) does not exist
LINE 1: select max(v) from ag_rel
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

## A transition function

An aggregate is a loop over rows with a running value, and the running value is called the state. What you write is the body of that loop: a function taking the state so far and the next row's value, returning the new state. For a maximum the state is a version and the function is whichever of the two is larger.

```console runnable
$ psql -w -X -d learner -c 'create function ag_larger(ag_v, ag_v) returns ag_v language plpgsql immutable strict as $b$ begin if ag_cmp($1, $2) >= 0 then return $1; else return $2; end if; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_larger('1.2.3', '1.10.0')::text, ag_larger('2.0.0', '1.99.99')::text"
1.10.0|2.0.0
```

That function is ordinary. You can call it, it has a volatility and a parallel marking, and it knows nothing about aggregation. What makes it an aggregate is a row that names it.

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_max (ag_v) (sfunc = ag_larger, stype = ag_v)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_max(v) from ag_rel"
7.12.2
```

The result is right, and the ten before the nine is the reason the type exists. Now the row.

## The row the statement made

```console runnable
$ psql -w -X -d learner -x -c "select aggfnoid::regproc, aggkind, aggnumdirectargs, aggtransfn::regproc, aggfinalfn::regproc, aggcombinefn::regproc, aggserialfn::regproc, aggdeserialfn::regproc, aggmtransfn::regproc, aggminvtransfn::regproc, aggmfinalfn::regproc, aggfinalextra, aggfinalmodify, aggmfinalmodify, aggsortop::regoper, aggtranstype::regtype, aggtransspace, aggmtranstype::regtype, aggmtransspace, agginitval, aggminitval from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_max'"
-[ RECORD 1 ]----+----------
aggfnoid         | ag_max
aggkind          | n
aggnumdirectargs | 0
aggtransfn       | ag_larger
aggfinalfn       | -
aggcombinefn     | -
aggserialfn      | -
aggdeserialfn    | -
aggmtransfn      | -
aggminvtransfn   | -
aggmfinalfn      | -
aggfinalextra    | f
aggfinalmodify   | r
aggmfinalmodify  | r
aggsortop        | 0
aggtranstype     | ag_v
aggtransspace    | 0
aggmtranstype    | -
aggmtransspace   | 0
agginitval       | 
aggminitval      | 
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from information_schema.columns where table_name = 'pg_aggregate'"
22
```

Twenty two columns, and the statement set four of them. The kind is `n` for a normal aggregate, as against the two other kinds a later section gets to. The number of direct arguments is zero, which is also about those other kinds. The transition function is our function and the state type is our type, and that pair is the whole of the aggregate.

Everything else is a dash, a zero or an `f`. The final function is absent, which means the state is the answer. The combine function is absent, which is why the next section's plan looks the way it does. The three moving functions are absent, which is a later section. The sort operator is zero and the two initial values are empty.

Two columns are worth naming now because they are set without being asked for. `aggfinalmodify` is `r` for read only, a promise about a final function that does not exist yet, and its meaning is in the section on final functions. `aggtransspace` is zero, meaning no estimate of how big the state will get, and the section on hash aggregation is about what that zero costs.

The aggregate also has a row in the function catalog, because an aggregate is called like a function and resolved like a function.

```console runnable
$ psql -w -X -d learner -tAc "select proname, prokind, pronargs, prorettype::regtype, prosrc, probin is null as no_library, provolatile, proparallel from pg_proc where proname = 'ag_max'"
ag_max|a|1|ag_v|aggregate_dummy|t|i|u
```

The kind is `a` for aggregate, the source column says `aggregate_dummy` and there is no library, which together say there is no code here at all: the row exists so the parser can find the name and the types, and the executor goes to the aggregate catalog for the actual functions. Volatility is immutable, inherited from nothing in particular, and the parallel marking is `u` for unsafe, which is the default and the subject of two sections' time. Being resolved like a function means it is as typed as a function.

```console runnable
$ psql -w -X -d learner -c "select ag_max(1)"
ERROR:  function ag_max(integer) does not exist
LINE 1: select ag_max(1)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

## What strict and no initial condition mean

Our transition function is declared strict, and we gave no initial condition. Those two facts together are the whole of how this aggregate treats nulls, and they are how the server's own `max` works too.

```console runnable
$ psql -w -X -d learner -tAc "select ag_max(v) is null from ag_rel where false"
t
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_max(v)::text from (values ('1.2.3'::ag_v), (null), ('1.10.0'), (null)) t(v)"
1.10.0
```

With no initial condition the state starts as null. A strict function is never called with a null argument, so the first non-null value becomes the state without the function running, every later null is skipped, and no rows at all means the state is still null and the answer is null. None of that is in the function; it is the strict marking plus an empty `agginitval`.

## An initial condition

The other way is to give the state a starting value. It is written as text and run through the state type's input function at create time.

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_max_z (ag_v) (sfunc = ag_larger, stype = ag_v, initcond = '0.0.0')"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select agginitval from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_max_z'"
0.0.0
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_max_z(v) is null, ag_max_z(v)::text from ag_rel where false"
f|0.0.0
```

Now there is no null answer for an empty input, because the state was never null. Whether that is right depends on the aggregate: it is wrong for a maximum and right for a count. Being parsed at create time means a value the type cannot read is refused then rather than at the first call.

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_bad (ag_v) (sfunc = ag_larger, stype = ag_v, initcond = 'nope')"
ERROR:  invalid input syntax for type semver: nope
```

That message is the C function from two lessons ago, which names the type it was written for rather than the type whose row pointed at it. The input function is shared by every type that names it, and the message belongs to the function.

## Parallel, without a combine function

A parallel aggregate works by having each worker accumulate its own partial state and then merging the states. Merging states is a thing the server cannot work out from a transition function, so it needs a function of its own, and without one no amount of pushing the planner will get a parallel plan.

```console runnable
$ psql -w -X -d learner -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select ag_max(v) from ag_rel"
SET
SET
SET
SET
        QUERY PLAN        
--------------------------
 Aggregate
   ->  Seq Scan on ag_rel
(2 rows)
```

Four settings that between them tell the planner parallelism is free, and the plan is a plain aggregate over a plain scan. The settings are not being ignored.

```console runnable
$ psql -w -X -d learner -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select count(*) from ag_rel"
SET
SET
SET
SET
                  QUERY PLAN                   
-----------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ag_rel
(5 rows)
```

The same table, the same settings, a built in aggregate: three extra plan nodes. A partial aggregate in each worker, a gather, and a finalize aggregate on top that merges what came back.

## And with one

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_max_p (ag_v) (sfunc = ag_larger, stype = ag_v, combinefunc = ag_larger, parallel = safe)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select aggcombinefn::regproc from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_max_p'"
ag_larger
```

```console runnable
$ psql -w -X -d learner -tAc "select proparallel from pg_proc where proname in ('ag_max', 'ag_max_p') order by proname"
u
s
```

```console runnable
$ psql -w -X -d learner -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select ag_max_p(v) from ag_rel"
SET
SET
SET
SET
                  QUERY PLAN                   
-----------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ag_rel
(5 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_max(v)::text = ag_max_p(v)::text from ag_rel"
t
```

Two changes in the statement. The combine function takes two states and returns one, which for a maximum is the same function as the transition, since the larger of two maxima is the maximum. And `parallel = safe` marks the aggregate's function row, because the planner will not run anything in a worker that has not said it is safe to.

That marking is a promise you are making about the function bodies, not something the server checks. An aggregate marked safe whose transition function writes to a table is a promise broken, and the symptom is not an error.

## No way to change it afterwards

The lesson before this one had two `alter operator` statements, one that worked and one that did not. Here there is no such statement at all.

```console runnable
$ psql -w -X -d learner -c "alter aggregate ag_max(ag_v) set (combinefunc = ag_larger)"
ERROR:  syntax error at or near "("
LINE 1: alter aggregate ag_max(ag_v) set (combinefunc = ag_larger)
                                         ^
```

There is no form of `alter aggregate` that sets the functions. What exists is renaming, changing the owner and changing the schema.

```console runnable
$ psql -w -X -d learner -c "alter aggregate ag_max(ag_v) rename to ag_biggest"
ALTER AGGREGATE
```

```console runnable
$ psql -w -X -q -d learner -c "alter aggregate ag_biggest(ag_v) rename to ag_max"
```

So an aggregate's functions are fixed at create time and the only way to change one is to drop it and create it again. That is a real difference from an operator, where an unset promise could be filled in later, and the reason is that there is much less here that can be set to nothing and later filled in: the transition function and the state type are the aggregate.

## A composite state and a final function

A maximum is the easy case because the state and the answer are the same thing. The general case is a state that accumulates something you do not want to return. Here the state is three fields and the answer is a sentence.

```console runnable
$ psql -w -X -q -d learner -c "create type ag_span as (lo ag_v, hi ag_v, n int)"
```

```console runnable
$ psql -w -X -d learner -tAc "select typname, typtype, typlen, typrelid <> 0 as has_relation from pg_type where typname = 'ag_span'"
ag_span|c|-1|t
```

A composite type, which from the lesson on extensibility we know is a type and a relation at once, and which the module on [[the-catalogs]] reads from the other end. Three functions over it: the transition, a final function that turns a state into the answer, and a combine function so this one can go parallel too.

```console runnable
$ psql -w -X -d learner -c 'create function ag_span_acc(ag_span, ag_v) returns ag_span language plpgsql immutable as $b$ declare s ag_span; begin if $2 is null then return $1; end if; if $1 is null then return row($2, $2, 1)::ag_span; end if; s := $1; if ag_cmp($2, s.lo) < 0 then s.lo := $2; end if; if ag_cmp($2, s.hi) > 0 then s.hi := $2; end if; s.n := s.n + 1; return s; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c 'create function ag_span_fin(ag_span) returns text language plpgsql immutable strict as $b$ begin return $1.lo::text || chr(32) || chr(116) || chr(111) || chr(32) || $1.hi::text || chr(32) || chr(111) || chr(118) || chr(101) || chr(114) || chr(32) || $1.n::text; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c 'create function ag_span_comb(ag_span, ag_span) returns ag_span language plpgsql immutable as $b$ declare s ag_span; begin if $1 is null then return $2; end if; if $2 is null then return $1; end if; s := $1; if ag_cmp($2.lo, s.lo) < 0 then s.lo := $2.lo; end if; if ag_cmp($2.hi, s.hi) > 0 then s.hi := $2.hi; end if; s.n := s.n + $2.n; return s; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_span_of (ag_v) (sfunc = ag_span_acc, stype = ag_span, finalfunc = ag_span_fin, combinefunc = ag_span_comb, parallel = safe)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_span_of(v) from ag_rel"
1.0.0 to 7.12.2 over 2000
```

```console runnable
$ psql -w -X -d learner -tAc "select aggtransfn::regproc, aggfinalfn::regproc, aggcombinefn::regproc, aggtranstype::regtype, aggfinalmodify from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_span_of'"
ag_span_acc|ag_span_fin|ag_span_comb|ag_span|r
```

The final function is what changes the shape: the state type is our composite and the result type is text, and the row records both. The transition function here is not strict, because the state starts null and the function has to recognise that and build the first state itself, which is also why it has to check its second argument for null by hand.

```console runnable
$ psql -w -X -d learner -tAc "select ag_span_of(v) is null from ag_rel where false"
t
```

A null answer for an empty input, from a final function that is strict and was therefore never called.

Two things work without any more effort. A filter narrows which rows reach the transition function.

```console runnable
$ psql -w -X -d learner -tAc "select ag_span_of(v) filter (where ag_major(v) = 3) from ag_rel"
3.0.0 to 3.12.2 over 286
```

```console runnable
$ psql -w -X -d learner -c "select pkg, ag_span_of(v) from ag_rel group by pkg order by pkg"
 pkg |        ag_span_of        
-----+--------------------------
 p0  | 1.0.0 to 7.12.2 over 500
 p1  | 1.0.0 to 7.12.2 over 500
 p2  | 1.0.0 to 7.12.2 over 500
 p3  | 1.0.0 to 7.12.2 over 500
(4 rows)
```

And grouping works, as long as the grouping column is something the server can already group by. All four packages have the same span, which is what you expect from versions generated by a remainder.

## The state size estimate changes the plan

Grouping brings in the one column of the row that is purely an estimate. The planner has two ways to run a grouped aggregate: build a hash table with one state per group, or sort the rows and accumulate one group at a time. The hash is usually faster and it needs the states to fit in memory, so the planner has to guess how big a state is, which is the kind of decision the module on [[the-planner-inside]] is about.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select pkg, ag_max(v) from ag_rel group by pkg"
        QUERY PLAN        
--------------------------
 HashAggregate
   Group Key: pkg
   ->  Seq Scan on ag_rel
(3 rows)
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_max_big (ag_v) (sfunc = ag_larger, stype = ag_v, sspace = 2000000)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select aggtransspace from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname in ('ag_max', 'ag_max_big') order by p.proname"
0
2000000
```

```console runnable
$ psql -w -X -d learner -c "set work_mem = '64kB'" -c "explain (costs off) select pkg, ag_max_big(v) from ag_rel group by pkg"
SET
           QUERY PLAN           
--------------------------------
 GroupAggregate
   Group Key: pkg
   ->  Sort
         Sort Key: pkg
         ->  Seq Scan on ag_rel
(5 rows)
```

```console runnable
$ psql -w -X -d learner -c "set work_mem = '64kB'" -c "explain (costs off) select pkg, ag_max(v) from ag_rel group by pkg"
SET
        QUERY PLAN        
--------------------------
 HashAggregate
   Group Key: pkg
   ->  Seq Scan on ag_rel
(3 rows)
```

The same query, the same data, the same working memory, two aggregates that differ in one column of their row: one gets a hash table, the other gets a sort. Two million bytes a state times four groups does not fit in sixty four kilobytes, so hash aggregation was rejected before the plan was chosen.

Which means the zero in the first aggregate's row is not nothing: it is the planner falling back to a built in guess about a state it knows nothing about. For a state that is a fixed width value the guess is fine. For a state that is an array or a hash table that grows with the number of rows, the guess is far too small, and the aggregate will be hashed into memory it does not have. That is what the column is for, and the server's own `array_agg` sets it.

## Three things that are still refused

```console runnable
$ psql -w -X -d learner -c "select v, ag_max(v) from ag_rel group by v limit 1"
ERROR:  could not identify an equality operator for type ag_v
LINE 1: select v, ag_max(v) from ag_rel group by v limit 1
                                                 ^
```

```console runnable
$ psql -w -X -d learner -c "select ag_max(distinct v) from ag_rel"
ERROR:  could not identify an equality operator for type ag_v
LINE 1: select ag_max(distinct v) from ag_rel
                               ^
```

```console runnable
$ psql -w -X -d learner -c "select string_agg(v::text, ',' order by v) from ag_rel"
ERROR:  could not identify an ordering operator for type ag_v
LINE 1: select string_agg(v::text, ',' order by v) from ag_rel
                                                ^
HINT:  Use an explicit ordering operator or modify the query.
```

Grouping by the type, a distinct inside the aggregate call, and an ordering inside an aggregate call are all the same refusal said three ways. The aggregate we wrote is working perfectly; what is missing is a way to ask whether two values are equal or which of two sorts first, and the server looks for that as an operator class rather than as an operator. Writing an aggregate did not move that gap at all.

## A moving aggregate, and what a wrong inverse costs

An aggregate used as a window function with a frame that slides has a problem the grouped case does not: as the frame moves forward it gains a row at one end and loses one at the other, and a transition function can only add. The server's answer is to let you supply a second implementation: a moving transition function, an inverse that takes a row back out, and a state type for the pair.

For a count the inverse is obvious. Here it is obvious and deliberately wrong, subtracting two where it should subtract one, to show what the server does with it.

```console runnable
$ psql -w -X -d learner -c 'create function ag_cnt_acc(int, ag_v) returns int language plpgsql immutable strict as $b$ begin return $1 + 1; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c 'create function ag_cnt_inv(int, ag_v) returns int language plpgsql immutable strict as $b$ begin return $1 - 2; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_cnt (ag_v) (sfunc = ag_cnt_acc, stype = int, initcond = '0')"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_cnt_m (ag_v) (sfunc = ag_cnt_acc, stype = int, initcond = '0', msfunc = ag_cnt_acc, minvfunc = ag_cnt_inv, mstype = int, minitcond = '0')"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select aggmtransfn::regproc, aggminvtransfn::regproc, aggmtranstype::regtype, aggminitval, aggmtransspace from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_cnt_m'"
ag_cnt_acc|ag_cnt_inv|integer|0|0
```

Four more options and a second state type, all recorded in their own columns beside the ordinary ones.

```console runnable
$ psql -w -X -d learner -tAc "select ag_cnt(v), ag_cnt_m(v) from ag_rel"
2000|2000
```

Over the whole table the two aggregates agree, because with no window frame the moving implementation is not used at all.

```console runnable
$ psql -w -X -d learner -tAc "select id, ag_cnt(v) over w, ag_cnt_m(v) over w from ag_rel where id <= 6 window w as (order by id rows between 2 preceding and current row) order by id"
1|1|1
2|2|2
3|3|3
4|3|2
5|3|1
6|3|0
```

In a frame three rows wide they agree for the first three rows and then diverge. The first three rows are the frame filling up, where only the moving transition function runs. From the fourth row on, the frame drops a row at the bottom, the inverse runs, and because it subtracts two instead of one the count falls where it should hold steady.

No error, no warning, and a plain call to the same aggregate gives the right answer. An inverse that does not exactly undo the transition is wrong only in a sliding frame, which is the sharpest edge in this lesson and the same shape as the join flag from the lesson before: a promise the planner believes.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_aggregate where aggmtransfn <> 0"
41
```

Forty one of the server's own aggregates carry a moving implementation, which is a small fraction, because for most of them there is no way to take a row back out.

## A final function allowed to destroy the state

The other column that is about window frames is the one that was already set on our first aggregate without being asked for. A window frame that only grows, which is the default frame, lets the server keep one state and call the final function at every row. That only works if the final function leaves the state alone.

```console runnable
$ psql -w -X -d learner -c 'create function ag_cnt_fin(int) returns int language plpgsql immutable strict as $b$ begin return $1 * 10; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_t10 (ag_v) (sfunc = ag_cnt_acc, stype = int, initcond = '0', finalfunc = ag_cnt_fin)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_t10w (ag_v) (sfunc = ag_cnt_acc, stype = int, initcond = '0', finalfunc = ag_cnt_fin, finalfunc_modify = read_write)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select p.proname, a.aggfinalmodify, a.aggmfinalmodify from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname in ('ag_t10', 'ag_t10w') order by p.proname"
ag_t10|r|r
ag_t10w|w|r
```

```console runnable
$ psql -w -X -d learner -tAc "select id, ag_t10(v) over (order by id rows between unbounded preceding and current row) from ag_rel where id <= 4 order by id"
1|10
2|20
3|30
4|40
```

```console runnable
$ psql -w -X -d learner -c "select id, ag_t10w(v) over (order by id) from ag_rel where id <= 4 order by id"
ERROR:  aggregate function ag_t10w(ag_v) does not support use as a window function
```

The read only one works at every row of a growing frame. The one declared read write is refused as a window function altogether, because the server will not call a final function it has been told is destructive and then carry on using the state.

So the default of read only is a promise, and the reason to declare the other is a final function that sorts the state in place or frees part of it. Declaring it costs you window functions and buys you a final function that does not have to copy.

## A sort operator

One more column, and it is the one that connects this lesson to the next. An aggregate may name an operator as its sort operator, which is a declaration that this aggregate is the minimum or maximum according to that operator, and it is what lets a plan skip the aggregation entirely.

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_max_s (ag_v) (sfunc = ag_larger, stype = ag_v, sortop = >)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select aggsortop::regoper from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_max_s'"
public.>
```

```console runnable
$ psql -w -X -d learner -c "select ag_max_s(v) from ag_rel" 2>&1 | sed -E "s/ordering operator [0-9]+/ordering operator <the operator>/"
ERROR:  could not find equality operator for ordering operator <the operator>
```

The declaration was accepted and stored. Using the aggregate fails, and the message is the point: naming an operator as a sort operator is a promise that it is a valid ordering operator, which means it belongs to an operator family with an equality beside it. Ours does not, so the planner looked for the family, found nothing, and refused before running anything. This is the same lucky case as the hash flag last lesson, where the promise is checked rather than believed.

What the promise buys is visible on a built in aggregate over an integer column.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select max(id) from ag_rel"
        QUERY PLAN        
--------------------------
 Aggregate
   ->  Seq Scan on ag_rel
(2 rows)
```

```console runnable
$ psql -w -X -q -d learner -c "create index ag_rel_id on ag_rel (id)" -c "analyze ag_rel"
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select max(id) from ag_rel"
                            QUERY PLAN                            
------------------------------------------------------------------
 Result
   InitPlan 1
     ->  Limit
           ->  Index Only Scan Backward using ag_rel_id on ag_rel
                 Index Cond: (id IS NOT NULL)
(5 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select a.aggsortop::regoper from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'max' and a.aggtranstype = 'integer'::regtype"
pg_catalog.>
```

With no index on the column, a maximum is an aggregate over a scan. With an index, the plan has no aggregate node in it at all: the server read the sort operator off the aggregate's row, saw it could walk the index backwards, and rewrote the whole thing as the first row of a descending index scan. That is the rewrite our own aggregate is waiting for, and what it is waiting for is an operator class, which is the subject of the next lesson and of the module on [[access-method-interfaces]].

## One definition for every type

An aggregate's argument may be a pseudo-type, which is how the server's own `array_agg` serves every type with one definition. The same door is open here.

```console runnable
$ psql -w -X -d learner -c 'create function ag_first_acc(anyelement, anyelement) returns anyelement language plpgsql immutable as $b$ begin if $1 is null then return $2; else return $1; end if; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_first (anyelement) (sfunc = ag_first_acc, stype = anyelement)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select aggtranstype::regtype, aggfinalextra from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_first'"
anyelement|f
```

```console runnable
$ psql -w -X -d learner -tAc "select pg_get_function_arguments('ag_first'::regproc), pg_get_function_result('ag_first'::regproc)"
anyelement|anyelement
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_first(v)::text, ag_first(id), ag_first(pkg) from (select * from ag_rel order by id) t"
2.1.1|1|p1
```

One aggregate, three calls over three different column types, and the state type is the pseudo-type too. The server works out at each call site which type it is dealing with and the transition function is compiled once per call type by plpgsql.

The column that goes with this is `aggfinalextra`, which is `f` here because we have no final function. Setting it passes extra null arguments to the final function, so that a final function over a polymorphic state can find out which type it was called for. The server's own `array_agg` sets it.

## The form with no arguments

```console runnable
$ psql -w -X -d learner -c 'create function ag_rows_acc(int) returns int language plpgsql immutable strict as $b$ begin return $1 + 1; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_rows (*) (sfunc = ag_rows_acc, stype = int, initcond = '0')"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select ag_rows(*) from ag_rel"
2000
```

```console runnable
$ psql -w -X -d learner -tAc "select pronargs, pg_get_function_arguments('ag_rows'::regproc) = '' as no_arguments from pg_proc where proname = 'ag_rows'"
0|t
```

The one aggregate whose argument list is a star. The transition function takes only the state, there is nothing per row to look at, and the function row has no arguments at all. This is how `count(*)` is declared, and it is the only way to write an aggregate that counts rows rather than values.

## Three kinds of aggregate

```console runnable
$ psql -w -X -d learner -tAc "select aggkind, count(*) from pg_aggregate group by aggkind order by aggkind"
h|4
n|162
o|7
```

```console runnable
$ psql -w -X -d learner -tAc "select p.proname, a.aggkind, a.aggnumdirectargs, a.aggfinalextra, a.aggfinalmodify, a.aggtranstype::regtype::text from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname in ('bool_and', 'array_agg', 'percentile_cont', 'rank') order by p.proname, a.aggtranstype::regtype::text"
array_agg|n|0|t|r|internal
array_agg|n|0|t|r|internal
bool_and|n|0|f|r|boolean
percentile_cont|o|1|f|s|internal
percentile_cont|o|1|f|s|internal
percentile_cont|o|1|f|s|internal
percentile_cont|o|1|f|s|internal
rank|h|1|t|w|internal
```

Three kinds. The hundred and sixty two normal ones are everything in this lesson. The seven ordered set ones are the kind where the ordering is part of the call, written with `within group`, which is how a percentile is spelled: the direct argument is the percentile and the aggregated argument is the column. The four hypothetical set ones are the window functions used as aggregates, where the direct arguments are a row that is not in the table and the question is where it would rank.

The reading beside them is instructive. The two with a direct argument have one each, and that is the column that distinguishes the arguments in front of `within group` from the ones inside it. Both of the interesting kinds have a state type of `internal`, which is a pseudo-type standing for a pointer the server will not let SQL touch, and in both cases that pointer is a sort in progress. And `rank` is the one with a final function marked read write, which is exactly the declaration that cost us window functions, and it costs `rank` nothing because a hypothetical set aggregate is not usable as a window function anyway.

Our own ordered set aggregate is accepted.

```console runnable
$ psql -w -X -d learner -c "create aggregate ag_med (ag_v order by ag_v) (sfunc = ag_larger, stype = ag_v)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select a.aggkind, a.aggnumdirectargs, a.aggtransfn::regproc, a.aggfinalfn::regproc::text from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'ag_med'"
o|1|ag_larger|-
```

```console runnable
$ psql -w -X -d learner -tAc "select pg_get_function_arguments('ag_med'::regproc)"
ag_v ORDER BY ag_v
```

```console runnable
$ psql -w -X -d learner -c "select ag_med('1.0.0') within group (order by v) from ag_rel"
ERROR:  could not identify an ordering operator for type ag_v
LINE 1: select ag_med('1.0.0') within group (order by v) from ag_rel
                                                      ^
HINT:  Use an explicit ordering operator or modify the query.
```

Created, with the kind and the direct argument count recorded, and a signature that spells the ordering out. Calling it is refused for the same reason everything else in this lesson is refused: the ordering it needs is an operator class.

## How many of the server's own use each option

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_aggregate where aggcombinefn <> 0"
137
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_aggregate where aggserialfn <> 0"
34
```

A hundred and thirty seven combine functions against the hundred and sixty two normal aggregates, so the great majority can go parallel. Thirty four serial and deserialise pairs, which are the two columns this lesson has not used: they turn a state of type `internal` into bytes and back, because a worker cannot send a pointer to the process that gathers results. An aggregate whose state is a type you can write down needs neither, which is why ours did not, and an aggregate whose state is internal needs both before it can go parallel at all.

## Naming it and taking it apart

```console runnable
$ psql -w -X -q -d learner -c "comment on aggregate ag_rows(*) is 'how many rows'"
```

```console runnable
$ psql -w -X -d learner -tAc "select obj_description('ag_rows'::regproc, 'pg_proc')"
how many rows
```

```console runnable
$ psql -w -X -d learner -c "\da ag_cnt*"
                       List of aggregate functions
 Schema |   Name   | Result data type | Argument data types | Description 
--------+----------+------------------+---------------------+-------------
 public | ag_cnt   | integer          | ag_v                | 
 public | ag_cnt_m | integer          | ag_v                | 
(2 rows)
```

```console runnable
$ psql -w -X -d learner -c "\da ag_rows"
                        List of aggregate functions
 Schema |  Name   | Result data type | Argument data types |  Description  
--------+---------+------------------+---------------------+---------------
 public | ag_rows | integer          | *                   | how many rows
(1 row)
```

A comment on an aggregate is a row in the description catalog keyed by the function row's identifier, which is why reading it back asks about `pg_proc`. The listing is the one place the star and the description show up together.

```console runnable
$ psql -w -X -d learner -c "drop aggregate ag_rows"
ERROR:  syntax error at end of input
LINE 1: drop aggregate ag_rows
                              ^
```

```console runnable
$ psql -w -X -d learner -c "drop aggregate ag_rows(*)"
DROP AGGREGATE
```

Dropping needs the argument types, because the name may be overloaded like any other.

```console runnable
$ psql -w -X -d learner -c "drop function ag_cnt_acc(int, ag_v)"
ERROR:  cannot drop function ag_cnt_acc(integer,ag_v) because other objects depend on it
DETAIL:  function ag_cnt(ag_v) depends on function ag_cnt_acc(integer,ag_v)
function ag_cnt_m(ag_v) depends on function ag_cnt_acc(integer,ag_v)
function ag_t10(ag_v) depends on function ag_cnt_acc(integer,ag_v)
function ag_t10w(ag_v) depends on function ag_cnt_acc(integer,ag_v)
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_depend d join pg_proc p on p.oid = d.objid where p.proname = 'ag_cnt_m' and d.deptype = 'n'"
4
```

The dependency is written when the aggregate is created and it runs one way: the transition function cannot be dropped while any aggregate names it, and the listing is every aggregate that does. Four normal dependencies for one aggregate, which are the schema, the argument type, the transition function and the final function.

```console runnable
$ psql -w -X -q -d learner -c "drop aggregate ag_cnt(ag_v)" -c "drop aggregate ag_cnt_m(ag_v)" -c "drop aggregate ag_t10(ag_v)" -c "drop aggregate ag_t10w(ag_v)"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_proc where proname in ('ag_cnt_acc', 'ag_cnt_inv', 'ag_cnt_fin')"
3
```

And the other direction is not symmetric. Dropping all four aggregates leaves all three functions, because a function never knew it was part of an aggregate. An aggregate is a row over functions in the same way an operator is, and removing it leaves what was underneath.

## The same question in MySQL

```console runnable
$ mysql learner -e "create aggregate function ag_span returns string soname 'nosuch.so'"
ERROR 1126 (HY000) at line 1: Can't open shared library 'nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
```

```console runnable
$ mysql learner -e "create function ag_span returns string soname 'nosuch.so'"
ERROR 1126 (HY000) at line 1: Can't open shared library 'nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
```

There is a statement, and it is the compiled function form from two lessons ago with one extra word. The refusal is the loader's rather than the parser's, the same for both forms, because the server appended the name to the plugin directory and tried to open it.

What the extra word changes is which functions the library must export. A plain function exports one; an aggregate exports an add function called once per row and a clear function called at the start of each group, and the one that returns the answer is the plain entry point called at the end. That is the same arrangement as a transition function and a final function, reached through C rather than through a catalog, with the same absence of a signature anywhere.

```console runnable
$ mysql learner -e "select count(*) as n from mysql.func"
n
0
```

```console runnable
$ mysql learner -e "select group_concat(v order by v) as g from (select '1.2.3' as v union select '10.0.1') t"
g
1.2.3,10.0.1
```

So the table is empty and the answer to the question is the same as it was for types and for operators: there is no row to add, and the only route is a compiled library. What there is instead is a generous set of aggregates somebody else compiled in, including one with an ordering inside the call, which gets the right answer here only because the strings happen to sort that way.

## And in SQLite

```console runnable
$ sqlite3 /var/tmp/ag-lab/ag.db "create aggregate ag_span(v)"
Error: in prepare, near "aggregate": syntax error
  create aggregate ag_span(v)
         ^--- error here
```

```console runnable
$ sqlite3 /var/tmp/ag-lab/ag.db "select type, count(*) from pragma_function_list group by type order by type"
a|1
s|180
w|30
```

No statement either, and a catalog that is worth reading for one column. Of the two hundred and eleven functions the engine reports, one is marked as an aggregate and thirty as window functions.

```console runnable
$ sqlite3 /var/tmp/ag-lab/ag.db "select name, narg, type from pragma_function_list where name in ('count', 'group_concat', 'max', 'rank') order by name, narg"
count|0|w
count|1|w
group_concat|1|w
group_concat|2|w
max|-1|s
max|1|w
rank|0|w
```

The thirty are the interesting number, because a window function here is registered with four callbacks rather than two: a step, a final, a value that reads the running answer without ending the aggregation, and an inverse that takes a row back out. That inverse is the same idea as the moving transition pair from the middle of this lesson, written against a C interface instead of a catalog, with the same requirement that it exactly undo the step and the same silence if it does not.

The engine's own `count` and `group_concat` are both in that set, which is why they work in a frame.

```console runnable
$ sqlite3 /var/tmp/ag-lab/ag.db "create table t (v text)" "insert into t values ('1.2.3'), ('10.0.1')" "select group_concat(v, ' ') from t"
1.2.3 10.0.1
```

So all three engines have aggregates you can add, and the difference is where you add them. One has a table with twenty two columns in it. The other two have a C interface, one of which has no signature at all, and neither of which has a row anywhere saying what you added.

## Clearing up

```console runnable
$ psql -w -X -d learner -c "drop table ag_rel" -c "drop type ag_v cascade"
DROP TABLE
NOTICE:  drop cascades to 23 other objects
DETAIL:  drop cascades to function ag_v_in(cstring)
drop cascades to function ag_v_out(ag_v)
drop cascades to function ag_cmp(ag_v,ag_v)
drop cascades to function ag_major(ag_v)
drop cascades to function ag_eq(ag_v,ag_v)
drop cascades to function ag_lt(ag_v,ag_v)
drop cascades to function ag_gt(ag_v,ag_v)
drop cascades to operator =(ag_v,ag_v)
drop cascades to operator >(ag_v,ag_v)
drop cascades to operator <(ag_v,ag_v)
drop cascades to function ag_larger(ag_v,ag_v)
drop cascades to function ag_max(ag_v)
drop cascades to function ag_max_z(ag_v)
drop cascades to function ag_max_p(ag_v)
drop cascades to column hi of composite type ag_span
drop cascades to column lo of composite type ag_span
drop cascades to function ag_span_acc(ag_span,ag_v)
drop cascades to function ag_span_of(ag_v)
drop cascades to function ag_max_big(ag_v)
drop cascades to function ag_cnt_acc(integer,ag_v)
drop cascades to function ag_cnt_inv(integer,ag_v)
drop cascades to function ag_max_s(ag_v)
drop cascades to function ag_med(ag_v,ag_v)
DROP TYPE
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprnamespace = 'public'::regnamespace), (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)"
0|2|6|1
```

```console runnable
$ psql -w -X -q -d learner -c "drop aggregate ag_first(anyelement)" -c "drop function ag_first_acc(anyelement, anyelement)" -c "drop function ag_rows_acc(int)" -c "drop function ag_cnt_fin(int)" -c "drop type ag_span cascade"
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to function ag_span_fin(ag_span)
drop cascades to function ag_span_comb(ag_span,ag_span)
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprnamespace = 'public'::regnamespace), (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace), (select count(*) from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.pronamespace = 'public'::regnamespace)"
0|0|0|0|0
```

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ rm -f /var/tmp/ag-lab/semver.c /var/tmp/ag-lab/semver.so /var/tmp/ag-lab/ag.db
```

```console runnable
$ rmdir /var/tmp/ag-lab
```

```console runnable
$ /bin/ls -d /var/tmp/ag-lab
ls: cannot access '/var/tmp/ag-lab': No such file or directory
```

The cascade is the lesson in one list: the type, its four C functions, its three comparison functions, its three operators, the transition function, seven aggregates over it, and two columns of a composite type. The composite and the three functions over it go in the second statement, and nothing is left in any of the three engines.

## What to remember

An aggregate is a transition function and a state type, and everything else in its row of twenty two columns is a promise, a permission or a spare part.

A strict transition function with no initial condition skips nulls, seeds the state from the first real value and answers null for no rows at all, and none of that is written anywhere except in those two facts.

An initial condition is text parsed by the state type's input function at create time, so a value the type cannot read is refused then.

Without a combine function there is no parallel plan at any cost setting, and with one plus a parallel marking there are three more plan nodes and the same answer.

A final function makes the state and the answer different types, and the state may be a composite you defined.

The state size estimate is a column of the row, and setting it is what tells the planner that a hash table of these states will not fit.

A moving transition pair is what makes a sliding window frame cheap, and an inverse that does not exactly undo the transition gives wrong answers in a frame and right ones everywhere else.

A final function declared read write cannot be used as a window function at all, which is the cost of the promise and the reason the default is read only.

A sort operator is the declaration that turns a maximum into the first row of a descending index scan, and like the hash flag it is checked against the operator families before it is used.

Grouping by your type, a distinct inside the call and an ordering inside the call are all still refused, because all three want an operator class rather than an operator.

There is no statement that changes an aggregate's functions, so the only way to change one is to drop it and write it again.

MySQL has an aggregate form of its compiled function statement and no catalog to add a row to, and SQLite registers a window aggregate with four callbacks including the same inverse, from a program, against one connection.
```quiz
id: q-av-pair
question: What is the minimum an aggregate needs?
options:
  - text: a transition function taking the state and the next value, and a state type
    correct: true
    explain: Everything else in the twenty two column row is a promise, a permission or a spare part, and the statement that made our first aggregate set only those two.
  - text: a transition function and a final function
    why: The final function is optional, and without one the state is the answer.
  - text: an initial condition and a combine function
    why: Both are optional; the first aggregate in the lesson had neither.
  - text: an operator class over the state type
    why: An aggregate needs nothing of the kind, which is why ours worked while a grouping over the same type was still refused.
```
```quiz
id: q-av-strict
question: A strict transition function with no initial condition. What does the aggregate do with no rows at all, and with nulls among the rows?
options:
  - text: no rows gives null, nulls are skipped, and the first real value becomes the state without the function running
    correct: true
    explain: None of that is written in the function; it is the strict marking plus an empty initial value, and it is how the server own maximum works.
  - text: no rows is an error and nulls are passed to the function
    why: An empty input is a null answer, and a strict function is never called with a null argument.
  - text: no rows gives null and a null row makes the whole answer null
    why: The nulls were skipped, which the reading over four values with two nulls showed.
  - text: the function has to check its arguments for null itself
    why: It does not, which is exactly what strict buys; the non-strict transition function later in the lesson is the one that had to.
```
```quiz
id: q-av-initcond
question: An initial condition is given as a string the state type cannot read. When does that fail?
options:
  - text: when the aggregate is created, because the value is run through the state type input function then
    correct: true
    explain: The message came from the input function written in C two lessons ago, which names the type it was written for rather than the type whose row points at it.
  - text: at the first call, because the initial condition is parsed lazily
    why: The create statement itself was refused.
  - text: never, because the column is just text
    why: The column is text and the value is parsed before it is stored.
  - text: at the first call over an empty input, which is the only time it is used
    why: It is the starting state for every call, and in any case the refusal arrived at create time.
```
```quiz
id: q-av-combine
question: With parallelism made free by four settings, an aggregate still gets a plain non-parallel plan. Why?
options:
  - text: it has no combine function, so there is no way to merge the partial states the workers would produce
    correct: true
    explain: A built in aggregate under the same settings got three extra nodes, and adding a combine function plus a safe marking got ours the same plan.
  - text: the table is too small for parallelism at those settings
    why: The minimum scan size was set to zero and the built in aggregate went parallel over the same table.
  - text: the transition function is in plpgsql, which cannot run in a worker
    why: It ran in a worker as soon as the aggregate was marked safe.
  - text: a user defined type cannot be sent between a worker and the gather node
    why: The parallel plan over the same column worked once the combine function existed.
```
```quiz
id: q-av-final
question: What does a final function change?
options:
  - text: the state type and the result type stop being the same, so the state can accumulate something you do not want to return
    correct: true
    explain: The state here was three fields in a composite type and the answer was a sentence, with both recorded in the row.
  - text: it makes the aggregate usable in a window frame
    why: The aggregate already was; declaring the final function read write is what took that away.
  - text: it replaces the transition function for the last row
    why: It runs once, after every row has gone through the transition function, on the state.
  - text: it lets the aggregate skip nulls
    why: Nulls are handled by the transition function strictness, not by the final function.
```
```quiz
id: q-av-sspace
question: Two aggregates differing only in their state size estimate, the same query, the same working memory. One gets a hash table and the other a sort. What happened?
options:
  - text: the planner multiplied the declared state size by the number of groups, found it would not fit, and rejected hash aggregation
    correct: true
    explain: Which means the zero in the other row is a built in guess, fine for a fixed width state and far too small for one that grows with the rows.
  - text: the large estimate made the aggregate parallel unsafe
    why: Neither aggregate was parallel safe and neither plan was parallel.
  - text: the sort was chosen because the larger state needs an ordering
    why: The grouping column was text in both cases and nothing about the ordering changed.
  - text: the estimate changed how much memory the server actually gave the query
    why: It changes the planner estimate only; the setting is what decides the memory.
```
```quiz
id: q-av-inverse
question: A moving aggregate whose inverse subtracts one too many. Where does the wrong answer show up?
options:
  - text: only in a frame that drops rows, and only from the row where it starts dropping them
    correct: true
    explain: Over the whole table the two aggregates agreed, because with no frame the moving implementation is never used, and in a three row frame they agreed until the frame was full.
  - text: everywhere the aggregate is called
    why: The plain call gave the right answer, which is what makes this hard to notice.
  - text: nowhere, because the server verifies the inverse against the transition function
    why: There is no such check; the counts fell where they should have held steady.
  - text: only in a frame with no ordering
    why: The frame in the reading had an ordering, and a frame that drops rows is what matters.
```
```quiz
id: q-av-readwrite
question: What does declaring a final function read write cost?
options:
  - text: the aggregate cannot be used as a window function at all
    correct: true
    explain: A growing frame keeps one state and calls the final function at every row, which only works if the final function leaves the state alone.
  - text: the aggregate cannot be used with a group by
    why: Grouping was never affected; the read write one was refused only in a window.
  - text: the aggregate loses its combine function
    why: The two are unrelated columns; nothing about parallelism changed.
  - text: nothing, it is a documentation column
    why: The refusal came from the server when the aggregate was used over a window.
```
```quiz
id: q-av-sortop
question: An aggregate names a sort operator over your type. What happens, and what is the promise worth?
options:
  - text: using it is refused because the operator is not in an operator family, and over an indexed integer column the same promise turns a maximum into the first row of a descending index scan
    correct: true
    explain: It is the checked kind of promise rather than the believed kind, and the plan over the integer column has no aggregate node in it at all.
  - text: it is ignored, and the aggregate works as if it were absent
    why: The aggregate stopped working, which is how you learn the promise is checked.
  - text: it makes the aggregate orderable in a window frame
    why: Window frames are the moving functions and the final modify column; this one is about index rewrites.
  - text: it replaces the transition function with an index scan whenever an index exists
    why: That is what it does for an aggregate whose operator is in a family, and ours was refused before any plan was chosen.
```

```task
id: p-av-row
title: "An aggregate as a row"
folder: /home/learner/lab/uda-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/uda-1
  rm -f /home/learner/lab/uda-1/before.txt /home/learner/lab/uda-1/row.txt /home/learner/lab/uda-1/nulls.txt /home/learner/lab/uda-1/fixed.txt
  cat > /home/learner/lab/uda-1/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`, the source from two lessons ago. Build it in a directory the server can read, define the type with a comparison function, and put two thousand rows in a table. Then write a maximum over it.

  1. `before.txt` -- the three counts of the table, the refusal a built in maximum gets over your type, then a transition function and two readings of it
  2. `row.txt` -- the aggregate, its answer, twelve columns of the row it made, the column count of the catalog it is in, the row it has in the function catalog, and what a call with the wrong argument type gets
  3. `nulls.txt` -- what a strict transition function with no initial condition does with no rows and with nulls among the rows, then the same aggregate with an initial condition, that value read back, the empty input again, and the refusal a value the type cannot read gets
  4. `fixed.txt` -- the refusal a statement that would change the transition function gets, the one kind of alter that does work with the count that proves it, then the refusal dropping the transition function gives, the normal dependency count of one aggregate, and the counts and the missing directory that prove nothing is left
hints:
  - 'The state is the running value and the transition function takes the state and the next row value.'
  - 'With no initial condition the state starts null, and a strict function is never called with a null argument.'
  - 'An initial condition is written as text and parsed by the state type input function when the aggregate is created.'
  - 'There is no form of alter aggregate that sets the functions, so look at what the error says is wrong with the statement.'
solution: |
  cd /home/learner/lab/uda-1
  # SOLUTION
  cd /home/learner/lab/uda-1
  psql -w -X -q -d learner -c "drop table if exists av_rel cascade" -c "drop type if exists av_v cascade" > /dev/null 2>&1
  rm -rf /var/tmp/uda-lab-1
  mkdir -p /var/tmp/uda-lab-1
  chmod 755 /var/tmp/uda-lab-1
  cp semver.c /var/tmp/uda-lab-1/semver.c
  chmod 644 /var/tmp/uda-lab-1/semver.c
  cd /var/tmp/uda-lab-1
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type av_v" -c "create function av_v_in(cstring) returns av_v as '/var/tmp/uda-lab-1/semver', 'semver_in' language c immutable strict" -c "create function av_v_out(av_v) returns cstring as '/var/tmp/uda-lab-1/semver', 'semver_out' language c immutable strict" -c "create type av_v (internallength = 12, input = av_v_in, output = av_v_out, alignment = int4, storage = plain)" -c "create function av_cmp(av_v, av_v) returns int as '/var/tmp/uda-lab-1/semver', 'semver_cmp' language c immutable strict" > /dev/null 2>&1
  cd /home/learner/lab/uda-1
  psql -w -X -q -d learner -c "create table av_rel (id int, pkg text, v av_v) with (autovacuum_enabled = false)" -c "insert into av_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::av_v from generate_series(1, 2000) g" -c "analyze av_rel" > before.txt 2>&1
  psql -w -X -d learner -tAc "select count(*), count(distinct v::text), count(distinct pkg) from av_rel" >> before.txt 2>&1
  psql -w -X -d learner -c "select max(v) from av_rel" >> before.txt 2>&1
  psql -w -X -d learner -c 'create function av_larger(av_v, av_v) returns av_v language plpgsql immutable strict as $b$ begin if av_cmp($1, $2) >= 0 then return $1; else return $2; end if; end $b$' >> before.txt 2>&1
  psql -w -X -d learner -tAc "select av_larger('1.2.3', '1.10.0')::text, av_larger('2.0.0', '1.99.99')::text" >> before.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_max (av_v) (sfunc = av_larger, stype = av_v)" > row.txt 2>&1
  psql -w -X -d learner -tAc "select av_max(v) from av_rel" >> row.txt 2>&1
  psql -w -X -d learner -tAc "select aggkind, aggnumdirectargs, aggtransfn::regproc, aggfinalfn::regproc::text, aggcombinefn::regproc::text, aggmtransfn::regproc::text, aggfinalextra, aggfinalmodify, aggsortop, aggtranstype::regtype, aggtransspace, agginitval = '' as empty_initval from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'av_max'" >> row.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from information_schema.columns where table_name = 'pg_aggregate'" >> row.txt 2>&1
  psql -w -X -d learner -tAc "select proname, prokind, pronargs, prorettype::regtype, prosrc, probin is null as no_library, provolatile, proparallel from pg_proc where proname = 'av_max'" >> row.txt 2>&1
  psql -w -X -d learner -c "select av_max(1)" >> row.txt 2>&1
  psql -w -X -d learner -tAc "select av_max(v) is null from av_rel where false" > nulls.txt 2>&1
  psql -w -X -d learner -tAc "select av_max(v)::text from (values ('1.2.3'::av_v), (null), ('1.10.0'), (null)) t(v)" >> nulls.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_max_z (av_v) (sfunc = av_larger, stype = av_v, initcond = '0.0.0')" >> nulls.txt 2>&1
  psql -w -X -d learner -tAc "select agginitval from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'av_max_z'" >> nulls.txt 2>&1
  psql -w -X -d learner -tAc "select av_max_z(v) is null, av_max_z(v)::text from av_rel where false" >> nulls.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_bad (av_v) (sfunc = av_larger, stype = av_v, initcond = 'nope')" >> nulls.txt 2>&1
  psql -w -X -d learner -c "alter aggregate av_max(av_v) set (combinefunc = av_larger)" > fixed.txt 2>&1
  psql -w -X -d learner -c "alter aggregate av_max(av_v) rename to av_biggest" >> fixed.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_proc where proname = 'av_biggest'" >> fixed.txt 2>&1
  psql -w -X -q -d learner -c "alter aggregate av_biggest(av_v) rename to av_max" >> fixed.txt 2>&1
  psql -w -X -d learner -c "drop function av_larger(av_v, av_v)" >> fixed.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_depend d join pg_proc p on p.oid = d.objid where p.proname = 'av_max' and d.deptype = 'n'" >> fixed.txt 2>&1
  psql -w -X -q -d learner -c "drop table av_rel" -c "drop type av_v cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.pronamespace = 'public'::regnamespace)" >> fixed.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/uda-lab-1/semver.c /var/tmp/uda-lab-1/semver.so
  rmdir /var/tmp/uda-lab-1
  /bin/ls -d /var/tmp/uda-lab-1 >> /home/learner/lab/uda-1/fixed.txt 2>&1 || true
  cd /home/learner/lab/uda-1
checks:
  - name: "The table and a transition function"
    run: cd /home/learner/lab/uda-1 && test -s before.txt && cat before.txt
    expect: |
      2000|273|4
      ERROR:  function max(av_v) does not exist
      LINE 1: select max(v) from av_rel
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
      CREATE FUNCTION
      1.10.0|2.0.0
  - name: "The aggregate and its row"
    run: cd /home/learner/lab/uda-1 && test -s row.txt && cat row.txt
    expect: |
      CREATE AGGREGATE
      7.12.2
      n|0|av_larger|-|-|-|f|r|0|av_v|0|
      22
      av_max|a|1|av_v|aggregate_dummy|t|i|u
      ERROR:  function av_max(integer) does not exist
      LINE 1: select av_max(1)
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
  - name: "Nulls and an initial condition"
    run: cd /home/learner/lab/uda-1 && test -s nulls.txt && cat nulls.txt
    expect: |
      t
      1.10.0
      CREATE AGGREGATE
      0.0.0
      f|0.0.0
      ERROR:  invalid input syntax for type semver: nope
  - name: "What cannot be changed afterwards"
    run: cd /home/learner/lab/uda-1 && test -s fixed.txt && cat fixed.txt
    expect: |
      ERROR:  syntax error at or near "("
      LINE 1: alter aggregate av_max(av_v) set (combinefunc = av_larger)
                                               ^
      ALTER AGGREGATE
      1
      ERROR:  cannot drop function av_larger(av_v,av_v) because other objects depend on it
      DETAIL:  function av_max(av_v) depends on function av_larger(av_v,av_v)
      function av_max_z(av_v) depends on function av_larger(av_v,av_v)
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      3
      0|0|0
      ls: cannot access '/var/tmp/uda-lab-1': No such file or directory
```

```task
id: p-av-parallel
title: "Parallel workers, a composite state and a hash table"
folder: /home/learner/lab/uda-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/uda-2
  rm -f /home/learner/lab/uda-2/parallel.txt /home/learner/lab/uda-2/state.txt /home/learner/lab/uda-2/space.txt /home/learner/lab/uda-2/refused.txt
  cat > /home/learner/lab/uda-2/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`. Build it, define the type with a comparison function and a maximum aggregate over it, and put two thousand rows in a table.

  1. `parallel.txt` -- the plan the aggregate gets with parallelism made free, the plan a built in aggregate gets under the same settings, then the same aggregate with a combine function, the two rows side by side with their parallel marking, the plan it now gets, and the comparison that proves the answer did not change
  2. `state.txt` -- a composite state type with its row, a transition function and a final function over it, the aggregate, its answer, four columns of its row, the empty input, the answer with a filter, and the answer per package
  3. `space.txt` -- the plan a grouped aggregate gets, then the same aggregate declared to have a large state, the two state size estimates, and the two plans the grouped query gets with the working memory turned down
  4. `refused.txt` -- the three things an aggregate does not fix, then the four counts and the missing directory that prove nothing is left
hints:
  - 'Merging two partial states needs a function of its own, and the planner will not run anything in a worker that has not said it is safe.'
  - 'A final function is what lets the state type and the result type be different.'
  - 'The state size estimate is one column of the row, and the planner compares it against the working memory before choosing a hash table.'
  - 'Grouping by your type, a distinct inside the call and an ordering inside the call all want the same thing, and it is not an operator.'
solution: |
  cd /home/learner/lab/uda-2
  # SOLUTION
  cd /home/learner/lab/uda-2
  psql -w -X -q -d learner -c "drop table if exists av_rel cascade" -c "drop type if exists av_v cascade" -c "drop type if exists av_span cascade" > /dev/null 2>&1
  rm -rf /var/tmp/uda-lab-2
  mkdir -p /var/tmp/uda-lab-2
  chmod 755 /var/tmp/uda-lab-2
  cp semver.c /var/tmp/uda-lab-2/semver.c
  chmod 644 /var/tmp/uda-lab-2/semver.c
  cd /var/tmp/uda-lab-2
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type av_v" -c "create function av_v_in(cstring) returns av_v as '/var/tmp/uda-lab-2/semver', 'semver_in' language c immutable strict" -c "create function av_v_out(av_v) returns cstring as '/var/tmp/uda-lab-2/semver', 'semver_out' language c immutable strict" -c "create type av_v (internallength = 12, input = av_v_in, output = av_v_out, alignment = int4, storage = plain)" -c "create function av_cmp(av_v, av_v) returns int as '/var/tmp/uda-lab-2/semver', 'semver_cmp' language c immutable strict" -c "create function av_major(av_v) returns int as '/var/tmp/uda-lab-2/semver', 'semver_major' language c immutable strict" > /dev/null 2>&1
  psql -w -X -q -d learner -c 'create function av_larger(av_v, av_v) returns av_v language plpgsql immutable strict as $b$ begin if av_cmp($1, $2) >= 0 then return $1; else return $2; end if; end $b$' -c "create aggregate av_max (av_v) (sfunc = av_larger, stype = av_v)" > /dev/null 2>&1
  cd /home/learner/lab/uda-2
  psql -w -X -q -d learner -c "create table av_rel (id int, pkg text, v av_v) with (autovacuum_enabled = false)" -c "insert into av_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::av_v from generate_series(1, 2000) g" -c "analyze av_rel" > parallel.txt 2>&1
  psql -w -X -d learner -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select av_max(v) from av_rel" >> parallel.txt 2>&1
  psql -w -X -d learner -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select count(*) from av_rel" >> parallel.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_max_p (av_v) (sfunc = av_larger, stype = av_v, combinefunc = av_larger, parallel = safe)" >> parallel.txt 2>&1
  psql -w -X -d learner -tAc "select p.proname, a.aggcombinefn::regproc::text, p.proparallel from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname in ('av_max', 'av_max_p') order by p.proname" >> parallel.txt 2>&1
  psql -w -X -d learner -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select av_max_p(v) from av_rel" >> parallel.txt 2>&1
  psql -w -X -d learner -tAc "select av_max(v)::text = av_max_p(v)::text from av_rel" >> parallel.txt 2>&1
  psql -w -X -d learner -c "create type av_span as (lo av_v, hi av_v, n int)" > state.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typlen, typrelid <> 0 as has_relation from pg_type where typname = 'av_span'" >> state.txt 2>&1
  psql -w -X -d learner -c 'create function av_span_acc(av_span, av_v) returns av_span language plpgsql immutable as $b$ declare s av_span; begin if $2 is null then return $1; end if; if $1 is null then return row($2, $2, 1)::av_span; end if; s := $1; if av_cmp($2, s.lo) < 0 then s.lo := $2; end if; if av_cmp($2, s.hi) > 0 then s.hi := $2; end if; s.n := s.n + 1; return s; end $b$' >> state.txt 2>&1
  psql -w -X -d learner -c 'create function av_span_fin(av_span) returns text language plpgsql immutable strict as $b$ begin return $1.lo::text || chr(32) || chr(116) || chr(111) || chr(32) || $1.hi::text || chr(32) || chr(111) || chr(118) || chr(101) || chr(114) || chr(32) || $1.n::text; end $b$' >> state.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_span_of (av_v) (sfunc = av_span_acc, stype = av_span, finalfunc = av_span_fin)" >> state.txt 2>&1
  psql -w -X -d learner -tAc "select av_span_of(v) from av_rel" >> state.txt 2>&1
  psql -w -X -d learner -tAc "select aggtransfn::regproc, aggfinalfn::regproc, aggtranstype::regtype, aggfinalmodify from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'av_span_of'" >> state.txt 2>&1
  psql -w -X -d learner -tAc "select av_span_of(v) is null from av_rel where false" >> state.txt 2>&1
  psql -w -X -d learner -tAc "select av_span_of(v) filter (where av_major(v) = 3) from av_rel" >> state.txt 2>&1
  psql -w -X -d learner -c "select pkg, av_span_of(v) from av_rel group by pkg order by pkg" >> state.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_max_big (av_v) (sfunc = av_larger, stype = av_v, sspace = 2000000)" > space.txt 2>&1
  psql -w -X -d learner -tAc "select p.proname, a.aggtransspace from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname in ('av_max', 'av_max_big') order by p.proname" >> space.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select pkg, av_max(v) from av_rel group by pkg" >> space.txt 2>&1
  psql -w -X -d learner -c "set work_mem = '64kB'" -c "explain (costs off) select pkg, av_max_big(v) from av_rel group by pkg" >> space.txt 2>&1
  psql -w -X -d learner -c "set work_mem = '64kB'" -c "explain (costs off) select pkg, av_max(v) from av_rel group by pkg" >> space.txt 2>&1
  psql -w -X -d learner -c "select v, av_max(v) from av_rel group by v limit 1" > refused.txt 2>&1
  psql -w -X -d learner -c "select av_max(distinct v) from av_rel" >> refused.txt 2>&1
  psql -w -X -d learner -c "select string_agg(v::text, ',' order by v) from av_rel" >> refused.txt 2>&1
  psql -w -X -q -d learner -c "drop table av_rel" -c "drop type av_v cascade" -c "drop type av_span cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace), (select count(*) from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.pronamespace = 'public'::regnamespace)" >> refused.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/uda-lab-2/semver.c /var/tmp/uda-lab-2/semver.so
  rmdir /var/tmp/uda-lab-2
  /bin/ls -d /var/tmp/uda-lab-2 >> /home/learner/lab/uda-2/refused.txt 2>&1 || true
  cd /home/learner/lab/uda-2
checks:
  - name: "Parallel workers and a combine function"
    run: cd /home/learner/lab/uda-2 && test -s parallel.txt && cat parallel.txt
    expect: |
      SET
      SET
      SET
      SET
              QUERY PLAN        
      --------------------------
       Aggregate
         ->  Seq Scan on av_rel
      (2 rows)

      SET
      SET
      SET
      SET
                        QUERY PLAN                   
      -----------------------------------------------
       Finalize Aggregate
         ->  Gather
               Workers Planned: 2
               ->  Partial Aggregate
                     ->  Parallel Seq Scan on av_rel
      (5 rows)

      CREATE AGGREGATE
      av_max|-|u
      av_max_p|av_larger|s
      SET
      SET
      SET
      SET
                        QUERY PLAN                   
      -----------------------------------------------
       Finalize Aggregate
         ->  Gather
               Workers Planned: 2
               ->  Partial Aggregate
                     ->  Parallel Seq Scan on av_rel
      (5 rows)

      t
  - name: "A composite state and a final function"
    run: cd /home/learner/lab/uda-2 && test -s state.txt && cat state.txt
    expect: |
      CREATE TYPE
      av_span|c|-1|t
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE AGGREGATE
      1.0.0 to 7.12.2 over 2000
      av_span_acc|av_span_fin|av_span|r
      t
      3.0.0 to 3.12.2 over 286
       pkg |        av_span_of        
      -----+--------------------------
       p0  | 1.0.0 to 7.12.2 over 500
       p1  | 1.0.0 to 7.12.2 over 500
       p2  | 1.0.0 to 7.12.2 over 500
       p3  | 1.0.0 to 7.12.2 over 500
      (4 rows)
  - name: "The state size estimate in a plan"
    run: cd /home/learner/lab/uda-2 && test -s space.txt && cat space.txt
    expect: |
      CREATE AGGREGATE
      av_max|0
      av_max_big|2000000
              QUERY PLAN        
      --------------------------
       HashAggregate
         Group Key: pkg
         ->  Seq Scan on av_rel
      (3 rows)

      SET
                 QUERY PLAN           
      --------------------------------
       GroupAggregate
         Group Key: pkg
         ->  Sort
               Sort Key: pkg
               ->  Seq Scan on av_rel
      (5 rows)

      SET
              QUERY PLAN        
      --------------------------
       HashAggregate
         Group Key: pkg
         ->  Seq Scan on av_rel
      (3 rows)
  - name: "And what is still refused"
    run: cd /home/learner/lab/uda-2 && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  could not identify an equality operator for type av_v
      LINE 1: select v, av_max(v) from av_rel group by v limit 1
                                                       ^
      ERROR:  could not identify an equality operator for type av_v
      LINE 1: select av_max(distinct v) from av_rel
                                     ^
      ERROR:  could not identify an ordering operator for type av_v
      LINE 1: select string_agg(v::text, ',' order by v) from av_rel
                                                      ^
      HINT:  Use an explicit ordering operator or modify the query.
      0|0|0|0
      ls: cannot access '/var/tmp/uda-lab-2': No such file or directory
```

```task
id: p-av-frames
title: "Sliding frames, a sort operator and the other engines"
folder: /home/learner/lab/uda-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/uda-3
  rm -f /home/learner/lab/uda-3/moving.txt /home/learner/lab/uda-3/sortop.txt /home/learner/lab/uda-3/kinds.txt /home/learner/lab/uda-3/engines.txt
  cat > /home/learner/lab/uda-3/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`. Build it, define the type with a comparison function, a larger function and a greater than operator over it, and put two thousand rows in a table.

  1. `moving.txt` -- a counting aggregate and a second one with a moving transition pair whose inverse subtracts one too many, four columns of its row, the two answers over the whole table, the two answers in a frame three rows wide, then a final function declared two ways, the two rows, the growing frame that works, and the one that is refused
  2. `sortop.txt` -- an aggregate that names a sort operator, that operator read back, the refusal using it gives, then the plan a built in maximum gets over the integer column before and after an index, and the sort operator that plan came from
  3. `kinds.txt` -- one aggregate over a pseudo-type with its signature and three calls over three different column types, an aggregate whose argument list is a star with its answer and its argument count, then the three kinds with their counts, three of the server own with six columns each, and an ordered set aggregate of yours with its kind and signature
  4. `engines.txt` -- a comment and the listing it shows up in, the two ways of dropping, the refusal dropping a transition function gives, then the MySQL refusal and function table count and a text ordering, the SQLite refusal and its function kinds and two of them, and the counts and the missing directory and the MySQL table count that prove nothing is left in any of the three engines
hints:
  - 'An inverse that does not exactly undo the transition is wrong only once the frame starts dropping rows.'
  - 'A final function declared read write cannot be used as a window function at all.'
  - 'A sort operator is a promise that the operator is a valid ordering operator, which means it belongs to an operator family.'
  - 'Dropping an aggregate needs the argument types, because the name can be overloaded like any other.'
solution: |
  cd /home/learner/lab/uda-3
  # SOLUTION
  cd /home/learner/lab/uda-3
  psql -w -X -q -d learner -c "drop table if exists av_rel cascade" -c "drop type if exists av_v cascade" -c "drop aggregate if exists av_first(anyelement)" -c "drop function if exists av_first_acc(anyelement, anyelement)" -c "drop aggregate if exists av_rows(*)" -c "drop function if exists av_rows_acc(int)" > /dev/null 2>&1
  rm -rf /var/tmp/uda-lab-3
  mkdir -p /var/tmp/uda-lab-3
  chmod 755 /var/tmp/uda-lab-3
  cp semver.c /var/tmp/uda-lab-3/semver.c
  chmod 644 /var/tmp/uda-lab-3/semver.c
  cd /var/tmp/uda-lab-3
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type av_v" -c "create function av_v_in(cstring) returns av_v as '/var/tmp/uda-lab-3/semver', 'semver_in' language c immutable strict" -c "create function av_v_out(av_v) returns cstring as '/var/tmp/uda-lab-3/semver', 'semver_out' language c immutable strict" -c "create type av_v (internallength = 12, input = av_v_in, output = av_v_out, alignment = int4, storage = plain)" -c "create function av_cmp(av_v, av_v) returns int as '/var/tmp/uda-lab-3/semver', 'semver_cmp' language c immutable strict" > /dev/null 2>&1
  psql -w -X -q -d learner -c 'create function av_larger(av_v, av_v) returns av_v language plpgsql immutable strict as $b$ begin if av_cmp($1, $2) >= 0 then return $1; else return $2; end if; end $b$' -c "create operator > (leftarg = av_v, rightarg = av_v, function = av_larger)" > /dev/null 2>&1
  cd /home/learner/lab/uda-3
  psql -w -X -q -d learner -c "create table av_rel (id int, pkg text, v av_v) with (autovacuum_enabled = false)" -c "insert into av_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::av_v from generate_series(1, 2000) g" -c "analyze av_rel" > moving.txt 2>&1
  psql -w -X -d learner -c 'create function av_cnt_acc(int, av_v) returns int language plpgsql immutable strict as $b$ begin return $1 + 1; end $b$' >> moving.txt 2>&1
  psql -w -X -d learner -c 'create function av_cnt_inv(int, av_v) returns int language plpgsql immutable strict as $b$ begin return $1 - 2; end $b$' >> moving.txt 2>&1
  psql -w -X -q -d learner -c "create aggregate av_cnt (av_v) (sfunc = av_cnt_acc, stype = int, initcond = '0')" -c "create aggregate av_cnt_m (av_v) (sfunc = av_cnt_acc, stype = int, initcond = '0', msfunc = av_cnt_acc, minvfunc = av_cnt_inv, mstype = int, minitcond = '0')" >> moving.txt 2>&1
  psql -w -X -d learner -tAc "select aggmtransfn::regproc, aggminvtransfn::regproc, aggmtranstype::regtype, aggminitval from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'av_cnt_m'" >> moving.txt 2>&1
  psql -w -X -d learner -tAc "select av_cnt(v), av_cnt_m(v) from av_rel" >> moving.txt 2>&1
  psql -w -X -d learner -tAc "select id, av_cnt(v) over w, av_cnt_m(v) over w from av_rel where id <= 6 window w as (order by id rows between 2 preceding and current row) order by id" >> moving.txt 2>&1
  psql -w -X -d learner -c 'create function av_cnt_fin(int) returns int language plpgsql immutable strict as $b$ begin return $1 * 10; end $b$' >> moving.txt 2>&1
  psql -w -X -q -d learner -c "create aggregate av_t10 (av_v) (sfunc = av_cnt_acc, stype = int, initcond = '0', finalfunc = av_cnt_fin)" -c "create aggregate av_t10w (av_v) (sfunc = av_cnt_acc, stype = int, initcond = '0', finalfunc = av_cnt_fin, finalfunc_modify = read_write)" >> moving.txt 2>&1
  psql -w -X -d learner -tAc "select p.proname, a.aggfinalmodify, a.aggmfinalmodify from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname in ('av_t10', 'av_t10w') order by p.proname" >> moving.txt 2>&1
  psql -w -X -d learner -tAc "select id, av_t10(v) over (order by id rows between unbounded preceding and current row) from av_rel where id <= 4 order by id" >> moving.txt 2>&1
  psql -w -X -d learner -c "select id, av_t10w(v) over (order by id) from av_rel where id <= 4 order by id" >> moving.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_max_s (av_v) (sfunc = av_larger, stype = av_v, sortop = >)" > sortop.txt 2>&1
  psql -w -X -d learner -tAc "select aggsortop::regoper from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'av_max_s'" >> sortop.txt 2>&1
  psql -w -X -d learner -c "select av_max_s(v) from av_rel" 2>&1 | sed -E "s/ordering operator [0-9]+/ordering operator <the operator>/" >> sortop.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select max(id) from av_rel" >> sortop.txt 2>&1
  psql -w -X -q -d learner -c "create index av_rel_id on av_rel (id)" -c "analyze av_rel" >> sortop.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select max(id) from av_rel" >> sortop.txt 2>&1
  psql -w -X -d learner -tAc "select a.aggsortop::regoper from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'max' and a.aggtranstype = 'integer'::regtype" >> sortop.txt 2>&1
  psql -w -X -d learner -c 'create function av_first_acc(anyelement, anyelement) returns anyelement language plpgsql immutable as $b$ begin if $1 is null then return $2; else return $1; end if; end $b$' > kinds.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_first (anyelement) (sfunc = av_first_acc, stype = anyelement)" >> kinds.txt 2>&1
  psql -w -X -d learner -tAc "select pg_get_function_arguments('av_first'::regproc), pg_get_function_result('av_first'::regproc)" >> kinds.txt 2>&1
  psql -w -X -d learner -tAc "select av_first(v)::text, av_first(id), av_first(pkg) from (select * from av_rel order by id) t" >> kinds.txt 2>&1
  psql -w -X -q -d learner -c 'create function av_rows_acc(int) returns int language plpgsql immutable strict as $b$ begin return $1 + 1; end $b$' -c "create aggregate av_rows (*) (sfunc = av_rows_acc, stype = int, initcond = '0')" >> kinds.txt 2>&1
  psql -w -X -d learner -tAc "select av_rows(*) from av_rel" >> kinds.txt 2>&1
  psql -w -X -d learner -tAc "select pronargs, pg_get_function_arguments('av_rows'::regproc) = '' as no_arguments from pg_proc where proname = 'av_rows'" >> kinds.txt 2>&1
  psql -w -X -d learner -tAc "select aggkind, count(*) from pg_aggregate group by aggkind order by aggkind" >> kinds.txt 2>&1
  psql -w -X -d learner -tAc "select p.proname, a.aggkind, a.aggnumdirectargs, a.aggfinalextra, a.aggfinalmodify, a.aggtranstype::regtype::text from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname in ('bool_and', 'percentile_cont', 'rank') order by p.proname, a.aggtranstype::regtype::text" >> kinds.txt 2>&1
  psql -w -X -d learner -c "create aggregate av_med (av_v order by av_v) (sfunc = av_larger, stype = av_v)" >> kinds.txt 2>&1
  psql -w -X -d learner -tAc "select a.aggkind, a.aggnumdirectargs, pg_get_function_arguments(p.oid) from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.proname = 'av_med'" >> kinds.txt 2>&1
  psql -w -X -q -d learner -c "comment on aggregate av_rows(*) is 'how many rows'" > engines.txt 2>&1
  psql -w -X -d learner -tAc "select obj_description('av_rows'::regproc, 'pg_proc')" >> engines.txt 2>&1
  psql -w -X -d learner -c "\da av_rows" >> engines.txt 2>&1
  psql -w -X -d learner -c "drop aggregate av_rows" >> engines.txt 2>&1
  psql -w -X -d learner -c "drop aggregate av_rows(*)" >> engines.txt 2>&1
  psql -w -X -d learner -c "drop function av_cnt_acc(int, av_v)" >> engines.txt 2>&1
  mysql learner -e "create aggregate function av_span returns string soname 'nosuch.so'" >> engines.txt 2>&1
  mysql learner -e "select count(*) as n from mysql.func" >> engines.txt 2>&1
  mysql learner -e "select group_concat(v order by v) as g from (select '1.2.3' as v union select '10.0.1') t" >> engines.txt 2>&1
  sqlite3 /var/tmp/uda-lab-3/av.db "create aggregate av_span(v)" >> engines.txt 2>&1
  sqlite3 /var/tmp/uda-lab-3/av.db "select type, count(*) from pragma_function_list group by type order by type" >> engines.txt 2>&1
  sqlite3 /var/tmp/uda-lab-3/av.db "select name, narg, type from pragma_function_list where name in ('count', 'rank') order by name, narg" >> engines.txt 2>&1
  psql -w -X -q -d learner -c "drop table av_rel" -c "drop type av_v cascade" -c "drop aggregate av_first(anyelement)" -c "drop function av_first_acc(anyelement, anyelement)" -c "drop function av_rows_acc(int)" -c "drop function av_cnt_fin(int)" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_operator where oprnamespace = 'public'::regnamespace), (select count(*) from pg_aggregate a join pg_proc p on p.oid = a.aggfnoid where p.pronamespace = 'public'::regnamespace)" >> engines.txt 2>&1
  mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'" >> engines.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/uda-lab-3/semver.c /var/tmp/uda-lab-3/semver.so /var/tmp/uda-lab-3/av.db
  rmdir /var/tmp/uda-lab-3
  /bin/ls -d /var/tmp/uda-lab-3 >> /home/learner/lab/uda-3/engines.txt 2>&1 || true
  cd /home/learner/lab/uda-3
checks:
  - name: "A moving pair and a wrong inverse"
    run: cd /home/learner/lab/uda-3 && test -s moving.txt && cat moving.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      av_cnt_acc|av_cnt_inv|integer|0
      2000|2000
      1|1|1
      2|2|2
      3|3|3
      4|3|2
      5|3|1
      6|3|0
      CREATE FUNCTION
      av_t10|r|r
      av_t10w|w|r
      1|10
      2|20
      3|30
      4|40
      ERROR:  aggregate function av_t10w(av_v) does not support use as a window function
  - name: "A sort operator, promised and paid off"
    run: cd /home/learner/lab/uda-3 && test -s sortop.txt && cat sortop.txt
    expect: |
      CREATE AGGREGATE
      public.>
      ERROR:  could not find equality operator for ordering operator <the operator>
              QUERY PLAN        
      --------------------------
       Aggregate
         ->  Seq Scan on av_rel
      (2 rows)

                                  QUERY PLAN                            
      ------------------------------------------------------------------
       Result
         InitPlan 1
           ->  Limit
                 ->  Index Only Scan Backward using av_rel_id on av_rel
                       Index Cond: (id IS NOT NULL)
      (5 rows)

      pg_catalog.>
  - name: "One definition for every type, and three kinds"
    run: cd /home/learner/lab/uda-3 && test -s kinds.txt && cat kinds.txt
    expect: |
      CREATE FUNCTION
      CREATE AGGREGATE
      anyelement|anyelement
      2.1.1|1|p1
      2000
      0|t
      h|4
      n|157
      o|7
      bool_and|n|0|f|r|boolean
      percentile_cont|o|1|f|s|internal
      percentile_cont|o|1|f|s|internal
      percentile_cont|o|1|f|s|internal
      percentile_cont|o|1|f|s|internal
      rank|h|1|t|w|internal
      CREATE AGGREGATE
      o|1|av_v ORDER BY av_v
  - name: "Taking it apart, and the other two engines"
    run: cd /home/learner/lab/uda-3 && test -s engines.txt && cat engines.txt
    expect: |
      how many rows
                              List of aggregate functions
       Schema |  Name   | Result data type | Argument data types |  Description  
      --------+---------+------------------+---------------------+---------------
       public | av_rows | integer          | *                   | how many rows
      (1 row)

      ERROR:  syntax error at end of input
      LINE 1: drop aggregate av_rows
                                    ^
      DROP AGGREGATE
      ERROR:  cannot drop function av_cnt_acc(integer,av_v) because other objects depend on it
      DETAIL:  function av_cnt(av_v) depends on function av_cnt_acc(integer,av_v)
      function av_cnt_m(av_v) depends on function av_cnt_acc(integer,av_v)
      function av_t10(av_v) depends on function av_cnt_acc(integer,av_v)
      function av_t10w(av_v) depends on function av_cnt_acc(integer,av_v)
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      ERROR 1126 (HY000) at line 1: Can't open shared library 'nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
      n
      0
      g
      1.2.3,10.0.1
      Error: in prepare, near "aggregate": syntax error
        create aggregate av_span(v)
               ^--- error here
      a|1
      s|180
      w|30
      count|0|w
      count|1|w
      rank|0|w
      0|0|0|0
      n
      0
      ls: cannot access '/var/tmp/uda-lab-3': No such file or directory
```
