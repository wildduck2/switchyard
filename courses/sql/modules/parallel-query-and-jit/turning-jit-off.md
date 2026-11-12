---
id: turning-jit-off
title: "Turning JIT off"
summary: "Why the compiler runs again on every execution, what it costs a server of short statements, which of the four settings to move, and the five places a decision about it can live."
minutes: 45
objectives:
  - Show that compilation happens per execution and is never cached
  - Measure what the compiler costs a statement too small to profit from it
  - Choose between turning JIT off and raising the cost threshold
  - Put a setting in a session, a transaction, a function, a role or the server
  - Find the statements on a server that are paying for compilation
---

The previous lesson ended on a measurement that is awkward for a feature that is on by default. A plan costing between a hundred thousand and five hundred thousand is compiled and never optimized, and on this machine that configuration lost to the interpreter it replaced. This lesson is the other half of that: what the compiler costs when it cannot win, which of the four settings to move, and the five places a decision about it can live.

Start from what the server ships.

```console runnable
$ psql -c "select name, setting, boot_val from pg_settings where name in ('jit','jit_above_cost','jit_optimize_above_cost','jit_inline_above_cost') order by name"
          name           | setting | boot_val 
-------------------------+---------+----------
 jit                     | on      | on
 jit_above_cost          | 100000  | 100000
 jit_inline_above_cost   | 500000  | 500000
 jit_optimize_above_cost | 500000  | 500000
(4 rows)
```

Four numbers, and only the first of them decides whether anything happens at all. The thing to keep in mind through the rest of the lesson is that `jit` is a switch and `jit_above_cost` is a distance, and that turning the feature off and moving it out of reach are different operations with different consequences.

## The compiler runs again every time

The first thing to establish is that compilation is not cached. A plan can be reused, a prepared statement can be planned once and executed many times, and the generated machine code is thrown away at the end of each execution and generated again for the next one.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set max_parallel_workers_per_gather = 0" -c "prepare p as select count(*) from tj_a a join tj_s b on a.amount = b.amount" -c "execute p" -c "execute p" -c "execute p" -c "execute p" -c "execute p" > /dev/null ; psql -c "select calls, jit_functions, jit_emission_count, jit_optimization_count, jit_inlining_count from pg_stat_statements where query like '%from tj_a a join tj_s b%'"
 calls | jit_functions | jit_emission_count | jit_optimization_count | jit_inlining_count 
-------+---------------+--------------------+------------------------+--------------------
     5 |            55 |                  5 |                      5 |                  0
(1 row)
```

Five executions of one prepared statement, fifty-five functions, five emissions. Eleven functions per execution, which is the number the previous lesson measured for this plan from a single run. The statement was planned once, since that is what `PREPARE` is for, and compiled five times.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit = off" -c "prepare p as select count(*) from tj_a a join tj_s b on a.amount = b.amount" -c "execute p" -c "execute p" -c "execute p" -c "execute p" -c "execute p" > /dev/null ; psql -c "select calls, jit_functions, jit_emission_count from pg_stat_statements where query like '%from tj_a a join tj_s b%'"
 calls | jit_functions | jit_emission_count 
-------+---------------+--------------------
     5 |             0 |                  0
(1 row)
```

The same five executions with the compiler off record no functions at all, which is how to read that first row: the fifty-five is not an accounting artifact, it is five separate pieces of work.

That is the fact the rest of the lesson rests on. The compiler's price is per execution, and what you get for it is per row. A statement that touches a great many rows can pay it once and come out ahead. A statement that touches a few rows cannot, and executing it more often does not help, because every execution pays again.

## What it costs a statement that cannot profit

A primary key lookup is the clearest case of a statement that has nothing to gain. At the default threshold it is never compiled, because its estimate is nowhere near a hundred thousand, so to see what compilation would cost it the threshold has to be taken out of the way.

```console runnable
$ psql -c "set jit_above_cost = 0" -c "explain select amount from tj_a where id = 7"
SET
                                   QUERY PLAN                                    
---------------------------------------------------------------------------------
 Index Scan using tj_a_pkey on tj_a  (cost=0.42..8.44 rows=1 width=4)
   Index Cond: (id = 7)
 JIT:
   Functions: 4
   Options: Inlining false, Optimization false, Expressions true, Deforming true
(5 rows)
```

A cost of just over eight, a threshold of zero, and four functions compiled to fetch one row. This plan is the shape of most statements on most transactional databases, and the only reason you would ever see this section on one is that somebody moved the threshold.

Somebody does. The settings that look like performance settings get lowered by people reading a tuning article, and `jit_above_cost = 0` is the most popular way to find out what JIT does. So measure it. Fifty lookups, each a different row.

```console runnable
$ seq 1 50 | awk '{print "select amount from tj_a where id = " $1 * 7 ";"}' > fifty.sql ; wc -l fifty.sql ; head -2 fifty.sql
50 fifty.sql
select amount from tj_a where id = 7;
select amount from tj_a where id = 14;
```

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set jit_above_cost = 0" -f fifty.sql > /dev/null ; psql -c "select calls, jit_functions, jit_emission_count from pg_stat_statements where query like 'select amount from tj_a where id%'"
 calls | jit_functions | jit_emission_count 
