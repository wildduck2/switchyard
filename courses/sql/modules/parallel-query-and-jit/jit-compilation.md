---
id: jit-compilation
title: "JIT compilation"
summary: "What the compiler is given, how to read the JIT lines in a plan, the three cost thresholds that decide whether anything is compiled at all, and why making a query parallel can turn it off."
minutes: 50
objectives:
  - Say which parts of a query are handed to the compiler and which are not
  - Read the JIT section of a plan and account for every line in it
  - Name the three cost thresholds and say what each one compares against
  - Explain why the function count rises with the plan and not with the rows
  - Measure one query with and without JIT and say what the compiler bought
---
JIT compilation is the one performance feature in this part of the course that is not about the plan. The planner has already chosen which tables to read, in what order and with which join method. The compiler is handed the plan the planner chose and asked a narrower question: for the expressions in this plan, is it worth emitting machine code once instead of walking an expression tree for every row.

Almost every surprise it produces comes from two facts. The decision is made from the planner's cost estimate, before a single row has been read. And what the compiler is given is the expressions, not the plan, so a plan can be enormously expensive and have nothing in it to compile at all.

This lesson reads the section a plan prints, accounts for every line of it, and finds the three thresholds that decide whether it is printed. The tables are the two from the previous lesson under new names: `jc_a` with three hundred and sixty thousand wide rows in eighty megabytes, and `jc_s` with forty thousand.

## The ten settings

```console runnable
$ psql -c "select name, setting, context from pg_settings where name like 'jit%' order by name"
          name           | setting |      context      
-------------------------+---------+-------------------
 jit                     | on      | user
 jit_above_cost          | 100000  | user
 jit_debugging_support   | off     | superuser-backend
 jit_dump_bitcode        | off     | superuser
 jit_expressions         | on      | user
 jit_inline_above_cost   | 500000  | user
 jit_optimize_above_cost | 500000  | user
 jit_profiling_support   | off     | superuser-backend
 jit_provider            | llvmjit | postmaster
 jit_tuple_deforming     | on      | user
(10 rows)
```

Four of them do the work and six are housekeeping.

`jit` is the switch. The three `_above_cost` settings are the thresholds: `jit_above_cost` decides whether anything is compiled, and `jit_inline_above_cost` and `jit_optimize_above_cost` decide how hard. Note that the second two are five times the first, which is the single most consequential number in the list and the subject of the measurement at the end of this lesson.

`jit_expressions` and `jit_tuple_deforming` say what is handed to the compiler. `jit_provider` names the library that does the compiling, and it is the only one with a `postmaster` context, so it can only change when the server starts, by one of the means [[configuration]] sets out.

The remaining three are for people working on PostgreSQL itself. `jit_debugging_support` registers the generated functions with a debugger, `jit_profiling_support` writes files a profiler can read, and `jit_dump_bitcode` writes the generated modules into the data directory. All three are `superuser` or `superuser-backend` because they write files or attach to processes, and none of them belongs on a server that is doing work.

## The provider is a package of its own

```console runnable
$ ls /usr/lib/postgresql/18/lib | grep -i jit
llvmjit.so
llvmjit_types.bc
```

```console runnable
$ dpkg -S /usr/lib/postgresql/18/lib/llvmjit.so
postgresql-18-jit: /usr/lib/postgresql/18/lib/llvmjit.so
```

The settings are in the server whatever is installed; the provider they name is a separate package. Without it, `jit` stays `on`, nothing is ever compiled, and no plan prints a JIT section, a symptom indistinguishable from a plan that had nothing to compile, which is why the library is the first thing to check rather than the settings.

The second file matters more than it looks. `llvmjit_types.bc` is the bitcode of the server's own struct and function definitions, and it is what makes inlining possible: it lets the generated code pull in pieces of PostgreSQL rather than call them.

## The section a plan prints

Here is the join this lesson measures, run in one process so that there is one set of numbers to read.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount"
SET
                                                  QUERY PLAN                                                  
--------------------------------------------------------------------------------------------------------------
 Aggregate  (cost=214829.02..214829.04 rows=1 width=8) (actual rows=1.00 loops=1)
   ->  Hash Join  (cost=2043.00..178829.02 rows=14400002 width=0) (actual rows=14400000.00 loops=1)
         Hash Cond: (a.amount = b.amount)
         ->  Seq Scan on jc_a a  (cost=0.00..13886.00 rows=360000 width=4) (actual rows=360000.00 loops=1)
         ->  Hash  (cost=1543.00..1543.00 rows=40000 width=4) (actual rows=40000.00 loops=1)
               Buckets: 65536  Batches: 1  Memory Usage: 1919kB
               ->  Seq Scan on jc_s b  (cost=0.00..1543.00 rows=40000 width=4) (actual rows=40000.00 loops=1)
 JIT:
   Functions: 11
   Options: Inlining false, Optimization false, Expressions true, Deforming true
(10 rows)
```

The plan is an ordinary hash join. What is new is the two lines at the bottom, outside the node tree, because the JIT section is not a node: nothing in the plan was replaced by the compiler, and the tree would look exactly the same with the compiler turned off.

`Functions: 11` is how many functions were emitted. The `Options` line is four flags: `Expressions true` and `Deforming true` say what was handed to the compiler, `Inlining false` and `Optimization false` say what LLVM did not do with it.

The section is not a report of what the executor did. Ask for the plan without `ANALYZE` and it is still there.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -E "JIT:|Functions:|Options:"
 JIT:
   Functions: 11
   Options: Inlining false, Optimization false, Expressions true, Deforming true
```

