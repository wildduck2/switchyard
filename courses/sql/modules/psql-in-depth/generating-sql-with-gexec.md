---
id: generating-sql-with-gexec
title: "Generating SQL"
summary: "Write a query whose result is SQL, run it with the execute-result command, and know what happens when one of the generated statements fails."
minutes: 55
objectives:
  - "Run the result of a query as SQL, and say in what order the values are sent"
  - "Build a statement safely, with the format function rather than concatenation"
  - "Do the jobs there is no single statement for, such as one index per partition"
  - "Choose what happens when a generated statement fails, and see what was sent"
  - "Compare the client-side command with a server-side block, and with the other two engines"
---

There is a job that comes up every few weeks and has no statement of its
own. Grant a privilege on every table in a schema that does not have an
ALL form. Add a column to the eleven tables whose names start with the
same word. Build one index per partition, which cannot be done on the
parent. Reset every sequence. Drop everything in a schema. Each of these
is one statement repeated with a different name in it, and the names are
in the catalog, so the shortest way to write them is to write a query
whose result is the statements and then run that result.

psql has one command for the second half of that sentence. It sends the
query buffer, takes every value of every row that comes back, and runs
each one as a SQL statement. The first half is ordinary SQL over the
catalogs the module on [[the-catalogs]] describes, which means the whole job
is one query and one backslash command, and the parts that go wrong are
the parts where the generated text is not the text you meant.

This lesson is about both halves. The command itself has about six rules
and they are all measured below. Building the text is where the mistakes
live, and the answer is the format function rather than concatenation,
for exactly the reason the previous lesson gave about interpolating a
value into SQL by hand. The last third of the lesson is the comparison
worth having, because the same job can be done inside the server with a
block that loops, and the two are not interchangeable.

## The lab

One cluster on port 5960 with a database called shop and a schema called
app holding eight relations on purpose, since a listing is what the
generating queries read. There are three ordinary tables with sequences
behind their key columns, a table whose name was created with a capital
letter and a space in it, a log table the examples write into, and a
partitioned table with two partitions. There is also a schema called
arch for the things that get dropped, and a role called appro that
privileges are granted to.

```console runnable
$ psql -w -X -c "select current_database() as db, current_schemas(false) as path"
  db  |   path   
------+----------
 shop | {public}
(1 row)
```

```console runnable
$ psql -w -X -c "\dt app.*"
                  List of tables
 Schema |    Name    |       Type        |  Owner  
--------+------------+-------------------+---------
 app    | Odd Name   | table             | learner
 app    | customers  | table             | learner
 app    | gelog      | table             | learner
 app    | items      | table             | learner
 app    | orders     | table             | learner
 app    | sales      | partitioned table | learner
 app    | sales_2024 | table             | learner
 app    | sales_2025 | table             | learner
(8 rows)
```

Every psql invocation in this lesson passes the option that suppresses
the startup file, so the output here is the output anywhere.

## What the command does

The simplest query that generates SQL is one that selects a string. With
the execute-result command after it, the string is run.

```console runnable
$ printf '%s\n' "select 'select 1 as one'" '\gexec' | psql -w -X
 one 
-----
   1
(1 row)
```

The row that came back is not printed at all. What is printed is the
result of running it, a one-row table whose column is called one because
that is what the generated statement said. Compare the same query sent
with the ordinary go command, which prints the result instead of running
it.

```console runnable
$ printf '%s\n' "select 'select 1 as one'" '\g' | psql -w -X
    ?column?     
-----------------
 select 1 as one
(1 row)
```

That pair is the whole idea. One command treats the result as data and
the other treats it as code.

The values are used as they stand, so a value that is not SQL is a
syntax error from the server. A number is not SQL either, and the error
names it.

```console runnable
$ printf '%s\n' "select 1" '\gexec' | psql -w -X 2>&1
ERROR:  syntax error at or near "1"
LINE 1: 1
        ^
```

The command cannot be put in a statement option on the command line,
because that option takes either one statement or one backslash command
and not both. The backslash arrives at the server as part of the SQL and
the server says so, with a status of one.

```console runnable
$ psql -w -X -c "select 'select 1 as one' \gexec" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "\"
LINE 1: select 'select 1 as one' \gexec
                                 ^
exit 1
```

So every example here either pipes the two lines in or keeps them in a
file, which is what the previous lesson said about scripts anyway.

## Several statements

A row with two columns generates two statements, and they are sent left
to right.

```console runnable
$ printf '%s\n' "select 'select 1 as a', 'select 2 as b'" '\gexec' | psql -w -X
 a 
---
 1
(1 row)

 b 
---
 2
(1 row)
```

Three rows of one column generate three statements, sent in the order
the query returned them, which is the order the query asked for.

```console runnable
$ printf '%s\n' "select 'select ' || i || ' as n' from generate_series(1, 3) as i" '\gexec' | psql -w -X
 n 
---
 1
(1 row)

 n 
---
 2
(1 row)

 n 
---
 3
(1 row)
```

Both at once, and the question of what order the two dimensions are
visited in, which is worth settling rather than guessing. Two rows of
two columns generate four inserts into the log table, each carrying a
label that says where it came from.

```console runnable
$ printf '%s\n' "select format('insert into app.gelog (txt) values (%L)', a), format('insert into app.gelog (txt) values (%L)', b) from (values ('row one left', 'row one right'), ('row two left', 'row two right')) as v(a, b)" '\gexec' | psql -w -X
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
```

Reading the log back in key order answers it.

```console runnable
$ psql -w -X -c "select id, txt from app.gelog order by id"
 id |      txt      
----+---------------
  1 | row one left
  2 | row one right
  3 | row two left
  4 | row two right
(4 rows)
```

The order is the first row left to right, then the second row left to
right. That matters whenever the generated statements depend on each
other, which is most of the time once a statement creates something a
later one uses, and it means the order clause of the generating query is
the order the work happens in.

## Nothing to run

A query that returns no rows generates no statements. Nothing is sent,
nothing is printed, and the status is zero.

```console runnable
$ printf '%s\n' "select 'select 1 as one' where false" '\gexec' | psql -w -X > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ printf '%s\n' "select 'select 1 as one' where false" '\gexec' | psql -w -X 2>&1
```

That is the behaviour that makes the command safe to put in a script
that may have nothing to do tonight. A null value is treated the same
way, which is the one rule people do not guess.

```console runnable
$ printf '%s\n' "select null::text" '\gexec' | psql -w -X 2>&1; echo "exit $?"
exit 0
```

A null among real values is skipped and the others still run, which is
why a generating query can use a case expression that returns null for
the rows it has nothing to say about rather than filtering them out.

