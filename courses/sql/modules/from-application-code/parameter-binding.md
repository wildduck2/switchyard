---
id: parameter-binding
title: "Parameter binding"
objective: "Send parameters separately from the statement, and read the two protocol paths a driver can take."
objectives:
  - "Tell a bound query from a built one by what the server writes in its log, and say which protocol path the driver took."
  - "Read back the type the server was told each parameter was, and name the cases where it cannot work one out."
  - "Say what cannot be a parameter - an identifier, a list, a second statement - and what to write in each case instead."
  - "Find the two places a parameter's value is recorded, and say what a named prepared statement costs and buys."
---

Every query in this course so far has been a string. You typed it, or a script built it, and it went to the server as text. For a person at a terminal that is the only thing a query can be. For a program it is a choice, and it is the choice this lesson is about.

The alternative is to send the statement and the values separately: the statement with numbered holes in it, `$1` and `$2`, and the values as a list beside it. The server parses the statement once, with the holes still holes, and then takes the values and runs it. Nothing the values contain can change what the statement means, because by the time the values arrive the statement has already been parsed.

That is parameter binding, and it is the single most consequential line of code in any program that talks to a database. It decides whether a quotation mark in somebody's surname is data or syntax. It decides whether the server can reuse a plan. It decides whether your monitoring shows one query run ten thousand times or ten thousand queries run once. The next lesson is about what happens when you get it wrong on purpose; this one is about what the two paths actually are, measured from both ends.

[[the-wire-protocol]] took the extended query protocol apart message by message - Parse, Bind, Describe, Execute, Sync. This lesson never looks at a byte. It asks what a driver does with `%s`, what the server writes down about it, and which of the things you would like to parameterise you cannot.

## The lab

One cluster called `bind` on port 6291, logging every statement, with `pg_stat_statements` loaded so that the last two sections have something to read:

```console runnable
$ cd /home/learner/lab/bind && ls -1 && psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select current_setting('cluster_name') as cluster, current_setting('port') as port, current_setting('log_statement') as log_statement, current_setting('shared_preload_libraries') as preloaded"
a
bind.py
 cluster | port | log_statement |     preloaded      
---------+------+---------------+--------------------
 bind    | 6291 | all           | pg_stat_statements
(1 row)
```

`log_statement = 'all'` is the setting that makes this lesson possible. It writes one line per statement the server executes, and - this is the part that matters - it writes a *different* line depending on which protocol path the statement arrived by. `shared_preload_libraries` holds `pg_stat_statements` because that extension can only be loaded at startup.

The table is five people, three of them with a date of birth that will matter when a parameter has to be a date:

```console runnable
$ cd /home/learner/lab/bind && psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select * from people order by id"
 id |  name   |          email          |    born    
----+---------+-------------------------+------------
  1 | Ada     | ada@example.invalid     | 1815-12-10
  2 | Grace   | grace@example.invalid   | 1906-12-09
  3 | Alan    | alan@example.invalid    | 1912-06-23
  4 | Edsger  | edsger@example.invalid  | 1930-05-11
  5 | Barbara | barbara@example.invalid | 1926-08-27
(5 rows)
```

`bind.py` is the one program this lesson writes. Every measurement below is a subcommand of it.

## A query built, and a query bound

Here is the version every beginner writes, and it works:

```console runnable
$ cd /home/learner/lab/bind && : > a/server.log && python3 bind.py formatted 3
the string the client built: select name from people where id = 3
the server answered: Alan
```

The client built the whole string, `id = 3` included, and sent it. Nothing is wrong with the answer. Now look at what the server wrote down:

```console runnable
$ cd /home/learner/lab/bind && grep -E "statement:" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/"
TIME [PID] learner@postgres LOG:  statement: select name from people where id = 3
```

**`statement:`** is the log prefix for a query that arrived by the simple query protocol: one message carrying one string, which the server parses and runs. The literal `3` is part of the statement text, because by the time the server saw it there was no distinction between the query and the value.

The same thing with a parameter:

```console runnable
$ cd /home/learner/lab/bind && : > a/server.log && python3 bind.py bound 3
the string the client sent: select name from people where id = %s
the server answered: Alan
```

The Python source now contains `%s` where the value goes. That is not string formatting - nothing in psycopg substitutes it into the text. The driver translates `%s` into `$1` and sends the value separately:

```console runnable
$ cd /home/learner/lab/bind && grep -E "statement:|execute" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/"
TIME [PID] learner@postgres LOG:  execute <unnamed>: select name from people where id = $1
```

**`execute <unnamed>:`** is the log prefix for the extended query protocol. The statement text ends in `$1`, and the value `3` is nowhere in the line. The statement that reached the parser had a hole in it. This is the whole difference, and every claim in this lesson follows from it.

## The same five queries, counted twice

One query is an anecdote. Five of each, against the same column with five different values:

```console runnable
$ cd /home/learner/lab/bind && : > a/server.log && for i in 1 2 3 4 5; do python3 bind.py formatted $i > /dev/null; done && printf "formatted: %s log lines, %s distinct texts\n" "$(grep -c 'statement: select name' a/server.log)" "$(grep 'statement: select name' a/server.log | sed -E 's/.*statement: //' | sort -u | grep -c '')" && : > a/server.log && for i in 1 2 3 4 5; do python3 bind.py bound $i > /dev/null; done && printf "bound:     %s log lines, %s distinct texts\n" "$(grep -c 'execute <unnamed>: select name' a/server.log)" "$(grep 'execute <unnamed>: select name' a/server.log | sed -E 's/.*execute <unnamed>: //' | sort -u | grep -c '')"
formatted: 5 log lines, 5 distinct texts
bound:     5 log lines, 1 distinct texts
```

Five statements and five distinct texts on one side; five statements and **one** distinct text on the other. That number is why binding matters to anybody running a server rather than writing one. Every tool that groups by query text - the log, `pg_stat_statements`, `pg_stat_activity`, every commercial monitoring product - sees five unrelated queries in the first case and one query run five times in the second. Multiply by a production workload and the first case is a log you cannot search and a statistics view with a million rows in it.

## What client-side binding does instead

psycopg has a second cursor class that does the substitution itself, in the client, and sends the finished string. It is the psycopg 2 behaviour, kept for the cases that need it, and `mogrify` shows you exactly what it would send:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py mogrify
mogrify of an int:  select name from people where id = 3
mogrify of a str:   select name from people where id = '3'
mogrify of a quote: select name from people where id = 'O''Hara'
mogrify of None:    select name from people where id = NULL
and it answers:     Alan
```

Four things worth reading one at a time. An `int` goes in bare, because a number needs no quoting. A `str` comes out `'3'` with quotes around it, so a number held in a Python string becomes a SQL string, which is a type error waiting to happen. An apostrophe is doubled - `'O''Hara'` - which is the correct SQL escape and the whole reason client-side binding can be made safe at all. And `None` becomes the keyword `NULL`, not the string `'None'`.

`ClientCursor` is the right tool in two situations: when a statement cannot take parameters at all (the next sections are full of them), and when you need to see the literal SQL for a log or a bug report. It is not a security problem, because the quoting is done by the driver with the connection's encoding in hand. It is still a different protocol path, and the server will log it as `statement:` rather than `execute`.

## The placeholder is not a format spec

`%s` looks like a Python format specifier and is not one. The consequences are small and sharp:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py percent
named placeholders: Grace
a literal percent:  True
a percent with no parameters: True
too few parameters: ProgrammingError: the query has 2 placeholders but 1 parameters were passed
too many parameters: ProgrammingError: the query has 1 placeholders but 2 parameters were passed
a dict for positional placeholders: TypeError: positional placeholders (%s) require a sequence of parameters
```

Named placeholders are `%(name)s` and take a mapping instead of a sequence, which is worth using as soon as a query has more than about three parameters, because a positional list is a bug looking for a place to happen.

A literal percent sign has to be doubled when parameters are passed - `'a%%b'` arrives at the server as `a%b` - because psycopg scans the string for placeholders and a lone `%` is a syntax error in that scan. With **no** parameters at all psycopg does not scan, so a single `%` is fine, which means adding a parameter to a working `LIKE` query can break the pattern beside it. That is the one real trap in this section.

The two count mismatches are caught by the driver before anything is sent: `the query has 2 placeholders but 1 parameters were passed` is a `ProgrammingError` raised in Python. So is passing a dict to a query with positional placeholders. None of these reach the server.

## What the server was told the types were

The values go to the server with a type attached, or with no type at all, and the server records what it was given. `pg_prepared_statements.parameter_types` is the honest way to find out:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py inferred
id = 1          -> {smallint,text,date}
id = 100000     -> {integer,text,date}
id = 10**12     -> {bigint,text,date}
float and bool  -> {"double precision",boolean}
date and float  -> {date,"double precision"}
two strs        -> {text,text}
two Nones       -> {text,text}
```

The first three lines are the finding. psycopg sends a Python `int` as the smallest PostgreSQL integer type that will hold it: `1` goes as `smallint`, `100000` as `integer`, a trillion as `bigint`. The same query text, three different parameter types, decided by the value.

`float` goes as `double precision` and `bool` as `boolean` and a `date` as `date`, all of them types psycopg knows exactly. A `str` and a `None` are sent with **no type at all** - the protocol allows a parameter type of zero, meaning unspecified - and the two lines reading `{text,text}` are not psycopg's choice but the server's: with nothing else to go on, the parser resolves an unknown parameter in a select list to `text`.

## When there is nothing to infer from

An unspecified parameter is fine as long as the statement around it says what it must be. When it does not, the parser gives up:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py cast
a str where an int is wanted:   3
two strs and no column in sight: AmbiguousFunction: operator is not unique: unknown + unknown
the same two with casts:        5
nothing at all to infer from:   IndeterminateDatatype: could not determine data type of parameter $1
with a cast it is answerable:   text
```