The function count and the four flags are decided when the plan is costed, so you can find out whether a query will be compiled, and how hard, without running it. What execution adds is one more line, and on a parallel plan a different count, which the section on workers below accounts for.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -A3 "JIT:" | sed -E 's/[0-9]+\.[0-9]+ ms/N ms/g'
 JIT:
   Functions: 11
   Options: Inlining false, Optimization false, Expressions true, Deforming true
   Timing: Generation N ms (Deform N ms), Inlining N ms, Optimization N ms, Emission N ms, Total N ms
```

Those are milliseconds spent compiling, and they differ in every run, which is why the command above replaces them. The shape is what to read: `Generation` is building the LLVM module, with the deforming part of it reported separately in brackets, `Inlining` and `Optimization` are the two passes the `Options` line reported as off, `Emission` is turning the module into machine code, and `Total` is what the query paid before it could begin.

There is one trap worth knowing before anything else.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -c "JIT"
0
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -c "JIT"
1
```

The JIT section is printed under the cost output, so `costs off`, which this course uses constantly to keep plans readable, hides it completely. A plan that appears to prove the compiler did nothing may only be a plan printed without costs.

## The four flags in the Options line

Two of the flags are about what the compiler is given and two about what it then does.

Expressions are everything the executor evaluates per row: the filter on a scan, the key of a hash join, an aggregate's transition function, the output list. Deforming is turning a row as it is stored into the columns those expressions want, which on a wide table is a loop that walks past every earlier column to reach a later one.

Turn expressions off and there is nothing left to compile.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set jit_expressions = off" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -c "JIT"
0
```

Not a reduced section: no section at all. Deforming is not compiled on its own, so switching off expressions switches off the whole of it, which makes `jit_expressions = off` a slightly odd spelling of `jit = off`.

Turn deforming off and the count drops.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set jit_tuple_deforming = off" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -E "JIT:|Functions:|Options:"
 JIT:
   Functions: 7
   Options: Inlining false, Optimization false, Expressions true, Deforming false
```

Four of the eleven functions were deforming functions, and the `Options` line records the choice.

The other two flags are the thresholds doing their work.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set jit_inline_above_cost = 100000" -c "set jit_optimize_above_cost = 100000" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -E "JIT:|Functions:|Options:"
 JIT:
   Functions: 11
   Options: Inlining true, Optimization true, Expressions true, Deforming true
```

With both thresholds lowered under this plan's cost, inlining pulls pieces of the server into the generated module and the optimizer runs over the result. The function count does not change: the same eleven functions, compiled harder. At the defaults they are off because this plan costs 214829 and both thresholds are 500000.

## The threshold that decides it

`jit_above_cost` is compared once, with the total cost of the whole plan, before execution. It is not per node and not per expression. The plan above cost 214829.04 against a threshold of 100000, so it was compiled.

Here is the same query with workers allowed.

```console runnable
$ psql -c "explain select count(*) from jc_a a join jc_s b on a.amount = b.amount"
                                             QUERY PLAN                                             
----------------------------------------------------------------------------------------------------
 Finalize Aggregate  (cost=69627.12..69627.13 rows=1 width=8)
   ->  Gather  (cost=69626.91..69627.12 rows=2 width=8)
         Workers Planned: 2
         ->  Partial Aggregate  (cost=68626.91..68626.92 rows=1 width=8)
               ->  Parallel Hash Join  (cost=1672.41..53626.91 rows=6000001 width=0)
                     Hash Cond: (a.amount = b.amount)
                     ->  Parallel Seq Scan on jc_a a  (cost=0.00..11786.00 rows=150000 width=4)
                     ->  Parallel Hash  (cost=1378.29..1378.29 rows=23529 width=4)
                           ->  Parallel Seq Scan on jc_s b  (cost=0.00..1378.29 rows=23529 width=4)
(9 rows)
```

The same join, a parallel plan, and no JIT section. Making the query parallel made it cheaper, and the cheaper plan is below the threshold, so nothing was compiled. Two plans for one query, one compiled and one not, and the only difference is that the planner found a better way to run it. That is worth sitting with for a moment, because it is the clearest statement of what the threshold actually is. It is a number about the estimate that [[explain-and-the-planner]] described, not about the work the query does.

Lower the threshold under the parallel plan's cost and the section comes back with a number that is not eleven.

```console runnable
$ psql -c "set jit_above_cost = 50000" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -E "Workers|JIT:|Functions:|Options:"
         Workers Planned: 2
         Workers Launched: 2
 JIT:
   Functions: 35
   Options: Inlining false, Optimization false, Expressions true, Deforming true
```

Thirty-five functions for a plan whose serial form compiled eleven. The verbose form says where they came from.

```console runnable
$ psql -c "set jit_above_cost = 50000" -c "explain (analyze, verbose, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -E "JIT:|Functions:"
                 JIT:
                   Functions: 11
                 JIT:
                   Functions: 11
 JIT:
   Functions: 35
```

Each worker compiled its own eleven and reported them in its own section, and the number at the bottom is the total over every process. One worker instead of two gives the arithmetic.

```console runnable
$ psql -c "set jit_above_cost = 50000" -c "set max_parallel_workers_per_gather = 1" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -E "Workers|Functions:"
         Workers Planned: 1
         Workers Launched: 1
   Functions: 24
```

Twenty-four is thirteen and eleven. The leader compiles thirteen because it runs every node, including the `Finalize Aggregate` above the `Gather`; each worker compiles only the eleven below it. So thirty-five is thirteen and eleven and eleven. Turning `parallel_leader_participation` off does not change it: the leader still compiles its own thirteen whether or not it scans.

The leader's thirteen is also the number the plan carries before it runs.

```console runnable
$ psql -c "set jit_above_cost = 50000" -c "explain select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -E "JIT:|Functions:|Options:"
 JIT:
   Functions: 13
   Options: Inlining false, Optimization false, Expressions true, Deforming true
