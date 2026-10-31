---
id: plpgsql-basics
title: "PL/pgSQL basics"
summary: "PL/pgSQL is the language that exists because plain SQL cannot hold a variable, branch on a value or recover from an error. This lesson writes the smallest useful function in it, then spends most of its time on the three things that actually bite: what the server checks when the function is created, what happens when a variable and a column have the same name, and how to read the context lines under an error."
minutes: 50
objectives:
  - "Say where the language comes from, and why its settings are missing until it is used."
  - "Write a body as a quoted string and as a dollar quoted one, and say what each costs."
  - "Name what the validator checks at creation and what it leaves until the first call."
  - "Declare variables, read a row into them, and read the four ways that can go wrong."
  - "Raise and catch an error, read every field of it, and say what the handler undid."
  - "Read a context stack, and compare with MySQL handlers and SQLite trigger failures."
---

A function written in plain SQL is a query with a name, and the previous
lesson proved it from the plan: the planner pastes such a body into the
calling query and the function's own name disappears from it, which the
module on [[explain-and-the-planner]] has the general machinery for. The
moment you want a variable, a branch, a loop or a
way to recover from an error, plain SQL has nothing to offer, because none
of those things are queries. That is the gap PL/pgSQL fills, and it is
worth being precise about what the language is: a small procedural wrapper
whose only interesting operation is running a SQL statement and putting the
answer somewhere. Everything else in it exists to decide which statement to
run next.

The lab is the course database with a table of five rows, and the bodies of
every function in this lesson are kept in files under `~/lab/pl` so that
each one can be read before it is created. The files are ordinary text; the
first section explains why keeping them in files rather than typing them
at a prompt is the normal arrangement.

## The language the server already has

PL/pgSQL is not built into the server. It is an extension, and the catalogue
of languages is the place to start, because it says which languages this
database can run and how.

```console runnable
$ psql -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid::regprocedure::text, lanvalidator::regprocedure::text from pg_language order by 1"
c|f|-|fmgr_c_validator(oid)
internal|f|-|fmgr_internal_validator(oid)
plpgsql|t|plpgsql_call_handler()|plpgsql_validator(oid)
sql|t|-|fmgr_sql_validator(oid)
```

Four rows. The two interesting columns are the third and the fourth. A
language needs a call handler, which is the C function the server calls
when a function in that language is invoked, and `plpgsql` has one called
`plpgsql_call_handler`. The `c` and `internal` rows have no handler at all,
printed as a dash, because a function written in C is called directly and a
built-in function is already inside the server. The `sql` row has no handler
either, which is the same fact the previous lesson measured from the other
side when the planner pasted a SQL body into the calling query.

The second column says whether the language is trusted. A trusted language
is one the server is willing to let an ordinary role use, because the
language cannot reach outside the database. `plpgsql` and `sql` are trusted
and `c` and `internal` are not, which is why creating a C function needs a
superuser and creating a PL/pgSQL function does not.

Every language also has a validator, and that is the function this lesson
keeps coming back to, because the validator is what decides how much of a
body is checked before it is stored.

```console runnable
$ psql -tA -F '|' -c "select extname, extversion, extrelocatable from pg_extension"
plpgsql|1.0|f
```

One extension is installed in this database, and it is this language. The
version is 1.0 and it has been 1.0 for as long as the language has existed,
because the extension exists to own the language and nothing else. The last
column says it is not relocatable, which means its objects cannot be moved
to another schema.

```console runnable
$ psql -c "\dx plpgsql"
                          List of installed extensions
  Name   | Version | Default version |   Schema   |         Description          
---------+---------+-----------------+------------+------------------------------
 plpgsql | 1.0     | 1.0             | pg_catalog | PL/pgSQL procedural language
(1 row)
```

The same row from the client command that lists extensions, with the schema
and the description filled in. The schema is `pg_catalog`, so the language
and its handler are part of the system catalogue rather than something
sitting in `public` where a search path could hide it. The module on
[[extensions]] is where the general mechanism lives; this is the one
extension that is in every database because the template databases have it.

```console runnable
$ psql -tA -F '|' -c "select l.lanname, count(*) from pg_proc p join pg_language l on l.oid = p.prolang group by 1 order by 2 desc"
internal|3263
c|89
sql|61
```

How many functions each language currently has in this database. Three
thousand two hundred and sixty three internal ones, eighty nine written in
C, sixty one written in SQL, and no PL/pgSQL functions at all, which is why
the language does not appear in the tally. A fresh database ships with the
language installed and nothing written in it.

That absence has a consequence worth measuring before anything else,
because it will confuse you the first time it happens.

```console runnable
$ psql -tAc "select count(*) from pg_settings where name like 'plpgsql.%'"
0
```

No settings. The language has five settings of its own, and a query over
the settings view in a fresh session finds none of them.

```console runnable
$ psql -c "show plpgsql.check_asserts"; echo "exit $?"
ERROR:  unrecognized configuration parameter "plpgsql.check_asserts"
exit 1
```

Asking for one by name gives an error saying the parameter is not
recognised, and a status of one. The settings are not missing from the
server; they are missing from this session, because the library that
defines them has not been loaded yet. The library is loaded the first time
the session compiles or calls a PL/pgSQL function, and the settings appear
then. The last section of the Postgres half of this lesson comes back to
this with the settings in place, and with the one trap it creates.

## A body is a string

The command that creates a function takes the body as a string literal.
That is not a detail of PL/pgSQL, it is how `CREATE FUNCTION` is defined,
and it means the first thing to understand about a PL/pgSQL function is
that the server stores text and reparses it later.

```console runnable
$ psql -c "create function pl_q(n int) returns int language plpgsql as 'begin return n / 2; end'"
CREATE FUNCTION
```

A function whose whole body is between single quotes. It was accepted, and
it works.

```console runnable
$ psql -c "\sf pl_q"
CREATE OR REPLACE FUNCTION public.pl_q(n integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$begin return n / 2; end$function$
```

The command that prints a function back shows the body wrapped in dollar
quotes even though it was typed with single quotes, because the printer
always uses the form that needs no escaping. The body itself is one line of
text, exactly as typed.

```console runnable
$ psql -tAc "select pl_q(84)"
42
```

And it answers. Forty two from eighty four, which is the whole function.

The problem with a quoted body shows up the moment the body itself contains
a quote.

```console runnable
$ psql -c "create function pl_q2() returns text language plpgsql as 'begin return ''it''''s here''; end'"
CREATE FUNCTION
```

Every quote inside the body has to be doubled, so a string containing one
apostrophe is written with four quote characters in a row. This is legal
and it is what everybody did before 2003, and it is the reason dollar
quoting exists.

```console runnable
$ psql -tAc "select pl_q2()"
it's here
```

The value comes back with the apostrophe where it belongs.

```console runnable
$ psql -c "\sf pl_q2"
CREATE OR REPLACE FUNCTION public.pl_q2()
 RETURNS text
 LANGUAGE plpgsql
AS $function$begin return 'it''s here'; end$function$
```

And the printed definition shows the body with the quotes doubled once
rather than twice, because one level of doubling was the string literal and
the other was the body. Reading that back is how people discover they have
written the wrong number of quotes.

Dollar quoting removes the problem entirely. A dollar quoted string starts
and ends with two dollar signs, optionally with a tag between them, and
nothing inside needs escaping at all. Since the body is usually several
lines, the practical arrangement is to keep it in a file.

```console runnable
$ cat f1.sql
create function pl_half(n int) returns int language plpgsql as $$
declare
  half int;
begin
  half := n / 2;
  return half;
end;
$$;
```

The whole function as a file. The declare section names one variable with a
type, the body between `begin` and `end` assigns to it and returns it, and
the closing dollar quote and semicolon end the command. Everything inside
the dollar quotes is the body; the server will not look at the quotes again.

```console runnable
$ psql -f f1.sql
CREATE FUNCTION
```

Running the file creates the function.

```console runnable
$ psql -c "\sf pl_half"
CREATE OR REPLACE FUNCTION public.pl_half(n integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare
  half int;
begin
  half := n / 2;
  return half;
end;
$function$
```

Printed back, the body is exactly the text from the file, newlines and
indentation and all. This is the second half of the fact the previous
lesson measured: a plain SQL body written in the standard form is stored as
a parse tree and prints back normalised, while a PL/pgSQL body is stored as
text and prints back verbatim, because the server has nowhere else to put
it.

```console runnable
$ psql -tAc "select pl_half(84)"
42
```

It answers the same forty two.

```console runnable
$ psql -tA -F '|' -c "select proname, length(prosrc), prosqlbody is null, provolatile, procost from pg_proc where proname in ('pl_half', 'pl_q') order by 1"
pl_half|64|t|v|100
pl_q|23|t|v|100
```

The catalogue row for both functions. The length of the stored source text
is sixty four characters for the one from the file and twenty three for the
one typed as a string, which is simply the length of each body. The third
column says the parsed body is null for both, and that is the whole point:
there is no parsed body for a PL/pgSQL function, ever. The standard body
form that the previous lesson used is available only to plain SQL. Both
functions are volatile with a cost of a hundred, which are the defaults, and
the previous lesson showed what those two columns do to a plan.

## What the validator checks and what it does not

When a function is created, the server calls the validator for its
language. For PL/pgSQL the validator parses the body and reports what the
parser cannot make sense of. What it does not do is resolve any name the
body mentions. The difference decides which mistakes you find at creation
and which ones wait for a caller.

```console runnable
$ cat f15.sql
create function pl_broken() returns int language plpgsql as $$
begin
  retrun 1;
end;
$$;
```

A body with a misspelled keyword.

```console runnable
$ psql -f f15.sql; echo "exit $?"
psql:f15.sql:5: ERROR:  syntax error at or near "retrun"
LINE 3:   retrun 1;
          ^
exit 0
```

The creation fails with a syntax error naming the word, and the line inside
the body where it appeared. The message is prefixed with the file name and
the line within the file, which is the client adding context, and the
status of the whole run is zero, because the client keeps going after an
error by default and exits on the last statement rather than the worst one.
That zero is worth remembering if a deployment script runs a file of
function definitions and nobody reads the output.

```console runnable
$ psql -v ON_ERROR_STOP=1 -f f15.sql; echo "exit $?"
psql:f15.sql:5: ERROR:  syntax error at or near "retrun"
LINE 3:   retrun 1;
          ^
exit 3
```

The same file with the option that stops at the first error gives a status
of three, which is the status the client uses for a failure in a script.
Every migration runner should be passing this.

```console runnable
$ cat f14.sql
create function pl_missing() returns int language plpgsql as $$
begin
  return (select count(*) from nosuchtable);
end;
$$;
```

Now a body with perfect syntax that mentions a table which does not exist.

```console runnable
$ psql -f f14.sql
CREATE FUNCTION
```

Created without a word of complaint. The validator parsed it, found nothing
wrong with the shape of it, and stored the text. Nobody checked whether
`nosuchtable` is a table, because resolving that name is the job of the
statement, and the statement will not be prepared until the function runs.

```console runnable
$ psql -c "select pl_missing()"; echo "exit $?"
ERROR:  relation "nosuchtable" does not exist
LINE 1: (select count(*) from nosuchtable)
                              ^
QUERY:  (select count(*) from nosuchtable)
CONTEXT:  PL/pgSQL function pl_missing() line 3 at RETURN
exit 1
```

The first call is where it fails. Four lines: the error itself, the line of
the query it came from with a caret under the name, the query the function
was running, and the context line saying which function and which line of
which body. The context line is the mechanism this lesson spends its last
Postgres section on, and it is the reason a PL/pgSQL failure is usually
easy to find even though nothing was checked up front.

The syntax check can also be turned off, and it is a setting rather than a
rule.

```console runnable
$ psql -c "set check_function_bodies = off" -f f15.sql
SET
CREATE FUNCTION
```

With body checking off, the function with the misspelled keyword is
accepted.

