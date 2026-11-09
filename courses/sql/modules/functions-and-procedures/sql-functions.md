---
id: sql-functions
title: "SQL functions"
summary: "A function written in plain SQL is not a program the server runs for you, it is a query the planner can paste into yours. This lesson writes one in both body forms, reads what the catalogue keeps for each, and watches the planner make the call disappear."
minutes: 50
objectives:
  - "Write a SQL function in both body forms, and say what the catalogue stores for each."
  - "Give a function named arguments, a default and a variadic list, and overload it."
  - "Return a scalar, a composite, a record, a set and a table from plain SQL."
  - "Prove that the planner inlines a SQL function, and name four things that stop it."
  - "Read the dependency a parsed body creates, and the search path trap a string body carries."
  - "Compare with MySQL, whose functions are never inlined, and with SQLite, which has no CREATE FUNCTION at all."
---

This module is about code that runs inside the database, and this lesson is
first because a SQL function is the only kind that is not really code. A
PL/pgSQL function is a program: it has variables and loops and the server
runs it statement by statement. A function written in plain SQL is a query
with a name, and in the common case the planner does not run it at all. It
pastes the body into the query that called it and plans the result as one
statement, which is why a SQL function can use an index that the same logic
in any other language cannot.

That one fact decides everything else in the lesson. It is why the
attributes you can attach to a function sometimes do nothing. It is why a
function can vanish from a plan and from the statistics view at the same
time. It is why the error in a body can arrive at a moment that has nothing
to do with when the body was written. And it is why there are exactly four
things worth remembering that stop it, because when inlining stops, a SQL
function becomes an ordinary function call evaluated once per row.

The lab is the course cluster's own database, holding a table of a hundred
thousand rows with an index on a low cardinality column so that a plan has
something to choose, and a table of five rows to write small functions
against. Beside them are the course MySQL server, which has stored
functions and no inlining at all, and a SQLite file, which has no statement
for making a function in the first place. Everything here is created with a
`fn_` prefix so that the readings are about our own objects and not about
whatever else is in the database.

## What the server already has

Before writing anything, it is worth knowing how many functions a cluster
has and what language they are in, because the answer puts the rest of the
lesson in proportion.

```console runnable
$ psql -tA -F '|' -c "select lanname, count(*) from pg_proc p join pg_language l on l.oid = p.prolang group by 1 order by 2 desc"
internal|3263
c|89
sql|61
```

Three languages, and the big number is the one nobody writes. Those are the
functions compiled into the server: every operator, every aggregate
transition function, every type input and output function. The ninety in
`c` are the ones in loadable modules. The sixty one in `sql` are the
interesting number for this lesson, because the server itself ships SQL
functions, which means the form is not a convenience for applications but
the form some of the system is written in.

Not all of those are functions in the sense this lesson means. The
catalogue uses one table for four kinds of thing.

```console runnable
$ psql -tA -F '|' -c "select prokind, count(*) from pg_proc group by 1 order by 1"
a|161
f|3237
w|15
```

An `f` is a function, an `a` is an aggregate, a `w` is a window function,
and the fourth kind, `p` for a procedure, has no rows yet because nothing
in a new database is a procedure. All four live in `pg_proc` and are told
apart by that one column.

And our own count, which is the one that will grow as the lesson goes on.

```console runnable
$ psql -tAc "select count(*) from pg_proc p join pg_language l on l.oid = p.prolang where l.lanname = 'sql' and p.oid >= 16384"
0
```

Zero, because every object identifier below sixteen thousand three hundred
and eighty four was created by initialisation, and nothing above it exists
yet in this database.

## The two bodies

A SQL function can be written two ways, and the difference between them is
the single most useful thing in this lesson. The old way is a string: the
body is text, handed to the server in quotes.

```console runnable
$ psql -c "create function fn_double(n int) returns int language sql as 'select n * 2'"
CREATE FUNCTION
```

The new way, which arrived in version fourteen, is a standard body: the
body is a statement, not a string, written between `BEGIN ATOMIC` and
`END`.

```console runnable
$ psql -c "create function fn_triple(n int) returns int language sql begin atomic select n * 3; end"
CREATE FUNCTION
```

Both of them are functions of one integer argument returning an integer,
and `\df` cannot tell them apart.

```console runnable
$ psql -c "\df fn_double"
                         List of functions
 Schema |   Name    | Result data type | Argument data types | Type 
--------+-----------+------------------+---------------------+------
 public | fn_double | integer          | n integer           | func
(1 row)
```

The difference shows the moment the definitions are read back. The string
body comes back as text, quoted with the dollar quoting psql uses for
anything that might contain a quote of its own.

```console runnable
$ psql -c "\sf fn_double"
CREATE OR REPLACE FUNCTION public.fn_double(n integer)
 RETURNS integer
 LANGUAGE sql
AS $function$select n * 2$function$
```

The standard body comes back as a statement, and it is not the statement
that was typed.

```console runnable
$ psql -c "\sf fn_triple"
CREATE OR REPLACE FUNCTION public.fn_triple(n integer)
 RETURNS integer
 LANGUAGE sql
BEGIN ATOMIC
 SELECT (n * 3);
END
```

Those parentheses around the multiplication were not in the command. What
is stored is not the text of the body but the parsed tree of it, and what
is printed is that tree turned back into SQL. The text is gone.

That is measurable in the catalogue, where the two forms occupy two
different columns.

```console runnable
$ psql -tA -F '|' -c "select proname, length(prosrc) as src_len, prosqlbody is null as body_null from pg_proc where proname in ('fn_double', 'fn_triple') order by 1"
fn_double|12|t
fn_triple|0|f
```

The string function has twelve characters of source and no parsed body. The
standard one has a parsed body and a source string of length zero, which is
an empty string rather than a null, so a query looking for a function with
no source has to compare the length and not the null.

Everything else in the row is the same for both, and worth reading once
because three of the values are defaults people are surprised by.

```console runnable
$ psql -tA -F '|' -c "select proname, prokind, provolatile, proparallel, procost, prorows, proisstrict, proretset, prosecdef from pg_proc where proname in ('fn_double', 'fn_triple') order by 1"
fn_double|f|v|u|100|0|f|f|f
fn_triple|f|v|u|100|0|f|f|f
```

Both are volatile, which is the default and the most pessimistic marking a
function can have. Both are parallel unsafe, which is also the default, and
which means that a query calling either of them cannot use a parallel plan
until somebody says otherwise. Both have a cost of a hundred and an
estimated row count of zero, numbers that matter only in the cases later in
this lesson where the function survives into the plan.

There is a function for reading the parsed body directly, which is what
psql ran behind the backslash command.

```console runnable
$ psql -tAc "select pg_get_function_sqlbody('fn_triple(int)'::regprocedure)"
BEGIN ATOMIC
 SELECT (n * 3);
END
```

For a string body it has nothing to return.

```console runnable
$ psql -tAc "select pg_get_function_sqlbody('fn_double(int)'::regprocedure) is null as nothing_stored"
t
```

Both functions work, and they both answer the same way.

```console runnable
$ psql -c "select fn_double(21), fn_triple(14)"
 fn_double | fn_triple 
-----------+-----------
        42 |        42
(1 row)
```

## Arguments

An argument with a name can be passed by that name, which is worth using
for any function with more than two of them.

```console runnable
$ psql -c "select fn_double(n => 5)"
 fn_double 
-----------
        10
(1 row)
```

A name is optional. A function can declare only the type, and then the body
has to refer to the argument by its position, which in the standard body
form means it cannot refer to it at all.

```console runnable
$ psql -c "create function fn_ten(int) returns int language sql immutable as 'select 10'"
CREATE FUNCTION
```

```console runnable
$ psql -c "\sf fn_ten"
CREATE OR REPLACE FUNCTION public.fn_ten(integer)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
AS $function$select 10$function$
```

The definition prints back with just the type, and notice that the
immutable marking made it into the printed definition while the default
volatile marking did not. What is printed is the difference from the
defaults.

An argument can have a default, which makes it optional at the call site.

```console runnable
$ psql -c "create function fn_tax(amount numeric, rate numeric default 0.2) returns numeric language sql immutable begin atomic select amount * (1 + rate); end"
CREATE FUNCTION
```

```console runnable
$ psql -c "select fn_tax(100), fn_tax(100, 0.05)"
 fn_tax | fn_tax 
--------+--------
  120.0 | 105.00
(1 row)
```

The two answers have different scales because the literals do. The first
call multiplied by the default rate, which is written as a numeric with one
decimal place, and the second by a rate with two.

Two functions can share a name if their argument lists differ, which is how
the system's own functions manage to take several types.

```console runnable
$ psql -c "create function fn_tax(amount int) returns numeric language sql immutable begin atomic select amount * 1.2; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "\df fn_tax"
                                  List of functions
 Schema |  Name  | Result data type |           Argument data types            | Type 
--------+--------+------------------+------------------------------------------+------
 public | fn_tax | numeric          | amount integer                           | func
 public | fn_tax | numeric          | amount numeric, rate numeric DEFAULT 0.2 | func
(2 rows)
```

The listing shows both, with the default printed in the argument list where
it belongs. The price of overloading is that a name on its own is no longer
enough to say which function is meant.

```console runnable
$ psql -c "drop function fn_tax"; echo "exit $?"
ERROR:  function name "fn_tax" is not unique
HINT:  Specify the argument list to select the function unambiguously.
exit 1
```

```console runnable
$ psql -c "drop function fn_tax(int)"; echo "exit $?"
DROP FUNCTION
exit 0
```

The hint is the whole story: once a name is overloaded, every statement
about one of them needs the argument list.

A function can take a whole list of arguments of one type.

```console runnable
$ psql -c "create function fn_biggest(variadic vals int[]) returns int language sql immutable begin atomic select max(v) from unnest(vals) v; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "select fn_biggest(3, 9, 2), fn_biggest(1)"
 fn_biggest | fn_biggest 
------------+------------
          9 |          1
(1 row)
```