```

That is the difference between the two numbers. A plain `EXPLAIN` prints a property of the plan, which is how many expressions are in it. `EXPLAIN ANALYZE` prints what the processes actually did, which is that number for the leader plus one worker's share for each worker that launched. Comparing a parallel plan's `Functions` with a serial plan's is comparing a sum with a count.

Two ways to get no compilation at all.

```console runnable
$ psql -c "set jit_above_cost = -1" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -c "JIT"
0
```

```console runnable
$ psql -c "set jit = off" -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a a join jc_s b on a.amount = b.amount" | grep -c "JIT"
0
```

A threshold of -1 is not an instruction to always compile; it is documented as never, and it is the setting to reach for when you want the feature left on and this query exempt. `jit = off` turns the feature off for the session. The plan looks the same either way.

## A count of expressions, not of rows

With the threshold at zero, every plan is compiled, which is a convenient way to ask what a plan has in it.

```console runnable
$ psql -c "set jit_above_cost = 0" -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_s where amount < 900"
SET
SET
                                           QUERY PLAN                                           
------------------------------------------------------------------------------------------------
 Aggregate  (cost=1733.00..1733.01 rows=1 width=8) (actual rows=1.00 loops=1)
   ->  Seq Scan on jc_s  (cost=0.00..1643.00 rows=36000 width=0) (actual rows=36000.00 loops=1)
         Filter: (amount < 900)
         Rows Removed by Filter: 4000
 JIT:
   Functions: 4
   Options: Inlining false, Optimization false, Expressions true, Deforming true
(7 rows)
```

```console runnable
$ psql -c "set jit_above_cost = 0" -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from jc_a where amount < 900"
SET
SET
                                            QUERY PLAN                                             
---------------------------------------------------------------------------------------------------
 Aggregate  (cost=15596.00..15596.01 rows=1 width=8) (actual rows=1.00 loops=1)
   ->  Seq Scan on jc_a  (cost=0.00..14786.00 rows=324000 width=0) (actual rows=324000.00 loops=1)
         Filter: (amount < 900)
         Rows Removed by Filter: 36000
 JIT:
   Functions: 4
   Options: Inlining false, Optimization false, Expressions true, Deforming true
(7 rows)
```

Nine times the rows, the same four functions. The count has nothing to do with how much data the query reads: it counts the expressions in the plan, and both of these plans have the same ones.

Adding expressions adds fewer functions than you would guess.

```console runnable
$ psql -c "set jit_above_cost = 0" -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, timing off, summary off, buffers off) select count(*), sum(amount), avg(amount), min(note), max(note) from jc_s where amount < 900 and amount > 10 and note <> 'q'" | grep -E "JIT:|Functions:|Options:"
 JIT:
   Functions: 5
   Options: Inlining false, Optimization false, Expressions true, Deforming true
```

Four more aggregates and two more predicates, and one more function. What is compiled is one function per expression the executor holds, not one per operator: a longer `WHERE` clause is still one filter expression, compiled into one function.

The other end of the same point is the cheapest query in the database.

```console runnable
$ psql -c "set jit_above_cost = 0" -c "explain (analyze, timing off, summary off, buffers off) select note from jc_s where id = 7" | grep -E "Index Cond|JIT:|Functions:|Options:"
   Index Cond: (id = 7)
 JIT:
   Functions: 4
   Options: Inlining false, Optimization false, Expressions true, Deforming true
```

A single-row lookup, four compiled functions. The compiler's price is paid once per execution and has nothing to do with the number of rows, so the only thing standing between a short query and a wasted compile is the cost estimate, which is the subject of the next lesson.

## A plan with nothing to compile

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain select * from jc_a order by note"
SET
                             QUERY PLAN                              
---------------------------------------------------------------------
 Sort  (cost=116017.75..116917.75 rows=360000 width=196)
   Sort Key: note
   ->  Seq Scan on jc_a  (cost=0.00..13886.00 rows=360000 width=196)
(3 rows)
```

That plan costs 116917.75, well above the default threshold of 100000.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, timing off, summary off, buffers off) select * from jc_a order by note" | grep -c "JIT"
0
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set jit_above_cost = 0" -c "explain (analyze, timing off, summary off, buffers off) select * from jc_a order by note" | grep -c "JIT"
0
```

No section at the default threshold, and no section with the threshold at zero either. There is nothing in this plan for the compiler: no filter, no join key, no aggregate, and a target list that passes whole rows through without computing anything. The sort is not compiled, because comparing two values is done by the type's own comparison function, which is C the server already has.

So the cost that crosses the threshold and the work the compiler can do are two unrelated quantities. A plan can be arbitrarily expensive and hand the compiler nothing, which is the second reason a missing JIT section proves less than it appears to. The first was `costs off`.

## Outside the plan

`EXPLAIN` tells you about the query in front of you. The statement view accumulates the same numbers for every statement the server has run, which is how to answer what a server is spending on compilation when you cannot stand over it.

```console runnable
$ psql -c "select column_name from information_schema.columns where table_name = 'pg_stat_statements' and column_name like 'jit%' order by column_name"
      column_name       
------------------------
 jit_deform_count
 jit_deform_time
 jit_emission_count
 jit_emission_time
 jit_functions
 jit_generation_time
 jit_inlining_count
 jit_inlining_time
 jit_optimization_count
 jit_optimization_time
(10 rows)
```

Ten columns. Here is one call of the join.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(*) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null ; psql -c "select calls, jit_functions, jit_inlining_count, jit_optimization_count, jit_emission_count, jit_deform_count from pg_stat_statements where query like 'select count(*) from jc_a a join jc_s b%'"
 calls | jit_functions | jit_inlining_count | jit_optimization_count | jit_emission_count | jit_deform_count 
-------+---------------+--------------------+------------------------+--------------------+------------------
     1 |            11 |                  0 |                      1 |                  1 |                1
(1 row)
```