```console runnable
$ psql -tAc "select count(*) from pg_proc where proname = 'pl_broken'"
1
```

It is really there, one row in the catalogue.

```console runnable
$ psql -c "select pl_broken()"; echo "exit $?"
ERROR:  syntax error at or near "retrun"
LINE 1: retrun 1
        ^
QUERY:  retrun 1
CONTEXT:  PL/pgSQL function pl_broken() line 3 at SQL statement
exit 1
```

And the syntax error now arrives at the first call, reported as a failure
of a statement inside the body rather than of the creation. The query line
shows the fragment the parser gave up on. Turning the check off is the
right thing to do when restoring a dump whose functions reference each
other, and the wrong thing to do at any other time.

```console runnable
$ psql -c "drop function pl_broken()"
DROP FUNCTION
```

Dropping it again.

Not everything waits for a caller, though. Some mistakes are caught when
the body is compiled rather than when a statement inside it is prepared.

```console runnable
$ cat f23.sql
create or replace function pl_short() returns void language plpgsql as $$
begin
  raise notice 'first % second %', 1;
end;
$$;
```

A raise with two placeholders and one value.

```console runnable
$ psql -f f23.sql; echo "exit $?"
psql:f23.sql:5: ERROR:  too few parameters specified for RAISE
CONTEXT:  compilation of PL/pgSQL function "pl_short" near line 3
exit 0
```

That is a compilation error, and the context line says so in as many words:
compilation of the function near line three. The creation was refused. The
line between the two cases is whether the mistake is in the procedural
language itself or in a SQL statement the language will hand to the server
later. Placeholders belong to the language, so they are checked; table
names belong to SQL, so they are not.

## Declaring variables

Everything between `declare` and `begin` is a variable. Each one has a
name, a type and optionally an initial value, and there are two forms worth
knowing beyond the obvious one.

```console runnable
$ cat f2.sql
create function pl_vars(i int) returns text language plpgsql as $$
declare
  base  int := 10;
  label constant text := 'qty';
  q     pl_t2.qty%type;
begin
  select qty into q from pl_t2 where id = i;
  return label || ' ' || q || ' over ' || base;
end;
$$;
```

Three variables. The first is an integer with a starting value of ten,
written with the assignment operator rather than an equals sign, which is
the one piece of syntax everybody gets wrong on the first try. The second
is a constant, which means the compiler refuses any assignment to it later.
The third uses the per cent type notation, which says that `q` has whatever
type the `qty` column of `pl_t2` has. That form is worth the typing,
because when somebody widens the column the function follows it without
being edited.

```console runnable
$ psql -f f2.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_vars(2)"
qty 25 over 10
```

Row two has twenty five, and the returned string is the constant, the
column value and the integer concatenated. Nothing surprising, except that
`q` was integer and the concatenation turned it into text without a cast,
because the concatenation operator in PL/pgSQL is the SQL one and SQL will
cast to text for it.

```console runnable
$ psql -tAc "select coalesce(pl_vars(9), 'the whole thing is null')"
the whole thing is null
```

And here is the thing that is surprising. There is no row nine, so nothing
was assigned to `q`, so `q` stayed null, so the whole concatenation came
back null, because concatenating anything with null gives null. The
function did not fail and nothing was logged. A plain select into a
variable that matches no row is not an error in PL/pgSQL, it is a null, and
the next section is about the keyword that changes that.

Variables also have scope, and a block can redeclare a name that already
exists. That is legal and almost always a mistake.

```console runnable
$ cat f16.sql
create function pl_shadow(q int) returns int language plpgsql as $$
declare
  q int := 5;
begin
  return q;
end;
$$;
```

A function whose parameter is called `q` and which then declares its own
variable called `q`.

```console runnable
$ psql -f f16.sql
CREATE FUNCTION
```

Accepted without a murmur.

```console runnable
$ psql -c "drop function pl_shadow(int)"
DROP FUNCTION
```

Dropped again, so that the same file can be run with one setting changed.

```console runnable
$ psql -c "set plpgsql.extra_warnings = 'shadowed_variables'" -f f16.sql > /dev/null
psql:f16.sql:7: WARNING:  variable "q" shadows a previously defined variable
LINE 3:   q int := 5;
          ^
```

With the shadowed variable check on, the same file produces a warning that
names the variable and the line, and the function is still created, because
this is a warning and not an error. The check is off by default, which
means nobody sees this unless they ask for it.

```console runnable
$ psql -tAc "select pl_shadow(7)"
5
```

The value proves which `q` won. The function was called with seven and
returned five, because the inner declaration shadows the parameter for the
whole of the body. The parameter is still there and still reachable by
writing the function name and the parameter position, but nothing in this
body does that.

## Getting a row into a variable

The statement that moves a query result into a variable is a select with an
`into` clause, and that clause has a modifier which is the single most
useful word in the language.

```console runnable
$ cat f3.sql
create function pl_one(lim int) returns int language plpgsql as $$
declare
  q int;
begin
  select qty into strict q from pl_t2 where qty < lim;
  return q;
end;
$$;
```

The same shape as before with the word `strict` added.

```console runnable
$ psql -f f3.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_one(1)"
0
```

A limit of one finds exactly one row, the nail with zero on hand, and the
function returns zero. So far it behaves like the plain form.

```console runnable
$ psql -c "select pl_one(0)"; echo "exit $?"
ERROR:  query returned no rows
CONTEXT:  PL/pgSQL function pl_one(integer) line 5 at SQL statement
exit 1
```

A limit of zero finds nothing, and this is the difference. Instead of a
null, the function raises an error saying the query returned no rows, with
a context line naming the function, its argument type, the line within the
body and the kind of statement that failed. The status is one. That error
is almost always what you want, because a function whose query found
nothing has usually been called with the wrong argument, and a null that
propagates quietly through three more statements is harder to diagnose than
a failure at the point of the mistake.

```console runnable
$ psql -c "select pl_one(20)"; echo "exit $?"
ERROR:  query returned more than one row
HINT:  Make sure the query returns a single row, or use LIMIT 1.
CONTEXT:  PL/pgSQL function pl_one(integer) line 5 at SQL statement
exit 1
```

A limit of twenty finds four rows, and `strict` refuses that too, with a
hint suggesting a limit clause. Both halves matter. Without `strict` the
first row of an unordered query is assigned, which is a bug waiting for the
day the planner picks a different scan.

```console runnable
$ psql -c "set plpgsql.print_strict_params = on" -c "select pl_one(0)"; echo "exit $?"
SET
ERROR:  query returned no rows
DETAIL:  parameters: lim = '0'
CONTEXT:  PL/pgSQL function pl_one(integer) line 5 at SQL statement
exit 1
```

And here is the setting that makes those errors usable. With strict
parameter printing on, the error gains a detail line listing the arguments
the function was called with, which is exactly the information missing from
the default message. It is off by default because the arguments may contain
data you do not want in a log, and it is worth turning on in development
and thinking carefully about in production.

The checks that `strict` performs are also available as separate warnings,
which is the right tool when a body already exists and you want to find out
what it has been getting away with.

```console runnable
$ cat f17.sql
create function pl_multi(lim int) returns text language plpgsql as $$
declare
  nm text;
begin
  select name into nm from pl_t2 where qty < lim;
  return nm;
end;
$$;
```

The same query without `strict`, assigning a name.

```console runnable
$ psql -f f17.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_multi(20)"
bolt
```

Four rows match, and the function returns the first one the scan produced.
No complaint.

```console runnable
$ psql -c "set plpgsql.extra_warnings = 'too_many_rows'" -c "select pl_multi(20)" > /dev/null
WARNING:  query returned more than one row
HINT:  Make sure the query returns a single row, or use LIMIT 1.
```

With the too many rows check as a warning, the same call reports it. This
block keeps only the message stream, because a function raising a message
and returning a value through the same client writes to two different
streams and the order they arrive in is not fixed.

```console runnable
$ psql -c "set plpgsql.extra_warnings = 'too_many_rows'" -tAc "select pl_multi(20)" 2>/dev/null
SET
bolt
```

The value still comes back, which is what makes it a warning rather than an
error.

```console runnable
$ psql -c "set plpgsql.extra_errors = 'too_many_rows'" -c "select pl_multi(20)"; echo "exit $?"
SET
ERROR:  query returned more than one row
HINT:  Make sure the query returns a single row, or use LIMIT 1.
CONTEXT:  PL/pgSQL function pl_multi(integer) line 5 at SQL statement
exit 1
```

The same check as an error refuses the call outright, with the context line
in place. Those two settings, as a warning and as an error, are the way to
audit a body you did not write.

The third check is subtler and worth its own block, because the mistake it
finds looks like nothing at all.

```console runnable
$ cat f21.sql
create or replace function pl_two(i int) returns text language plpgsql as $$
declare
  nm text;
begin
  select name, qty into nm from pl_t2 where id = i;
  return nm;
end;
$$;
```

A select of two columns into one variable.

```console runnable
$ psql -f f21.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_two(1)"
bolt
```

It works, and `nm` got the first of the two columns. The second one was
simply discarded.

```console runnable
$ psql -c "set plpgsql.extra_warnings = 'strict_multi_assignment'" -c "select pl_two(1)" > /dev/null
WARNING:  number of source and target fields in assignment does not match
DETAIL:  strict_multi_assignment check of extra_warnings is active.
HINT:  Make sure the query returns the exact list of columns.
```

With the multiple assignment check on, there is a warning saying the number
of source and target fields does not match, with a detail line naming the
check that produced it and a hint. The detail line is a nice touch, because
it tells you which setting to turn off if you disagree.

```console runnable
$ psql -c "set plpgsql.extra_errors = 'all'" -c "select pl_two(1)"; echo "exit $?"
SET
ERROR:  number of source and target fields in assignment does not match
DETAIL:  strict_multi_assignment check of extra_errors is active.
HINT:  Make sure the query returns the exact list of columns.
CONTEXT:  PL/pgSQL function pl_two(integer) line 5 at SQL statement
exit 1
```

And with every extra check as an error, the same call fails. The word
`all` is the only sensible value for these two settings in a new codebase,
and it is worth putting in the configuration file for the development
cluster, which the module on [[configuration]] covers.

## When a variable and a column have the same name

This is the trap. A PL/pgSQL body contains SQL statements, and a name in
one of those statements could be a column of the queried table or a
variable of the enclosing function. The language has to decide which, and
the default is to refuse.

```console runnable
$ cat f19.sql
create or replace function pl_conflict(qty int) returns bigint language plpgsql as $$
begin
  return (select sum(qty) from pl_t2);
end;
$$;
```

A function whose parameter is called `qty`, which is also the name of a
column in the table the body queries.

```console runnable
$ psql -f f19.sql
CREATE FUNCTION
```

Created without complaint, because the ambiguity is in a SQL statement and
SQL statements are not resolved until the function runs.

```console runnable
$ psql -c "select pl_conflict(10)"; echo "exit $?"
ERROR:  column reference "qty" is ambiguous
LINE 1: (select sum(qty) from pl_t2)
                    ^
DETAIL:  It could refer to either a PL/pgSQL variable or a table column.
QUERY:  (select sum(qty) from pl_t2)
CONTEXT:  PL/pgSQL function pl_conflict(integer) line 3 at RETURN
exit 1
```

The call fails, and the message is unusually clear about what happened. A
column reference is ambiguous, and the detail line says in as many words
that it could be either a variable or a column. The query line shows the
statement with a caret under the name. This is the error, and the fix is to
rename one of the two, which is why many codebases prefix every variable
with a letter.

The behaviour is a setting rather than a rule, though, and the two other
values are both dangerous in their own way.

```console runnable
$ psql -c "set plpgsql.variable_conflict = 'use_column'" -tAc "select pl_conflict(10)"
SET
80
```

With columns winning, the function sums the column and returns eighty.

```console runnable
$ psql -c "set plpgsql.variable_conflict = 'use_variable'" -tAc "select pl_conflict(10)"
SET
50
```

