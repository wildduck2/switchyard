---
id: returning-sets
title: "Returning sets"
summary: "A function that returns a set can be joined like a table, which is the most useful thing PL/pgSQL can do and the one with the sharpest edge. This lesson writes every declaration and every production form, then measures the edge, which is that the whole result is built before the caller sees a single row of it."
minutes: 50
objectives:
  - "Declare a set return five ways, and say which of them needs a column list at the call."
  - "Produce rows with RETURN NEXT, RETURN QUERY and RETURN QUERY EXECUTE."
  - "Read the ambiguity RETURNS TABLE creates, and the two shape refusals."
  - "Put the call in a FROM clause, a select list, a lateral join and a ROWS FROM list."
  - "Prove that a PL/pgSQL set function is built in full before anything is returned."
  - "Say which set returning function the planner can see through, and why."
---

A function that returns one value is a thing you call. A function that
returns a set is a thing you select from, and that is a different kind of
object: it goes in a FROM clause, it can be joined, it can be filtered, and
the planner gives it a node of its own. That makes it the most useful shape
PL/pgSQL has, because it is the way to give a complicated piece of
procedural logic a name and then use it as if it were a table.

It also has the sharpest edge in the language, and the edge is not obvious
from anything in the syntax. A PL/pgSQL function that returns a set builds
the entire result before the caller sees the first row of it. There is no
streaming, no early stop and no way to ask for one. A caller that wants one
row gets all the work and all the memory, and when the result does not fit
in memory the server writes it to disk. The section before the comparisons
measures both halves of that.

The lab is the course database with one table of five rows under `~/lab/rs`,
and every function body is kept in a file so that it can be read before it
is created. Five rows is enough for every shape in the lesson; the one
measurement that needs volume makes two hundred thousand rows from a loop
rather than from a table.

## Declaring that a function returns a set

There are five ways to say it and they differ in what the caller has to
know.

```console runnable
$ cat a1.sql
create function rs_setof() returns setof int language plpgsql as $$
declare
  r record;
begin
  for r in select id from rs_t1 order by id loop
    return next r.id;
  end loop;
  return;
end;
$$;
create function rs_table() returns table (fid int, label text) language plpgsql as $$
begin
  return query select id, name from rs_t1 order by id;
  return;
end;
$$;
create function rs_rowtype() returns setof rs_t1 language plpgsql as $$
begin
  return query select * from rs_t1 order by id;
  return;
end;
$$;
create function rs_out(out a int, out b text) returns setof record language plpgsql as $$
begin
  a := 1; b := 'one'; return next;
  a := 2; b := 'two'; return next;
  return;
end;
$$;
create function rs_rec() returns setof record language plpgsql as $$
begin
  return query select id, name from rs_t1 order by id;
  return;
end;
$$;
```

Read the five declarations. `returns setof int` is a set of single values.
`returns table (fid int, label text)` names the columns, which is the form
that reads best at the call. `returns setof rs_t1` borrows the shape of a
table, so the function returns rows of the same type the table has. The
fourth has two output parameters and `returns setof record`, where the
parameters are what name the columns. The fifth is `returns setof record`
with nothing to name the columns at all.

```console runnable
$ psql -f a1.sql
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
```

The catalogue has one column for the set part and one for the shape.

```console runnable
$ psql -tA -F '|' -c "select proname, proretset, prorows, pg_get_function_result(oid) from pg_proc where proname like 'rs\_%' order by 1"
rs_out|t|1000|SETOF record
rs_rec|t|1000|SETOF record
rs_rowtype|t|1000|SETOF rs_t1
rs_setof|t|1000|SETOF integer
rs_table|t|1000|TABLE(fid integer, label text)
```

Every row has true in the second column, which is the flag that says this
function returns a set, and a thousand in the third, which is the planner's
guess at how many rows and is the same for all of them because nobody has
said otherwise. The last column is the declared result, and it shows the
difference between the forms: three of them are a set of one type, one of
them is a table with named columns, and the two record ones are a set of
`record`, which is the type that means the shape is not known here.

```console runnable
$ psql -c "select * from rs_setof()"
 rs_setof 
----------
        1
        2
        3
        4
        5
(5 rows)
```

```console runnable
$ psql -c "select * from rs_table()"
 fid | label  
-----+--------
   1 | bolt
   2 | nut
   3 | washer
   4 | screw
   5 | nail
(5 rows)
```

```console runnable
$ psql -c "select * from rs_rowtype() limit 2"
 id | name | qty 
----+------+-----
  1 | bolt |  10
  2 | nut  |  25
(2 rows)
```

```console runnable
$ psql -c "select * from rs_out()"
 a |  b  
---+-----
 1 | one
 2 | two
(2 rows)
```

Four of the five work in a FROM clause with no help. The set of integers
gives one column named after the function. The table form gives the two
columns it named. The row type form gives the three columns of the table.
The output parameter form gives two columns named after the parameters,
which is worth noticing, because the declaration said `record` and the
caller still got names.

```console runnable
$ psql -c "select * from rs_rec()"; echo "exit $?"
ERROR:  a column definition list is required for functions returning "record"
LINE 1: select * from rs_rec()
                      ^
exit 1
```

The fifth one is refused, and the message is the one to recognise. A
function whose result type is `record` and which has no output parameters
has told the server nothing about its shape, so the caller has to supply it.

```console runnable
$ psql -c "select * from rs_rec() as t(id int, nm text)"
 id |   nm   
----+--------
  1 | bolt
  2 | nut
  3 | washer
  4 | screw
  5 | nail
(5 rows)
```

The column definition list after the alias is that shape, and the names and
types in it are the caller's choice rather than the function's. This is the
loosest of the five forms and the one to avoid, because every caller now
has to repeat a shape nobody checks until the rows arrive.

A set returning function can also be called in a select list rather than a
FROM clause, and the result is not the same thing.

```console runnable
$ psql -c "select rs_table()"
  rs_table  
------------
 (1,bolt)
 (2,nut)
 (3,washer)
 (4,screw)
 (5,nail)
(5 rows)
```

One column rather than two, holding the composite value with its fields in
parentheses. In a select list the function's result is a value of the whole
composite type, and taking it apart needs a cast or a dot. In a FROM clause
the composite is expanded into columns. That difference is the first thing
to get right when a call that worked in one place is moved to the other.

```console runnable
$ psql -tAc "select rs_rowtype()::text limit 2"
(1,bolt,10)
(2,nut,25)
```

The row type form does the same thing, printing all three fields of the
table's type as one text value.

## Producing the rows

There are two statements that produce a row and one that produces a query's
worth of them.

```console runnable
$ cat a2.sql
create function rs_dyn(col text) returns setof text language plpgsql as $$
begin
  return query execute format('select %I::text from rs_t1 order by id', col);
  return;
end;
$$;
create function rs_empty() returns setof int language plpgsql as $$
begin
  return;
end;
$$;
create function rs_null() returns setof int language plpgsql as $$
begin
  return next null;
  return next 7;
  return;
end;
$$;
create function rs_rc() returns setof int language plpgsql as $$
declare
  n int;
begin
  return query select id from rs_t1 where qty > 5 order by id;
  get diagnostics n = row_count;
  raise notice 'the return query moved % rows', n;
  return next 100 * n;
  return;
end;
$$;
```

`return next` adds one row to the result and carries on, which the first
declaration in the previous section used inside a loop. `return query` adds
every row a query returned, which is what most set functions actually want,
and `return query execute` does the same for a query built as a string. The
bare `return` at the end of each body means there are no more rows; it is
not optional in the way it looks, because without it the function would run
off the end of its body, which is an error in a function that has a return
type.

```console runnable
$ psql -f a2.sql
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select * from rs_dyn('name')"
bolt
nut
washer
screw
nail
```

The dynamic one, with the column name quoted into the string as an
identifier and cast to text because the declaration said a set of text.

```console runnable
$ psql -c "select count(*) as rows_returned from rs_empty()"
 rows_returned 
---------------
             0
(1 row)
```