-------+---------------+--------------------
    50 |           200 |                 50
(1 row)
```

Fifty calls, two hundred functions, fifty emissions. Four functions per call, compiled and emitted and thrown away fifty times for fifty rows.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set jit = off" -f fifty.sql > /dev/null ; psql -c "select calls, jit_functions, jit_emission_count from pg_stat_statements where query like 'select amount from tj_a where id%'"
 calls | jit_functions | jit_emission_count 
-------+---------------+--------------------
    50 |             0 |                  0
(1 row)
```

The same fifty with the compiler off, and the counters stay at zero. Now the stopwatch, five runs each way and the best of each, because a single millisecond figure from one run is not a fact worth printing.

```console runnable
$ rm -f on.txt off.txt ; for I in 1 2 3 4 5; do T1=$(date +%s%N); psql -q -c "set jit_above_cost = 0" -f fifty.sql > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> on.txt; T3=$(date +%s%N); psql -q -c "set jit = off" -f fifty.sql > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> off.txt; done ; C=$(sort -n on.txt | head -1); N=$(sort -n off.txt | head -1); rm -f on.txt off.txt ; if [ $((N * 2)) -lt $C ]; then echo "the fifty lookups cost more than twice as much with the compiler on"; elif [ $((C * 2)) -lt $N ]; then echo "the fifty lookups cost more than twice as much with the compiler off"; else echo "the fifty lookups cost about the same either way"; fi
the fifty lookups cost more than twice as much with the compiler on
```

That is the whole argument against a low threshold, and it is worth being precise about what the measurement includes. Each of those runs starts a `psql`, connects, runs fifty statements and exits, so the figure carries the connection as well. The difference between the two sides is nothing but LLVM, and it is several times the cost of the work the statements were asked to do.

## Off, or further away

So the feature has a band where it loses and a band where it wins, and you have two ways to keep a server out of the first band. The first is `jit = off`, which turns it off for everything. The second is to move `jit_above_cost` up until only the plans that can profit reach it, and to bring the other two thresholds down with it so that anything compiled is also optimized.

The second needs a plan big enough to be worth it. A self join of the eighty megabyte table against itself does nicely.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain select count(*) from tj_a a join tj_a b on a.amount = b.amount" | head -6
SET
                                   QUERY PLAN                                    
---------------------------------------------------------------------------------
 Aggregate  (cost=1820800.18..1820800.19 rows=1 width=8)
   ->  Hash Join  (cost=19793.00..1496800.14 rows=129600014 width=0)
         Hash Cond: (a.amount = b.amount)
```

One million eight hundred and twenty thousand, which is comfortably past anything a transactional statement will produce by accident. Set all three thresholds to a million and look at what that plan gets.

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_above_cost = 1000000" -c "set jit_optimize_above_cost = 1000000" -c "set jit_inline_above_cost = 1000000" -c "explain select count(*) from tj_a a join tj_a b on a.amount = b.amount" | grep -E "JIT|Functions|Options"
 JIT:
   Functions: 11
   Options: Inlining true, Optimization true, Expressions true, Deforming true
```

Eleven functions, inlined and optimized, which is the configuration the previous lesson measured as the one that wins. And the query from that lesson, the one costing two hundred and eighty-six thousand that was compiled and not optimized and lost to the interpreter, now gets nothing.

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_above_cost = 1000000" -c "explain select sum(a.amount * 2 + b.amount) from tj_a a join tj_s b on a.amount = b.amount" | grep -c "JIT"
0
```

No JIT section, because its estimate no longer reaches the threshold. That is the trade in one line: the plans in the losing band go back to being interpreted, and the plans far above it keep the compiler and get the passes that make it pay.

```console runnable
$ rm -f d.txt r.txt ; for I in 1 2 3 4 5; do T1=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "select sum(a.amount * 2 + b.amount) from tj_a a join tj_s b on a.amount = b.amount" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> d.txt; T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_above_cost = 1000000" -c "select sum(a.amount * 2 + b.amount) from tj_a a join tj_s b on a.amount = b.amount" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> r.txt; done ; D=$(sort -n d.txt | head -1); R=$(sort -n r.txt | head -1); rm -f d.txt r.txt ; if [ $((R * 10)) -lt $((D * 9)) ]; then echo "raising the threshold above this plan was more than a tenth cheaper than the defaults"; elif [ $((D * 10)) -lt $((R * 9)) ]; then echo "raising the threshold above this plan was more than a tenth dearer than the defaults"; else echo "raising the threshold above this plan and the defaults were within a tenth of each other"; fi
raising the threshold above this plan was more than a tenth cheaper than the defaults
```

More than a tenth, on a single query, from one setting. Compare that with the blunt instrument.

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit = off" -c "explain select count(*) from tj_a a join tj_a b on a.amount = b.amount" | grep -c "JIT"
0
```

`jit = off` gets the same result on the small query and gives up the big one as well. On a database that is only ever transactional that is a perfectly good answer and it is one fewer number to explain. On a database that runs reports at night it throws away the case the feature exists for, which is why the raised threshold is usually the better shape: it is the same protection with an exception for the plans that earn it.

## The same decision in five places

