---
id: psql-variables
title: "psql variables"
summary: "psql keeps its own variables, substitutes them into what you type, and reads one back out of a query with gset."
minutes: 50
objectives:
  - "Set and unset a variable, from the prompt and from the command line"
  - "Choose between the three interpolation forms and say what each one produces"
  - "Read the automatic variables the client keeps about the connection and the last statement"
  - "Capture a query result into a variable with gset and use it in the next statement"
  - "Set the control variables that change how the client behaves"
---

A psql variable is a name the client remembers and pastes back into what
you type. The server never hears of it. The previous two lessons
established that a line beginning with a backslash is carried out by the
client, and a variable is the same story one level down: it is the
client's own scratch memory, and interpolation happens in the client
before anything is sent.

That is the whole mechanism, and it is worth saying plainly because every
surprise in this lesson follows from it. A variable is text. Substitution
is textual. The client has no idea whether the text it pastes in is a
table name, a number or half a string literal, which is why there are
three different forms of interpolation and why choosing the wrong one is
the way people inject a quote into their own SQL.

There are four jobs here. Set and unset a variable, including from the
command line where a shell script hands one in. Interpolate it, in the
three forms, and know which of the two places substitution does not
happen. Read the variables the client sets by itself, which hold the
connection's details and the result of the last statement. And go the
other way with a query that writes into a variable, which is the piece
that turns a variable from a convenience into something a script can
build on.

Everything is written as a one-shot invocation again, with the startup
file suppressed so the output here is the output anywhere. Where a
reading needs several lines of input they are fed on standard input,
because that matters: the last section of the interpolation part measures
a channel where interpolation does not happen at all.

## The lab

One cluster on port 5969, a database called shop, a schema called app
holding a table of three rows with a deliberately mixed-case column, a
second table, and a function whose body raises an error. A MySQL database
called shopv with the same three rows, and a SQLite file with them too.

The client's own variables are listed by the set command with no
argument. On a fresh connection with no startup file there are already
this many.

```console runnable
$ psql -X -c "\set" | wc -l
37
```

That is the whole list, and reading it once is the fastest way to learn
what the client can be told to do.

```console runnable
$ psql -X -c "\set"
AUTOCOMMIT = 'on'
COMP_KEYWORD_CASE = 'preserve-upper'
DBNAME = 'shop'
ECHO = 'none'
ECHO_HIDDEN = 'off'
ENCODING = 'UTF8'
FETCH_COUNT = '0'
HIDE_TABLEAM = 'off'
HIDE_TOAST_COMPRESSION = 'off'
HISTCONTROL = 'none'
HISTSIZE = '500'
HOST = '/home/learner/lab/pv1'
IGNOREEOF = '0'
LAST_ERROR_MESSAGE = ''
LAST_ERROR_SQLSTATE = '00000'
ON_ERROR_ROLLBACK = 'off'
ON_ERROR_STOP = 'off'
PIPELINE_COMMAND_COUNT = '0'
PIPELINE_RESULT_COUNT = '0'
PIPELINE_SYNC_COUNT = '0'
PORT = '5969'
PROMPT1 = '%/%R%x%# '
PROMPT2 = '%/%R%x%# '
PROMPT3 = '>> '
QUIET = 'off'
SERVER_VERSION_NAME = '18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)'
SERVER_VERSION_NUM = '180006'
SHOW_ALL_RESULTS = 'on'
SHOW_CONTEXT = 'errors'
SINGLELINE = 'off'
SINGLESTEP = 'off'
USER = 'learner'
VERBOSITY = 'default'
VERSION = 'PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit'
VERSION_NAME = '18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)'
VERSION_NUM = '180006'
WATCH_INTERVAL = '2'
```

Three kinds of thing are mixed together in it. The connection's details,
which the client filled in when it connected and which are read-only in
any useful sense. The control variables, whose names are in capitals and
whose values the client consults as it works, such as the error verbosity
and whether each statement is its own transaction. And the two that
record what the last statement did, which here say nothing because no
statement has run yet.

Nothing else is in the list, which is the other half of the point. A
variable you have not set does not exist, and the empty list on a fresh
connection means every name in this lesson that is not in the listing
above is yours.

## Setting one

The set command takes a name and a value.

```console runnable
$ printf '%s\n' '\set greeting hello' '\echo :greeting' | psql -X
hello
```

Unset removes it, and the name then substitutes as itself, which is the
behaviour to remember because it is how a misspelled variable fails.

```console runnable
$ printf '%s\n' '\set greeting hello' '\unset greeting' '\echo :greeting' | psql -X
:greeting
```

The value is the rest of the line with its words glued together, because
the argument of a meta-command is split on whitespace before the command
sees it, as the first lesson of this module measured. Three tokens
arrived and the set command joined them.

```console runnable
$ printf '%s\n' '\set w two words' '\echo :w' | psql -X
twowords
```

An empty value is a value. The variable exists, and the test form says so
while the variable itself substitutes to nothing.

```console runnable
$ printf '%s\n' '\set e ' '\echo :{?e} [:e]' | psql -X
TRUE []
```

From outside, the command line option does the same thing, and its long
spelling is the one to use in a script because it says what it means.

```console runnable
$ psql -X -v greeting=hello -c "\echo :greeting"
hello
```

```console runnable
$ psql -X --set greeting=hello -c "\echo :greeting"
hello
```

The command line form has one property the prompt form does not, which is
that the shell has already done the splitting, so a value with a space in
it survives.

```console runnable
$ psql -X -v "w=two words" -c "\echo :w"
two words
```

## The three forms

A colon in front of a name substitutes the variable's text exactly as it
stands. That is the right form for the part of a statement that is not a
value, and the most common use of it by far is a table name.

```console runnable
$ printf '%s\n' '\set t items' 'select count(*) from app.:t;' | psql -X
 count 
-------
     3
(1 row)
```

It is the wrong form for a value, and the error says why. The text AA-1
went in with no quotes around it, so the server read it as a column name
and then as a subtraction.

