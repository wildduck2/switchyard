---
id: prepared-statements
title: "Prepared statements"
summary: "PREPARE parses and plans a statement once and EXECUTE runs it with values. On a primary key lookup that saving is barely visible; on a join of eight tables two hundred executions cost less than a tenth of two hundred statements. This is where the saving comes from, how to count the plannings you actually avoided, and what you give up when the planner stops seeing your values."
minutes: 45
objectives:
  - Prepare, execute and deallocate a statement and read its row in the catalog
  - Tell a plan made for one value from a generic plan by what the condition prints
  - Count the plannings a thousand executions actually cost
  - Measure the saving on a statement that is cheap to plan and on one that is not
  - Name what a parameter cannot be and what invalidates a cached plan
  - Use the protocol level form through psql and say how it differs from the SQL one
---

A statement that arrives as text is parsed, rewritten, planned and then executed. PREPARE does the first three and stops; EXECUTE does the last one, with values. Everything in this lesson follows from that split: what you save is the work in front of the execution, what you risk is a plan made without knowing your values, and the size of both depends entirely on how hard the statement is to plan.

The mechanism of the plan cache, the five plans made for their own values and the sixth that goes generic, belongs to [[explain-and-the-planner]] and is used here rather than explained again. What this lesson adds is the measurement: how many plannings a loop of executions really costs, what the saving is worth on two very different statements, and the practical edges, which are the parameter that cannot be an identifier, the plan that is thrown away by a new index, and the difference between the SQL level PREPARE and the protocol level one your driver actually uses.

One thing to notice about the commands before anything else. A prepared statement lives in one connection, and every psql command below is its own connection, so nearly every block prepares its statement again before using it. That repetition is not padding; it is the first fact about prepared statements, and there is a section on it further down.

## The table

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists ps_t" -c "create table ps_t (id bigint generated always as identity primary key, status text not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ps_t (status, amount) select case when g % 100 = 0 then 'pending' else 'done' end, ((g % 1000) + 1) / 10.0 from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ps_t" -c "select pg_prewarm('ps_t'), pg_prewarm('ps_t_pkey')" > /dev/null && psql -tAq -c "select 'rows ' || count(*) || ', pages ' || (pg_relation_size('ps_t') / 8192) || ', pending ' || count(*) filter (where status = 'pending') from ps_t"
rows 200000, pages 1274, pending 2000
```

Two hundred thousand rows, a primary key, and one row in a hundred pending, which is the skew the second half of the lesson needs.

## Preparing one

```console runnable
$ psql -tAq -c "prepare p1 (bigint) as select amount from ps_t where id = \$1" -c "select name || ' | takes ' || parameter_types::text || ' | from_sql ' || from_sql || ' | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements"
p1 | takes {bigint} | from_sql true | custom 0 | generic 0
```

PREPARE takes a name, an optional list of parameter types, the word as, and the statement, with the parameters written as a dollar sign and a number. The catalog view pg_prepared_statements lists what the session has prepared, with four columns worth knowing: the parameter types the server settled on, whether the statement came from the SQL command or from the protocol, and two counters that are the subject of half this lesson. Both counters are zero, because preparing a statement does not plan it.

## Executing it

```console runnable
$ psql -tAq -c "prepare p1 (bigint) as select amount from ps_t where id = \$1" -c "execute p1 (42)"
4.30
```

EXECUTE takes the values in the order the parameters were declared, and the result is the result of the statement.

## The first plan has the value in it

```console runnable
$ psql -tAq -c "prepare p1 (bigint) as select amount from ps_t where id = \$1" -c "explain (analyze, buffers, timing off, summary off) execute p1 (42)"
Index Scan using ps_t_pkey on ps_t  (cost=0.42..8.44 rows=1 width=6) (actual rows=1.00 loops=1)
  Index Cond: (id = '42'::bigint)
  Index Searches: 1
  Buffers: shared hit=4
Planning:
  Buffers: shared hit=120
```

This is a custom plan, which means the planner was given the actual value and planned for it: the condition prints the constant, not the parameter. For the first five executions of any prepared statement that is what the server does, so for the first five you are paying the full planning cost and getting the full benefit of the planner knowing your value.

The planning section at the bottom is the first of the two things this lesson measures. A hundred and twenty buffers were read to plan a primary key lookup, and those are catalog pages rather than table pages: the planner has to read the definition of the table, of its index and of the statistics on both. Hold on to that number.

## Five plans for their own values, and then a generic one

```console runnable
$ psql -tAq -c "prepare p1 (bigint) as select amount from ps_t where id = \$1" -c "execute p1 (1)" -c "execute p1 (2)" -c "execute p1 (3)" -c "execute p1 (4)" -c "execute p1 (5)" -c "select 'after five | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements" -c "execute p1 (6)" -c "select 'after six | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements" | grep after
after five | custom 5 | generic 0
after six | custom 5 | generic 1
```

The counters count executions, not plans. Five executions got their own plan, and the sixth used a generic plan built once and kept. From then on every execution adds to the generic count and plans nothing.

## The generic plan has the parameter in it

```console runnable
$ psql -tAq -c "prepare p1 (bigint) as select amount from ps_t where id = \$1" -c "execute p1 (1)" -c "execute p1 (2)" -c "execute p1 (3)" -c "execute p1 (4)" -c "execute p1 (5)" -c "explain (analyze, buffers, timing off, summary off) execute p1 (6)" | sed -E '/^[0-9]+\.[0-9]+$/d'
Index Scan using ps_t_pkey on ps_t  (cost=0.42..8.44 rows=1 width=6) (actual rows=1.00 loops=1)
  Index Cond: (id = $1)
  Index Searches: 1
  Buffers: shared hit=4
```

The same plan from the sixth execution, with the condition reading the parameter rather than a value. That is how you tell the two apart in any plan you are handed: a literal in the condition is a plan made for one value, and a dollar sign is a plan made for all of them.

## A prepared statement belongs to a session

```console runnable
$ psql -tAq -c "execute p1 (1)" 2>&1 | head -1
ERROR:  prepared statement "p1" does not exist
```

Nothing about a prepared statement is shared or persistent. It lives in the memory of one backend, it is invisible to every other session, and when the connection closes it is gone, which is why the error says the statement does not exist rather than that you may not use it. This is also why prepared statements and connection pooling need thinking about together: a pool that hands you a different backend on the next request hands you one that has never heard of your statement.

## Getting rid of them

```console runnable
$ psql -tAq -c "prepare p1 (bigint) as select amount from ps_t where id = \$1" -c "prepare p2 as select count(*) from ps_t" -c "select count(*) || ' prepared in this session' from pg_prepared_statements" -c "deallocate p1" -c "select count(*) || ' after one deallocate' from pg_prepared_statements" -c "deallocate all" -c "select count(*) || ' after deallocate all' from pg_prepared_statements"
2 prepared in this session
1 after one deallocate
0 after deallocate all
```

DEALLOCATE drops one by name, DEALLOCATE ALL drops every one the session has. They cost memory in the backend for as long as they exist, which is the reason to deallocate the ones you are finished with rather than letting a long lived connection accumulate them.

## The type of a parameter

```console runnable
$ psql -tAq -c "prepare pi as select count(*) from ps_t where status = \$1" -c "select name || ' takes ' || parameter_types::text from pg_prepared_statements where name = 'pi'"
pi takes {text}
```

The type list after the name is optional. Left out, the server infers each parameter's type from how it is used, and here the comparison against a text column made the parameter text. The inference is good but it is not magic, and an ambiguous use gives an error asking you to be explicit, so declaring the types is the habit that scales.

## A parameter is a value, not an identifier

```console runnable
$ psql -tAq -c "prepare pbad as select count(*) from \$1" 2>&1 | head -2
ERROR:  syntax error at or near "$1"
LINE 1: prepare pbad as select count(*) from $1
```

This is the limit people meet first. A parameter stands where a value can stand, and a table name is not a value: the parser rejects it before any of the machinery in this lesson gets involved. The same is true of a column name in a select list, of a sort direction, and of anything else the planner has to know in order to plan at all. Building those into the statement text is the only way, which means an application that lets the user choose a sort column has to validate that column name itself.

## And not a DDL statement

```console runnable
$ psql -tAq -c "prepare pddl as create table ps_z (i int)" 2>&1 | head -2
ERROR:  syntax error at or near "create"
LINE 1: prepare pddl as create table ps_z (i int)
```

PREPARE accepts a SELECT, an INSERT, an UPDATE, a DELETE, a MERGE or a VALUES statement, and nothing else. There is no preparing a CREATE TABLE, and the error is a syntax error because the grammar has no rule for it.

## Writing through one

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists ps_i" -c "create table ps_i (id int, note text)" -c "prepare pins (int, text) as insert into ps_i values (\$1, \$2)" -c "execute pins (1, 'one')" -c "execute pins (2, 'two')" -c "select count(*) || ' rows inserted through it' from ps_i"
2 rows inserted through it
```

Writes are prepared exactly like reads, and this is where prepared statements earn most of their keep in practice: a loader that inserts a million rows one statement at a time parses and plans the same INSERT a million times unless it prepares.

## Where the saving is not

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off) select amount from ps_t where id = 42" -c "explain (analyze, buffers, timing off) select amount from ps_t where id = 43" | grep -E "^Planning:|Buffers: shared"
  Buffers: shared hit=7