```console runnable
$ printf '%s\n' "select 'select 1 as one', null::text, 'select 2 as two'" '\gexec' | psql -w -X 2>&1
 one 
-----
   1
(1 row)

 two 
-----
   2
(1 row)
```

## What counts as a statement

The value is sent as SQL, so anything the server would reject is
rejected here, with the generated text printed under the error so there
is no doubt about what was sent.

```console runnable
$ printf '%s\n' "select 'hello'" '\gexec' | psql -w -X 2>&1; echo "exit $?"
ERROR:  syntax error at or near "hello"
LINE 1: hello
        ^
exit 0
```

Two statements in one value are both carried out, because what is sent
is one simple query and a simple query may hold several statements
separated by semicolons.

```console runnable
$ printf '%s\n' "select 'select 1 as a; select 2 as b'" '\gexec' | psql -w -X 2>&1
 a 
---
 1
(1 row)

 b 
---
 2
(1 row)
```

A backslash command in the generated text is not a backslash command.
The client has already finished reading the input by the time the value
exists, so the text goes to the server, which has no idea what it is.

```console runnable
$ printf '%s\n' "select '\echo hi'" '\gexec' | psql -w -X 2>&1 | head -3
ERROR:  syntax error at or near "\"
LINE 1: \echo hi
        ^
```

That is the rule to carry away from this section. What is generated is
SQL and only SQL, so a plan that involves generating a meta-command does
not work and there is no option that makes it work.

One more detail of the command, and the one that turns into an idiom. If
the generating query already ended with a semicolon it has already been
sent, so the result was printed as data, and the execute-result command
then finds the query buffer empty and re-sends the previous query, which
means the same query runs twice and its result is run the second time.

```console runnable
$ printf '%s\n' "select 'select 1 as one';" '\gexec' | psql -w -X 2>&1
    ?column?     
-----------------
 select 1 as one
(1 row)

 one 
-----
   1
(1 row)
```

That looks like a mistake and is the most useful thing in the lesson,
because it is the shape of looking before leaping. Send the generating
query with the ordinary go command, read the statements it produced with
your own eyes, and then type the execute-result command on its own line
to run exactly what you just read.

```console runnable
$ printf '%s\n' "select 'select 1 as one'" '\g' '\gexec' | psql -w -X 2>&1
    ?column?     
-----------------
 select 1 as one
(1 row)

 one 
-----
   1
(1 row)
```

The command takes no argument, and says so politely if it is given one
rather than refusing to work.

```console runnable
$ printf '%s\n' "select 'select 1 as one'" '\gexec foo' | psql -w -X 2>&1
\gexec: extra argument "foo" ignored
 one 
-----
   1
(1 row)
```

## The rest of the family

Every command in the family does something different with the same query
buffer, which is worth one reminder each. The expanded go command prints
the generated text one field per line, which is how to read a statement
that is longer than the terminal.

```console runnable
$ printf '%s\n' "select 'select 1 as one'" '\gx' | psql -w -X
-[ RECORD 1 ]-------------
?column? | select 1 as one
```

The describe command answers what type the generating query returns
without running anything, and a generating query should always come back
as text.

```console runnable
$ printf '%s\n' "select 'select 1 as one'" '\gdesc' | psql -w -X
  Column  | Type 
----------+------
 ?column? | text
(1 row)
```

## Building the text

The format function is the right tool and has three conversions that
matter. The first inserts an identifier, quoting it if it needs quoting.
The second inserts a string literal, quoting it always and doubling any
apostrophe inside it. The third inserts the text as it stands.

```console runnable
$ psql -w -X -c "select format('%I', 'Odd Name') as as_ident, format('%L', 'Odd Name') as as_literal, format('%s', 'Odd Name') as as_text"
  as_ident  | as_literal | as_text  
------------+------------+----------
 "Odd Name" | 'Odd Name' | Odd Name
(1 row)
```

The two older functions do the first two jobs on their own and are what
the format function calls underneath, with the identifier one leaving an
ordinary lower-case name alone and quoting anything else.

```console runnable
$ psql -w -X -c "select quote_ident('Odd Name') as odd, quote_ident('items') as plain, quote_literal('O''Brien') as lit"
    odd     | plain |    lit     
------------+-------+------------
 "Odd Name" | items | 'O''Brien'
(1 row)
```

There is a fourth way to get a name, and for tables it is the best one,
because a table's object identifier cast to the relation-name type and
then to text prints the name the way the server would have to read it,
schema-qualified when the schema is not on the search path and quoted
when the name needs quoting.

```console runnable
$ psql -w -X -tAc "select 'app.\"Odd Name\"'::regclass::text as qualified"
app."Odd Name"
```

Doing that for every relation in the schema gives the list the
generating queries are built from, with the odd name quoted and
everything else bare.

```console runnable
$ psql -w -X -c "select c.oid::regclass::text as named from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind in ('r', 'p') order by 1"
     named      
----------------
 app."Odd Name"
 app.customers
 app.gelog
 app.items
 app.orders
 app.sales
 app.sales_2024
 app.sales_2025
(8 rows)
```

Now the mistake. Using the plain conversion for a name produces text
that is not a statement, and the error is not obviously about quoting.

```console runnable
$ printf '%s\n' "select format('grant select on app.%s to appro', relname) from pg_class where relname = 'Odd Name'" '\gexec' | psql -w -X 2>&1
ERROR:  syntax error at or near "Name"
LINE 1: grant select on app.Odd Name to appro
                                ^
```

The identifier conversion is the fix and produces a statement that
works.

```console runnable
$ printf '%s\n' "select format('grant select on app.%I to appro', relname) from pg_class where relname = 'Odd Name'" '\gexec' | psql -w -X 2>&1
GRANT
```

The same mistake on a value is worse, because an apostrophe in the data
ends the literal early and the rest of the value is read as SQL, which
is the self-inflicted injection the previous lesson measured from the
other side.

```console runnable
$ printf '%s\n' "select format('insert into app.gelog (txt) values (''%s'')', 'O''Brien')" '\gexec' | psql -w -X 2>&1
ERROR:  syntax error at or near "Brien"
LINE 1: insert into app.gelog (txt) values ('O'Brien')
                                               ^
```

The literal conversion doubles the apostrophe and the statement is
correct.

```console runnable
$ printf '%s\n' "select format('insert into app.gelog (txt) values (%L)', 'O''Brien')" '\gexec' | psql -w -X 2>&1
INSERT 0 1
```

The rule is short. Use the identifier conversion or the relation-name
cast for anything that names an object, use the literal conversion for
anything that is a value, and never use the plain conversion for either.

## The jobs it is for