A function that adds no rows at all returns no rows, rather than one row
holding a null. That is the difference between a set return and a scalar
return, and it is why a set returning function is the right shape for
something that may legitimately find nothing.

```console runnable
$ psql -tAc "select coalesce(x::text, 'the null row') from rs_null() x"
the null row
7
```

A null can be a row of its own, though. The first `return next` added a row
whose value is null and the second added a seven, so the function returned
two rows. Nothing distinguishes an added null row from a missing row except
counting, which is a reason to prefer a composite return where a null field
can be told apart from a null row.

```console runnable
$ psql -c "select * from rs_rc()" 2>/dev/null
 rs_rc 
-------
     1
     2
     4
   300
(4 rows)
```

```console runnable
$ psql -c "select * from rs_rc()" > /dev/null
NOTICE:  the return query moved 3 rows
```

The last function in the file reads the row count of its own `return query`
out of the diagnostics, which is the only way to learn how many rows that
statement moved. Three rows had a quantity over five, and the function then
added a fourth row of its own computed from that count, so the result is
four rows and the notice says three. The notice and the rows are printed as
two separate blocks here because they travel on different channels and the
order they arrive in a merged capture is not fixed, which the module on
[[psql-in-depth]] has the general note about.

## What RETURNS TABLE does to your names

The `returns table` form is the most readable declaration and it has one
consequence nobody expects.

```console runnable
$ cat a3.sql
create function rs_amb() returns table (id int, label text) language plpgsql as $$
begin
  return query select id, name from rs_t1 order by id;
  return;
end;
$$;
create function rs_fix() returns table (id int, label text) language plpgsql as $$
#variable_conflict use_column
begin
  return query select id, name from rs_t1 order by id;
  return;
end;
$$;
```

Two functions whose bodies are the same query. The only difference is a
comment shaped directive on the first line of the second one.

```console runnable
$ psql -f a3.sql
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from rs_amb()"; echo "exit $?"
ERROR:  column reference "id" is ambiguous
LINE 1: select id, name from rs_t1 order by id
               ^
DETAIL:  It could refer to either a PL/pgSQL variable or a table column.
QUERY:  select id, name from rs_t1 order by id
CONTEXT:  PL/pgSQL function rs_amb() line 3 at RETURN QUERY
exit 1
```

The first one is refused at its first call. The column names in a
`returns table` clause are variables of the function, exactly as if they had
been declared, so a body that mentions a column of the same name has
written something that could mean either. The detail line says so in as many
words and the context line names the statement. The previous lesson met the
same ambiguity from the other direction, where the clashing name came from a
declared variable; here it comes from the return clause and is therefore
much easier to write by accident, because naming the output columns after
the table's columns is the obvious thing to do.

```console runnable
$ psql -c "select * from rs_fix() limit 2"
 id | label 
----+-------
  1 | bolt
  2 | nut
(2 rows)
```

The directive fixes it for that body only, by saying that a name which could
be either is a column. The alternatives are to rename the output columns, as
the other functions in this lesson do, or to qualify every column reference
with the table name. Renaming is the one to reach for, because it is the
only one of the three that a reader of the body cannot miss.

## What the shape has to match

Three things are checked and they are checked at three different moments.

```console runnable
$ cat r1.sql
create function rs_plain() returns int language plpgsql as $$
begin
  return query select id from rs_t1 order by id;
end;
$$;
```

```console runnable
$ psql -f r1.sql; echo "exit $?"
psql:r1.sql:5: ERROR:  cannot use RETURN QUERY in a non-SETOF function
LINE 3:   return query select id from rs_t1 order by id;
          ^
exit 0
```

The first is checked at creation. `return query` in a function that does not
return a set is refused by the compiler, because the statement has nowhere
to put the rows. The whole run still exits zero, since nothing told the
client to stop at the first error.

```console runnable
$ cat r2.sql
create function rs_short() returns table (a int, b text) language plpgsql as $$
begin
  return query select id from rs_t1 order by id;
  return;
end;
$$;
```

```console runnable
$ psql -f r2.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from rs_short()"; echo "exit $?"
ERROR:  structure of query does not match function result type
DETAIL:  Number of returned columns (1) does not match expected column count (2).
CONTEXT:  SQL statement "select id from rs_t1 order by id"
PL/pgSQL function rs_short() line 3 at RETURN QUERY
exit 1
```

The second is checked at the first call. The function declares two columns
and its query produces one, and the message is about the structure of the
query not matching the result type with a detail line giving both counts.
Nothing at creation looked at that, because `return query` takes a query
whose shape the compiler does not resolve.

```console runnable
$ cat r3.sql
create function rs_wrong() returns table (a int, b text) language plpgsql as $$
begin
  return query select name, id from rs_t1 order by id;
  return;
end;
$$;
```

```console runnable
$ psql -f r3.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from rs_wrong()"; echo "exit $?"
ERROR:  structure of query does not match function result type
DETAIL:  Returned type text does not match expected type integer in column "a" (position 1).
CONTEXT:  SQL statement "select name, id from rs_t1 order by id"
PL/pgSQL function rs_wrong() line 3 at RETURN QUERY
exit 1
```

The third is the same message with a different detail line, naming the type
it got, the type it wanted, the column name and its position. Both of these
are errors of the body rather than of the caller, and both wait for a
caller to arrive.

The fourth thing is not a refusal but it surprises people.

```console runnable
$ cat a4.sql
create function rs_strict(n int) returns setof int language plpgsql strict as $$
begin
  return next coalesce(n, -1);
  return;
end;
$$;
```

```console runnable
$ psql -f a4.sql
CREATE FUNCTION
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as with_null from rs_strict(null)" -c "select count(*) as with_five from rs_strict(5)"
0
1
```

The function is declared strict, which means it returns null for a null
argument, and for a set returning function that is spelled as returning no
rows at all. The body never ran, so the `coalesce` in it never had a chance
to turn the null into a minus one. A strict set function with a null
argument is an empty set, which is usually right and is occasionally the
reason a join came back short.

## Returning a whole row

A function returning a table's row type can build its rows from a variable
of that type.

```console runnable
$ cat a5.sql
create function rs_comp() returns setof rs_t1 language plpgsql as $$
declare
  r rs_t1;
begin
  for r in select * from rs_t1 order by id loop
    r.qty := r.qty * 2;
    return next r;
  end loop;
  return;
end;
$$;
```

The loop variable is declared as the table's row type rather than as a
record, which means its fields can be assigned, and `return next` with no
value at all adds the current contents of that variable.

```console runnable
$ psql -f a5.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from rs_comp() limit 3"
 id |  name  | qty 
----+--------+-----
  1 | bolt   |  20
  2 | nut    |  50
  3 | washer |  10
(3 rows)
```

The quantities are doubled. This is the shape to reach for when a function
is a filter or a transformation over a table rather than a query of its own,
because the caller gets rows that are the same type as the table and can be
used anywhere a row of that table can.

## Where the call can go

A set returning function in a FROM clause is a table expression, and
everything the grammar offers a table expression it offers this.

```console runnable
$ psql -c "select * from rs_table() with ordinality"
 fid | label  | ordinality 
-----+--------+------------
   1 | bolt   |          1
   2 | nut    |          2
   3 | washer |          3
   4 | screw  |          4
   5 | nail   |          5
(5 rows)
```

`with ordinality` adds a column counting the rows as they came out, named
after the keyword. It is the cheapest way to number the rows of a result
whose order the function fixed, and it works on any function in a FROM
clause.

```console runnable
$ psql -c "select t.id, f.label from rs_t1 t join lateral rs_table() f on f.fid = t.id order by t.id limit 3"
 id | label  
----+--------
  1 | bolt
  2 | nut
  3 | washer
(3 rows)
```

A lateral join lets the function see a column of a table earlier in the
FROM clause. Here it does not need to, since the join condition does the
matching, but the keyword is what makes the function's arguments allowed to
mention `t`, and the module on [[joins]] has the general form.

```console runnable
$ psql -c "select t.id, g.g from rs_t1 t, generate_series(1, t.qty / 20) g order by t.id"
 id | g 
----+---
  2 | 1
  4 | 1
  4 | 2
(3 rows)
```