One call with three arguments and one with one, and the catalogue records
the variadic type beside an argument list that is one array.

```console runnable
$ psql -tA -F '|' -c "select provariadic::regtype::text, proargtypes::regtype[]::text from pg_proc where proname = 'fn_biggest'"
integer|[0:0]={integer[]}
```

Arguments are typed, and the type is checked at the call site rather than
in the body.

```console runnable
$ psql -c "select fn_double('x')"; echo "exit $?"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: select fn_double('x')
                         ^
exit 1
```

## What comes back

A function that is called for its effect and not its answer returns
nothing, which is a type of its own.

```console runnable
$ psql -c "create function fn_touch() returns void language sql begin atomic update fn_t2 set qty = qty where id = 1; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "select fn_touch()"
 fn_touch 
----------
 
(1 row)
```

The cell is empty rather than null, because void has exactly one value and
it prints as nothing.

A function can return a whole row of a table, by naming the table as the
return type.

```console runnable
$ psql -c "create function fn_one_row(i int) returns fn_t2 language sql begin atomic select * from fn_t2 where id = i; end"
CREATE FUNCTION
```

Reading it in the `FROM` clause expands the row into columns.

```console runnable
$ psql -c "select * from fn_one_row(2)"
 id | name | qty 
----+------+-----
  2 | nut  |  25
(1 row)
```

Reading it in the select list keeps it as one value, printed the way a
composite prints, with parentheses and commas.

```console runnable
$ psql -c "select fn_one_row(2)"
 fn_one_row 
------------
 (2,nut,25)
(1 row)
```

The other way to return more than one value is to declare the extra values
as output arguments.

```console runnable
$ psql -c "create function fn_split(in i int, out nm text, out q int) language sql begin atomic select name, qty from fn_t2 where id = i; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from fn_split(3)"
   nm   | q 
--------+---
 washer | 5
(1 row)
```

Nothing in the call mentions them, and the result is the same shape as
before. The catalogue records them in two extra columns.

```console runnable
$ psql -tA -F '|' -c "select proname, prorettype::regtype::text, proargmodes::text, proallargtypes::regtype[]::text from pg_proc where proname in ('fn_one_row', 'fn_split') order by 1"
fn_one_row|fn_t2||
fn_split|record|{i,o,o}|{integer,text,integer}
```

The first function returns the table's own type. The second returns
`record`, which is the type the server uses when the shape is described by
the argument list rather than by a named type, and its argument modes say
one in and two out.

A function can also return `record` without saying anything about its
columns, which pushes the question to the caller.

```console runnable
$ psql -c "create function fn_rec() returns record language sql begin atomic select 1, 2; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from fn_rec()"; echo "exit $?"
ERROR:  a column definition list is required for functions returning "record"
LINE 1: select * from fn_rec()
                      ^
exit 1
```

The refusal is exact: a function whose return type is `record` and which
has no output arguments cannot be read as a table until the reader says
what the columns are.

```console runnable
$ psql -c "select * from fn_rec() as r(a int, b int)"
 a | b 
---+---
 1 | 2
(1 row)
```

The clean way to return several rows of several columns is to declare the
whole shape.

```console runnable
$ psql -c "create function fn_low(lim int) returns table (name text, qty int) language sql begin atomic select name, qty from fn_t2 where qty < lim order by qty; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from fn_low(20)"
  name  | qty 
--------+-----
 nail   |   0
 washer |   5
 bolt   |  10
(3 rows)
```

A set of single values needs no column names.

```console runnable
$ psql -c "create function fn_ids(lim int) returns setof int language sql stable begin atomic select id from fn_t2 where qty < lim order by id; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "select * from fn_ids(20)"
 fn_ids 
--------
      1
      3
      5
(3 rows)
```

A set returning function can also be called in the select list, which
produces the same rows.

```console runnable
$ psql -c "select fn_ids(20)"
 fn_ids 
--------
      1
      3
      5
(3 rows)
```

The declared shape is checked against the body, at creation.

```console runnable
$ psql -c "create function fn_short() returns table (a int, b int) language sql begin atomic select 1; end"; echo "exit $?"
ERROR:  return type mismatch in function declared to return record
DETAIL:  Final statement returns too few columns.
CONTEXT:  SQL function "fn_short"
exit 1
```

Two columns were promised and one was delivered, and the message names the
function in a context line because the error is about the body rather than
about the statement that contained it.

## When the body is read

A body with a mistake in it is refused when the function is created, not
when it is called.

```console runnable
$ psql -c "create function fn_bad() returns int language sql as 'select nosuchcol from fn_t2'"; echo "exit $?"
ERROR:  column "nosuchcol" does not exist
LINE 1: ...tion fn_bad() returns int language sql as 'select nosuchcol ...
                                                             ^
exit 1
```

That is a setting rather than a rule, and the setting can be turned off
for a session.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name = 'check_function_bodies'"
check_function_bodies|on|user
```

It is a `user` setting, which means any connection can change it for
itself, and turning it off is the usual way to restore a dump whose
functions refer to objects that the dump has not created yet.

```console runnable
$ psql -c "set check_function_bodies = off" -c "create function fn_bad() returns int language sql as 'select nosuchcol from fn_t2'"
SET
CREATE FUNCTION
```

The function now exists with a body that cannot work. The error has not
gone away, it has moved.

```console runnable
$ psql -c "select fn_bad()"; echo "exit $?"
ERROR:  column "nosuchcol" does not exist
LINE 1: select nosuchcol from fn_t2
               ^
QUERY:  select nosuchcol from fn_t2
CONTEXT:  SQL function "fn_bad" during inlining
exit 1
```

Two things in that message are worth having. The `QUERY` line is the body,
quoted back, which is how you find out what a function that was created
with the check off actually says. And the context line says the failure
happened during inlining, which is the first appearance of the mechanism
the second half of this lesson is about: the body was not run, it was
pasted into the calling query, and the paste is what failed.

The setting does not help a standard body.

```console runnable
$ psql -c "set check_function_bodies = off" -c "create function fn_bad2() returns int language sql begin atomic select nosuchcol from fn_t2; end"; echo "exit $?"
SET
ERROR:  column "nosuchcol" does not exist
LINE 1: ...d2() returns int language sql begin atomic select nosuchcol ...
                                                             ^
exit 1
```

It cannot, because a standard body is stored as a parsed tree and the
parsing is what fails. The two forms differ in when they can be wrong: a
string body can be wrong for as long as nobody calls it, and a standard
body cannot be wrong at all.

A body in a language the database does not have is refused whatever the
setting says.

```console runnable
$ psql -c "create function fn_py() returns int language plpython3u as 'return 1'"; echo "exit $?"
ERROR:  language "plpython3u" does not exist
HINT:  Use CREATE EXTENSION to load the language into the database.
exit 1
```

## What a parsed body depends on

Two functions that compute the same number, one in each body form.

```console runnable
$ psql -c "create function fn_total() returns bigint language sql begin atomic select sum(qty) from fn_t2; end"
CREATE FUNCTION
```

```console runnable
$ psql -c "create function fn_total_str() returns bigint language sql as 'select sum(qty) from fn_t2'"
CREATE FUNCTION
```

They do not have the same relationship to the table they read.

```console runnable
$ psql -tA -F '|' -c "select p.proname, count(d.objid) from pg_proc p left join pg_depend d on d.objid = p.oid and d.refclassid = 'pg_class'::regclass and d.refobjid = 'fn_t2'::regclass where p.proname in ('fn_total', 'fn_total_str') group by 1 order by 1"
fn_total|1
fn_total_str|0
```

The parsed body produced a dependency row and the string did not, because a
parsed tree holds object identifiers and a string holds characters. The
consequence is immediate.

```console runnable
$ psql -c "drop table fn_t2"; echo "exit $?"
ERROR:  cannot drop table fn_t2 because other objects depend on it
DETAIL:  function fn_touch() depends on table fn_t2
function fn_one_row(integer) depends on table fn_t2
function fn_split(integer) depends on table fn_t2
function fn_low(integer) depends on table fn_t2
function fn_ids(integer) depends on table fn_t2
function fn_total() depends on table fn_t2
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

Six functions written so far read that table, and every one of them is a
standard body, so the table cannot be dropped while any of them exists. The
string bodied function is not in the list and would not have stopped the
drop.

The dependency is on the object and not on the name, which is the part
worth proving. Here is what the parsed body looks like now.

```console runnable
$ psql -tAc "select pg_get_function_sqlbody('fn_total()'::regprocedure)"
BEGIN ATOMIC
 SELECT sum(fn_t2.qty) AS sum
    FROM fn_t2;
END
```

Now rename the column it reads.

```console runnable
$ psql -c "alter table fn_t2 rename column qty to quantity"
ALTER TABLE
```

```console runnable
$ psql -tAc "select pg_get_function_sqlbody('fn_total()'::regprocedure)"
BEGIN ATOMIC
 SELECT sum(fn_t2.quantity) AS sum
    FROM fn_t2;
END
```

The body changed. Nobody edited it, and the function was not recreated: the
tree stored the column by number, and printing the tree looks the name up
as it is today. The function still works.

```console runnable
$ psql -tAc "select fn_total()"
80
```

The string bodied twin does not.

```console runnable
$ psql -c "select fn_total_str()"; echo "exit $?"
ERROR:  column "qty" does not exist
LINE 1: select sum(qty) from fn_t2
                   ^
QUERY:  select sum(qty) from fn_t2
CONTEXT:  SQL function "fn_total_str" during inlining
exit 1
```

The string still says the old name, because a string is not a dependency
and nothing updated it. That is the trade in one pair of readings: a parsed
body follows the schema it was written against, and a string body is a
comment that happens to run.

```console runnable
$ psql -c "alter table fn_t2 rename column quantity to qty"
ALTER TABLE
```

A dependency goes the other way too. A function used in a column default is
depended upon by the table.

```console runnable
$ psql -c "create table fn_t3 (a numeric, b numeric default fn_tax(10, 0.1))"
CREATE TABLE
```