```console runnable
$ printf '%s\n' '\set s AA-1' 'select id, price from app.items where sku = :s;' | psql -X 2>&1
ERROR:  column "aa" does not exist
LINE 1: select id, price from app.items where sku = AA-1;
                                                    ^
```

A colon and the name in single quotes produces a string literal. The
client adds the quotes, and this is the form for every value.

```console runnable
$ printf '%s\n' '\set s AA-1' "select id, price from app.items where sku = :'s';" | psql -X
 id | price 
----+-------
  1 |  4.50
(1 row)
```

A colon and the name in double quotes produces a quoted identifier, which
is needed exactly when the identifier would not survive being folded to
lower case. The table here has a column whose name was created with a
capital letter, so the plain form finds no such column and the server
even offers the right one in a hint.

```console runnable
$ printf '%s\n' '\set col Note' 'select :col from app.items limit 1;' | psql -X 2>&1
ERROR:  column "note" does not exist
LINE 1: select Note from app.items limit 1;
               ^
HINT:  Perhaps you meant to reference the column "items.Note".
```

```console runnable
$ printf '%s\n' '\set col Note' 'select :"col" from app.items limit 1;' | psql -X
 Note  
-------
 light
(1 row)
```

The same double-quoted form is harmless on an ordinary lower-case name,
which is why a script that builds a column name from a variable should
use it always rather than deciding each time.

```console runnable
$ printf '%s\n' '\set col sku' 'select :col from app.items limit 1;' | psql -X
 sku  
------
 AA-1
(1 row)
```

The reason the literal form exists is not tidiness. Here is a value with
an apostrophe in it, which is the shape of every example of this problem
in every language. It cannot even be set by hand without quoting, because
the set command does its own quote handling.

```console runnable
$ printf '%s\n' "\\set s O'Brien" '\echo :s' | psql -X 2>&1
unterminated quoted string
```

```console runnable
$ printf '%s\n' "\\set s 'O\\'Brien'" '\echo :s' | psql -X 2>&1
O'Brien
```

Handed in from the shell it needs no such care, and the literal form
turns it into SQL that is correct. The client doubled the apostrophe
because it knows it is producing a literal.

```console runnable
$ printf '%s\n' "select :'s' as quoted;" | psql -X -v "s=O'Brien"
 quoted  
---------
 O'Brien
(1 row)
```

The plain form does not, and the result is a statement that stops in the
middle of a string the author never intended to open. This is SQL
injection, performed on yourself, in four words of psql. The lesson is
not that one of the two forms is better but that they produce different
text, and the one that quotes is the one for values.

```console runnable
$ printf '%s\n' 'select :s as unquoted;' | psql -X -v "s=O'Brien" 2>&1
ERROR:  unterminated quoted string at or near "'Brien as unquoted;"
LINE 1: select O'Brien as unquoted;
                ^
```

## Where it does not happen

Two places. Inside a SQL string literal, nothing is substituted, because
the client's scanner knows where a literal starts and ends and leaves its
contents alone.

```console runnable
$ printf '%s\n' '\set s AA-1' "select ':s' as inside_a_literal;" | psql -X
 inside_a_literal 
------------------
 :s
(1 row)
```

The argument of a meta-command is substituted, which is the opposite rule
and the one that makes the whole thing useful.

```console runnable
$ printf '%s\n' '\set s AA-1' '\echo the argument of a meta-command is expanded to :s' | psql -X
the argument of a meta-command is expanded to AA-1
```

The other place is the one that costs people an afternoon. A SQL string
given with the command option is not processed by the client at all. It
is handed to the server as it stands, so the colon arrives at the server,
which has no idea what to do with it.

```console runnable
$ psql -X -v s=AA-1 -c "select :'s' as quoted;" 2>&1
ERROR:  syntax error at or near ":"
LINE 1: select :'s' as quoted;
               ^
```

Putting a backslash command in front of it changes nothing. The backslash
command is a client feature and is interpolated, and the SQL string
beside it still is not.

```console runnable
$ psql -X -v s=AA-1 -c "\echo :s" -c "select :'s' as quoted;" 2>&1
AA-1
ERROR:  syntax error at or near ":"
LINE 1: select :'s' as quoted;
               ^
```

The same text fed on standard input works, because then the client is
reading and parsing it.

```console runnable
$ printf '%s\n' "select :'s' as quoted;" | psql -X -v s=AA-1
 quoted 
--------
 AA-1
(1 row)
```

So does a file.

```console runnable
$ printf '%s\n' "select :'s' as quoted;" > q.sql
```

```console runnable
$ psql -X -v s=AA-1 -f q.sql
 quoted 
--------
 AA-1
(1 row)
```

That is the rule to carry out of this section. A variable handed in with
the command line option reaches a statement only if the statement comes
from a file, from standard input, or from a heredoc, which is the reason
every script in the next lesson is written as a file rather than as a
string of command options.

Three smaller rules finish the list. Names are case-sensitive, so a
variable set in lower case is not found in capitals and the name stays as
written.

```console runnable
$ printf '%s\n' '\set s AA-1' '\echo :S' | psql -X
:S
```

A variable whose name collides with a SQL word is not a problem, because
substitution needs the colon. The cast below still means a cast.

```console runnable
$ printf '%s\n' '\set text oops' 'select 1::text as cast_still_works;' | psql -X
 cast_still_works 
------------------
 1
(1 row)
```

A name may begin with a digit, which is worth knowing only because
nothing warns you if it does.

```console runnable
$ printf '%s\n' '\set 1a x' '\echo :1a' | psql -X
x
```

And a name that was never set is left alone, which in a statement means
the server sees the colon and says so. There is no such thing as a
variable that is empty because it does not exist.

```console runnable
$ psql -X -c "select :nosuch" 2>&1
ERROR:  syntax error at or near ":"
LINE 1: select :nosuch
               ^
```

## Asking whether it is set