With variables winning, the same function sums the number ten five times
and returns fifty. Nothing anywhere says which one you got.

```console runnable
$ psql -tAc "select sum(qty) from pl_t2"
80
```

For the record, the real sum of the column is eighty. So the first reading
was right and the second was wrong, and both were silent. That is the
argument for leaving the setting at its default forever.

A function can also pin the behaviour for itself, which is the only safe
way to use the other two values.

```console runnable
$ cat f20.sql
create or replace function pl_pragma(qty int) returns bigint language plpgsql as $$
#variable_conflict use_column
begin
  return (select sum(qty) from pl_t2);
end;
$$;
```

A comment-shaped directive on the first line of the body. It is not a
comment, it is a compiler directive, and it applies to this body only.

```console runnable
$ psql -f f20.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_pragma(10)"
80
```

Eighty by default.

```console runnable
$ psql -c "set plpgsql.variable_conflict = 'use_variable'" -tAc "select pl_pragma(10)"
SET
80
```

And eighty with the session set the other way, because the directive in the
body wins over the session setting. If you inherit a codebase written for
one of these values, the directive is how you move it function by function.

## IF and CASE

The branching statements are the ordinary ones, with one spelling to
remember and one failure mode that surprises people.

```console runnable
$ cat f4.sql
create function pl_grade(i int) returns text language plpgsql as $$
declare
  q int;
begin
  select qty into q from pl_t2 where id = i;
  if q is null then
    return 'no such row';
  elsif q = 0 then
    return 'none';
  elsif q < 10 then
    return 'low';
  else
    return 'ok';
  end if;
end;
$$;
```

A chain of conditions. The keyword for the second and later branches is
`elsif`, spelled without the second `e`, which is the single most
frequently mistyped word in the language. Note the first branch: the body
uses a plain select into rather than a strict one, so a missing row leaves
`q` null, and the function turns that into a string of its own rather than
failing. That is the right design for this function and the wrong one for
most.

```console runnable
$ psql -f f4.sql
CREATE FUNCTION
```

```console runnable
$ psql -tA -F '|' -c "select pl_grade(5), pl_grade(1), pl_grade(3), pl_grade(9)"
none|ok|low|no such row
```

Four calls in one row. Id five has zero on hand so it is none, id one has
ten so it is ok, id three has five so it is low, and id nine does not exist
so the null branch answered. The order of the branches is the whole logic,
because the first true one wins and the rest are not evaluated.

The other statement is `case`, which compares one expression against a list
of values.

```console runnable
$ cat f5.sql
create function pl_case(q int) returns text language plpgsql as $$
begin
  case q
    when 0 then return 'none';
    when 10 then return 'ten';
  end case;
end;
$$;
```

Two branches and no `else`.

```console runnable
$ psql -f f5.sql
CREATE FUNCTION
```

```console runnable
$ psql -tA -F '|' -c "select pl_case(0), pl_case(10)"
none|ten
```

Zero and ten answer.

```console runnable
$ psql -c "select pl_case(7)"; echo "exit $?"
ERROR:  case not found
HINT:  CASE statement is missing ELSE part.
CONTEXT:  PL/pgSQL function pl_case(integer) line 3 at CASE
exit 1
```

And seven fails. The error is `case not found` with a hint saying the
statement is missing its else part. This is not how the SQL `CASE`
expression behaves, which quietly returns null when nothing matches, and
the difference catches everybody once. A `case` statement in PL/pgSQL with
no else branch is an assertion that one of the branches will match.

## RAISE

Nothing in plain SQL can send a message to the client without returning it
as a row. `raise` is how a PL/pgSQL body talks, and it is the same
statement whether the message is informational or fatal.

```console runnable
$ cat f6.sql
create function pl_say(i int) returns void language plpgsql as $$
declare
  nm text;
  q  int;
begin
  select name, qty into nm, q from pl_t2 where id = i;
  raise notice 'row % is % with % on hand', i, nm, q;
  raise warning 'only % left', q;
end;
$$;
```

Two raises at two levels. The format string uses a per cent sign for each
value, and the values follow the string in order.

```console runnable
$ psql -f f6.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select pl_say(1)" > /dev/null
NOTICE:  row 1 is bolt with 10 on hand
WARNING:  only 10 left
```

Both messages arrive, each prefixed with its level. This block keeps only
the message stream, for the reason given earlier.

```console runnable
$ psql -c "set client_min_messages = warning" -c "select pl_say(1)" > /dev/null
WARNING:  only 10 left
```

And with the client message threshold raised to warning, the notice is
gone and the warning remains. That setting is per session and the client
decides it, so a notice your function raises may never be seen by anybody.
Use notices for development and the log, never as a way of returning
information.

The levels above warning do something else entirely.

```console runnable
$ cat f7.sql
create function pl_refuse(q int) returns void language plpgsql as $$
begin
  if q < 0 then
    raise exception 'negative quantity %', q
      using detail = 'the caller passed ' || q,
            hint = 'pass a quantity of zero or more',
            errcode = 'check_violation';
  end if;
end;
$$;
```

A raise at exception level, with three optional clauses. The detail and
hint become the detail and hint lines of the error, and the error code
clause sets the five character code the error will carry, named here by its
condition name rather than its digits.

```console runnable
$ psql -f f7.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select pl_refuse(-3)"; echo "exit $?"
ERROR:  negative quantity -3
DETAIL:  the caller passed -3
HINT:  pass a quantity of zero or more
CONTEXT:  PL/pgSQL function pl_refuse(integer) line 4 at RAISE
exit 1
```

The refusal is four lines, which is the error, the detail, the hint and the
context. The status is one. Everything the function said about what went
wrong is in the message, and the context line says where. A function that
refuses like this is far easier to use than one that returns null.

```console runnable
$ psql -tAc "select pl_refuse(3) is null"
f
```

And with a legal argument the function falls off the end and returns, which
for a function returning void means null. Worth knowing because it reads
oddly: the test says the result is not null, and the answer is false,
because the result is null.

One piece of syntax trips everybody who formats a percentage.

```console runnable
$ cat f22.sql
create or replace function pl_pct(q int) returns void language plpgsql as $$
begin
  raise notice 'the value is % and the sign is %%', q;
end;
$$;
```

A format string containing a doubled per cent sign and only one value.

```console runnable
$ psql -f f22.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select pl_pct(7)" > /dev/null
NOTICE:  the value is 7 and the sign is %
```

The first per cent took the value and the doubled one produced a literal
per cent sign. Since the format string is scanned for single per cent
signs, any per cent you want in the output has to be doubled, which is the
same rule the C library has had since 1972.

## Catching an error

An error raised inside a block can be caught by that block, and this is the
part of the language that plain SQL has nothing like at all. The module on
[[transactions]] explains what a failed statement does to a transaction;
this section is about the one construct that lets a function carry on
afterwards.

```console runnable
$ cat f8.sql
create function pl_catch(i int) returns text language plpgsql as $$
declare
  q int;
begin
  begin
    insert into pl_t2 values (i, 'new', -1);
    return 'inserted';
  exception
    when check_violation then
      return 'caught ' || sqlstate || ' ' || sqlerrm;
  end;
end;
$$;
```

An inner block with an exception section. The insert violates the check
constraint on the table, and the handler names the condition it catches.
Two things are special here. The first is that the handler can read
`sqlstate` and `sqlerrm`, which are the code and the message of the error
being handled. The second is that the handler is attached to a block, so
the only way to catch an error around part of a function is to wrap that
part in its own `begin` and `end`.

```console runnable
$ psql -f f8.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_catch(6)"
caught 23514 new row for relation "pl_t2" violates check constraint "pl_t2_qty_check"
```

The handler ran. The code is 23514, which is the check violation code, and
the message is the one the constraint produced, naming the relation and the
constraint. The function returned a string instead of failing.

```console runnable
$ psql -tAc "select count(*) from pl_t2"
5
```

And the table still has five rows, which the next section but one explains.

A handler can also name a code rather than a condition name, which is what
you do for a code that has no name or whose name you cannot remember.

```console runnable
$ cat f24.sql
create or replace function pl_dup(i int) returns text language plpgsql as $$
begin
  begin
    insert into pl_t2 values (i, 'copy', 1);
    return 'inserted';
  exception
    when sqlstate '23505' then
      return 'the key is taken';
  end;
end;
$$;
```

The handler catches the unique violation by its digits.

```console runnable
$ psql -f f24.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_dup(1)"
the key is taken
```

Inserting a duplicate of row one hits the primary key and the handler
answers.

```console runnable
$ psql -tAc "select pl_dup(99)"
inserted
```

And an id nobody is using inserts.

```console runnable
$ psql -c "delete from pl_t2 where id = 99"
DELETE 1
```

Cleaning up the row that was really inserted, since it would change every
later count.

A handler does not have to swallow the error. It can do some work and then
hand the error on, which is the right thing to do when the function wants
to log something but not to change what the caller sees.

```console runnable
$ cat f18.sql
create function pl_reraise(q int) returns int language plpgsql as $$
begin
  begin
    return 100 / q;
  exception
    when division_by_zero then
      raise notice 'noticed it, passing it on';
      raise;
  end;
end;
$$;
```

A handler that raises a notice and then uses `raise` with nothing after it
at all.

```console runnable
$ psql -f f18.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select pl_reraise(0)"; echo "exit $?"
NOTICE:  noticed it, passing it on
ERROR:  division by zero
CONTEXT:  PL/pgSQL function pl_reraise(integer) line 4 at RETURN
exit 1
```

The notice arrives, then the original error, with its original message and
its original context line. A bare `raise` inside a handler re-raises the
error being handled, and it is legal nowhere else.

## What the handler can read

Inside a handler the special statement `get stacked diagnostics` copies
fields of the error being handled into variables. There are more fields
than anybody remembers, and the only way to see what they hold is to print
all of them at once.

```console runnable
$ cat f9.sql
create function pl_diag(i int) returns text language plpgsql as $$
declare
  st  text;
  msg text;
  det text;
  hnt text;
  ctx text;
  cns text;
  tbl text;
begin
  begin
    insert into pl_t2 values (i, 'new', -1);
    return 'inserted';
  exception
    when others then
      get stacked diagnostics
        st  = returned_sqlstate,
        msg = message_text,
        det = pg_exception_detail,
        hnt = pg_exception_hint,
        ctx = pg_exception_context,
        cns = constraint_name,
        tbl = table_name;
      return st || E'\n' || msg || E'\n' || coalesce(det, 'no detail') || E'\n'
        || coalesce(hnt, 'no hint') || E'\n' || cns || ' on ' || tbl || E'\n' || ctx;
  end;
end;
$$;
```

Seven fields. The returned state and the message text are the same two
things `sqlstate` and `sqlerrm` give, and the other five are only available
this way. Note the handler condition, which is `others` and catches
everything except the two query cancellation conditions.

```console runnable
$ psql -f f9.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_diag(7)"
23514
new row for relation "pl_t2" violates check constraint "pl_t2_qty_check"
Failing row contains (7, new, -1).

pl_t2_qty_check on pl_t2
SQL statement "insert into pl_t2 values (i, 'new', -1)"
PL/pgSQL function pl_diag(integer) line 12 at SQL statement
```

Six lines of answer, one per field, with the context taking two of them.
Reading down: the state is 23514, the message is the constraint failure,
the detail names the row that failed, and then there is a blank line,
because the hint came back as an empty string rather than as null, so the
coalesce that was supposed to print `no hint` did nothing. That is worth
knowing before you build anything on these fields. The constraint name and
the table name are filled in, which is what makes this mechanism useful for
turning a constraint failure into a message a user can act on. And the
context is two lines, the SQL statement the error came from and the
function and line that ran it, which is the same stack the error message
printed.

## What the handler undoes

This is the fact about exception handlers that costs people real data when
they do not know it. Entering a block that has an exception section creates
a savepoint, and catching an error rolls back to that savepoint. Everything
the block did is undone, not just the statement that failed.