For a function call the keyword is optional. A function in a FROM clause may
refer to earlier items without anybody writing `lateral`, which is why this
shape is so common with `generate_series`. Read the result: the quantity
divided by twenty is zero for three of the five rows, and a series from one
to zero is empty, so those rows produced nothing at all and vanished from
the result. An implicit lateral join over a function is an inner join, so a
function that returns no rows for an input row removes that row.

```console runnable
$ psql -c "select * from rows from (generate_series(1, 3), generate_series(1, 2))"
 generate_series | generate_series 
-----------------+-----------------
               1 |               1
               2 |               2
               3 |                
(3 rows)
```

`rows from` takes several functions and runs them side by side rather than
crossed. Three rows and two rows give three rows, with the shorter one
padded with nulls. This is the construct that explains the next one.

```console runnable
$ psql -c "select generate_series(1, 3) as a, generate_series(1, 2) as b"
 a | b 
---+---
 1 | 1
 2 | 2
 3 |  
(3 rows)
```

Two set returning functions in a select list do the same thing, which is
run in lockstep and pad the shorter with nulls. That is worth knowing
because it is not what a select list does with anything else, and because
it used to be considerably stranger: before the behaviour was defined this
way the number of rows was the least common multiple of the two counts,
which nobody could have wanted.

```console runnable
$ psql -c "select * from generate_series(1, 2) a, generate_series(1, 2) b"
 a | b 
---+---
 1 | 1
 1 | 2
 2 | 1
 2 | 2
(4 rows)
```

In a FROM clause the same two functions are crossed rather than paired, and
two by two is four rows. The two blocks together are the whole argument for
putting a set returning function in a FROM clause rather than a select list:
in a FROM clause its meaning is the ordinary meaning of a table expression.

```console runnable
$ psql -tA -F '|' -c "select id, generate_series(1, 2) from rs_t1 where id < 3 order by id"
1|1
1|2
2|1
2|2
```

A function in a select list beside real columns expands each input row into
as many rows as the function returned, repeating the other columns. Two rows
of the table times two rows from the series is four rows.

## What the planner knows about it

Almost nothing, which is the whole content of this section.

```console runnable
$ psql -c "explain (costs on) select * from rs_table()"
                            QUERY PLAN                            
------------------------------------------------------------------
 Function Scan on rs_table  (cost=0.25..10.25 rows=1000 width=36)
(1 row)
```

A node called a Function Scan, and the row estimate is a thousand. That
number is not measured from anything; it is the default the catalogue showed
earlier, applied because the planner has no way to look inside a PL/pgSQL
body and no statistics about what it returns. Every join order and every
join method chosen above a set returning function is chosen from that
guess.

```console runnable
$ psql -c "alter function rs_table() rows 5"
ALTER FUNCTION
```

```console runnable
$ psql -c "explain (costs on) select * from rs_table()"
                          QUERY PLAN                          
--------------------------------------------------------------
 Function Scan on rs_table  (cost=0.25..0.30 rows=5 width=36)
(1 row)
```

The estimate is a property of the function and can be set. Five rows now,
and the cost fell with it, because the cost of a Function Scan is the cost
of the call plus a per row charge.

```console runnable
$ psql -c "alter function rs_table() rows 0"; echo "exit $?"
ERROR:  ROWS must be positive
exit 1
```

Zero is refused, because an estimate of zero would let the planner believe a
join above it produces nothing.

```console runnable
$ psql -c "alter function rs_table() rows 1000"
ALTER FUNCTION
```

Setting it back. The practical advice is short: if a set returning function
is used in joins and its result count is roughly known, tell the planner,
because the default guess of a thousand is wrong in both directions and
being wrong by a factor of a hundred is what produces a nested loop over a
million rows. The module on [[explain-and-the-planner]] has what the
estimate feeds into.

```console runnable
$ psql -c "explain (costs off) select * from rs_table() where fid = 3"
        QUERY PLAN         
---------------------------
 Function Scan on rs_table
   Filter: (fid = 3)
(2 rows)
```

```console runnable
$ psql -c "explain (analyze, costs off, timing off, buffers off, summary off) select * from rs_table() where fid = 3"
                      QUERY PLAN                      
------------------------------------------------------
 Function Scan on rs_table (actual rows=1.00 loops=1)
   Filter: (fid = 3)
   Rows Removed by Filter: 4
(3 rows)
```

A filter on the function's output is applied above the Function Scan, which
means the function produced all of its rows and the filter threw four of
them away, as the analyzed plan says in as many words. There is no way to
push a condition into a PL/pgSQL function, so a function that takes an
argument and filters inside itself is a genuinely different thing from one
that returns everything and is filtered outside, even though the two read
the same at the call. The first does less work.

## The one thing it cannot do

The rest of the lesson has been machinery. This is the fact to keep.

```console runnable
$ cat a6.sql
create function rs_noisy() returns setof int language plpgsql as $$
declare
  r record;
begin
  for r in select id from rs_t1 order by id loop
    raise notice 'produced %', r.id;
    return next r.id;
  end loop;
  return;
end;
$$;
```

```console runnable
$ psql -f a6.sql
CREATE FUNCTION
```

A function that announces each row as it produces it, called with a limit of
one.

```console runnable
$ psql -c "select * from rs_noisy() limit 1" 2>/dev/null
 rs_noisy 
----------
        1
(1 row)
```

```console runnable
$ psql -c "select * from rs_noisy() limit 1" > /dev/null
NOTICE:  produced 1
NOTICE:  produced 2
NOTICE:  produced 3
NOTICE:  produced 4
NOTICE:  produced 5
```

One row came back and the function announced all five. The limit was applied
to the function's finished result, not to the function. There is no
streaming in a PL/pgSQL set returning function: the body runs to completion,
every row it produced is held, and only then does the caller see any of
them. A limit, a filter, a join that would have matched nothing, a client
that disconnects after the first row, none of them stop the body.

The second half of that fact is where the rows are held.

```console runnable
$ cat a7.sql
create function rs_big() returns setof int language plpgsql as $$
declare
  i int;
begin
  for i in 1..200000 loop
    return next i;
  end loop;
  return;
end;
$$;
```

```console runnable
$ psql -f a7.sql
CREATE FUNCTION
```

A function that produces two hundred thousand rows from a loop, which is
more than fits in the working memory a sort or a hash is allowed.

```console runnable
$ P1=$(psql -tAc "select temp_files from pg_stat_database where datname = current_database()")
```

```console runnable
$ P2=$(psql -tAc "select temp_bytes from pg_stat_database where datname = current_database()")
```

```console runnable
$ psql -q -c "set work_mem = '64kB'" -c "select count(*) as rows_counted from (select * from rs_big() limit 1) x"
 rows_counted 
--------------
            1
(1 row)
```

A count over the function with a limit of one, run with the working memory
set low so that the effect is visible on a small machine.

```console runnable
$ P3=$(psql -tAc "select temp_files from pg_stat_database where datname = current_database()")
```

```console runnable
$ P4=$(psql -tAc "select temp_bytes from pg_stat_database where datname = current_database()")
```

```console runnable
$ echo "temp files written $(( P3 - P1 ))"
temp files written 1
```

```console runnable
$ psql -tAc "select pg_size_pretty($P4::bigint - $P2::bigint) as temp_written"
2734 kB
```

One temporary file and nearly three megabytes written to disk, for a query
that asked for one row. The rows are held in a tuplestore, which is the
server's general structure for a result that has to be kept and re-read, and
a tuplestore spills to a temporary file when it outgrows the working memory
setting. The module on [[configuration]] has that setting and the module on
[[monitoring]] has the counters read here.

Both halves together are the practical rule. A set returning function
written in PL/pgSQL is a good way to name a result that is small, or that
the caller is going to read all of anyway. It is a bad way to wrap a large
table, because every caller pays for the whole thing however little of it
they wanted.

## The exception, which is a function the planner can see through

One kind of set returning function has none of these problems.