The test form answers that question without substituting anything.

```console runnable
$ printf '%s\n' '\set s AA-1' '\echo :{?s} :{?nosuch}' | psql -X
TRUE FALSE
```

It exists because the ordinary form cannot distinguish between a variable
set to nothing and a variable that was never set, and because the
conditional commands take a value like this one. The scripting part of
this module uses that pairing at length; here is the shape of it.

```console runnable
$ printf '%s\n' '\set s AA-1' '\if :{?s}' '\echo the variable is set' '\endif' | psql -X
the variable is set
```

## What the client knows about the connection

Four of the variables in the listing describe the connection, and they
are the ones worth having in your fingers because they answer where am I
without a query.

```console runnable
$ printf '%s\n' '\echo :DBNAME :USER :PORT' | psql -X
shop learner 5969
```

The host one is the socket directory here, and on a TCP connection it is
the host name, which makes it the quickest way to tell the two apart.

```console runnable
$ printf '%s\n' '\echo :HOST' | psql -X
/home/learner/lab/pv1
```

Two more hold the version, once as a number and once as a name, and there
are two of each because the client and the server can be different
versions. Here they are the same because the client came out of the same
installation.

```console runnable
$ printf '%s\n' '\echo :VERSION_NUM :SERVER_VERSION_NUM' | psql -X
180006 180006
```

```console runnable
$ printf '%s\n' '\echo :VERSION_NAME :SERVER_VERSION_NAME' | psql -X
18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The pair is the right way for a script to branch on a feature, because a
number compares and a version string does not. A client talking to an
older server sees the server's number here and the client's own in the
other.

The encoding and the history size are two more of the same kind.

```console runnable
$ printf '%s\n' '\echo :ENCODING :HISTSIZE' | psql -X
UTF8 500
```

The environment variables the client reads are not variables. The one
below names the database the same way the connection parameter does, and
it is not in the list at all, which is the thing to check when a name you
expected to be there is not.

```console runnable
$ psql -X -c "\echo :PGDATABASE"
:PGDATABASE
```

And these variables are the client's notes rather than the connection's
state, which is provable in one line. Setting the one that holds the
database name changes the note and nothing else.

```console runnable
$ printf '%s\n' '\set DBNAME other' '\echo :DBNAME' 'select current_database();' | psql -X
other
 current_database 
------------------
 shop
(1 row)
```

## What the last statement left behind

Three variables are rewritten after every statement, and they are the
reason a psql script can check its own work. The first is the number of
rows.

```console runnable
$ printf '%s\n' 'select sku from app.items;' '\echo :ROW_COUNT' | psql -X
 sku  
------
 AA-1
 BB-2
 CC-3
(3 rows)

3
```

It counts rows for a command that changes them too, which is the same
number the command tag prints.

```console runnable
$ printf '%s\n' 'update app.items set price = price where id = 1;' '\echo :ROW_COUNT' | psql -X
UPDATE 1
1
```

A statement that touched nothing sets it to zero rather than leaving it
alone.

```console runnable
$ printf '%s\n' 'select 1 where false;' '\echo :ROW_COUNT' | psql -X
 ?column? 
----------
(0 rows)

0
```

The second and third are whether the statement failed and its state code,
the five-character code an application would branch on, as the module on
[[from-application-code]] describes. A statement that worked says false
and the all-zeros state.

```console runnable
$ printf '%s\n' 'select 1 as ok;' '\echo :ERROR :SQLSTATE' | psql -X
 ok 
----
  1
(1 row)

false 00000
```

A statement that failed says true and the code.

```console runnable
$ printf '%s\n' 'select * from app.nosuch;' '\echo :ERROR :SQLSTATE' | psql -X 2>&1
ERROR:  relation "app.nosuch" does not exist
LINE 1: select * from app.nosuch;
                      ^
true 42P01
```

They are rewritten by the next statement, which is why there is a second
pair that is not. The last error ones keep the most recent failure even
after something has succeeded, so a script can report at the end what
went wrong in the middle.

```console runnable
$ printf '%s\n' 'select * from app.nosuch;' 'select 1 as ok;' '\echo :ERROR :SQLSTATE :LAST_ERROR_SQLSTATE' | psql -X 2>/dev/null
 ok 
----
  1
(1 row)

false 00000 42P01
```

The message is kept as well, which is the part worth knowing because it
means a script does not have to capture standard error to know what the
server said.

```console runnable
$ printf '%s\n' 'select * from app.nosuch;' '\echo :LAST_ERROR_MESSAGE' | psql -X 2>/dev/null
relation "app.nosuch" does not exist
```

One detail about all of these matters more than it looks. The reading has
to come after the statement has actually run, and a statement ends at its
semicolon. A statement with no semicolon is still sitting in the query
buffer when the next line is read, and a meta-command on that next line
is carried out immediately, as the first lesson of this module measured.
A reading taken that way reports what the previous statement did.

## A query that writes a variable

Everything so far goes one way, from a variable into a statement. The
other direction is one word. Ending a statement with gset instead of a
semicolon stores its result in variables named after the result's
columns.

```console runnable
$ printf '%s\n' 'select count(*) as n from app.items \gset' '\echo :n' | psql -X
3
```

Several columns set several variables in one go, which is the form to
reach for because one round trip is cheaper than three.

```console runnable
$ printf '%s\n' 'select max(price) as hi, min(price) as lo from app.items \gset' '\echo :hi :lo' | psql -X
19.00 4.50
```

A prefix in front of the name namespaces them, which matters in a long
script where two queries would otherwise fight over a name.

```console runnable
$ printf '%s\n' 'select max(price) as hi from app.items \gset item_' '\echo :item_hi' | psql -X
19.00
```

It wants exactly one row. More than one is an error, and nothing is set.

```console runnable
$ printf '%s\n' 'select sku from app.items \gset' | psql -X 2>&1
more than one row returned for \gset
```

No rows is also an error, and the test form afterwards proves that
nothing was set, which is how a script tells a missing row from an empty
one.

```console runnable
$ printf '%s\n' 'select sku from app.items where false \gset' '\echo :{?sku}' | psql -X 2>&1
no rows returned for \gset
FALSE
```

Every column needs a name a variable can have. An expression with no
alias has the server's placeholder name, which is not one.

```console runnable
$ printf '%s\n' 'select 1 \gset' | psql -X 2>&1
invalid variable name: "?column?"
```

Neither is a name with a space in it, which is the same rule stated the
other way.

```console runnable
$ printf '%s\n' 'select 1 as "a b" \gset' | psql -X 2>&1
invalid variable name: "a b"
```

With that in hand, a variable read out of one query goes into the next,
and the two statements together are the pattern behind most psql scripts
that do more than one thing.

```console runnable
$ printf '%s\n' "select 'items' as tbl, 2 as lim \gset" 'select sku from app.:tbl limit :lim;' | psql -X
 sku  