Line by line. A `str` where an integer is wanted works, because `$1 + 1` tells the parser that `$1` is a number and the server converts the text `2`. Two unspecified parameters added together do not, because there is nothing in `$1 + $2` to resolve either: **`operator is not unique: unknown + unknown`**. Adding `::int` to both fixes it. And `pg_typeof(%s)` - a function that will take anything - fails with **`could not determine data type of parameter $1`**, which is the error message to recognise, because it means the server needs a cast and the cast belongs in the SQL, not in Python.

The rule that follows: when a parameter appears anywhere the parser cannot type it from context, write the cast. `%s::int`, `%s::timestamptz`, `%s::jsonb`. It costs nothing and it removes a whole class of error that only shows up for some inputs.

## What cannot be a parameter

A parameter is a value. It is not a name, and the places where you most want it to be a name are exactly the places it cannot:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py ident
a table name as a parameter:  SyntaxError: syntax error at or near "$1"
a column name as a parameter: ('name',)
composed with sql.Identifier: select "name" from "people" where id = %s
and it answers:               Edsger
an identifier is quoted:      select count(*) from "people""; drop table people --"
and the quoting is fatal:     UndefinedTable: relation "people"; drop table people --" does not exist
```

`select count(*) from %s` becomes `select count(*) from $1`, and a table name is not an expression, so the parser stops at **`syntax error at or near "$1"`**. The second line is worse, because it does not fail: `select %s from people` is a perfectly good query that selects the constant string `'name'` once per row. It returns `('name',)` and a programmer reading the result will see a column full of the word `name` and spend a while wondering why.

The fix is to compose the SQL, not to parameterise it. `psycopg.sql.SQL(...).format(...)` with `sql.Identifier` builds a statement whose identifiers are quoted by the driver: `select "name" from "people" where id = %s`, with `%s` still a real parameter for the value. `as_string` shows what will be sent, which is the thing to log and the thing to read in review.

The last two lines are the reason `Identifier` is the right tool rather than an f-string. Handed an identifier containing a quote and a semicolon, it does not produce two statements; it produces one identifier with a doubled quote inside it, and the server answers that no such table exists. The attack becomes a `relation does not exist` error.

## A list is one parameter, not a parameter list

The thing everybody tries first:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py lists
in %s with a tuple:   SyntaxError: syntax error at or near "$1"
= any(%s) with a list: 3
= any(%s) with []:    0
the literal in () form: SyntaxError: syntax error at or near ")"
a tuple, client side:  select count(*) from people where id in '(1,3,5)'
and it fails too:      SyntaxError: syntax error at or near "'(1,3,5)'"
```

`where id in %s` with a tuple is a psycopg 2 idiom and it does not work in psycopg 3, in either cursor class. Server-side it becomes `in $1` and stops at the syntax error. Client-side it becomes `in '(1,3,5)'` - a quoted record literal, not a list of values - and stops at a syntax error too.

The form that works is **`= any(%s)`** with a Python list. One parameter, one array, and the server compares against every element. It also handles the case that breaks the `in` form completely: an empty list. `in ()` is a syntax error in SQL, so code built on `in` needs a branch for the empty collection; `= any('{}')` is a legal array comparison that matches nothing and returns `0`. That single difference is enough reason to write `= any(%s)` everywhere.

## One statement at a time

The extended protocol carries one statement per Parse message. The simple protocol does not care:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py multi
two statements, no parameters: (1,)
two statements, one parameter: SyntaxError: cannot insert multiple commands into a prepared statement
the same through a client cursor: (1,)
```

With no parameters psycopg uses the simple protocol, so `select 1; select 2` runs both statements and hands you the first result. Add one parameter and the same text is refused: **`cannot insert multiple commands into a prepared statement`**. The client cursor, which builds a string and sends it simply, accepts it again.

Keep that error in mind for the next lesson. A statement sent with parameters cannot be turned into two statements by anything in the values, because the server will not parse two statements in that message at all. The protocol is doing the work that the quoting would otherwise have to.

## The two ceilings

There is a limit on parameters, and the first limit you hit is usually not it:

```console runnable
$ cd /home/learner/lab/bind && for S in "select 1664" "select 1665" "where 65535" "where 65536"; do python3 bind.py limit $S; done
select   1664 parameters -> 1664
select   1665 parameters -> TooManyColumns: target lists can have at most 1664 entries
where   65535 parameters -> 5
where   65536 parameters -> OperationalError: sending query and params failed: number of parameters must be between 0 and 65535
```

A select list of 1664 parameters is fine and 1665 is **`target lists can have at most 1664 entries`** - a limit on output columns, nothing to do with parameters, raised by the server. Move the same parameters into a `where` clause and 65535 of them work, while 65536 is refused by **libpq before anything is sent**: `number of parameters must be between 0 and 65535`, because the protocol's parameter count is a sixteen-bit field.

Code that builds one placeholder per row of a bulk insert hits 65535 at 65535 divided by the column count, which for a six-column table is about ten thousand rows. The answer is not to raise anything. It is `executemany`, or `COPY`.

## Many rows, one statement

`executemany` sends one statement and many sets of values:

```console runnable
$ cd /home/learner/lab/bind && : > a/server.log && python3 bind.py many
executemany rowcount: 5
rows in t:            5
prepared afterwards:  ['_pg3_0']
```

Five rows, one `rowcount` of 5, and - the interesting part - the connection now holds a prepared statement. Here is what the server logged:

```console runnable
$ cd /home/learner/lab/bind && grep -E "execute" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/" | sort | uniq -c | sed -E "s/TIME \[PID\] //"
      5 learner@postgres LOG:  execute _pg3_0: insert into t values ($1, $2)
```

One statement text, executed five times, under the name `_pg3_0`. psycopg prepares immediately for `executemany` because it knows there will be repetition, and the five executions share the Parse. For a large batch this is the difference between parsing once and parsing ten thousand times.

## When a statement gets a name

For ordinary `execute` calls psycopg counts. The fifth repetition of the same query text is still anonymous; the sixth is prepared and named:

```console runnable
$ cd /home/learner/lab/bind && : > a/server.log && python3 bind.py prep
execution 1: prepared on the server []
execution 2: prepared on the server []
execution 3: prepared on the server []
execution 4: prepared on the server []
execution 5: prepared on the server []
execution 6: prepared on the server ['_pg3_0']
execution 7: prepared on the server ['_pg3_0']
```

Nothing in `pg_prepared_statements` for five executions, and `_pg3_0` from the sixth onwards. The number is `prepare_threshold`, a connection setting whose default is 5, and the server's own log shows the switch:

```console runnable
$ cd /home/learner/lab/bind && grep -oE "execute [^:]+" a/server.log | sort | uniq -c
      5 execute <unnamed>
      2 execute _pg3_0
```

Five Executes of `<unnamed>` and two of `_pg3_0`. An unnamed statement is parsed, bound and executed and then forgotten; a named one is parsed once and bound and executed as many times as you like. What you gain is the parse and the planning; what you give up is a plan chosen for the specific values, because a generic plan is reused. PostgreSQL hedges this itself - it costs a custom plan five times and switches to a generic one only if the generic plan is not more expensive - but the hedge is the server's, not the driver's.

The four ways to control it:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py prepflags
prepare=True  after one execution: ['_pg3_0']
prepare=False after ten:           []
prepare_threshold=None after ten:  []
prepare_threshold=0 after one:     ['_pg3_0']
```

`prepare=True` prepares on the first execution. `prepare=False` never prepares, however many times you run it. `prepare_threshold=None` on the connection disables preparing entirely. `prepare_threshold=0` prepares everything from the first execution. The one to reach for in a pool is `None` or a high threshold, for the reason two sections below.

## The catalogue, and the other way to prepare

`pg_prepared_statements` is per session and lists both kinds. SQL has its own `PREPARE`, which is a different thing that lands in the same place:

```console runnable
$ cd /home/learner/lab/bind && psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "prepare p (int) as select name from people where id = \$1; execute p(2); select name, from_sql, parameter_types::text, result_types::text from pg_prepared_statements; deallocate all"
PREPARE
 name  
-------
 Grace
(1 row)

 name | from_sql | parameter_types | result_types 
------+----------+-----------------+--------------
 p    | t        | {integer}       | {text}
(1 row)

DEALLOCATE ALL
```

`from_sql` is `t` for a statement created by the SQL `PREPARE` command and `f` for one created by a Parse message, which is the only way to tell them apart. A SQL-level `PREPARE` declares its parameter types in the statement - `prepare p (int)` - so `parameter_types` is `{integer}` because you said so rather than because anything was inferred. `result_types` is the shape of what it returns, which the server knows as soon as it has parsed.

The two kinds do not mix: `EXECUTE p` is SQL and works only for the SQL kind, and the protocol's Execute works only for the protocol kind. `DEALLOCATE` removes either.

## What DEALLOCATE does to the driver

Which brings up the trap. The driver keeps its own record of what it has prepared, and that record is not checked against the server:

```console runnable
$ cd /home/learner/lab/bind && python3 bind.py deallocated
prepared: ['_pg3_0']
it works:  Grace
after deallocate all: []
the next execution:   InvalidSqlStatementName: prepared statement "_pg3_0" does not exist
a fresh connection:   Alan
```

A statement prepared, used, and then removed behind the driver's back by `deallocate all`. The next execution of the same query text sends a Bind for `_pg3_0`, and the server answers **`prepared statement "_pg3_0" does not exist`**. The connection is not broken - a fresh one is fine, and psycopg clears its cache when it sees that error - but one query failed for a reason that has nothing to do with the query.