```console runnable
$ cat f10.sql
create function pl_rollback(i int) returns text language plpgsql as $$
begin
  begin
    insert into pl_log values (i, 'before the failure');
    insert into pl_t2 values (i, 'new', -1);
  exception
    when check_violation then
      return 'handled';
  end;
  return 'no failure';
end;
$$;
```

Two inserts into two different tables. The first one succeeds. The second
one fails.

```console runnable
$ psql -f f10.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_rollback(8)"
handled
```

The handler ran.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from pl_log) as log_rows, (select count(*) from pl_t2) as t2_rows"
0|5
```

Both tables are as they were. The log row the function inserted before the
failure is gone, because it was inside the block that caught the error. If
you want a function to record that something failed, the recording has to
happen outside the failing block, or through a mechanism that is not part
of the transaction at all. The module on [[transactions]] has the savepoint
machinery this is built on, and the one on [[monitoring]] has the usual
way out, which is to write the record to the log rather than to a table.

The cost of this is worth stating plainly: a block with an exception
section is more expensive than one without, because of the savepoint. A
loop that wraps each iteration in its own handler pays for a savepoint per
iteration, and that is a real number in a loop of a million.

## The context stack

The context line under an error is not one line when functions call
functions. It is a stack, and it is the reason a PL/pgSQL failure is
usually easy to locate even though nothing was checked when the function
was created.

```console runnable
$ cat f11.sql
create function pl_inner(q int) returns int language plpgsql as $$
begin
  return 100 / q;
end;
$$;
create function pl_middle(q int) returns int language plpgsql as $$
begin
  return pl_inner(q);
end;
$$;
create function pl_outer(q int) returns int language plpgsql as $$
begin
  return pl_middle(q);
end;
$$;
```

Three functions, each calling the next.

```console runnable
$ psql -f f11.sql
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
```

Three creations from one file.

```console runnable
$ psql -tAc "select pl_outer(4)"
25
```

A hundred over four is twenty five, through all three.

```console runnable
$ psql -c "select pl_outer(0)"; echo "exit $?"
ERROR:  division by zero
CONTEXT:  PL/pgSQL function pl_inner(integer) line 3 at RETURN
PL/pgSQL function pl_middle(integer) line 3 at RETURN
PL/pgSQL function pl_outer(integer) line 3 at RETURN
exit 1
```

And here is the stack. Three context lines, innermost first, each naming a
function, its argument type, the line within its body and the kind of
statement. The error itself is the division. Nothing in the message says
which of the three functions the caller invoked, so the stack is read from
the bottom up to find the entry point and from the top down to find the
failure.

```console runnable
$ psql -c "select 100 / 0"; echo "exit $?"
ERROR:  division by zero
exit 1
```

For comparison, the same error from a plain statement has no context at all,
because there is no stack to print. Those three lines are produced by the
procedural language and by nothing else, which is a real argument for
writing a body in PL/pgSQL even when plain SQL could express it.

## ASSERT

`assert` is a statement for the things that should be impossible. It takes
a condition and an optional message, and when the condition is false it
raises an error that no handler written for ordinary conditions will catch.

```console runnable
$ cat f12.sql
create function pl_assert(q int) returns int language plpgsql as $$
begin
  assert q > 0, 'the quantity must be positive';
  return q;
end;
$$;
```

```console runnable
$ psql -f f12.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_assert(3)"
3
```

A positive quantity passes through.

```console runnable
$ psql -c "select pl_assert(0)"; echo "exit $?"
ERROR:  the quantity must be positive
CONTEXT:  PL/pgSQL function pl_assert(integer) line 3 at ASSERT
exit 1
```

Zero fails with the message the assertion carried and a context line naming
the assert. The error code is the assert failure code, which is why a
handler for `others` will catch it but a handler for a named data condition
will not.

```console runnable
$ psql -c "set plpgsql.check_asserts = off" -tAc "select pl_assert(0)"
SET
0
```

And this is the difference between an assertion and a raise. With assertion
checking off, the statement is not evaluated at all and the function
carries on and returns zero. The setting is per session and defaults to on,
which means an assertion is a check you can turn off in production without
editing anything. Use `assert` for invariants that a bug would violate, and
`raise` for input that a caller might reasonably get wrong.

## GET DIAGNOSTICS

Outside a handler the plain `get diagnostics` reads information about what
the body has just done. The two fields worth knowing are the row count and
the context.

```console runnable
$ cat f13.sql
create function pl_count(lim int) returns text language plpgsql as $$
declare
  n   int;
  ctx text;
begin
  update pl_t2 set name = name where qty < lim;
  get diagnostics n = row_count;
  get diagnostics ctx = pg_context;
  return n || E'\n' || ctx;
end;
$$;
```

An update whose only purpose is to touch rows, then two reads.

```console runnable
$ psql -f f13.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select pl_count(20)"
3
PL/pgSQL function pl_count(integer) line 8 at GET DIAGNOSTICS
```

Three rows matched the condition, and the row count is how the body learns
that. It is the only way, since an update inside a function does not return
a tag to anybody. The second line is the current context, which is the same
kind of line the error messages print, read from a function that has not
failed. It is the mechanism behind every logging helper that wants to
record where it was called from.

## The settings that are not there until the language is

The first section asked for a PL/pgSQL setting in a fresh session and got
an error. Now that this session has compiled a dozen functions, the
settings exist.

```console runnable
$ psql -tA -F '|' -c "select pl_half(4) is not null as loaded" -c "select name, setting, context from pg_settings where name like 'plpgsql.%' order by 1"
t
plpgsql.check_asserts|on|user
plpgsql.extra_errors|none|user
plpgsql.extra_warnings|none|user
plpgsql.print_strict_params|off|user
plpgsql.variable_conflict|error|superuser
```

A call to a PL/pgSQL function, which loads the library, and then the five
settings. Four of them can be changed by any user and the fifth, the
variable conflict one, is marked as needing a superuser, which is the
server protecting the one setting whose two other values change what a
function computes. Every one of them has been used in this lesson.

The fact that the settings arrive with the library creates a trap, and it is
a good one to finish on.

```console runnable
$ psql -c "set plpgsql.extra_errors = 'nosuchcheck'" -c "select 1"; echo "exit $?"
SET
 ?column? 
----------
        1
(1 row)

exit 0
```

Setting one of them to a value that is not a valid check name, in a session
that has not loaded the library. It was accepted. The statement after it
runs normally and the status is zero, because at that moment the setting is
nothing but a placeholder string that nobody has parsed.

```console runnable
$ psql -c "set plpgsql.extra_errors = 'nosuchcheck'" -c "select pl_half(4)" > /dev/null; echo "exit $?"
WARNING:  invalid value for parameter "plpgsql.extra_errors": "nosuchcheck"
DETAIL:  Unrecognized key word: "nosuchcheck".
exit 0
```

And the complaint arrives later, when a PL/pgSQL function is called and the
library finally reads its own settings. It is a warning rather than an
error, with a detail line naming the word it did not recognise, and the
function still runs. So a typo in one of these settings in a configuration
file or a connection string produces no error at the point of the mistake,
and a warning in a log line that mentions neither the file nor the
connection. The module on [[configuration]] has the general version of this
problem for placeholder settings.

## The same job in MySQL

MySQL has a procedural language too, and it is a different one: closer to
the SQL standard's own procedural dialect, with no separate language name
and no extension to install. The body goes straight into the create
statement, which creates a problem the Postgres dollar quote solves and
which MySQL solves in the client instead.

```console runnable
$ cat m1.sql
delimiter //
create function pl_grade(q int) returns varchar(12) deterministic
begin
  declare g varchar(12);
  if q is null then
    set g = 'no row';
  elseif q = 0 then
    set g = 'none';
  elseif q < 10 then
    set g = 'low';
  else
    set g = 'ok';
  end if;
  return g;
end//
delimiter ;
```

The file starts and ends with a client directive. `delimiter` is not SQL
and the server never sees it; it tells the client which character sequence
ends a statement. Without it the first semicolon inside the body would end
the create statement, so every MySQL procedure or function in a script is
wrapped in a pair of these. The body itself needs no quoting of any kind,
which is the compensation.

Two other things in that first line are worth naming. The return type has a
length, because MySQL has no unbounded character type for a routine return.
And the word `deterministic` is there because this server has binary
logging on, and the server refuses to create a function under binary
logging unless the author declares how the function behaves, which the
previous lesson measured from the other direction.

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
exit 0
```

Created, with nothing printed, because MySQL says nothing on success.

```console runnable
$ mysql learner -NB -e "select id, qty, pl_grade(qty) from pl_t2 order by id"
1	10	ok
2	25	ok
3	5	low
4	40	ok
5	0	none
```

The grades. Forty and twenty five and ten are ok, five is low and zero is
none, which is the same logic the Postgres function ran, written with
`elseif` as one word rather than `elsif`.

```console runnable
$ mysql learner -NB -e "select pl_grade(null)"
no row
```

And a null argument gives the no row branch, which is a reminder that the
null test has to come first in both languages.

The declaration rule is stricter than it looks.

```console runnable
$ cat mbad.sql
delimiter //
create function pl_bad(q int) returns int deterministic
begin
  set @x = 1;
  declare g int;
  return q;
end//
delimiter ;
```

A body with a statement before a declaration.

```console runnable
$ mysql learner < mbad.sql; echo "exit $?"
ERROR 1064 (42000) at line 2: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'declare g int;
  return q;
end' at line 4
exit 1
```

Refused, with a syntax error at the declaration. Every `declare` in a MySQL
block has to come before every statement in that block, and the error
message does not say so: it just points at the declaration and says there
is a syntax problem. Postgres has the same rule, enforced by having a
separate declare section, which is the better design because the rule is
visible in the shape of the body.

```console runnable
$ mysql learner -NB -e "select routine_name, routine_type, data_type, is_deterministic, sql_data_access, security_type, routine_body from information_schema.routines where routine_schema = 'learner'"
pl_grade	FUNCTION	varchar	YES	CONTAINS SQL	DEFINER	SQL
```

The catalogue row. The routine is a function returning a character type, it
is declared deterministic, its data access level is that it contains SQL
but reads no table, its security type is definer, and its body language is
SQL. Those last three are columns Postgres has no equivalent of in this
form, and the data access level is one MySQL can enforce.

```console runnable
$ mysql learner -NB -e "select length(routine_definition) from information_schema.routines where routine_schema = 'learner' and routine_name = 'pl_grade'"
203
```

The stored definition is two hundred and three characters, which is the
body as typed, because MySQL stores the text exactly as Postgres does.

Raising an error is a different statement with a different shape.

```console runnable
$ cat m2.sql
delimiter //
create function pl_refuse(q int) returns int deterministic
begin
  if q < 0 then
    signal sqlstate '45000' set message_text = 'negative quantity', mysql_errno = 1644;
  end if;
  return q;
end//
delimiter ;
```

`signal` takes an SQLSTATE and then named values. The state 45000 is the
unhandled user-defined exception, which is what you use when no standard
state fits, and the error number clause sets the number the client will
report, because MySQL errors have a number as well as a state.

```console runnable
$ mysql learner < m2.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select pl_refuse(3)"
3
```

A legal argument passes through.

```console runnable
$ mysql learner -e "select pl_refuse(-3)"; echo "exit $?"
ERROR 1644 (45000) at line 1: negative quantity
exit 1
```

And a negative one fails with the number from the clause, the state from
the signal and the message text, and a status of one. Compare with the
Postgres version, which had a detail line, a hint line and a context line
as well. MySQL has a detail equivalent and no hint and no context at all.

The class of the SQLSTATE decides whether the signal is an error.

```console runnable
$ cat mwarn.sql
delimiter //
create function pl_warn(q int) returns int deterministic
begin
  if q = 0 then
    signal sqlstate '01000' set message_text = 'a quantity of zero';
  end if;
  return q;
end//
delimiter ;
```