------
 BB-2
 CC-3
(2 rows)
```

Two readings around a change are the same pattern used as a measurement.
The count before and the count after are both variables, and both are
printed by the client with no third query.

```console runnable
$ printf '%s\n' 'select count(*) as before from app.items \gset' "insert into app.items (id, sku, price) values (90, 'XX-0', 1);" 'select count(*) as after from app.items \gset' '\echo :before :after' "delete from app.items where id = 90;" | psql -X
INSERT 0 1
3 4
DELETE 1
```

## The control variables

Some of the names in capitals are not notes but switches. The error
verbosity is the clearest one. Its terse value puts the whole error on
one line, which is what a log wants.

```console runnable
$ printf '%s\n' '\set VERBOSITY terse' 'select * from app.nosuch;' | psql -X 2>&1
ERROR:  relation "app.nosuch" does not exist at character 15
```

Its verbose value adds the state code and the position in the server's
own source that raised the error, which is the same thing the error
command of the first lesson of this module prints on demand.

```console runnable
$ printf '%s\n' '\set VERBOSITY verbose' 'select * from app.nosuch;' | psql -X 2>&1
ERROR:  42P01: relation "app.nosuch" does not exist
LINE 1: select * from app.nosuch;
                      ^
LOCATION:  parserOpenTable, parse_relation.c:1477
```

A control variable with an unrecognised value says so, lists the values
it will take, and keeps the one it had. That is the difference between a
control variable and an ordinary one.

```console runnable
$ printf '%s\n' '\set VERBOSITY wrong' '\echo :VERBOSITY' | psql -X 2>&1
unrecognized value "wrong" for "VERBOSITY"
Available values are: default, verbose, terse, sqlstate.
default
```

An ordinary variable takes anything, because nothing reads it.

```console runnable
$ printf '%s\n' '\set anything wrong' '\echo :anything' | psql -X
wrong
```

The echo variable makes the client print each statement before sending
it, which is how a script's output becomes a transcript.

```console runnable
$ printf '%s\n' '\set ECHO queries' 'select 1 as one;' | psql -X
select 1 as one;
 one 
-----
   1
(1 row)
```

Its other value echoes the meta-commands too, which is the value to use
when the script's behaviour rather than its SQL is what is in question.

```console runnable
$ printf '%s\n' '\set ECHO all' '\echo a meta-command too' 'select 1 as one;' | psql -X
\echo a meta-command too
a meta-command too
select 1 as one;
 one 
-----
   1
(1 row)
```

The context variable decides whether the error's context lines are
printed. By default they are, and they are the lines that say which
function the error came out of, which the module on
[[functions-and-procedures]] relies on.

```console runnable
$ printf '%s\n' 'select app.boom();' | psql -X 2>&1
ERROR:  boom from the function body
CONTEXT:  PL/pgSQL function app.boom() line 1 at RAISE
```

Turned off, the same error prints its first line and nothing else, which
is worth knowing because a context line missing from a transcript is
explained by this variable rather than by the server.

```console runnable
$ printf '%s\n' '\set SHOW_CONTEXT never' 'select app.boom();' | psql -X 2>&1
ERROR:  boom from the function body
```

The autocommit variable is the one with real consequences. It is on by
default, which means each statement is its own transaction.

```console runnable
$ printf '%s\n' '\echo :{?AUTOCOMMIT} :AUTOCOMMIT' | psql -X
TRUE on
```

Turned off, the client opens a transaction before the first statement of
a block, so the rollback below actually had something to roll back and
the row never arrived.

```console runnable
$ printf '%s\n' '\set AUTOCOMMIT off' "insert into app.items (id, sku, price) values (91, 'XX-1', 1);" 'rollback;' 'select count(*) from app.items;' | psql -X
INSERT 0 1
ROLLBACK
 count 
-------
     3
(1 row)
```

With it on, the same three lines are three transactions, the rollback has
nothing to undo and says so, and the row is still there. This is the one
control variable that changes what the database ends up holding, and the
module on [[transactions]] is the long version of why.

```console runnable
$ printf '%s\n' "insert into app.items (id, sku, price) values (92, 'XX-2', 1);" 'rollback;' 'select count(*) from app.items;' | psql -X 2>&1
INSERT 0 1
WARNING:  there is no transaction in progress
ROLLBACK
 count 
-------
     4