Whichever of the two you pick, the next question is where to put it, and there are five answers that stack. The narrowest first.

```console runnable
$ psql -c "show jit" -c "set jit = off" -c "show jit"
 jit 
-----
 on
(1 row)

SET
 jit 
-----
 off
(1 row)
```

A `SET` lasts for the session and affects every statement after it. That is the right place for a one-off, for a report you are about to run by hand, and for finding out what a statement does without it.

```console runnable
$ psql -c "begin" -c "set local jit = off" -c "show jit" -c "commit" -c "show jit"
BEGIN
SET
 jit 
-----
 off
(1 row)

COMMIT
 jit 
-----
 on
(1 row)
```

`SET LOCAL` lasts until the end of the transaction. The value is back to `on` after the `COMMIT` without anybody resetting it, which makes it the right thing to put in front of one statement inside a transaction that also contains others. This is the form to reach for when the statement you want to protect is in a block of application code, since it cannot leak into the next statement that borrows the same pooled connection, which is the usual way a session setting outlives its purpose. There is more about that in [[from-application-code]].

```console runnable
$ psql -q -c "create or replace function tj_off() returns bigint language sql set jit = off as 'select count(*) from tj_a a join tj_s b on a.amount = b.amount'" -c "create or replace function tj_on() returns bigint language sql as 'select count(*) from tj_a a join tj_s b on a.amount = b.amount'" ; psql -c "select proname, proconfig from pg_proc where proname in ('tj_off','tj_on') order by proname"
 proname | proconfig 
---------+-----------
 tj_off  | {jit=off}
 tj_on   | 
(2 rows)
```

A function can carry its own settings. The `SET` clause on a function definition is recorded in `proconfig` in the catalog, and it applies while the function body runs and is undone when it returns. A function with such a clause is also a function the planner will not inline, which the plan of a call makes visible.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain select tj_off()"
SET
                QUERY PLAN                
------------------------------------------
 Result  (cost=0.00..0.26 rows=1 width=8)
(1 row)
```

The call plans as a bare `Result` costing a quarter of a unit, so the join inside the function is not part of this plan at all. It is a separate statement, planned and compiled on its own, which is exactly why a setting attached to the function reaches it. The statement view can be made to show those nested statements, and with that turned on the two functions can be compared.

```console runnable
$ psql -q -c "set pg_stat_statements.track = 'all'" -c "select pg_stat_statements_reset()" -c "set max_parallel_workers_per_gather = 0" -c "select tj_off()" -c "select tj_on()" > /dev/null ; psql -c "set pg_stat_statements.track = 'all'" -c "select substring(query for 44) as q, calls, jit_functions from pg_stat_statements where query like '%tj_a a join tj_s b%' order by 1"
SET
                      q                       | calls | jit_functions 
----------------------------------------------+-------+---------------
 select count(*) from tj_a a join tj_s b on a |     2 |            11
(1 row)
```

One normalized statement, two calls, eleven functions. Both functions ran the same query and only one of them compiled it. That is the function's setting doing its job, and it is the narrowest durable place to put this decision: not the session, not the transaction, but the one piece of SQL you know is expensive to compile and cheap to run. [[functions-and-procedures]] has the rest of what that clause can carry.

```console runnable
$ psql -q -c "alter role learner set jit_above_cost = 1000000" ; psql -c "select setdatabase = 0 as all_databases, setconfig from pg_db_role_setting s join pg_roles r on r.oid = s.setrole where r.rolname = 'learner'" -c "show jit_above_cost"
 all_databases |        setconfig         
---------------+--------------------------
 t             | {jit_above_cost=1000000}
(1 row)

 jit_above_cost 
----------------
 1e+06
(1 row)
```

A role setting is written into the catalog and applied when a session connects, so the new `psql` above already has it. A million shows up as `1e+06` because `SHOW` prints a floating point setting the way the server stores it, which is worth recognising before you go looking for a bug.

```console runnable
$ psql -q -c "alter role learner reset jit_above_cost" ; psql -c "select count(*) as rows_left from pg_db_role_setting s join pg_roles r on r.oid = s.setrole where r.rolname = 'learner'"
 rows_left 
-----------
         0
(1 row)
```

A reset removes the row. Between a role and a database there is a choice of which the workload belongs to, and [[configuration]] draws that out; the short version is that a reporting role gets the setting on the role and a reporting database gets it on the database.

```console runnable
$ psql -q -c "alter system set jit_above_cost = 1000000" -c "select pg_reload_conf()" > /dev/null ; sudo grep jit /var/lib/postgresql/18/main/postgresql.auto.conf ; psql -c "select name, setting, source, pending_restart from pg_settings where name = 'jit_above_cost'"
jit_above_cost = '1000000'
      name      | setting |       source       | pending_restart 
----------------+---------+--------------------+-----------------
 jit_above_cost | 1e+06   | configuration file | f
(1 row)
```

`ALTER SYSTEM` writes the value into `postgresql.auto.conf` in the data directory, which the server owns and which should not be edited by hand. After a reload the source column says it came from a configuration file rather than from the default, and `pending_restart` is false because all four of these settings are in the `user` context and need nothing more than a reload.

```console runnable
$ psql -q -c "alter system reset jit_above_cost" -c "select pg_reload_conf()" > /dev/null ; psql -c "select name, setting, source from pg_settings where name = 'jit_above_cost'"
      name      | setting | source  