This is not a contrived example. `DISCARD ALL` deallocates prepared statements, and `DISCARD ALL` is exactly what a connection pooler runs when it hands a server connection back. A transaction-pooling pgbouncer in front of a driver that prepares statements is this error in production, which is why `max_prepared_statements` exists in the pooler and why the driver's threshold is something to think about rather than accept.

## psql binds too

Binding is not a driver feature, it is a protocol feature, and psql has had access to it since version 16:

```console runnable
$ cd /home/learner/lab/bind && psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select \$1::int + \$2::int as sum \\bind 2 3"; printf 'select $1::int + $2::int as sum\n\\bind 2 3 \\g\n' | psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner"
ERROR:  syntax error at or near "\"
LINE 1: select $1::int + $2::int as sum \bind 2 3
                                        ^
 sum 
-----
   5
(1 row)
```

The first attempt is a reminder of how `-c` works: it sends its argument as SQL, backslash commands and all, so `\bind` reaches the parser and fails. Fed the same thing on standard input, psql reads `\bind 2 3` as a command of its own, sends `select $1::int + $2::int` with two parameters, and `\g` runs it. The answer is 5.

The named form is three more commands:

```console runnable
$ cd /home/learner/lab/bind && printf 'select name from people where id = $1\n\\parse p1\nselect name, from_sql, parameter_types::text from pg_prepared_statements;\n\\bind_named p1 4\n\\g\n\\close_prepared p1\nselect count(*) as still_prepared from pg_prepared_statements;\n' | psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner"

 name | from_sql | parameter_types 
------+----------+-----------------
 p1   | f        | {integer}
(1 row)

  name  
--------
 Edsger
(1 row)


 still_prepared 
----------------
              0
(1 row)
```

`\parse p1` sends a Parse with that name and no Execute, so nothing is returned - the blank line after the command is the whole of its output. The catalogue then shows `p1` with `from_sql` `f`, because psql used the protocol rather than the SQL command, and `parameter_types` `{integer}`, inferred from `id = $1`. `\bind_named p1 4` binds the named statement to one value, `\g` executes it, and `\close_prepared p1` sends a Close message, after which the catalogue is empty again.

That is the whole extended protocol from a shell, which makes psql the quickest way to find out what the server will make of a parameterised statement before you write it into an application.

## What the statistics view makes of it

`pg_stat_statements` is where the argument for binding stops being aesthetic. Five formatted queries and five bound ones, and then a count:

```console runnable
$ cd /home/learner/lab/bind && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select pg_stat_statements_reset()" > /dev/null && for i in 1 2 3 4 5; do python3 bind.py formatted $i > /dev/null; done && for i in 1 2 3 4 5; do python3 bind.py bound $i > /dev/null; done && psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select calls, query from pg_stat_statements where query like '%from people where id%' order by calls" && psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select count(*) as rows, count(distinct queryid) as ids, count(distinct query) as texts from pg_stat_statements where query like '%from people where id%'"
 calls |                 query                 
-------+---------------------------------------
     5 | select name from people where id = $1
     5 | select name from people where id = $1
(2 rows)

 rows | ids | texts 
------+-----+-------
    2 |   2 |     1
(1 row)
```

Two rows, whose text is **identical**, and the second query proves it: two rows, two distinct `queryid` values, one distinct query text. The five formatted queries collapsed into one entry because the view normalises constants, replacing the literal with `$1`. The five bound queries are one entry because they were always one statement. They display the same and they are not the same entry, because the identifier is a hash of the parsed statement and a constant is not a parameter.

So binding does not save you from an unreadable statistics view - normalisation does that - but it does mean the two paths never merge, and a workload that uses both will show every query twice.

PostgreSQL 18 normalises one more thing, and it is a welcome one:

```console runnable
$ cd /home/learner/lab/bind && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select pg_stat_statements_reset()" > /dev/null && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select count(*) from people where id in (1,2,3)" > /dev/null && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select count(*) from people where id in (1,2,3,4)" > /dev/null && psql -w -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "select calls, query from pg_stat_statements where query like '%in (%' order by query"
 calls |                          query                          
-------+---------------------------------------------------------
     2 | select count(*) from people where id in ($1 /*, ... */)
(1 row)
```

`in (1,2,3)` and `in (1,2,3,4)` are one entry with two calls, displayed as **`in ($1 /*, ... */)`**. Before this, a list of constants made one statistics entry per list length, which is how a single application could fill the view on its own. The comment in the normalised text is the view telling you it has folded a list down.

## Where the values are written down

A bound statement's log line has `$1` in it and not the value, which is a problem the first time you have to debug one. There are two places the values appear, and neither of them is `log_statement`:

```console runnable
$ cd /home/learner/lab/bind && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "alter system set log_min_duration_statement = 0" > /dev/null && pg_ctl -D a reload > /dev/null && sleep 1 && : > a/server.log && python3 bind.py bound 3 > /dev/null && sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/" a/server.log
TIME [PID] learner@postgres LOG:  duration: N ms  parse <unnamed>: select name from people where id = $1
TIME [PID] learner@postgres LOG:  duration: N ms  bind <unnamed>: select name from people where id = $1
TIME [PID] learner@postgres DETAIL:  Parameters: $1 = '3'
TIME [PID] learner@postgres LOG:  execute <unnamed>: select name from people where id = $1
TIME [PID] learner@postgres DETAIL:  Parameters: $1 = '3'
TIME [PID] learner@postgres LOG:  duration: N ms
```

With `log_min_duration_statement = 0` the server logs each protocol step separately - `parse <unnamed>`, `bind <unnamed>`, `execute <unnamed>` - and hangs a **`DETAIL:  Parameters: $1 = '3'`** off the Bind and off the Execute. That is duration logging doing it, not statement logging: turning on `log_statement = 'all'` alone gets you the statement and never the values. The last bare `duration:` line is the whole round trip.

The values are logged in full by default, and that is a decision worth making deliberately:

```console runnable
$ cd /home/learner/lab/bind && : > a/server.log && printf 'select length($1::text)\n\\bind %s \\g\n' "$(python3 -c 'print("x"*60)')" | psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" > /dev/null && grep "Parameters" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/" && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "alter system set log_parameter_max_length = 10" > /dev/null && pg_ctl -D a reload > /dev/null && sleep 1 && : > a/server.log && printf 'select length($1::text)\n\\bind %s \\g\n' "$(python3 -c 'print("x"*60)')" | psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" > /dev/null && grep "Parameters" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/"
TIME [PID] learner@postgres DETAIL:  Parameters: $1 = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'
TIME [PID] learner@postgres DETAIL:  Parameters: $1 = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'
TIME [PID] learner@postgres DETAIL:  Parameters: $1 = 'xxxxxxxxxx...'
TIME [PID] learner@postgres DETAIL:  Parameters: $1 = 'xxxxxxxxxx...'
```

Sixty characters, logged twice, once for the Bind and once for the Execute. `log_parameter_max_length = 10` cuts each to ten characters and a `...`. The setting exists because parameters are the user's data: a log that records every parameter in full is a log that contains every email address, every search term and every password your application ever passed to the database. Ten is a reasonable number for debugging and zero turns it off entirely.

The second place is an error, and there the default is the opposite:

```console runnable
$ cd /home/learner/lab/bind && : > a/server.log && python3 bind.py errparams > /dev/null 2>&1 && grep -E "ERROR|parameters" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/" && echo "--- with log_parameter_max_length_on_error set" && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "alter system set log_parameter_max_length_on_error = -1" > /dev/null && pg_ctl -D a reload > /dev/null && sleep 1 && : > a/server.log && python3 bind.py errparams > /dev/null 2>&1 && grep -E "ERROR|parameters" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/"
TIME [PID] learner@postgres ERROR:  duplicate key value violates unique constraint "people_pkey"
--- with log_parameter_max_length_on_error set
TIME [PID] learner@postgres ERROR:  duplicate key value violates unique constraint "people_pkey"
TIME [PID] learner@postgres CONTEXT:  unnamed portal with parameters: $1 = '1', $2 = 'a-name-long-enough-to-be-truncated'
```

A bound `INSERT` that violates the primary key logs the `ERROR` and nothing else, because `log_parameter_max_length_on_error` defaults to **0**: the values of a failed statement are not recorded at all. Set it to `-1` and the same failure carries a **`CONTEXT:  unnamed portal with parameters: $1 = '1', $2 = '...'`** line, which is usually the only way to find out which row broke a batch. Note that the error path calls it `parameters` in lower case while the duration path calls it `Parameters` - a detail that matters only when you are writing the grep.

## Clearing up

Reset the settings this lesson changed, stop the cluster, remove the folder:

```console runnable
$ cd /home/learner/lab/bind && psql -w -q -d "host=127.0.0.1 port=6291 dbname=postgres user=learner" -c "alter system reset all" > /dev/null && pg_ctl -D a -m fast stop && cd /home/learner/lab && rm -rf bind && ls bind 2>&1
waiting for server to shut down.... done
server stopped
ls: cannot access 'bind': No such file or directory
```

The course cluster is untouched; everything here lived on port 6291.

```quiz
id: q-pb-log-prefix
question: "With `log_statement = 'all'`, a line in the log reads `execute <unnamed>: select name from people where id = $1`. What does that tell you about how the query arrived?"
options:
  - text: "It arrived by the extended query protocol, with the value sent separately from the statement."
    correct: true
    explain: "`execute` is the prefix for an Execute message. The statement text still holds `$1` because the parser never saw the value."
  - text: "It arrived by the simple query protocol and the server replaced the literal with `$1` before logging it."
    why: "The simple protocol logs with the prefix `statement:` and logs the text exactly as it was sent, literals included. No substitution happens at log time."
  - text: "It was a `PREPARE` statement, because only prepared statements use `$1`."
    why: "A SQL-level `PREPARE` would be logged as a statement. `$1` is protocol notation for any parameter, prepared or not."
  - text: "The client failed to substitute the value and sent the placeholder by mistake."
    why: "`$1` in the log is the normal, correct result of binding. The value went in the Bind message."
```

