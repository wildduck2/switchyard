---
id: choosing-a-language
title: Choosing a language
summary: Pick between SQL, PL/pgSQL, an untrusted language, C and application code by measuring what each one costs the planner, the statistics and the person who has to run it.
minutes: 50
objectives:
  - Read a plan and say whether the body of a SQL function was folded into it or left as a call
  - Name the four things that stop the folding and the two that do not
  - Explain why a function can be the cheapest kind and still not appear in the function statistics
  - Say what a parallel unsafe marking costs even when the body disappears
  - Choose between a quoted SQL body and a parsed one, and say what each records in the catalogue
  - Decide when the answer is PL/pgSQL, an installed language, C, or no function at all
---

Every lesson in this module so far has been about one language. This one is about the choice, which is a different question and has a different kind of answer, because the languages are not ranked. Each of them is the right answer to something, and the way to tell which is to measure what the choice does to the plan, to the statistics, to the planner's estimates, and to the person who has to keep it working.

The lab is the course database with one table of two thousand rows and an index, a second table of two rows, a copy of the first table to write into, and every function body written into a file first so it can be read before it is created, beside the course MySQL and a SQLite file at the end.

## The choices

Four languages, which is what a database has before anybody installs anything. The module on [[functions-and-procedures]] used two of them.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid::regproc::text as handler from pg_language order by oid"
internal|f|-
c|f|-
sql|t|-
plpgsql|t|plpgsql_call_handler
```

Five more are sitting on the machine waiting to be installed, and none of them is installed here, which is the state almost every database is in.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select a.name, (select count(*) from pg_extension e where e.extname = a.name) as installed_here from pg_available_extensions a where a.name in ('plperl', 'plperlu', 'pltcl', 'pltclu', 'plpython3u') order by a.name"
plperl|0
plperlu|0
plpython3u|0
pltcl|0
pltclu|0
```

And the lab, which is two thousand rows and not one function.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as rows_in_the_lab_table, (select count(*) from pg_proc where pronamespace = 'public'::regnamespace) as functions_in_this_schema from ch_t1"
2000|0
```

## The same function in two languages

The smallest useful comparison there is. Two bodies that double a number, one in each of the two languages a stock database gives you, each written the way somebody would naturally write it.

```console runnable
$ cat sqldbl.sql pldbl.sql
create function ch_sql_double(v int) returns int language sql immutable as $x$
  select v * 2
$x$;
create function ch_pl_double(v int) returns int language plpgsql immutable as $x$
begin
  return v * 2;