----------------+---------+---------
 jit_above_cost | 100000  | default
(1 row)
```

And a reset takes the line back out. Five places, then, from narrowest to widest: the transaction, the function, the session, the role or database, and the server. A decision about JIT belongs in the narrowest one that covers the statements you meant.

## Finding what is paying for it

None of that tells you which statements on a running server are spending their time in the compiler. The statement view does, and the previous lesson counted its JIT columns.

```console runnable
$ psql -c "select count(*) as columns_with_jit from information_schema.columns where table_name = 'pg_stat_statements' and column_name like 'jit%'"
 columns_with_jit 
------------------
               10
(1 row)
```

Ten columns, which is more instrumentation than the feature usually gets credit for. Five of them are counters and five are times, and the counter columns are the ones to sort by when you want to know how often rather than how long. Here is the question that matters, asked of a server that has run two things: one large aggregate, and fifty lookups with the threshold on the floor.

```console runnable
$ psql -q -c "set pg_stat_statements.track = 'top'" -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set max_parallel_workers_per_gather = 0" -c "select sum(a.amount * 2 + b.amount) from tj_a a join tj_s b on a.amount = b.amount" > /dev/null ; psql -q -c "set jit_above_cost = 0" -f fifty.sql > /dev/null ; psql -c "select substring(query for 46) as q, calls, jit_functions, round(jit_functions::numeric / calls, 1) as per_call from pg_stat_statements where jit_functions > 0 order by jit_generation_time desc"
                       q                        | calls | jit_functions | per_call 
------------------------------------------------+-------+---------------+----------
 select amount from tj_a where id = $1          |    50 |           200 |      4.0
 select sum(a.amount * $1 + b.amount) from tj_a |     1 |            13 |     13.0
(2 rows)
```

The statement at the top of that list by generation time is the lookup, not the aggregate, and the last column says why: four functions per call, fifty times over, against thirteen functions paid once. That is the shape to look for on a real server. A statement with a high total and a small number of functions per call is a statement the compiler is probably helping. A statement with four functions per call and a call count in the thousands is a statement that is paying the compiler to do nothing, and it will not show up as a slow query because each call is only a millisecond or two worse than it should be. [[monitoring]] has the rest of what that view records, and [[query-tuning]] has what to do with the statements it finds.

## The setting that looks like the one you want

Two of the ten settings sound like finer-grained ways to turn the feature down. Only one of them is.

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_expressions = off" -c "explain select count(*) from tj_a a join tj_s b on a.amount = b.amount" | grep -c "JIT"
0
```

`jit_expressions = off` leaves no JIT section at all, because expressions are the whole of what the compiler is given. It is `jit = off` spelled in a way that nobody reading your configuration file will understand, and it has one additional disadvantage, which is that `jit` is the setting everybody greps for.

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set jit_tuple_deforming = off" -c "explain select count(*) from tj_a a join tj_s b on a.amount = b.amount" | grep -E "Functions|Options"
   Functions: 7
   Options: Inlining false, Optimization false, Expressions true, Deforming false