```quiz
id: q-pb-column-as-parameter
question: "Why is `cur.execute(\"select %s from people\", (\"name\",))` a worse bug than `cur.execute(\"select count(*) from %s\", (\"people\",))`?"
options:
  - text: "It does not fail - it selects the constant string, once per row - so the mistake reaches production silently."
    correct: true
    explain: "`select $1 from people` is a valid query over a constant. It returns `('name',)` per row, and nothing in the stack says anything is wrong."
  - text: "It is slower, because the server has to evaluate the constant for every row."
    why: "Evaluating a constant is free. The problem is that the answer is wrong, not that it is expensive."
  - text: "It drops the table, because a column name can carry an injection."
    why: "The value is a parameter, so it is data. It cannot change the statement at all - that is the point of binding."
  - text: "Both fail the same way, with a syntax error at or near `$1`."
    why: "Only the table-name version fails. A parameter is a legal expression in a select list and an illegal one in a `FROM` clause."
```

```quiz
id: q-pb-any-over-in
question: "In psycopg 3, what does `where id = any(%s)` with a Python list give you that `where id in %s` with a tuple does not?"
options:
  - text: "It works at all, and it handles the empty collection without a special case."
    correct: true
    explain: "`in %s` becomes `in $1` and fails with a syntax error in psycopg 3. `= any('{}')` is a legal comparison that matches nothing."
  - text: "It is faster, because an array comparison uses an index and an `IN` list does not."
    why: "Both can use an index. The difference is that one of them is valid SQL after binding and the other is not."
  - text: "It allows more than 65535 values, because an array counts as one parameter."
    why: "An array is indeed one parameter, but the `in` form is not an alternative with a lower limit - it does not work at all."
  - text: "Nothing - they are two spellings of the same thing, as they were in psycopg 2."
    why: "`in %s` with a tuple was a psycopg 2 idiom. In psycopg 3 neither cursor class accepts it."
```

```quiz
id: q-pb-int-parameter-type
question: "psycopg runs `select name from people where id = %s` with the Python value `1`. What does `pg_prepared_statements.parameter_types` report?"
options:
  - text: "`smallint`, because the driver picks the narrowest integer type that holds the value."
    correct: true
    explain: "The same query text with `100000` reports `integer` and with a trillion reports `bigint`. The type comes from the value, not the column."
  - text: "`integer`, because that is the type of the column being compared."
    why: "The parameter type is what the client declared, not what the column is. The server will coerce it to compare."
  - text: "`unspecified`, because psycopg always lets the server infer integer types."
    why: "It sends no type for a `str` and a `None`. For an `int` it sends a real OID."
  - text: "`bigint`, because Python integers are unbounded."
    why: "Python integers are unbounded, which is exactly why the driver measures the value before choosing."
```

```quiz
id: q-pb-indeterminate
question: "`cur.execute(\"select pg_typeof(%s)\", (\"x\",))` fails with `could not determine data type of parameter $1`. Why?"
options:
  - text: "A `str` is sent with no declared type, and `pg_typeof` accepts anything, so nothing in the statement tells the parser what `$1` is."
    correct: true
    explain: "The fix is a cast in the SQL - `%s::text` - which gives the parser the type the client did not declare."
  - text: "`pg_typeof` cannot be used with parameters at all."
    why: "It can, with a cast. The function is not the problem; the absence of any type information is."
  - text: "psycopg does not know how to send a string, so it sends nothing."
    why: "It sends the string. It sends it with a parameter type of zero, meaning unspecified, which is a different thing."
  - text: "The statement needs to be prepared first, and only a prepared statement carries types."
    why: "Preparing it fails with the same error, because the error comes from parse analysis."
```

```quiz
id: q-pb-prepare-threshold
question: "A psycopg connection runs the same parameterised query seven times. At which execution does a named prepared statement appear on the server?"
options:
  - text: "The sixth, because `prepare_threshold` defaults to 5."
    correct: true
    explain: "Five executions go as `execute <unnamed>` and the sixth and seventh as `execute _pg3_0`, which the server's log shows directly."
  - text: "The first, because psycopg prepares every parameterised query."
    why: "That is what `prepare=True` or `prepare_threshold=0` does. The default waits."
  - text: "Never, unless you call `PREPARE` yourself."
    why: "SQL `PREPARE` is a different mechanism. The driver prepares over the protocol, and `from_sql` is `f` for those."
  - text: "The fifth, because the threshold counts from zero."
    why: "Five executions leave the catalogue empty. The threshold is the number of times it must have been seen before being named."
```

```quiz
id: q-pb-discard-all-cache
question: "A transaction-pooling pgbouncer runs `DISCARD ALL` when it releases a server connection. What does that do to a driver that has prepared statements on it?"
options:
  - text: "The driver's next use of a prepared name fails with `prepared statement does not exist`, because its cache was not told."
    correct: true
    explain: "`DISCARD ALL` deallocates everything. The driver still believes `_pg3_0` is there and sends a Bind for it."
  - text: "Nothing, because `DISCARD ALL` leaves prepared statements alone."
    why: "Deallocating prepared statements is one of the things it does, along with resetting settings and dropping temporary tables."
  - text: "The driver re-prepares automatically before the statement is sent, so it is invisible."
    why: "It recovers after the error, not before it. One query fails first."
  - text: "The connection is closed by the server, so the pool opens a new one."
    why: "The connection is fine. Only that one statement fails."
```

```quiz
id: q-pb-where-values-are-logged
question: "`log_statement = 'all'` is on and a bound query's log line ends in `$1`. What do you turn on to see the value?"
options:
  - text: "Duration logging - `log_min_duration_statement` - which hangs a `DETAIL` line carrying the parameters off the Bind and the Execute."
    correct: true
    explain: "Statement logging never prints values. The `DETAIL:  Parameters: $1 = '3'` line comes from the duration path."
  - text: "`log_parameter_max_length`, which switches parameter logging on."
    why: "It only bounds how much of each value is printed once something else is printing them. Its default already allows full values."
  - text: "`log_statement = 'verbose'`, which adds the values."
    why: "The settings are `none`, `ddl`, `mod` and `all`. There is no verbose level."
  - text: "Nothing - a bound parameter's value is never written to the log."
    why: "It is written in two places, by duration logging and, for a failure, by `log_parameter_max_length_on_error`."
```

```quiz
id: q-pb-two-rows-one-text
question: "`pg_stat_statements` holds two rows whose `query` text is character for character identical, with a different `queryid` each. How did that happen?"
options:
  - text: "One came from a query with a literal that the view normalised to `$1`, the other from a query that already had a parameter there."
    correct: true
    explain: "Normalisation makes the texts match. The identifier is a hash of the parsed statement, where a constant and a parameter are not the same thing."
  - text: "The view has a bug that duplicates entries when a statement is prepared."
    why: "Preparing changes nothing - all seven executions of a prepared query share one entry."
  - text: "They came from two different databases, which the view keeps apart."
    why: "True in general, but the query here would then differ in `dbid` rather than in how the text was produced."
  - text: "One is the simple protocol and one the extended, and the view tracks the protocol."
    why: "The view does not record the protocol. What it records is the jumble of the parsed statement."
```

Binding sends the statement and the values in separate messages. The statement is parsed with `$1` still a hole in it, so nothing a value contains can change what the statement means. That is a property of the protocol, not of any driver's quoting.

The server's log tells you which path a query took. `statement:` is the simple query protocol and the text holds the literals; `execute <unnamed>:` is the extended protocol and the text holds `$1`. Five calls with five different values produce five distinct texts in the first case and one in the second, which is what every tool that groups by query text sees.

In psycopg, `%s` is not string formatting. The driver rewrites it to `$1` and sends the value separately. `%(name)s` takes a mapping instead of a sequence. A literal percent must be doubled when parameters are passed and must not be when they are not, which means adding a parameter to a working `LIKE` query can break the pattern beside it.

`ClientCursor` does the substitution in the client and sends the finished string. `mogrify` shows what it would send - an `int` bare, a `str` quoted, an apostrophe doubled, `None` as `NULL`. It is safe, because the driver does the quoting with the encoding in hand, and it is still the simple protocol.

psycopg sends a Python `int` as the narrowest integer type that holds it: `smallint`, then `integer`, then `bigint`, decided per value. `float`, `bool` and `date` go as themselves. A `str` and a `None` are sent with no type at all, and the server resolves them from context, defaulting to `text`.

An untyped parameter needs the statement around it to say what it is. `$1 + 1` is enough; `$1 + $2` is not, and gives `operator is not unique: unknown + unknown`. `pg_typeof(%s)` gives `could not determine data type of parameter $1`. Write the cast - `%s::int`, `%s::jsonb` - wherever the parser has nothing to go on.

A parameter is a value, never a name. `from %s` fails with `syntax error at or near "$1"`; `select %s from t` does not fail, and quietly returns a constant. Compose identifiers with `psycopg.sql.SQL` and `sql.Identifier`, which quotes them and turns an injected identifier into a `relation does not exist` error.

A collection is one parameter. In psycopg 3 `in %s` does not work in either cursor class; `= any(%s)` with a list does, and it is also the form that survives an empty collection, because `in ()` is a syntax error while `= any('{}')` returns nothing.

The extended protocol carries one statement per Parse. With no parameters psycopg uses the simple protocol and `select 1; select 2` runs both; with one parameter the same text is refused with `cannot insert multiple commands into a prepared statement`.

There are two ceilings and the first one is usually not the parameter limit. A select list stops at 1664 output columns, raised by the server. The parameter count stops at 65535, refused by libpq before anything is sent, because the protocol field is sixteen bits. For a bulk insert, use `executemany` or `COPY` rather than one placeholder per row.

`prepare_threshold` defaults to 5, so the sixth execution of the same query text gets a name like `_pg3_0` and the Parse is reused. `prepare=True` prepares at once, `prepare=False` never does, `prepare_threshold=None` disables it for the connection. `executemany` prepares immediately. `pg_prepared_statements` lists both kinds, with `from_sql` true only for the SQL `PREPARE` command.

`DEALLOCATE ALL` and `DISCARD ALL` remove prepared statements without telling the driver, so the next use of a cached name fails with `prepared statement "_pg3_0" does not exist`. A pooler in transaction mode runs `DISCARD ALL` on every release, which is why its `max_prepared_statements` and the driver's threshold have to be decided together.

psql binds too, from version 16 onward - `\bind` with `\g`, and `\parse`, `\bind_named` and `\close_prepared` for a named statement. None of it works through `-c`, which sends its argument as SQL.

Parameter values are never printed by statement logging. Duration logging prints them, as a `DETAIL:  Parameters:` line off the Bind and the Execute, bounded by `log_parameter_max_length`, which defaults to printing them in full. A failed statement prints nothing until `log_parameter_max_length_on_error` is set, which defaults to 0, and the error path spells it `parameters` in lower case.

`pg_stat_statements` normalises constants to `$1`, so a bound query and a built one can display identical text under two different `queryid` values. PostgreSQL 18 also folds a list of constants down to `in ($1 /*, ... */)`, which stops one application filling the view with one query at every list length.

## Practical tasks

```task
id: pb-t1
title: "The two paths, and what the server writes down"
folder: /home/learner/lab/pb-t1
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/pb-t1
  if [ -d $W/a ]; then $B/pg_ctl -D $W/a -m immediate stop > /dev/null 2>&1 || true; fi
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  printf '%s\n' "port = 6301" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'bind-one'" "shared_preload_libraries = 'pg_stat_statements'" "log_statement = 'all'" "log_line_prefix = '%m [%p] %q%u@%d '" >> a/postgresql.conf
  $B/pg_ctl -D a -l a/server.log -w start > /dev/null
  S="host=127.0.0.1 port=6301 dbname=postgres user=learner"
  psql -w -X -q -d "$S" -c "create extension pg_stat_statements"
  psql -w -X -q -d "$S" -c "create table people (id int primary key, name text, email text, born date)"
  psql -w -X -q -d "$S" -c "insert into people values (1,'Ada','ada@example.invalid','1815-12-10'),(2,'Grace','grace@example.invalid','1906-12-09'),(3,'Alan','alan@example.invalid','1912-06-23'),(4,'Edsger','edsger@example.invalid','1930-05-11'),(5,'Barbara','barbara@example.invalid','1926-08-27')"
  cat > b1.py <<'PYEOF'
  import datetime
  import sys
  
  import psycopg
  from psycopg import ClientCursor
  
  DSN = "host=127.0.0.1 port=6301 dbname=postgres user=learner"
  
  
  def conn(**kw):
      return psycopg.connect(DSN, autocommit=True, **kw)
  
  
  def err(fn):
      try:
          return fn()
      except Exception as e:
          return "%s: %s" % (type(e).__name__, str(e).strip().split("\n")[0])
  
  
  def formatted(i):
      with conn() as c, c.cursor() as cur:
          q = "select name from people where id = %s" % i
          print("the string the client built:", q)
          print("the server answered:", cur.execute(q).fetchone()[0])
  
  
  def bound(i):
      with conn() as c, c.cursor() as cur:
          cur.execute("select name from people where id = %s", (int(i),))
          print("the string the client sent: select name from people where id = %s")
          print("the server answered:", cur.fetchone()[0])
  
  
  def mogrify():
      with conn(cursor_factory=ClientCursor) as c, c.cursor() as cur:
          q = "select name from people where id = %s"
          print("mogrify of an int: ", cur.mogrify(q, (3,)))
          print("mogrify of a str:  ", cur.mogrify(q, ("3",)))
          print("mogrify of a quote:", cur.mogrify(q, ("O'Hara",)))
          print("mogrify of None:   ", cur.mogrify(q, (None,)))
          print("and it answers:    ", cur.execute(q, (3,)).fetchone()[0])
  
  
  def percent():
      with conn() as c, c.cursor() as cur:
          print("named placeholders:",
                cur.execute("select name from people where id = %(who)s",
                            {"who": 2}).fetchone()[0])
          print("a literal percent: ",
                cur.execute("select 'a%%b' like %s", ("a%b",)).fetchone()[0])
          print("a percent with no parameters:",
                err(lambda: cur.execute("select 'a%b' like 'a%b'").fetchone()[0]))
          print("too few parameters:",
                err(lambda: cur.execute("select %s, %s", (1,)).fetchone()))
          print("too many parameters:",
                err(lambda: cur.execute("select %s", (1, 2)).fetchone()))
          print("a dict for positional placeholders:",
                err(lambda: cur.execute("select %s", {"a": 1}).fetchone()))
  
  
  def inferred():
      q = ("select name from people where id = %s and name = %s "
           "and born = %s")
      cases = [("id = 1", q, (1, "Ada", datetime.date(1815, 12, 10))),
               ("id = 100000", q, (100000, "Ada", datetime.date(1815, 12, 10))),
               ("id = 10**12", q, (10 ** 12, "Ada", datetime.date(1815, 12, 10))),
               ("float and bool", "select %s, %s", (1.5, True)),
               ("date and float", "select %s, %s",
                (datetime.date(2026, 1, 1), 2.5)),
               ("two strs", "select %s, %s", ("x", "y")),
               ("two Nones", "select %s, %s", (None, None))]
      for label, text, vs in cases:
          with conn() as c, c.cursor() as cur:
              cur.execute(text, vs, prepare=True)
              r = cur.execute("select parameter_types::text "
                              "from pg_prepared_statements",
                              prepare=False).fetchone()
              print("%-15s -> %s" % (label, r[0]))
  
  
  def cast():
      with conn() as c, c.cursor() as cur:
          print("a str where an int is wanted:  ",
                err(lambda: cur.execute("select %s + 1", ("2",)).fetchone()[0]))
          print("two strs and no column in sight:",
                err(lambda: cur.execute("select %s + %s", ("2", "3")).fetchone()))
          print("the same two with casts:       ",
                err(lambda: cur.execute("select %s::int + %s::int",
                                        ("2", "3")).fetchone()[0]))
          print("nothing at all to infer from:  ",
                err(lambda: cur.execute("select pg_typeof(%s)", ("x",)).fetchone()))
          print("with a cast it is answerable:  ",
                err(lambda: cur.execute("select pg_typeof(%s::text)::text",
                                        ("x",)).fetchone()[0]))
  
  
  if __name__ == "__main__":
      a = sys.argv[1:]
      {"formatted": lambda: formatted(a[1]), "bound": lambda: bound(a[1]),
       "mogrify": mogrify, "percent": percent, "inferred": inferred,
       "cast": cast}[a[0]]()
  PYEOF
  echo "setup done"
goal: |
  A cluster is running on port 6301 logging every statement with the user and the database in the prefix, with pg_stat_statements preloaded and a people table of five rows. b1.py is already written, with six subcommands over it - formatted, bound, mogrify, percent, inferred and cast. Show the server the same query twice, once built and once bound, and then find out what it was told the parameters were.
  paths.txt: the cluster and the setting that makes this readable, then one query the client built with the line the server logged for it, then the same query with a parameter and its line, then five of each counted as log lines and as distinct texts.
  client.txt: what the client would have sent instead for an int, a str, a value with an apostrophe in it and None, then six readings of the placeholder, from named placeholders and a literal per cent to the three ways of getting the count wrong.
  types.txt: the type the server was told each parameter was, for seven sets of values, read out of the catalogue rather than out of the driver.
  infer.txt: five cases where there is little or nothing to infer from, from a str where an int is wanted to a parameter with no context at all, and what a cast does to each.
hints:
  - 'Mask the timestamp and the bracketed PID before writing a log line down, or the file will not reproduce.'
  - 'The two log lines are not the same shape: one says statement and the other says execute, and that difference is the whole section.'
  - 'Truncating the log before each measurement is what makes counting the lines afterwards meaningful.'
  - 'A client-side cursor has a mogrify method that returns the string it would have sent, without sending it.'
  - 'pg_prepared_statements carries parameter_types, which is what the server was told rather than what the driver guessed.'
  - 'A parameter is prepared only once the driver has decided to name the statement, so ask for prepare=True rather than hoping.'
solution: |
  cd /home/learner/lab/pb-t1
  W=/home/learner/lab/pb-t1
  S="host=127.0.0.1 port=6301 dbname=postgres user=learner"
  M='s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /'
  echo "=== the cluster, and the setting that makes this readable" > $W/paths.txt
  psql -w -X -d "$S" -c "select current_setting('cluster_name') as cluster, current_setting('port') as port, current_setting('log_statement') as log_statement" >> $W/paths.txt
  echo "--- a query the client built" >> $W/paths.txt
  : > a/server.log
  python3 b1.py formatted 3 >> $W/paths.txt
  grep -E "statement:" a/server.log | sed -E "$M" >> $W/paths.txt
  echo "--- the same query with a parameter" >> $W/paths.txt
  : > a/server.log
  python3 b1.py bound 3 >> $W/paths.txt
  grep -E "statement:|execute" a/server.log | sed -E "$M" >> $W/paths.txt
  echo "--- five of each, as the server counted them" >> $W/paths.txt
  : > a/server.log
  for i in 1 2 3 4 5; do python3 b1.py formatted $i > /dev/null; done
  printf "formatted: %s log lines, %s distinct texts\n" "$(grep -c 'statement: select name' a/server.log)" "$(grep 'statement: select name' a/server.log | sed -E 's/.*statement: //' | sort -u | grep -c '')" >> $W/paths.txt
  : > a/server.log
  for i in 1 2 3 4 5; do python3 b1.py bound $i > /dev/null; done
  printf "bound:     %s log lines, %s distinct texts\n" "$(grep -c 'execute <unnamed>: select name' a/server.log)" "$(grep 'execute <unnamed>: select name' a/server.log | sed -E 's/.*execute <unnamed>: //' | sort -u | grep -c '')" >> $W/paths.txt
  echo "=== what the client would have sent instead" > $W/client.txt
  python3 b1.py mogrify >> $W/client.txt
  echo "--- and what the placeholder is not" >> $W/client.txt
  python3 b1.py percent >> $W/client.txt
  echo "=== what the server was told the types were" > $W/types.txt
  python3 b1.py inferred >> $W/types.txt
  echo "=== when there is nothing to infer from" > $W/infer.txt
  python3 b1.py cast >> $W/infer.txt
  cd $W
  for F in paths.txt client.txt types.txt infer.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' paths.txt client.txt types.txt infer.txt
  ls -1 paths.txt client.txt types.txt infer.txt
checks:
  - name: "the two paths, and the line each one wrote"
    run: cd /home/learner/lab/pb-t1 && test -s paths.txt && cat paths.txt
    expect: |
      === the cluster, and the setting that makes this readable
       cluster  | port | log_statement
      ----------+------+---------------
       bind-one | 6301 | all
      (1 row)
      
      --- a query the client built
      the string the client built: select name from people where id = 3
      the server answered: Alan
      TIME [PID] learner@postgres LOG:  statement: select name from people where id = 3
      --- the same query with a parameter
      the string the client sent: select name from people where id = %s
      the server answered: Alan
      TIME [PID] learner@postgres LOG:  execute <unnamed>: select name from people where id = $1
      --- five of each, as the server counted them
      formatted: 5 log lines, 5 distinct texts
      bound:     5 log lines, 1 distinct texts
  - name: "what the client would have sent instead"
    run: cd /home/learner/lab/pb-t1 && test -s client.txt && cat client.txt
    expect: |
      === what the client would have sent instead
      mogrify of an int:  select name from people where id = 3
      mogrify of a str:   select name from people where id = '3'
      mogrify of a quote: select name from people where id = 'O''Hara'
      mogrify of None:    select name from people where id = NULL
      and it answers:     Alan
      --- and what the placeholder is not
      named placeholders: Grace
      a literal percent:  True
      a percent with no parameters: True
      too few parameters: ProgrammingError: the query has 2 placeholders but 1 parameters were passed
      too many parameters: ProgrammingError: the query has 1 placeholders but 2 parameters were passed
      a dict for positional placeholders: TypeError: positional placeholders (%s) require a sequence of parameters
  - name: "what the server was told the types were"
    run: cd /home/learner/lab/pb-t1 && test -s types.txt && cat types.txt
    expect: |
      === what the server was told the types were
      id = 1          -> {smallint,text,date}
      id = 100000     -> {integer,text,date}
      id = 10**12     -> {bigint,text,date}
      float and bool  -> {"double precision",boolean}
      date and float  -> {date,"double precision"}
      two strs        -> {text,text}
      two Nones       -> {text,text}
  - name: "when there is nothing to infer from"
    run: cd /home/learner/lab/pb-t1 && test -s infer.txt && cat infer.txt
    expect: |
      === when there is nothing to infer from
      a str where an int is wanted:   3
      two strs and no column in sight: AmbiguousFunction: operator is not unique: unknown + unknown
      the same two with casts:        5
      nothing at all to infer from:   IndeterminateDatatype: could not determine data type of parameter $1
      with a cast it is answerable:   text
```

```task
id: pb-t2
title: "What cannot be a parameter, and what to write instead"
folder: /home/learner/lab/pb-t2
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/pb-t2
  if [ -d $W/a ]; then $B/pg_ctl -D $W/a -m immediate stop > /dev/null 2>&1 || true; fi
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  printf '%s\n' "port = 6302" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'bind-two'" "log_statement = 'all'" "log_line_prefix = '%m [%p] %q%u@%d '" >> a/postgresql.conf
  $B/pg_ctl -D a -l a/server.log -w start > /dev/null
  S="host=127.0.0.1 port=6302 dbname=postgres user=learner"
  psql -w -X -q -d "$S" -c "create table people (id int primary key, name text, email text, born date)"
  psql -w -X -q -d "$S" -c "insert into people values (1,'Ada','ada@example.invalid','1815-12-10'),(2,'Grace','grace@example.invalid','1906-12-09'),(3,'Alan','alan@example.invalid','1912-06-23'),(4,'Edsger','edsger@example.invalid','1930-05-11'),(5,'Barbara','barbara@example.invalid','1926-08-27')"
  cat > b2.py <<'PYEOF'
  import sys
  
  import psycopg
  from psycopg import ClientCursor, sql
  
  DSN = "host=127.0.0.1 port=6302 dbname=postgres user=learner"
  
  
  def conn(**kw):
      return psycopg.connect(DSN, autocommit=True, **kw)
  
  
  def err(fn):
      try:
          return fn()
      except Exception as e:
          return "%s: %s" % (type(e).__name__, str(e).strip().split("\n")[0])
  
  
  def ident():
      with conn() as c, c.cursor() as cur:
          print("a table name as a parameter:",
                err(lambda: cur.execute("select count(*) from %s",
                                        ("people",)).fetchone()))
          print("a column name as a parameter:",
                err(lambda: cur.execute("select %s from people where id = 1",
                                        ("name",)).fetchone()))
          q = sql.SQL("select {col} from {tbl} where id = %s").format(
              col=sql.Identifier("name"), tbl=sql.Identifier("people"))
          print("composed instead:", q.as_string(c))
          print("and it answers:  ", cur.execute(q, (4,)).fetchone()[0])
          bad = sql.SQL("select count(*) from {tbl}").format(
              tbl=sql.Identifier('people"; drop table people --'))
          print("a hostile name, composed:", bad.as_string(c))
          print("and the server's answer: ", err(lambda: cur.execute(bad).fetchone()))
          print("the table is still here: ",
                cur.execute("select count(*) from people").fetchone()[0])
  
  
  def lists():
      with conn() as c, c.cursor() as cur:
          print("a tuple for IN:        ",
                err(lambda: cur.execute(
                    "select count(*) from people where id in %s",
                    ((1, 3, 5),)).fetchone()))
          print("a list for = any:      ",
                err(lambda: cur.execute(
                    "select count(*) from people where id = any(%s)",
                    ([1, 3, 5],)).fetchone()[0]))
          print("an empty list for = any:",
                err(lambda: cur.execute(
                    "select count(*) from people where id = any(%s)",
                    ([],)).fetchone()[0]))
          print("an empty IN written out:",
                err(lambda: cur.execute(
                    "select count(*) from people where id in ()").fetchone()))
      with conn(cursor_factory=ClientCursor) as c, c.cursor() as cur:
          q = "select count(*) from people where id in %s"
          print("client side, the tuple becomes:", cur.mogrify(q, ((1, 3, 5),)))
          print("and the server says:           ",
                err(lambda: cur.execute(q, ((1, 3, 5),)).fetchone()))
  
  
  def multi():
      two = "select 1; select 2"
      with conn() as c, c.cursor() as cur:
          print("two statements, no parameters:",
                err(lambda: cur.execute(two).fetchone()))
      with conn() as c, c.cursor() as cur:
          print("two statements, one parameter:",
                err(lambda: cur.execute("select 1; select %s", (2,)).fetchone()))
      with conn(cursor_factory=ClientCursor) as c, c.cursor() as cur:
          print("two statements through a client cursor:",
                err(lambda: cur.execute("select 1; select %s", (2,)).fetchone()))
  
  
  def limit(shape, n):
      n = int(n)
      if shape == "select":
          q = "select " + ", ".join(["%s"] * n)
          get = lambda: len(cur.execute(q, list(range(n))).fetchone())
      else:
          q = ("select count(*) from people where id = any(array["
               + ", ".join(["%s"] * n) + "])")
          get = lambda: cur.execute(q, list(range(n))).fetchone()[0]
      with conn() as c, c.cursor() as cur:
          print("%-7s %5d parameters -> %s" % (shape, n, err(get)))
  
  
  if __name__ == "__main__":
      a = sys.argv[1:]
      {"ident": ident, "lists": lists, "multi": multi,
       "limit": lambda: limit(a[1], a[2])}[a[0]]()
  PYEOF
  echo "setup done"
goal: |
  A cluster is running on port 6302 with the same five-row people table, and b2.py is already written, with four subcommands - ident, lists, multi and limit. Find the three things a parameter cannot be, write each of them the way that works, and then find the two ceilings that bound how many parameters one statement may carry.
  ident.txt: a table name and a column name offered as parameters and refused, then the same query composed instead with the string it produced and the answer it got, then a hostile identifier composed and what the server made of it, and the table still standing afterwards.
  lists.txt: a tuple offered to IN and refused, the same values as one array parameter and accepted, the empty case both ways, and what a client-side cursor turns the tuple into before it fails too.
  multi.txt: two statements in one string with no parameters, the same two with one parameter, and the same two through a client-side cursor.
  limits.txt: the column ceiling either side of its boundary and the parameter ceiling either side of its own, then the table counted once more to show nothing above it was destructive.
hints:
  - 'psycopg has a sql module whose Identifier quotes a name for you, and as_string shows you what it built.'
  - 'A hostile identifier is worth composing deliberately: the quoting is what makes the result harmless rather than the intention.'
  - 'IN wants a list of expressions and a parameter is one expression, so the shape that works is = any() over an array.'
  - 'An empty array is still an array, which is why one of these two spellings has an answer and the other has not.'
  - 'The two ceilings are different numbers in different places: one is counted in result columns and one in parameters.'
  - 'limit takes a shape and a count, so ask it for each ceiling twice, once below and once above.'
solution: |
  cd /home/learner/lab/pb-t2
  W=/home/learner/lab/pb-t2
  S="host=127.0.0.1 port=6302 dbname=postgres user=learner"
  echo "=== what cannot be a parameter, and what to write instead" > $W/ident.txt
  python3 b2.py ident >> $W/ident.txt
  echo "=== a list is one parameter, not a parameter list" > $W/lists.txt
  python3 b2.py lists >> $W/lists.txt
  echo "=== one statement at a time" > $W/multi.txt
  python3 b2.py multi >> $W/multi.txt
  echo "=== the two ceilings" > $W/limits.txt
  python3 b2.py limit select 1664 >> $W/limits.txt
  python3 b2.py limit select 1665 >> $W/limits.txt
  python3 b2.py limit where 65535 >> $W/limits.txt
  python3 b2.py limit where 65536 >> $W/limits.txt
  echo "--- and the table survived all of it" >> $W/limits.txt
  psql -w -X -d "$S" -c "select count(*) as people from people" >> $W/limits.txt
  cd $W
  for F in ident.txt lists.txt multi.txt limits.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' ident.txt lists.txt multi.txt limits.txt
  ls -1 ident.txt lists.txt multi.txt limits.txt
checks:
  - name: "what cannot be a parameter"
    run: cd /home/learner/lab/pb-t2 && test -s ident.txt && cat ident.txt
    expect: |
      === what cannot be a parameter, and what to write instead
      a table name as a parameter: SyntaxError: syntax error at or near "$1"
      a column name as a parameter: ('name',)
      composed instead: select "name" from "people" where id = %s
      and it answers:   Edsger
      a hostile name, composed: select count(*) from "people""; drop table people --"
      and the server's answer:  UndefinedTable: relation "people"; drop table people --" does not exist
      the table is still here:  5
  - name: "a list is one parameter, not a parameter list"
    run: cd /home/learner/lab/pb-t2 && test -s lists.txt && cat lists.txt
    expect: |
      === a list is one parameter, not a parameter list
      a tuple for IN:         SyntaxError: syntax error at or near "$1"
      a list for = any:       3
      an empty list for = any: 0
      an empty IN written out: SyntaxError: syntax error at or near ")"
      client side, the tuple becomes: select count(*) from people where id in '(1,3,5)'
      and the server says:            SyntaxError: syntax error at or near "'(1,3,5)'"
  - name: "one statement at a time"
    run: cd /home/learner/lab/pb-t2 && test -s multi.txt && cat multi.txt
    expect: |
      === one statement at a time
      two statements, no parameters: (1,)
      two statements, one parameter: SyntaxError: cannot insert multiple commands into a prepared statement
      two statements through a client cursor: (1,)
  - name: "the two ceilings"
    run: cd /home/learner/lab/pb-t2 && test -s limits.txt && cat limits.txt
    expect: |
      === the two ceilings
      select   1664 parameters -> 1664
      select   1665 parameters -> TooManyColumns: target lists can have at most 1664 entries
      where   65535 parameters -> 5
      where   65536 parameters -> OperationalError: sending query and params failed: number of parameters must be between 0 and 65535
      --- and the table survived all of it
       people
      --------
            5
      (1 row)
```

```task
id: pb-t3
title: "When a statement gets a name, and where the values are logged"
folder: /home/learner/lab/pb-t3
timeout: 300
setup: |
  set -e
  B=/usr/lib/postgresql/18/bin
  W=/home/learner/lab/pb-t3
  if [ -d $W/a ]; then $B/pg_ctl -D $W/a -m immediate stop > /dev/null 2>&1 || true; fi
  rm -rf $W
  mkdir -p $W
  cd $W
  $B/initdb -D a -U learner --auth=trust -E UTF8 --no-sync > a-initdb.log 2>&1
  printf '%s\n' "port = 6303" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$W'" "fsync = off" "cluster_name = 'bind-three'" "shared_preload_libraries = 'pg_stat_statements'" "pg_stat_statements.track = 'all'" "log_statement = 'all'" "log_line_prefix = '%m [%p] %q%u@%d '" >> a/postgresql.conf
  $B/pg_ctl -D a -l a/server.log -w start > /dev/null
  S="host=127.0.0.1 port=6303 dbname=postgres user=learner"
  psql -w -X -q -d "$S" -c "create extension pg_stat_statements"
  psql -w -X -q -d "$S" -c "create table people (id int primary key, name text, email text, born date)"
  psql -w -X -q -d "$S" -c "insert into people values (1,'Ada','ada@example.invalid','1815-12-10'),(2,'Grace','grace@example.invalid','1906-12-09'),(3,'Alan','alan@example.invalid','1912-06-23'),(4,'Edsger','edsger@example.invalid','1930-05-11'),(5,'Barbara','barbara@example.invalid','1926-08-27')"
  cat > b3.py <<'PYEOF'
  import sys
  
  import psycopg
  
  DSN = "host=127.0.0.1 port=6303 dbname=postgres user=learner"
  Q = "select name from people where id = %s"
  
  
  def conn(**kw):
      return psycopg.connect(DSN, autocommit=True, **kw)
  
  
  def err(fn):
      try:
          return fn()
      except Exception as e:
          return "%s: %s" % (type(e).__name__, str(e).strip().split("\n")[0])
  
  
  def names(cur):
      return [r[0] for r in cur.execute(
          "select name from pg_prepared_statements order by name",
          prepare=False).fetchall()]
  
  
  def bound(i):
      with conn() as c, c.cursor() as cur:
          print("the server answered:", cur.execute(Q, (int(i),)).fetchone()[0])
  
  
  def prep():
      with conn() as c, c.cursor() as cur:
          for i in range(1, 8):
              cur.execute(Q, (((i - 1) % 5) + 1,))
              print("execution %d: prepared statements now %s" % (i, names(cur)))
  
  
  def prepflags():
      with conn() as c, c.cursor() as cur:
          cur.execute(Q, (1,), prepare=True)
          print("prepare=True after one execution:         ", names(cur))
      with conn() as c, c.cursor() as cur:
          for _ in range(10):
              cur.execute(Q, (1,), prepare=False)
          print("prepare=False after ten executions:       ", names(cur))
      with conn(prepare_threshold=None) as c, c.cursor() as cur:
          for _ in range(10):
              cur.execute(Q, (1,))
          print("prepare_threshold=None after ten:         ", names(cur))
      with conn(prepare_threshold=0) as c, c.cursor() as cur:
          cur.execute(Q, (1,))
          print("prepare_threshold=0 after one execution:  ", names(cur))
  
  
  def deallocated():
      with conn(prepare_threshold=0) as c, c.cursor() as cur:
          cur.execute(Q, (1,))
          print("prepared:", names(cur))
          print("and it works:", cur.execute(Q, (2,)).fetchone()[0])
          cur.execute("deallocate all", prepare=False)
          print("after deallocate all:", names(cur))
          print("the next execution:",
                err(lambda: cur.execute(Q, (3,)).fetchone()[0]))
      with conn() as c, c.cursor() as cur:
          print("a fresh connection is fine:", cur.execute(Q, (3,)).fetchone()[0])
  
  
  def errparams():
      with conn() as c, c.cursor() as cur:
          print("the insert that cannot work:",
                err(lambda: cur.execute(
                    "insert into people (id, name) values (%s, %s)",
                    (1, "a-name-long-enough-to-be-truncated")).fetchone()))
  
  
  def twice():
      for i in range(1, 6):
          with conn() as c, c.cursor() as cur:
              cur.execute("select name from people where id = %d" % i)
      for i in range(1, 6):
          with conn() as c, c.cursor() as cur:
              cur.execute(Q, (i,), prepare=False)
      print("five queries built and five bound, every one the same shape")
  
  
  def long():
      with conn() as c, c.cursor() as cur:
          cur.execute("select %s::text", ("x" * 40,))
          print("one long parameter sent")
  
  
  def inlist():
      with conn() as c, c.cursor() as cur:
          cur.execute("select count(*) from people where id in (1, 2, 3)")
          cur.execute("select count(*) from people where id in (1, 2, 3, 4, 5)")
          print("two in-lists of different lengths, sent as literals")
  
  
  if __name__ == "__main__":
      a = sys.argv[1:]
      {"bound": lambda: bound(a[1]), "prep": prep, "prepflags": prepflags,
       "deallocated": deallocated, "errparams": errparams,
       "long": long, "twice": twice, "inlist": inlist}[a[0]]()
  PYEOF
  echo "setup done"
goal: |
  A cluster is running on port 6303 with pg_stat_statements preloaded and tracking everything, logging every statement, and b3.py is already written, with seven subcommands - bound, prep, prepflags, deallocated, errparams, long and inlist. Find the threshold at which the driver names a statement, read the catalogue it lands in, and then find the two settings that decide whether a parameter's value is ever written down.
  named.txt: seven executions of one query with the prepared statements after each, then the same seven as the server logged them counted by shape, then four ways of overriding the threshold.
  catalogue.txt: one statement prepared in SQL with its catalogue row, then what DEALLOCATE does to a driver that was relying on its name, then the same binding done from psql twice, once anonymously and once by name.
  logged.txt: one bound query under duration logging with every line it produced and the parameter masked where it varies, then the same value with the length limit turned down, then a failing insert with the error setting at its default and again with it lifted.
  stats.txt: five executions of a query the client built and five of the same query bound, with what the view made of the ten, counted as rows and as identifiers and as texts, then two lists of constants of different lengths and the one row they became.
hints:
  - 'Each catalogue reading has to be sent with prepare=False, or the reading itself crosses the threshold and reports one statement too many.'
  - 'log_statement does not record a parameter value, which is the finding rather than a failure of the measurement.'
  - 'The two settings that do are one for statements that succeed and one for statements that fail, and the second is off by default.'
  - 'Mask the duration as well as the timestamp and the PID: the number is different every time.'
  - 'alter system followed by a reload changes a setting without a restart, and alter system reset all puts the file back.'
  - 'Two rows of one query text is not a mistake: the view keys on more than the text, so count the identifiers separately.'
solution: |
  cd /home/learner/lab/pb-t3
  W=/home/learner/lab/pb-t3
  S="host=127.0.0.1 port=6303 dbname=postgres user=learner"
  M='s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /; s/duration: [0-9.]+ ms/duration: N ms/'
  echo "=== when a statement gets a name" > $W/named.txt
  : > a/server.log
  python3 b3.py prep >> $W/named.txt
  echo "--- and the same seven executions as the server logged them" >> $W/named.txt
  printf "execute <unnamed>: %s\n" "$(grep -c 'execute <unnamed>: select name' a/server.log)" >> $W/named.txt
  printf "execute _pg3_0:    %s\n" "$(grep -c 'execute _pg3_0: select name' a/server.log)" >> $W/named.txt
  echo "--- four ways to change its mind" >> $W/named.txt
  python3 b3.py prepflags >> $W/named.txt
  echo "=== the catalogue, and the other way to prepare" > $W/catalogue.txt
  psql -w -X -d "$S" -c "prepare p (int) as select name from people where id = \$1" -c "select name, from_sql, parameter_types::text, result_types::text from pg_prepared_statements" >> $W/catalogue.txt
  echo "--- what DEALLOCATE does to the driver" >> $W/catalogue.txt
  python3 b3.py deallocated >> $W/catalogue.txt
  echo "--- and psql binds too" >> $W/catalogue.txt
  printf '%s\n' 'select name from people where id = $1 \bind 2 \g' | psql -w -X -q -d "$S" >> $W/catalogue.txt
  printf '%s\n' 'select name from people where id = $1 \parse q1' 'select count(*) as prepared from pg_prepared_statements;' '\bind_named q1 5 \g' '\close_prepared q1' 'select count(*) as still_prepared from pg_prepared_statements' | psql -w -X -q -d "$S" >> $W/catalogue.txt
  echo "=== where the values are written down" > $W/logged.txt
  psql -w -X -q -d "$S" -c "alter system set log_min_duration_statement = 0" -c "select pg_reload_conf()" > /dev/null
  : > a/server.log
  python3 b3.py bound 3 >> $W/logged.txt
  grep -E "duration:|Parameters:" a/server.log | sed -E "$M" >> $W/logged.txt
  echo "--- and the same value truncated" >> $W/logged.txt
  psql -w -X -q -d "$S" -c "alter system set log_parameter_max_length = 10" -c "select pg_reload_conf()" > /dev/null
  : > a/server.log
  python3 b3.py long
  grep -E "Parameters:" a/server.log | sed -E "$M" >> $W/logged.txt
  echo "--- and what a failure records, at the default" >> $W/logged.txt
  psql -w -X -q -d "$S" -c "alter system reset log_min_duration_statement" -c "alter system reset log_parameter_max_length" -c "select pg_reload_conf()" > /dev/null
  : > a/server.log
  python3 b3.py errparams >> $W/logged.txt
  grep -E "ERROR:|CONTEXT:" a/server.log | sed -E "$M" >> $W/logged.txt
  echo "--- and the same failure with the error setting lifted" >> $W/logged.txt
  psql -w -X -q -d "$S" -c "alter system set log_parameter_max_length_on_error = -1" -c "select pg_reload_conf()" > /dev/null
  : > a/server.log
  python3 b3.py errparams >> $W/logged.txt
  grep -E "ERROR:|CONTEXT:" a/server.log | sed -E "$M" >> $W/logged.txt
  psql -w -X -q -d "$S" -c "alter system reset all" -c "select pg_reload_conf()" > /dev/null
  echo "=== what the statistics view makes of it" > $W/stats.txt
  psql -w -X -q -d "$S" -c "select pg_stat_statements_reset()" > /dev/null
  python3 b3.py twice >> $W/stats.txt
  psql -w -X -d "$S" -c "select calls, query from pg_stat_statements where query like '%from people where id = \$1%' order by calls" >> $W/stats.txt
  psql -w -X -d "$S" -c "select count(*) as rows, count(distinct queryid) as ids, count(distinct query) as texts from pg_stat_statements where query like '%from people where id = \$1%'" >> $W/stats.txt
  echo "--- and what it does with a list of constants" >> $W/stats.txt
  psql -w -X -q -d "$S" -c "select pg_stat_statements_reset()" > /dev/null
  python3 b3.py inlist >> $W/stats.txt
  psql -w -X -d "$S" -c "select calls, query from pg_stat_statements where query like '%id in %'" >> $W/stats.txt
  cd $W
  for F in named.txt catalogue.txt logged.txt stats.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' named.txt catalogue.txt logged.txt stats.txt
  ls -1 named.txt catalogue.txt logged.txt stats.txt
checks:
  - name: "when a statement gets a name"
    run: cd /home/learner/lab/pb-t3 && test -s named.txt && cat named.txt
    expect: |
      === when a statement gets a name
      execution 1: prepared statements now []
      execution 2: prepared statements now []
      execution 3: prepared statements now []
      execution 4: prepared statements now []
      execution 5: prepared statements now []
      execution 6: prepared statements now ['_pg3_0']
      execution 7: prepared statements now ['_pg3_0']
      --- and the same seven executions as the server logged them
      execute <unnamed>: 5
      execute _pg3_0:    2
      --- four ways to change its mind
      prepare=True after one execution:          ['_pg3_0']
      prepare=False after ten executions:        []
      prepare_threshold=None after ten:          []
      prepare_threshold=0 after one execution:   ['_pg3_0']
  - name: "the catalogue, and what DEALLOCATE does to it"
    run: cd /home/learner/lab/pb-t3 && test -s catalogue.txt && cat catalogue.txt
    expect: |
      === the catalogue, and the other way to prepare
      PREPARE
       name | from_sql | parameter_types | result_types
      ------+----------+-----------------+--------------
       p    | t        | {integer}       | {text}
      (1 row)
      
      --- what DEALLOCATE does to the driver
      prepared: ['_pg3_0']
      and it works: Grace
      after deallocate all: []
      the next execution: InvalidSqlStatementName: prepared statement "_pg3_0" does not exist
      a fresh connection is fine: Alan
      --- and psql binds too
       name
      -------
       Grace
      (1 row)
      
       prepared
      ----------
              1
      (1 row)
      
        name
      ---------
       Barbara
      (1 row)
      
       still_prepared
      ----------------
                    0
      (1 row)
  - name: "where the values are written down"
    run: cd /home/learner/lab/pb-t3 && test -s logged.txt && cat logged.txt
    expect: |
      === where the values are written down
      the server answered: Alan
      TIME [PID] learner@postgres LOG:  duration: N ms  parse <unnamed>: select name from people where id = $1
      TIME [PID] learner@postgres LOG:  duration: N ms  bind <unnamed>: select name from people where id = $1
      TIME [PID] learner@postgres DETAIL:  Parameters: $1 = '3'
      TIME [PID] learner@postgres DETAIL:  Parameters: $1 = '3'
      TIME [PID] learner@postgres LOG:  duration: N ms
      --- and the same value truncated
      TIME [PID] learner@postgres DETAIL:  Parameters: $1 = 'xxxxxxxxxx...'
      TIME [PID] learner@postgres DETAIL:  Parameters: $1 = 'xxxxxxxxxx...'
      --- and what a failure records, at the default
      the insert that cannot work: UniqueViolation: duplicate key value violates unique constraint "people_pkey"
      TIME [PID] learner@postgres ERROR:  duplicate key value violates unique constraint "people_pkey"
      --- and the same failure with the error setting lifted
      the insert that cannot work: UniqueViolation: duplicate key value violates unique constraint "people_pkey"
      TIME [PID] learner@postgres ERROR:  duplicate key value violates unique constraint "people_pkey"
      TIME [PID] learner@postgres CONTEXT:  unnamed portal with parameters: $1 = '1', $2 = 'a-name-long-enough-to-be-truncated'
  - name: "what the statistics view makes of it"
    run: cd /home/learner/lab/pb-t3 && test -s stats.txt && cat stats.txt
    expect: |
      === what the statistics view makes of it
      five queries built and five bound, every one the same shape
       calls |                 query
      -------+---------------------------------------
           5 | select name from people where id = $1
           5 | select name from people where id = $1
      (2 rows)
      
       rows | ids | texts
      ------+-----+-------
          2 |   2 |     1
      (1 row)
      
      --- and what it does with a list of constants
      two in-lists of different lengths, sent as literals
       calls |                          query
      -------+---------------------------------------------------------
           2 | select count(*) from people where id in ($1 /*, ... */)
      (1 row)
```