Planning:
  Buffers: shared hit=108
  Buffers: shared hit=4
```

Two plain statements in one session, with every buffer line kept and everything else filtered out. The first two lines belong to the first statement, which read a few pages to execute and then a hundred and eight to plan, and the third line is the whole of what the second statement reported: it read pages to execute and printed no planning section at all, which means it read none to plan.

That is the first useful surprise. The catalog rows the planner needs are cached inside the backend after the first statement that needs them, so the second statement of the same shape plans without touching a page. The exact first number varies with which catalog rows the statement needs and what the session has already touched, which is why it was a hundred and twenty earlier and a hundred and eight here, and the pattern is what matters: nonzero once, then zero.

So if you were hoping to see the saving from PREPARE as a drop in buffer counts, this is why you will not. After the first statement the planning work is pure CPU in the parser and the planner, and no page counter in the server reports it. Which leaves the clock.

## Two thousand statements against two thousand executions

```console runnable
$ psql -tAq -c "select 'select amount from ps_t where id = ' || g || ';' from generate_series(1, 2000) g" > plain.sql && psql -tAq -c "select 'execute p1 (' || g || ');' from generate_series(1, 2000) g" > prep.sql && wc -l < plain.sql | tr -d ' ' | sed 's/^/statements in each file /'
statements in each file 2000
```

```console runnable
$ T1=$(date +%s%N) && psql -q -f plain.sql > /dev/null && T2=$(date +%s%N) && { echo "prepare p1 (bigint) as select amount from ps_t where id = \$1;"; cat prep.sql; } | psql -q > /dev/null && T3=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T3 - T2) / 1000000 )) && if [ $((R * 10)) -lt $P ]; then echo "two thousand executions were more than ten times cheaper"; elif [ $((R * 2)) -lt $P ]; then echo "two thousand executions were more than twice as cheap"; elif [ $R -lt $P ]; then echo "two thousand executions were cheaper but not by much"; else echo "two thousand executions were no cheaper"; fi
two thousand executions were cheaper but not by much
```

Both files run through one connection, so the round trips are the same on both sides and the only difference is the parse and the plan. The answer is honest and unexciting: cheaper, but not by much.

The reason is that there is almost nothing to plan. A primary key lookup has one sensible plan, the planner finds it in microseconds, and saving a microsecond two thousand times is a few milliseconds against the tens of milliseconds everything else costs. Anybody who tells you prepared statements are always a large win has not measured this case.

## What the counters say about plannings

```console runnable
$ { echo "prepare p1 (bigint) as select amount from ps_t where id = \$1;"; cat prep.sql; echo "select 'two thousand executions | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 'p1';"; } | psql -tAq | tail -1
two thousand executions | custom 5 | generic 1995
```

Here is the same run counted rather than timed, and this is the number to quote when somebody asks what PREPARE bought. Two thousand executions, five of them planned for their own value, one generic plan built and then reused a thousand nine hundred and ninety-five times: six plannings instead of two thousand. The saving is real and complete. It is just that six plannings and two thousand plannings of this particular statement differ by less than the rest of the work does.

## A statement that is expensive to plan

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists ps_a, ps_b, ps_c, ps_d, ps_e, ps_f, ps_g, ps_h" > /dev/null && for t in a b c d e f g h; do psql -q -c "create table ps_$t (id int primary key, v int not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ps_$t select g, g from generate_series(1, 50) g" -c "vacuum (analyze) ps_$t" > /dev/null; done && psql -tAq -c "select count(*) || ' tables of ' || (select count(*) from ps_a) || ' rows each' from pg_class where relkind = 'r' and relname in ('ps_a', 'ps_b', 'ps_c', 'ps_d', 'ps_e', 'ps_f', 'ps_g', 'ps_h')"
8 tables of 50 rows each
```

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from ps_a a join ps_b b on b.id = a.id join ps_c c on c.id = a.id join ps_d d on d.id = a.id join ps_e e on e.id = a.id join ps_f f on f.id = a.id join ps_g g on g.id = a.id join ps_h h on h.id = a.id where a.v = 7" | head -9
Aggregate
  ->  Nested Loop
        ->  Nested Loop
              ->  Nested Loop
                    ->  Nested Loop
                          ->  Nested Loop
                                ->  Nested Loop
                                      ->  Hash Join
                                            Hash Cond: (b.id = a.id)