```

`jit_tuple_deforming = off` is the one that does something smaller. The section is still there, with four of the eleven functions gone and the flag recording the choice. It is a real knob, for a workload where the expressions are worth compiling and the rows are narrow enough that deforming them is not, and it is also the most obscure setting in this module. If you cannot say why you set it, do not.

## MySQL

There is nothing to turn off, which is a shorter section than it sounds, because the absence is visible in the same place the PostgreSQL columns were.

```console runnable
$ mysql learner -e "select count(*) as digest_columns from information_schema.columns where table_schema = 'performance_schema' and table_name = 'events_statements_summary_by_digest'" ; mysql learner -e "select count(*) as columns_with_jit from information_schema.columns where table_schema = 'performance_schema' and table_name = 'events_statements_summary_by_digest' and column_name like '%jit%'"
digest_columns
39
columns_with_jit
0
```

Thirty-nine columns in the per statement summary table and none of them mentions a compiler, against ten in PostgreSQL's. MySQL interprets every expression in every row of every statement, which is a consistent and predictable cost: no band where it loses, no threshold to raise, and no statement that is slower than it needs to be because an estimate was high. The other side of the same coin is that there is nothing to turn on when a query would have profited.

## SQLite

SQLite has a compiler, but not that kind. It compiles SQL into bytecode for its own virtual machine, which `EXPLAIN` prints, and it interprets that bytecode a row at a time. There is no machine code and no pragma to ask for any.

```console runnable
$ sqlite3 -header tj.db "select (select count(*) from pragma_pragma_list) as pragmas, (select count(*) from pragma_pragma_list where name like '%jit%') as with_jit" ; sqlite3 -header tj.db "select name from pragma_pragma_list where name like '%compil%'"
pragmas|with_jit
66|0
name
compile_options
```

Sixty-six pragmas, none with `jit` in the name, and the one that mentions compiling is `compile_options`, which reports the options the library itself was built with. The honest comparison is that PostgreSQL's JIT exists to replace exactly the per-row interpreter loop that SQLite is built around, and that SQLite's answer to a query too slow to interpret is to read fewer rows.

## What to remember

Compilation happens per execution and is never cached. Five executions of one prepared statement compiled it five times.

What the compiler costs is per execution, and what it buys is per row, which is the whole reason the decision is made from the cost estimate.

A primary key lookup compiles four functions if the threshold lets it. Fifty of them compiled two hundred functions and cost more than twice as much as the same fifty with the compiler off.

`jit = off` turns the feature off for everything. Raising `jit_above_cost` keeps it for the plans that can profit, and the other two thresholds should come down to meet it so that anything compiled is also optimized.

Raising the threshold above the losing band was more than a tenth cheaper than the defaults on one query here, and it left the million unit plan compiled, inlined and optimized.

The decision can live in a transaction with `SET LOCAL`, in a function's own `SET` clause, in a session, in a role or a database, or in `postgresql.auto.conf` through `ALTER SYSTEM`. All four of these settings are in the `user` context, so none of them needs a restart.

A function with a `SET` clause is not inlined, so its body is a separate statement, which is why the clause reaches it and why the call plans as a bare `Result`.

`SHOW` prints a million as `1e+06`.

In the statement view, functions per call is the number to look at. Four per call across thousands of calls is a statement paying for nothing, and it will never appear as a slow query.

`jit_expressions = off` is `jit = off` written obscurely. `jit_tuple_deforming = off` is the only genuinely smaller setting, and it needs a reason.

MySQL has no compiler and nothing in its per statement summary about one. SQLite compiles to bytecode and interprets it, and none of its sixty-six pragmas asks for anything more.

```quiz
id: tj-q1
question: A prepared statement is planned once and executed five times. How many times is it compiled?
options:
  - text: Five times, because compilation happens per execution and the generated code is not kept
    correct: true
  - text: Once, with the plan
    why: The statement view recorded fifty-five functions for five executions of a plan that compiles eleven. Compilation is not part of planning.
  - text: Once per backend, and then reused by that backend
    why: All five executions were in one session and all five compiled. Nothing is cached between them.
  - text: It depends on whether the plan is generic or custom
    why: It does not. Both kinds of plan are compiled on every execution that crosses the threshold.
explain: The compiler's price is paid per execution, which is why executing a small statement more often makes the waste larger rather than amortizing it.
```

```quiz
id: tj-q2
question: Why can a primary key lookup never profit from compilation?
options:
  - text: Because the compiler is paid once per execution and repays itself per row, and the lookup has one row
    correct: true
  - text: Because index scans cannot be compiled
    why: They can. At a threshold of zero the lookup compiled four functions, one of them for the index condition.
  - text: Because the plan is too small to have any expressions in it
    why: It had four. The problem is not that there is nothing to compile but that there is nothing to repay the compiling.
  - text: Because the compiler needs statistics that a lookup does not collect
    why: Compilation does not use statistics. The decision uses the plan's cost estimate and nothing else.
explain: The cost estimate stands in for the number of rows, which is why the threshold is the only thing keeping the compiler away from short statements.
```

```quiz
id: tj-q3
question: Fifty lookups ran with jit_above_cost at zero and the statement view reported two hundred functions over fifty calls. What was the measured effect on the clock?
options:
  - text: The fifty cost more than twice as much as the same fifty with the compiler off
    correct: true
  - text: About the same, since four functions is a small amount of work
    why: Four functions is small and fifty emissions of them is not. The measurement was more than a factor of two.
  - text: Slightly cheaper, because the compiled code ran faster
    why: The compiled code does run faster, over one row, which cannot repay a compile and an emit.
  - text: Unmeasurable, because fifty statements are too fast to time
    why: Fifty statements and a connection were a hundred milliseconds with the compiler on and a quarter of that with it off.
explain: Both sides of that measurement include starting psql and connecting, so the gap between them is the compiler and nothing else.
```

```quiz
id: tj-q4
question: Someone lowers jit_above_cost to twenty thousand and leaves the other two thresholds at five hundred thousand. What have they done?
options:
  - text: Widened the band of plans that are compiled without being optimized
    correct: true
  - text: Made more plans compile and optimize
    why: Optimization has its own threshold. Lowering only the first one adds plans that compile and are never optimized.
  - text: Nothing, because the other two thresholds are what matter
    why: The first threshold decides whether anything happens at all, so lowering it changes which plans are compiled.
  - text: Turned the feature off for plans under five hundred thousand
    why: The opposite. Those plans now compile where before they did not.
explain: The losing band is the gap between the first threshold and the other two, so lowering the first one alone makes the band wider at the bottom.
```

```quiz
id: tj-q5
question: What is the value of jit after a transaction that ran SET LOCAL jit = off commits?
options:
  - text: Back to whatever it was before the transaction, with nothing to reset
    correct: true
  - text: Still off, until the session ends
    why: That is what a plain SET does. SET LOCAL is undone by the end of the transaction.
  - text: Still off, until another SET LOCAL changes it
    why: The value did not survive the COMMIT at all, which is the whole point of the form.
  - text: Undefined, because SET LOCAL is only for read-only transactions
    why: It works in any transaction and is the right form for one statement inside a longer one.