(1 row)
```

```console runnable
$ psql -X -c "delete from app.items where id = 92"
DELETE 1
```

Unsetting a control variable is not what unsetting an ordinary one is.
The name does not go away. The boolean one below kept the value it had,
so the client is still not committing each statement by itself.

```console runnable
$ printf '%s\n' '\set AUTOCOMMIT off' '\unset AUTOCOMMIT' '\echo :{?AUTOCOMMIT} [:AUTOCOMMIT]' | psql -X
TRUE [off]
```

The enumerated ones go back to their default instead, which is the other
half of the same rule. A switch the client needs an answer for is never
left without one.

```console runnable
$ printf '%s\n' '\set VERBOSITY terse' '\unset VERBOSITY' '\echo [:VERBOSITY]' | psql -X
[default]
```

## The same job in MySQL

MySQL has variables too and they are not the same kind of thing at all.
They live in the server, not in the client, which is the one sentence
that explains every difference below. A name with one at sign in front of
it is a user variable belonging to the session, and it is set with a
statement rather than with a client command.

```console runnable
$ mysql shopv -t -e "set @n = 5; select @n as n"
+------+
| n    |
+------+
|    5 |
+------+
```

Because it is a statement, it has to be in the same invocation as the
statement that reads it. Two separate command options are two statements
with nothing between them, and the client concatenates them without a
separator, which is a syntax error rather than two statements.

```console runnable
$ mysql shopv -t -e "set @n = 5" -e "select @n as n"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'select @n as n' at line 1
```

And because it belongs to the session, a second connection has never
heard of it. An unset user variable is null rather than an error, which
is the opposite of the psql behaviour and the reason a typo in MySQL is
quiet.

```console runnable
$ mysql shopv -t -e "select @n as n"
+------+
| n    |
+------+
| NULL |
+------+
```

The useful consequence of living in the server is that a variable can be
assigned from a query without the value ever reaching the client.

```console runnable
$ mysql shopv -t -e "set @c := (select count(*) from items); select @c as counted_in_the_server"
+-----------------------+
| counted_in_the_server |
+-----------------------+
|                     3 |
+-----------------------+
```

The limitation is the one that matters. A user variable is a value, not
text, so it cannot be a table name. There is no substitution step for it
to take part in.

```console runnable
$ mysql shopv -t -e "set @t = 'items'; select count(*) from @t" 2>&1
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '@t' at line 1
```

The way round it is to build the statement as a string and have the
server parse it, which is what the prepared statement commands are for.
This is the MySQL answer to the plain interpolation form, and the
difference is that the server does the pasting.

```console runnable
$ mysql shopv -t -e "set @t = 'items'; set @s = concat('select count(*) as n from ', @t); prepare q from @s; execute q; deallocate prepare q"
+---+
| n |
+---+
| 3 |
+---+
```

For a value, that is not needed and should not be used, because a
prepared statement takes parameters, and a parameter is not pasted into
the text at all. That is the same mechanism the module on
[[from-application-code]] describes, reached from the client.

```console runnable
$ mysql shopv -t -e "set @sku = 'AA-1'; prepare q from 'select id, price from items where sku = ?'; execute q using @sku; deallocate prepare q"
+----+-------+
| id | price |
+----+-------+
|  1 |  4.50 |
+----+-------+
```

One name with two at signs is a different thing again, a server setting
rather than a session scratch value, which is worth saying because the
two are one character apart.

```console runnable
$ mysql shopv -t -e "select @@session.sql_mode is not null as system_variable, @nothing_set is null as user_variable"
+-----------------+---------------+
| system_variable | user_variable |
+-----------------+---------------+
|               1 |             1 |
+-----------------+---------------+
```

And the arithmetic happens in the server, which is the summary of the
whole section. A MySQL variable is a value in a session; a psql variable
is text in a client.

```console runnable
$ mysql shopv -NB -e "set @n = 1; select @n + 1 as sum_in_the_server"
2
```

## And in SQLite

The SQLite shell has neither of those. What it has is parameter bindings,
which are the third thing in this lesson and the cleanest of them,
because a binding is what the library takes anyway. A parameter named in
a statement is given a value by the shell and the statement is prepared
with it.

```console runnable
$ sqlite3 shop.db ".parameter init" ".parameter set :lim 2" ".parameter list" "select sku from items limit :lim"
:lim 2
AA-1
BB-2
```

The value is evaluated as SQL rather than taken as text, which is why a
number needs nothing and a string needs quotes inside the argument.

```console runnable
$ sqlite3 shop.db ".parameter init" ".parameter set :s \"'AA-1'\"" ".parameter list" "select id, price from items where sku = :s"
:s 'AA-1'
1|4.5
```

The bindings are kept in an ordinary temporary table, which the shell
creates, so they can also be written with a statement. That is unusual
enough to be worth remembering, because it means a script can set a
binding without using a dot-command at all.

```console runnable
$ sqlite3 shop.db ".parameter init" "insert into temp.sqlite_parameters (key, value) values (':s', 'AA-1')" "select id, price from items where sku = :s"
1|4.5
```

A binding is a value and nothing else, so the table name problem has no
solution here. The statement cannot even be prepared.

```console runnable
$ sqlite3 shop.db ".parameter init" "insert into temp.sqlite_parameters (key, value) values (':t', 'items')" "select count(*) from :t" 2>&1
Error: in prepare, near ":t": syntax error
  select count(*) from :t
                       ^--- error here