```

```console runnable
$ psql -tAq -c "select 'join_collapse_limit ' || current_setting('join_collapse_limit') || ', geqo_threshold ' || current_setting('geqo_threshold')"
join_collapse_limit 8, geqo_threshold 12
```

Eight tables of fifty rows. Nothing about executing this is hard: it produces one row from four hundred. Planning it is another matter, because the number of orders in which eight relations can be joined is large, and the two settings in the last block say the planner will enumerate them honestly rather than reaching for the genetic algorithm it uses above twelve relations. The plan it settles on is seven nested loops over a hash join, which is the shape you would expect for fifty row tables joined on their keys.

## Two hundred of those

```console runnable
$ psql -tAq -c "select 'select count(*) from ps_a a join ps_b b on b.id = a.id join ps_c c on c.id = a.id join ps_d d on d.id = a.id join ps_e e on e.id = a.id join ps_f f on f.id = a.id join ps_g g on g.id = a.id join ps_h h on h.id = a.id where a.v = 7;' from generate_series(1, 200)" > jplain.sql && psql -tAq -c "select 'execute pj (7);' from generate_series(1, 200)" > jprep.sql && T1=$(date +%s%N) && psql -q -f jplain.sql > /dev/null && T2=$(date +%s%N) && { echo "prepare pj (int) as select count(*) from ps_a a join ps_b b on b.id = a.id join ps_c c on c.id = a.id join ps_d d on d.id = a.id join ps_e e on e.id = a.id join ps_f f on f.id = a.id join ps_g g on g.id = a.id join ps_h h on h.id = a.id where a.v = \$1;"; cat jprep.sql; } | psql -q > /dev/null && T3=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T3 - T2) / 1000000 )) && if [ $((R * 10)) -lt $P ]; then echo "two hundred executions of the join were more than ten times cheaper"; elif [ $((R * 2)) -lt $P ]; then echo "two hundred executions of the join were more than twice as cheap"; elif [ $R -lt $P ]; then echo "two hundred executions of the join were cheaper but not by much"; else echo "two hundred executions of the join were no cheaper"; fi
two hundred executions of the join were more than ten times cheaper
```

```console runnable
$ { echo "prepare pj (int) as select count(*) from ps_a a join ps_b b on b.id = a.id join ps_c c on c.id = a.id join ps_d d on d.id = a.id join ps_e e on e.id = a.id join ps_f f on f.id = a.id join ps_g g on g.id = a.id join ps_h h on h.id = a.id where a.v = \$1;"; cat jprep.sql; echo "select 'two hundred executions | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 'pj';"; } | psql -tAq | tail -1
two hundred executions | custom 5 | generic 195
```

Two hundred executions of the join cost less than a tenth of what two hundred statements cost, and the counters say why in the same words as before: six plannings instead of two hundred. Nothing changed about the mechanism between this measurement and the last one. What changed is the price of one planning, which went from microseconds to milliseconds, and that is the whole answer to when PREPARE is worth it. The saving is the number of plannings avoided multiplied by the cost of a planning, and you can only know the second factor by looking.

## The plan you get is not always the plan you want

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop index if exists ps_t_status" > /dev/null && psql -tAq -c "prepare pv (text) as select count(*) from ps_t where status = \$1" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "select 'six executions of a skewed predicate | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 'pv'" | tail -1
six executions of a skewed predicate | custom 6 | generic 0
```

A skewed predicate, six executions, and the sixth did not go generic: six plans made for their own values and no generic one at all. The server built a generic plan, compared its estimated cost against the average of the others, found it worse, and set it aside. It will keep doing that for as long as the statement lives, so this prepared statement is planned on every single execution and saves only the parsing.

That is the plan cache protecting you, and it is worth knowing it happens, because it means a prepared statement is not a promise that planning stops.

## The two estimates side by side

```console runnable
$ psql -tAq -c "set plan_cache_mode = force_generic_plan" -c "prepare pg1 (text) as select count(*) from ps_t where status = \$1" -c "explain (analyze, buffers, timing off, summary off) execute pg1 ('pending')" | sed -E '/^[0-9]+$/d'
Aggregate  (cost=4024.00..4024.01 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1274
  ->  Seq Scan on ps_t  (cost=0.00..3774.00 rows=100000 width=0) (actual rows=2000.00 loops=1)
        Filter: (status = $1)
        Rows Removed by Filter: 198000
        Buffers: shared hit=1274
Planning:
  Buffers: shared hit=70
```

```console runnable
$ psql -tAq -c "set plan_cache_mode = force_custom_plan" -c "prepare pc1 (text) as select count(*) from ps_t where status = \$1" -c "explain (analyze, buffers, timing off, summary off) execute pc1 ('pending')" | sed -E '/^[0-9]+$/d'
Aggregate  (cost=3779.00..3779.01 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1274
  ->  Seq Scan on ps_t  (cost=0.00..3774.00 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Filter: (status = 'pending'::text)
        Rows Removed by Filter: 198000
        Buffers: shared hit=1274
Planning:
  Buffers: shared hit=70
```