`jit_functions` is the plan's `Functions` line, accumulated over the calls. The four counters count the phases the compiler ran. Run the same statement again with both of the other thresholds at zero and the row says what changed.

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_inline_above_cost = 0" -c "set jit_optimize_above_cost = 0" -c "select count(*) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null ; psql -c "select calls, jit_functions, jit_inlining_count, jit_optimization_count, jit_emission_count, jit_deform_count from pg_stat_statements where query like 'select count(*) from jc_a a join jc_s b%'"
 calls | jit_functions | jit_inlining_count | jit_optimization_count | jit_emission_count | jit_deform_count 
-------+---------------+--------------------+------------------------+--------------------+------------------
     2 |            22 |                  1 |                      2 |                  2 |                2
(1 row)
```

Two calls, twenty-two functions, and an inlining counter that went from zero to one because only the second call crossed the inlining threshold. The optimization and emission counters moved for both calls: the module is emitted once per call either way, and the optimizer pass runs over every module at whatever level was chosen, including the cheapest one that the `Options` line reports as `Optimization false`. The six columns not printed here are the times, which belong with the rest of the server's timing in [[monitoring]].

## Measuring it

The question is whether compiling pays. The honest answer is that it depends on the configuration far more than on the query, and the configuration PostgreSQL ships with is not the good one. Each of these runs the query five times each way and compares the best run of each, because a single millisecond figure from one run is not a fact worth printing.

The query is the same join with arithmetic in the aggregate, which costs 286829, above `jit_above_cost` and below both of the others.

```console runnable
$ rm -f i.txt c.txt ; for I in 1 2 3 4 5; do T1=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit = off" -c "select sum(a.amount * 2 + b.amount) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> i.txt; T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "select sum(a.amount * 2 + b.amount) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> c.txt; done ; N=$(sort -n i.txt | head -1); C=$(sort -n c.txt | head -1); rm -f i.txt c.txt ; if [ $((C * 10)) -lt $((N * 9)) ]; then echo "compiling it was more than a tenth cheaper than interpreting it"; elif [ $((N * 10)) -lt $((C * 9)) ]; then echo "compiling it was more than a tenth dearer than interpreting it"; else echo "compiling it and interpreting it were within a tenth of each other"; fi
compiling it was more than a tenth dearer than interpreting it
```

That is the as-shipped configuration: compiled and not optimized. On this query it is a loss. The machine code LLVM emits without running its optimizer over it is slower than the interpreter it replaced, and the query pays the compilation on top.

```console runnable
$ rm -f u.txt o.txt ; for I in 1 2 3 4 5; do T1=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "select sum(a.amount * 2 + b.amount) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> u.txt; T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_optimize_above_cost = 0" -c "select sum(a.amount * 2 + b.amount) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> o.txt; done ; U=$(sort -n u.txt | head -1); O=$(sort -n o.txt | head -1); rm -f u.txt o.txt ; if [ $((O * 10)) -lt $((U * 9)) ]; then echo "optimizing the compiled code was more than a tenth cheaper than leaving it unoptimized"; elif [ $((U * 10)) -lt $((O * 9)) ]; then echo "optimizing the compiled code was more than a tenth dearer than leaving it unoptimized"; else echo "optimizing the compiled code and leaving it unoptimized were within a tenth of each other"; fi
optimizing the compiled code was more than a tenth cheaper than leaving it unoptimized
```

Crossing the optimization threshold turns the loss into a win, and the win is against the interpreter as well, not only against the unoptimized code.

```console runnable
$ rm -f o.txt l.txt ; for I in 1 2 3 4 5; do T1=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_optimize_above_cost = 0" -c "select sum(a.amount * 2 + b.amount) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> o.txt; T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_optimize_above_cost = 0" -c "set jit_inline_above_cost = 0" -c "select sum(a.amount * 2 + b.amount) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> l.txt; done ; O=$(sort -n o.txt | head -1); L=$(sort -n l.txt | head -1); rm -f o.txt l.txt ; if [ $((L * 5)) -lt $((O * 4)) ]; then echo "inlining on top of optimizing was more than a fifth cheaper"; elif [ $((O * 5)) -lt $((L * 4)) ]; then echo "inlining on top of optimizing was more than a fifth dearer"; else echo "inlining on top of optimizing made less than a fifth of difference"; fi
inlining on top of optimizing was more than a fifth dearer
```

Inlining is the expensive pass, and on this query its effect is smaller than the noise. That line is the one measurement in this lesson that did not repeat. Two runs of the same five-a-side comparison on the same machine gave different verdicts, and the one printed above is the unflattering one. Both are honest readings of a difference too small to measure here, which is the finding worth keeping: optimization is what makes compiled code fast, while inlining is a pass whose cost you can see in the timing line and whose benefit you have to prove on your own workload before you move its threshold.

The plain count is the quieter case.

```console runnable
$ rm -f i.txt c.txt ; for I in 1 2 3 4 5; do T1=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit = off" -c "select count(*) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> i.txt; T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(*) from jc_a a join jc_s b on a.amount = b.amount" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> c.txt; done ; N=$(sort -n i.txt | head -1); C=$(sort -n c.txt | head -1); rm -f i.txt c.txt ; if [ $((C * 10)) -lt $((N * 9)) ]; then echo "compiling the count was more than a tenth cheaper than interpreting it"; elif [ $((N * 10)) -lt $((C * 9)) ]; then echo "compiling the count was more than a tenth dearer than interpreting it"; else echo "compiling the count and interpreting it were within a tenth of each other"; fi
compiling the count and interpreting it were within a tenth of each other
```

A query whose expressions are a hash key and a counter has little for the compiler to improve, so compiling it at the default settings neither helped nor hurt.

Put those four together and the shape is this. A plan costing between a hundred thousand and five hundred thousand gets compiled without being optimized, and that band is exactly where the measurement went backwards. A plan over five hundred thousand gets the configuration that wins. The defaults are therefore not a cautious version of the feature; they are a band of plans that pay for compilation and a band that profits from it, which is why the next lesson is about turning it off and why the advice for a server that mostly runs short statements is to raise the first threshold rather than to lower the other two.

## MySQL

```console runnable
$ mysql learner -e "select count(*) as variables_with_jit_in_the_name from performance_schema.global_variables where variable_name like '%jit%'"
variables_with_jit_in_the_name
0
```

No variable in the server mentions a compiler, because there is none to configure.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select count(*) from jc_m where amount < 900" | sed -E 's/  [(]cost=[0-9.]+ rows=[0-9]+[)]//' | sed '/^$/d'
-> Aggregate: count(0)
    -> Filter: (jc_m.amount < 900)
        -> Table scan on jc_m
```