```

The table is readable like any other, which is the shell's whole
implementation on display.

```console runnable
$ sqlite3 shop.db ".parameter init" ".parameter set :lim 2" "select * from temp.sqlite_parameters"
:lim|2
```

Clearing them empties the table.

```console runnable
$ sqlite3 shop.db ".parameter init" ".parameter set :lim 2" ".parameter clear" ".parameter list"
```

And a parameter with no binding is not an error. It is null, which is the
library's rule rather than the shell's and the reason a mistyped
parameter name in SQLite produces a wrong answer rather than a
complaint.

```console runnable
$ sqlite3 shop.db "select typeof(:lim) as unbound_type" 2>&1
null
```

## What to remember

A psql variable is text the client remembers and pastes into what you
type; the server never sees the name.

The set command with no argument lists every variable, which is the
fastest map of what the client can be told to do.

A meta-command argument is split on whitespace, so a value with spaces
must come from the command line option or be quoted.

The plain form pastes the text, the single-quoted form produces a string
literal, and the double-quoted form produces a quoted identifier.

Use the single-quoted form for every value; the plain form on a value
with an apostrophe in it is SQL injection performed on yourself.

Nothing is substituted inside a SQL string literal, and nothing is
substituted in a SQL string given with the command option, which is why
scripts that take variables are files rather than command options.

An unset name is left in place as itself, so a misspelled variable
reaches the server as a colon and a word.

The test form answers whether a variable is set without substituting it,
which is the only way to tell an empty value from a missing one.

The client keeps the connection's details, the version as a number and
as a name, and the result of the last statement in variables of its own.

The row count, the error flag and the state code are rewritten by every
statement, and the last error pair survives a later success.

A reading of those has to come after the statement's semicolon, because
an unterminated statement is still in the buffer when the next line runs.

Ending a statement with gset stores its columns into variables named
after them, and it insists on exactly one row and on names a variable can
have.

The control variables in capitals are switches rather than notes, and
they reject a value they do not understand while an ordinary variable
takes anything.

Autocommit is the one with consequences, because turning it off makes a
block of statements one transaction that a rollback can undo.

Unsetting a control variable does not remove it; a boolean keeps its
value and an enumerated one returns to its default.

A MySQL user variable lives in the server and is a value, so it can be
assigned from a query and cannot be a table name.

A SQLite parameter is a binding held in a temporary table, evaluated as
SQL when set, and null when nothing has bound it.

```quiz
id: pv-q1
question: "A script says set s and then uses a colon and the name s in a statement, but the name was never set. What reaches the server?"
options:
  - text: "The colon and the word, unchanged, which is usually a syntax error"
    correct: true
    explain: "An unset name is left in place. The client substitutes only names it knows, so a misspelled variable arrives at the server as a colon followed by a word and the server reports a syntax error at the colon."
  - text: "An empty string, so the statement runs with a gap in it"
    why: "That is what an unset variable does in a shell, not in psql. Nothing is removed."
  - text: "A null, which the statement compares against"
    why: "There is no null here. Substitution is textual and happens before the server sees anything."
  - text: "Nothing, because the client refuses to send a statement with an unknown name in it"
    why: "The client does not check. It sends the text as it stands and the server complains."
```

```quiz
id: pv-q2
question: "Which form of interpolation should be used for a value that goes in a where clause?"
options:
  - text: "A colon, then the name in single quotes"
    correct: true
    explain: "That form produces a string literal, with the quotes added by the client and any apostrophe in the value doubled. It is the only form that is safe for a value."
  - text: "A colon and the bare name"
    why: "That pastes the text with no quotes, so a value is read as a column name or breaks the statement."
  - text: "A colon, then the name in double quotes"
    why: "That produces a quoted identifier, which is for a name, not a value."
  - text: "A colon, then the name in braces with a question mark"
    why: "That form answers whether the variable is set and substitutes nothing into the statement."
```

```quiz
id: pv-q3
question: "What does the client store when a variable is set from the prompt with three words after the name?"
options:
  - text: "The words joined together with no spaces"
    correct: true
    explain: "A meta-command argument is split on whitespace before the command sees it, so three tokens arrive and the set command concatenates them."
  - text: "The three words with single spaces between them"
    why: "The spaces are gone by the time the command runs. Only the command line option preserves them."
  - text: "Only the first word, with the rest discarded"
    why: "Nothing is discarded. All three tokens are stored, joined."
  - text: "An error, because the command takes one value"
    why: "There is no error. The command accepts any number of tokens."
```

```quiz
id: pv-q4
question: "A script runs psql with a variable given by the command line option and a statement given by the command option, and the server reports a syntax error at the colon. Why?"
options:
  - text: "A SQL string given with the command option is sent as it stands and is not parsed by the client"
    correct: true
    explain: "Interpolation happens in the client's parser, and a command option holding SQL bypasses it. The same text on standard input or in a file is interpolated."
  - text: "The variable was not set, because the option only sets environment variables"
    why: "The option does set the variable, and a backslash command in the same invocation will show its value."
  - text: "The option has to come after the statement"
    why: "Option order does not matter here."
  - text: "The value needed quoting"
    why: "No value was substituted at all, so quoting it would change nothing."
```

```quiz
id: pv-q5
question: "Where does the client not substitute a variable?"
options:
  - text: "Inside a SQL string literal"
    correct: true
    explain: "The client's scanner knows where a literal starts and ends and leaves its contents alone, so a colon and a name inside quotes stay as written."
  - text: "In the argument of a meta-command"
    why: "That is substituted, and it is the behaviour most of the client's own commands rely on."
  - text: "In a statement read from a file"
    why: "A file is parsed by the client like anything else, so substitution happens there."
  - text: "In a statement typed over several lines"
    why: "The line count makes no difference."
```

```quiz
id: pv-q6
question: "Why is there a separate form that asks whether a variable is set?"
options:
  - text: "Because an ordinary substitution cannot tell a variable set to nothing from one that was never set"
    correct: true
    explain: "Both produce no text. The test form returns TRUE or FALSE instead, which is also the shape the conditional commands want."
  - text: "Because it is faster than substituting the value"
    why: "Speed has nothing to do with it. Both are local string handling."
  - text: "Because it works on the automatic variables and the plain form does not"
    why: "Both forms work on any variable."
  - text: "Because the plain form cannot be used in a meta-command argument"
    why: "It can, and that is where it is most often used."
```

```quiz
id: pv-q7
question: "What does the command that stores a query result into variables insist on?"
options:
  - text: "Exactly one row, and a name for every column that a variable may be called"
    correct: true
    explain: "More than one row and no rows are both errors that set nothing, and a column with the server's placeholder name or a name with a space in it is refused as a variable name."
  - text: "Exactly one column, of any name"
    why: "Several columns are fine and set several variables at once."
  - text: "A transaction, because it reads the result twice"
    why: "It reads the result once and needs no transaction."
  - text: "A prefix, so the variables do not collide"
    why: "A prefix is optional. Without one the variables are named after the columns."