```console runnable
$ cat a8.sql
create function rs_stable() returns table (fid int, label text) language sql stable as $$
  select id, name from rs_t1 order by id;
$$;
```

```console runnable
$ psql -f a8.sql
CREATE FUNCTION
```

The language is plain SQL rather than PL/pgSQL, the body is one query, and
the function is declared stable.

```console runnable
$ psql -c "explain (costs off) select * from rs_stable()"
       QUERY PLAN        
-------------------------
 Sort
   Sort Key: rs_t1.id
   ->  Seq Scan on rs_t1
(3 rows)
```

There is no Function Scan at all. The body was pasted into the calling query
and the plan is the plan of the body, which the previous lessons measured
for scalar functions and which holds for set returning ones too.

```console runnable
$ psql -c "explain (costs off) select * from rs_table()"
        QUERY PLAN         
---------------------------
 Function Scan on rs_table
(1 row)
```

The PL/pgSQL twin, unchanged, for comparison.

```console runnable
$ psql -c "explain (costs off) select t.id from rs_t1 t join rs_stable() f on f.fid = t.id"
           QUERY PLAN            
---------------------------------
 Hash Join
   Hash Cond: (rs_t1.id = t.id)
   ->  Sort
         Sort Key: rs_t1.id
         ->  Seq Scan on rs_t1
   ->  Hash
         ->  Seq Scan on rs_t1 t
(7 rows)
```

In a join the inlined function is a subquery rather than a node whose row
count is a guess, so the planner sees the table underneath it, costs the
join from real statistics, and can stop early if the plan above it stops
early. Everything the previous section complained about is gone.

```console runnable
$ psql -tA -F '|' -c "select p.proname, l.lanname, p.provolatile, p.proretset from pg_proc p join pg_language l on l.oid = p.prolang where p.proname in ('rs_stable', 'rs_table') order by 1"
rs_stable|sql|s|t
rs_table|plpgsql|v|t
```

The two rows of the catalogue say which is which: the same set flag, and a
different language and volatility. The rule to carry away is that a set
returning function whose body is one query belongs in plain SQL, and
PL/pgSQL is for the cases where the body is not one query. The module on
[[query-tuning]] has the general version of this argument.

## The same job in MySQL

There is no table valued function here at all, and the three things people
reach for instead are worth separating.

```console runnable
$ cat m1.sql
delimiter //
create function rs_tab() returns table (id int)
begin
  return 1;
end//
delimiter ;
```

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
ERROR 1064 (42000) at line 2: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'table (id int)
begin
  return 1;
end' at line 1
exit 1
```

A function declared to return a table is a syntax error, and the parser
fails at the word table. There is no set return of any kind: a MySQL
function returns exactly one value of one type.

```console runnable
$ cat m2.sql
delimiter //
create procedure rs_rows()
begin
  select id, name from rs_m1 order by id;
end//
delimiter ;
```

```console runnable
$ mysql learner < m2.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "call rs_rows()"
+----+--------+
| id | name   |
+----+--------+
|  1 | bolt   |
|  2 | nut    |
|  3 | washer |
|  4 | screw  |
|  5 | nail   |
+----+--------+
```

What MySQL has instead is a procedure whose body ends in a select, which
sends a result set to the client. It looks like the same thing and reads
like the same thing, and the client even prints it the same way.

```console runnable
$ mysql learner -e "select * from (call rs_rows()) x"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'call rs_rows()) x' at line 1
exit 1
```

And then it is not the same thing at all. A procedure's result set cannot be
put in a FROM clause, so it cannot be joined, filtered, ordered by the
caller or nested inside anything. It goes to the client and nowhere else.
That one refusal is the whole difference between a result set and a table
valued function, and it is why the Postgres form is worth the trouble.

```console runnable
$ cat m3.sql
delimiter //
create function rs_one() returns int deterministic
begin
  return (select count(*) from rs_m1);
end//
delimiter ;
```

```console runnable
$ mysql learner < m3.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select rs_one() as counted"
5
```

A function can only return one value, so the nearest honest equivalent of a
set return is a scalar aggregate of the rows the set would have held.

```console runnable
$ mysql learner -t -e "select m.id, jt.v from rs_m1 m join json_table(concat('[', m.qty, ']'), '$[*]' columns (v int path '$')) jt order by m.id limit 3"
+----+------+
| id | v    |
+----+------+
|  1 |   10 |
|  2 |   25 |
|  3 |    5 |
+----+------+
```

The second thing people reach for is the JSON table function, which is a
real table valued function and is built in. It turns a JSON document into
rows and columns, it takes an expression from a table earlier in the FROM
clause without anybody writing the lateral keyword, and it can be joined. It
is the only function of this shape MySQL has, and the module on
[[json-and-documents]] has what it can read.

```console runnable
$ cat m4.sql
delimiter //
create procedure rs_fill()
begin
  drop temporary table if exists rs_tmp;
  create temporary table rs_tmp (id int, label varchar(20));
  insert into rs_tmp select id, name from rs_m1 order by id;
end//
delimiter ;
```

```console runnable
$ mysql learner < m4.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "call rs_fill(); select m.id, t.label from rs_m1 m join rs_tmp t on t.id = m.id order by m.id limit 3"
+----+--------+
| id | label  |
+----+--------+
|  1 | bolt   |
|  2 | nut    |
|  3 | washer |
+----+--------+
```

The third thing is the one used in practice, which is a procedure that fills
a temporary table and a caller that selects from it. The join works, the
rows are ordinary rows, and the cost is that the caller has to know the
procedure was called and the table's name, that the table lives for the
session rather than the statement, and that nothing in the type system
connects the two.

```console runnable
$ mysql learner -NB -e "select routine_name, routine_type from information_schema.routines where routine_schema = 'learner' order by 1"
rs_fill	PROCEDURE
rs_one	FUNCTION
rs_rows	PROCEDURE
```

Three routines, one of them a function and two of them procedures, which is
the whole vocabulary available for this job. The module on
[[other-procedural-languages]] compares the engines' procedural languages
properly.

## The same job in SQLite

There is no create function statement, so there is no user function of any
kind.

```console runnable
$ sqlite3 rs.db "create function f() returns table (a int)"; echo "exit $?"
Error: in prepare, near "function": syntax error
  create function f() returns table (a int)
         ^--- error here