The same shape with state 01000, which is the warning class.

```console runnable
$ mysql learner < mwarn.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql --show-warnings learner -t -e "select pl_warn(0)"
+------------+
| pl_warn(0) |
+------------+
|          0 |
+------------+
```

The call returns zero and the client, asked to show warnings, shows none.

```console runnable
$ mysql learner -NB -e "select pl_warn(0); select @@warning_count"
0
0
```

And the warning count in the same connection is zero. The signal raised a
warning inside the function and nothing anywhere kept it, which means the
warning class is not a usable way for a MySQL function to report anything.
If you want to be heard, signal an error.

Catching is done with a declared handler rather than a block with an
exception section, and the difference matters more than the syntax.

```console runnable
$ cat m3.sql
delimiter //
create function pl_catch(q int) returns varchar(60) deterministic
begin
  declare st char(5);
  declare msg varchar(64);
  declare continue handler for sqlexception
  begin
    get diagnostics condition 1 st = returned_sqlstate, msg = message_text;
    set @caught = concat('caught ', st, ' ', msg);
  end;
  set @caught = null;
  set @r = pl_refuse(q);
  if @caught is null then
    return concat('no failure, got ', @r);
  end if;
  return @caught;
end//
delimiter ;
```

A continue handler for any exception. Inside it, the statement
`get diagnostics condition 1` reads the state and the message, which is the
MySQL spelling of the stacked diagnostics statement. And then there is the awkward part: the
handler stores its result in a user variable rather than returning,
because a handler body cannot return from the enclosing function and
cannot assign to a local variable of the block that declared it in any way
the rest of the body can rely on. The function then checks the variable.
Those user variables live in the session and survive the call, which makes
them a side channel every MySQL codebase uses and nobody likes.

```console runnable
$ mysql learner < m3.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select pl_catch(4)"
no failure, got 4
```

A legal argument runs the body and the variable stays null.

```console runnable
$ mysql learner -NB -e "select pl_catch(-4)"
caught 45000 negative quantity
```

And a failing one lands in the handler, which read the state and the
message. Compare with the Postgres version, where the handler returned
directly and nothing leaked into the session.

The other handler kind is simpler and usually what you want.

```console runnable
$ cat m5.sql
delimiter //
create function pl_exit(q int) returns varchar(40) deterministic
begin
  declare exit handler for sqlexception return 'gave up';
  set @r = pl_refuse(q);
  return 'fine';
end//
delimiter ;
```

An exit handler whose whole body is a return.

```console runnable
$ mysql learner < m5.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select pl_exit(4), pl_exit(-4)"
fine	gave up
```

Both answers from one query. The legal call returns from the end of the
body and the failing one returns from the handler. A continue handler
resumes after the statement that failed and an exit handler leaves the
block, which is the only choice MySQL offers in place of the Postgres
block structure.

What MySQL does not have is the context stack.

```console runnable
$ cat m4.sql
delimiter //
create procedure pl_inner(in q int)
begin
  signal sqlstate '45000' set message_text = 'the inner one failed';
end//
create procedure pl_outer(in q int)
begin
  call pl_inner(q);
end//
delimiter ;
```

Two procedures, one calling the other, with the inner one signalling.

```console runnable
$ mysql learner < m4.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "call pl_outer(1)"; echo "exit $?"
ERROR 1644 (45000) at line 1: the inner one failed
exit 1
```

One line. The error, its number, its state and its message, and the line
within the statement the client sent. Nothing says which procedure raised
it and nothing says that two procedures were involved at all. On a server
with a dozen procedures calling each other this is the difference between
a minute of diagnosis and an afternoon of it, and it is the strongest
practical argument in this lesson for the Postgres implementation.

```console runnable
$ mysql learner -NB -e "select @@max_sp_recursion_depth"
0
```

One more number, because it explains an error you will eventually meet. The
recursion depth for stored programs is zero by default, which means a MySQL
procedure may not call itself at all until somebody raises this.

## The same job in SQLite

SQLite has no procedural language and no way to add one through SQL.

```console runnable
$ sqlite3 pl.db "create function dbl(n) returns int as select n * 2"; echo "exit $?"
Error: in prepare, near "function": syntax error
  create function dbl(n) returns int as select n * 2
         ^--- error here
exit 1
```

The parser fails at the second word, with a caret under it. There is no
create function statement, because SQLite expects the program that opened
the file to register any function it wants in C, which the module on
[[other-procedural-languages]] contrasts with the server side approach.

What a SQLite file can hold is a trigger, and a trigger body can raise. The
module on [[triggers]] is where the general mechanism lives; the interest
here is the three ways a raise can behave, because they are the SQLite
answer to everything this lesson has said about what a failure undoes.

```console runnable
$ cat s1.sql
create trigger t2_no_negative before insert on t2
begin
  select case when new.qty < 0
    then raise(abort, 'negative quantity')
  end;
end;
```

A trigger whose body is a select of a case expression. That is the only
shape available, because a trigger body may contain only data statements
and `raise` is a function rather than a statement, so it has to be inside
an expression that is inside a statement.

```console runnable
$ sqlite3 pl.db ".schema t2"
CREATE TABLE t2 (id integer primary key, name text, qty int);
CREATE TRIGGER t2_no_negative before insert on t2
begin
  select case when new.qty < 0
    then raise(abort, 'negative quantity')
  end;
end;
```

The schema of the table shows the trigger stored alongside it, with the
body exactly as written.

```console runnable
$ sqlite3 pl.db "insert into t2 values (6, 'pin', -1)"; echo "exit $?"
Error: stepping, negative quantity (19)
exit 19
```

An insert that violates it. The message is the text from the raise, and the
status is nineteen, which is the constraint violation code and the same one
a check constraint produces.

```console runnable
$ sqlite3 pl.db "select count(*) from t2"
5
```

Five rows still, so nothing was inserted.

The word in the raise decides how much is undone, and this is the reading
the section exists for.

```console runnable
$ cat s2.sql
create trigger t3_fail before insert on t3
begin
  select case when new.q < 0 then raise(fail, 'a failing row') end;
end;
create trigger t4_abort before insert on t4
begin
  select case when new.q < 0 then raise(abort, 'an aborting row') end;
end;
```

Two triggers on two tables, identical except for that word.

```console runnable
$ sqlite3 pl.db "insert into t3 values (1, 5), (2, -1), (3, 7)"; echo "exit $?"
Error: stepping, a failing row (19)
exit 19
```

An insert of three rows into the first table, where the second row
violates the trigger. The statement failed.

```console runnable
$ sqlite3 pl.db "select count(*) from t3"
1
```

And one row survived. That is `fail`: the statement stops at the failing
row and everything it did before that row stays.

```console runnable
$ sqlite3 pl.db "insert into t4 values (1, 5), (2, -1), (3, 7)"; echo "exit $?"
Error: stepping, an aborting row (19)
exit 19
```

The same insert into the second table fails the same way.

```console runnable
$ sqlite3 pl.db "select count(*) from t4"
0
```

And nothing survived. That is `abort`, which undoes the whole statement.
This is the default behaviour for a constraint violation in SQLite and the
only one Postgres and MySQL offer, so the previous reading is the strange
one.

The third word reaches further than the statement.

```console runnable
$ cat s3.sql
create trigger t5_rollback before insert on t5
begin
  select case when new.q < 0 then raise(rollback, 'the whole transaction') end;
end;
```

The same trigger with the word changed again.

```console runnable
$ cat s4.sql
begin;
insert into t5 values (1, 5);
insert into t5 values (2, -1);
commit;
```

A file holding an explicit transaction, two inserts, and a commit.

```console runnable
$ sqlite3 pl.db < s4.sql; echo "exit $?"
Runtime error near line 3: the whole transaction (19)
Runtime error near line 4: cannot commit - no transaction is active
exit 1
```

Two errors. The first is the trigger's message at line three, with the
constraint code. The second is the commit at line four complaining that no
transaction is active, which is the consequence: `rollback` ended the
transaction, so the commit had nothing to commit. A script written this way
has to be prepared for its own commit to fail, which nothing in the other
two engines ever does.

```console runnable
$ sqlite3 pl.db "select count(*) from t5"
0
```

And the table is empty, including the row that was inserted successfully
before the failing one.

For the ordinary case, the thing a SQLite file can hold instead of a
function is an expression, and the case expression covers most of what a
grading function was doing.

```console runnable
$ sqlite3 -table pl.db "select id, qty, case when qty = 0 then 'none' when qty < 10 then 'low' else 'ok' end as grade from t2 order by id"
+----+-----+-------+
| id | qty | grade |
+----+-----+-------+
| 1  | 10  | ok    |
| 2  | 25  | ok    |
| 3  | 5   | low   |
| 4  | 40  | ok    |
| 5  | 0   | none  |
+----+-----+-------+
```

The same five grades the other two engines produced, computed in the query
rather than in a function. It is not reusable and it has to be repeated
everywhere, which is the trade a file format makes when it has no server to
keep code in.

```console runnable
$ sqlite3 pl.db "select count(*) from pragma_function_list where name like 'raise%'"
0
```

And for completeness, nothing in the function list has a name starting with
raise, because the raise in a trigger body is parser syntax rather than a
function anybody can call.

## What to remember

PL/pgSQL is an extension, installed in every database because the template
databases have it, and its call handler is what the server invokes when a
function in it is called.

The five settings of the language do not exist in a session until that
session compiles or calls a PL/pgSQL function, so asking for one first
gives an unrecognised parameter error, and setting one to a bad value is
accepted silently and produces a warning at the first call instead.

A body is a string literal, so dollar quoting is not a style choice but the
only sane way to write anything with a quote in it, and the body is stored
as text and printed back exactly as typed because there is no parse tree
for a procedural body.

The validator checks the shape of the body and the things that belong to
the procedural language, such as the number of placeholders in a raise, and
it resolves no name in any SQL statement, so a missing table is found by the
first caller rather than at creation.

Turning body checking off moves the syntax check to the first call as well,
which is right for restoring a dump and wrong at every other time.

A plain select into a variable that matches no row leaves the variable null
and says nothing; `into strict` turns both no rows and too many rows into
errors, and the strict parameter setting adds the arguments to the message.

The three extra checks, too many rows, multiple assignment and shadowed
variables, are available separately as warnings or errors, and `all` as an
error is the right setting for new code.

When a variable and a column share a name the default is to refuse with an
ambiguous reference error; the two other values silently pick one, and a
body can pin the choice for itself with a directive on its first line.

The second branch keyword is `elsif`, and a `case` statement with no else
branch raises a case not found error rather than returning null, which is
the opposite of the SQL case expression.

A raise takes a format string whose values are marked with single per cent
signs, so a literal per cent has to be doubled, and the exception level
accepts detail, hint and error code clauses that all appear in the message.

An exception handler is attached to a block, catching an error rolls back
to the savepoint taken when the block was entered, so everything the block
did is undone and not only the statement that failed.

Inside a handler, stacked diagnostics gives the state, the message, the
detail, the constraint and table names and the whole context, and the hint
comes back as an empty string rather than null.

The context under an error is a stack with one line per function, which is
produced by the procedural language and is the reason a nested failure is
easy to locate.

An assert raises an error no ordinary handler expects and can be turned off
for the whole session, which is what separates it from a raise.

MySQL wraps every routine in a client delimiter directive, requires a
determinism declaration under binary logging, insists that every
declaration precede every statement, signals errors by SQLSTATE with the
warning class being silently discarded, and prints no context stack at all.

SQLite has no procedural language and no create function statement, and the
nearest thing is a trigger whose raise can be `fail`, which keeps the rows
already written by the statement, `abort`, which undoes the statement, or
`rollback`, which ends the transaction and makes the following commit fail.