A grant on every table and partitioned table in the schema, generated
from the catalog, with the relation-name cast providing each name. The
module on roles and security is where these privileges come from.

```console runnable
$ printf '%s\n' "select format('grant select on %s to appro', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind in ('r', 'p') order by 1" '\gexec' | psql -w -X
GRANT
GRANT
GRANT
GRANT
GRANT
GRANT
GRANT
GRANT
```

Eight statements, eight grants, and the privilege can be read back.

```console runnable
$ psql -w -X -tAc "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind in ('r', 'p') and has_table_privilege('appro', c.oid, 'select')"
8
```

That particular job has a statement of its own, which is worth saying
plainly so the command is not used where the server already has an
answer.

```console runnable
$ psql -w -X -c "grant select on all tables in schema app to appro"
GRANT
```

The point of the generated version is the jobs with no such form.
Adding a column to a named set of tables is one, and the module on
[[changing-a-live-schema]] is about what each of those statements costs.

```console runnable
$ printf '%s\n' "select format('alter table %s add column touched_at timestamptz', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'r' and c.relname in ('items', 'orders', 'customers') order by 1" '\gexec' | psql -w -X
ALTER TABLE
ALTER TABLE
ALTER TABLE
```

```console runnable
$ psql -w -X -tAc "select count(*) from information_schema.columns where table_schema = 'app' and column_name = 'touched_at'"
3
```

One index per partition is the clearest case, because the parent form
exists but the concurrent form of it does not, so a partitioned table
with four hundred partitions is four hundred statements and there is no
other way to write them. The module on [[large-tables]] is where
partitioning is covered.

```console runnable
$ printf '%s\n' "select format('create index concurrently %I on %s (sold_on)', 'ix_' || c.relname, c.oid::regclass) from pg_class c where c.relispartition order by 1" '\gexec' | psql -w -X
CREATE INDEX
CREATE INDEX
```

```console runnable
$ psql -w -X -c "select indexrelid::regclass as index_name, indrelid::regclass as on_table from pg_index where indrelid::regclass::text like 'app.sales_%' order by 1"
    index_name     |    on_table    
-------------------+----------------
 app.ix_sales_2024 | app.sales_2024
 app.ix_sales_2025 | app.sales_2025
(2 rows)
```

And because each generated statement is sent on its own with autocommit
on, the concurrent form works here and would not work inside a
transaction, which is the second half of why the command suits this job.

```console runnable
$ printf '%s\n' 'begin;' "select format('create index concurrently %I on %s (price)', 'ix_items_price', 'app.items'::regclass)" '\gexec' 'commit;' | psql -w -X 2>&1
BEGIN
ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
ROLLBACK
```

The same is true of a vacuum, which cannot run inside a transaction
either and is a statement people very often want one of per table. The
module on [[mvcc-and-vacuum]] is the long version.

```console runnable
$ printf '%s\n' "select format('vacuum analyze %s', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'r' and c.relname in ('items', 'orders') order by 1" '\gexec' | psql -w -X
VACUUM
VACUUM
```

```console runnable
$ printf '%s\n' 'begin;' "select format('vacuum analyze %s', 'app.items'::regclass)" '\gexec' 'commit;' | psql -w -X 2>&1
BEGIN
ERROR:  VACUUM cannot run inside a transaction block
ROLLBACK
```

A generated statement that returns rows has its rows printed, which is
easy to forget when the statement is a function call. Resetting every
sequence in the schema prints four one-row tables.

```console runnable
$ printf '%s\n' "select format('select setval(%L, 1, false)', c.oid::regclass::text) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'S' order by 1" '\gexec' | psql -w -X
 setval 
--------
      1
(1 row)

 setval 
--------
      1
(1 row)

 setval 
--------
      1
(1 row)

 setval 
--------
      1
(1 row)
```

Dropping everything in a schema is the job that makes people nervous and
is the best argument for reading the statements before running them.
Two tables in the archive schema, a generated drop for each, and the
schema is empty.

```console runnable
$ psql -w -X -q -c "create table arch.a (id int)" -c "create table arch.b (id int)"
```

```console runnable
$ printf '%s\n' "select format('drop table %s', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'arch' and c.relkind = 'r' order by 1" '\gexec' | psql -w -X
DROP TABLE
DROP TABLE
```

```console runnable
$ psql -w -X -tAc "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'arch'"
0
```

The last one is the job nobody thinks of until an audit asks for it,
which is putting the same comment on a set of tables, and it also shows
the literal conversion doing its job on a value with a space in it.

```console runnable
$ printf '%s\n' "select format('comment on table %s is %L', c.oid::regclass, 'loaded by the nightly job') from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'r' and c.relname in ('items', 'orders') order by 1" '\gexec' | psql -w -X
COMMENT
COMMENT
```

```console runnable
$ psql -w -X -c "select c.relname, obj_description(c.oid, 'pg_class') as comment from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relname in ('items', 'orders', 'customers') order by 1"
  relname  |          comment          
-----------+---------------------------
 customers | 
 items     | loaded by the nightly job
 orders    | loaded by the nightly job
(3 rows)
```

## When one of them fails

Three generated inserts of which the middle one names a table that does
not exist, run three ways, with the log table emptied before each run so
the count afterwards says what was applied. The default first.

```console runnable
$ psql -w -X -q -c "truncate app.gelog"
```

```console runnable
$ printf '%s\n' "select s from (values ('insert into app.gelog (txt) values (''first'')'), ('insert into app.nosuch (txt) values (''second'')'), ('insert into app.gelog (txt) values (''third'')')) as v(s)" '\gexec' | psql -w -X 2>&1
INSERT 0 1
ERROR:  relation "app.nosuch" does not exist
LINE 1: insert into app.nosuch (txt) values ('second')
                    ^
INSERT 0 1
```

```console runnable
$ psql -w -X -tAc "select count(*) from app.gelog"
2
```

The first and third were applied and the second was reported, which is
the ordinary psql behaviour from the previous lesson arriving here
unchanged, since each generated statement is sent the way any other
statement is. Two rows in the log and an exit status of zero, so a
shell that ran this would not know anything went wrong.

The stop-on-error variable stops at the failure, and because each
statement committed as it went, the first one is still there.

```console runnable
$ psql -w -X -q -c "truncate app.gelog"
```

```console runnable
$ printf '%s\n' "select s from (values ('insert into app.gelog (txt) values (''first'')'), ('insert into app.nosuch (txt) values (''second'')'), ('insert into app.gelog (txt) values (''third'')')) as v(s)" '\gexec' | psql -w -X -v ON_ERROR_STOP=1 > /dev/null 2>&1; echo "exit $?"
exit 3
```

```console runnable
$ psql -w -X -tAc "select count(*) from app.gelog"
1
```