explain: That is why SET LOCAL is the form to use from pooled application connections, where a session setting would leak into whatever borrows the connection next.
```

```quiz
id: tj-q6
question: Why does a SET clause on a function definition affect the query inside the function body?
options:
  - text: Because a function with its own settings is not inlined, so its body is planned and compiled as a separate statement under those settings
    correct: true
  - text: Because the clause is applied to the calling statement as well
    why: It is not. It applies while the body runs and is undone when the function returns.
  - text: Because the planner rewrites the body with the setting baked in
    why: Nothing is baked in. The setting is in the catalog and is applied around each execution of the body.
  - text: Because function bodies are always compiled separately from their callers
    why: A SQL function without such a clause can be inlined into its caller, and then there is no separate statement for a setting to reach.
explain: The call plans as a bare Result, which is the visible sign that the real work is a separate statement with its own planning and its own compilation decision.
```

```quiz
id: tj-q7
question: In the statement view, which statement is paying most for compilation?
options:
  - text: The one with a small number of functions per call and a very large number of calls
    correct: true
  - text: The one with the largest total number of functions
    why: That can be either. The lookup had two hundred functions and the aggregate thirteen, and the lookup was the waste.
  - text: The one with the longest total execution time
    why: A long statement may be profiting from compilation. The ratio of functions to calls is what separates the two cases.
  - text: The one with the largest number of emissions in a single call
    why: There is one emission per execution, so that number is the call count again.
explain: Four functions per call across thousands of calls never shows up as a slow query, because each call is only a millisecond or two worse than it should be.
```

```quiz
id: tj-q8
question: What does jit_expressions = off do?
options:
  - text: The same as jit = off, since expressions are the whole of what is handed to the compiler
    correct: true
  - text: Leaves deforming compiled and turns off the rest
    why: Deforming is not compiled on its own. With expressions off the plan prints no JIT section at all.
  - text: Compiles the expressions but does not optimize them
    why: That is what the two higher thresholds control. This setting decides whether anything is handed over.
  - text: Turns off compilation only for expressions in the WHERE clause
    why: It covers every expression the executor evaluates, including join keys, aggregate transitions and the output list.
explain: It is jit = off written in a way nobody greps for, which is a good enough reason to prefer the obvious spelling.
```

```quiz
id: tj-q9
question: Which of the four JIT cost settings needs a server restart?
options:
  - text: None of them, since all four are in the user context and a reload is enough
    correct: true
  - text: All of them, because they are written into postgresql.auto.conf
    why: Where a value is written has nothing to do with whether it needs a restart. After the reload pending_restart was false.
  - text: Only jit, because it switches the feature
    why: It is settable in a session like the other three, which is also how a single report can be run without the compiler.
  - text: Only the two that name a compiler pass
    why: All four can be set by any session at any time. The one setting in this module that needs a restart is the provider.
explain: jit_provider is the one with a postmaster context, and it is the one setting here that cannot be changed without restarting.
```

```mistakes
- claim: A prepared statement is compiled once, with its plan.
  reality: Five executions of one prepared statement compiled it five times. Planning is cached and compilation is not.
- claim: Executing a small statement often amortizes the compilation.
  reality: There is nothing to amortize. Every execution generates, emits and discards the code again, which is why fifty lookups emitted fifty modules.
- claim: A transactional database does not need to think about JIT, because its queries are small.
  reality: Its queries are small in rows, not necessarily in estimate, and anybody who lowers the first threshold makes every lookup pay for a compile.
- claim: jit = off and raising jit_above_cost come to the same thing.
  reality: Off gives up the plans the feature exists for. A raised threshold keeps them and excludes the rest.
- claim: Lowering jit_above_cost makes more queries faster.
  reality: It adds plans to the band that is compiled and never optimized, which is the band that measured slower than the interpreter.
- claim: SET LOCAL has to be reset afterwards.
  reality: The end of the transaction resets it. That is the reason to prefer it from application code, where a plain SET outlives the statement that wanted it.
- claim: A setting on a function also applies to the statement that called it.
  reality: It applies while the body runs and is undone on return, and it reaches the body because a function with a SET clause is not inlined into its caller.
- claim: The statement view only records the statements an application sent.
  reality: With the tracking set to all it records nested statements too, which is the only way to see what a function body compiled.
- claim: A statement that compiles a lot of functions is the one to worry about.
  reality: Functions per call is the number that matters. Thirteen paid once is cheap and four paid fifty times is not.
- claim: Writing a setting with ALTER SYSTEM means the server has to be restarted.
  reality: A reload was enough for all four of these, and pg_settings said pending_restart was false. The restart is only needed for settings in the postmaster context, like jit_provider.