```console runnable
$ psql -c "insert into fn_t3 (a) values (1)"
INSERT 0 1
```

```console runnable
$ psql -c "select * from fn_t3"
 a |  b   
---+------
 1 | 11.0
(1 row)
```

```console runnable
$ psql -c "drop function fn_tax(numeric, numeric)"; echo "exit $?"
ERROR:  cannot drop function fn_tax(numeric,numeric) because other objects depend on it
DETAIL:  default value for column b of table fn_t3 depends on function fn_tax(numeric,numeric)
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

## The search path

The second consequence of a parsed body is harder to see and matters more.
Here is another table with the same name in another schema.

```console runnable
$ psql -c "create schema fn_s1"
CREATE SCHEMA
```

```console runnable
$ psql -c "create table fn_s1.fn_t2 (id int, name text, qty int)"
CREATE TABLE
```

```console runnable
$ psql -c "insert into fn_s1.fn_t2 values (9, 'other', 999)"
INSERT 0 1
```

With the default search path, both functions read the table in `public` and
agree.

```console runnable
$ psql -tA -F '|' -c "select fn_total(), fn_total_str()"
80|80
```

Now put the other schema first.

```console runnable
$ psql -tA -F '|' -c "set search_path = fn_s1, public" -c "select fn_total(), fn_total_str()"
SET
80|999
```

The parsed body still answers eighty, and the string body answers nine
hundred and ninety nine. The parsed body resolved the name once, when the
function was created, and is pinned to that table for ever. The string body
resolves the name on every call, using whatever search path the caller
happens to have, which means its answer is a property of the session and
not of the function.

That is the reason the standard body form exists. A string bodied function
can be made to read a different table by anybody who can set a search path,
and the module on [[roles-and-security]] is about what that is worth to
somebody who should not have it.

## Inlining

Now the mechanism the whole lesson has been pointing at. Two functions that
halve a number, one in SQL and one in PL/pgSQL, both marked immutable so
that nothing but the language differs.

```console runnable
$ psql -c "create function fn_half(n int) returns int language sql immutable as 'select n / 2'"
CREATE FUNCTION
```

```console runnable
$ psql -c "create function fn_half_pl(n int) returns int language plpgsql immutable as 'begin return n / 2; end'"
CREATE FUNCTION
```

Here is the SQL one applied to a column of the hundred thousand row table.

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_half(c) = 21"
                    QUERY PLAN                    
--------------------------------------------------
 Aggregate
   ->  Index Only Scan using fn_t1_c_idx on fn_t1
         Filter: ((c / 2) = 21)
(3 rows)
```

There is no function in that plan. The filter is the body, with the
argument replaced by the column, and the scan is an index only scan because
the planner could see that the only columns the query needs are in the
index. The function was pasted in before planning began.

Here is the same query with the PL/pgSQL twin.

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_half_pl(c) = 21"
              QUERY PLAN              
--------------------------------------
 Aggregate
   ->  Seq Scan on fn_t1
         Filter: (fn_half_pl(c) = 21)
(3 rows)
```

The function is still there, the scan is a sequential scan, and the plan
says nothing about what the function does because the planner does not
know. That is the difference inlining makes, in two plans.

The statistics view proves it from the other side. Nothing has been counted
yet.

```console runnable
$ psql -tAc "select count(*) from pg_stat_user_functions"
0
```

Now run both queries with function tracking on for the session.

```console runnable
$ psql -c "set track_functions = 'all'" -tAc "select count(*) from fn_t1 where fn_half(c) = 21"
SET
200
```

```console runnable
$ psql -c "set track_functions = 'all'" -tAc "select count(*) from fn_t1 where fn_half_pl(c) = 21"
SET
200
```

Both answered two hundred. Here is what the server recorded.

```console runnable
$ psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions order by funcname"
fn_half_pl|100000
```

One row. The PL/pgSQL function was called a hundred thousand times, once
per row, and the SQL function has no row at all, because a function that
never ran cannot be counted. The module on [[monitoring]] uses that view for
finding expensive functions, and this is the footnote to it: an inlined
function is invisible there, and its cost shows up as part of the query
instead.

Inlining nests.

```console runnable
$ psql -c "create function fn_quarter(n int) returns int language sql immutable as 'select fn_half(fn_half(n))'"
CREATE FUNCTION
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_quarter(c) = 10"
                    QUERY PLAN                    
--------------------------------------------------
 Aggregate
   ->  Index Only Scan using fn_t1_c_idx on fn_t1
         Filter: (((c / 2) / 2) = 10)
(3 rows)
```

Both levels went in, and what is left is arithmetic.

It happens in the select list as well as in a filter, which the verbose
form shows directly.

```console runnable
$ psql -c "explain (verbose, costs off) select fn_half(c) from fn_t1 where a = 1"
                 QUERY PLAN                  
---------------------------------------------
 Index Scan using fn_t1_pkey on public.fn_t1
   Output: (c / 2)
   Index Cond: (fn_t1.a = 1)
(3 rows)
```

The output column is the body.

The reason this is worth caring about is that an expression the planner can
see is an expression an index can match. Here is an index on the expression
the function computes.

```console runnable
$ psql -c "create index fn_t1_half_idx on fn_t1 ((c / 2))"
CREATE INDEX
```

```console runnable
$ psql -c "analyze fn_t1"
ANALYZE
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_half(c) = 21"
                   QUERY PLAN                    
-------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on fn_t1
         Recheck Cond: ((c / 2) = 21)
         ->  Bitmap Index Scan on fn_t1_half_idx
               Index Cond: ((c / 2) = 21)
(5 rows)
```

The query still says the function, and the plan uses an index on the
expression. No index in the system can match the PL/pgSQL version of the
same logic, because the planner never sees past the function call. The
module on [[indexes]] is where expression indexes are built, and this is the
one place where the expression in the index and the expression in the query
do not have to look the same.

There is one more reading here, and it is the uncomfortable one. Inlining
does not care about the volatility marking.

```console runnable
$ psql -c "create function fn_half_v(n int) returns int language sql as 'select n / 2'"
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select provolatile from pg_proc where proname = 'fn_half_v'"
v
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_half_v(c) = 21"
                   QUERY PLAN                    
-------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on fn_t1
         Recheck Cond: ((c / 2) = 21)
         ->  Bitmap Index Scan on fn_t1_half_idx
               Index Cond: ((c / 2) = 21)
(5 rows)
```

A volatile function, which the planner is supposed to treat as something it
may not move, reorder or cache, was pasted into the query and then matched
against an index. The marking described the function, and after inlining
there is no function to describe. The module on
[[explain-and-the-planner]] is where plan shapes come from; this is a case
where the shape is decided before the planner starts.

## What stops it

Four things stop inlining, and the fourth is the one nobody guesses. The
first three are easy to make.

```console runnable
$ psql -c "create function fn_half_sd(n int) returns int language sql immutable security definer as 'select n / 2'"
CREATE FUNCTION
```

```console runnable
$ psql -c "create function fn_half_cfg(n int) returns int language sql immutable set search_path = pg_catalog as 'select n / 2'"
CREATE FUNCTION
```

```console runnable
$ psql -c "create function fn_half_two(n int) returns int language sql immutable begin atomic select 0; select n / 2; end"
CREATE FUNCTION
```

One runs as its owner, one sets a parameter for the duration of the call,
and one has two statements in its body. Here is what each does to the plan.

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_half_sd(c) = 21"
              QUERY PLAN              
--------------------------------------
 Aggregate
   ->  Seq Scan on fn_t1
         Filter: (fn_half_sd(c) = 21)
(3 rows)
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_half_cfg(c) = 21"
              QUERY PLAN               
---------------------------------------
 Aggregate
   ->  Seq Scan on fn_t1
         Filter: (fn_half_cfg(c) = 21)
(3 rows)
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_half_two(c) = 21"
              QUERY PLAN               
---------------------------------------
 Aggregate
   ->  Seq Scan on fn_t1
         Filter: (fn_half_two(c) = 21)
(3 rows)
```

All three are back to a sequential scan with a function call in the filter,
and all three are marked immutable, so the marking is not what decides.
A security definer function cannot be inlined because inlining would run
its body as the caller. A function with a `SET` clause cannot be inlined
because the setting has to be in force for the body and nothing else. And a
function with two statements cannot be inlined because a query can hold one
statement, not two.

The two statement one still works, and its answer is the last statement.

```console runnable
$ psql -tAc "select fn_half_two(84)"
42
```

The fourth is about nulls. Two functions with the same body, one of them
declared strict.

```console runnable
$ psql -c "create function fn_cz(n int) returns int language sql immutable strict as 'select coalesce(n, -1)'"
CREATE FUNCTION
```

```console runnable
$ psql -c "create function fn_cz2(n int) returns int language sql immutable as 'select coalesce(n, -1)'"
CREATE FUNCTION
```

A strict function returns null for a null argument without running its
body. The body here would return minus one for a null argument, so the two
are not the same function, and only one of them can be pasted into a query.

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_cz(c) = 5"
           QUERY PLAN           
--------------------------------
 Aggregate
   ->  Seq Scan on fn_t1
         Filter: (fn_cz(c) = 5)
(3 rows)
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where fn_cz2(c) = 5"
                    QUERY PLAN                    
--------------------------------------------------
 Aggregate
   ->  Index Only Scan using fn_t1_c_idx on fn_t1
         Filter: (COALESCE(c, '-1'::integer) = 5)
(3 rows)
```

The strict one stayed. The one that is not strict was inlined and reached
the index. The rule is that a strict function is only inlined when the
inlined expression would itself be null for a null input, and `coalesce` is
exactly the thing that is not.

```console runnable
$ psql -c "drop index fn_t1_half_idx"
DROP INDEX
```

## The attributes that only matter when it does not

A function carries a cost and, if it returns a set, a row estimate. Both
are advice to the planner about a function call. Here is what that advice
is worth to a function the planner has pasted away.

```console runnable
$ psql -c "create function fn_check(n int) returns boolean language sql immutable as 'select n > 500'"
CREATE FUNCTION
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where c < 10 and fn_check(a)"
                  QUERY PLAN                  