One row and a status of three. Half the work is done, which for a
generated drop or a generated grant is usually worse than none.

Wrapping the whole thing in one transaction is the version to use when
the statements belong together. Nothing is applied and the status still
says what happened.

```console runnable
$ psql -w -X -q -c "truncate app.gelog"
```

```console runnable
$ printf '%s\n' "select s from (values ('insert into app.gelog (txt) values (''first'')'), ('insert into app.nosuch (txt) values (''second'')'), ('insert into app.gelog (txt) values (''third'')')) as v(s)" '\gexec' | psql -w -X -q --single-transaction -v ON_ERROR_STOP=1 > /dev/null 2>&1; echo "exit $?"
exit 3
```

```console runnable
$ psql -w -X -tAc "select count(*) from app.gelog"
0
```

That combination is the one to write in anything that runs unattended,
with the caveat the previous section measured, which is that the
statements that cannot run inside a transaction cannot be used this way.
A generated migration is therefore either all-or-nothing or concurrent,
and never both. The module on [[migrations]] is where that choice belongs.

## Seeing what it sent

The echo variable makes the client print each statement before sending
it, and the generated statements count as statements, so both the
generating query and everything it produced appear.

```console runnable
$ printf '%s\n' '\set ECHO queries' "select 'select 1 as one'" '\gexec' | psql -w -X
select 'select 1 as one'
select 1 as one
 one 
-----
   1
(1 row)
```

Its other value adds the input lines, which includes the backslash
command itself, and is what to use when the question is what the script
did rather than what SQL ran.

```console runnable
$ printf '%s\n' '\set ECHO all' "select 'select 1 as one'" '\gexec' | psql -w -X
select 'select 1 as one'
\gexec
select 1 as one
 one 
-----
   1
(1 row)
```

The same thing from the command line, which is the option to add to any
script that generates SQL, because the only record of what was run is
otherwise the server log.

```console runnable
$ printf '%s\n' "select 'select 1 as one'" '\gexec' | psql -w -X -e
select 'select 1 as one'
select 1 as one
 one 
-----
   1
(1 row)
```

In a file it is the same two lines, the query and the command, and the
file is the right place for anything that will be run more than once.

```console runnable
$ printf '%s\n' "select format('grant insert on %s to appro', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'r' and c.relname = 'items'" > gen.sql
```

```console runnable
$ printf '%s\n' '\gexec' >> gen.sql
```

```console runnable
$ cat gen.sql
select format('grant insert on %s to appro', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'r' and c.relname = 'items'
\gexec
```

```console runnable
$ psql -w -X -f gen.sql
GRANT
```

## The same job in the server

Everything above can also be done inside the server, by a block that
loops over the same query and executes a statement per row, with the
format function doing the same work in the same way. The module on
[[functions-and-procedures]] is where this language is covered.

```console runnable
$ psql -w -X -c "do 'declare r record; begin for r in select c.oid::regclass as t from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = ''app'' and c.relkind = ''r'' loop execute format(''grant update on %s to appro'', r.t); end loop; end'"
DO
```

```console runnable
$ psql -w -X -tAc "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' and c.relkind = 'r' and has_table_privilege('appro', c.oid, 'update')"
7
```

Seven tables, seven grants, and no sign of any of it on the way past.
The two approaches differ in four ways that decide which one to reach
for.

The first is the one that stops the block being an option at all for
some jobs. A statement that cannot run inside a transaction cannot be
executed from a block either, because a block is part of the statement
that called it, and the message says so in those words rather than
talking about transactions.

```console runnable
$ psql -w -X -c "do 'begin execute ''vacuum app.items''; end'" 2>&1
ERROR:  VACUUM cannot be executed from a function
CONTEXT:  SQL statement "vacuum app.items"
PL/pgSQL function inline_code_block line 1 at EXECUTE
```

```console runnable
$ psql -w -X -c "do 'begin execute ''create index concurrently ix_nope on app.items (price)''; end'" 2>&1
ERROR:  CREATE INDEX CONCURRENTLY cannot be executed from a function
CONTEXT:  SQL statement "create index concurrently ix_nope on app.items (price)"
PL/pgSQL function inline_code_block line 1 at EXECUTE
```

The same block has no trouble with the statements that can run in a
transaction, which is most of them.

```console runnable
$ psql -w -X -c "do 'begin execute format(''comment on table %s is %L'', ''app.customers''::regclass, ''written by a block''); end'"
DO
```

```console runnable
$ psql -w -X -tAc "select obj_description('app.customers'::regclass, 'pg_class')"
written by a block
```

The second difference is that a block is one transaction, so a failure
part way through undoes everything, which is sometimes exactly right and
is not a choice you have.

The third is visibility, and it is the one that catches people. The
statements a generated run sends are real statements and are logged
like any other, which the module on [[roles-and-security]] measured from the
auditing side. With statement logging turned on for the session, the
generated comment is in the log, in full, as text.

```console runnable
$ printf '%s\n' "set log_statement = 'all';" "select format('comment on table %s is %L', 'app.items'::regclass, 'from gexec')" '\gexec' | psql -w -X -q
```

```console runnable
$ grep -c "comment on table app.items is 'from gexec'" pg.log
1
```

The same job done by a block puts the block in the log and nothing else.
The statement the block executed was never sent by a client, so a grep
for it finds nothing and the exit status of the grep says so.

```console runnable
$ psql -w -X -q -c "set log_statement = 'all'" -c "do 'begin execute format(''comment on table %s is %L'', ''app.items''::regclass, ''from a block''); end'"
```

```console runnable
$ grep -c "comment on table app.items is 'from a block'" pg.log; echo "exit $?"
0
exit 1
```

The fourth difference is the one from the top of the lesson, which is
that a generated run can be read before it is run and a block cannot.
The block decides what to do while it is doing it.

So the division is not about taste. A job that must be one transaction
belongs in a block. A job that holds a statement no transaction may
contain, or that somebody should read before it runs, or that has to
appear in the log, belongs in a generated run.

## The same job in MySQL

MySQL has no client command like this, so the first half of the job is
the same and the second half is a pipe. A query that produces statements
is an ordinary query, and with the headerless batch options its output
is exactly the text of the statements.

```console runnable
$ mysql -NB shopge -e "select concat('select count(*) as n from ', table_name, ';') as s from information_schema.tables where table_schema = 'shopge' order by table_name"
select count(*) as n from customers;
select count(*) as n from gelog;
select count(*) as n from items;
select count(*) as n from orders;
```

Sending that text back into the client runs it, which is the MySQL
idiom and reads as a pipeline from the client to itself.