```

## Practice

```task
id: tj-per-execution
title: "Count the compilations"
goal: |
  One table `zt_a` is built, analyzed and prewarmed, with forty thousand wide rows and a primary key on `id`.

  Show that the compiler runs again on every execution. The statement view is reset before each measurement so that each file reports one piece of work. Write four files.

  1. `ratio.txt` -- the line `five executions compiled N times what one compiled`, where N is the functions recorded for five executions of a prepared lookup divided by the functions recorded for one, both with the first threshold on the floor.
  2. `off.txt` -- the line `with the compiler off five executions compiled N functions`, from the same five executions with the feature switched off.
  3. `emissions.txt` -- the line `fifty statements emitted N modules`, from a file of fifty lookups of fifty different rows, run with the threshold on the floor.
  4. `percall.txt` -- the line `each call compiled N functions`, where N is the functions of those fifty divided by the calls.
folder: /home/learner/lab/tj-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists zt_a" -c "create table zt_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into zt_a select g, g % 1000, repeat('x', 180) from generate_series(1, 40000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) zt_a" -c "select pg_prewarm('zt_a')" > /dev/null
hints:
  - "A lookup costs about eight units, so nothing is compiled until the first threshold is under it."
  - "The statement view keeps one row per normalized statement, so fifty lookups of different rows arrive as one row with fifty calls."
  - "Integer division in SQL is enough for both of the ratios here, since both divide exactly."
checks:
  - name: five executions are five compilations
    run: cd /home/learner/lab/tj-lab/one && test -s ratio.txt && cat ratio.txt
    expect: |
      five executions compiled 5 times what one compiled
  - name: and none at all with the feature off
    run: cd /home/learner/lab/tj-lab/one && test -s off.txt && cat off.txt
    expect: |
      with the compiler off five executions compiled 0 functions
  - name: one module emitted per execution
    run: cd /home/learner/lab/tj-lab/one && test -s emissions.txt && cat emissions.txt
    expect: |
      fifty statements emitted 50 modules
  - name: and the same four functions every time
    run: cd /home/learner/lab/tj-lab/one && test -s percall.txt && cat percall.txt
    expect: |
      each call compiled 4 functions
solution: |
  cd /home/learner/lab/tj-lab/one
  rm -f ratio.txt off.txt emissions.txt percall.txt fifty.sql
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set jit_above_cost = 0" -c "prepare q as select amount from zt_a where id = 7" -c "execute q" > /dev/null
  A=$(psql -tAq -c "select jit_functions from pg_stat_statements where query like '%from zt_a where id%'")
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set jit_above_cost = 0" -c "prepare q as select amount from zt_a where id = 7" -c "execute q" -c "execute q" -c "execute q" -c "execute q" -c "execute q" > /dev/null
  B=$(psql -tAq -c "select jit_functions from pg_stat_statements where query like '%from zt_a where id%'")
  echo "five executions compiled $((B / A)) times what one compiled" > ratio.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set jit = off" -c "prepare q as select amount from zt_a where id = 7" -c "execute q" -c "execute q" -c "execute q" -c "execute q" -c "execute q" > /dev/null
  C=$(psql -tAq -c "select jit_functions from pg_stat_statements where query like '%from zt_a where id%'")
  echo "with the compiler off five executions compiled $C functions" > off.txt
  seq 1 50 | awk '{print "select amount from zt_a where id = " $1 * 7 ";"}' > fifty.sql
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set jit_above_cost = 0" -f fifty.sql > /dev/null
  E=$(psql -tAq -c "select jit_emission_count from pg_stat_statements where query like 'select amount from zt_a where id%'")
  echo "fifty statements emitted $E modules" > emissions.txt
  P=$(psql -tAq -c "select jit_functions / calls from pg_stat_statements where query like 'select amount from zt_a where id%'")
  echo "each call compiled $P functions" > percall.txt
```

```task
id: tj-where-the-setting-lives
title: "Put the setting in four places"
goal: |
  One small table `zt_b` is built, analyzed and prewarmed.

  Put a JIT setting in four of the five places and read each one back from where it ended up. Put the server and the role back as you found them. Write four files.

  1. `local.txt` -- two lines, the value of `jit` inside a transaction that set it off for the transaction only, and its value after that transaction committed, nothing else.
  2. `function.txt` -- the settings a function of your own carries, read out of the catalog, for a function whose definition switches the compiler off for its body.
  3. `role.txt` -- the settings attached to the `learner` role while a raised first threshold of one million is attached to it, read out of the catalog, with the role put back afterwards.
  4. `system.txt` -- the one word pair the settings view reports as the source of `jit_above_cost` while a value of one million is in the server's own configuration file, with the file put back afterwards.