----------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on fn_t1
         Recheck Cond: (c < 10)
         Filter: (a > 500)
         ->  Bitmap Index Scan on fn_t1_c_idx
               Index Cond: (c < 10)
(6 rows)
```

```console runnable
$ psql -c "alter function fn_check(int) cost 100000"
ALTER FUNCTION
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where c < 10 and fn_check(a)"
                  QUERY PLAN                  
----------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on fn_t1
         Recheck Cond: (c < 10)
         Filter: (a > 500)
         ->  Bitmap Index Scan on fn_t1_c_idx
               Index Cond: (c < 10)
(6 rows)
```

A cost of a hundred thousand, which is a thousand times the default, and
the plan did not move, because there is no function call left in it to
cost. The attribute describes something that no longer exists in the query.

Now the same thing on a function the planner has to call.

```console runnable
$ psql -c "create function fn_check_pl(n int) returns boolean language plpgsql immutable as 'begin return n > 500; end'"
CREATE FUNCTION
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where c < 10 and fn_check_pl(a)"
                  QUERY PLAN                  
----------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on fn_t1
         Recheck Cond: (c < 10)
         Filter: fn_check_pl(a)
         ->  Bitmap Index Scan on fn_t1_c_idx
               Index Cond: (c < 10)
(6 rows)
```

```console runnable
$ psql -c "alter function fn_check_pl(int) cost 100000"
ALTER FUNCTION
```

```console runnable
$ psql -c "explain (costs off) select count(*) from fn_t1 where c < 10 and fn_check_pl(a)"
                 QUERY PLAN                  
---------------------------------------------
 Aggregate
   ->  Index Scan using fn_t1_c_idx on fn_t1
         Index Cond: (c < 10)
         Filter: fn_check_pl(a)
(4 rows)
```

The plan changed shape. With the function cheap, a bitmap heap scan was
worth it; with the function expensive, an ordinary index scan won, because
the planner expects to pay for the function once per row that reaches the
filter and arranges to have fewer rows reach it. The numbers are clearer
with costs printed.

```console runnable
$ psql -c "explain select count(*) from fn_t1 where fn_check_pl(a)" | grep -E "Seq Scan|Filter"
   ->  Seq Scan on fn_t1  (cost=0.00..25001935.00 rows=33333 width=0)
         Filter: fn_check_pl(a)
```

```console runnable
$ psql -c "alter function fn_check_pl(int) cost 1"
ALTER FUNCTION
```

```console runnable
$ psql -c "explain select count(*) from fn_t1 where fn_check_pl(a)" | grep -E "Seq Scan|Filter"
   ->  Seq Scan on fn_t1  (cost=0.00..2185.00 rows=33333 width=0)
         Filter: fn_check_pl(a)
```

The same scan over the same table, twenty five million against two
thousand, because a cost of a hundred thousand is charged a hundred
thousand times. That number is why the module on [[query-tuning]] cares
about the cost of a function that cannot be inlined.

The row estimate works the same way.

```console runnable
$ psql -c "explain select * from fn_low(20)"
                           QUERY PLAN                           
----------------------------------------------------------------
 Function Scan on fn_low  (cost=0.25..10.25 rows=1000 width=36)
(1 row)
```

```console runnable
$ psql -c "alter function fn_low(int) rows 3"
ALTER FUNCTION
```

```console runnable
$ psql -c "explain select * from fn_low(20)"
                         QUERY PLAN                         
------------------------------------------------------------
 Function Scan on fn_low  (cost=0.25..0.28 rows=3 width=36)
(1 row)
```

A thousand rows is the default estimate for every set returning function in
the system, and it is wrong for almost all of them. Three is what this one
returns. The plan's cost fell with it, and in a query that joins the
function to something else, that estimate is what decides the join order.

```console runnable
$ psql -tA -F '|' -c "select proname, procost, prorows, provolatile from pg_proc where proname in ('fn_low', 'fn_ids') order by 1"
fn_ids|100|1000|s
fn_low|100|3|v
```

Note that the volatile function kept its own row setting while the stable
one still has the default, and that the cost of both is still the default
hundred.

## Set returning functions in a query

A set returning SQL function can be inlined too, but the condition is
different: the function must not be volatile, because a volatile function
in a `FROM` clause has to be called once and once only.

```console runnable
$ psql -c "explain (costs off) select * from fn_low(20)"
       QUERY PLAN        
-------------------------
 Function Scan on fn_low
(1 row)
```

```console runnable
$ psql -c "explain (costs off) select * from fn_ids(20)"
         QUERY PLAN         
----------------------------
 Sort
   Sort Key: fn_t2.id
   ->  Seq Scan on fn_t2
         Filter: (qty < 20)
(4 rows)
```

The volatile one is a function scan, which is the planner's way of saying
that it will call the function and read whatever comes back. The stable one
is not in the plan at all; its body became part of the query, sort and
filter and scan.

The same difference in a join.

```console runnable
$ psql -c "explain (costs off) select t.id, l.qty from fn_t2 t join fn_low(20) l on l.name = t.name"
              QUERY PLAN               
---------------------------------------
 Hash Join
   Hash Cond: (t.name = l.name)
   ->  Seq Scan on fn_t2 t
   ->  Hash
         ->  Function Scan on fn_low l
(5 rows)
```

A hash join against a function scan. The planner knows nothing about what
the function will produce, so it uses the row estimate we set and hopes.

Marking the same function stable is enough to change that.

```console runnable
$ psql -c "alter function fn_low(int) stable"
ALTER FUNCTION
```

```console runnable
$ psql -c "explain (costs off) select * from fn_low(20)"
         QUERY PLAN         
----------------------------
 Sort
   Sort Key: fn_t2.qty
   ->  Seq Scan on fn_t2
         Filter: (qty < 20)
(4 rows)
```

The function is gone and its body is in the plan, where the planner can see
the filter and reorder around it.

## The same job in MySQL

MySQL has stored functions, and they are a different thing. The first
difference arrives before the function does.

```console runnable
$ mysql learner -e "create function fn_double(n int) returns int return n * 2"; echo "exit $?"
ERROR 1418 (HY000) at line 1: This function has none of DETERMINISTIC, NO SQL, or READS SQL DATA in its declaration and binary logging is enabled (you *might* want to use the less safe log_bin_trust_function_creators variable)
exit 1
```

Binary logging is on, and a function that is not declared deterministic or
declared not to read data cannot be created, because the server cannot know
whether replaying the statements that call it would produce the same rows.

```console runnable
$ mysql learner -NB -e "select @@log_bin, @@log_bin_trust_function_creators"
1	0
```

The variable the message mentions is off, which is the safe setting.
Declaring the function is the other way out.

```console runnable
$ mysql learner -e "create function fn_double(n int) returns int deterministic return n * 2"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "select fn_double(21)"
+---------------+
| fn_double(21) |
+---------------+
|            42 |
+---------------+
```

The definition comes back with more than was written.

```console runnable
$ mysql learner -e "show create function fn_double\G"
*************************** 1. row ***************************
            Function: fn_double
            sql_mode: ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
     Create Function: CREATE DEFINER=`learner`@`localhost` FUNCTION `fn_double`(n int) RETURNS int
    DETERMINISTIC
return n * 2
character_set_client: latin1
collation_connection: latin1_swedish_ci
  Database Collation: utf8mb4_0900_ai_ci
```

A definer, a deterministic clause, the character set of the client that
created it and the collation of its connection, all stored with the
function, because a function's behaviour in MySQL depends on them. The
catalogue view says the same thing in columns.

```console runnable
$ mysql learner -e "select routine_name, routine_type, data_type, routine_body, is_deterministic, sql_data_access, security_type from information_schema.routines where routine_schema = 'learner'\G"
*************************** 1. row ***************************
    ROUTINE_NAME: fn_double
    ROUTINE_TYPE: FUNCTION
       DATA_TYPE: int
    ROUTINE_BODY: SQL
IS_DETERMINISTIC: YES
 SQL_DATA_ACCESS: CONTAINS SQL
   SECURITY_TYPE: DEFINER
```

Two functions, each a `SQL` body, each deterministic, each declared to
contain SQL rather than to read it, and each running as its definer.

Now the plan.

```console runnable
$ mysql learner -e "explain select count(*) from fn_t2 where fn_double(qty) = 20\G"
*************************** 1. row ***************************
           id: 1
  select_type: SIMPLE
        table: fn_t2
   partitions: NULL
         type: ALL
possible_keys: NULL
          key: NULL
      key_len: NULL
          ref: NULL
         rows: 5
     filtered: 100.00
        Extra: Using where
```

A full scan, with the function in the where clause and no index, and that
is the only plan available: MySQL does not inline a stored function into
the query that calls it, so the function is called once per row and nothing
about it can be matched against an index. The nearest thing MySQL has to
the trick this lesson is about is a functional index, which indexes an
expression. It will not take a stored function.

```console runnable
$ mysql learner -e "create index fn_t2_dbl on fn_t2 ((fn_double(qty)))"; echo "exit $?"
ERROR 3758 (HY000) at line 1: Expression of functional index 'fn_t2_dbl' contains a disallowed function.
exit 1
```

An expression of built in functions is fine.

```console runnable
$ mysql learner -e "create index fn_t2_dbl on fn_t2 ((qty * 2))"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "explain select count(*) from fn_t2 where qty * 2 = 20\G"
*************************** 1. row ***************************
           id: 1
  select_type: SIMPLE
        table: fn_t2
   partitions: NULL
         type: ref
possible_keys: fn_t2_dbl
          key: fn_t2_dbl
      key_len: 9
          ref: const
         rows: 1
     filtered: 100.00
        Extra: NULL
```

That is a reference lookup on the index, which is the plan the Postgres
inliner produced without an index on the expression at all. The difference
is that in MySQL the expression has to be written out in both places, and
in Postgres a function can stand for it.

## The same job in SQLite

SQLite has no statement for creating a function.

```console runnable
$ sqlite3 /home/learner/lab/fn.db "create function dbl(n) returns int as select n * 2"; echo "exit $?"
Error: in prepare, near "function": syntax error
  create function dbl(n) returns int as select n * 2
         ^--- error here