exit 1
```

The parser fails at the second word, as it did for every other procedural
statement in this module.

```console runnable
$ sqlite3 rs.db "select count(*) as modules from pragma_module_list"
18
```

```console runnable
$ sqlite3 -table rs.db "select name from pragma_module_list where name in ('generate_series', 'json_each', 'json_tree') order by 1"
+-----------------+
|      name       |
+-----------------+
| generate_series |
| json_each       |
| json_tree       |
+-----------------+
```

What SQLite has is modules, which are the virtual table mechanism, and three
of the eighteen in this build are table valued functions. A table valued
function in SQLite is a virtual table whose definition takes arguments, and
writing one means writing C against the virtual table interface and
compiling it into the program or loading it as an extension, which the
module on [[extending-sql]] is the Postgres equivalent of.

```console runnable
$ sqlite3 -table rs.db "select * from json_each('[10, 20]')"
+-----+-------+---------+------+----+--------+---------+------+
| key | value |  type   | atom | id | parent | fullkey | path |
+-----+-------+---------+------+----+--------+---------+------+
| 0   | 10    | integer | 10   | 1  |        | $[0]    | $    |
| 1   | 20    | integer | 20   | 4  |        | $[1]    | $    |
+-----+-------+---------+------+----+--------+---------+------+
```

The JSON one splits a document into one row per element, with eight columns
of its own describing each element.

```console runnable
$ sqlite3 -table rs.db "select t1.name, j.value from t1 join json_each('[7, 8]') j on j.key + 1 = t1.id order by t1.id"
+------+-------+
| name | value |
+------+-------+
| bolt | 7     |
| nut  | 8     |
+------+-------+
```

And it joins like a table, because a virtual table is a table as far as the
rest of the system is concerned. This is the same shape the MySQL JSON
function had and the same shape a Postgres set returning function has, which
makes it the one piece of this lesson all three engines agree on.

```console runnable
$ sqlite3 -table rs.db "with recursive n(i) as (select 1 union all select i + 1 from n where i < 3) select i from n"
+---+
| i |
+---+
| 1 |
| 2 |
| 3 |
+---+
```

```console runnable
$ sqlite3 rs.db "select count(*) from generate_series(1, 3)"
3
```

For everything else the answer is a recursive query, which is the whole
procedural half of this module reduced to one construct that all three
engines have, and which the module on [[subqueries-ctes-and-sets]] covers.
The series function is there too, being one of the three modules, so
counting in SQL does not need a loop here either.

## What to remember

There are five ways to declare a set return, and the two that return
`record` are the ones to avoid, because one of them makes every caller
repeat a shape nobody checks until the rows arrive.

The same function in a FROM clause gives columns and in a select list gives
one composite value, so moving a call from one to the other changes what
comes back.

`return next` adds one row, `return query` adds a query's worth, the bare
`return` ends the function, and a function that adds nothing returns no rows
rather than one null row.

The column names in a `returns table` clause are variables of the function,
so a body that mentions a column of the same name is ambiguous and is
refused at the first call; renaming the output columns is the fix that a
reader cannot miss.

A query whose shape does not match the declared result is refused at the
first call rather than at creation, with a detail line giving either the two
column counts or the type, the column and its position.

A strict set returning function called with a null argument returns no rows
at all, and its body never runs.

The planner guesses a thousand rows for a PL/pgSQL set returning function
and has no other information about it, so a function used in joins whose row
count is roughly known should carry a `rows` estimate.

A filter on a set returning function is applied above it, so the function
produced every row and the filter threw most of them away; a function that
filters inside itself does less work.

A PL/pgSQL set returning function builds its whole result before the caller
sees a row, so a limit of one does all the work and a result larger than the
working memory setting is written to a temporary file.

A set returning function whose body is one query belongs in plain SQL and
declared stable, because that one can be inlined and then has none of these
problems; MySQL has no set return at all and offers a result set that cannot
be joined, and SQLite offers virtual tables and recursive queries.

```quiz
id: rs-q1
question: A function is declared returns setof record with no output parameters. What does a plain select from it say?
options:
  - text: It is refused, because a column definition list is required for a function returning record
    correct: true
    explain: A result type of record with no output parameters tells the server nothing about the shape, so the caller has to supply it as a column definition list after the alias. The names and types in that list are the caller's choice and nothing checks them until the rows arrive, which is why this is the form to avoid.
  - text: It returns one column holding a composite value
    why: That is what a function with a known composite type does in a select list. A bare record has no type to make a composite of.
  - text: It returns the columns its query produced, named after them
    why: The query inside the body is not visible to the caller. Nothing about it reaches the call site.
  - text: It is refused at creation rather than at the call
    why: The creation succeeds. Nothing is wrong with the function until somebody selects from it without saying what shape to expect.
```

```quiz
id: rs-q2
question: A function returning a table of two columns is called in a select list rather than a FROM clause. What comes back?
options:
  - text: One column per row, holding both fields as a composite value
    correct: true
    explain: In a FROM clause the composite is expanded into columns; in a select list the function's result is a value of the whole composite type, printed with its fields in parentheses. Taking it apart then needs a cast or a dot, which is why a call moved from one place to the other seems to change shape.
  - text: The same two columns, because the function decides its own shape
    why: The function decides the type. Where the call sits decides whether that type is expanded into columns.
  - text: An error, because a set returning function cannot be in a select list
    why: It can, and this lesson has three examples. What changes is the shape rather than the legality.
  - text: Only the first column, with the second discarded
    why: Nothing is discarded. Both fields are there inside the one composite value.
```

```quiz
id: rs-q3
question: A set returning function runs to the end of its body without adding a single row. What does the caller get?
options:
  - text: No rows at all
    correct: true
    explain: A set return of nothing is an empty set rather than one row holding a null, which is the difference between a set return and a scalar return and the reason a set function is the right shape for something that may legitimately find nothing.
  - text: One row whose value is null
    why: That is what a scalar function returns when it has nothing to say. A set function with nothing to say returns an empty set.
  - text: An error, because the function must return something
    why: Returning no rows is a legal result. The bare return statement is exactly how it is written.
  - text: One row of zeroes or empty strings, depending on the type
    why: Nothing invents a row. There is no row.
```

```quiz
id: rs-q4
question: A function is declared returns table (id int, label text) and its body selects id and name from a table that has a column called id. What happens?
options:
  - text: The first call is refused, because the name could mean the output column or the table column
    correct: true
    explain: The column names in a returns table clause are variables of the function, exactly as if they had been declared, so a body mentioning a column of the same name has written something ambiguous. Renaming the output columns is the fix a reader of the body cannot miss.
  - text: Nothing, because the table column wins inside a query
    why: Neither wins by default. The server refuses rather than choosing, and the two settings that make it choose are silent about which way they went.
  - text: It is refused at creation, because the names collide
    why: The creation succeeds. The ambiguity is in a query the compiler has not resolved yet.
  - text: The output column wins, so every row holds a null
    why: That would be one of the two silent outcomes a setting can ask for. By default there is no silent outcome.
```

```quiz
id: rs-q5
question: A function declares two output columns and its return query produces one. When is that found?
options:
  - text: At the first call, with a detail line giving both column counts
    correct: true
    explain: The message is about the structure of the query not matching the function result type, and the detail gives the number returned and the number expected. Nothing at creation looked at it, because return query takes a query whose shape the compiler does not resolve.
  - text: At creation, because the compiler compares the query with the declaration
    why: The compiler does not resolve the query inside a return query. Only a body it parses as part of the declaration, which is not this, is checked that early.
  - text: Never, because the missing column is filled with a null
    why: Nothing is filled in. The counts have to match exactly.
  - text: At the first call, but only as a warning
    why: It is an error and the call fails.
```

```quiz
id: rs-q6
question: A set returning function is declared strict and called with a null argument. What comes back?
options:
  - text: No rows, and the body never runs
    correct: true
    explain: Strict means the function returns null for a null argument, and for a set return that is spelled as returning no rows at all. Anything in the body meant to handle the null, such as a coalesce, never gets the chance.
  - text: One row holding a null
    why: A strict scalar function returns a null value. A strict set function returns an empty set.
  - text: An error naming the null argument
    why: Strict is not a refusal. It is a shortcut that skips the body.
  - text: Whatever the body computes, because strict only applies to scalar functions
    why: It applies here too, and the body does not run, which is the point of the question.
```

```quiz
id: rs-q7
question: A PL/pgSQL set returning function is joined to a table. What row count does the planner use for it?
options:
  - text: A thousand, unless the function carries a rows estimate of its own
    correct: true
    explain: The default is a thousand and it is not measured from anything, because the planner cannot look inside a PL/pgSQL body and has no statistics about what it returns. Every join order and method above the function is chosen from that guess, so a function used in joins whose count is roughly known should be given an estimate with alter function.
  - text: The number of rows it returned the last time it was called
    why: Nothing records that. There are no statistics of any kind about a function's result size.
  - text: One, because the planner assumes the worst
    why: The guess is a thousand in both directions rather than conservative in one.
  - text: The row count of the largest table its body reads
    why: The planner does not know which tables the body reads. That is exactly what it cannot see.
```

```quiz
id: rs-q8
question: A caller asks a PL/pgSQL set returning function for one row with a limit. How much of the body runs?
options:
  - text: All of it, and the whole result is held before the caller sees anything
    correct: true
    explain: There is no streaming and no early stop. The limit is applied to the finished result, so a function that announces each row announces all of them, and a result larger than the working memory setting is written to a temporary file even though one row was asked for.
  - text: Enough of it to produce one row, then the body is abandoned
    why: Nothing stops the body. A limit, a filter, a join that matches nothing and a client that disconnects all leave it running to the end.
  - text: All of it, but nothing is held, because the rows are streamed as they are produced
    why: The rows are held in a tuplestore, which is what spills to disk when it outgrows the working memory setting.
  - text: It depends on the cursor settings of the calling session
    why: Those decide the plan a cursor gets. They have nothing to say about what happens inside a set returning function.