```console runnable
$ mysql -NB shopge -e "select concat('select count(*) as n from ', table_name, ';') as s from information_schema.tables where table_schema = 'shopge' order by table_name" | mysql -t shopge
+---+
| n |
+---+
| 2 |
+---+
+---+
| n |
+---+
| 0 |
+---+
+---+
| n |
+---+
| 3 |
+---+
+---+
| n |
+---+
| 2 |
+---+
```

Inside the server there are prepared statements, which can build one
statement from a query and run it without the text ever reaching the
client. The whole thing has to be one invocation, because a user
variable belongs to the session and two statement options are two
statements with nothing between them.

```console runnable
$ mysql -t shopge -e "set @s = (select concat('select count(*) as n from ', table_name) from information_schema.tables where table_schema = 'shopge' and table_name = 'items'); prepare st from @s; execute st; deallocate prepare st;"
+---+
| n |
+---+
| 3 |
+---+
```

That mechanism takes one statement and not a list, so the obvious trick
of gluing the generated statements together and preparing the result is
refused, with the error naming the second statement as the unexpected
part.

```console runnable
$ mysql -t shopge -e "set @s = (select group_concat(concat('select count(*) from ', table_name) separator '; ') from information_schema.tables where table_schema = 'shopge'); prepare st from @s;" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'select count(*) from gelog; select count(*) from items; select count(*) from ord' at line 1
```

The quoting functions exist too, with one for literals that escapes the
apostrophe with a backslash in the MySQL way, and with identifiers
quoted by the backtick, which has no function of its own so it is
concatenated by hand.

```console runnable
$ mysql -t shopge -e "select quote('O''Brien') as as_literal, concat(char(96), 'Odd Name', char(96)) as as_ident"
+------------+------------+
| as_literal | as_ident   |
+------------+------------+
| 'O\'Brien' | `Odd Name` |
+------------+------------+
```

A real job through the pipeline, adding a column to every table in the
database and counting the columns afterwards.

```console runnable
$ mysql -NB shopge -e "select concat('alter table ', table_name, ' add column touched_at datetime null;') as s from information_schema.tables where table_schema = 'shopge' order by table_name" | mysql shopge
```

```console runnable
$ mysql -NB shopge -e "select count(*) as n from information_schema.columns where table_schema = 'shopge' and column_name = 'touched_at'"
4
```

And the server-side form for a statement per row, which is a procedure
with a cursor over the same catalog query, preparing and executing a
statement for each name and dropping it again. The delimiter commands
around it are the client feature the first lesson of this module
measured, and they are needed because the body holds semicolons.

```console runnable
$ cat proc.sql
delimiter //
create procedure genall()
begin
  declare done int default 0;
  declare t varchar(64);
  declare cur cursor for select table_name from information_schema.tables where table_schema = 'shopge' and table_name <> 'gelog' order by table_name;
  declare continue handler for not found set done = 1;
  open cur;
  each_table: loop
    fetch cur into t;
    if done = 1 then leave each_table; end if;
    set @s = concat('insert into gelog (txt) values (', quote(concat('saw ', t)), ')');
    prepare st from @s;
    execute st;
    deallocate prepare st;
  end loop;
  close cur;
end//
delimiter ;
```

```console runnable
$ mysql shopge < proc.sql
```

```console runnable
$ mysql -t shopge -e "call genall()"
```

```console runnable
$ mysql -t shopge -e "select txt from gelog order by id"
+---------------+
| txt           |
+---------------+
| saw customers |
| saw items     |
| saw orders    |
+---------------+
```

Three rows for three tables, with the fourth excluded by the cursor
because it is the log table itself. That is the shape to copy for a job
that really has to run inside MySQL, and the pipeline is the shape to
copy for everything else.

## And in SQLite

SQLite has no dynamic SQL at all, which is worth measuring once because
it is the thing people look for first. There is no execute statement in
the grammar and the error points at the word.

```console runnable
$ sqlite3 shop.db "execute 'select 1';" 2>&1; echo "exit $?"
Error: in prepare, near "execute": syntax error
  execute 'select 1';
  ^--- error here
exit 1
```

So the only way is the client one, and it reads the same as the MySQL
pipeline. A query over the schema table produces the statements.

```console runnable
$ sqlite3 shop.db "select 'select count(*) as n from ' || name || ';' from sqlite_master where type = 'table' order by name"
select count(*) as n from customers;
select count(*) as n from items;
select count(*) as n from orders;
```

Feeding them back to the shell runs them.

```console runnable
$ sqlite3 shop.db "select 'select count(*) as n from ' || name || ';' from sqlite_master where type = 'table' order by name" | sqlite3 shop.db
2
3
2
```

The quoting functions are there under different names. The literal one
is the same word as in MySQL and doubles the apostrophe the standard
way, and the identifier one is a conversion in the printf function
which doubles an internal double quote and leaves the surrounding pair
for you to write.

```console runnable
$ sqlite3 shop.db "select printf('%w', 'Odd Name') as plain, printf('%w', 'Odd ' || char(34) || 'Name') as doubled, quote('O''Brien') as as_literal"
Odd Name|Odd ""Name|'O''Brien'
```

The shell also has the two commands that make a generated file, which is
the closest thing to the psql command in this lesson, because the output
command writes the statements to a file and the read command runs it,
and both can be given as arguments to one invocation.

```console runnable
$ sqlite3 shop.db ".mode list" ".output gen2.sql" "select 'alter table ' || name || ' add column touched_at text;' from sqlite_master where type = 'table' order by name;" ".output" ".read gen2.sql"
```

```console runnable
$ cat gen2.sql
alter table customers add column touched_at text;
alter table items add column touched_at text;
alter table orders add column touched_at text;
```

```console runnable
$ sqlite3 shop.db "select count(*) as n from pragma_table_info('items') where name = 'touched_at'"
1
```

That pair is worth knowing for a different reason than tidiness, since
the file it leaves behind is a record of exactly what was run, which is
the thing the psql command does not give you unless the echo option was
on.

## What to remember

The execute-result command sends the query buffer and then runs every
value of every row of the result as SQL, so a query that produces
statements becomes the statements it produced.

The values are visited first row by row and inside a row left to right,
so the order clause of the generating query is the order the work
happens in.

A result with no rows runs nothing and a null value is skipped, which is
what makes a generated run safe to leave in a script with nothing to do.

What is generated is SQL only, so a generated backslash command reaches
the server and is a syntax error there.

The command takes no argument and cannot be mixed with SQL in a
statement option, so a generated run lives in a pipe or in a file.

If the generating query ended with a semicolon it has already run, and
the command then re-sends it, which is how to look at the statements
with the go command and then run exactly those statements.