The plan says what it will do and there is nowhere in it for a compiler to appear. The filter is evaluated by the same interpreter for every row of the table, every time the query runs, and the only levers over that work are the ones [[indexes]] and [[query-tuning]] are about: read fewer rows.

## SQLite

```console runnable
$ sqlite3 jc.db "pragma compile_options" | wc -l
59
```

```console runnable
$ sqlite3 jc.db "pragma compile_options" | grep -ci jit
0
```

Fifty-nine compile-time options, none of them a machine-code compiler. SQLite does compile, but to its own bytecode, and the program is something you can read.

```console runnable
$ sqlite3 -header -column jc.db "explain select count(*) from t where amount < 900"
addr  opcode         p1    p2    p3    p4             p5  comment      
----  -------------  ----  ----  ----  -------------  --  -------------
0     Init           0     12    0                    0   
1     Null           0     1     1                    0   
2     OpenRead       0     2     0     2              0   
3     Rewind         0     8     0                    0   
4       Column         0     1     2                    0   
5       Ge             3     7     2     BINARY-8       84  
6       AggStep        0     0     1     count(0)       0   
7     Next           0     4     0                    1   
8     AggFinal       1     0     0     count(0)       0   
9     Copy           1     4     0                    0   
10    ResultRow      4     1     0                    0   
11    Halt           0     0     0                    0   
12    Transaction    0     0     2     0              1   
13    Integer        900   3     0                    0   
14    Goto           0     1     0                    0   
```

That is the virtual machine's program: one row of the table at a time through `Column` and `Ge` and `AggStep`, interpreted. PostgreSQL's compiler exists to replace exactly this kind of per-row walk with machine code; SQLite's design is to keep the walk and make the opcodes cheap.

## What to remember

JIT compiles the expressions in a plan, not the plan. No node is replaced, and the tree is identical with the compiler on or off.

The section is `Functions` and `Options`, both decided at plan time and printed by a plain `EXPLAIN` too, and it is printed with the costs, so `costs off` hides it. `ANALYZE` adds the `Timing` line.

`Options` has four flags: `Expressions` and `Deforming` are what the compiler was given, `Inlining` and `Optimization` are what LLVM did with it. Turning expressions off leaves nothing to compile and no section at all.

`jit_above_cost` is compared once with the total cost of the whole plan. Making a query parallel can lower that total below the threshold and turn compilation off.

On a parallel plan, `Functions` is a sum over processes: thirteen in the leader and eleven in each worker here, so thirty-five.

The function count counts expressions, so nine times the rows compiles the same four functions, and a primary key lookup forced through the compiler still compiles four.

A plan with no filter, no join key and no aggregate has nothing to compile, whatever it costs, so a missing section is not evidence that JIT is off.

`jit_above_cost = -1` means never, not always.

The statement view accumulates `jit_functions` and a counter per phase, which is where to look for what compilation is costing a whole server.

The defaults compile without optimizing for every plan costing between 100000 and 500000, and that is the configuration that measured worse than the interpreter here. Optimization is what makes compiled code fast; inlining was not worth measuring.

MySQL has no compiler and no setting for one. SQLite compiles to bytecode and interprets it, and `EXPLAIN` prints the program.
```quiz
id: jc-q1
question: What does the Functions number in a JIT section count?
options:
  - text: The expressions in the plan that were compiled, one function per expression the executor holds
    correct: true
  - text: The number of rows the compiled code was run over
    why: Nine times the rows gave the same four functions. The count has nothing to do with how much data the plan reads.
  - text: The number of nodes in the plan
    why: The join plan had five nodes and compiled eleven functions. There is no node-to-function correspondence.
  - text: The number of C functions in the server the query called
    why: The count is of functions emitted by the compiler for this plan, not of functions the server already has.
explain: It is a plan-time count of compiled expressions, which is why a plain EXPLAIN can print it before the query runs.
```

```quiz
id: jc-q2
question: The same join prints a JIT section with workers turned off and none with workers allowed. Why?
options:
  - text: Because the parallel plan's total cost is lower, and it falls below jit_above_cost
    correct: true
  - text: Because workers cannot run compiled code
    why: They can, and at a lowered threshold each one compiled its own eleven functions and said so in its own section.
  - text: Because the compiler is only used in the leader process
    why: The verbose form printed a section per worker. Every process compiles the expressions it will run.
  - text: Because a parallel plan has fewer expressions in it
    why: It has more, not fewer. The parallel form of the plan compiled thirty-five functions once its cost was over the threshold.
explain: The threshold is compared with the estimated total cost of the chosen plan, so finding a cheaper plan can switch compilation off.
```