```

```quiz
id: rs-q9
question: Which set returning function does the planner see the table underneath?
options:
  - text: One written in plain SQL as a single query and declared stable
    correct: true
    explain: Such a function is inlined, so there is no Function Scan at all and the plan is the plan of the body, costed from the real statistics of the tables it reads and able to stop early. A set returning function whose body is one query belongs in plain SQL for exactly this reason.
  - text: One written in PL/pgSQL with a single return query statement
    why: That is still a Function Scan whose row count is a guess. The language rather than the number of statements is what decides.
  - text: One written in PL/pgSQL and given a rows estimate
    why: An estimate improves the guess. It does not let the planner see the table.
  - text: One declared with a lateral join at every call site
    why: Lateral decides what the arguments may refer to. It has no effect on whether the body can be inlined.
```

```task
id: p-rs-shapes
title: "Every way a function can declare a set"
folder: /home/learner/lab/rs-shapes
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-shapes
  rm -f /home/learner/lab/rs-shapes/shapes.txt /home/learner/lab/rs-shapes/produce.txt /home/learner/lab/rs-shapes/names.txt /home/learner/lab/rs-shapes/refuse.txt
goal: |
  Build a table `g_t1` of five rows and declare a set-returning
  function in every form the server offers. Write four files.

  1. `shapes.txt` -- the catalogue row of each of the five declarations
     giving the name, the set flag, the row estimate and the printed result
     type, then the rows each of four of them returns from a FROM clause,
     then the refusal a bare record function meets with its exit status,
     the same function called with a column definition list, and what the
     table function returns from a select list rather than a FROM clause.
  2. `produce.txt` -- the rows a function built from a dynamic string
     returns, the count a function that only says return gives, the row and
     the value a function that returns next a null gives, the four rows a
     function using return query twice returns, and the notice that reports
     what return query set the row count to.
  3. `names.txt` -- the whole refusal a `returns table` function meets when
     its body names one of its own output columns, with its exit status,
     then the rows the same function returns once the conflict is pinned to
     the column.
  4. `refuse.txt` -- three refusals with their statuses, which are return
     query in a function that does not return a set, a body returning too
     few columns, and a body returning the wrong type in a column, then the
     counts a strict function returns for a null argument and for a real
     one.
hints:
  - 'A function returning a bare record has no column names of its own, so every caller has to supply them.'
  - 'Keep every function body in a file of its own and create it with psql -f, so the body can be read before it is created.'
  - 'The exit status of a client given a file is zero unless it was told to stop at the first error.'
  - 'A notice and a result table come out of psql on two different streams, so capture one of them at a time.'
solution: |
  cd /home/learner/lab/rs-shapes
  rm -f shapes.txt produce.txt names.txt refuse.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'g\_%'" > gdrop.sql
  psql -q -f gdrop.sql
  psql -q -c "drop table if exists g_t1 cascade" 2>/dev/null
  psql -q -c "create table g_t1 (id int primary key, name text, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into g_t1 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  cat > g1.sql <<'SQL1'
  create function g_setof() returns setof int language plpgsql as $$
  declare
    r record;
  begin
    for r in select id from g_t1 order by id loop
      return next r.id;
    end loop;
    return;
  end;
  $$;
  create function g_table() returns table (fid int, label text) language plpgsql as $$
  begin
    return query select id, name from g_t1 order by id;
    return;
  end;
  $$;
  create function g_rowtype() returns setof g_t1 language plpgsql as $$
  begin
    return query select * from g_t1 order by id;
    return;
  end;
  $$;
  create function g_out(out a int, out b text) returns setof record language plpgsql as $$
  begin
    a := 1; b := 'one'; return next;
    a := 2; b := 'two'; return next;
    return;
  end;
  $$;
  create function g_rec() returns setof record language plpgsql as $$
  begin
    return query select id, name from g_t1 order by id;
    return;
  end;
  $$;
  SQL1
  psql -q -f g1.sql
  psql -tA -F '|' -c "select proname, proretset, prorows, pg_get_function_result(oid) from pg_proc where proname like 'g\_%' order by 1" > shapes.txt
  psql -c "select * from g_setof()" >> shapes.txt
  psql -c "select * from g_table()" >> shapes.txt
  psql -c "select * from g_rowtype() limit 2" >> shapes.txt
  psql -c "select * from g_out()" >> shapes.txt
  psql -c "select * from g_rec()" >> shapes.txt 2>&1
  echo "exit $?" >> shapes.txt
  psql -c "select * from g_rec() as t(id int, nm text)" >> shapes.txt
  psql -c "select g_table()" >> shapes.txt
  cat > g2.sql <<'SQL2'
  create function g_dyn(col text) returns setof text language plpgsql as $$
  begin
    return query execute format('select %I::text from g_t1 order by id', col);
    return;
  end;
  $$;
  create function g_empty() returns setof int language plpgsql as $$
  begin
    return;
  end;
  $$;
  create function g_null() returns setof int language plpgsql as $$
  begin
    return next null;
    return next 7;
    return;
  end;
  $$;
  create function g_rc() returns setof int language plpgsql as $$
  declare
    n int;
  begin
    return query select id from g_t1 where qty > 5 order by id;
    get diagnostics n = row_count;
    raise notice 'the return query moved % rows', n;
    return next 100 * n;
    return;
  end;
  $$;
  SQL2
  psql -q -f g2.sql
  psql -tAc "select * from g_dyn('name')" > produce.txt
  psql -tAc "select count(*) as rows_returned from g_empty()" >> produce.txt
  psql -tAc "select coalesce(x::text, 'the null row') from g_null() x" >> produce.txt
  psql -c "select * from g_rc()" >> produce.txt 2>/dev/null
  psql -c "select * from g_rc()" 2>> produce.txt > /dev/null
  cat > g3.sql <<'SQL3'
  create function g_amb() returns table (id int, label text) language plpgsql as $$
  begin
    return query select id, name from g_t1 order by id;
    return;
  end;
  $$;
  create function g_fix() returns table (id int, label text) language plpgsql as $$
  #variable_conflict use_column
  begin
    return query select id, name from g_t1 order by id;
    return;
  end;
  $$;
  SQL3
  psql -q -f g3.sql
  psql -c "select * from g_amb()" > names.txt 2>&1
  echo "exit $?" >> names.txt
  psql -c "select * from g_fix() limit 2" >> names.txt
  cat > g4.sql <<'SQL4'
  create function g_plain() returns int language plpgsql as $$
  begin
    return query select id from g_t1 order by id;
  end;
  $$;
  SQL4
  psql -v ON_ERROR_STOP=1 -f g4.sql > refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  cat > g5.sql <<'SQL5'
  create function g_short() returns table (a int, b text) language plpgsql as $$
  begin
    return query select id from g_t1 order by id;
    return;
  end;
  $$;
  create function g_wrong() returns table (a int, b text) language plpgsql as $$
  begin
    return query select name, id from g_t1 order by id;
    return;
  end;
  $$;
  create function g_strict(n int) returns setof int language plpgsql strict as $$
  begin
    return next coalesce(n, -1);
    return;
  end;
  $$;
  SQL5
  psql -q -f g5.sql
  psql -c "select * from g_short()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "select * from g_wrong()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -tA -F '|' -c "select count(*) as with_null from g_strict(null)" -c "select count(*) as with_five from g_strict(5)" >> refuse.txt