Build the text with the format function, using the identifier
conversion for names and the literal conversion for values, because the
plain conversion produces broken SQL the moment a name needs quoting or
a value holds an apostrophe.

A table's object identifier cast to the relation-name type and then to
text gives a name that is schema-qualified and quoted exactly as much as
it needs to be.

The jobs this is for are the ones with no ALL form, such as one index
per partition, a vacuum per table, a reset per sequence, or the same
comment on a set of tables.

Each generated statement is sent on its own with autocommit on, so the
statements that refuse to run inside a transaction work here and will
not work under the single-transaction option.

A generated statement that fails behaves like any other statement in a
script, so the default carries on and leaves half the work applied, and
the stop-on-error variable with the single-transaction option is the
combination for unattended work.

The echo variable or its command line option is the only record of what
a generated run sent, short of the server log.

A block inside the server does the same job in one transaction and
without being readable first, and cannot execute the statements that
refuse a transaction.

The statements a generated run sends appear in the server log in full
while the statements a block executes do not, which decides the question
whenever an audit has to see them.

MySQL does the same job by piping a query result back into the client,
or inside the server with a prepared statement for one statement and a
cursor in a procedure for a statement per row.

SQLite has no dynamic SQL in the language, so the generated statements
go through a pipe or through the output and read commands of the shell,
which leaves a file saying what was run.

```quiz
id: ge-q1
question: A query returning two rows of one text column is sent with the execute-result command. What does psql do?
options:
  - text: It runs each of the two values as a SQL statement and prints their results, not the values
    correct: true
    explain: The result of the generating query is treated as code rather than data, which is the whole difference between this command and the ordinary one. The two rows that came back are never printed at all.
  - text: It prints the two values and then runs them
    why: Printing them is what the ordinary go command does. This command prints only what the generated statements returned.
  - text: It runs the first value and ignores the rest
    why: Every value of every row is run, which is what makes one query able to do a job per table.
  - text: It refuses the query because a statement cannot be generated at run time
    why: Generating statements at run time is exactly what the command is for.
```

```quiz
id: ge-q2
question: The generating query returns two rows of two columns, so four statements. In what order are they sent?
options:
  - text: The first row left to right, then the second row left to right
    correct: true
    explain: Rows are visited in the order the query returned them and the columns of a row left to right, so the order clause of the generating query is the order the work happens in, which matters as soon as one generated statement depends on another.
  - text: The first column top to bottom, then the second column top to bottom
    why: Columns are not visited as columns. A row is finished before the next row starts.
  - text: In no defined order, since a result set is a set
    why: The order is defined and measurable, and the generating query can choose it.
  - text: All four at once, as one multi-statement query
    why: Each value is sent as its own statement, which is why each one commits by itself.
```

```quiz
id: ge-q3
question: The generating query returns one row whose three columns are a statement, a null, and another statement. What happens?
options:
  - text: The two statements run and the null is skipped
    correct: true
    explain: A null generates nothing, which is useful rather than a quirk, since a generating query can return null for the rows it has nothing to say about instead of filtering them out. A result with no rows at all behaves the same way and exits zero.
  - text: The two statements run and the null raises an error
    why: Nothing is raised. The null is simply not sent.
  - text: The command stops at the null and the second statement never runs
    why: Skipping is not stopping. The statements after the null are still sent.
  - text: The null is sent as the word null and the server rejects it
    why: The value is not converted to text and sent. A null field produces no command at all.
```

```quiz
id: ge-q4
question: A generating query produces the text of a backslash command. What happens when it is run?
options:
  - text: The text is sent to the server as SQL and the server reports a syntax error at the backslash
    correct: true
    explain: By the time the value exists the client has finished reading its input, so there is nothing left to interpret a meta-command. What is generated is SQL and only SQL, and no option changes that.
  - text: The client carries out the meta-command as if it had been typed
    why: The client reads meta-commands from its input, not from query results.
  - text: The client skips it silently, the way it skips a null
    why: Nulls are skipped. A non-null value is always sent.
  - text: The command refuses to run and reports that the text is not SQL
    why: The client does not inspect the text at all. The server is what rejects it.
```

```quiz
id: ge-q5
question: The generating query was typed with a semicolon on the end, so it has already run and printed its result. What does typing the execute-result command on the next line do?
options:
  - text: It finds the query buffer empty, re-sends the previous query, and runs its result
    correct: true
    explain: That is the look-before-you-leap idiom. Send the generating query with the ordinary go command, read the statements it produced, then type the execute-result command on its own line to run exactly what you just read.
  - text: Nothing, because the buffer is empty
    why: An empty buffer makes this command re-send the previous query, as the go command does.
  - text: It runs the statements that were printed, without sending the generating query again
    why: The client did not keep the result. It keeps the query, and runs it a second time.
  - text: It reports an error about there being no query to execute
    why: There is no such error. The previous query is the query.
```

```quiz
id: ge-q6
question: A generated statement has to name a table that was created with a capital letter and a space in its name, and has to carry a value holding an apostrophe. Which conversions of the format function are right?
options:
  - text: The identifier conversion for the name and the literal conversion for the value
    correct: true
    explain: The identifier conversion adds double quotes when the name needs them, and the literal conversion adds single quotes and doubles any apostrophe inside the value. The relation-name cast is an alternative for the name and also schema-qualifies it.
  - text: The plain conversion for both, since the text is already correct
    why: The plain conversion produces a statement that breaks on the space in the name and ends the literal early at the apostrophe.
  - text: The literal conversion for the name and the identifier conversion for the value
    why: That is the pair the wrong way round, and gives a statement that looks for a table whose name is a string.
  - text: The identifier conversion for both, since both are quoted
    why: An identifier conversion on a value produces a double-quoted identifier, and the server then looks for a column with that name.
```

```quiz
id: ge-q7
question: The same work can be done by a generated run or by a block inside the server that loops and executes. Which difference is real?
options:
  - text: A generated run can send a statement that refuses to run inside a transaction, such as the concurrent index form, and a block cannot
    correct: true
    explain: Each generated statement is sent on its own with autocommit on, while a block is part of the statement that called it, so the server refuses those statements with a message about not being executable from a function. It is also why a generated run of them cannot use the single-transaction option.
  - text: Neither can send such a statement, since both run inside a transaction
    why: A generated run has no transaction around it unless one is asked for, which is what makes the concurrent form work.
  - text: Both can, since the restriction is about functions rather than blocks
    why: A block is executed the same way a function body is, and the refusal names exactly that.
  - text: A block can and a generated run cannot, since the server has more freedom than the client
    why: It is the other way round. The client sends statements the block cannot execute.
```