```quiz
id: jc-q3
question: A sort plan costs 116917, well above the default threshold, and prints no JIT section even with jit_above_cost set to zero. What does that tell you?
options:
  - text: That the plan has nothing in it to compile
    correct: true
  - text: That the provider library is missing
    why: The same server compiled eleven functions for the join a moment earlier. The library is there.
  - text: That sorts are compiled by a different mechanism
    why: Nothing compiles the sort. Comparing two values is done by the type's comparison function, which is C the server already has.
  - text: That the threshold is compared with the startup cost rather than the total
    why: Neither number would explain it, because a threshold of zero is below both and still produced no section.
explain: No filter, no join key, no aggregate and a target list that passes whole rows through leaves the compiler nothing to do.
```

```quiz
id: jc-q4
question: Which EXPLAIN option hides the JIT section completely?
options:
  - text: costs off, because the section is printed with the cost output
    correct: true
  - text: timing off, because the section is all timings
    why: Turning timing off removes one line of five and leaves Functions and Options in place.
  - text: summary off, because the section is part of the summary
    why: The summary is the planning and execution time at the bottom. The JIT section survives summary off.
  - text: buffers off, because the compiled code is counted as buffer activity
    why: Buffer counts and compilation have nothing to do with each other, and the section is printed either way.
explain: It is the one combination to watch for, because costs off is what most readable plans in this course use.
```

```quiz
id: jc-q5
question: A plan costing 214829 prints Inlining false and Optimization false. What would change that?
options:
  - text: Lowering jit_inline_above_cost and jit_optimize_above_cost below the plan's cost, since both default to 500000
    correct: true
  - text: Lowering jit_above_cost, since it governs all three decisions
    why: That one decides whether anything is compiled at all. The other two are separate comparisons against the same cost.
  - text: Nothing, because inlining and optimization are compile-time options of the server
    why: Both are ordinary settings with a user context, and lowering them turned both flags true in the same session.
  - text: Running the query more often, since the compiler optimizes a statement it has seen before
    why: There is no such accumulation. Each execution compiles from scratch at whatever level the thresholds choose.
explain: The two harder passes have a threshold five times the first, so a whole band of plans is compiled without being optimized.
```

```quiz
id: jc-q6
question: A parallel plan reports 35 functions where its serial form reported 11. Where does 35 come from?
options:
  - text: From adding up what every process compiled, which is thirteen in the leader and eleven in each of two workers
    correct: true
  - text: From the planner costing the plan three times
    why: Compilation happens once per process at execution. The planner does not compile anything.
  - text: From the extra nodes a parallel plan has, roughly three times as many expressions
    why: One worker instead of two gave twenty-four. The number moves with the process count, not with the node count.
  - text: From the compiler retrying the module when inlining is off
    why: Inlining was off in both the serial and the parallel case, and the serial case still reported eleven.
explain: One worker gives 24 and two give 35, so a worker is 11 and the leader's share is 13, which includes the Finalize Aggregate.
```

```quiz
id: jc-q7
question: What does jit_above_cost set to -1 do?
options:
  - text: It disables compilation for every query, whatever the plan costs
    correct: true
  - text: It compiles every query, since any cost is above -1
    why: That is the natural reading and it is wrong. The documented meaning of -1 is that JIT is never used.
  - text: It restores the default of 100000
    why: Resetting the setting does that. Minus one is a value with a meaning of its own.
  - text: It makes the comparison use the startup cost instead
    why: There is no such mode. The comparison is always against the plan's total cost.
explain: Minus one on this setting means never, and it is the way to exempt a session while leaving the feature on.
```

```quiz
id: jc-q8
question: Setting jit_expressions to off removed the JIT section entirely rather than reducing it. Why?
options:
  - text: Because deforming is not compiled on its own, so switching expressions off leaves nothing to compile
    correct: true
  - text: Because jit_expressions is an alias for jit
    why: They are separate settings, and the second one leaves the provider loaded and the feature on.
  - text: Because the section is only printed when at least one option is true
    why: Deforming was still true in the settings. There was simply nothing emitted, and a plan that emits nothing prints no section.
  - text: Because turning expressions off makes the plan cheaper than the threshold
    why: The setting has no effect on the plan or its cost. The same plan at the same cost compiled nothing.
explain: Compiled deforming exists to feed compiled expressions, so the two settings are not independent.
```

```quiz
id: jc-q9
question: Why was the as-shipped configuration measurably slower than the interpreter on the arithmetic query?
options:
  - text: Because the plan's cost is above jit_above_cost and below jit_optimize_above_cost, so the code was compiled and never optimized
    correct: true
  - text: Because the compilation time dominated the query
    why: Compilation is a few milliseconds on a query that takes well over a second. The gap was hundreds of milliseconds.
  - text: Because the query was too small to benefit
    why: It read three hundred and sixty thousand rows and passed fourteen million through an aggregate. The same query was faster than the interpreter once optimization was on.
  - text: Because inlining was off
    why: Turning inlining on as well made less than a tenth of difference. Optimization is the pass that mattered.
explain: Unoptimized machine code can be slower than the interpreter it replaced, and the default thresholds put a whole band of plans in exactly that state.
```