```quiz
id: pl-q1
question: A fresh session asks for the value of plpgsql.check_asserts and gets an error saying the parameter is not recognised. What is wrong?
options:
  - text: Nothing, the library that defines the setting has not been loaded into this session yet
    correct: true
    explain: The five PL/pgSQL settings are defined by the language library, and the library is loaded the first time the session compiles or calls a PL/pgSQL function. Before that the settings do not exist in the session, so asking for one by name is an unrecognised parameter. Call any PL/pgSQL function and all five appear.
  - text: The language is not installed in this database
    why: The language is installed in every database, because the template databases carry the extension. A missing language would refuse a create function, not a show.
  - text: The setting needs a superuser to read
    why: Four of the five can be changed by any user and the fifth needs a superuser to change, not to read. In either case the error would say so rather than call the name unrecognised.
  - text: The setting only exists in the configuration file and not in a session
    why: Every setting in a configuration file is also a session setting. The problem here is not where the setting is written but that the session has not loaded the code that defines it.
```

```quiz
id: pl-q2
question: Why is a PL/pgSQL body almost always written between dollar signs rather than between single quotes?
options:
  - text: Because the body is a string literal, so every quote inside a single quoted body has to be doubled
    correct: true
    explain: The create function command takes the body as a string literal. In the single quoted form, a body that itself contains a quoted string needs each of those quotes doubled, and reading back a definition to count quote characters is how people lose afternoons. Dollar quoting needs no escaping of anything.
  - text: Because a single quoted body is stored as text while a dollar quoted one is stored as a parse tree
    why: Neither is stored as a parse tree. A procedural body is always stored as text and printed back exactly as typed, because the server has nowhere else to put it.
  - text: Because a single quoted body cannot span more than one line
    why: It can, since a SQL string literal may contain newlines. The problem with the single quoted form is quoting, not length.
  - text: Because the validator refuses a single quoted body
    why: The validator treats both forms the same way. It sees the body after the string literal has been read, and by then the quoting is gone.
```

```quiz
id: pl-q3
question: A PL/pgSQL function whose body selects from a table that does not exist is created without any complaint. Why?
options:
  - text: The validator parses the body and resolves no name in any SQL statement inside it
    correct: true
    explain: The language validator checks the shape of the body and the things that belong to the procedural language, such as the number of placeholders in a raise. Names inside SQL statements are resolved when the statement is prepared, which happens on the first call, so a missing table becomes an error for the first caller rather than for the author.
  - text: Body checking must have been turned off in that session
    why: Turning body checking off moves the syntax check to the first call as well. A missing table is not found even with body checking fully on.
  - text: The table is assumed to be created later by the same transaction
    why: Nothing assumes anything. The statement is simply not prepared yet, and the server has no record of an intention to create a table.
  - text: The function was created with a string body rather than a dollar quoted one
    why: The two forms differ only in quoting. Both are stored as text and both are parsed by the same validator.
```

```quiz
id: pl-q4
question: A function runs a plain SELECT INTO a variable and the query matches no row. What happens?
options:
  - text: The variable is left null and the function carries on with no message of any kind
    correct: true
    explain: A plain select into is not an assertion that a row exists. No rows means the target variables are set to null and execution continues, which is why a null can travel several statements away from the mistake that produced it. The word strict turns both no rows and too many rows into errors at the point of the query.
  - text: The function fails with an error saying the query returned no rows
    why: That is what the strict form does. Without it there is no error.
  - text: The variable keeps the value it had before the query
    why: It does not. A select into with no rows assigns null to every target, overwriting whatever was there.
  - text: A notice is raised and the variable is left null
    why: The variable is left null and nothing is raised. Nobody is told.
```

```quiz
id: pl-q5
question: A function has a parameter named qty and its body sums a column also named qty. What does the default behaviour do?
options:
  - text: It refuses the call with an error saying the column reference is ambiguous
    correct: true
    explain: The language cannot know which of the two a name in a SQL statement means, and the default value of the conflict setting is to refuse. The detail line says in as many words that the name could be either a variable or a column. The other two values of the setting silently pick one, and the one they pick changes the answer.
  - text: The column wins, since a SQL statement is resolved against the tables it names first
    why: That is one of the two other values of the setting, and it is not the default. Choosing it makes this function return the column sum silently.
  - text: The variable wins, since the enclosing scope is searched first
    why: That is the other non-default value, and it makes the same function return a completely different number with nothing anywhere saying so.
  - text: The creation is refused, because the conflict is visible when the body is compiled
    why: The conflict is inside a SQL statement, and SQL statements are not resolved until the function runs. The creation succeeds.
```

```quiz
id: pl-q6
question: A block with an exception section writes a row to a log table, then runs a statement that fails, and the handler catches it. What is in the log table afterwards?
options:
  - text: Nothing, because catching the error rolled the whole block back to the savepoint taken when it was entered
    correct: true
    explain: Entering a block that has an exception section takes a savepoint, and catching an error rolls back to it. Everything the block did is undone, not just the statement that failed. A function that wants to record a failure has to do it outside the failing block, or through something that is not part of the transaction, such as the log.
  - text: The log row, because only the statement that failed is undone
    why: The savepoint is taken at the start of the block, not before the failing statement, so every statement in the block is undone.
  - text: The log row, because a handler that returns rather than re-raising commits what came before
    why: Returning from a handler does not commit anything. The rollback to the savepoint has already happened by the time the handler body runs.
  - text: Nothing, because a failed statement always aborts the whole transaction
    why: Without a handler it would, but the handler is exactly what stops that. The transaction is alive afterwards. What was lost is the work inside the block.
```

```quiz
id: pl-q7
question: An error raised three function calls deep prints three CONTEXT lines. In what order are they, and which one names the function the caller invoked?
options:
  - text: Innermost first, so the function the caller invoked is the last line
    correct: true
    explain: The stack is printed from the failure outwards, one line per function with its argument types, the line within its body and the kind of statement. The entry point is read from the bottom and the failure from the top. Nothing in the message says which of the three the caller named, which is why the order has to be known.
  - text: Outermost first, so the function the caller invoked is the first line
    why: The order is the other way round. The first context line is the one closest to the error.
  - text: In the order the functions were created
    why: The creation order is not recorded anywhere in the message. The order is the call stack at the moment of the failure.
  - text: Alphabetically by function name, since the server sorts them
    why: Nothing is sorted. The lines are the stack as it stood.
```

```quiz
id: pl-q8
question: What is the practical difference between ASSERT and RAISE EXCEPTION?
options:
  - text: An assertion can be turned off for a whole session with a setting, and a raise cannot
    correct: true
    explain: Assertion checking is on by default and can be turned off per session, and with it off the condition is not evaluated at all and the body carries on. That makes assert right for invariants that only a bug could violate and wrong for input a caller might reasonably get wrong, which is what raise is for.
  - text: An assertion cannot be caught by any handler and a raise can
    why: An assertion failure has its own error code, so a handler for a named data condition will not catch it, but a handler for others will. The difference that matters is the setting.
  - text: An assertion prints no context line
    why: It prints one, naming the function, the line and the assert statement, exactly like any other failure inside a body.
  - text: An assertion takes no message
    why: It takes an optional message after the condition, and that message becomes the text of the error.
```