checks:
  - name: "The five declarations and their shapes"
    run: cd /home/learner/lab/rs-shapes && test -s shapes.txt && cat shapes.txt
    expect: |
      g_out|t|1000|SETOF record
      g_rec|t|1000|SETOF record
      g_rowtype|t|1000|SETOF g_t1
      g_setof|t|1000|SETOF integer
      g_table|t|1000|TABLE(fid integer, label text)
       g_setof 
      ---------
             1
             2
             3
             4
             5
      (5 rows)

       fid | label  
      -----+--------
         1 | bolt
         2 | nut
         3 | washer
         4 | screw
         5 | nail
      (5 rows)

       id | name | qty 
      ----+------+-----
        1 | bolt |  10
        2 | nut  |  25
      (2 rows)

       a |  b  
      ---+-----
       1 | one
       2 | two
      (2 rows)

      ERROR:  a column definition list is required for functions returning "record"
      LINE 1: select * from g_rec()
                            ^
      exit 1
       id |   nm   
      ----+--------
        1 | bolt
        2 | nut
        3 | washer
        4 | screw
        5 | nail
      (5 rows)

        g_table   
      ------------
       (1,bolt)
       (2,nut)
       (3,washer)
       (4,screw)
       (5,nail)
      (5 rows)
  - name: "The three statements that produce rows"
    run: cd /home/learner/lab/rs-shapes && test -s produce.txt && cat produce.txt
    expect: |
      bolt
      nut
      washer
      screw
      nail
      0
      the null row
      7
       g_rc 
      ------
          1
          2
          4
        300
      (4 rows)

      NOTICE:  the return query moved 3 rows
  - name: "The name conflict RETURNS TABLE creates"
    run: cd /home/learner/lab/rs-shapes && test -s names.txt && cat names.txt
    expect: |
      ERROR:  column reference "id" is ambiguous
      LINE 1: select id, name from g_t1 order by id
                     ^
      DETAIL:  It could refer to either a PL/pgSQL variable or a table column.
      QUERY:  select id, name from g_t1 order by id
      CONTEXT:  PL/pgSQL function g_amb() line 3 at RETURN QUERY
      exit 1
       id | label 
      ----+-------
        1 | bolt
        2 | nut
      (2 rows)
  - name: "Three refusals and a strict function"
    run: cd /home/learner/lab/rs-shapes && test -s refuse.txt && cat refuse.txt
    expect: |
      psql:g4.sql:5: ERROR:  cannot use RETURN QUERY in a non-SETOF function
      LINE 3:   return query select id from g_t1 order by id;
                ^
      exit 3
      ERROR:  structure of query does not match function result type
      DETAIL:  Number of returned columns (1) does not match expected column count (2).
      CONTEXT:  SQL statement "select id from g_t1 order by id"
      PL/pgSQL function g_short() line 3 at RETURN QUERY
      exit 1
      ERROR:  structure of query does not match function result type
      DETAIL:  Returned type text does not match expected type integer in column "a" (position 1).
      CONTEXT:  SQL statement "select name, id from g_t1 order by id"
      PL/pgSQL function g_wrong() line 3 at RETURN QUERY
      exit 1
      0
      1
```

```task
id: p-rs-calls
title: "Where the call can go, and what the planner knows"
folder: /home/learner/lab/rs-calls
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-calls
  rm -f /home/learner/lab/rs-calls/calls.txt /home/learner/lab/rs-calls/plan.txt /home/learner/lab/rs-calls/filter.txt /home/learner/lab/rs-calls/inline.txt
goal: |
  Build a table `h_t1` of five rows, a `returns table` function in
  PL/pgSQL over it and the same body in plain SQL, and put the call in
  every place a query allows. Write four files.

  1. `calls.txt` -- the rows the function returns with ordinality, the rows
     a lateral join of the table against the function returns, the rows an
     implicit lateral over a series computed from each row returns, the
     rows two series return from a `rows from` list, the rows the same two
     series return side by side in a select list, the rows two series
     return crossed in a FROM clause, and the rows a series in a select
     list returns beside a column.
  2. `plan.txt` -- the plan of a plain call with its costs, the status of
     setting the row estimate to five, the plan again, the refusal an
     estimate of zero meets with its status, and the status of setting the
     estimate back.
  3. `filter.txt` -- the plan of a call with a filter on one of its output
     columns, then the same plan run for real showing how many rows the
     filter removed.
  4. `inline.txt` -- the plan of the plain SQL function, the plan of the
     PL/pgSQL one, the plan of the plain SQL one in a join, and the
     catalogue row of each function giving its language, its volatility and
     its set flag.
hints:
  - 'A function in a FROM clause can see the columns of a table listed before it, which is what makes the join lateral.'
  - 'The row estimate is an attribute of the function, so it is changed with alter function and read back from a plan.'
  - 'Ask for a plan without its costs when the shape of the plan is the reading, and with costs when the numbers are.'
  - 'A plain SQL function the planner can see through leaves no function scan in the plan at all.'
solution: |
  cd /home/learner/lab/rs-calls
  rm -f calls.txt plan.txt filter.txt inline.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'h\_%'" > hdrop.sql
  psql -q -f hdrop.sql
  psql -q -c "drop table if exists h_t1 cascade" 2>/dev/null
  psql -q -c "create table h_t1 (id int primary key, name text, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into h_t1 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  psql -q -c "analyze h_t1"
  cat > h1.sql <<'SQL1'
  create function h_table() returns table (fid int, label text) language plpgsql as $$
  begin
    return query select id, name from h_t1 order by id;
    return;
  end;
  $$;
  create function h_stable() returns table (fid int, label text) language sql stable as $$
    select id, name from h_t1 order by id;
  $$;
  SQL1
  psql -q -f h1.sql
  echo "the function in a FROM clause, with ordinality:" > calls.txt
  psql -c "select * from h_table() with ordinality" >> calls.txt
  psql -c "select t.id, f.label from h_t1 t join lateral h_table() f on f.fid = t.id order by t.id limit 3" >> calls.txt
  psql -c "select t.id, g.g from h_t1 t, generate_series(1, t.qty / 20) g order by t.id" >> calls.txt
  psql -c "select * from rows from (generate_series(1, 3), generate_series(1, 2))" >> calls.txt
  psql -c "select generate_series(1, 3) as a, generate_series(1, 2) as b" >> calls.txt
  psql -c "select * from generate_series(1, 2) a, generate_series(1, 2) b" >> calls.txt
  psql -tA -F '|' -c "select id, generate_series(1, 2) from h_t1 where id < 3 order by id" >> calls.txt
  psql -tA -c "explain (costs on) select * from h_table()" > plan.txt
  psql -c "alter function h_table() rows 5" >> plan.txt
  psql -tA -c "explain (costs on) select * from h_table()" >> plan.txt
  psql -c "alter function h_table() rows 0" >> plan.txt 2>&1
  echo "exit $?" >> plan.txt
  psql -c "alter function h_table() rows 1000" >> plan.txt
  psql -tA -c "explain (costs off) select * from h_table() where fid = 3" > filter.txt
  psql -tA -c "explain (analyze, costs off, timing off, buffers off, summary off) select * from h_table() where fid = 3" >> filter.txt
  psql -tA -c "explain (costs off) select * from h_stable()" > inline.txt
  psql -tA -c "explain (costs off) select * from h_table()" >> inline.txt
  psql -tA -c "explain (costs off) select t.id from h_t1 t join h_stable() f on f.fid = t.id" >> inline.txt
  psql -tA -F '|' -c "select p.proname, l.lanname, p.provolatile, p.proretset from pg_proc p join pg_language l on l.oid = p.prolang where p.proname like 'h\_%' order by 1" >> inline.txt