```

```quiz
id: pv-q8
question: "A statement runs and matches no rows. What does the variable holding the row count say afterwards?"
options:
  - text: "Zero"
    correct: true
    explain: "The three variables that describe the last statement are rewritten after every statement, so a statement that touched nothing sets the count to zero rather than leaving the previous value in place."
  - text: "The count from the statement before it"
    why: "It is rewritten every time. Only the last error pair survives a later statement."
  - text: "Nothing, because the variable is unset when there are no rows"
    why: "The variable is always set after a statement."
  - text: "The number of rows the statement examined"
    why: "It is the number of rows returned or changed, not examined."
```

```quiz
id: pv-q9
question: "Why can a MySQL user variable not hold a table name for the next statement to use?"
options:
  - text: "Because it is a value in the server rather than text in the client, so there is no substitution step"
    correct: true
    explain: "A psql variable is pasted into the statement text before it is sent. A MySQL user variable is a value the server already holds, and a value cannot stand where a name belongs, so the statement has to be built as a string and prepared."
  - text: "Because table names in MySQL are case-sensitive"
    why: "Case has nothing to do with it. The parser rejects the at sign where a name belongs."
  - text: "Because the variable would have to be quoted as an identifier"
    why: "No form of quoting helps, because there is no substitution to quote."
  - text: "Because user variables are only visible inside a prepared statement"
    why: "They are visible to every statement in the session."
```

```task
id: pv-forms
title: The three forms, measured
folder: /home/learner/lab/pv-forms
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pv-forms
  rm -f /home/learner/lab/pv-forms/plain.txt /home/learner/lab/pv-forms/wrong.txt /home/learner/lab/pv-forms/right.txt /home/learner/lab/pv-forms/ident.txt
goal: |
  Build a cluster on port 6047 whose socket lives in the task folder. Create a schema called s holding a table called items with an integer primary key, a not-null text column called sku, a not-null numeric price and a text column whose name was created as Note with a capital letter. Put three rows in it, the first with sku AA-1, price 4.50 and Note light.

  Then, using a psql variable for every name and value rather than typing them into the statements, produce four files:

  1. `plain.txt` -- the row count of the table, with the table name coming from a variable
  2. `wrong.txt` -- the first line of the error you get when the plain form is used for the value AA-1 in a where clause
  3. `right.txt` -- the id and the price of that row, with the value coming from the same variable in the form that makes a literal
  4. `ident.txt` -- the Note of the first row, with the column name coming from a variable

  Every file holds unaligned output with no header.
hints:
  - 'A statement fed on standard input is parsed by the client, so a set command and a statement can be two lines of one printf.'
  - 'The plain form is a colon and the name, the literal form adds single quotes around the name, and the identifier form adds double quotes.'
  - 'The error from the plain form goes to standard error, so it has to be redirected before it can be cut down to one line.'
  - 'Unaligned output with no header is two short options to psql.'
solution: |
  cd /home/learner/lab/pv-forms
  rm -f plain.txt wrong.txt right.txt ident.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6047" "unix_socket_directories = '/home/learner/lab/pv-forms'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pv-forms
  export PGPORT=6047
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c 'create table s.items (id int primary key, sku text not null, price numeric(10,2) not null, "Note" text)'
  psql -w -X -q -c "insert into s.items values (1, 'AA-1', 4.50, 'light'), (2, 'BB-2', 19.00, 'heavy'), (3, 'CC-3', 7.25, null)"
  printf '%s\n' '\set t items' 'select count(*) from s.:t;' | psql -w -X -tA > plain.txt
  printf '%s\n' '\set v AA-1' 'select id from s.items where sku = :v;' | psql -w -X -tA 2>&1 | head -1 > wrong.txt
  printf '%s\n' '\set v AA-1' "select id, price from s.items where sku = :'v';" | psql -w -X -tA > right.txt
  printf '%s\n' '\set col Note' 'select :"col" from s.items order by id limit 1;' | psql -w -X -tA > ident.txt
checks:
  - name: "a table name from a variable"
    run: cd /home/learner/lab/pv-forms && test -s plain.txt && cat plain.txt
    expect: |
      3
  - name: "the plain form on a value"
    run: cd /home/learner/lab/pv-forms && test -s wrong.txt && cat wrong.txt
    expect: |
      ERROR:  column "aa" does not exist
  - name: "the form that quotes"
    run: cd /home/learner/lab/pv-forms && test -s right.txt && cat right.txt
    expect: |
      1|4.50
  - name: "a name that needs its capital letter"
    run: cd /home/learner/lab/pv-forms && test -s ident.txt && cat ident.txt
    expect: |
      light
```

```task
id: pv-gset
title: A query that writes a variable
folder: /home/learner/lab/pv-gset
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pv-gset
  rm -f /home/learner/lab/pv-gset/one.txt /home/learner/lab/pv-gset/two.txt /home/learner/lab/pv-gset/refuse.txt /home/learner/lab/pv-gset/after.txt
goal: |
  Build a cluster on port 6049 whose socket lives in the task folder, with a schema called s holding a table called items with an integer primary key, a not-null text sku and a not-null numeric price, and three rows whose prices are 4.50, 19.00 and 7.25.

  Then produce four files:

  1. `one.txt` -- the row count of the table, captured into a variable by the query itself and then echoed
  2. `two.txt` -- one line holding the highest and the lowest price, captured by one query into two variables and echoed together
  3. `refuse.txt` -- two lines, the message the capture gives for a query returning more than one row and then the message it gives for a column with no name of its own
  4. `after.txt` -- three lines, the row count after an update that changed the rows priced above five, the row count after an update that matched nothing, and the state code after a statement naming a table that does not exist

  Nothing in any of these files may be produced by a second query asking the same question.
hints:
  - 'The capture word replaces the semicolon at the end of the statement.'
  - 'Two columns in one query set two variables, named after the columns.'
  - 'Both refusal messages go to standard error, and the second file is appended to rather than overwritten.'
  - 'The variables holding the row count and the state code are rewritten after every statement, and the quiet option keeps the command tags out of the file.'