```quiz
id: pl-q9
question: In SQLite, a trigger raises with the word FAIL while a statement is inserting three rows and the second row violates it. What is left in the table?
options:
  - text: The first row, because fail stops the statement and keeps what it had already written
    correct: true
    explain: The word in the raise decides how much is undone. Fail stops at the failing row and leaves the rows written before it, abort undoes the whole statement, and rollback ends the transaction, which also makes a following commit fail with a complaint that no transaction is active. Only the abort behaviour has an equivalent in the other two engines.
  - text: Nothing, because a constraint failure always undoes the whole statement
    why: That is what abort does, and abort is the default for an ordinary constraint violation. Fail is the one that keeps part of the work.
  - text: All three rows, because fail is only a warning
    why: The statement failed with the constraint violation status and the third row was never attempted. Fail is a failure, it just does not undo as much.
  - text: Nothing, and the transaction is ended as well
    why: That is rollback, the third of the three words, and it is the one whose effect reaches past the statement.
```
```task
id: p-pl-body
title: "The language, the two body forms and the validator"
folder: /home/learner/lab/pl-body
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-body
  rm -f /home/learner/lab/pl-body/lang.txt /home/learner/lab/pl-body/bodies.txt /home/learner/lab/pl-body/check.txt /home/learner/lab/pl-body/vars.txt
goal: |
  Build a table `q_t1` of three rows and the same halving function
  twice, once with a quoted body and once with a dollar quoted one from a
  file, then find out what the server checked and when. Write four files.

  1. `lang.txt` -- the language row giving its name, whether it is
     trusted, its call handler and its validator, then the extension row
     with its version and whether it is relocatable, then what asking for
     one of the language settings says in a session that has not used the
     language with its exit status, and then the value a call returns
     followed by the five settings with their contexts.
  2. `bodies.txt` -- the definition of each function as the psql command
     that shows a function prints it, then one line per function giving
     the length of the stored source text, whether the parsed body is
     null, the volatility and the cost.
  3. `check.txt` -- the refusal a misspelled keyword meets at creation
     with the status a client that stops on the first error gives, then
     the creation of a body naming a table that does not exist and the
     failure of its first call with its status, then the refusal a raise
     with too few values meets with the status a client that does not
     stop gives, and then the same misspelled body accepted with body
     checking off and the failure of its first call.
  4. `vars.txt` -- the two creations, what a plain select into a variable
     that matches no row returns, the value a strict one returns when it
     finds one row, the two refusals it gives for no rows and for too
     many with their statuses, and the same no rows refusal once strict
     parameter printing is on.
hints:
  - 'A dollar quoted body is easiest to write into a file with a heredoc and create with psql -f.'
  - 'The language row is in pg_language and the per cent type notation gives a variable the type of a column.'
  - 'The validator parses the body and resolves no name in any SQL statement, so a missing table is a problem for the first caller.'
  - 'Pass -v ON_ERROR_STOP=1 to get a meaningful status out of a file that fails, and leave it off to see the status nobody reads.'
solution: |
  cd /home/learner/lab/pl-body
  rm -f lang.txt bodies.txt check.txt vars.txt
  psql -q -c "drop table if exists q_t1 cascade" 2>/dev/null
  psql -q -c "drop function if exists q_str(int)" -c "drop function if exists q_doll(int)" -c "drop function if exists q_missing()" -c "drop function if exists q_bad(int)" -c "drop function if exists q_short(int)" -c "drop function if exists q_one(int)" -c "drop function if exists q_plain(int)" 2>/dev/null
  psql -q -c "create table q_t1 (id int primary key, qty int)"
  psql -q -c "insert into q_t1 values (1, 10), (2, 25), (3, 0)"
  psql -q -c "create function q_str(n int) returns int language plpgsql as 'begin return n / 2; end'"
  cat > qdoll.sql <<'SQL1'
  create function q_doll(n int) returns int language plpgsql as $$
  declare
    half int;
  begin
    half := n / 2;
    return half;
  end;
  $$;
  SQL1
  psql -q -f qdoll.sql
  psql -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid::regprocedure::text, lanvalidator::regprocedure::text from pg_language where lanname = 'plpgsql'" > lang.txt
  psql -tA -F '|' -c "select extname, extversion, extrelocatable from pg_extension where extname = 'plpgsql'" >> lang.txt
  psql -c "show plpgsql.check_asserts" >> lang.txt 2>&1
  echo "exit $?" >> lang.txt
  psql -tA -F '|' -c "select q_doll(84) as loaded" -c "select name, setting, context from pg_settings where name like 'plpgsql.%' order by 1" >> lang.txt
  psql -c "\sf q_str" > bodies.txt 2>&1
  psql -c "\sf q_doll" >> bodies.txt 2>&1
  psql -tA -F '|' -c "select proname, length(prosrc) as src_len, prosqlbody is null as no_tree, provolatile, procost from pg_proc where proname in ('q_doll', 'q_str') order by 1" >> bodies.txt
  cat > qbad.sql <<'SQL2'
  create function q_bad(i int) returns int language plpgsql as $$
  begin
    retrun i;
  end;
  $$;
  SQL2
  psql -v ON_ERROR_STOP=1 -f qbad.sql > check.txt 2>&1
  echo "exit $?" >> check.txt
  cat > qmiss.sql <<'SQL3'
  create function q_missing() returns bigint language plpgsql as $$
  begin
    return (select count(*) from nosuchtable);
  end;
  $$;
  SQL3
  psql -f qmiss.sql >> check.txt 2>&1
  psql -c "select q_missing()" >> check.txt 2>&1
  echo "exit $?" >> check.txt
  cat > qshort.sql <<'SQL4'
  create function q_short(i int) returns void language plpgsql as $$
  begin
    raise notice 'two things % %', i;
  end;
  $$;
  SQL4
  psql -f qshort.sql >> check.txt 2>&1
  echo "exit $?" >> check.txt
  psql -c "set check_function_bodies = off" -f qbad.sql >> check.txt 2>&1
  psql -c "select q_bad(1)" >> check.txt 2>&1
  echo "exit $?" >> check.txt
  cat > qvars.sql <<'SQL5'
  create function q_one(lim int) returns int language plpgsql as $$
  declare
    q q_t1.qty%type;
  begin
    select qty into strict q from q_t1 where qty < lim;
    return q;
  end;
  $$;
  create function q_plain(lim int) returns text language plpgsql as $$
  declare
    q int;
  begin
    select qty into q from q_t1 where qty > lim;
    return 'got ' || q;
  end;
  $$;
  SQL5
  psql -f qvars.sql > vars.txt 2>&1
  psql -tAc "select coalesce(q_plain(99), 'the whole thing is null')" >> vars.txt
  psql -tAc "select q_one(1)" >> vars.txt
  psql -c "select q_one(0)" >> vars.txt 2>&1
  echo "exit $?" >> vars.txt
  psql -c "select q_one(30)" >> vars.txt 2>&1
  echo "exit $?" >> vars.txt
  psql -c "set plpgsql.print_strict_params = on" -c "select q_one(0)" >> vars.txt 2>&1
  echo "exit $?" >> vars.txt
checks:
  - name: "The language, its settings and when they appear"
    run: cd /home/learner/lab/pl-body && test -s lang.txt && cat lang.txt
    expect: |
      plpgsql|t|plpgsql_call_handler()|plpgsql_validator(oid)
      plpgsql|1.0|f
      ERROR:  unrecognized configuration parameter "plpgsql.check_asserts"
      exit 1
      42
      plpgsql.check_asserts|on|user
      plpgsql.extra_errors|none|user
      plpgsql.extra_warnings|none|user
      plpgsql.print_strict_params|off|user
      plpgsql.variable_conflict|error|superuser
  - name: "The two bodies and what the catalogue stored"
    run: cd /home/learner/lab/pl-body && test -s bodies.txt && cat bodies.txt
    expect: |
      CREATE OR REPLACE FUNCTION public.q_str(n integer)
       RETURNS integer
       LANGUAGE plpgsql
      AS $function$begin return n / 2; end$function$
      CREATE OR REPLACE FUNCTION public.q_doll(n integer)
       RETURNS integer
       LANGUAGE plpgsql
      AS $function$
      declare
        half int;
      begin
        half := n / 2;
        return half;
      end;
      $function$
      q_doll|64|t|v|100
      q_str|23|t|v|100
  - name: "What the validator checks and what it does not"
    run: cd /home/learner/lab/pl-body && test -s check.txt && cat check.txt
    expect: |
      psql:qbad.sql:5: ERROR:  syntax error at or near "retrun"
      LINE 3:   retrun i;
                ^
      exit 3
      CREATE FUNCTION
      ERROR:  relation "nosuchtable" does not exist
      LINE 1: (select count(*) from nosuchtable)
                                    ^
      QUERY:  (select count(*) from nosuchtable)
      CONTEXT:  PL/pgSQL function q_missing() line 3 at RETURN
      exit 1
      psql:qshort.sql:5: ERROR:  too few parameters specified for RAISE
      CONTEXT:  compilation of PL/pgSQL function "q_short" near line 3
      exit 0
      SET
      CREATE FUNCTION
      ERROR:  syntax error at or near "retrun"
      LINE 1: retrun i
              ^
      QUERY:  retrun i
      CONTEXT:  PL/pgSQL function q_bad(integer) line 3 at SQL statement
      exit 1
  - name: "Variables and select into strict"
    run: cd /home/learner/lab/pl-body && test -s vars.txt && cat vars.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      the whole thing is null
      0
      ERROR:  query returned no rows
      CONTEXT:  PL/pgSQL function q_one(integer) line 5 at SQL statement
      exit 1
      ERROR:  query returned more than one row
      HINT:  Make sure the query returns a single row, or use LIMIT 1.
      CONTEXT:  PL/pgSQL function q_one(integer) line 5 at SQL statement
      exit 1
      SET
      ERROR:  query returned no rows
      DETAIL:  parameters: lim = '0'
      CONTEXT:  PL/pgSQL function q_one(integer) line 5 at SQL statement
      exit 1
```

```task
id: p-pl-err
title: "Raising, catching and what a handler undoes"
folder: /home/learner/lab/pl-err
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-err
  rm -f /home/learner/lab/pl-err/raise.txt /home/learner/lab/pl-err/catch.txt /home/learner/lab/pl-err/undo.txt /home/learner/lab/pl-err/stack.txt
goal: |
  Build a table `q_t2` of five rows with a check constraint on the
  quantity and an empty `q_log`, then write functions that refuse, catch
  and nest. Write four files.

  1. `raise.txt` -- the creations, the whole refusal a raise with a
     detail clause and a hint clause and an error code clause produces
     with its exit status, what the same function returns for a legal
     argument tested against null, and the notice a format string with a
     doubled per cent sign produces.
  2. `catch.txt` -- the creations, what a handler for the check violation
     condition returns including the state and the message it read, what
     a handler naming the unique violation by its five digits returns for
     a duplicate key, and the number of rows the table has afterwards.
  3. `undo.txt` -- the creation, what a function returns when it writes a
     row to the log table and then fails on the other table inside the
     same block, and the row counts of both tables afterwards.
  4. `stack.txt` -- the four creations, the value a chain of three
     functions returns for a legal argument, the whole error the same
     chain gives for a division by zero with its status, the same error
     from a plain statement with its status, and the notice and error a
     handler that re-raises produces with its status.
hints:
  - 'The optional clauses of a raise are written after the format string with the word using and separated by commas.'
  - 'A handler is attached to a block, so wrap the failing statements in their own begin and end inside the body.'
  - 'Entering a block with an exception section takes a savepoint, so read both row counts in one query afterwards.'
  - 'A bare raise with nothing after it re-raises the error being handled and is legal only inside a handler.'
solution: |
  cd /home/learner/lab/pl-err
  rm -f raise.txt catch.txt undo.txt stack.txt
  psql -q -c "drop table if exists q_t2 cascade" -c "drop table if exists q_log cascade" 2>/dev/null
  psql -q -c "drop function if exists q_refuse(int)" -c "drop function if exists q_pct(int)" -c "drop function if exists q_catch(int)" -c "drop function if exists q_dup(int)" -c "drop function if exists q_undo(int)" -c "drop function if exists q_inner(int)" -c "drop function if exists q_middle(int)" -c "drop function if exists q_outer(int)" -c "drop function if exists q_reraise(int)" 2>/dev/null
  psql -q -c "create table q_t2 (id int primary key, name text, qty int check (qty >= 0))"
  psql -q -c "create table q_log (id int primary key, note text)"
  psql -q -c "insert into q_t2 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  cat > qraise.sql <<'SQL1'
  create function q_refuse(q int) returns void language plpgsql as $$
  begin
    if q < 0 then
      raise exception 'negative quantity %', q
        using detail = 'the caller passed ' || q,
              hint = 'pass a quantity of zero or more',
              errcode = 'check_violation';
    end if;
  end;
  $$;
  create function q_pct(q int) returns void language plpgsql as $$
  begin
    raise notice 'the value is % and the sign is %%', q;
  end;
  $$;
  SQL1
  psql -f qraise.sql > raise.txt 2>&1
  psql -c "select q_refuse(-3)" >> raise.txt 2>&1
  echo "exit $?" >> raise.txt
  psql -tAc "select q_refuse(3) is null" >> raise.txt
  psql -c "select q_pct(7)" > /dev/null 2>> raise.txt
  cat > qcatch.sql <<'SQL2'
  create function q_catch(i int) returns text language plpgsql as $$
  begin
    begin
      insert into q_t2 values (i, 'new', -1);
      return 'inserted';
    exception
      when check_violation then
        return 'caught ' || sqlstate || ' ' || sqlerrm;
    end;
  end;
  $$;
  create function q_dup(i int) returns text language plpgsql as $$
  begin
    begin
      insert into q_t2 values (i, 'copy', 1);
      return 'inserted';
    exception
      when sqlstate '23505' then
        return 'the key is taken';
    end;
  end;
  $$;
  SQL2
  psql -f qcatch.sql > catch.txt 2>&1
  psql -tAc "select q_catch(6)" >> catch.txt
  psql -tAc "select q_dup(1)" >> catch.txt
  psql -tAc "select count(*) from q_t2" >> catch.txt
  cat > qundo.sql <<'SQL3'
  create function q_undo(i int) returns text language plpgsql as $$
  begin
    begin
      insert into q_log values (i, 'before the failure');
      insert into q_t2 values (i, 'new', -1);
    exception
      when check_violation then
        return 'handled';
    end;
    return 'no failure';
  end;
  $$;
  SQL3
  psql -f qundo.sql > undo.txt 2>&1
  psql -tAc "select q_undo(8)" >> undo.txt
  psql -tA -F '|' -c "select (select count(*) from q_log) as log_rows, (select count(*) from q_t2) as t2_rows" >> undo.txt
  cat > qstack.sql <<'SQL4'
  create function q_inner(q int) returns int language plpgsql as $$
  begin
    return 100 / q;
  end;
  $$;
  create function q_middle(q int) returns int language plpgsql as $$
  begin
    return q_inner(q);
  end;
  $$;
  create function q_outer(q int) returns int language plpgsql as $$
  begin
    return q_middle(q);
  end;
  $$;
  create function q_reraise(q int) returns int language plpgsql as $$
  begin
    begin
      return 100 / q;
    exception
      when division_by_zero then
        raise notice 'noticed it, passing it on';
        raise;
    end;
  end;
  $$;
  SQL4
  psql -f qstack.sql > stack.txt 2>&1
  psql -tAc "select q_outer(4)" >> stack.txt
  psql -c "select q_outer(0)" >> stack.txt 2>&1
  echo "exit $?" >> stack.txt
  psql -c "select 100 / 0" >> stack.txt 2>&1
  echo "exit $?" >> stack.txt
  psql -c "select q_reraise(0)" > /dev/null 2>> stack.txt
  echo "exit $?" >> stack.txt
checks:
  - name: "Raising an error and a literal per cent sign"
    run: cd /home/learner/lab/pl-err && test -s raise.txt && cat raise.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      ERROR:  negative quantity -3
      DETAIL:  the caller passed -3
      HINT:  pass a quantity of zero or more
      CONTEXT:  PL/pgSQL function q_refuse(integer) line 4 at RAISE
      exit 1
      f
      NOTICE:  the value is 7 and the sign is %
  - name: "Two handlers and the table afterwards"
    run: cd /home/learner/lab/pl-err && test -s catch.txt && cat catch.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      caught 23514 new row for relation "q_t2" violates check constraint "q_t2_qty_check"
      the key is taken
      5
  - name: "What catching an error undid"
    run: cd /home/learner/lab/pl-err && test -s undo.txt && cat undo.txt
    expect: |
      CREATE FUNCTION
      handled
      0|5
  - name: "The context stack of three functions"
    run: cd /home/learner/lab/pl-err && test -s stack.txt && cat stack.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      25
      ERROR:  division by zero
      CONTEXT:  PL/pgSQL function q_inner(integer) line 3 at RETURN
      PL/pgSQL function q_middle(integer) line 3 at RETURN
      PL/pgSQL function q_outer(integer) line 3 at RETURN
      exit 1
      ERROR:  division by zero
      exit 1
      NOTICE:  noticed it, passing it on
      ERROR:  division by zero
      CONTEXT:  PL/pgSQL function q_reraise(integer) line 4 at RETURN
      exit 1
```