folder: /home/learner/lab/tj-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists zt_b" -c "create table zt_b (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into zt_b select g, g % 1000, repeat('x', 180) from generate_series(1, 20000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) zt_b" -c "select pg_prewarm('zt_b')" > /dev/null
hints:
  - "All five commands of the first file belong to one psql invocation, because a transaction cannot span two connections."
  - "The catalog columns are proconfig for a function and setconfig for a role, and both print as an array."
  - "A value written with ALTER SYSTEM needs a reload before the settings view reports it, and the reload is a function call."
checks:
  - name: the transaction gives its setting back
    run: cd /home/learner/lab/tj-lab/two && test -s local.txt && cat local.txt
    expect: |
      off
      on
  - name: the function carries its own
    run: cd /home/learner/lab/tj-lab/two && test -s function.txt && cat function.txt
    expect: |
      {jit=off}
  - name: the role carries one in the catalog
    run: cd /home/learner/lab/tj-lab/two && test -s role.txt && cat role.txt
    expect: |
      {jit_above_cost=1000000}
  - name: and the server says where its own came from
    run: cd /home/learner/lab/tj-lab/two && test -s system.txt && cat system.txt
    expect: |
      configuration file
solution: |
  cd /home/learner/lab/tj-lab/two
  rm -f local.txt function.txt role.txt system.txt
  psql -tAq -c "begin" -c "set local jit = off" -c "show jit" -c "commit" -c "show jit" | grep -E '^(on|off)$' > local.txt
  psql -q -c "create or replace function zt_quiet() returns bigint language sql set jit = off as 'select count(*) from zt_b'" > /dev/null
  psql -tAq -c "select proconfig from pg_proc where proname = 'zt_quiet'" > function.txt
  psql -q -c "alter role learner set jit_above_cost = 1000000" > /dev/null
  psql -tAq -c "select setconfig from pg_db_role_setting s join pg_roles r on r.oid = s.setrole where r.rolname = 'learner'" > role.txt
  psql -q -c "alter role learner reset jit_above_cost" > /dev/null
  psql -q -c "alter system set jit_above_cost = 1000000" -c "select pg_reload_conf()" > /dev/null
  psql -tAq -c "select source from pg_settings where name = 'jit_above_cost'" > system.txt
  psql -q -c "alter system reset jit_above_cost" -c "select pg_reload_conf()" > /dev/null
```

```task
id: tj-find-what-pays
title: "Find what is paying"
goal: |
  One table `zt_c` is built, analyzed and prewarmed, with forty thousand wide rows and a primary key on `id`.

  Find the compilation that is not repaying itself, and count what the other two engines have to say about any of this. Write four files.

  1. `columns.txt` -- the line `the statement view has N columns about the compiler`, counted out of the information schema rather than typed.
  2. `percall.txt` -- the line `the statement that paid most compiled N functions per call`, from a reset view, then one count over the whole table and fifty lookups of different rows all with the first threshold on the floor, taking the statement with the most generation time.
  3. `mysql.txt` -- the line `mysql has N columns in its statement summary and M about a compiler`, counted out of its information schema.
  4. `sqlite.txt` -- the line `sqlite has N pragmas and M about a compiler`, counted out of its pragma list.
folder: /home/learner/lab/tj-lab/three
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists zt_c" -c "create table zt_c (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into zt_c select g, g % 1000, repeat('x', 180) from generate_series(1, 40000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) zt_c" -c "select pg_prewarm('zt_c')" > /dev/null
hints:
  - "The ten column names all begin the same way, so one LIKE pattern counts them."
  - "Order the view by generation time and take one row, and divide its functions by its calls."
  - "The MySQL table is events_statements_summary_by_digest and the SQLite list is pragma_pragma_list, and neither has anything with jit in the name."
checks:
  - name: ten columns about the compiler
    run: cd /home/learner/lab/tj-lab/three && test -s columns.txt && cat columns.txt
    expect: |
      the statement view has 10 columns about the compiler
  - name: the waste is four functions a call
    run: cd /home/learner/lab/tj-lab/three && test -s percall.txt && cat percall.txt
    expect: |
      the statement that paid most compiled 4 functions per call
  - name: mysql has nothing of the kind
    run: cd /home/learner/lab/tj-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      mysql has 39 columns in its statement summary and 0 about a compiler
  - name: and sqlite has no pragma for it
    run: cd /home/learner/lab/tj-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      sqlite has 66 pragmas and 0 about a compiler
solution: |
  cd /home/learner/lab/tj-lab/three
  rm -f columns.txt percall.txt mysql.txt sqlite.txt fifty.sql zt.db
  N=$(psql -tAq -c "select count(*) from information_schema.columns where table_name = 'pg_stat_statements' and column_name like 'jit%'")
  echo "the statement view has $N columns about the compiler" > columns.txt
  seq 1 50 | awk '{print "select amount from zt_c where id = " $1 * 7 ";"}' > fifty.sql
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set jit_above_cost = 0" -c "select count(*) from zt_c" > /dev/null
  psql -q -c "set jit_above_cost = 0" -f fifty.sql > /dev/null
  P=$(psql -tAq -c "select jit_functions / calls from pg_stat_statements where jit_functions > 0 order by jit_generation_time desc limit 1")
  echo "the statement that paid most compiled $P functions per call" > percall.txt
  M=$(mysql learner -N -B -e "select count(*) from information_schema.columns where table_schema = 'performance_schema' and table_name = 'events_statements_summary_by_digest'")
  J=$(mysql learner -N -B -e "select count(*) from information_schema.columns where table_schema = 'performance_schema' and table_name = 'events_statements_summary_by_digest' and column_name like '%jit%'")
  echo "mysql has $M columns in its statement summary and $J about a compiler" > mysql.txt
  sqlite3 zt.db "create table t (id integer primary key)"
  S=$(sqlite3 zt.db "select count(*) from pragma_pragma_list")
  T=$(sqlite3 zt.db "select count(*) from pragma_pragma_list where name like '%jit%'")
  echo "sqlite has $S pragmas and $T about a compiler" > sqlite.txt
```