The same statement with the choice forced in both directions. The generic plan has no value to work with, so its estimate for an equality on this column is the row count divided by the number of distinct values, which is a hundred thousand of two hundred thousand rows. The real answer is two thousand, which the actual row count on both plans confirms. The plan given the value looks it up in the statistics and estimates two thousand exactly, and its total cost is three thousand seven hundred and seventy-nine against four thousand and twenty-four.

Both planned once and read seventy catalog pages doing it, and both ran the same sequential scan, so on this table the bad estimate costs nothing at all. It is only an estimate, and an estimate matters when there is a decision resting on it. The next block has one.

## With an index, the comparison again

```console runnable
$ psql -q -c "create index ps_t_status on ps_t (status)" -c "select pg_prewarm('ps_t_status')" > /dev/null && psql -tAq -c "prepare pv (text) as select count(*) from ps_t where status = \$1" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "execute pv ('pending')" -c "explain (costs off) execute pv ('pending')" | sed -E '/^[0-9]+$/d'
Aggregate
  ->  Index Only Scan using ps_t_status on ps_t
        Index Cond: (status = 'pending'::text)
```

The index exists now, and six executions of the same statement in a new session still end in a plan made for the value: the condition carries the literal and the scan is an index-only scan over the new index. The generic plan lost the comparison again, and this is the case where losing it matters, because a generic plan estimating a hundred thousand rows of two hundred thousand would have gone back to the sequential scan, while two thousand rows is exactly the shape an index serves. The plan cache arrived at that on its own, with nothing set and nothing turned off.

One thing none of these blocks shows, because every psql command here is a new connection that prepares its statement afresh: a cached plan does not survive a change to what it depends on. A new index, a column added or dropped, a changed default, a new statistics object and an ANALYZE all invalidate it, and the next execution plans again. One form of that invalidation is not quiet. A statement selecting all the columns of a table, prepared, executed, and then executed again after a column has been added, fails outright with the error that a cached plan must not change its result type, because the rows the client was promised are not the rows the statement would now produce. In applications that surfaces as a mysterious error after a deployment that changed a table.

## The protocol level

```console runnable
$ printf '%s\n' 'select amount from ps_t where id = $1 \parse pp' '\bind_named pp 42' '\g' "select name || ' | from_sql ' || from_sql from pg_prepared_statements;" > pp.sql && psql -tAq -f pp.sql
4.30
pp | from_sql false
```

```console runnable
$ printf '%s\n' 'select amount from ps_t where id = $1 \bind 99 \g' "select count(*) || ' prepared after a plain bind' from pg_prepared_statements;" > pb.sql && psql -tAq -f pb.sql
10.00
0 prepared after a plain bind
```

This is what your driver really does. The extended query protocol of [[the-wire-protocol]] has separate messages for parsing a statement, binding values to it and executing it, and psql exposes them as meta commands so that you can see the difference without writing a program. A named parse creates a prepared statement that appears in the same catalog view with from_sql reading false, and that is the only difference between the two routes: SQL level PREPARE and a protocol level parse produce the same object and share the same plan cache.

A bind with no name is the unnamed statement, which the server is allowed to replace at any time and which leaves nothing behind in the view. Drivers use it for a statement they expect to run once, and the named form for one they expect to run again. Which of the two your framework uses, and whether it reuses the names across requests, is the question to ask of [[from-application-code]] when a measurement disagrees with the documentation. The meta commands themselves are the subject of [[psql-in-depth]].