end
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat sqldbl.sql)" -c "$(cat pldbl.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

They answer the same.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ch_sql_double(21) as from_sql, ch_pl_double(21) as from_plpgsql"
42|42
```

They are not the same thing at all, and the plan is where that shows. The SQL body is gone.

```console runnable
$ psql -w -d learner -c "explain (verbose, costs off) select ch_sql_double(id) from ch_t1 where id = 7"
                    QUERY PLAN                    
--------------------------------------------------
 Index Only Scan using ch_t1_pkey on public.ch_t1
   Output: (id * 2)
   Index Cond: (ch_t1.id = 7)
(3 rows)
```

There is no function in that plan. The planner took the body apart and put the expression where the call was, which is called inlining, and the only trace of the function is that the output column is the multiplication the body did. The PL/pgSQL body is still there.

```console runnable
$ psql -w -d learner -c "explain (verbose, costs off) select ch_pl_double(id) from ch_t1 where id = 7"
                    QUERY PLAN                    
--------------------------------------------------
 Index Only Scan using ch_t1_pkey on public.ch_t1
   Output: ch_pl_double(id)
   Index Cond: (ch_t1.id = 7)
(3 rows)
```

The planner cannot see inside a PL/pgSQL body. It is text that belongs to another language, handed to a handler at run time, so the plan has a function call in it and the call will happen once for every row.

## A body that returns rows

The same thing happens to a set returning function, and it matters more, because the body has a query in it.

```console runnable
$ cat sqlrows.sql plrows.sql
create function ch_sql_rows(lim int) returns setof ch_t1 language sql stable as $x$
  select * from ch_t1 where id <= lim
$x$;
create function ch_pl_rows(lim int) returns setof ch_t1 language plpgsql stable as $x$
begin
  return query select * from ch_t1 where id <= lim;
end
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat sqlrows.sql)" -c "$(cat plrows.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

The SQL body was folded into the outer query, which is why the plan is an index scan on the lab table with the condition from the body in it.

```console runnable
$ psql -w -d learner -c "explain (costs off) select * from ch_sql_rows(10)"
              QUERY PLAN              
--------------------------------------
 Index Scan using ch_t1_pkey on ch_t1
   Index Cond: (id <= 10)
(2 rows)
```

The PL/pgSQL body is a function scan, which means the executor will call the function, the function will run its own query, and the rows will come back through a sort of pipe.

```console runnable
$ psql -w -d learner -c "explain (costs off) select * from ch_pl_rows(10)"
         QUERY PLAN          
-----------------------------
 Function Scan on ch_pl_rows
(1 row)
```

The difference is not only the call. The folded body is part of one plan, so the condition from the body and any condition from the caller are planned together, and the module on [[explain-and-the-planner]] shows what that is worth.

## What the planner thinks will come out

The estimate is the other half of it. The folded version is planned against the real statistics of the real table.

```console runnable
$ psql -w -d learner -c "explain select * from ch_sql_rows(10)" | grep -o 'rows=[0-9]*' | head -1
rows=10
```

The function scan is not.

```console runnable
$ psql -w -d learner -c "explain select * from ch_pl_rows(10)" | grep -o 'rows=[0-9]*' | head -1
rows=1000
```

A thousand is not a measurement of anything. It is the number in the catalogue, which is what the planner uses when a function is the source of rows, and it is the same thousand for every set returning function in the database until somebody changes it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, prorows from pg_proc where proname in ('ch_sql_rows', 'ch_pl_rows') order by proname"
ch_pl_rows|1000
ch_sql_rows|1000
```

It can be changed, with one clause, and then the estimate changes with it.

```console runnable
$ psql -w -d learner -c "alter function ch_pl_rows(int) rows 10"
ALTER FUNCTION
```

```console runnable
$ psql -w -d learner -c "explain select * from ch_pl_rows(10)" | grep -o 'rows=[0-9]*' | head -1
rows=10
```

That number is a promise the author makes, not something the server checks. A PL/pgSQL set returning function in a join, left at the default, is one of the most reliable ways to get a plan that is wrong by a factor of a hundred, and the module on [[query-tuning]] is mostly about the consequences.

## What stops the folding

Four more copies of the same two line body, each with one thing added, which is how to find out what the rule actually is rather than what it is said to be.

```console runnable
$ cat sqlvol.sql sqlsec.sql sqlset.sql sqlstrict.sql
create function ch_sql_vol(v int) returns int language sql volatile as $x$
  select v * 2
$x$;
create function ch_sql_sec(v int) returns int language sql immutable security definer as $x$
  select v * 2
$x$;
create function ch_sql_set(v int) returns int language sql immutable set search_path = pg_catalog as $x$
  select v * 2
$x$;
create function ch_sql_strict(v int) returns int language sql immutable strict as $x$
  select v * 2
$x$;
```

```console runnable
$ psql -w -q -d learner -c "$(cat sqlvol.sql)" -c "$(cat sqlsec.sql)" -c "$(cat sqlset.sql)" -c "$(cat sqlstrict.sql)" ; echo "four more copies of the same body"
four more copies of the same body
```

Volatile does not stop it. A volatile function may do anything and return anything, and this one is still folded, because folding a scalar expression into the plan does not promise to evaluate it any particular number of times.

```console runnable
$ psql -w -d learner -c "explain (verbose, costs off) select ch_sql_vol(id) from ch_t1 where id = 7"
                    QUERY PLAN                    
--------------------------------------------------
 Index Only Scan using ch_t1_pkey on public.ch_t1
   Output: (id * 2)
   Index Cond: (ch_t1.id = 7)
(3 rows)
```

Strict does not stop it either, as long as the expression that replaces the call is itself strict, which a multiplication is.

```console runnable
$ psql -w -d learner -c "explain (verbose, costs off) select ch_sql_strict(id) from ch_t1 where id = 7"
                    QUERY PLAN                    
--------------------------------------------------
 Index Only Scan using ch_t1_pkey on public.ch_t1
   Output: (id * 2)
   Index Cond: (ch_t1.id = 7)
(3 rows)
```

Security definer does stop it.

```console runnable
$ psql -w -d learner -c "explain (verbose, costs off) select ch_sql_sec(id) from ch_t1 where id = 7"
                    QUERY PLAN                    
--------------------------------------------------
 Index Only Scan using ch_t1_pkey on public.ch_t1
   Output: ch_sql_sec(id)
   Index Cond: (ch_t1.id = 7)
(3 rows)
```

It has to. The whole point of security definer is that the body runs as the owner rather than the caller, and an expression spliced into somebody else's query cannot do that, so the call stays and the privileges stay with it.

A clause that sets a configuration parameter for the duration of the call stops it for the same reason.

```console runnable
$ psql -w -d learner -c "explain (verbose, costs off) select ch_sql_set(id) from ch_t1 where id = 7"
                    QUERY PLAN                    
--------------------------------------------------
 Index Only Scan using ch_t1_pkey on public.ch_t1
   Output: ch_sql_set(id)
   Index Cond: (ch_t1.id = 7)
(3 rows)
```

The parameter has to be set before the body runs and put back afterwards, and there is nothing to set it around once the body is an expression in the middle of a plan. The four of them side by side, which is the rule in one reading.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, provolatile, proisstrict, prosecdef, proconfig is not null as has_a_set_clause from pg_proc where proname like 'ch#_sql#_%' escape '#' and pronamespace = 'public'::regnamespace order by proname"
ch_sql_double|i|f|f|f
ch_sql_rows|s|f|f|f
ch_sql_sec|i|f|t|f
ch_sql_set|i|f|f|t
ch_sql_strict|i|t|f|f
ch_sql_vol|v|f|f|f
```

## What the folding does to the statistics

The server can count function calls, and does not by default.

```console runnable
$ psql -w -d learner -tAc "show track_functions"
none
```

```console runnable
$ psql -w -d learner -c "select pg_stat_reset()" > /dev/null ; echo "the statistics counters are cleared"
the statistics counters are cleared
```

One statement, three rows, three functions.

```console runnable
$ psql -w -q -d learner -c "set track_functions = 'all'" -c "select ch_sql_double(id), ch_pl_double(id), ch_sql_sec(id) from ch_t1 where id <= 3" > /dev/null ; echo "three rows, three functions, one statement"
three rows, three functions, one statement
```

Two of them are in the statistics.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' order by funcname"
ch_pl_double|3
ch_sql_sec|3
```

The one that was folded is not there at all, and not because the counter missed it. There was no call to count. The function that is invisible in the function statistics is the cheapest of the three, and the one with the honest looking count of three is the one doing work per row, which is worth knowing before reading the view in the module on [[monitoring]] as if it were a list of the expensive things.

## The marking that decides the plan

Every function has a parallel marking, and a new one gets the careful value.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, proparallel from pg_proc where proname like 'ch#_%' escape '#' and pronamespace = 'public'::regnamespace order by proname"
ch_pl_double|u
ch_pl_rows|u
ch_sql_double|u
ch_sql_rows|u
ch_sql_sec|u
ch_sql_set|u
ch_sql_strict|u
ch_sql_vol|u
```

Unsafe means the planner will not use a parallel plan for any query that calls it. Here is the plan for the bare column, which uses the index on it.

```console runnable
$ psql -w -q -d learner -c "set max_parallel_workers_per_gather = 2" -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "explain (costs off) select count(*) from ch_t1 where n = 5"
                QUERY PLAN                
------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ch_t1
         Recheck Cond: (n = 5)
         ->  Bitmap Index Scan on ch_t1_n
               Index Cond: (n = 5)
(5 rows)
```

And the same count with the column wrapped in the function, which loses the index, because an index on a column is no help when the condition is about an expression.

```console runnable
$ psql -w -q -d learner -c "set max_parallel_workers_per_gather = 2" -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "explain (costs off) select count(*) from ch_t1 where ch_sql_double(n) = 10"
           QUERY PLAN           
--------------------------------
 Aggregate
   ->  Seq Scan on ch_t1
         Filter: ((n * 2) = 10)
(3 rows)
```

Two things to notice. The body was folded, so the filter is the multiplication rather than a call, and the plan is still not parallel. The marking was read before the folding happened, so a function that disappears from the plan can still have taken the parallel plan away with it. One statement changes that.

```console runnable
$ psql -w -d learner -c "alter function ch_sql_double(int) parallel safe"
ALTER FUNCTION
```

```console runnable
$ psql -w -q -d learner -c "set max_parallel_workers_per_gather = 2" -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "explain (costs off) select count(*) from ch_t1 where ch_sql_double(n) = 10"
               QUERY PLAN               
----------------------------------------
 Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Parallel Seq Scan on ch_t1
               Filter: ((n * 2) = 10)
(5 rows)
```

The same query, the same folded expression, and a parallel plan, with nothing different but the marking. The module on [[parallel-query-and-jit]] is about what the plan does with the workers; this is about the one word that decides whether it may ask for any.

## The two shapes of a SQL body

A SQL body can be written twice, and the two are not the same object. The first is the quoted string every language in this module uses. The second is the standard form, which is a parsed body rather than a string.

```console runnable
$ cat str.sql atom.sql
create function ch_str(lim int) returns bigint language sql stable as $x$
  select count(*) from ch_t2 where id <= lim
$x$;
create function ch_atom(lim int) returns bigint stable language sql
begin atomic
  select count(*) from ch_t2 where id <= lim;
end;
```

```console runnable
$ psql -w -d learner -c "$(cat str.sql)" -c "$(cat atom.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

The catalogue keeps them in different columns.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, prosrc <> '' as has_a_text_body, prosqlbody is not null as has_a_parsed_body from pg_proc where proname in ('ch_str', 'ch_atom') order by proname"
ch_atom|f|t
ch_str|t|f
```

The parsed one can be printed back, and what comes back is not what was typed. It is the parse tree rendered as SQL, with the columns of the table written out and the argument qualified by the function name, which is the clearest possible evidence that the server understood it rather than stored it.

```console runnable
$ psql -w -d learner -c "\sf ch_atom"
CREATE OR REPLACE FUNCTION public.ch_atom(lim integer)
 RETURNS bigint
 LANGUAGE sql
 STABLE
BEGIN ATOMIC
 SELECT count(*) AS count
    FROM ch_t2
   WHERE (ch_t2.id <= ch_atom.lim);
END
```

## What the parsed body is worth

Understanding it at creation time means the server knows what it refers to, and a dependency row says so.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select p.proname, count(d.objid) as dependency_rows_on_the_table from pg_proc p left join pg_depend d on d.objid = p.oid and d.refobjid = 'ch_t2'::regclass where p.proname in ('ch_str', 'ch_atom') group by p.proname order by p.proname"
ch_atom|1
ch_str|0
```

The string body has no such row, and the difference is the whole point. The table cannot be dropped while the parsed function refers to it.

```console runnable
$ psql -w -d learner -c "drop table ch_t2" 2>&1 | sed -n '1,3p'
ERROR:  cannot drop table ch_t2 because other objects depend on it
DETAIL:  function ch_atom(integer) depends on table ch_t2
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Dropping the function first lets the table go.

```console runnable
$ psql -w -d learner -c "drop function ch_atom(int)" -c "drop table ch_t2"
DROP FUNCTION
DROP TABLE
```

The function with the string body is still there, and still says it counts rows in a table that no longer exists. Nothing warned anybody, because nothing knew.

```console runnable
$ psql -w -d learner -tAc "select ch_str(2)" 2>&1 | sed -n '1,2p'
ERROR:  relation "ch_t2" does not exist
LINE 2:   select count(*) from ch_t2 where id <= lim
```

That failure arrives at whatever hour the function is next called. The parsed form moves it to the moment somebody tried to break it, which is the single best reason to prefer the standard body for a SQL function in a schema that people change, and the module on [[changing-a-live-schema]] is the other half of the argument.

## What a SQL body cannot say

The first wall anybody writing SQL bodies hits. A SQL body is a list of statements. It is not a program, and it has no way to choose between two of them.

```console runnable
$ cat ifelse.sql
create function ch_ifelse(v int) returns text language sql as $x$
  if v > 0 then
    select 'positive';
  else
    select 'not positive';
  end if;
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat ifelse.sql)" 2>&1 | sed -n '1,3p'
ERROR:  syntax error at or near "if"
LINE 2:   if v > 0 then
          ^
```

The parser is not being awkward. There is no such statement in SQL, so the language has nothing to offer here, and the answer is the other language the database already has.

```console runnable
$ cat plifelse.sql
create function ch_pl_ifelse(v int) returns text language plpgsql as $x$
begin
  if v > 0 then
    return 'positive';
  else
    return 'not positive';
  end if;
end
$x$;
```

```console runnable
$ psql -w -q -d learner -c "$(cat plifelse.sql)" > /dev/null ; psql -w -d learner -tA -F '|' -c "select ch_pl_ifelse(1) as given_one, ch_pl_ifelse(-1) as given_minus_one"
positive|not positive
```

That is the honest reason PL/pgSQL exists. Not speed, which it loses at, but the statements SQL does not have, and the module on [[functions-and-procedures]] is where the rest of them are.

## Trapping a failure

The other thing only the procedural language can do, and the one that changes how a system behaves rather than how it reads.

```console runnable
$ cat guard.sql sqlzero.sql
create function ch_guard(v int) returns text language plpgsql as $x$
begin
  return (1 / v)::text;
exception
  when division_by_zero then
    return 'it was zero';
end
$x$;
create function ch_sql_zero(v int) returns int language sql as $x$
  select 1 / v
$x$;
```

```console runnable
$ psql -w -q -d learner -c "$(cat guard.sql)" -c "$(cat sqlzero.sql)" > /dev/null ; echo "one body that traps and one that does not"
one body that traps and one that does not
```

The PL/pgSQL body catches the division and returns a sentence.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ch_guard(1) as given_one, ch_guard(0) as given_zero"
1|it was zero
```

The SQL body cannot, and the error goes straight to the client. The context line is worth reading, because it says the failure happened while the planner was folding the body, so a SQL function whose body cannot work is a planning error rather than a run time one.

```console runnable
$ psql -w -d learner -tAc "select ch_sql_zero(0)" 2>&1 | sed -n '1,2p'
ERROR:  division by zero
CONTEXT:  SQL function "ch_sql_zero" during inlining
```

## The loop and the statement

The comparison people reach for when they say a language is slow, which is almost always a comparison between two shapes rather than two languages. One PL/pgSQL function with a loop in it, updating one row at a time.

```console runnable
$ cat loop.sql
create function ch_loop() returns int language plpgsql as $x$
declare
  r record;
  c int := 0;
begin
  for r in select id from ch_t3 loop
    update ch_t3 set n = n + 1 where id = r.id;
    c := c + 1;
  end loop;
  return c;
end
$x$;
```

```console runnable
$ psql -w -q -d learner -c "$(cat loop.sql)" > /dev/null ; psql -w -d learner -tAc "select ch_loop() as rows_the_loop_touched"
2000
```

It does the work. Two thousand rows, one at a time, from inside the database.

```console runnable
$ psql -w -q -d learner -c "truncate ch_t3" -c "insert into ch_t3 select id, n from ch_t1" > /dev/null ; echo "the table is back to two thousand rows"
the table is back to two thousand rows
```

```console runnable
$ psql -w -q -d learner -c "\timing on" -c "update ch_t3 set n = n + 1" -c "select ch_loop()" 2>&1 | awk '/^Time:/ {t[++i] = $2} END {print (t[2] > t[1] * 20) ? "the loop took more than twenty times as long as the one statement" : "the loop took less than twenty times as long as the one statement"}'
the loop took more than twenty times as long as the one statement
```

Twenty times is the bucket this measurement is reported in, because a number of milliseconds changes with the machine and the moment, and a bucket does not. The language was not the problem. The loop was. The same work as one statement is one plan, one pass and one commit, and the module on [[writing-data]] is full of statements that replace loops.

## What a call costs per row

With the shape held still, the cost of the call itself is measurable. Two hundred thousand rows, three ways of doubling a number.

```console runnable
$ psql -w -q -d learner -c "\timing on" -c "select sum(n * 2) from generate_series(1, 200000) as n" -c "select sum(ch_sql_double(n)) from generate_series(1, 200000) as n" -c "select sum(ch_pl_double(n)) from generate_series(1, 200000) as n" 2>&1 | awk '/^Time:/ {t[++i] = $2} END {print (t[2] < t[1] * 1.5) ? "the folded function cost what the plain expression cost" : "the folded function cost more than the plain expression"; print (t[3] > t[1] * 2) ? "the plpgsql function cost more than twice the plain expression" : "the plpgsql function cost less than twice the plain expression"}'
the folded function cost what the plain expression cost
the plpgsql function cost more than twice the plain expression
```

The folded function costs what writing the expression costs, because after the planner is finished they are the same plan. The procedural one costs more, and that is the price of the call rather than the price of the arithmetic. For two thousand rows nobody will notice. For a column in a nightly job over a hundred million rows it is the whole runtime.

## When the answer is a language you have to install

Nothing above gets outside the database. When the job needs a library, a text format nobody has implemented in SQL, or anything on the machine, the answer is one of the languages the first lesson of this module is about, and the cost is in the control file.

```console runnable
$ for E in plperl plperlu pltcl pltclu plpython3u; do printf '%s %s\n' "$E" "$(grep -c '^trusted' "$(pg_config --sharedir)/extension/$E.control")"; done
plperl 1
plperlu 0
pltcl 1
pltclu 0
plpython3u 0
```

One for each language that has a trusted form, zero for the ones that do not, and the zeros are the ones that need a superuser to install and give anybody who may write a function the run of the machine. That is a decision about the server rather than about the schema, and most databases have made it by not making it.

```console runnable
$ psql -w -d learner -tAc "select count(*) as untrusted_functions_in_this_database from pg_proc p join pg_language l on l.oid = p.prolang where l.lanpltrusted = false and p.pronamespace <> 'pg_catalog'::regnamespace"
0
```

## When the answer is C

The language with no handler, which the lesson before this one is about. The decision shows in two places. The first is who owns the directory a library has to be installed into.

```console runnable
$ stat -c '%U %G %a %n' "$(pg_config --pkglibdir)"
root root 755 /usr/lib/postgresql/18/lib
```

Root owns it, so adding a function in C means a build, a file on the server and somebody with root, every time, on every machine the database runs on. The second is where the C functions in this database are.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select n.nspname, count(*) as c_functions from pg_proc p join pg_language l on l.oid = p.prolang join pg_namespace n on n.oid = p.pronamespace where l.lanname = 'c' group by n.nspname order by n.nspname"
pg_catalog|89
```

All of them are the server's own. A database with C functions of its own is a database that has taken on a build and a crash risk in exchange for something the other languages genuinely cannot do, which is a new type, a new operator class or an aggregate in the module on [[extending-sql]], and the module on [[server-programming-in-c]] is what that commitment looks like.

## When the answer is no function at all

The choice nobody writes down, which is to leave the logic in the application. It is the right answer often, and the way to tell is to ask where the data has to be while the work happens. One row crosses the wire when the counting happens in the database.

```console runnable
$ psql -w -d learner -tAc "select count(*) from ch_t1 where n = 5" | wc -l
1
```

Two thousand cross it when the counting happens in the client.

```console runnable
$ psql -w -d learner -tAc "select n from ch_t1" | wc -l
2000
```

And a round trip is not free. Twenty small questions against one, measured by the clock rather than argued about.

```console runnable
$ cat trips.sh
T0=$(date +%s%N)
for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  psql -w -d learner -tAc "select count(*) from ch_t1 where n = $I" > /dev/null
done
T1=$(date +%s%N)
psql -w -d learner -tAc "select count(*) from ch_t1 where n between 1 and 20" > /dev/null
T2=$(date +%s%N)
R=$(( (T1 - T0) / (T2 - T1) ))
if [ "$R" -gt 5 ]; then
  echo "the twenty commands took more than five times as long as the one statement"
else
  echo "the twenty commands took less than five times as long as the one statement"
fi
```

```console runnable
$ sh trips.sh
the twenty commands took more than five times as long as the one statement
```

The rule the measurement supports is not that logic belongs in the database. It is that the work belongs where the data is, and a filter, an aggregate or a join is work of exactly that kind, while a decision about what to show somebody is not, and the module on [[from-application-code]] is where the other side of the line is.

## The same question in MySQL

A much shorter question there, because there is one language and the choice is between using it and not. A small table and an index.

```console runnable
$ mysql learner -e "drop table if exists ch_t1; create table ch_t1 (id int primary key, n int, key (n)); insert into ch_t1 (id, n) select 1, 1 union select 2, 2 union select 3, 3; select count(*) as n from ch_t1"
n
3
```

A function in the one language it has, which is perfectly capable of this.

```console runnable
$ mysql learner -e "drop function if exists ch_double; create function ch_double(v int) returns int deterministic return v * 2; select ch_double(21) as answer"
answer
42
```

The column that says which language says what it always says.

```console runnable
$ mysql learner -e "select routine_name, external_language, is_deterministic from information_schema.routines where routine_schema = 'learner' and routine_name = 'ch_double'"
ROUTINE_NAME	EXTERNAL_LANGUAGE	IS_DETERMINISTIC
ch_double	SQL	YES
```

What it does not have is the folding. The bare column uses the index.

```console runnable
$ mysql learner -e "explain select count(*) from ch_t1 where n = 2" | awk 'NR == 2 {print "access type " $5 ", key used " $7 ", rows examined " $10}'
access type ref, key used n, rows examined 1
```

The same condition through the function does not.

```console runnable
$ mysql learner -e "explain select count(*) from ch_t1 where ch_double(n) = 4" | awk 'NR == 2 {print "access type " $5 ", key used " $7 ", rows examined " $10}'
access type index, key used n, rows examined 3
```

The function is not taken apart, so the server reads every row in the index and calls the function for each one, which is the same trap as a function in a PostgreSQL filter and without the option of a body that can be folded away. The way out there is the same as the way out here, which is to write the expression in the statement, and on a big table to index the expression instead.

```console runnable
$ mysql learner -e "drop function ch_double; drop table ch_t1; select count(*) as lab_objects from information_schema.routines where routine_schema = 'learner'"
lab_objects
0
```

## And in SQLite

The shortest answer of the three. There is no statement for creating a function at all.

```console runnable
$ rm -f ch.db ; sqlite3 ch.db "create table ch_t1 (id integer primary key, n int); insert into ch_t1 values (1,1),(2,2),(3,3); create index ch_t1_n on ch_t1 (n); select count(*) as rows_in_the_table from ch_t1"
3
```

```console runnable
$ sqlite3 ch.db "create function ch_double(v) returns int as 'select v * 2'" 2>&1 | sed -n '1,2p'
Error: in prepare, near "function": syntax error
  create function ch_double(v) returns int as 'select v * 2'
```

The functions it has are the ones it was compiled with.

```console runnable
$ sqlite3 ch.db "select count(*) as compiled_in_functions from pragma_function_list"
211
```

Which means the choice in SQLite is between SQL in the statement and code in the application holding the library, with nothing in between, and the planner's half of the question is the same as everywhere else.

```console runnable
$ sqlite3 -table ch.db "explain query plan select count(*) from ch_t1 where n = 2"
QUERY PLAN
`--SEARCH ch_t1 USING COVERING INDEX ch_t1_n (n=?)
```

## Clearing up

```console runnable
$ psql -w -q -d learner -c "drop function ch_sql_double(int)" -c "drop function ch_pl_double(int)" -c "drop function ch_sql_vol(int)" -c "drop function ch_sql_sec(int)" -c "drop function ch_sql_set(int)" -c "drop function ch_sql_strict(int)" -c "drop function ch_sql_rows(int)" -c "drop function ch_pl_rows(int)" -c "drop function ch_pl_ifelse(int)" -c "drop function ch_guard(int)" -c "drop function ch_sql_zero(int)" -c "drop function ch_loop()" -c "drop function ch_str(int)" -c "drop table ch_t1, ch_t3" > /dev/null ; echo "every lab function and both tables are gone"
every lab function and both tables are gone
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'ch#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'ch#_%' escape '#') as lab_relations from pg_language"
4|0|0
```

## What to remember

A SQL function body is folded into the calling plan when it can be, which means it costs what writing the expression costs and leaves no call behind. A PL/pgSQL body cannot be folded, so it is a call per row and the planner cannot see inside it.

Four things stop the folding and are worth knowing by heart. Security definer stops it, a clause that sets a parameter stops it, and volatile and strict do not.

A set returning PL/pgSQL function is estimated at a thousand rows whatever it returns, because that is the catalogue default. One clause on the function changes the number, and nothing checks it.

A folded function never appears in the function statistics, because there was no call to count. The functions you can see there are the ones that cost a call.

A new function is parallel unsafe, and an unsafe function in a query rules out a parallel plan even when its body is folded away. The marking is read before the folding.

A SQL body written as a parsed body rather than a quoted string is understood at creation time, records a dependency on what it refers to, and is printed back from the parse tree. A quoted body refers to nothing until it runs, and fails then.

PL/pgSQL is the answer when the job needs a statement SQL does not have, which in practice means choosing between branches, looping, or trapping an error.

A loop in a procedural language is almost never a language problem. One statement that does the same work is one plan and one pass, and the difference is measured in tens of times rather than per cent.

An untrusted language is a decision about the machine and not about the schema, C adds a build and a crash risk to every machine the database runs on, and application code is the right answer whenever the work is not about the data.

```quiz
id: cl-q1
question: A plan over a SQL function shows the arithmetic and never names the function. What happened?
options:
  - text: The planner replaced the call with the body, so the function is not there to be called at run time
    correct: true
    explain: A SQL body that is one statement can be substituted into the calling query, and the planner does that before it costs anything. What is left is an expression the planner can see through, which is why the output line shows the multiplication rather than the function name. A PL/pgSQL body cannot be substituted, because its text is not a query, so the call stays in the plan and happens once per row.
  - text: The function was cached from an earlier call, so the plan reuses the result
    why: There is no result cache. The body was substituted at plan time, which is a rewrite rather than a cache.
  - text: The function was compiled into the backend when it was created
    why: Nothing is compiled. The body is stored as text or as a parsed tree and substituted into the query.
  - text: Explain hides function calls unless verbose is asked for
    why: The verbose output is what shows the substitution. A PL/pgSQL call appears in the same output under its own name.
```

```quiz
id: cl-q2
question: Which of these stops a one statement SQL body from being folded into the calling query?
options:
  - text: Declaring it security definer, or giving it a clause that sets a parameter
    correct: true
    explain: Both of those have to happen around the call rather than inside the query, so the call cannot be dissolved into it. Volatility and strictness do not stop the folding at all, which surprises people who expect volatile to mean the planner keeps its hands off.
  - text: Declaring it volatile
    why: A volatile one statement SQL body is still folded. The label changes when the planner may evaluate an expression, not whether the body can be substituted.
  - text: Declaring it strict
    why: Strictness is a rule about null arguments. The body is still substituted.
  - text: Giving it a cost or a row estimate
    why: Those are inputs to costing. They do not prevent the substitution, and for a folded body they are never used.
```

```quiz
id: cl-q3
question: A set returning PL/pgSQL function over a table of two thousand rows is estimated at a thousand rows whatever argument it is given. Where does the thousand come from?
options:
  - text: From the function's own row estimate, which defaults to a thousand and can be changed with one statement
    correct: true
    explain: The planner has no idea what will come out of a function body, so it uses the number stored beside the function. The default is a thousand, and altering the function to say ten changes the estimate to ten. A folded SQL body needs none of this, because what gets planned is the underlying query with its real statistics.
  - text: From the table's statistics, rounded to the nearest thousand
    why: The table has two thousand rows and its statistics are accurate. The thousand has nothing to do with them.
  - text: From a sample the planner takes by running the function once
    why: The planner never runs the function. That is the whole reason it needs a stored number.
  - text: From the default statistics target, which is a hundred multiplied by ten
    why: The statistics target controls how much of a column is sampled. The row estimate is its own setting on the function.
```

```quiz
id: cl-q4
question: With the function statistics switched on, a statement calls two functions over three rows each and only two of the four functions in the query appear in the view. Why are the other two missing?
options:
  - text: Because their bodies were folded into the query, so no function call ever happened to count
    correct: true
    explain: The counter is incremented when a function is entered. A folded body is not entered, because there is no longer a function there. This is the reading to keep, since an empty row in that view is as likely to mean the function was dissolved into the query as to mean nobody called it.
  - text: Because the view only counts functions in languages that need a handler
    why: The language is not the test. A SQL body that cannot be folded does get counted.
  - text: Because the statistics are flushed asynchronously and two of them had not arrived yet
    why: Reading in a later session does not make them appear. They were never counted.
  - text: Because the view ignores functions that return a single value
    why: It counts scalar functions. The two that appear in the reading return single values.
```

```quiz
id: cl-q5
question: A count over a bare column gets a parallel plan. The same count through a newly created function does not, even though the function's body is folded. Why?
options:
  - text: Because every new function is marked parallel unsafe, and the marking is consulted before the folding
    correct: true
    explain: The default for a new function is unsafe, which is the safe assumption since the server has no way to know what a body does. That marking is read while the planner decides whether a parallel plan is allowed, which is before the body is substituted, so a folded function still costs the query its parallelism. Marking it parallel safe brings the gather back.
  - text: Because folding and parallel plans are mutually exclusive
    why: A folded function marked parallel safe gets a parallel plan. The folding is not the problem.
  - text: Because the function makes the query too cheap to be worth parallelising
    why: The same query over the bare column is parallelised. The cost did not change.
  - text: Because a parallel worker cannot call a function it did not create
    why: Workers call functions routinely. The marking is what decides whether they are allowed to.
```

```quiz
id: cl-q6
question: The same one statement body is written twice, once as a quoted string and once with begin atomic. What does the parsed form record that the quoted one does not?
options:
  - text: A parsed tree and a dependency row on the table, so the table cannot be dropped while the function exists
    correct: true
    explain: The parsed form is resolved when the function is created, which is why there is something to depend on and why the drop names the function as the reason it is refused. The quoted form stores text that nobody has looked at, so the drop goes through and the function fails at its first call afterwards with the relation not existing and a line number inside the body.
  - text: The text of the body, which the quoted form discards
    why: The quoted form is the one that keeps the text. The parsed form stores a tree and leaves the text column empty.
  - text: A plan for the body, so later calls skip planning
    why: It stores a parse tree rather than a plan. Planning still happens per call.
  - text: Nothing, since the two forms differ only in how the statement is typed
    why: One of them has a dependency row and the other does not, which is the difference the refused drop makes visible.
```

```quiz
id: cl-q7
question: A division by zero inside a folded SQL function reports the error with a context line saying the function was being inlined. What does that tell you about trapping it?
options:
  - text: That there is nowhere in a SQL body to trap it, since a SQL body is one statement and has no exception block
    correct: true
    explain: SQL bodies have no control flow of any kind, so a body that needs a condition, a loop or a trap has to be PL/pgSQL. The context line is the server saying where the failing expression came from, and the same work in a PL/pgSQL body with an exception block returns a value instead of failing.
  - text: That the error can be trapped by declaring the function stable
    why: Volatility has nothing to do with error handling.
  - text: That inlining caused the error and a body that was not folded would succeed
    why: The division fails either way. The context line names where the expression came from.
  - text: That the trap has to be written in the calling statement instead
    why: A statement has no exception handling either. The trap belongs in a PL/pgSQL body.
```

```quiz
id: cl-q8
question: A PL/pgSQL loop that updates two thousand rows one at a time takes more than twenty times as long as the single update that does the same work. What does the measurement blame?
options:
  - text: The two thousand separate statements, each planned and executed on its own
    correct: true
    explain: The language is not the cost. Each iteration is a statement with its own plan and its own pass over the table, and two thousand of them cannot be as cheap as one. The same reading applies to a loop written in any language, including one in the application, which is why the advice is to write the set operation rather than to pick a faster language.
  - text: PL/pgSQL being an interpreted language
    why: The interpreter is a small part of it. A loop in a compiled language making two thousand statements costs the same.
  - text: The overhead of entering the function two thousand times
    why: The function is entered once. The loop is inside it.
  - text: The exception handling PL/pgSQL wraps every statement in
    why: There is no exception block in this body, and the cost of one would not account for the difference.
```

```quiz
id: cl-q9
question: Over two hundred thousand rows, a folded SQL function costs what the plain expression costs and a PL/pgSQL one costs more than twice as much. What does that say about where simple per row work belongs?
options:
  - text: In the statement, or in a SQL body that the planner can fold into it
    correct: true
    explain: A folded body is the expression, so it costs the same. A PL/pgSQL body is a call per row into an interpreter, which is the price of the control flow it offers and is wasted on arithmetic that needs none. The rule that follows is to reach for PL/pgSQL when the work needs something SQL cannot say, and to leave everything else where the planner can see it.
  - text: In a PL/pgSQL function, since the per row cost is small in absolute terms
    why: It more than doubles the cost of the whole statement for work the statement could do itself.
  - text: In the application, where a real programming language is faster per row
    why: That adds a round trip per row, which the trip measurement shows costs far more than either option here.
  - text: In a C function, which is the only way to avoid the per row cost
    why: The folded SQL body already costs what the expression costs. There is nothing left for C to win here.
```

```task
id: p-cl-folding
title: "What the planner does with each body"
folder: /home/learner/lab/lang-folding
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lang-folding
  cd /home/learner/lab/lang-folding
  rm -f plans.txt rules.txt stats.txt parallel.txt
  psql -w -q -d learner -c "drop table if exists ka_t1 cascade" > /dev/null 2>&1
  for P in ka_sql ka_pl ka_vol ka_sec ka_set ka_strict; do psql -w -q -d learner -c "drop function if exists $P(int) cascade" > /dev/null 2>&1; done
  psql -w -q -d learner -c "create table ka_t1 (id int primary key, n int)" -c "insert into ka_t1 select g, g % 100 from generate_series(1, 2000) as g" -c "create index ka_t1_n on ka_t1 (n)" -c "analyze ka_t1" > /dev/null
  cat > sql.sql <<'KA1'
  create function ka_sql(v int) returns int language sql immutable as $x$
    select v * 2
  $x$;
  KA1
  cat > pl.sql <<'KA2'
  create function ka_pl(v int) returns int language plpgsql immutable as $x$
  begin
    return v * 2;
  end
  $x$;
  KA2
  cat > vol.sql <<'KA3'
  create function ka_vol(v int) returns int language sql volatile as $x$
    select v * 2
  $x$;
  KA3
  cat > sec.sql <<'KA4'
  create function ka_sec(v int) returns int language sql immutable security definer as $x$
    select v * 2
  $x$;
  KA4
  cat > setc.sql <<'KA5'
  create function ka_set(v int) returns int language sql immutable set search_path = pg_catalog as $x$
    select v * 2
  $x$;
  KA5
  cat > strict.sql <<'KA6'
  create function ka_strict(v int) returns int language sql immutable strict as $x$
    select v * 2
  $x$;
  KA6
goal: |
  Six function bodies and a table are already in the folder. Find out which
  of them the planner folds into the calling query, and what each reading of the
  server says once it has.

  1. `plans.txt` -- the two bodies that answer the same, with the plan each one
     gives
  2. `rules.txt` -- the four variants with what each plan says about the folding,
     and the four of them in the catalogue
  3. `stats.txt` -- the default for counting calls, one statement over three rows,
     and what the statistics hold afterwards
  4. `parallel.txt` -- the marking every new function gets, the bare column beside
     the same count through the function, and the one word that changes it
hints:
  - 'The verbose output line under the scan is where the folding shows, rather than the plan as a whole.'
  - 'Two of the four variants are folded and two are not, and volatility is not one of the two that matter.'
  - 'The call counter has to be switched on in the same session as the calls, and read in a later one.'
  - 'Every new function is parallel unsafe, and one statement changes that.'
solution: |
  cd /home/learner/lab/lang-folding
  rm -f plans.txt rules.txt stats.txt parallel.txt
  echo "the two bodies:" >> plans.txt
  cat sql.sql pl.sql >> plans.txt
  psql -w -q -d learner -c "$(cat sql.sql)" -c "$(cat pl.sql)" > /dev/null
  echo "they answer the same:" >> plans.txt
  psql -w -d learner -tA -F '|' -c "select ka_sql(21) as from_sql, ka_pl(21) as from_plpgsql" >> plans.txt
  echo "the plan with the SQL body:" >> plans.txt
  psql -w -d learner -c "explain (verbose, costs off) select ka_sql(id) from ka_t1 where id = 7" >> plans.txt
  echo "the plan with the PL/pgSQL body:" >> plans.txt
  psql -w -d learner -c "explain (verbose, costs off) select ka_pl(id) from ka_t1 where id = 7" >> plans.txt
  psql -w -q -d learner -c "$(cat vol.sql)" -c "$(cat sec.sql)" -c "$(cat setc.sql)" -c "$(cat strict.sql)" > /dev/null
  echo "volatile:" >> rules.txt
  psql -w -d learner -c "explain (verbose, costs off) select ka_vol(id) from ka_t1 where id = 7" | sed -n '4p' >> rules.txt
  echo "strict:" >> rules.txt
  psql -w -d learner -c "explain (verbose, costs off) select ka_strict(id) from ka_t1 where id = 7" | sed -n '4p' >> rules.txt
  echo "security definer:" >> rules.txt
  psql -w -d learner -c "explain (verbose, costs off) select ka_sec(id) from ka_t1 where id = 7" | sed -n '4p' >> rules.txt
  echo "a clause that sets a parameter:" >> rules.txt
  psql -w -d learner -c "explain (verbose, costs off) select ka_set(id) from ka_t1 where id = 7" | sed -n '4p' >> rules.txt
  echo "the four of them in the catalogue:" >> rules.txt
  psql -w -d learner -tA -F '|' -c "select proname, provolatile, proisstrict, prosecdef, proconfig is not null as has_a_set_clause from pg_proc where proname like 'ka#_%' escape '#' and pronamespace = 'public'::regnamespace order by proname" >> rules.txt
  echo "the default for counting calls:" >> stats.txt
  psql -w -d learner -tAc "show track_functions" >> stats.txt
  psql -w -d learner -c "select pg_stat_reset()" > /dev/null
  echo "one statement, three rows, three functions:" >> stats.txt
  psql -w -q -d learner -tA -F '|' -c "set track_functions = 'all'" -c "select ka_sql(id), ka_pl(id), ka_sec(id) from ka_t1 where id <= 3" >> stats.txt
  echo "what the statistics hold afterwards:" >> stats.txt
  psql -w -d learner -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' order by funcname" >> stats.txt
  echo "the marking every new function gets:" >> parallel.txt
  psql -w -d learner -tA -F '|' -c "select proname, proparallel from pg_proc where proname like 'ka#_%' escape '#' and pronamespace = 'public'::regnamespace order by proname" >> parallel.txt
  echo "the bare column:" >> parallel.txt
  psql -w -q -d learner -c "set max_parallel_workers_per_gather = 2" -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "explain (costs off) select count(*) from ka_t1 where n = 5" >> parallel.txt
  echo "the same count through the function:" >> parallel.txt
  psql -w -q -d learner -c "set max_parallel_workers_per_gather = 2" -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "explain (costs off) select count(*) from ka_t1 where ka_sql(n) = 10" >> parallel.txt
  echo "and with one word changed:" >> parallel.txt
  psql -w -q -d learner -c "alter function ka_sql(int) parallel safe" > /dev/null
  psql -w -q -d learner -c "set max_parallel_workers_per_gather = 2" -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set min_parallel_table_scan_size = 0" -c "explain (costs off) select count(*) from ka_t1 where ka_sql(n) = 10" >> parallel.txt
  psql -w -q -d learner -c "drop function ka_sql(int)" -c "drop function ka_pl(int)" -c "drop function ka_vol(int)" -c "drop function ka_sec(int)" -c "drop function ka_set(int)" -c "drop function ka_strict(int)" -c "drop table ka_t1" > /dev/null
  echo "what is left:" >> parallel.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'ka#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'ka#_%' escape '#') as lab_relations from pg_language" >> parallel.txt
checks:
  - name: "the plan each body gives"
    run: cd /home/learner/lab/lang-folding && test -s plans.txt && cat plans.txt
    expect: |
      the two bodies:
      create function ka_sql(v int) returns int language sql immutable as $x$
        select v * 2
      $x$;
      create function ka_pl(v int) returns int language plpgsql immutable as $x$
      begin
        return v * 2;
      end
      $x$;
      they answer the same:
      42|42
      the plan with the SQL body:
                          QUERY PLAN                    
      --------------------------------------------------
       Index Only Scan using ka_t1_pkey on public.ka_t1
         Output: (id * 2)
         Index Cond: (ka_t1.id = 7)
      (3 rows)

      the plan with the PL/pgSQL body:
                          QUERY PLAN                    
      --------------------------------------------------
       Index Only Scan using ka_t1_pkey on public.ka_t1
         Output: ka_pl(id)
         Index Cond: (ka_t1.id = 7)
      (3 rows)
  - name: "what stops the folding"
    run: cd /home/learner/lab/lang-folding && test -s rules.txt && cat rules.txt
    expect: |
      volatile:
         Output: (id * 2)
      strict:
         Output: (id * 2)
      security definer:
         Output: ka_sec(id)
      a clause that sets a parameter:
         Output: ka_set(id)
      the four of them in the catalogue:
      ka_pl|i|f|f|f
      ka_sec|i|f|t|f
      ka_set|i|f|f|t
      ka_sql|i|f|f|f
      ka_strict|i|t|f|f
      ka_vol|v|f|f|f
  - name: "what the statistics counted"
    run: cd /home/learner/lab/lang-folding && test -s stats.txt && cat stats.txt
    expect: |
      the default for counting calls:
      none
      one statement, three rows, three functions:
      2|2|2
      4|4|4
      6|6|6
      what the statistics hold afterwards:
      ka_pl|3
      ka_sec|3
  - name: "the parallel marking"
    run: cd /home/learner/lab/lang-folding && test -s parallel.txt && cat parallel.txt
    expect: |
      the marking every new function gets:
      ka_pl|u
      ka_sec|u
      ka_set|u
      ka_sql|u
      ka_strict|u
      ka_vol|u
      the bare column:
                            QUERY PLAN                      
      ------------------------------------------------------
       Finalize Aggregate
         ->  Gather
               Workers Planned: 2
               ->  Partial Aggregate
                     ->  Parallel Bitmap Heap Scan on ka_t1
                           Recheck Cond: (n = 5)
                           ->  Bitmap Index Scan on ka_t1_n
                                 Index Cond: (n = 5)
      (8 rows)

      the same count through the function:
                 QUERY PLAN           
      --------------------------------
       Aggregate
         ->  Seq Scan on ka_t1
               Filter: ((n * 2) = 10)
      (3 rows)

      and with one word changed:
                     QUERY PLAN               
      ----------------------------------------
       Aggregate
         ->  Gather
               Workers Planned: 2
               ->  Parallel Seq Scan on ka_t1
                     Filter: ((n * 2) = 10)
      (5 rows)

      what is left:
      4|0|0
```

```task
id: p-cl-bodies
title: "The two shapes of a SQL body"
folder: /home/learner/lab/lang-bodies
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lang-bodies
  cd /home/learner/lab/lang-bodies
  rm -f bodies.txt deps.txt cannot.txt estimates.txt
  psql -w -q -d learner -c "drop table if exists kb_t1, kb_t2 cascade" > /dev/null 2>&1
  for P in kb_str kb_atom kb_ifelse kb_plifelse kb_guard kb_zero kb_sqlrows kb_plrows; do psql -w -q -d learner -c "drop function if exists $P(int) cascade" > /dev/null 2>&1; done
  psql -w -q -d learner -c "create table kb_t1 (id int primary key, n int)" -c "insert into kb_t1 select g, g % 100 from generate_series(1, 2000) as g" -c "analyze kb_t1" > /dev/null
  psql -w -q -d learner -c "create table kb_t2 (id int, note text)" -c "insert into kb_t2 values (1, 'one'), (2, 'two')" > /dev/null
  cat > str.sql <<'KB1'
  create function kb_str(lim int) returns bigint language sql stable as $x$
    select count(*) from kb_t2 where id <= lim
  $x$;
  KB1
  cat > atom.sql <<'KB2'
  create function kb_atom(lim int) returns bigint stable language sql
  begin atomic
    select count(*) from kb_t2 where id <= lim;
  end;
  KB2
  cat > ifelse.sql <<'KB3'
  create function kb_ifelse(v int) returns text language sql as $x$
    if v > 0 then
      select 'positive';
    else
      select 'not positive';
    end if;
  $x$;
  KB3
  cat > plifelse.sql <<'KB4'
  create function kb_plifelse(v int) returns text language plpgsql as $x$
  begin
    if v > 0 then
      return 'positive';
    else
      return 'not positive';
    end if;
  end
  $x$;
  KB4
  cat > guard.sql <<'KB5'
  create function kb_guard(v int) returns text language plpgsql as $x$
  begin
    return (1 / v)::text;
  exception
    when division_by_zero then
      return 'it was zero';
  end
  $x$;
  KB5
  cat > zero.sql <<'KB6'
  create function kb_zero(v int) returns int language sql as $x$
    select 1 / v
  $x$;
  KB6
  cat > sqlrows.sql <<'KB7'
  create function kb_sqlrows(lim int) returns setof kb_t1 language sql stable as $x$
    select * from kb_t1 where id <= lim
  $x$;
  KB7
  cat > plrows.sql <<'KB8'
  create function kb_plrows(lim int) returns setof kb_t1 language plpgsql stable as $x$
  begin
    return query select * from kb_t1 where id <= lim;
  end
  $x$;
  KB8
goal: |
  The bodies are already written into the folder. Read the difference between
  a body stored as text and one stored as a parsed tree, then find the two things
  a SQL body cannot do at all.

  1. `bodies.txt` -- the same body written twice, with what the catalogue kept for
     each and the parsed one printed back
  2. `deps.txt` -- the dependency rows on the table, the drop it refuses, and what
     the other body does once the table is gone
  3. `cannot.txt` -- what a SQL body cannot say, the same thing in the other
     language, and a failure trapped beside the same failure untrapped
  4. `estimates.txt` -- the plan and the estimate for each set returning body,
     where that number comes from, the clause that changes it, and nothing left
     behind
hints:
  - 'One of the two forms is resolved when the function is created, which is what gives it something to depend on.'
  - 'Drop the parsed function first and the table goes without complaint.'
  - 'A SQL body is one statement, so it has no condition, no loop and no exception block.'
  - 'The thousand in the estimate is stored beside the function rather than read from the table.'
solution: |
  cd /home/learner/lab/lang-bodies
  rm -f bodies.txt deps.txt cannot.txt estimates.txt
  echo "the same body written twice:" >> bodies.txt
  cat str.sql atom.sql >> bodies.txt
  psql -w -q -d learner -c "$(cat str.sql)" -c "$(cat atom.sql)" > /dev/null
  echo "what the catalogue kept for each:" >> bodies.txt
  psql -w -d learner -tA -F '|' -c "select proname, prosrc <> '' as has_a_text_body, prosqlbody is not null as has_a_parsed_body from pg_proc where proname in ('kb_str', 'kb_atom') order by proname" >> bodies.txt
  echo "the parsed one printed back:" >> bodies.txt
  psql -w -d learner -c "\sf kb_atom" >> bodies.txt
  echo "the dependency rows on the table:" >> deps.txt
  psql -w -d learner -tA -F '|' -c "select p.proname, count(d.objid) as dependency_rows_on_the_table from pg_proc p left join pg_depend d on d.objid = p.oid and d.refobjid = 'kb_t2'::regclass where p.proname in ('kb_str', 'kb_atom') group by p.proname order by p.proname" >> deps.txt
  echo "dropping the table:" >> deps.txt
  psql -w -d learner -c "drop table kb_t2" >> deps.txt 2>&1
  echo "and after the parsed function goes:" >> deps.txt
  psql -w -d learner -c "drop function kb_atom(int)" -c "drop table kb_t2" >> deps.txt 2>&1
  echo "what the other one does now:" >> deps.txt
  psql -w -d learner -tAc "select kb_str(2)" 2>&1 | sed -n '1,2p' >> deps.txt
  echo "what a SQL body cannot say:" >> cannot.txt
  cat ifelse.sql >> cannot.txt
  psql -w -d learner -c "$(cat ifelse.sql)" 2>&1 | sed -n '1,3p' >> cannot.txt
  echo "the same thing in the other language:" >> cannot.txt
  psql -w -q -d learner -c "$(cat plifelse.sql)" > /dev/null
  psql -w -d learner -tA -F '|' -c "select kb_plifelse(1) as given_one, kb_plifelse(-1) as given_minus_one" >> cannot.txt
  echo "a failure trapped:" >> cannot.txt
  psql -w -q -d learner -c "$(cat guard.sql)" -c "$(cat zero.sql)" > /dev/null
  psql -w -d learner -tA -F '|' -c "select kb_guard(1) as given_one, kb_guard(0) as given_zero" >> cannot.txt
  echo "and the same failure in a SQL body:" >> cannot.txt
  psql -w -d learner -tAc "select kb_zero(0)" 2>&1 | sed -n '1,2p' >> cannot.txt
  psql -w -q -d learner -c "$(cat sqlrows.sql)" -c "$(cat plrows.sql)" > /dev/null
  echo "the plan for the SQL body:" >> estimates.txt
  psql -w -d learner -c "explain (costs off) select * from kb_sqlrows(10)" >> estimates.txt
  echo "the plan for the PL/pgSQL body:" >> estimates.txt
  psql -w -d learner -c "explain (costs off) select * from kb_plrows(10)" >> estimates.txt
  echo "what each one is estimated at:" >> estimates.txt
  psql -w -d learner -c "explain select * from kb_sqlrows(10)" | grep -o 'rows=[0-9]*' | head -1 >> estimates.txt
  psql -w -d learner -c "explain select * from kb_plrows(10)" | grep -o 'rows=[0-9]*' | head -1 >> estimates.txt
  echo "where that number comes from:" >> estimates.txt
  psql -w -d learner -tA -F '|' -c "select proname, prorows from pg_proc where proname in ('kb_sqlrows', 'kb_plrows') order by proname" >> estimates.txt
  echo "and with the clause that changes it:" >> estimates.txt
  psql -w -q -d learner -c "alter function kb_plrows(int) rows 10" > /dev/null
  psql -w -d learner -c "explain select * from kb_plrows(10)" | grep -o 'rows=[0-9]*' | head -1 >> estimates.txt
  psql -w -q -d learner -c "drop function kb_str(int)" -c "drop function kb_plifelse(int)" -c "drop function kb_guard(int)" -c "drop function kb_zero(int)" -c "drop function kb_sqlrows(int)" -c "drop function kb_plrows(int)" -c "drop table kb_t1" > /dev/null
  echo "what is left:" >> estimates.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'kb#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'kb#_%' escape '#') as lab_relations from pg_language" >> estimates.txt
checks:
  - name: "the two shapes of a body"
    run: cd /home/learner/lab/lang-bodies && test -s bodies.txt && cat bodies.txt
    expect: |
      the same body written twice:
      create function kb_str(lim int) returns bigint language sql stable as $x$
        select count(*) from kb_t2 where id <= lim
      $x$;
      create function kb_atom(lim int) returns bigint stable language sql
      begin atomic
        select count(*) from kb_t2 where id <= lim;
      end;
      what the catalogue kept for each:
      kb_atom|f|t
      kb_str|t|f
      the parsed one printed back:
      CREATE OR REPLACE FUNCTION public.kb_atom(lim integer)
       RETURNS bigint
       LANGUAGE sql
       STABLE
      BEGIN ATOMIC
       SELECT count(*) AS count
          FROM kb_t2
         WHERE (kb_t2.id <= kb_atom.lim);
      END
  - name: "the dependency and the refused drop"
    run: cd /home/learner/lab/lang-bodies && test -s deps.txt && cat deps.txt
    expect: |
      the dependency rows on the table:
      kb_atom|1
      kb_str|0
      dropping the table:
      ERROR:  cannot drop table kb_t2 because other objects depend on it
      DETAIL:  function kb_atom(integer) depends on table kb_t2
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      and after the parsed function goes:
      DROP FUNCTION
      DROP TABLE
      what the other one does now:
      ERROR:  relation "kb_t2" does not exist
      LINE 2:   select count(*) from kb_t2 where id <= lim
  - name: "what a SQL body cannot say"
    run: cd /home/learner/lab/lang-bodies && test -s cannot.txt && cat cannot.txt
    expect: |
      what a SQL body cannot say:
      create function kb_ifelse(v int) returns text language sql as $x$
        if v > 0 then
          select 'positive';
        else
          select 'not positive';
        end if;
      $x$;
      ERROR:  syntax error at or near "if"
      LINE 2:   if v > 0 then
                ^
      the same thing in the other language:
      positive|not positive
      a failure trapped:
      1|it was zero
      and the same failure in a SQL body:
      ERROR:  division by zero
      CONTEXT:  SQL function "kb_zero" during inlining
  - name: "the estimates"
    run: cd /home/learner/lab/lang-bodies && test -s estimates.txt && cat estimates.txt
    expect: |
      the plan for the SQL body:
                    QUERY PLAN              
      --------------------------------------
       Index Scan using kb_t1_pkey on kb_t1
         Index Cond: (id <= 10)
      (2 rows)

      the plan for the PL/pgSQL body:
               QUERY PLAN         
      ----------------------------
       Function Scan on kb_plrows
      (1 row)

      what each one is estimated at:
      rows=10
      rows=1000
      where that number comes from:
      kb_plrows|1000
      kb_sqlrows|1000
      and with the clause that changes it:
      rows=10
      what is left:
      4|0|0
```

```task
id: p-cl-shapes
title: "Where the work belongs"
folder: /home/learner/lab/lang-shapes
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lang-shapes
  cd /home/learner/lab/lang-shapes
  rm -f loop.txt perrow.txt trips.txt others.txt kc.db
  psql -w -q -d learner -c "drop table if exists kc_t1, kc_t3 cascade" > /dev/null 2>&1
  for P in kc_sql_double kc_pl_double; do psql -w -q -d learner -c "drop function if exists $P(int) cascade" > /dev/null 2>&1; done
  psql -w -q -d learner -c "drop function if exists kc_loop() cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table kc_t1 (id int primary key, n int)" -c "insert into kc_t1 select g, g % 100 from generate_series(1, 2000) as g" -c "create index kc_t1_n on kc_t1 (n)" -c "analyze kc_t1" > /dev/null
  psql -w -q -d learner -c "create table kc_t3 as select id, n from kc_t1" > /dev/null
  cat > dbl.sql <<'KC1'
  create function kc_sql_double(v int) returns int language sql immutable as $x$
    select v * 2
  $x$;
  KC1
  cat > pldbl.sql <<'KC2'
  create function kc_pl_double(v int) returns int language plpgsql immutable as $x$
  begin
    return v * 2;
  end
  $x$;
  KC2
  cat > loop.sql <<'KC3'
  create function kc_loop() returns int language plpgsql as $x$
  declare
    r record;
    c int := 0;
  begin
    for r in select id from kc_t3 loop
      update kc_t3 set n = n + 1 where id = r.id;
      c := c + 1;
    end loop;
    return c;
  end
  $x$;
  KC3
  cat > trips.sh <<'KC4'
  T0=$(date +%s%N)
  for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    psql -w -d learner -tAc "select count(*) from kc_t1 where n = $I" > /dev/null
  done
  T1=$(date +%s%N)
  psql -w -d learner -tAc "select count(*) from kc_t1 where n between 1 and 20" > /dev/null
  T2=$(date +%s%N)
  R=$(( (T1 - T0) / (T2 - T1) ))
  if [ "$R" -gt 5 ]; then
    echo "the twenty commands took more than five times as long as the one statement"
  else
    echo "the twenty commands took less than five times as long as the one statement"
  fi
  KC4
goal: |
  The loop, the two bodies and a small script are already in the folder.
  Measure what each shape of the same work costs, then ask the other two engines
  the same question.

  1. `loop.txt` -- the loop, the rows it touches, and how it compares with the
     single statement that does the same work
  2. `perrow.txt` -- the two bodies over two hundred thousand rows, with what each
     plan says about the folding
  3. `trips.txt` -- how many lines come back across the wire, and twenty commands
     against the one statement
  4. `others.txt` -- what MySQL does with the same function, what SQLite says, and
     nothing left behind
hints:
  - 'Bucket the elapsed times into a sentence rather than printing milliseconds that change on every run.'
  - 'The loop runs one statement per row, so compare it with the single update that does the whole thing.'
  - 'Count the lines psql prints rather than guessing how much came back.'
  - 'MySQL has one language for a routine body, and SQLite has no statement for creating a function at all.'
solution: |
  cd /home/learner/lab/lang-shapes
  rm -f loop.txt perrow.txt trips.txt others.txt kc.db
  echo "the loop:" >> loop.txt
  cat loop.sql >> loop.txt
  psql -w -q -d learner -c "$(cat loop.sql)" > /dev/null
  echo "the rows it touches:" >> loop.txt
  psql -w -d learner -tAc "select kc_loop() as rows_the_loop_touched" >> loop.txt
  echo "the loop beside the one statement:" >> loop.txt
  psql -w -q -d learner -c "\timing on" -c "update kc_t3 set n = n + 1" -c "select kc_loop()" 2>&1 | awk '/^Time:/ {t[++i] = $2} END {print (t[2] > t[1] * 20) ? "the loop took more than twenty times as long as the one statement" : "the loop took less than twenty times as long as the one statement"}' >> loop.txt
  psql -w -q -d learner -c "$(cat dbl.sql)" -c "$(cat pldbl.sql)" > /dev/null
  echo "the two bodies over two hundred thousand rows:" >> perrow.txt
  psql -w -q -d learner -c "\timing on" -c "select sum(n * 2) from generate_series(1, 200000) as n" -c "select sum(kc_sql_double(n)) from generate_series(1, 200000) as n" -c "select sum(kc_pl_double(n)) from generate_series(1, 200000) as n" 2>&1 | awk '/^Time:/ {t[++i] = $2} END {print (t[2] < t[1] * 1.5) ? "the folded function cost what the plain expression cost" : "the folded function cost more than the plain expression"; print (t[3] > t[1] * 2) ? "the plpgsql function cost more than twice the plain expression" : "the plpgsql function cost less than twice the plain expression"}' >> perrow.txt
  echo "what each plan says about the folding:" >> perrow.txt
  psql -w -d learner -c "explain (verbose, costs off) select kc_sql_double(id) from kc_t1 where id = 1" | sed -n '4p' >> perrow.txt
  psql -w -d learner -c "explain (verbose, costs off) select kc_pl_double(id) from kc_t1 where id = 1" | sed -n '4p' >> perrow.txt
  echo "how many lines come back across the wire:" >> trips.txt
  psql -w -d learner -tAc "select count(*) from kc_t1 where n = 5" | wc -l >> trips.txt
  psql -w -d learner -tAc "select n from kc_t1" | wc -l >> trips.txt
  echo "the twenty commands against the one statement:" >> trips.txt
  cat trips.sh >> trips.txt
  sh trips.sh >> trips.txt
  echo "the same question in MySQL:" >> others.txt
  mysql learner -e "drop table if exists kc_t1; create table kc_t1 (id int primary key, n int, key (n)); insert into kc_t1 (id, n) select 1, 1 union select 2, 2 union select 3, 3; drop function if exists kc_double; create function kc_double(v int) returns int deterministic return v * 2; select kc_double(21) as answer" >> others.txt
  mysql learner -e "select routine_name, external_language, is_deterministic from information_schema.routines where routine_schema = 'learner' and routine_name = 'kc_double'" >> others.txt
  echo "the plan on the bare column, then through the function:" >> others.txt
  mysql learner -e "explain select count(*) from kc_t1 where n = 2" | awk 'NR == 2 {print "access type " $5 ", key used " $7 ", rows examined " $10}' >> others.txt
  mysql learner -e "explain select count(*) from kc_t1 where kc_double(n) = 4" | awk 'NR == 2 {print "access type " $5 ", key used " $7 ", rows examined " $10}' >> others.txt
  echo "and in SQLite:" >> others.txt
  sqlite3 kc.db "create table kc_t1 (id integer primary key, n int); insert into kc_t1 values (1,1),(2,2),(3,3); create index kc_t1_n on kc_t1 (n); select count(*) as rows_in_the_table from kc_t1" >> others.txt
  sqlite3 kc.db "create function kc_double(v) returns int as 'select v * 2'" >> others.txt 2>&1
  sqlite3 kc.db "select count(*) as compiled_in_functions from pragma_function_list" >> others.txt
  sqlite3 -table kc.db "explain query plan select count(*) from kc_t1 where n = 2" >> others.txt
  psql -w -q -d learner -c "drop function kc_loop()" -c "drop function kc_sql_double(int)" -c "drop function kc_pl_double(int)" -c "drop table kc_t1, kc_t3" > /dev/null
  mysql learner -e "drop function kc_double; drop table kc_t1" > /dev/null
  rm -f kc.db
  echo "what is left:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'kc#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'kc#_%' escape '#') as lab_relations from pg_language" >> others.txt
  mysql learner -e "select count(*) as lab_routines from information_schema.routines where routine_schema = 'learner' and routine_name like 'kc\_%'" >> others.txt
checks:
  - name: "the loop and the statement"
    run: cd /home/learner/lab/lang-shapes && test -s loop.txt && cat loop.txt
    expect: |
      the loop:
      create function kc_loop() returns int language plpgsql as $x$
      declare
        r record;
        c int := 0;
      begin
        for r in select id from kc_t3 loop
          update kc_t3 set n = n + 1 where id = r.id;
          c := c + 1;
        end loop;
        return c;
      end
      $x$;
      the rows it touches:
      2000
      the loop beside the one statement:
      the loop took more than twenty times as long as the one statement
  - name: "the cost per row"
    run: cd /home/learner/lab/lang-shapes && test -s perrow.txt && cat perrow.txt
    expect: |
      the two bodies over two hundred thousand rows:
      the folded function cost what the plain expression cost
      the plpgsql function cost more than twice the plain expression
      what each plan says about the folding:
         Output: (id * 2)
         Output: kc_pl_double(id)
  - name: "the round trips"
    run: cd /home/learner/lab/lang-shapes && test -s trips.txt && cat trips.txt
    expect: |
      how many lines come back across the wire:
      1
      2000
      the twenty commands against the one statement:
      T0=$(date +%s%N)
      for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        psql -w -d learner -tAc "select count(*) from kc_t1 where n = $I" > /dev/null
      done
      T1=$(date +%s%N)
      psql -w -d learner -tAc "select count(*) from kc_t1 where n between 1 and 20" > /dev/null
      T2=$(date +%s%N)
      R=$(( (T1 - T0) / (T2 - T1) ))
      if [ "$R" -gt 5 ]; then
        echo "the twenty commands took more than five times as long as the one statement"
      else
        echo "the twenty commands took less than five times as long as the one statement"
      fi
      the twenty commands took more than five times as long as the one statement
  - name: "the other two engines"
    run: cd /home/learner/lab/lang-shapes && test -s others.txt && cat others.txt
    expect: |
      the same question in MySQL:
      answer
      42
      ROUTINE_NAME	EXTERNAL_LANGUAGE	IS_DETERMINISTIC
      kc_double	SQL	YES
      the plan on the bare column, then through the function:
      access type ref, key used n, rows examined 1
      access type index, key used n, rows examined 3
      and in SQLite:
      3
      Error: in prepare, near "function": syntax error
        create function kc_double(v) returns int as 'select v * 2'
               ^--- error here
      211
      QUERY PLAN
      `--SEARCH kc_t1 USING COVERING INDEX kc_t1_n (n=?)
      what is left:
      4|0|0
      lab_routines
      0
```