checks:
  - name: "Every place the call can go"
    run: cd /home/learner/lab/rs-calls && test -s calls.txt && cat calls.txt
    expect: |
      the function in a FROM clause, with ordinality:
       fid | label  | ordinality 
      -----+--------+------------
         1 | bolt   |          1
         2 | nut    |          2
         3 | washer |          3
         4 | screw  |          4
         5 | nail   |          5
      (5 rows)

       id | label  
      ----+--------
        1 | bolt
        2 | nut
        3 | washer
      (3 rows)

       id | g 
      ----+---
        2 | 1
        4 | 1
        4 | 2
      (3 rows)

       generate_series | generate_series 
      -----------------+-----------------
                     1 |               1
                     2 |               2
                     3 |                
      (3 rows)

       a | b 
      ---+---
       1 | 1
       2 | 2
       3 |  
      (3 rows)

       a | b 
      ---+---
       1 | 1
       1 | 2
       2 | 1
       2 | 2
      (4 rows)

      1|1
      1|2
      2|1
      2|2
  - name: "The row estimate and the refusal"
    run: cd /home/learner/lab/rs-calls && test -s plan.txt && cat plan.txt
    expect: |
      Function Scan on h_table  (cost=0.25..10.25 rows=1000 width=36)
      ALTER FUNCTION
      Function Scan on h_table  (cost=0.25..0.30 rows=5 width=36)
      ERROR:  ROWS must be positive
      exit 1
      ALTER FUNCTION
  - name: "A filter above a function scan"
    run: cd /home/learner/lab/rs-calls && test -s filter.txt && cat filter.txt
    expect: |
      Function Scan on h_table
        Filter: (fid = 3)
      Function Scan on h_table (actual rows=1.00 loops=1)
        Filter: (fid = 3)
        Rows Removed by Filter: 4
  - name: "The plain SQL function the planner inlines"
    run: cd /home/learner/lab/rs-calls && test -s inline.txt && cat inline.txt
    expect: |
      Sort
        Sort Key: h_t1.id
        ->  Seq Scan on h_t1
      Function Scan on h_table
      Hash Join
        Hash Cond: (h_t1.id = t.id)
        ->  Sort
              Sort Key: h_t1.id
              ->  Seq Scan on h_t1
        ->  Hash
              ->  Seq Scan on h_t1 t
      h_stable|sql|s|t
      h_table|plpgsql|v|t
```

```task
id: p-rs-cost
title: "What it cannot do, and the other two engines"
folder: /home/learner/lab/rs-cost
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-cost
  rm -f /home/learner/lab/rs-cost/stream.txt /home/learner/lab/rs-cost/spill.txt /home/learner/lab/rs-cost/mysql.txt /home/learner/lab/rs-cost/sqlite.txt
goal: |
  Prove that a set-returning function in PL/pgSQL does not stream, then
  ask the other two engines for the same thing. Write four files.

  1. `stream.txt` -- the one row a limit of one asks for from a function
     that raises a notice for every row it produces, then every notice that
     function raised, then the plan of that call run for real.
  2. `spill.txt` -- the working memory the query ran with, whether the
     query wrote any temporary file, and whether it wrote more than a
     megabyte, for a function that produces two hundred thousand rows under
     a limit of one.
  3. `mysql.txt` -- the refusal a MySQL function declaring a table result
     meets with its exit status, the rows the one table-valued function
     MySQL has returns from a JSON array, the status of creating a
     procedure that fills a temporary table, the rows that procedure leaves
     behind, and the count of it in the routine catalogue.
  4. `sqlite.txt` -- the refusal a SQLite create function statement meets
     with its exit status, the count of the three table-valued modules the
     build carries, the count a series of three returns, and the rows a
     join of a table against the JSON walker returns.
hints:
  - 'A notice is written as the function runs, so counting the notices tells you how far the function got.'
  - 'Temporary file counters live in the per-database statistics view, so read them before and after the query and subtract.'
  - 'A MySQL procedure body holds several statements separated by semicolons, so the client needs its own delimiter directive.'
  - 'A temporary table in MySQL belongs to the connection that made it, so fill it and read it in the same client call.'
solution: |
  cd /home/learner/lab/rs-cost
  rm -f stream.txt spill.txt mysql.txt sqlite.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'k\_%'" > kdrop.sql
  psql -q -f kdrop.sql
  cat > k1.sql <<'SQL1'
  create function k_noisy() returns setof int language plpgsql as $$
  begin
    for i in 1 .. 5 loop
      raise notice 'the function reached row %', i;
      return next i;
    end loop;
    return;
  end;
  $$;
  create function k_big() returns setof int language plpgsql as $$
  begin
    return query select g from generate_series(1, 200000) g;
    return;
  end;
  $$;
  SQL1
  psql -q -f k1.sql
  echo "the one row the limit asked for:" > stream.txt
  psql -c "select * from k_noisy() limit 1" 2>/dev/null >> stream.txt
  psql -c "select * from k_noisy() limit 1" 2>> stream.txt > /dev/null
  psql -tA -c "explain (analyze, costs off, timing off, buffers off, summary off) select * from k_noisy() limit 1" >> stream.txt 2>/dev/null
  psql -tAc "select temp_files, temp_bytes from pg_stat_database where datname = current_database()" > b1.txt
  psql -tA -c "set work_mem = '64kB'; show work_mem" | tail -1 > w1.txt
  psql -q -c "set work_mem = '64kB'; select count(*) from (select * from k_big() limit 1) x" > /dev/null
  psql -tAc "select temp_files, temp_bytes from pg_stat_database where datname = current_database()" > b2.txt
  echo "the work memory the query ran with: $(cat w1.txt)" > spill.txt
  awk -F'|' 'NR == FNR {f = $1; b = $2; next} {print "temp files were written: " (($1 - f) > 0); print "temp bytes over one megabyte: " (($2 - b) > 1048576)}' b1.txt b2.txt >> spill.txt
  mysql learner -e "drop procedure if exists k_fill; drop function if exists k_tab" 2>&1 | head -1
  cat > k2.sql <<'SQL2'
  create function k_tab() returns table (id int) deterministic
    return 1;
  SQL2
  mysql learner < k2.sql > mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select j.v from json_table('[10, 25, 5]', '\$[*]' columns (v int path '\$')) j" >> mysql.txt 2>&1
  cat > k3.sql <<'SQL3'
  delimiter $$
  create procedure k_fill()
  begin
    drop temporary table if exists k_out;
    create temporary table k_out (id int, name varchar(20));
    insert into k_out values (1, 'bolt'), (2, 'nut');
  end$$
  delimiter ;
  SQL3
  mysql learner < k3.sql > /dev/null 2>&1
  echo "the procedure was created with status $?" >> mysql.txt
  mysql learner -NB -e "call k_fill(); select * from k_out" >> mysql.txt 2>&1
  mysql learner -NB -e "select count(*) as n from information_schema.routines where routine_schema = 'learner' and routine_name = 'k_fill'" >> mysql.txt 2>&1
  rm -f k.db
  sqlite3 k.db "create function k_tab() returns table (id int)" > sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 k.db "select count(*) as n from pragma_module_list where name in ('generate_series', 'json_each', 'json_tree')" >> sqlite.txt
  sqlite3 k.db "select count(*) from generate_series(1, 3)" >> sqlite.txt
  sqlite3 -table k.db "create table t1 (id int, tags text); insert into t1 values (1, '[10, 25]'), (2, '[5]'); select t1.id, j.value from t1, json_each(t1.tags) j order by t1.id, j.value" >> sqlite.txt
checks:
  - name: "A limit does not stop the function"
    run: cd /home/learner/lab/rs-cost && test -s stream.txt && cat stream.txt
    expect: |
      the one row the limit asked for:
       k_noisy 
      ---------
             1
      (1 row)

      NOTICE:  the function reached row 1
      NOTICE:  the function reached row 2
      NOTICE:  the function reached row 3
      NOTICE:  the function reached row 4
      NOTICE:  the function reached row 5
      Limit (actual rows=1.00 loops=1)
        ->  Function Scan on k_noisy (actual rows=1.00 loops=1)
  - name: "The spill a whole materialised set causes"
    run: cd /home/learner/lab/rs-cost && test -s spill.txt && cat spill.txt
    expect: |
      the work memory the query ran with: 64kB
      temp files were written: 1
      temp bytes over one megabyte: 1
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/rs-cost && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'table (id int) deterministic
        return 1' at line 1
      exit 1
      10
      25
      5
      the procedure was created with status 0
      1	bolt
      2	nut
      1
  - name: "The same job in SQLite"
    run: cd /home/learner/lab/rs-cost && test -s sqlite.txt && cat sqlite.txt
    expect: |
      Error: in prepare, near "function": syntax error
        create function k_tab() returns table (id int)
               ^--- error here
      exit 1
      3
      3
      +----+-------+
      | id | value |
      +----+-------+
      | 1  | 10    |
      | 1  | 25    |
      | 2  | 5     |
      +----+-------+
```