exit 1
```

Functions in SQLite come from the program that opened the database. The
library has an interface for registering one, every language binding
exposes it, and the command line shell registers a handful of its own. What
a database file holds is never a function, which is why the file is as
portable as it is. The ones that exist can be listed.

```console runnable
$ sqlite3 /home/learner/lab/fn.db "select count(*) from pragma_function_list"
211
```

```console runnable
$ sqlite3 /home/learner/lab/fn.db "select count(distinct name) from pragma_function_list"
182
```

Two hundred and eleven entries for a hundred and eighty two names, because
a function with two arities is two entries.

The nearest thing to a function in a SQLite file is a view, which is a
query with a name and no arguments.

```console runnable
$ sqlite3 -table /home/learner/lab/fn.db "create view low_stock as select name, qty from t2 where qty < 20 order by qty; select * from low_stock;"
+--------+-----+
|  name  | qty |
+--------+-----+
| nail   | 0   |
| washer | 5   |
| bolt   | 10  |
+--------+-----+
```

And the nearest thing to a function of a row is a generated column, which
is an expression stored with the table and evaluated on read.

```console runnable
$ sqlite3 -table /home/learner/lab/fn.db "alter table t2 add column dbl int generated always as (qty * 2); select name, qty, dbl from t2 order by id limit 3;"
+--------+-----+-----+
|  name  | qty | dbl |
+--------+-----+-----+
| bolt   | 10  | 20  |
| nut    | 25  | 50  |
| washer | 5   | 10  |
+--------+-----+-----+
```

Neither takes an argument, and that is the limit of what a SQLite file can
carry. A view is still planned into the query that reads it, exactly as an
inlined SQL function is.

```console runnable
$ sqlite3 /home/learner/lab/fn.db "explain query plan select * from low_stock"
QUERY PLAN
|--SCAN t2
`--USE TEMP B-TREE FOR ORDER BY
```

## What to remember

A SQL function is a query with a name, and in the ordinary case the planner
pastes its body into the calling query and plans the result as one
statement. That is called inlining, and it is why a SQL function can reach
an index that the same logic in PL/pgSQL never will.

An inlined function is not called, so it has no row in
`pg_stat_user_functions` and its cost attribute is advice about something
that no longer exists. A function the planner cannot inline gets called
once per row, and then its cost is the most important thing about it.

Four things stop a scalar SQL function from being inlined: being security
definer, having a `SET` clause, having more than one statement in its body,
and being strict with a body that is not itself null for a null input. A
set returning function in a `FROM` clause is inlined only if it is not
volatile.

A body written as a string is stored as characters and resolved on every
call, so it follows the caller's search path and breaks when a column it
names is renamed. A body written between `BEGIN ATOMIC` and `END` is stored
as a parsed tree, is pinned to the objects it was written against, prints
itself back with today's names, and makes those objects undroppable while
it exists.

The check that refuses a bad body at creation is a setting, not a rule.
Turning it off lets a string body through and moves the error to the first
call, where the context line says the failure happened during inlining.
Nothing lets a bad standard body through, because the parse is the storage.

MySQL stored functions are never inlined, cannot appear in a functional
index, and cannot be created at all under binary logging without a
determinism declaration. SQLite has no CREATE FUNCTION: its functions come
from the program that opened the file, and the nearest things a file can
hold are a view and a generated column.

```quiz
id: sf-q1
question: A function written in plain SQL whose body is one SELECT is used in a WHERE clause against a column. What does the plan show?
options:
  - text: The body, with the argument replaced by the column, and no mention of the function at all
    correct: true
    explain: The planner pastes the body of a simple SQL function into the calling query before planning it, which is called inlining. The filter in the plan is the expression from the body with the column substituted for the parameter, and because the planner can now see an ordinary expression it can also see that an index covers it. Nothing in the plan names the function, and nothing calls it.
  - text: A function scan feeding the filter, since every function call is a node in the plan
    why: A function scan is what a set returning function in a FROM clause produces when it is not inlined. A scalar function in a WHERE clause is either an expression in the filter or a call in the filter, never a scan of its own.
  - text: The function name in the filter, like any other function
    why: That is what a PL/pgSQL function of the same body produces. The language is what decides, and plain SQL is the one the planner can paste.
  - text: The function name in the filter, and a note saying it was inlined
    why: There is no such note, because after inlining there is nothing left to annotate. The only evidence is that the body is in the plan and the name is not.
```

```quiz
id: sf-q2
question: Two functions are created with the same body, one written as a quoted string and one between BEGIN ATOMIC and END. What does the catalogue hold for each?
options:
  - text: Characters for the first and a parsed tree for the second, in two different columns, and the second has a source string of length zero rather than a null
    correct: true
    explain: A string body is stored in prosrc exactly as it was typed. A standard body is parsed at creation and the tree is stored in prosqlbody, while prosrc is left as an empty string, so a query looking for a function with no source has to compare the length rather than test for null. Reading a standard body back prints the tree turned into SQL again, which is why it comes back with parentheses the author never typed.
  - text: Characters for both, with a flag saying which syntax was used
    why: There is no such flag. The two forms live in two separate columns, and which column is filled is the difference.
  - text: A parsed tree for both, since the server has to parse a body to check it
    why: The server does parse a string body to check it, under the setting that can be turned off, but it does not keep the tree. What it keeps is the text.
  - text: Characters for the first and both for the second
    why: The standard body form keeps no copy of the original text at all. The text is gone the moment the function is created.
```

```quiz
id: sf-q3
question: A function reading a table named without a schema is created in both body forms. The caller then puts another schema holding a table of that name first on its search path. What do the two functions return?
options:
  - text: The parsed body returns the original table's answer and the string body returns the other table's, because one resolved the name at creation and the other resolves it on every call
    correct: true
    explain: A parsed body holds object identifiers, so it is pinned to the table it was written against and no search path can move it. A string body holds characters, which are resolved against whatever search path the calling session has, so its answer is a property of the session rather than of the function. That is the reason the standard body form exists, and the reason a string bodied function that matters for security has to set its own search path.
  - text: Both return the original table's answer, because a function remembers the schema it was created in
    why: A function remembers its own schema, not the schemas of the objects it names. Only a parsed body remembers those.
  - text: Both return the other table's answer, because the search path applies to everything the session runs
    why: It applies to everything the session parses. A parsed body was parsed before this session existed.
  - text: The parsed body fails, because the table it was pinned to is no longer first on the path
    why: Being first on the path has nothing to do with it. The pinned reference does not consult the path at all.
```

```quiz
id: sf-q4
question: A standard bodied function reads a column called qty. Somebody renames that column to quantity. What happens?
options:
  - text: The function keeps working, and reading its definition back now shows the new name
    correct: true
    explain: The tree stores the column by number, not by name, so a rename changes nothing about what the function reads. Printing the body looks the name up as it is today, which is why the definition appears to have edited itself. The string bodied twin breaks instead, with an error saying the old column does not exist, because the string was never a reference to anything.
  - text: The rename is refused, because a function depends on the column
    why: The dependency recorded is on the table, not on the column, and it blocks dropping the table rather than renaming anything in it.
  - text: The function keeps working but its definition still shows the old name
    why: The definition shown is generated from the tree every time it is asked for. There is no stored text to show.
  - text: The function breaks on its next call, like any other reference to a renamed column
    why: That is what happens to the string bodied form. The parsed form has no name to break.
```

```quiz
id: sf-q5
question: The setting that checks a function body at creation is turned off and a SQL function with a mistake in its body is created as a string. When does the error arrive, and what does it say about the mechanism?
options:
  - text: At the first call, with a context line saying the failure happened during inlining
    correct: true
    explain: With the check off, the body is stored without being analysed, so creation succeeds. The first call fails, and the message is worth reading twice because it quotes the body back and then says the failure happened during inlining. The body was not run and then found wanting; it was being pasted into the calling query and the paste failed. Turning the check off is the usual way to restore a dump whose functions mention objects the dump has not created yet.
  - text: At the first call, with a message saying the function could not be compiled
    why: Nothing was compiled. SQL functions are not compiled, and the message is about the column the body names.
  - text: Still at creation, because the setting only applies to procedural languages
    why: The setting applies to any language with a body the server can check, and the string bodied SQL function goes through with it off.
  - text: Never, because the body is only parsed if the function is called from a query rather than from a top level SELECT
    why: A top level SELECT calling the function is a query like any other, and that is exactly where the error appeared.
```

```quiz
id: sf-q6
question: A SQL function marked IMMUTABLE and STRICT has a body of COALESCE applied to its argument. Why does the planner refuse to inline it?
options:
  - text: Because a strict function returns null for a null input without running its body, and the body here would return something other than null, so the two are not the same function
    correct: true
    explain: Inlining is only correct if the pasted expression behaves exactly as the call did. A strict declaration promises null out for null in, and COALESCE promises the opposite, so the expression and the function disagree on one input. The planner declines, the function is called once per row, and a twin with the same body and no strict declaration is inlined and reaches the index. Strict on its own does not block inlining, only strict with a body that is not itself null for a null input.
  - text: Because a strict function can never be inlined
    why: Strict functions are inlined all the time. The arithmetic examples in this lesson are null for a null input already, so the declaration costs nothing.
  - text: Because COALESCE is a construct the inliner cannot handle
    why: The lesson shows the same COALESCE body inlined, printed in the plan with the column substituted. It is the pairing with strict that is the problem.
  - text: Because an immutable function with a null handling clause has to be evaluated once per row to be cached
    why: There is no caching of that kind, and immutability is not what decides here.
```