```quiz
id: ge-q8
question: One of several generated statements fails. Which pairing of setting and outcome is right?
options:
  - text: By default the rest still run and the status is zero, with the stop-on-error variable the run stops with status three, and with the single-transaction option as well nothing is applied
    correct: true
    explain: Generated statements are ordinary statements, so the three answers of the previous lesson apply unchanged. Half-applied work is the default, which for a generated grant or a generated drop is usually the worst of the three.
  - text: By default the run stops at the failure, and the stop-on-error variable makes it carry on
    why: That is the pairing the other way round, and the default in MySQL rather than in psql.
  - text: By default everything is rolled back, since the generated statements are one unit
    why: Each generated statement is sent on its own and commits by itself unless a transaction was asked for.
  - text: The status is three in all three cases, since a statement failed
    why: The status is zero unless the stop-on-error variable was set, which is why a shell that only checks the status learns nothing.
```

```quiz
id: ge-q9
question: How is the same job done in the other two engines?
options:
  - text: In both by piping a query result back into the client, and in MySQL also by a prepared statement in the server for one statement or a cursor in a procedure for a statement per row
    correct: true
    explain: Neither client has a command like this one, so the generating query is the same and the running of it is a pipe. SQLite has no dynamic SQL in the language at all, so the pipe or a generated file is the only way.
  - text: In MySQL with the same backslash command, and in SQLite with a dot-command of the same name
    why: Neither client has such a command. The MySQL one has no listing commands either, for the same reason.
  - text: In both by a prepared statement in the server
    why: SQLite has no execute statement at all, which the lesson measures.
  - text: In neither, since generating SQL requires a client that can run a result
    why: A pipe runs a result perfectly well, which is how both engines do it.
```

```task
id: ge-generate
title: Statements from the catalog
folder: /home/learner/lab/ge-generate
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ge-generate
  rm -f /home/learner/lab/ge-generate/names.txt /home/learner/lab/ge-generate/grants.txt /home/learner/lab/ge-generate/added.txt /home/learner/lab/ge-generate/broken.txt
goal: |
  Build a cluster on port 6054 whose socket lives in the task folder. Create a schema called s holding four tables, called items, orders, customers and one created as Odd Name with a capital letter and a space in it, each with an integer primary key. Create a role called r1 that cannot log in.

  Then produce four files:

  1. `names.txt` -- the name of every ordinary table in s as the relation-name cast prints it, one per line, in order
  2. `grants.txt` -- the number of those tables on which r1 holds select, after a generated run has granted it on each of them
  3. `added.txt` -- the number of columns called touched_at in s, after a generated run has added one to each table
  4. `broken.txt` -- the first line of the error you get when the plain conversion of the format function is used for the odd name instead of the identifier conversion
hints:
  - 'The relation-name cast is an object identifier cast to regclass and then to text, which quotes the name only when it has to.'
  - 'A generated run is two lines fed to psql, the generating query and then the execute-result command on its own line.'
  - 'Whether a role holds a privilege is a question for the function that asks about table privileges, not for the access list.'
  - 'The error goes to standard error, so it has to be redirected before it can be cut down to one line.'
solution: |
  cd /home/learner/lab/ge-generate
  rm -f names.txt grants.txt added.txt broken.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6054" "unix_socket_directories = '/home/learner/lab/ge-generate'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ge-generate
  export PGPORT=6054
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create role r1 nologin"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null)"
  psql -w -X -q -c "create table s.orders (id int primary key, qty int not null)"
  psql -w -X -q -c "create table s.customers (id int primary key, name text not null)"
  psql -w -X -q -c 'create table s."Odd Name" (id int primary key)'
  psql -w -X -tAc "select c.oid::regclass::text from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 's' and c.relkind = 'r' order by 1" > names.txt
  printf '%s\n' "select format('grant select on %s to r1', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 's' and c.relkind = 'r' order by 1" '\gexec' | psql -w -X -q
  psql -w -X -tAc "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 's' and c.relkind = 'r' and has_table_privilege('r1', c.oid, 'select')" > grants.txt
  printf '%s\n' "select format('alter table %s add column touched_at timestamptz', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 's' and c.relkind = 'r' order by 1" '\gexec' | psql -w -X -q
  psql -w -X -tAc "select count(*) from information_schema.columns where table_schema = 's' and column_name = 'touched_at'" > added.txt
  printf '%s\n' "select format('grant select on s.%s to r1', relname) from pg_class where relname = 'Odd Name'" '\gexec' | psql -w -X 2>&1 | head -1 > broken.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The four names as the cast prints them"
    run: cd /home/learner/lab/ge-generate && test -s names.txt && cat names.txt
    expect: |
      s."Odd Name"
      s.customers
      s.items
      s.orders
  - name: "A grant on each of the four"
    run: cd /home/learner/lab/ge-generate && test -s grants.txt && cat grants.txt
    expect: |
      4
  - name: "A column added to each of the four"
    run: cd /home/learner/lab/ge-generate && test -s added.txt && cat added.txt
    expect: |
      4
  - name: "The plain conversion broke the statement"
    run: cd /home/learner/lab/ge-generate && test -s broken.txt && cat broken.txt
    expect: |
      ERROR:  syntax error at or near "Name"
```