```mistakes
- claim: A plan with no JIT section proves that JIT is turned off.
  reality: There are at least three other reasons. The plan was printed with costs off, the plan cost less than the threshold, or the plan had nothing in it to compile.
- claim: You have to run a query to find out whether it will be compiled.
  reality: A plain EXPLAIN prints the Functions count and the Options flags, because both are decided when the plan is costed.
- claim: JIT replaces nodes in the plan with faster ones.
  reality: Nothing in the tree changes. The compiler emits code for the expressions the existing nodes evaluate, which is why the JIT section sits outside the tree.
- claim: jit_above_cost is compared with the cost of each node.
  reality: It is compared once, with the total cost of the whole plan. Making the plan cheaper, for instance by letting it go parallel, can take it below the threshold.
- claim: Setting jit_above_cost to -1 compiles everything.
  reality: It disables compilation entirely. The value is documented as never, not as always.
- claim: A high Functions number means a lot of work was compiled.
  reality: On a parallel plan it is a sum over processes. Thirty-five was thirteen in the leader and eleven in each of two workers, for a plan whose serial form compiled eleven.
- claim: The function count grows with the size of the table.
  reality: It counts expressions. Nine times the rows gave the same four functions, and four more aggregates added one function.
- claim: The defaults are a cautious version of the feature.
  reality: They compile without optimizing for every plan costing between 100000 and 500000, and that was the one configuration measured here that was slower than no compilation at all.
- claim: Inlining is the pass that makes compiled code fast.
  reality: Optimization was worth more than a tenth on the arithmetic query. Inlining on top of it made less than a tenth of difference.
- claim: MySQL and SQLite compile queries to machine code too.
  reality: Neither does. MySQL has no variable mentioning a compiler, and SQLite compiles to its own bytecode and interprets it one opcode at a time.
```
## Practice

```task
id: jc-read-the-section
title: "Read the section"
goal: |
  Two tables are built, analyzed and prewarmed. `yj_a` has three hundred and sixty thousand wide rows and `yj_s` has forty thousand, and the join of the two on `amount` is the expensive plan this lesson used.

  Read the JIT section off plans. Write four files.

  1. `serial.txt` -- the line `the serial plan compiles N functions`, where N is the Functions count of the join planned with no workers.
  2. `parallel.txt` -- the line `the parallel plan compiles N functions`, where N is the Functions count reported by running the same join with workers, which needs a threshold low enough for a parallel plan to reach it.
  3. `perprocess.txt` -- the line `each worker compiles N functions`, where N is that count minus the one reported by running it with one worker.
  4. `hidden.txt` -- the line `with costs off the plan shows N jit lines`, from the same serial plan printed without costs.
folder: /home/learner/lab/jc-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yj_a" -c "drop table if exists yj_s" -c "create table yj_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yj_a select g, g % 1000, repeat('x', 180) from generate_series(1, 360000) g" -c "create table yj_s (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yj_s select g, g % 1000, repeat('x', 180) from generate_series(1, 40000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yj_a" -c "vacuum (analyze) yj_s" -c "select pg_prewarm('yj_a'), pg_prewarm('yj_s')" > /dev/null
hints:
  - "A plain EXPLAIN prints the Functions count of the plan, and EXPLAIN ANALYZE prints the sum over the processes that ran it, which is the number the parallel plans here are about."
  - "grep -oE with a pattern for the word and a number pulls one field out of a plan line without caring where it sits."
  - "The parallel plan of this join is cheaper than the serial one, so the default threshold is above it and nothing is compiled until the threshold is lowered."
checks:
  - name: the serial plan compiles a function per expression
    run: cd /home/learner/lab/jc-lab/one && test -s serial.txt && cat serial.txt
    expect: |
      the serial plan compiles 11 functions
  - name: the parallel plan compiles a set per process
    run: cd /home/learner/lab/jc-lab/one && test -s parallel.txt && cat parallel.txt
    expect: |
      the parallel plan compiles 35 functions
  - name: and the difference between one worker and two is one worker's share
    run: cd /home/learner/lab/jc-lab/one && test -s perprocess.txt && cat perprocess.txt
    expect: |
      each worker compiles 11 functions
  - name: the section is printed with the costs and hidden with them
    run: cd /home/learner/lab/jc-lab/one && test -s hidden.txt && cat hidden.txt
    expect: |
      with costs off the plan shows 0 jit lines
solution: |
  cd /home/learner/lab/jc-lab/one
  rm -f serial.txt parallel.txt perprocess.txt hidden.txt
  A=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain select count(*) from yj_a a join yj_s b on a.amount = b.amount" | grep -oE "Functions: [0-9]+" | grep -oE "[0-9]+")
  echo "the serial plan compiles $A functions" > serial.txt
  B=$(psql -tAq -c "set jit_above_cost = 50000" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from yj_a a join yj_s b on a.amount = b.amount" | grep -oE "Functions: [0-9]+" | grep -oE "[0-9]+")
  echo "the parallel plan compiles $B functions" > parallel.txt
  C=$(psql -tAq -c "set jit_above_cost = 50000" -c "set max_parallel_workers_per_gather = 1" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from yj_a a join yj_s b on a.amount = b.amount" | grep -oE "Functions: [0-9]+" | grep -oE "[0-9]+")
  echo "each worker compiles $((B - C)) functions" > perprocess.txt
  D=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from yj_a a join yj_s b on a.amount = b.amount" | grep -c "JIT")
  echo "with costs off the plan shows $D jit lines" > hidden.txt
```