```quiz
id: sf-q7
question: A SQL function that the planner inlines is given a cost of a hundred thousand with ALTER FUNCTION. What changes in the plans that use it?
options:
  - text: Nothing, because there is no function call left in the plan to charge the cost against
    correct: true
    explain: A cost attribute is advice about evaluating a function call. After inlining, the query holds an expression and not a call, so the attribute describes something that no longer exists and the plan does not move. The same cost on a PL/pgSQL function of the same body changes the plan shape immediately, because that function really is called once per row, and a scan whose total cost was two thousand becomes one whose total cost is twenty five million.
  - text: The plan switches to a sequential scan to avoid evaluating the function per row
    why: Avoiding a per row evaluation is what inlining already did. There is nothing to avoid.
  - text: The planner stops inlining, because a cost that high implies the function is expensive to paste
    why: Pasting is a planning step with no runtime cost, and the cost attribute has no influence on whether it happens.
  - text: Queries calling the function become parallel unsafe
    why: Parallel safety is a separate marking, and it is unsafe by default for every function here regardless of cost.
```

```quiz
id: sf-q8
question: A query applies a SQL function and a PL/pgSQL function of identical bodies to every row of a hundred thousand row table, with function tracking on. What does pg_stat_user_functions show?
options:
  - text: One row, for the PL/pgSQL function, with a hundred thousand calls, and no row at all for the SQL one
    correct: true
    explain: The view counts calls, and an inlined function is never called, so it never gets a row. That makes the view useless for finding the cost of a SQL function and perfectly good for finding the cost of everything else. The work the inlined function describes is still being done; it is charged to the query that absorbed it rather than to a function.
  - text: Two rows with a hundred thousand calls each, since both functions were applied to every row
    why: Only one of them was applied. The other was pasted into the query, and what the query evaluated was an expression.
  - text: Two rows, with zero calls recorded for the SQL function
    why: A row with zero calls would have to be created by something, and nothing creates a row for a function that is never entered.
  - text: One row, for the SQL function, because tracking only follows functions the planner knows about
    why: It is the other way round. The function the planner absorbed is the one that cannot be counted.
```

```quiz
id: sf-q9
question: What do MySQL and SQLite offer in place of an inlinable SQL function?
options:
  - text: MySQL has stored functions that are always called per row and cannot appear in a functional index, and SQLite has no statement for creating a function at all
    correct: true
    explain: A MySQL stored function is a procedural object even when its body is one expression, so the server calls it once per row and no index can match it. Writing the expression out by hand in a functional index works and gives the lookup Postgres reached through the function. SQLite has no CREATE FUNCTION in any form, since its functions are registered by the program that opened the database, so the nearest things a file can carry are a view and a generated column, neither of which takes an argument.
  - text: MySQL inlines a function whose body is a single RETURN, and SQLite allows a function whose body is a single SELECT
    why: MySQL does neither, as the full table scan in the lesson shows, and SQLite rejects the statement as a syntax error.
  - text: Both have an inlining optimiser, but only for deterministic functions
    why: Determinism in MySQL is a declaration about replication safety, not an invitation to the planner, and SQLite has no function to optimise.
  - text: MySQL refuses to create a function under binary logging, and SQLite requires an extension
    why: MySQL refuses only a function with no determinism declaration, and the extension interface in SQLite is for the program rather than for SQL.
```

```task
id: p-sf-bodies
title: "Two body forms and what they store"
folder: /home/learner/lab/sf-bodies
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sf-bodies
  rm -f /home/learner/lab/sf-bodies/bodies.txt /home/learner/lab/sf-bodies/depend.txt /home/learner/lab/sf-bodies/path.txt /home/learner/lab/sf-bodies/refuse.txt
goal: |
  Build a table `b_t2` of three rows and the same summing function
  twice, once with a string body and once with a standard body, then read
  what the server stored for each. Write four files.

  1. `bodies.txt` -- the definition of each function as the psql command
     that shows a function prints it, then one line per function giving
     the length of the stored source text, whether the parsed body is
     null, the volatility and the cost, and whether anything is stored
     for the string one.
  2. `depend.txt` -- the number of dependencies each function has on the
     table, the refusal a plain `drop table` meets with its exit status,
     the parsed body after the column is renamed with the value it still
     returns and its status, and what the string body says then with its
     status.
  3. `path.txt` -- what both functions return by default, and what they
     return once a schema holding another `b_t2` is put first on the
     search path.
  4. `refuse.txt` -- five readings with their exit statuses: a string
     body naming a column that does not exist, the same creation with
     body checking turned off, the call that then fails, a standard body
     with the same mistake, and a language that is not installed.
hints:
  - 'A standard body is written with begin atomic and the keyword end, and a string body is one quoted string after the word as.'
  - 'The length of the stored text and whether the parsed body is null are prosrc and prosqlbody in pg_proc.'
  - 'A dependency on the table is a pg_depend row whose refclassid is the class catalogue and whose refobjid is the table.'
  - 'Rename the column with alter table and rename it back afterwards, so the search path readings get the table they expect.'
solution: |
  cd /home/learner/lab/sf-bodies
  rm -f bodies.txt depend.txt path.txt refuse.txt
  psql -q -c "drop schema if exists b_s1 cascade" -c "drop table if exists b_t2 cascade" 2>/dev/null
  psql -q -c "drop function if exists b_sum_str()" -c "drop function if exists b_bad()" 2>/dev/null
  psql -q -c "create table b_t2 (id int primary key, name text, qty int)"
  psql -q -c "insert into b_t2 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5)"
  psql -q -c "create function b_sum_str() returns bigint language sql as 'select sum(qty) from b_t2'"
  psql -q -c "create function b_sum() returns bigint language sql begin atomic select sum(qty) from b_t2; end"
  psql -c "\sf b_sum_str" > bodies.txt 2>&1
  psql -c "\sf b_sum" >> bodies.txt 2>&1
  psql -tA -F '|' -c "select proname, length(prosrc) as src_len, prosqlbody is null as body_null, provolatile, procost from pg_proc where proname in ('b_sum', 'b_sum_str') order by 1" >> bodies.txt 2>&1
  psql -tAc "select pg_get_function_sqlbody('b_sum_str()'::regprocedure) is null as nothing_stored" >> bodies.txt 2>&1
  psql -tA -F '|' -c "select p.proname, count(d.objid) from pg_proc p left join pg_depend d on d.objid = p.oid and d.refclassid = 'pg_class'::regclass and d.refobjid = 'b_t2'::regclass where p.proname in ('b_sum', 'b_sum_str') group by 1 order by 1" > depend.txt 2>&1
  psql -c "drop table b_t2" >> depend.txt 2>&1; echo "exit $?" >> depend.txt
  psql -q -c "alter table b_t2 rename column qty to quantity"
  psql -tAc "select pg_get_function_sqlbody('b_sum()'::regprocedure)" >> depend.txt 2>&1
  psql -tAc "select b_sum()" >> depend.txt 2>&1; echo "exit $?" >> depend.txt
  psql -tAc "select b_sum_str()" >> depend.txt 2>&1; echo "exit $?" >> depend.txt
  psql -q -c "alter table b_t2 rename column quantity to qty"
  psql -q -c "create schema b_s1" -c "create table b_s1.b_t2 (id int, name text, qty int)" -c "insert into b_s1.b_t2 values (9, 'other', 999)"
  psql -tA -F '|' -c "select b_sum(), b_sum_str()" > path.txt 2>&1
  psql -tA -F '|' -c "set search_path = b_s1, public" -c "select b_sum(), b_sum_str()" >> path.txt 2>&1
  psql -c "create function b_bad() returns int language sql as 'select nosuchcol from b_t2'" > refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  psql -c "set check_function_bodies = off" -c "create function b_bad() returns int language sql as 'select nosuchcol from b_t2'" >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  psql -c "select b_bad()" >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  psql -c "set check_function_bodies = off" -c "create function b_bad2() returns int language sql begin atomic select nosuchcol from b_t2; end" >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  psql -c "create function b_py() returns int language plpython3u as 'return 1'" >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
checks:
  - name: "The two bodies and what the catalogue stored"
    run: cd /home/learner/lab/sf-bodies && test -s bodies.txt && cat bodies.txt
    expect: |
      CREATE OR REPLACE FUNCTION public.b_sum_str()
       RETURNS bigint
       LANGUAGE sql
      AS $function$select sum(qty) from b_t2$function$
      CREATE OR REPLACE FUNCTION public.b_sum()
       RETURNS bigint
       LANGUAGE sql
      BEGIN ATOMIC
       SELECT sum(b_t2.qty) AS sum
          FROM b_t2;
      END
      b_sum|0|f|v|100
      b_sum_str|25|t|v|100
      t
  - name: "The dependency and the rename"
    run: cd /home/learner/lab/sf-bodies && test -s depend.txt && cat depend.txt
    expect: |
      b_sum|1
      b_sum_str|0
      ERROR:  cannot drop table b_t2 because other objects depend on it
      DETAIL:  function b_sum() depends on table b_t2
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      exit 1
      BEGIN ATOMIC
       SELECT sum(b_t2.quantity) AS sum
          FROM b_t2;
      END
      40
      exit 0
      ERROR:  column "qty" does not exist
      LINE 1: select sum(qty) from b_t2
                         ^
      QUERY:  select sum(qty) from b_t2
      CONTEXT:  SQL function "b_sum_str" during inlining
      exit 1
  - name: "The search path of each body"
    run: cd /home/learner/lab/sf-bodies && test -s path.txt && cat path.txt
    expect: |
      40|40
      SET
      40|999
  - name: "Five refusals with their statuses"
    run: cd /home/learner/lab/sf-bodies && test -s refuse.txt && cat refuse.txt
    expect: |
      ERROR:  column "nosuchcol" does not exist
      LINE 1: ...ction b_bad() returns int language sql as 'select nosuchcol ...
                                                                   ^
      exit 1
      SET
      CREATE FUNCTION
      exit 0
      ERROR:  column "nosuchcol" does not exist
      LINE 1: select nosuchcol from b_t2
                     ^
      QUERY:  select nosuchcol from b_t2
      CONTEXT:  SQL function "b_bad" during inlining
      exit 1
      SET
      ERROR:  column "nosuchcol" does not exist
      LINE 1: ...d2() returns int language sql begin atomic select nosuchcol ...
                                                                   ^
      exit 1
      ERROR:  language "plpython3u" does not exist
      HINT:  Use CREATE EXTENSION to load the language into the database.
      exit 1
```