## MySQL

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists ps_m; create table ps_m (id int primary key auto_increment, status varchar(10) not null, amount decimal(10,2) not null) engine = innodb; insert into ps_m (status, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select if(n % 100 = 0, 'pending', 'done'), ((n % 1000) + 1) / 10 from s; analyze table ps_m;" > /dev/null && mysql learner -N -B --raw -e "select concat('rows ', count(*), ', pending ', sum(status = 'pending')) from ps_m"
rows 200000, pending 2000
```

```console runnable
$ mysql learner -N -B --raw -e "flush status; prepare s1 from 'select amount from ps_m where id = ?'; set @i = 42; execute s1 using @i; execute s1 using @i; show session status where variable_name in ('Com_prepare_sql', 'Com_execute_sql', 'Com_stmt_prepare', 'Com_stmt_execute', 'Com_select', 'Prepared_stmt_count')" | awk -F'\t' 'NF == 2 {print $1 " " $2}'
Com_execute_sql 2
Com_prepare_sql 1
Com_select 2
Com_stmt_execute 2
Com_stmt_prepare 1
Prepared_stmt_count 1
```

MySQL has both routes too, and the status counters see them both. The SQL level PREPARE incremented Com_prepare_sql once and the two EXECUTE statements incremented Com_execute_sql twice, and at the same time the protocol level counters moved by the same amounts, because the server implements the SQL commands on top of the same machinery. Com_select counted two, one per execution, and Prepared_stmt_count says one statement is currently prepared.

```console runnable
$ mysql learner -N -B --raw -e "prepare s1 from 'select amount from ps_m where id = ?'; execute s1 using 42" 2>&1 | head -1 | sed -E "s/; check.*right syntax to use//"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax near '42' at line 1
```

EXECUTE in MySQL takes user variables and nothing else. A literal is a syntax error, so the sequence is always to set a variable and then name it, which makes the SQL level form clumsy enough that it is mostly used for dynamic SQL inside stored programs rather than for saving planning work.

```console runnable
$ mysql learner -N -B --raw -e "flush status; prepare s1 from 'select 1'; show session status where variable_name = 'Prepared_stmt_count'; deallocate prepare s1; show session status where variable_name = 'Prepared_stmt_count'" | awk -F'\t' 'NF == 2 {print "after a prepare and a deallocate " $1 " " $2}' && mysql learner -N -B --raw -e "select concat('the ceiling is ', @@max_prepared_stmt_count)"
after a prepare and a deallocate Prepared_stmt_count 1
after a prepare and a deallocate Prepared_stmt_count 0
the ceiling is 16382
```

```console runnable
$ mysql learner -N -B --raw -e "execute s1 using @i" 2>&1 | head -1
ERROR 1243 (HY000) at line 1: Unknown prepared statement handler (s1) given to EXECUTE
```

The count goes back down when the statement is deallocated, there is a server wide ceiling on how many may exist at once, and a statement prepared in one session is unknown to the next one, with a different error number from PostgreSQL and the same meaning.

```console runnable
$ mysql learner -N -B --raw -e "flush status; select amount from ps_m where id = 42; show session status where variable_name in ('Handler_read_key', 'Handler_read_rnd_next')" | awk -F'\t' 'NF == 2 {print "plain " $1 " " $2}' && mysql learner -N -B --raw -e "prepare s3 from 'select amount from ps_m where id = ?'; set @i = 42; flush status; execute s3 using @i; show session status where variable_name in ('Handler_read_key', 'Handler_read_rnd_next')" | awk -F'\t' 'NF == 2 {print "prepared " $1 " " $2}'
plain Handler_read_key 1
plain Handler_read_rnd_next 0
prepared Handler_read_key 1
prepared Handler_read_rnd_next 0
```

And the thing that does not change: the handler counters are identical for the plain statement and the prepared one. One key read and no row scanned, both times. Whatever preparing saves, it is not work in the storage engine, which is the same point the buffer counts made on the PostgreSQL side.

## SQLite

```console runnable
$ rm -f ps.db && sqlite3 ps.db "create table t (id integer primary key, status text not null, amount real not null); insert into t (status, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select case when n % 100 = 0 then 'pending' else 'done' end, ((n % 1000) + 1) / 10.0 from s; analyze;" && sqlite3 ps.db "select 'rows ' || count(*) || ', pending ' || sum(status = 'pending') from t"
rows 200000, pending 2000
```

```console runnable
$ sqlite3 ps.db "explain select amount from t where id = 42" | wc -l | sed 's/^ *//; s/$/ lines of bytecode for the literal/' && sqlite3 ps.db "explain select amount from t where id = ?" | wc -l | sed 's/^ *//; s/$/ lines of bytecode for the parameter/'
12 lines of bytecode for the literal
12 lines of bytecode for the parameter
```

In SQLite the compile step is the API: the prepare call turns statement text into a bytecode program and the step call runs it. The shell will show you the program, and the program for the literal and the program for the parameter are the same length.

```console runnable
$ sqlite3 ps.db "explain select amount from t where id = 42" > lit.txt && sqlite3 ps.db "explain select amount from t where id = ?" > par.txt && diff lit.txt par.txt
5c5
< 2     Integer        42    1     0                    0
---
> 2     Variable       1     1     0                    0
```

One instruction differs. The literal form loads the constant forty-two into a register, and the parameter form loads whatever was bound to the first variable into the same register. Everything else, the table open, the search, the column read and the result, is identical, which is the clearest picture in this lesson of what a parameter actually is.

```console runnable
$ sqlite3 ps.db "explain query plan select amount from t where id = ?"
QUERY PLAN
`--SEARCH t USING INTEGER PRIMARY KEY (rowid=?)
```

```console runnable
$ printf '.parameter set @id 42\n.stats vmstep\nselect amount from t where id = @id;\n' | sqlite3 ps.db 2>&1 | tail -2 && printf '.stats vmstep\nselect amount from t where id = 42;\n' | sqlite3 ps.db 2>&1 | tail -2
4.3
VM-steps: 10
4.3
VM-steps: 10
```

The plan prints a question mark where the value goes, exactly as a PostgreSQL generic plan prints a dollar sign and a number, and for the same reason: the plan was made without the value. The step count is the same ten either way.

So the step counter cannot see the saving here any more than the buffer counter could see it in PostgreSQL, and in SQLite the reason is sharper: the saving is entirely inside the prepare call, which is not bytecode and therefore has no steps. The shell recompiles every statement you type, so nothing you do at this prompt can demonstrate it. A program that prepares once outside a loop and binds inside it is the whole technique, and every wrapper around SQLite that looks like it takes parameters is doing exactly that.

## What to remember

- PREPARE parses, rewrites and plans; EXECUTE runs. What a prepared statement saves is the work in front of the execution and nothing else.
- pg_prepared_statements shows what the session has prepared, the parameter types the server settled on, whether it came from SQL or the protocol, and the two plan counters. Preparing plans nothing, so both counters start at zero.
- The counters count executions, not plans. Two thousand executions of a primary key lookup were five plans made for their own values and one generic plan reused a thousand nine hundred and ninety-five times, which is six plannings instead of two thousand.
- A literal in a plan condition means a plan made for one value; a dollar sign and a number mean a generic plan made for all of them.
- The saving is invisible to the page counters, because the planner's catalog rows are cached in the backend after the first statement: the second planning in a session read no pages at all. What is left is CPU, which only a clock can see.
- The size of the saving is the number of plannings avoided times the cost of one planning. Two thousand executions of a primary key lookup were cheaper but not by much; two hundred executions of an eight table join were more than ten times cheaper.
- A prepared statement lives in one session and dies with it, which is the first thing to check when prepared statements and a connection pool are in the same system.
- A parameter is a value. It cannot be a table name, a column name or a sort direction, and the parser rejects it outright. PREPARE also refuses anything that is not a SELECT, INSERT, UPDATE, DELETE, MERGE or VALUES.
- A skewed column can keep the server planning every execution for ever: six executions gave six plans made for their own values and no generic one, because a generic estimate of a hundred thousand rows against an actual two thousand lost the comparison. With an index on that column it lost it again, and that time the loss mattered.
- A cached plan is invalidated by a new index, by a changed column, by a new statistics object and by ANALYZE. The one invalidation that is not quiet is a result type that changed, which fails the execution outright.
- The protocol level route produces the same object as SQL level PREPARE, with from_sql reading false; an unnamed bind leaves nothing in the catalog and is what drivers use for a statement they expect to run once.
- MySQL counts both routes in its status variables, requires user variables in EXECUTE, has a server wide ceiling on prepared statements, and shows identical handler counters prepared or not.
- SQLite compiles statement text to bytecode in the prepare call, and the program for a literal differs from the program for a parameter by one instruction. The step count is the same, so the saving lives entirely in the compile and only a program that prepares outside its loop can collect it.

```quiz
id: ps-q1
question: Immediately after PREPARE, both plan counters in pg_prepared_statements read zero. What does that tell you?
options:
  - text: Preparing parses and rewrites the statement but does not plan it, so nothing has been planned yet
    correct: true
  - text: The counters only start moving once the statement goes generic
    why: The first five executions were counted in the custom column. The counters move from the first execution.
  - text: The statement was planned and the plan is cached without being counted
    why: Every planning is counted in one of the two columns. Zero and zero means no execution has happened.
  - text: The counters are per session and this session has not used the statement yet
    why: They are per statement, and the statement was created in this session a moment earlier. What they count is executions.
explain: PREPARE does the parse and the rewrite. The plan is made on the first execution, which is also when one of the counters first moves.
```
```quiz
id: ps-q2
question: One plan prints the condition as id equals the quoted value 42 cast to bigint, and another prints it as id equals dollar one. What is the difference?
options:
  - text: The first is a plan made for that one value, the second is a generic plan made without any value
    correct: true
  - text: The first came from a plain statement and the second from a prepared one
    why: Both came from the same prepared statement, on its first execution and on its sixth.
  - text: The second is a plan whose parameter has not been bound yet
    why: The value was supplied. The plan simply does not contain it, because it was built to serve every value.
  - text: The first is an index scan and the second is a sequential scan
    why: Both were index scans on the primary key. The difference is what the condition holds.
explain: A literal in the condition means the planner had the value. A dollar sign and a number mean it planned without one, which is what a generic plan is.
```
```quiz
id: ps-q3
question: Two thousand executions of a prepared primary key lookup ended with the counters reading custom five and generic one thousand nine hundred and ninety-five. How many times was the statement planned?
options:
  - text: Six times, five plans for their own values and one generic plan that was then reused
    correct: true
  - text: Two thousand times, once per execution
    why: That is what a plain statement would have cost. The counters are what tell you it did not happen.
  - text: Five times, and the generic executions reused the fifth plan
    why: The generic plan is a sixth plan, built after the fifth execution and distinct from the five before it.
  - text: Once, when the statement was prepared
    why: Preparing plans nothing, which is why both counters started at zero.
explain: The counters count executions by the kind of plan they used. Five plus one distinct plans is six plannings for two thousand executions.
```
```quiz
id: ps-q4
question: Two thousand executions of a primary key lookup were only slightly cheaper than two thousand statements, while two hundred executions of an eight table join were more than ten times cheaper. Why the difference?
options:
  - text: Both avoided the same number of plannings per execution, but one planning of the join costs far more than one planning of the lookup
    correct: true
  - text: The join avoided more round trips than the lookup did
    why: Both forms ran through one connection and sent the same number of statements, so the round trips were the same on each side.
  - text: The join went generic and the lookup did not
    why: Both went generic at the sixth execution, with the same counter split in each case.
  - text: The lookup was already cached and the join was not
    why: Nothing about the data cache changed between the two measurements. The difference is in the planner.
explain: The saving is the number of plannings avoided times the cost of one planning. Only the second factor changed, and it changed by orders of magnitude.
```
```quiz
id: ps-q5
question: In one session, the first statement printed a hundred and eight buffers under Planning and the second printed no Planning section at all. What follows from that?
options:
  - text: The planner's catalog reads are cached in the backend, so the planning that PREPARE saves is CPU that no page counter reports
    correct: true
  - text: The second statement was not planned, because the first one had cached its plan
    why: They were plain statements with different values and no plan cache between them. The second was planned, and read no pages doing it.
  - text: Planning only reads pages when the statistics are stale
    why: Nothing was analyzed between the two statements. What changed is that the catalog rows were already in the backend cache.
  - text: The buffers line was suppressed by the options given
    why: The same options were given to both statements. The section is printed only when planning read something.
explain: After the first statement needs them, the catalog rows are cached in the backend. That is why the saving from a prepared statement never shows up as a drop in buffers.
```
```quiz
id: ps-q6
question: Six executions of a prepared statement with a skewed predicate ended with the counters reading custom six and generic zero. What happened?
options:
  - text: The server built a generic plan, found its estimated cost worse than the average of the others, and went on planning each execution
    correct: true
  - text: The statement is not eligible for a generic plan because its parameter is text
    why: The parameter type has nothing to do with it. A text parameter went generic elsewhere in the lesson.
  - text: Six executions are not enough, and the seventh would have gone generic
    why: The switch is considered at the sixth, and it was considered here. The generic plan lost on cost.
  - text: The generic plan was built and used, and the counter attributes it to the custom column
    why: The columns are separate counts. A generic execution increments the generic column.
explain: The sixth execution is where the server compares the generic plan against the average of the plans made for their own values. When the generic one is worse it is set aside, and planning continues on every execution.
```
```quiz
id: ps-q7
question: The forced generic plan estimated a hundred thousand rows where the actual count was two thousand. Where does a hundred thousand come from?
options:
  - text: The row count divided by the number of distinct values in the column, which is the estimate available when the value is unknown
    correct: true
  - text: Half the table, which is what the planner assumes for any equality on a text column
    why: It is half the table because the column has two distinct values. With ten values it would have been a tenth.
  - text: The most common value's frequency from the statistics
    why: That is what the plan given the value used, and it produced the correct two thousand.
  - text: A default guess the planner uses when no statistics exist
    why: The table was analyzed with a high statistics target. The statistics existed and were used, just without a value to look up.
explain: Without the value there is nothing to look up in the most common values list, so the planner falls back to the average frequency, which is the row count over the distinct count.
```
```quiz
id: ps-q8
question: PREPARE with a parameter standing where the table name goes fails with a syntax error. Why is that not something the server could support?
options:
  - text: A parameter is a value supplied at execution, and the planner cannot plan a statement until it knows which objects it reads
    correct: true
  - text: The parameter type cannot be inferred for a table name
    why: Declaring the type would not help. The grammar has no place for a parameter there at all.
  - text: It would work if the parameter were declared as text
    why: The error comes from the parser, before any type is considered.
  - text: Table names are only parameterised in the protocol level form
    why: Both routes produce the same object through the same parser. Neither accepts an identifier as a parameter.
explain: Parsing, rewriting and planning all happen before the value arrives, and all three need to know the tables and columns. Anything the planner must know belongs in the statement text.
```
```quiz
id: ps-q9
question: In SQLite, the bytecode for the literal and the bytecode for the parameter were both twelve lines and differed in one instruction, and both ran in ten steps. Where is the saving a prepared statement gives you?
options:
  - text: In the prepare call that compiles the text into bytecode, which is not bytecode and so has no steps to count
    correct: true
  - text: In the step count, which drops once the statement is reused
    why: It was ten either way. The program is the same size and does the same work.
  - text: There is none, because SQLite has no planner
    why: It has a planner, and the plan is in the bytecode. The saving is the work of producing it.
  - text: In the single instruction that differs, which is cheaper than loading a constant
    why: Both instructions load a register. One instruction's cost is not the saving.
explain: The compile is the expensive part and it happens outside the virtual machine. The shell recompiles every statement you type, so only a program that prepares once outside its loop collects the saving.
```
```mistakes
- claim: PREPARE plans the statement.
  reality: It parses and rewrites it. Both plan counters read zero until the first execution.
- claim: A prepared statement stops being planned after the sixth execution.
  reality: Only if the generic plan wins on cost. A skewed predicate gave six executions, six plans made for their own values, and no generic plan at all.
- claim: The sum of the two counters is the number of times the statement was planned.
  reality: They count executions. Two thousand executions came from six plannings.
- claim: Prepared statements are faster.
  reality: Two thousand primary key lookups were cheaper but not by much. The join of eight tables was more than ten times cheaper. The statement decides.
- claim: A generic plan is a worse plan.
  reality: It is a plan made without the value. The server compares it against the alternative and keeps whichever is cheaper, which is why the skewed statement never went generic.
- claim: You can see the saving in the buffer counts.
  reality: The planner's catalog rows are cached in the backend after the first statement, and the second planning read no pages at all. What is left is CPU.
- claim: A parameter can stand in for a table name if you declare its type.
  reality: The parser rejects it before any type is considered, and the same is true of a column name or a sort direction.
- claim: A prepared statement is available to the next connection.
  reality: It lives in one backend and dies with it. The next session says the statement does not exist.
- claim: Deallocating is optional tidying.
  reality: Each one costs memory in the backend while it exists, and MySQL has a server wide ceiling of sixteen thousand three hundred and eighty-two of them.
- claim: EXECUTE in MySQL takes values like PostgreSQL does.
  reality: It takes user variables only. A literal is a syntax error, so you set a variable first and name it.
```

## Practice

```task
id: ps-count-the-plannings
title: "Count the plannings"
goal: |
  A table `ya_a` is built with a hundred thousand rows and a primary key.

  Prepare a lookup on the key, watch the plan change between the first execution and the sixth, and then count what two thousand executions cost in plannings. Write four files.

  1. `first.txt` -- the index condition line from the plan of the first execution, with leading spaces removed.
  2. `sixth.txt` -- the index condition line from the plan of the sixth execution, with leading spaces removed.
  3. `counts.txt` -- the line `custom N | generic N` from the catalog after six executions.
  4. `loop.txt` -- the line `two thousand executions | custom N | generic N` after two thousand executions in one session.
folder: /home/learner/lab/ps-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists ya_a" -c "create table ya_a (id bigint generated always as identity primary key, v int not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ya_a (v) select g from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ya_a" -c "select pg_prewarm('ya_a'), pg_prewarm('ya_a_pkey')" > /dev/null
hints:
  - "A prepared statement dies with its connection, so every psql command that uses it has to prepare it first."
  - "Explaining an execution counts as an execution, so five plain executions followed by an explain shows you the sixth plan."
  - "To run two thousand executions in one session, generate the statements into a file and pipe the prepare line and the file into one psql."
checks:
  - name: the first plan was made for the value
    run: cd /home/learner/lab/ps-lab/one && test -s first.txt && cat first.txt
    expect: |
      Index Cond: (id = '42'::bigint)
  - name: the sixth plan was made without it
    run: cd /home/learner/lab/ps-lab/one && test -s sixth.txt && cat sixth.txt
    expect: |
      Index Cond: (id = $1)
  - name: five plans for their own values and then one generic
    run: cd /home/learner/lab/ps-lab/one && test -s counts.txt && cat counts.txt
    expect: |
      custom 5 | generic 1
  - name: two thousand executions cost six plannings
    run: cd /home/learner/lab/ps-lab/one && test -s loop.txt && cat loop.txt
    expect: |
      two thousand executions | custom 5 | generic 1995
solution: |
  cd /home/learner/lab/ps-lab/one
  rm -f first.txt sixth.txt counts.txt loop.txt prep.sql
  psql -tAq -c "prepare q (bigint) as select v from ya_a where id = \$1" -c "explain (costs off) execute q (42)" | grep "Index Cond" | sed 's/^ *//' > first.txt
  psql -tAq -c "prepare q (bigint) as select v from ya_a where id = \$1" -c "execute q (1)" -c "execute q (2)" -c "execute q (3)" -c "execute q (4)" -c "execute q (5)" -c "explain (costs off) execute q (6)" | grep "Index Cond" | sed 's/^ *//' > sixth.txt
  psql -tAq -c "prepare q (bigint) as select v from ya_a where id = \$1" -c "execute q (1)" -c "execute q (2)" -c "execute q (3)" -c "execute q (4)" -c "execute q (5)" -c "execute q (6)" -c "select 'custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 'q'" | tail -1 > counts.txt
  psql -tAq -c "select 'execute q (' || g || ');' from generate_series(1, 2000) g" > prep.sql
  { echo "prepare q (bigint) as select v from ya_a where id = \$1;"; cat prep.sql; echo "select 'two thousand executions | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 'q';"; } | psql -tAq | tail -1 > loop.txt
```

```task
id: ps-the-plan-without-the-value
title: "The plan without the value"
goal: |
  A table `ya_b` is built with a hundred thousand rows of which one in a hundred is pending, and there is no index on the status column.

  Prepare a count on that column and find out whether it ever goes generic, then force each kind of plan in turn and compare their estimates, and finally ask a new session for the statement. Write four files.

  1. `skew.txt` -- the line `custom N | generic N` from the catalog after six executions of the prepared count.
  2. `generic.txt` -- the line `the generic plan estimated N rows`, taken from the estimate on the scan node of a forced generic plan.
  3. `custom.txt` -- the line `the plan made for the value estimated N rows`, taken the same way from a forced custom plan.
  4. `gone.txt` -- the first line of the error a fresh session gives when asked to execute the statement.
folder: /home/learner/lab/ps-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists ya_b" -c "create table ya_b (id bigint generated always as identity primary key, status text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ya_b (status) select case when g % 100 = 0 then 'pending' else 'done' end from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ya_b" -c "select pg_prewarm('ya_b')" > /dev/null
hints:
  - "plan_cache_mode takes force_generic_plan and force_custom_plan, and it has to be set in the same session as the execution."
  - "A plain explain prints the row estimate on the node, and grep -o on rows= plus a number pulls it out of the scan line."
  - "The error from a fresh session is on standard error, so redirect it before taking the first line."
checks:
  - name: the skewed predicate never went generic
    run: cd /home/learner/lab/ps-lab/two && test -s skew.txt && cat skew.txt
    expect: |
      custom 6 | generic 0
  - name: without the value the estimate is the table over the distinct values
    run: cd /home/learner/lab/ps-lab/two && test -s generic.txt && cat generic.txt
    expect: |
      the generic plan estimated 50000 rows
  - name: with the value it is the frequency from the statistics
    run: cd /home/learner/lab/ps-lab/two && test -s custom.txt && cat custom.txt
    expect: |
      the plan made for the value estimated 1000 rows
  - name: and the next session has never heard of it
    run: cd /home/learner/lab/ps-lab/two && test -s gone.txt && cat gone.txt
    match: 'ERROR: +prepared statement "s" does not exist'
solution: |
  cd /home/learner/lab/ps-lab/two
  rm -f skew.txt generic.txt custom.txt gone.txt
  psql -tAq -c "prepare s (text) as select count(*) from ya_b where status = \$1" -c "execute s ('pending')" -c "execute s ('pending')" -c "execute s ('pending')" -c "execute s ('pending')" -c "execute s ('pending')" -c "execute s ('pending')" -c "select 'custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 's'" | tail -1 > skew.txt
  psql -tAq -c "set plan_cache_mode = force_generic_plan" -c "prepare g (text) as select count(*) from ya_b where status = \$1" -c "explain execute g ('pending')" | grep "Seq Scan" | grep -o "rows=[0-9]*" | head -1 | sed 's/rows=/the generic plan estimated /; s/$/ rows/' > generic.txt
  psql -tAq -c "set plan_cache_mode = force_custom_plan" -c "prepare c (text) as select count(*) from ya_b where status = \$1" -c "explain execute c ('pending')" | grep "Seq Scan" | grep -o "rows=[0-9]*" | head -1 | sed 's/rows=/the plan made for the value estimated /; s/$/ rows/' > custom.txt
  psql -tAq -c "execute s ('pending')" 2>&1 | head -1 > gone.txt
```

```task
id: ps-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `ya_m` and a SQLite database `ya.db` are built in the task folder.

  Count what MySQL records for one prepare and two executes, meet its rule about EXECUTE, and then compare the bytecode SQLite compiles for a literal against the bytecode it compiles for a parameter. Write four files.

  1. `mcount.txt` -- the three status rows `Com_execute_sql`, `Com_prepare_sql` and `Prepared_stmt_count` after one prepare and two executes in one session, as `name value` lines in sorted order.
  2. `merr.txt` -- the first line of the error MySQL gives for an EXECUTE with a literal, with the part from `; check` to `right syntax to use` removed.
  3. `slines.txt` -- the line `the literal and the parameter compile to the same number of lines: yes` or the same line ending in `no`, decided by the two bytecode listings.
  4. `sdiff.txt` -- two lines, `the literal loads Integer` and `the parameter loads Variable`, each taken from the opcode column of its own listing.
folder: /home/learner/lab/ps-lab/three
setup: |
  rm -f ya.db
  mysql learner -N -B --raw -e "drop table if exists ya_m; create table ya_m (id int primary key auto_increment, v int not null) engine = innodb; insert into ya_m (v) values (10), (20), (30); analyze table ya_m;" > /dev/null
  sqlite3 ya.db "create table t (id integer primary key, v int not null); insert into t (id, v) values (42, 7), (43, 8); analyze;"
hints:
  - "The status counters are per session, so the flush, the prepare and the executes all belong to one mysql invocation."
  - "An execute prints a result row as well, and the status rows are the ones with two tab separated fields."
  - "In the explain output of the sqlite3 shell the second column is the opcode, so awk can pick the line whose opcode you want."
checks:
  - name: MySQL counted one prepare and two executes
    run: cd /home/learner/lab/ps-lab/three && test -s mcount.txt && cat mcount.txt
    expect: |
      Com_execute_sql 2
      Com_prepare_sql 1
      Prepared_stmt_count 1
  - name: and refused the literal in EXECUTE
    run: cd /home/learner/lab/ps-lab/three && test -s merr.txt && cat merr.txt
    match: ERROR 1064 .*You have an error in your SQL syntax.*
  - name: the two SQLite programs are the same size
    run: cd /home/learner/lab/ps-lab/three && test -s slines.txt && cat slines.txt
    expect: |
      the literal and the parameter compile to the same number of lines: yes
  - name: and differ in the instruction that loads the value
    run: cd /home/learner/lab/ps-lab/three && test -s sdiff.txt && cat sdiff.txt
    expect: |
      the literal loads Integer
      the parameter loads Variable
solution: |
  cd /home/learner/lab/ps-lab/three
  rm -f mcount.txt merr.txt slines.txt sdiff.txt
  mysql learner -N -B --raw -e "flush status; prepare s1 from 'select v from ya_m where id = ?'; set @i = 1; execute s1 using @i; execute s1 using @i; show session status where variable_name in ('Com_prepare_sql', 'Com_execute_sql', 'Prepared_stmt_count')" | awk -F'\t' 'NF == 2 {print $1 " " $2}' | sort > mcount.txt
  mysql learner -N -B --raw -e "prepare s2 from 'select v from ya_m where id = ?'; execute s2 using 1" 2>&1 | head -1 | sed -E "s/; check.*right syntax to use//" > merr.txt
  L=$(sqlite3 ya.db "explain select v from t where id = 42" | wc -l | tr -d ' ')
  P=$(sqlite3 ya.db "explain select v from t where id = ?" | wc -l | tr -d ' ')
  if [ "$L" = "$P" ]; then echo "the literal and the parameter compile to the same number of lines: yes" > slines.txt; else echo "the literal and the parameter compile to the same number of lines: no" > slines.txt; fi
  sqlite3 ya.db "explain select v from t where id = 42" | awk '$2 == "Integer" {print "the literal loads " $2; exit}' > sdiff.txt
  sqlite3 ya.db "explain select v from t where id = ?" | awk '$2 == "Variable" {print "the parameter loads " $2; exit}' >> sdiff.txt
```