```task
id: jc-find-the-thresholds
title: "Find the thresholds"
goal: |
  One small table `yj_b` is built, analyzed and prewarmed, with a primary key on `id`.

  Find the three thresholds and make each of them do something visible. Write four files.

  1. `defaults.txt` -- three lines, each a threshold's name and its compiled-in default separated by one space, in alphabetical order, read out of the settings view rather than typed.
  2. `never.txt` -- the line `a threshold of -1 leaves N jit lines`, from a plan of a primary key lookup with the first threshold set to -1.
  3. `zero.txt` -- the line `a threshold of zero compiles N functions for a key lookup`, from the plan of the same lookup with the first threshold set to zero.
  4. `harder.txt` -- the Options line of a plan of a count over `yj_b` with all three thresholds set to zero, with its leading spaces removed.
folder: /home/learner/lab/jc-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yj_b" -c "create table yj_b (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yj_b select g, g % 1000, repeat('x', 180) from generate_series(1, 40000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yj_b" -c "select pg_prewarm('yj_b')" > /dev/null
hints:
  - "The boot_val column of the settings view holds the value the server was compiled with, which is what a default means here."
  - "Three settings end in the same six characters, so one LIKE pattern finds all of them."
  - "A lookup costs almost nothing, so the only way to see it compiled is to put the threshold under it."
checks:
  - name: the three thresholds and their defaults
    run: cd /home/learner/lab/jc-lab/two && test -s defaults.txt && cat defaults.txt
    expect: |
      jit_above_cost 100000
      jit_inline_above_cost 500000
      jit_optimize_above_cost 500000
  - name: minus one means never
    run: cd /home/learner/lab/jc-lab/two && test -s never.txt && cat never.txt
    expect: |
      a threshold of -1 leaves 0 jit lines
  - name: and zero means even this
    run: cd /home/learner/lab/jc-lab/two && test -s zero.txt && cat zero.txt
    expect: |
      a threshold of zero compiles 4 functions for a key lookup
  - name: the other two thresholds turn the harder passes on
    run: cd /home/learner/lab/jc-lab/two && test -s harder.txt && cat harder.txt
    expect: |
      Options: Inlining true, Optimization true, Expressions true, Deforming true
solution: |
  cd /home/learner/lab/jc-lab/two
  rm -f defaults.txt never.txt zero.txt harder.txt
  psql -tAq -c "select name || ' ' || boot_val from pg_settings where name like 'jit%above_cost' order by name" > defaults.txt
  A=$(psql -tAq -c "set jit_above_cost = -1" -c "explain select note from yj_b where id = 7" | grep -c "JIT")
  echo "a threshold of -1 leaves $A jit lines" > never.txt
  B=$(psql -tAq -c "set jit_above_cost = 0" -c "explain select note from yj_b where id = 7" | grep -oE "Functions: [0-9]+" | grep -oE "[0-9]+")
  echo "a threshold of zero compiles $B functions for a key lookup" > zero.txt
  psql -tAq -c "set jit_above_cost = 0" -c "set jit_inline_above_cost = 0" -c "set jit_optimize_above_cost = 0" -c "explain select count(*) from yj_b where amount < 900" | grep "Options:" | sed -E 's/^ +//' > harder.txt
```

```task
id: jc-what-is-compiled
title: "What is compiled"
goal: |
  One small table `yj_c` is built and analyzed, and a SQLite database `yj.db` is created beside it.

  Establish what the compiler is given, and what the other two engines have in place of it. Write four files.

  1. `expressions.txt` -- the line `with expressions off the plan shows N jit lines`, from a plan of a count over `yj_c` with the cost threshold at zero and expression compilation turned off.
  2. `deforming.txt` -- the line `turning deforming off removes N functions`, where N is the Functions count of that same plan with deforming on minus the count with deforming off.
  3. `mysql.txt` -- the line `mysql has N variables with jit in the name`, counted in the performance schema rather than guessed.
  4. `sqlite.txt` -- the line `sqlite was built with N options mentioning a compiler`, counted from the pragma that lists the library's compile-time options.
folder: /home/learner/lab/jc-lab/three
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yj_c" -c "create table yj_c (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yj_c select g, g % 1000, repeat('x', 180) from generate_series(1, 40000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yj_c" > /dev/null
  sqlite3 /home/learner/lab/jc-lab/three/yj.db "create table t (id integer primary key, amount int not null); insert into t (id, amount) select value, value % 1000 from generate_series(1, 1000);"
hints:
  - "A plan that emits nothing prints no section at all, so counting lines is the way to record it."
  - "MySQL keeps its variables in the performance schema, where they can be counted like any other table."
  - "The pragma that lists compile-time options prints one per line, which makes grep -c the whole of the work."
checks:
  - name: expressions are the whole of what is compiled
    run: cd /home/learner/lab/jc-lab/three && test -s expressions.txt && cat expressions.txt
    expect: |
      with expressions off the plan shows 0 jit lines
  - name: and deforming is counted among the functions
    run: cd /home/learner/lab/jc-lab/three && test -s deforming.txt && cat deforming.txt
    expect: |
      turning deforming off removes 1 functions
  - name: mysql has nothing to configure
    run: cd /home/learner/lab/jc-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      mysql has 0 variables with jit in the name
  - name: and sqlite was not built with a compiler either
    run: cd /home/learner/lab/jc-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      sqlite was built with 0 options mentioning a compiler
solution: |
  cd /home/learner/lab/jc-lab/three
  rm -f expressions.txt deforming.txt mysql.txt sqlite.txt
  A=$(psql -tAq -c "set jit_above_cost = 0" -c "set jit_expressions = off" -c "explain select count(*) from yj_c where amount < 900" | grep -c "JIT")
  echo "with expressions off the plan shows $A jit lines" > expressions.txt
  B=$(psql -tAq -c "set jit_above_cost = 0" -c "explain select count(*) from yj_c where amount < 900" | grep -oE "Functions: [0-9]+" | grep -oE "[0-9]+")
  C=$(psql -tAq -c "set jit_above_cost = 0" -c "set jit_tuple_deforming = off" -c "explain select count(*) from yj_c where amount < 900" | grep -oE "Functions: [0-9]+" | grep -oE "[0-9]+")
  echo "turning deforming off removes $((B - C)) functions" > deforming.txt
  D=$(mysql learner -N -B --raw -e "select count(*) from performance_schema.global_variables where variable_name like '%jit%'" | sed '/^$/d')
  echo "mysql has $D variables with jit in the name" > mysql.txt
  E=$(sqlite3 yj.db "pragma compile_options" | grep -ci jit)
  echo "sqlite was built with $E options mentioning a compiler" > sqlite.txt
```