```task
id: p-sf-inline
title: "Proving that a SQL function is inlined"
folder: /home/learner/lab/sf-inline
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sf-inline
  rm -f /home/learner/lab/sf-inline/plan.txt /home/learner/lab/sf-inline/stat.txt /home/learner/lab/sf-inline/index.txt /home/learner/lab/sf-inline/block.txt
goal: |
  Build a table `i_t1` of a hundred thousand rows with an index on
  `c`, and the same halving function twice, once in plain SQL and once in
  PL/pgSQL. Then prove which of the two the planner can see through.
  Write four files.

  1. `plan.txt` -- the plan of a count whose filter calls the SQL
     function, the plan of the same count calling the PL/pgSQL one, and
     the verbose output line of a select list that calls the SQL one.
  2. `stat.txt` -- the number of rows `pg_stat_user_functions` holds for
     the two names before anything is called, the two counts the queries
     return with function tracking on, and the rows the view holds
     afterwards with their call counts.
  3. `index.txt` -- the plan of the same count once an expression index
     on the halved column exists, then the volatility of a function
     declared with no volatility at all and the plan of a count that
     calls it.
  4. `block.txt` -- the plans of four counts whose functions are all
     immutable and none of them inlined, one for each blocker, and the
     value the two-statement one still answers with.
hints:
  - 'An inlined function leaves its body in the filter and an opaque one leaves its own name there, so read the Filter line of each plan.'
  - 'Function statistics are off by default, so set track_functions to all in the same psql that runs the query.'
  - 'The four blockers are security definer, a set clause on the function, a body of two statements, and strict over a body that is not null for null.'
  - 'Capture the plans with psql -tA so that every line of the file starts in the first column.'
solution: |
  cd /home/learner/lab/sf-inline
  rm -f plan.txt stat.txt index.txt block.txt
  psql -q -c "drop table if exists i_t1 cascade" 2>/dev/null
  psql -q -c "drop function if exists i_half(int)" -c "drop function if exists i_half_pl(int)" -c "drop function if exists i_half_v(int)" 2>/dev/null
  psql -q -c "drop function if exists i_half_sd(int)" -c "drop function if exists i_half_cfg(int)" -c "drop function if exists i_half_two(int)" -c "drop function if exists i_cz(int)" 2>/dev/null
  psql -q -c "create table i_t1 (a int primary key, c int)"
  psql -q -c "insert into i_t1 select i, i % 1000 from generate_series(1, 100000) i"
  psql -q -c "create index i_t1_c_idx on i_t1 (c)"
  psql -q -c "vacuum analyze i_t1"
  psql -q -c "create function i_half(n int) returns int language sql immutable as 'select n / 2'"
  psql -q -c "create function i_half_pl(n int) returns int language plpgsql immutable as 'begin return n / 2; end'"
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_half(c) = 21" > plan.txt
  echo "---" >> plan.txt
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_half_pl(c) = 21" >> plan.txt
  echo "---" >> plan.txt
  psql -tA -c "explain (verbose, costs off) select i_half(c) from i_t1 where a = 1" >> plan.txt
  psql -tAc "select count(*) from pg_stat_user_functions where funcname in ('i_half', 'i_half_pl')" > stat.txt
  psql -q -c "set track_functions = 'all'" -tAc "select count(*) from i_t1 where i_half(c) = 21" >> stat.txt
  psql -q -c "set track_functions = 'all'" -tAc "select count(*) from i_t1 where i_half_pl(c) = 21" >> stat.txt
  psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where funcname in ('i_half', 'i_half_pl') order by funcname" >> stat.txt
  psql -q -c "create index i_t1_half_idx on i_t1 ((c / 2))"
  psql -q -c "analyze i_t1"
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_half(c) = 21" > index.txt
  echo "---" >> index.txt
  psql -q -c "create function i_half_v(n int) returns int language sql as 'select n / 2'"
  psql -tAc "select provolatile from pg_proc where proname = 'i_half_v'" >> index.txt
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_half_v(c) = 21" >> index.txt
  psql -q -c "create function i_half_sd(n int) returns int language sql immutable security definer as 'select n / 2'"
  psql -q -c "create function i_half_cfg(n int) returns int language sql immutable set search_path = pg_catalog as 'select n / 2'"
  psql -q -c "create function i_half_two(n int) returns int language sql immutable begin atomic select 0; select n / 2; end"
  psql -q -c "create function i_cz(n int) returns int language sql immutable strict as 'select coalesce(n, -1)'"
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_half_sd(c) = 21" > block.txt
  echo "---" >> block.txt
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_half_cfg(c) = 21" >> block.txt
  echo "---" >> block.txt
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_half_two(c) = 21" >> block.txt
  echo "---" >> block.txt
  psql -tA -c "explain (costs off) select count(*) from i_t1 where i_cz(c) = 5" >> block.txt
  echo "---" >> block.txt
  psql -tAc "select i_half_two(84)" >> block.txt
checks:
  - name: "The two plans and the inlined select list"
    run: cd /home/learner/lab/sf-inline && test -s plan.txt && cat plan.txt
    expect: |
      Aggregate
        ->  Seq Scan on i_t1
              Filter: ((c / 2) = 21)
      ---
      Aggregate
        ->  Seq Scan on i_t1
              Filter: (i_half_pl(c) = 21)
      ---
      Index Scan using i_t1_pkey on public.i_t1
        Output: (c / 2)
        Index Cond: (i_t1.a = 1)
  - name: "The function statistics of each language"
    run: cd /home/learner/lab/sf-inline && test -s stat.txt && cat stat.txt
    expect: |
      0
      200
      200
      i_half_pl|100000
  - name: "The expression index both functions reach"
    run: cd /home/learner/lab/sf-inline && test -s index.txt && cat index.txt
    expect: |
      Aggregate
        ->  Bitmap Heap Scan on i_t1
              Recheck Cond: ((c / 2) = 21)
              ->  Bitmap Index Scan on i_t1_half_idx
                    Index Cond: ((c / 2) = 21)
      ---
      v
      Aggregate
        ->  Bitmap Heap Scan on i_t1
              Recheck Cond: ((c / 2) = 21)
              ->  Bitmap Index Scan on i_t1_half_idx
                    Index Cond: ((c / 2) = 21)
  - name: "Four blockers and the value one still answers"
    run: cd /home/learner/lab/sf-inline && test -s block.txt && cat block.txt
    expect: |
      Aggregate
        ->  Seq Scan on i_t1
              Filter: (i_half_sd(c) = 21)
      ---
      Aggregate
        ->  Seq Scan on i_t1
              Filter: (i_half_cfg(c) = 21)
      ---
      Aggregate
        ->  Seq Scan on i_t1
              Filter: (i_half_two(c) = 21)
      ---
      Aggregate
        ->  Seq Scan on i_t1
              Filter: (i_cz(c) = 5)
      ---
      42
```