```task
id: ge-failures
title: When a generated statement fails
folder: /home/learner/lab/ge-failures
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ge-failures
  rm -f /home/learner/lab/ge-failures/plain.txt /home/learner/lab/ge-failures/stop.txt /home/learner/lab/ge-failures/both.txt /home/learner/lab/ge-failures/concurrent.txt
goal: |
  Build a cluster on port 6055 whose socket lives in the task folder, with a schema called s holding a table called log with one not-null text column, and a table called items with an integer primary key and a not-null numeric price holding two rows.

  Write a generating query that produces three inserts into the log table, the second of which names a table that does not exist. Run it three ways, emptying the log table before each run, and produce three files of two lines each, the exit status of the run and the row count afterwards:

  1. `plain.txt` -- the run with nothing set
  2. `stop.txt` -- the run with the stop-on-error variable set on the command line
  3. `both.txt` -- the run with that variable and the single-transaction option

  Then produce one more file:

  4. `concurrent.txt` -- the line beginning with the word ERROR from a generated concurrent index on the items table that was wrapped in a transaction
hints:
  - 'A values list of three strings is the shortest generating query that does not need a catalog.'
  - 'A statement string inside a SQL string literal needs its own apostrophes doubled.'
  - 'The exit status has to be read immediately after the run, so send the output to the bin and echo the status on the same line.'
  - 'The transaction around the last run is a begin line and a commit line in the same pipeline as the generating query.'
solution: |
  cd /home/learner/lab/ge-failures
  rm -f plain.txt stop.txt both.txt concurrent.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6055" "unix_socket_directories = '/home/learner/lab/ge-failures'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ge-failures
  export PGPORT=6055
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.log (txt text not null)"
  psql -w -X -q -c "create table s.items (id int primary key, price numeric(10,2) not null)"
  psql -w -X -q -c "insert into s.items values (1, 4.50), (2, 19.00)"
  psql -w -X -q -c "truncate s.log"
  printf '%s\n' "select s from (values ('insert into s.log (txt) values (''first'')'), ('insert into s.nosuch (txt) values (''second'')'), ('insert into s.log (txt) values (''third'')')) as v(s)" '\gexec' | psql -w -X -q > /dev/null 2>&1; echo "$?" > plain.txt
  psql -w -X -tAc "select count(*) from s.log" >> plain.txt
  psql -w -X -q -c "truncate s.log"
  printf '%s\n' "select s from (values ('insert into s.log (txt) values (''first'')'), ('insert into s.nosuch (txt) values (''second'')'), ('insert into s.log (txt) values (''third'')')) as v(s)" '\gexec' | psql -w -X -q -v ON_ERROR_STOP=1 > /dev/null 2>&1; echo "$?" > stop.txt
  psql -w -X -tAc "select count(*) from s.log" >> stop.txt
  psql -w -X -q -c "truncate s.log"
  printf '%s\n' "select s from (values ('insert into s.log (txt) values (''first'')'), ('insert into s.nosuch (txt) values (''second'')'), ('insert into s.log (txt) values (''third'')')) as v(s)" '\gexec' | psql -w -X -q --single-transaction -v ON_ERROR_STOP=1 > /dev/null 2>&1; echo "$?" > both.txt
  psql -w -X -tAc "select count(*) from s.log" >> both.txt
  printf '%s\n' 'begin;' "select format('create index concurrently %I on %s (price)', 'ix_items_price', 's.items'::regclass)" '\gexec' 'commit;' | psql -w -X 2>&1 | grep "^ERROR" > concurrent.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The default left half the work applied"
    run: cd /home/learner/lab/ge-failures && test -s plain.txt && cat plain.txt
    expect: |
      0
      2
  - name: "Stopping left one row and said so"
    run: cd /home/learner/lab/ge-failures && test -s stop.txt && cat stop.txt
    expect: |
      3
      1
  - name: "One transaction applied nothing"
    run: cd /home/learner/lab/ge-failures && test -s both.txt && cat both.txt
    expect: |
      3
      0
  - name: "The concurrent form refuses a transaction"
    run: cd /home/learner/lab/ge-failures && test -s concurrent.txt && cat concurrent.txt
    expect: |
      ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
```

```task
id: ge-clients
title: The same generated job in three clients
folder: /home/learner/lab/ge-clients
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ge-clients
  rm -f /home/learner/lab/ge-clients/pg.txt /home/learner/lab/ge-clients/my.txt /home/learner/lab/ge-clients/lite.txt /home/learner/lab/ge-clients/prep.txt
goal: |
  Build a cluster on port 6056 whose socket lives in the task folder with a schema called s, a MySQL database called gedb, and a SQLite file called ge.db, each holding three tables called items, orders and customers with an integer primary key and holding three, one and two rows.

  In each of them write a query that generates one count statement per table, ordered by the table name, and run the generated statements. Produce four files:

  1. `pg.txt` -- the three counts from the generated run in psql, one per line
  2. `my.txt` -- the three counts from the generated statements in MySQL
  3. `lite.txt` -- the three counts from the generated statements in SQLite
  4. `prep.txt` -- the count a MySQL prepared statement built from the same query returns for the items table alone
hints:
  - 'Unaligned output with no header is what makes the psql counts one per line.'
  - 'Neither of the other two clients has a command for this, so the generated text goes back into the client through a pipe.'
  - 'The MySQL client needs the headerless batch options on both ends of the pipe.'
  - 'The prepared statement and the user variable it is built from have to be in the same invocation.'
solution: |
  cd /home/learner/lab/ge-clients
  rm -f pg.txt my.txt lite.txt prep.txt ge.db p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6056" "unix_socket_directories = '/home/learner/lab/ge-clients'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ge-clients
  export PGPORT=6056
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key)"
  psql -w -X -q -c "create table s.orders (id int primary key)"
  psql -w -X -q -c "create table s.customers (id int primary key)"
  psql -w -X -q -c "insert into s.items values (1), (2), (3)"
  psql -w -X -q -c "insert into s.orders values (1)"
  psql -w -X -q -c "insert into s.customers values (1), (2)"
  printf '%s\n' "select format('select count(*) from %s', c.oid::regclass) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 's' and c.relkind = 'r' order by 1" '\gexec' | psql -w -X -tA > pg.txt
  mysql -e "drop database if exists gedb; create database gedb"
  mysql gedb -e "create table items (id int primary key)"
  mysql gedb -e "create table orders (id int primary key)"
  mysql gedb -e "create table customers (id int primary key)"
  mysql gedb -e "insert into items values (1), (2), (3)"
  mysql gedb -e "insert into orders values (1)"
  mysql gedb -e "insert into customers values (1), (2)"
  mysql -NB gedb -e "select concat('select count(*) from ', table_name, ';') from information_schema.tables where table_schema = 'gedb' order by table_name" | mysql -NB gedb > my.txt
  mysql -NB gedb -e "set @s = (select concat('select count(*) from ', table_name) from information_schema.tables where table_schema = 'gedb' and table_name = 'items'); prepare st from @s; execute st; deallocate prepare st;" > prep.txt
  sqlite3 ge.db "create table items (id integer primary key);" "create table orders (id integer primary key);" "create table customers (id integer primary key);" "insert into items values (1), (2), (3);" "insert into orders values (1);" "insert into customers values (1), (2);" > /dev/null
  sqlite3 ge.db "select 'select count(*) from ' || name || ';' from sqlite_master where type = 'table' order by name" | sqlite3 ge.db > lite.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The generated counts in psql"
    run: cd /home/learner/lab/ge-clients && test -s pg.txt && cat pg.txt
    expect: |
      2
      3
      1
  - name: "The same counts through the MySQL pipe"
    run: cd /home/learner/lab/ge-clients && test -s my.txt && cat my.txt
    expect: |
      2
      3
      1
  - name: "The same counts through the SQLite pipe"
    run: cd /home/learner/lab/ge-clients && test -s lite.txt && cat lite.txt
    expect: |
      2
      3
      1
  - name: "One statement through a prepared statement"
    run: cd /home/learner/lab/ge-clients && test -s prep.txt && cat prep.txt
    expect: |
      3
```