```task
id: p-pl-other
title: "Name conflicts, diagnostics and the other engines"
folder: /home/learner/lab/pl-other
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-other
  rm -f /home/learner/lab/pl-other/conflict.txt /home/learner/lab/pl-other/diag.txt /home/learner/lab/pl-other/mysql.txt /home/learner/lab/pl-other/sqlite.txt
goal: |
  Build a table `q_t3` of five rows with a check constraint, write a
  function whose parameter is named after one of its columns, and then ask
  the other two engines for the same job. Write four files.

  1. `conflict.txt` -- the two creations, the whole refusal the ambiguous
     name produces with its exit status, the value the function returns
     with columns winning and with variables winning, the real sum of the
     column, and the value the function carrying a directive of its own
     returns with the session set the other way.
  2. `diag.txt` -- the three creations, every field a handler read out of
     a constraint failure, the number of rows an update touched together
     with the context it read while nothing was failing, the refusal a
     false assertion gives with its status, and the value the same call
     returns once assertion checking is off.
  3. `mysql.txt` -- the refusal a body whose declaration comes after a
     statement meets with its status, the status of the creations that
     work, the catalogue row of a function and of a procedure giving the
     determinism and the data access and the security type and the body
     language, the whole error a signalled failure gives with its status,
     what a continue handler and an exit handler return, what a signal in
     the warning class leaves behind in the warning count, and the whole
     error a procedure calling a procedure gives with its status.
  4. `sqlite.txt` -- what a create function statement says with its
     status, then for each of the three words a raise can take, the error
     an insert of three rows violating the trigger gives with its status
     and the number of rows left in the table, with the transaction one
     read from a file holding an explicit commit.
hints:
  - 'The directive that pins the conflict behaviour for one body looks like a comment and goes on the first line of the body.'
  - 'Stacked diagnostics takes a list of assignments, and the plain form outside a handler reads the row count and the context.'
  - 'Every MySQL routine in a script needs the client delimiter directive around it, and the word deterministic because binary logging is on.'
  - 'The three words are fail, abort and rollback, and the rollback one makes the commit that follows it fail as well.'
solution: |
  cd /home/learner/lab/pl-other
  rm -f conflict.txt diag.txt mysql.txt sqlite.txt q.db
  psql -q -c "drop table if exists q_t3 cascade" 2>/dev/null
  psql -q -c "drop function if exists q_conflict(int)" -c "drop function if exists q_pragma(int)" -c "drop function if exists q_diag(int)" -c "drop function if exists q_rows(int)" -c "drop function if exists q_assert(int)" 2>/dev/null
  psql -q -c "create table q_t3 (id int primary key, name text, qty int check (qty >= 0))"
  psql -q -c "insert into q_t3 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  cat > qconf.sql <<'SQL1'
  create function q_conflict(qty int) returns bigint language plpgsql as $$
  begin
    return (select sum(qty) from q_t3);
  end;
  $$;
  create function q_pragma(qty int) returns bigint language plpgsql as $$
  #variable_conflict use_column
  begin
    return (select sum(qty) from q_t3);
  end;
  $$;
  SQL1
  psql -f qconf.sql > conflict.txt 2>&1
  psql -c "select q_conflict(10)" >> conflict.txt 2>&1
  echo "exit $?" >> conflict.txt
  psql -c "set plpgsql.variable_conflict = 'use_column'" -tAc "select q_conflict(10)" >> conflict.txt
  psql -c "set plpgsql.variable_conflict = 'use_variable'" -tAc "select q_conflict(10)" >> conflict.txt
  psql -tAc "select sum(qty) from q_t3" >> conflict.txt
  psql -c "set plpgsql.variable_conflict = 'use_variable'" -tAc "select q_pragma(10)" >> conflict.txt
  cat > qdiag.sql <<'SQL2'
  create function q_diag(i int) returns text language plpgsql as $$
  declare
    st  text;
    msg text;
    det text;
    cns text;
    tbl text;
    ctx text;
  begin
    begin
      insert into q_t3 values (i, 'new', -1);
      return 'inserted';
    exception
      when others then
        get stacked diagnostics
          st  = returned_sqlstate,
          msg = message_text,
          det = pg_exception_detail,
          cns = constraint_name,
          tbl = table_name,
          ctx = pg_exception_context;
        return st || E'\n' || msg || E'\n' || det || E'\n'
          || cns || ' on ' || tbl || E'\n' || ctx;
    end;
  end;
  $$;
  create function q_rows(lim int) returns text language plpgsql as $$
  declare
    n   int;
    ctx text;
  begin
    update q_t3 set name = name where qty < lim;
    get diagnostics n = row_count;
    get diagnostics ctx = pg_context;
    return n || E'\n' || ctx;
  end;
  $$;
  create function q_assert(q int) returns int language plpgsql as $$
  begin
    assert q > 0, 'the quantity must be positive';
    return q;
  end;
  $$;
  SQL2
  psql -f qdiag.sql > diag.txt 2>&1
  psql -tAc "select q_diag(7)" >> diag.txt
  psql -tAc "select q_rows(20)" >> diag.txt
  psql -c "select q_assert(0)" >> diag.txt 2>&1
  echo "exit $?" >> diag.txt
  psql -c "set plpgsql.check_asserts = off" -tAc "select q_assert(0)" >> diag.txt
  mysql learner -e "drop function if exists q_refuse; drop function if exists q_catch; drop function if exists q_exit; drop function if exists q_warn; drop procedure if exists q_inner; drop procedure if exists q_outer"
  cat > qm1.sql <<'SQL3'
  delimiter //
  create function q_bad(q int) returns int deterministic
  begin
    set @x = 1;
    declare g int;
    return q;
  end//
  delimiter ;
  SQL3
  mysql learner < qm1.sql > mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  cat > qm2.sql <<'SQL4'
  delimiter //
  create function q_refuse(q int) returns int deterministic
  begin
    if q < 0 then
      signal sqlstate '45000' set message_text = 'negative quantity', mysql_errno = 1644;
    end if;
    return q;
  end//
  create function q_warn(q int) returns int deterministic
  begin
    if q = 0 then
      signal sqlstate '01000' set message_text = 'a quantity of zero';
    end if;
    return q;
  end//
  create function q_catch(q int) returns varchar(60) deterministic
  begin
    declare st char(5);
    declare msg varchar(64);
    declare continue handler for sqlexception
    begin
      get diagnostics condition 1 st = returned_sqlstate, msg = message_text;
      set @caught = concat('caught ', st, ' ', msg);
    end;
    set @caught = null;
    set @r = q_refuse(q);
    if @caught is null then
      return concat('no failure, got ', @r);
    end if;
    return @caught;
  end//
  create function q_exit(q int) returns varchar(40) deterministic
  begin
    declare exit handler for sqlexception return 'gave up';
    set @r = q_refuse(q);
    return 'fine';
  end//
  create procedure q_inner(in q int)
  begin
    signal sqlstate '45000' set message_text = 'the inner one failed';
  end//
  create procedure q_outer(in q int)
  begin
    call q_inner(q);
  end//
  delimiter ;
  SQL4
  mysql learner < qm2.sql >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select routine_name, routine_type, is_deterministic, sql_data_access, security_type, routine_body from information_schema.routines where routine_schema = 'learner' and routine_name in ('q_refuse', 'q_outer') order by 1" >> mysql.txt
  mysql learner -e "select q_refuse(-3)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select q_catch(4), q_catch(-4), q_exit(-4)" >> mysql.txt
  mysql learner -NB -e "select q_warn(0); select @@warning_count" >> mysql.txt
  mysql learner -e "call q_outer(1)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  sqlite3 q.db "create function dbl(n) returns int as select n * 2" > sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  cat > qs1.sql <<'SQL5'
  create table s3 (id int primary key, q int);
  create table s4 (id int primary key, q int);
  create table s5 (id int primary key, q int);
  create trigger s3_fail before insert on s3
  begin
    select case when new.q < 0 then raise(fail, 'a failing row') end;
  end;
  create trigger s4_abort before insert on s4
  begin
    select case when new.q < 0 then raise(abort, 'an aborting row') end;
  end;
  create trigger s5_rollback before insert on s5
  begin
    select case when new.q < 0 then raise(rollback, 'the whole transaction') end;
  end;
  SQL5
  sqlite3 q.db < qs1.sql
  sqlite3 q.db "insert into s3 values (1, 5), (2, -1), (3, 7)" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 q.db "select count(*) from s3" >> sqlite.txt
  sqlite3 q.db "insert into s4 values (1, 5), (2, -1), (3, 7)" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 q.db "select count(*) from s4" >> sqlite.txt
  cat > qs2.sql <<'SQL6'
  begin;
  insert into s5 values (1, 5);
  insert into s5 values (2, -1);
  commit;
  SQL6
  sqlite3 q.db < qs2.sql >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 q.db "select count(*) from s5" >> sqlite.txt
checks:
  - name: "A variable and a column with the same name"
    run: cd /home/learner/lab/pl-other && test -s conflict.txt && cat conflict.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      ERROR:  column reference "qty" is ambiguous
      LINE 1: (select sum(qty) from q_t3)
                          ^
      DETAIL:  It could refer to either a PL/pgSQL variable or a table column.
      QUERY:  (select sum(qty) from q_t3)
      CONTEXT:  PL/pgSQL function q_conflict(integer) line 3 at RETURN
      exit 1
      SET
      80
      SET
      50
      80
      SET
      80
  - name: "Diagnostics, row counts and assertions"
    run: cd /home/learner/lab/pl-other && test -s diag.txt && cat diag.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      23514
      new row for relation "q_t3" violates check constraint "q_t3_qty_check"
      Failing row contains (7, new, -1).
      q_t3_qty_check on q_t3
      SQL statement "insert into q_t3 values (i, 'new', -1)"
      PL/pgSQL function q_diag(integer) line 11 at SQL statement
      3
      PL/pgSQL function q_rows(integer) line 8 at GET DIAGNOSTICS
      ERROR:  the quantity must be positive
      CONTEXT:  PL/pgSQL function q_assert(integer) line 3 at ASSERT
      exit 1
      SET
      0
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/pl-other && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1064 (42000) at line 2: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'declare g int;
        return q;
      end' at line 4
      exit 1
      exit 0
      q_outer	PROCEDURE	NO	CONTAINS SQL	DEFINER	SQL
      q_refuse	FUNCTION	YES	CONTAINS SQL	DEFINER	SQL
      ERROR 1644 (45000) at line 1: negative quantity
      exit 1
      no failure, got 4	caught 45000 negative quantity	gave up
      0
      0
      ERROR 1644 (45000) at line 1: the inner one failed
      exit 1
  - name: "The three ways a SQLite raise behaves"
    run: cd /home/learner/lab/pl-other && test -s sqlite.txt && cat sqlite.txt
    expect: |
      Error: in prepare, near "function": syntax error
        create function dbl(n) returns int as select n * 2
               ^--- error here
      exit 1
      Error: stepping, a failing row (19)
      exit 19
      1
      Error: stepping, an aborting row (19)
      exit 19
      0
      Runtime error near line 3: the whole transaction (19)
      Runtime error near line 4: cannot commit - no transaction is active
      exit 1
      0
```