```task
id: p-sf-shapes
title: "Return shapes, attributes and the other engines"
folder: /home/learner/lab/sf-shapes
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sf-shapes
  rm -f /home/learner/lab/sf-shapes/shapes.txt /home/learner/lab/sf-shapes/attrs.txt /home/learner/lab/sf-shapes/mysql.txt /home/learner/lab/sf-shapes/sqlite.txt
goal: |
  Build a table `s_t2` of five rows in all three engines, write a
  function over it in every shape plain SQL offers, and ask the other two
  engines for the same job. Write four files.

  1. `shapes.txt` -- one line per function giving the return type, the
     argument modes and whether it returns a set, then what a void
     function reads as, the composite one as a value and expanded in a
     FROM clause, the two out parameters, the refusal a function
     returning `record` meets and the column definition list that
     satisfies it, the rows a table function and a set of integers
     return, and the refusal a body with too few columns meets with its
     status.
  2. `attrs.txt` -- the plan of a count filtered by an immutable function
     before and after its cost is raised to a hundred thousand, the scan
     line and filter of the PL/pgSQL twin at that cost and at a cost of
     one, the function scan of a set returning function before and after
     its row estimate is set to three, and the three catalogue rows.
  3. `mysql.txt` -- the refusal a function with no determinism
     declaration meets with its status and the two settings behind it,
     then the creation that works, the value it returns, its row in the
     routines view, the plan of a count filtered by it, the refusal an
     index on it meets, and the index on the plain expression with the
     plan it changes.
  4. `sqlite.txt` -- what a create function statement says with its
     status, the number of functions the build has and how many distinct
     names, a view and a generated column doing the same job, and the
     plan of a select from the view.
hints:
  - 'A composite return type is the table name itself, and out parameters make the return type record without a setof anywhere.'
  - 'Cost and row estimates are changed with alter function and read back as procost and prorows.'
  - 'MySQL needs the word deterministic because binary logging is on, and its functional index refuses a stored function by name.'
  - 'SQLite has no create function at all, so the shapes it offers are a view and a generated column.'
solution: |
  cd /home/learner/lab/sf-shapes
  rm -f shapes.txt attrs.txt mysql.txt sqlite.txt s.db
  psql -q -c "drop table if exists s_t1 cascade" -c "drop table if exists s_t2 cascade" 2>/dev/null
  psql -q -c "drop function if exists s_short()" -c "drop function if exists s_check(int)" -c "drop function if exists s_check_pl(int)" 2>/dev/null
  psql -q -c "drop function if exists s_rec()" 2>/dev/null
  psql -q -c "create table s_t2 (id int primary key, name text, qty int)"
  psql -q -c "insert into s_t2 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  psql -q -c "create function s_touch() returns void language sql begin atomic update s_t2 set qty = qty where id = 1; end"
  psql -q -c "create function s_one_row(i int) returns s_t2 language sql begin atomic select * from s_t2 where id = i; end"
  psql -q -c "create function s_split(in i int, out nm text, out q int) language sql begin atomic select name, qty from s_t2 where id = i; end"
  psql -q -c "create function s_rec() returns record language sql begin atomic select 1, 2; end"
  psql -q -c "create function s_low(lim int) returns table (name text, qty int) language sql begin atomic select name, qty from s_t2 where qty < lim order by qty; end"
  psql -q -c "create function s_ids(lim int) returns setof int language sql stable begin atomic select id from s_t2 where qty < lim order by id; end"
  psql -tA -F '|' -c "select proname, prorettype::regtype::text, proargmodes::text, proretset from pg_proc where proname in ('s_touch', 's_one_row', 's_split', 's_rec', 's_low', 's_ids') order by 1" > shapes.txt
  echo "---" >> shapes.txt
  psql -tAc "select pg_typeof(s_touch())::text" >> shapes.txt
  psql -tAc "select s_touch() is null" >> shapes.txt
  psql -tAc "select s_touch()" >> shapes.txt
  echo "---" >> shapes.txt
  psql -tAc "select s_one_row(2)" >> shapes.txt
  psql -tA -F '|' -c "select * from s_one_row(2)" >> shapes.txt
  echo "---" >> shapes.txt
  psql -tA -F '|' -c "select * from s_split(3)" >> shapes.txt
  echo "---" >> shapes.txt
  psql -tA -c "select * from s_rec()" >> shapes.txt 2>&1; echo "exit $?" >> shapes.txt
  psql -tA -F '|' -c "select * from s_rec() as r(a int, b int)" >> shapes.txt
  echo "---" >> shapes.txt
  psql -tA -F '|' -c "select * from s_low(20)" >> shapes.txt
  psql -tAc "select * from s_ids(20)" >> shapes.txt
  echo "---" >> shapes.txt
  psql -c "create function s_short() returns table (a int, b int) language sql begin atomic select 1; end" >> shapes.txt 2>&1; echo "exit $?" >> shapes.txt
  psql -q -c "create table s_t1 (a int primary key, c int)"
  psql -q -c "insert into s_t1 select i, i % 1000 from generate_series(1, 100000) i"
  psql -q -c "create index s_t1_c_idx on s_t1 (c)"
  psql -q -c "vacuum analyze s_t1"
  psql -q -c "create function s_check(n int) returns boolean language sql immutable as 'select n > 500'"
  psql -tA -c "explain (costs off) select count(*) from s_t1 where c < 10 and s_check(a)" > attrs.txt
  psql -q -c "alter function s_check(int) cost 100000"
  echo "---" >> attrs.txt
  psql -tA -c "explain (costs off) select count(*) from s_t1 where c < 10 and s_check(a)" >> attrs.txt
  echo "---" >> attrs.txt
  psql -q -c "create function s_check_pl(n int) returns boolean language plpgsql immutable as 'begin return n > 500; end'"
  psql -q -c "alter function s_check_pl(int) cost 100000"
  psql -tA -c "explain select count(*) from s_t1 where s_check_pl(a)" | grep -E "Seq Scan|Filter" >> attrs.txt
  echo "---" >> attrs.txt
  psql -q -c "alter function s_check_pl(int) cost 1"
  psql -tA -c "explain select count(*) from s_t1 where s_check_pl(a)" | grep -E "Seq Scan|Filter" >> attrs.txt
  echo "---" >> attrs.txt
  psql -tA -c "explain select * from s_low(20)" >> attrs.txt
  psql -q -c "alter function s_low(int) rows 3"
  psql -tA -c "explain select * from s_low(20)" >> attrs.txt
  echo "---" >> attrs.txt
  psql -tA -F '|' -c "select proname, procost, prorows, provolatile from pg_proc where proname in ('s_check', 's_check_pl', 's_low') order by 1" >> attrs.txt
  mysql learner -e "drop function if exists s_dbl" 2>/dev/null
  mysql learner -e "drop table if exists s_t2" 2>/dev/null
  mysql learner -e "create table s_t2 (id int primary key, name varchar(20), qty int)"
  mysql learner -e "insert into s_t2 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  mysql learner -e "create function s_dbl(n int) returns int return n * 2" > mysql.txt 2>&1; echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select @@log_bin, @@log_bin_trust_function_creators" >> mysql.txt
  echo "---" >> mysql.txt
  mysql learner -e "create function s_dbl(n int) returns int deterministic return n * 2" >> mysql.txt 2>&1; echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select s_dbl(21)" >> mysql.txt
  mysql learner -NB -e "select routine_name, routine_type, data_type, routine_body, is_deterministic, sql_data_access, security_type from information_schema.routines where routine_schema = 'learner' and routine_name = 's_dbl'" >> mysql.txt
  echo "---" >> mysql.txt
  mysql learner -NB -e "explain select count(*) from s_t2 where s_dbl(qty) = 20" >> mysql.txt
  echo "---" >> mysql.txt
  mysql learner -e "create index s_t2_dbl on s_t2 ((s_dbl(qty)))" >> mysql.txt 2>&1; echo "exit $?" >> mysql.txt
  mysql learner -e "create index s_t2_dbl on s_t2 ((qty * 2))" >> mysql.txt 2>&1; echo "exit $?" >> mysql.txt
  mysql learner -NB -e "explain select count(*) from s_t2 where qty * 2 = 20" >> mysql.txt
  sqlite3 s.db "create table t2 (id integer primary key, name text, qty int)"
  sqlite3 s.db "insert into t2 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  sqlite3 s.db "create function dbl(n) returns int as select n * 2" > sqlite.txt 2>&1; echo "exit $?" >> sqlite.txt
  echo "---" >> sqlite.txt
  sqlite3 s.db "select count(*) from pragma_function_list" >> sqlite.txt
  sqlite3 s.db "select count(distinct name) from pragma_function_list" >> sqlite.txt
  echo "---" >> sqlite.txt
  sqlite3 -table s.db "create view low_stock as select name, qty from t2 where qty < 20 order by qty; select * from low_stock;" >> sqlite.txt
  sqlite3 -table s.db "alter table t2 add column dbl int generated always as (qty * 2); select name, qty, dbl from t2 order by id limit 3;" >> sqlite.txt
  echo "---" >> sqlite.txt
  sqlite3 s.db "explain query plan select * from low_stock" >> sqlite.txt
checks:
  - name: "Every return shape plain SQL offers"
    run: cd /home/learner/lab/sf-shapes && test -s shapes.txt && cat shapes.txt
    expect: |
      s_ids|integer||t
      s_low|record|{i,t,t}|t
      s_one_row|s_t2||f
      s_rec|record||f
      s_split|record|{i,o,o}|f
      s_touch|void||f
      ---
      void
      t

      ---
      (2,nut,25)
      2|nut|25
      ---
      washer|5
      ---
      ERROR:  a column definition list is required for functions returning "record"
      LINE 1: select * from s_rec()
                            ^
      exit 1
      1|2
      ---
      nail|0
      washer|5
      bolt|10
      1
      3
      5
      ---
      ERROR:  return type mismatch in function declared to return record
      DETAIL:  Final statement returns too few columns.
      CONTEXT:  SQL function "s_short"
      exit 1
  - name: "Cost and rows on a function"
    run: cd /home/learner/lab/sf-shapes && test -s attrs.txt && cat attrs.txt
    expect: |
      Aggregate
        ->  Bitmap Heap Scan on s_t1
              Recheck Cond: (c < 10)
              Filter: (a > 500)
              ->  Bitmap Index Scan on s_t1_c_idx
                    Index Cond: (c < 10)
      ---
      Aggregate
        ->  Bitmap Heap Scan on s_t1
              Recheck Cond: (c < 10)
              Filter: (a > 500)
              ->  Bitmap Index Scan on s_t1_c_idx
                    Index Cond: (c < 10)
      ---
        ->  Seq Scan on s_t1  (cost=0.00..25001443.00 rows=33333 width=0)
              Filter: s_check_pl(a)
      ---
        ->  Seq Scan on s_t1  (cost=0.00..1693.00 rows=33333 width=0)
              Filter: s_check_pl(a)
      ---
      Function Scan on s_low  (cost=0.25..10.25 rows=1000 width=36)
      Function Scan on s_low  (cost=0.25..0.28 rows=3 width=36)
      ---
      s_check|100000|0|i
      s_check_pl|1|0|i
      s_low|100|3|v
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/sf-shapes && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1418 (HY000) at line 1: This function has none of DETERMINISTIC, NO SQL, or READS SQL DATA in its declaration and binary logging is enabled (you *might* want to use the less safe log_bin_trust_function_creators variable)
      exit 1
      1	0
      ---
      exit 0
      42
      s_dbl	FUNCTION	int	SQL	YES	CONTAINS SQL	DEFINER
      ---
      1	SIMPLE	s_t2	NULL	ALL	NULL	NULL	NULL	NULL	5	100.00	Using where
      ---
      ERROR 3758 (HY000) at line 1: Expression of functional index 's_t2_dbl' contains a disallowed function.
      exit 1
      exit 0
      1	SIMPLE	s_t2	NULL	ref	s_t2_dbl	s_t2_dbl	9	const	1	100.00	NULL
  - name: "The same job in SQLite"
    run: cd /home/learner/lab/sf-shapes && test -s sqlite.txt && cat sqlite.txt
    expect: |
      Error: in prepare, near "function": syntax error
        create function dbl(n) returns int as select n * 2
               ^--- error here
      exit 1
      ---
      211
      182
      ---
      +--------+-----+
      |  name  | qty |
      +--------+-----+
      | nail   | 0   |
      | washer | 5   |
      | bolt   | 10  |
      +--------+-----+
      +--------+-----+-----+
      |  name  | qty | dbl |
      +--------+-----+-----+
      | bolt   | 10  | 20  |
      | nut    | 25  | 50  |
      | washer | 5   | 10  |
      +--------+-----+-----+
      ---
      QUERY PLAN
      |--SCAN t2
      `--USE TEMP B-TREE FOR ORDER BY
```