solution: |
  cd /home/learner/lab/pv-gset
  rm -f one.txt two.txt refuse.txt after.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6049" "unix_socket_directories = '/home/learner/lab/pv-gset'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pv-gset
  export PGPORT=6049
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null, price numeric(10,2) not null)"
  psql -w -X -q -c "insert into s.items values (1, 'AA-1', 4.50), (2, 'BB-2', 19.00), (3, 'CC-3', 7.25)"
  printf '%s\n' 'select count(*) as n from s.items \gset' '\echo :n' | psql -w -X > one.txt
  printf '%s\n' 'select max(price) as hi, min(price) as lo from s.items \gset' '\echo :hi :lo' | psql -w -X > two.txt
  printf '%s\n' 'select sku from s.items \gset' | psql -w -X > refuse.txt 2>&1
  printf '%s\n' 'select 1 \gset' | psql -w -X >> refuse.txt 2>&1
  printf '%s\n' 'update s.items set price = price where price > 5;' '\echo :ROW_COUNT' | psql -w -X -q > after.txt
  printf '%s\n' 'update s.items set price = price where price > 100;' '\echo :ROW_COUNT' | psql -w -X -q >> after.txt
  printf '%s\n' 'select * from s.nosuch;' '\echo :SQLSTATE' | psql -w -X -q 2>/dev/null >> after.txt
checks:
  - name: "one column into one variable"
    run: cd /home/learner/lab/pv-gset && test -s one.txt && cat one.txt
    expect: |
      3
  - name: "two columns into two"
    run: cd /home/learner/lab/pv-gset && test -s two.txt && cat two.txt
    expect: |
      19.00 4.50
  - name: "the two it refuses"
    run: cd /home/learner/lab/pv-gset && test -s refuse.txt && cat refuse.txt
    expect: |
      more than one row returned for \gset
      invalid variable name: "?column?"
  - name: "what the statement left behind"
    run: cd /home/learner/lab/pv-gset && test -s after.txt && cat after.txt
    expect: |
      2
      0
      42P01
```

```task
id: pv-channels
title: Where the substitution happens, in three clients
folder: /home/learner/lab/pv-channels
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pv-channels
  rm -f /home/learner/lab/pv-channels/channels.txt /home/learner/lab/pv-channels/literal.txt /home/learner/lab/pv-channels/mysql.txt /home/learner/lab/pv-channels/sqlite.txt
goal: |
  Build a cluster on port 6050 whose socket lives in the task folder. Create a MySQL database called pvtask holding a table called items with an integer primary key and a not-null sku, with three rows in it. Create a SQLite file called t.db with the same table and two rows.

  Then produce four files:

  1. `channels.txt` -- two lines, the first line of what happens when a statement using a variable in the literal form is given with the command option, and then what the same statement produces when it is fed on standard input instead
  2. `literal.txt` -- what comes back from a statement selecting a colon and a variable name written inside a SQL string literal
  3. `mysql.txt` -- two lines, the error number MySQL gives when a user variable is used where a table name belongs, and then the count that comes back when the same name is built into a prepared statement instead
  4. `sqlite.txt` -- two lines, the row that the SQLite shell keeps for a parameter bound to the value 2, and then the type of a parameter nothing has bound

  In every engine the variable is called v, t or lim rather than being typed into the statement.
hints:
  - 'The variable is given to psql with its own option, and the same value is used twice over two channels.'
  - 'MySQL writes its error to standard error, and the number is the second word of the line.'
  - 'The MySQL way to put a name into a statement is to build the statement as a string and prepare it.'
  - 'The SQLite shell keeps its bindings in a temporary table, which an ordinary select will read.'
solution: |
  cd /home/learner/lab/pv-channels
  rm -f channels.txt literal.txt mysql.txt sqlite.txt t.db p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6050" "unix_socket_directories = '/home/learner/lab/pv-channels'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pv-channels
  export PGPORT=6050
  export PGDATABASE=postgres
  psql -w -X -v v=AA-1 -c "select :'v' as got;" 2>&1 | head -1 > channels.txt
  printf '%s\n' "select :'v' as got;" | psql -w -X -tA -v v=AA-1 >> channels.txt
  psql -w -X -tA -v v=AA-1 -c "select ':v' as got;" > literal.txt
  mysql -e "drop database if exists pvtask; create database pvtask"
  mysql pvtask -e "create table items (id int primary key, sku varchar(20) not null)"
  mysql pvtask -e "insert into items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  mysql pvtask -NB -e "set @t = 'items'; select count(*) from @t" 2>&1 | sed -E 's/^ERROR ([0-9]+).*/\1/' > mysql.txt
  mysql pvtask -NB -e "set @t = 'items'; set @s = concat('select count(*) from ', @t); prepare q from @s; execute q; deallocate prepare q" >> mysql.txt
  sqlite3 t.db "create table items (id integer primary key, sku text not null);" "insert into items values (1, 'AA-1'), (2, 'BB-2');" > /dev/null
  sqlite3 t.db ".parameter init" ".parameter set :lim 2" "select * from temp.sqlite_parameters" > sqlite.txt
  sqlite3 t.db "select typeof(:lim) as t" >> sqlite.txt
checks:
  - name: "the channel that does not substitute"
    run: cd /home/learner/lab/pv-channels && test -s channels.txt && cat channels.txt
    expect: |
      ERROR:  syntax error at or near ":"
      AA-1
  - name: "and the place inside a statement that does not"
    run: cd /home/learner/lab/pv-channels && test -s literal.txt && cat literal.txt
    expect: |
      :v
  - name: "a value where a name belongs"
    run: cd /home/learner/lab/pv-channels && test -s mysql.txt && cat mysql.txt
    expect: |
      1064
      3
  - name: "a binding the shell keeps in a table"
    run: cd /home/learner/lab/pv-channels && test -s sqlite.txt && cat sqlite.txt
    expect: |
      :lim|2
      null
```
