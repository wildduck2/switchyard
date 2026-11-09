---
id: the-meta-commands
title: The meta-commands
summary: Read psql's backslash commands as a language of their own, and find any of them without leaving the prompt.
minutes: 55
objectives:
  - Say what a meta-command is, and prove that the server never receives one
  - Read the SQL a describing command sends in its place
  - Parse an argument list the way psql does, including quoting and a trailing semicolon
  - Write a pattern that matches what you meant, and say why a pattern is not a LIKE pattern
  - Find any command, and any statement's syntax, from inside psql
  - Tell three kinds of failure apart by their message and their exit status
---

This module is about psql as a tool rather than as a prompt. Everything in it is already installed, already documented and already in use by every Postgres operator, and most of it is never learned because the client looks like a place to type SQL and nothing about it advertises that half of what you can type is not SQL at all.

That other half is the subject of this lesson. A line that starts with a backslash is a meta-command, it is read and carried out by psql itself, and the server never sees it. That one sentence explains most of the behaviour in this lesson, including the parts that surprise people, because it means a meta-command has its own grammar, its own error messages, its own exit statuses and its own idea of what a pattern is, none of which are the server's.

The lesson has four jobs. The first is to establish what a meta-command is and to measure the claim that the server never receives one, which turns out to need a second measurement immediately, because the describing commands clearly do produce information that only the server has. The second is the grammar of an argument, which is where the small mistakes live. The third is the pattern language, which looks like SQL's and is not. The fourth is how to find any of the hundred and twenty of them without leaving the prompt, which is the only one of the four that matters on a day when you have forgotten everything else.

Each example below is written as a one-shot invocation, because that is what a lesson can run and check. The text after the backslash is exactly what you type at the prompt, and the two are the same thing. The `-X` option on every command tells psql not to read a startup file, which is what makes the output here the same as the output on your machine, and the last lesson of this module is about that file.

## The lab

One cluster on port 5980 with a database called `shop`, a schema called `app` inside it holding two tables, a view, two sequences, an index and a function, a second database called `other`, and a role called `app` that has been granted select on one table and nothing else.

```console runnable
$ psql --version
psql (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ psql -X -c "\conninfo" | sed -E 's/^( Backend PID +\| ).*/\1<the backend pid>/'
            Connection Information
      Parameter       |         Value         
----------------------+-----------------------
 Database             | shop
 Client User          | learner
 Socket Directory     | /home/learner/lab/mc1
 Server Port          | 5980
 Options              | 
 Protocol Version     | 3.0
 Password Used        | false
 GSSAPI Authenticated | false
 Backend PID          | <the backend pid>
 SSL Connection       | false
 Superuser            | on
 Hot Standby          | off
(12 rows)
```

That is the first meta-command and already an unusual one, because in this version it prints a table. Older versions printed a sentence, which is worth knowing if you have seen the one-line form in somebody's notes. Every row of it comes from the connection rather than from a query, which is why it can answer what the socket directory is, and the backend process identifier has been masked here because it is different every time.

```console runnable
$ psql -X -c "\dn"
      List of schemas
  Name  |       Owner       
--------+-------------------
 app    | learner
 public | pg_database_owner
(2 rows)
```

```console runnable
$ psql -X -c "\dt app.*"
          List of tables
 Schema |  Name  | Type  |  Owner  
--------+--------+-------+---------
 app    | items  | table | learner
 app    | orders | table | learner
(2 rows)
```

```console runnable
$ psql -X -c "\di app.*"
                   List of indexes
 Schema |      Name       | Type  |  Owner  | Table  
--------+-----------------+-------+---------+--------
 app    | items_pkey      | index | learner | items
 app    | items_price_idx | index | learner | items
 app    | items_sku_key   | index | learner | items
 app    | orders_pkey     | index | learner | orders
(4 rows)
```

```console runnable
$ psql -X -c "\l"
                                               List of databases
   Name    |  Owner  | Encoding | Locale Provider | Collate | Ctype | Locale | ICU Rules |  Access privileges  
-----------+---------+----------+-----------------+---------+-------+--------+-----------+---------------------
 other     | learner | UTF8     | libc            | C       | C     |        |           | 
 postgres  | learner | UTF8     | libc            | C       | C     |        |           | 
 shop      | learner | UTF8     | libc            | C       | C     |        |           | 
 template0 | learner | UTF8     | libc            | C       | C     |        |           | =c/learner         +
           |         |          |                 |         |       |        |           | learner=CTc/learner
 template1 | learner | UTF8     | libc            | C       | C     |        |           | =c/learner         +
           |         |          |                 |         |       |        |           | learner=CTc/learner
(5 rows)
```

Five databases, of which `template0` and `template1` come with every cluster, and the access privileges column is the one from the module on [[roles-and-security]]. That is the lab. Nothing below changes it except the parts that say so.

## What a meta-command is

The simplest one takes an argument and prints it.

```console runnable
$ psql -X -c "\echo hello"
hello
```

The same thing typed at the prompt rather than passed as an argument, which is what feeding it to psql on standard input amounts to.

```console runnable
$ printf '%s\n' '\echo hello' | psql -X
hello
```

Both forms produce the same output because both are read by the same parser inside psql. Now the claim, measured. This cluster logs every statement it receives, so after running one meta-command and one statement in the same session, the log can be asked about both.

```console runnable
$ psql -X -c "\echo an echo" -c "select 'a select' as what"
an echo
   what   
----------
 a select
(1 row)
```

```console runnable
$ grep -c "an echo" pg.log
0
```

```console runnable
$ grep -c "a select" pg.log
1
```

The statement is in the log once. The meta-command is not in it at all, not as a statement and not in any other form, because the text never left the client. That is the whole of the mechanism, and it has three consequences worth having in mind before anything else in this module. A meta-command cannot be blocked by a privilege. A meta-command cannot be recorded by server-side auditing, which is the blind spot the lesson on auditing in [[roles-and-security]] could not do anything about. And a meta-command works the same way against a server of any version, because it is the client's feature and not the server's.

But a listing of tables is information only the server has, so something must be going over the connection. The next three readings take a baseline copy of the log, run one command that sends nothing, and then one that must send something.

```console runnable
$ cp pg.log b1.log
```

```console runnable
$ psql -X -c "\echo nothing to send" > /dev/null
```

```console runnable
$ diff b1.log pg.log | wc -l
0
```

Nothing was added to the log by the `\echo`, which is the measurement again, with a diff rather than a grep. Now the listing.

```console runnable
$ psql -X -c "\dt app.*" > /dev/null
```

```console runnable
$ diff b1.log pg.log | head -7
60a61,70
> LOG:  statement: SELECT n.nspname as "Schema",
> 	  c.relname as "Name",
> 	  CASE c.relkind WHEN 'r' THEN 'table' WHEN 'v' THEN 'view' WHEN 'm' THEN 'materialized view' WHEN 'i' THEN 'index' WHEN 'S' THEN 'sequence' WHEN 't' THEN 'TOAST table' WHEN 'f' THEN 'foreign table' WHEN 'p' THEN 'partitioned table' WHEN 'I' THEN 'partitioned index' END as "Type",
> 	  pg_catalog.pg_get_userbyid(c.relowner) as "Owner"
> 	FROM pg_catalog.pg_class c
> 	     LEFT JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
```

```console runnable
$ diff b1.log pg.log | grep -c "pg_catalog.pg_class"
1
```

There it is. The meta-command was not sent, and a query nobody typed was. `\dt` is a query against `pg_class` and `pg_namespace` that psql has stored inside itself, with the pattern pasted into its where clause, and the table you see is that query's result formatted by the client. Every command in the informational family works this way, which is why the output of `\dt` is a table with a title rather than a plain list, and it is also why those commands are version-specific in a way `\echo` is not, since the catalog they query changes between releases.

That has one more consequence, and it is the kind that reaches a review. The generated query reads the catalog, and the catalog is readable by every role that can connect.

```console runnable
$ psql -X -U app -c "\dt app.*"
          List of tables
 Schema |  Name  | Type  |  Owner  
--------+--------+-------+---------
 app    | items  | table | learner
 app    | orders | table | learner
(2 rows)
```

```console runnable
$ psql -X -U app -c "select count(*) from app.orders" 2>&1
ERROR:  permission denied for table orders
```

The role `app` holds select on `items` and nothing on `orders`, and the listing names both. The listing is not privilege-filtered, because `pg_class` is not privilege-filtered, so a role that may read nothing in a schema may still enumerate everything in it. The second reading is the refusal that arrives the moment the role asks for a row rather than a name, and the gap between those two readings is the one the module on [[roles-and-security]] measured from the other side.

## Where the output goes

Three commands print a string and they print it to three different places, which matters as soon as a script's output is being captured.

```console runnable
$ psql -X -c "\echo to stdout" > /dev/null
```

```console runnable
$ psql -X -c "\warn to stderr" > /dev/null
to stderr
```

```console runnable
$ psql -X -c "\qecho to the query output stream"
to the query output stream
```

The first went to standard output, so redirecting standard output swallowed it. The second went to standard error, so redirecting standard output did not. That is the whole difference between `\echo` and `\warn`, and it is the reason a progress message in a script should be a `\warn` rather than an `\echo`, since the output of the script is usually the thing being captured. The third looks like the first here and is not the same command, because `\qecho` writes to the query output stream rather than to standard output, and those are the same file until the query output is sent somewhere else, which is the subject of the lesson on scripting later in this module.

## How an argument is parsed

A meta-command is a name followed by arguments, and the arguments are split on whitespace by psql before the command ever sees them. That is not how SQL works and it is not how a shell command works either, so it is worth four readings.

```console runnable
$ psql -X -c "\echo one   two"
one two
```

```console runnable
$ psql -X -c "\echo 'one   two'"
one   two
```

The first collapsed the run of spaces because it was three tokens and `\echo` prints its arguments with one space between them. The second kept them because a single-quoted argument is one token, spaces and all. Single quotes also let an argument contain a character that would otherwise end it, and inside them the usual backslash escapes work, so a tab or a newline can be put into an argument that way.

```console runnable
$ psql -X -c "\echo hi;"
hi;
```

That is the measurement people meet by accident. A meta-command ends at the end of the line, not at a semicolon, so the semicolon was not a terminator, it was part of the argument and got printed. Nothing warns about this, and the way it shows up in real life is a line like a set command followed by a semicolon, where the semicolon silently becomes part of the value.

```console runnable
$ psql -X -c "\echo -n one" -c "\echo two"
onetwo
```

The `-n` suppresses the newline, which is how two of them end up on one line, and it is the only option `\echo` has.

```console runnable
$ printf '%s\n' '\echo one' '\echo two' | psql -X
one
two
```

```console runnable
$ printf '%s\n' 'select 1 as n; \echo after' | psql -X
 n 
---
 1
(1 row)

after
```

Two commands on two lines run in order, which is unsurprising, and a statement and a meta-command on the same line also work, which is slightly more so. psql sends the statement when it meets the semicolon, prints its result, then carries out the meta-command. The interesting case is a meta-command inside a statement that is not finished yet.

```console runnable
$ printf '%s\n' 'select 1' '\echo buffer kept' ' as n;' | psql -X
buffer kept
 n 
---
 1
(1 row)
```

The echo ran immediately and the statement was still there afterwards to be completed by the next line. A meta-command does not interrupt the query buffer, it is carried out beside it, which is what makes the buffer commands and the formatting commands useful in the middle of composing a long statement.

## A pattern is not a LIKE pattern

Most of the informational commands take a pattern. It looks like a name and behaves like a small language with rules of its own, and every one of the rules below has cost somebody a few minutes.

```console runnable
$ psql -X -c '\dt "app"."items"'
          List of tables
 Schema | Name  | Type  |  Owner  
--------+-------+-------+---------
 app    | items | table | learner
(1 row)
```

Double quotes around a part of the pattern mean what they mean in SQL, an identifier that is not to be folded, and the dot separates the schema part from the object part. Without the quotes the pattern is folded to lower case, which is why a pattern typed in capitals finds lower-case tables.

```console runnable
$ psql -X -c "\dt APP.*"
          List of tables
 Schema |  Name  | Type  |  Owner  
--------+--------+-------+---------
 app    | items  | table | learner
 app    | orders | table | learner
(2 rows)
```

```console runnable
$ psql -X -c "\dt app.item?"
          List of tables
 Schema | Name  | Type  |  Owner  
--------+-------+-------+---------
 app    | items | table | learner
(1 row)
```

A question mark matches exactly one character, so `item?` found the five-character name. An asterisk matches any run of characters, including none. Those two are the wildcards, and they are the ones a shell uses rather than the ones SQL uses, which is the trap in the next reading.

```console runnable
$ psql -X -c "\dt app.item%"
Did not find any tables named "app.item%".
```

A per cent sign is not a wildcard here. It matched nothing because it was taken literally, as a table whose name really does end in a per cent sign would be. If your fingers type SQL's wildcards into a describing command, you get this message and no hint about why.

```console runnable
$ psql -X -c "\dt app.(items|orders)"
          List of tables
 Schema |  Name  | Type  |  Owner  
--------+--------+-------+---------
 app    | items  | table | learner
 app    | orders | table | learner
(2 rows)
```

Everything other than the two wildcards is passed through to a regular expression, so an alternation works, and so do character classes and anchors. That is the most useful thing in this section and the least known. The rule is that psql turns the asterisk into a regular expression's any-run and the question mark into its any-character, anchors the whole thing, and hands it to the server's regular expression matcher.

```console runnable
$ psql -X -c "\dt *item*"
Did not find any tables named "*item*".
```

```console runnable
$ psql -X -c "show search_path"
   search_path   
-----------------
 "$user", public
(1 row)
```

```console runnable
$ psql -X -c "set search_path = app" -c "\dt *item*"
SET
          List of tables
 Schema | Name  | Type  |  Owner  
--------+-------+-------+---------
 app    | items | table | learner
(1 row)
```

That is the other half of the pattern language and the one that produces the confused question. A pattern with no dot in it is not matched against every schema in the database, it is matched against the objects that are visible on the search path, and the default path does not include `app`. Set the path and the same pattern finds the table. There is nothing wrong with the first reading, it is answering a different question than the one that was asked.

```console runnable
$ psql -X -c "\d"
Did not find any relations.
```

```console runnable
$ psql -X -c "set search_path = app" -c "\d"
SET
              List of relations
 Schema |     Name      |   Type   |  Owner  
--------+---------------+----------+---------
 app    | cheap         | view     | learner
 app    | items         | table    | learner
 app    | items_id_seq  | sequence | learner
 app    | orders        | table    | learner
 app    | orders_id_seq | sequence | learner
(5 rows)
```

A describing command with no pattern at all is the same rule with the pattern left out, so bare `\d` on a database whose objects all live in a schema that is not on the path says that there are no relations, and the same command one line later lists five of them. The five are the two tables, the view and the two sequences, since bare `\d` lists everything of those kinds rather than tables alone.

```console runnable
$ psql -X -c "\dt nosuch"; echo "exit $?"
Did not find any tables named "nosuch".
exit 0
```

A pattern that matches nothing is not an error. The message says so in words, the exit status is zero, and a script that depends on a table existing will not notice a thing, which is the argument for asking the catalog rather than a describing command whenever the answer is going to be tested rather than read.

## Finding a command

This is the section to remember if you remember nothing else, because the list is long and nobody holds it in their head. There are two help commands. One is about psql and one is about SQL, and they are easy to tell apart because the one about psql is a question mark.

```console runnable
$ psql -X -c "\?" | grep -E "^[A-Z]"
General
Help
Query Buffer
Input/Output
Conditional
Informational
Large Objects
Formatting
Connection
Operating System
Variables
Extended Query Protocol
```

Twelve sections, and reading those twelve names is a better map of what the client can do than any list of commands, because they say what the designers thought the jobs were. There is a section for getting information out of the catalog, a section for formatting, a section for sending things to and from files, a section for conditionals, a section for variables, and a section for the extended query protocol, which is the newest of them.

```console runnable
$ psql -X -c "\?" | grep -c '^  \\'
120
```

A hundred and twenty commands. Nobody knows them all and nobody needs to, which is why the sections matter more than the count.

```console runnable
$ psql -X -c "\?" | grep '^  .d\['
  \d[Sx+]                list tables, views, and sequences
  \d[S+]   NAME          describe table, view, sequence, or index
```

Those two lines are the notation worth learning. The letters in square brackets after a command name are modifiers that attach to the name with no space, so `\d` on its own lists, `\d+` lists with more columns, `\dS` includes system objects, and the combinations work too. A name in capitals is an argument you supply. The next lesson of this module is about that family in detail, and the notation here is how you work out which variant you want without looking it up.

```console runnable
$ psql -X -c "\?" | grep -A6 "^Operating System"
Operating System
  \cd [DIR]              change the current working directory
  \getenv PSQLVAR ENVVAR fetch environment variable
  \setenv NAME [VALUE]   set or unset environment variable
  \timing [on|off]       toggle timing of commands (currently off)
  \! [COMMAND]           execute command in shell or start interactive shell
```

```console runnable
$ psql -X -c "\?" | grep -A6 "^Extended Query Protocol"
Extended Query Protocol
  \bind [PARAM]...       set query parameters
  \bind_named STMT_NAME [PARAM]...
                         set query parameters for an existing prepared statement
  \close_prepared STMT_NAME
                         close an existing prepared statement
  \endpipeline           exit pipeline mode
```

Two sections printed in full, because they are the two most people have never read. The first holds the commands that reach outside psql, including the one that changes psql's own working directory, which is the thing to know about if a relative path in a later command did not resolve the way you expected. The second is the protocol family, which is how a psql script can send a parameterised statement rather than pasting values into SQL text, and it is the client-side counterpart of the prepared statements in the module on [[from-application-code]].

The question mark command takes an argument of its own, which is how you get the two lists that are not commands.

```console runnable
$ psql -X -c "\? variables" | head -8
List of specially treated variables

psql variables:
Usage:
  psql --set=NAME=VALUE
  or \set NAME VALUE inside psql

  AUTOCOMMIT
```

```console runnable
$ psql -X -c "\? options" | head -6
psql is the PostgreSQL interactive terminal.

Usage:
  psql [OPTION]... [DBNAME [USERNAME]]

General options:
```

The first is the list of variables psql treats specially, which is the next lesson but one, and the second is the list of command line options, which is the same text as the help option prints. Both of them are inside psql, so neither needs a manual page or a browser.

The other help command is about SQL, and it is the one that stops you guessing at syntax.

```console runnable
$ psql -X -c "\h" | head -5
Available help:
  ABORT                            CREATE USER MAPPING
  ALTER AGGREGATE                  CREATE VIEW
  ALTER COLLATION                  DEALLOCATE
  ALTER CONVERSION                 DECLARE
```

```console runnable
$ psql -X -c "\h" | wc -l
94
```

Ninety-four lines of statement names in columns, which is every statement this version of the client knows about. Name one and you get its syntax.

```console runnable
$ psql -X -c "\h alter table" | head -12
Command:     ALTER TABLE
Description: change the definition of a table
Syntax:
ALTER TABLE [ IF EXISTS ] [ ONLY ] name [ * ]
    action [, ... ]
ALTER TABLE [ IF EXISTS ] [ ONLY ] name [ * ]
    RENAME [ COLUMN ] column_name TO new_column_name
ALTER TABLE [ IF EXISTS ] [ ONLY ] name [ * ]
    RENAME CONSTRAINT constraint_name TO new_constraint_name
ALTER TABLE [ IF EXISTS ] name
    RENAME TO new_name
ALTER TABLE [ IF EXISTS ] name
```

```console runnable
$ psql -X -c "\h create policy" | tail -2
URL: https://www.postgresql.org/docs/18/sql-createpolicy.html
```

The last line of every one of those entries is a link to the page in the manual for that statement, for the exact major version the client was built from. That is worth knowing because it means you never have to guess at a documentation URL again, and because the help text comes from the client rather than the server, so a new client talking to an old server shows the syntax of the new one.

```console runnable
$ psql -X -c "\h nosuch"; echo "exit $?"
No help available for "nosuch".
Try \h with no arguments to see available help.
exit 0
```

An unknown topic is not an error either. It says so, it suggests the bare command, and the exit status is zero.

## Where am I, and where to

The connection commands are short and there are only a few of them worth knowing, but one of them behaves in a way that catches people out in scripts.

```console runnable
$ psql -X -h 127.0.0.1 -c "\conninfo" | sed -E 's/^( Backend PID +\| ).*/\1<the backend pid>/'
      Connection Information
      Parameter       |   Value   
----------------------+-----------
 Database             | shop
 Client User          | learner
 Host                 | 127.0.0.1
 Server Port          | 5980
 Options              | 
 Protocol Version     | 3.0
 Password Used        | false
 GSSAPI Authenticated | false
 Backend PID          | <the backend pid>
 SSL Connection       | false
 Superuser            | on
 Hot Standby          | off
(12 rows)
```

The same connection information over a TCP connection rather than the socket, where the row that said which socket directory was in use now says which host. Everything else about the two readings is the same, which is the point of having the command rather than inferring it from a command line.

```console runnable
$ psql -X -c "set application_name = 'before'" -c "show application_name"
SET
 application_name 
------------------
 before
(1 row)
```

```console runnable
$ psql -X -c "set application_name = 'before'" -c "\c other" -c "show application_name"
SET
You are now connected to database "other" as user "learner".
 application_name 
------------------
 psql
(1 row)
```

Two sessions. The second one set a session parameter, reconnected, and the parameter was gone, because `\c` is not a server-side switch between databases, it opens a new connection and closes the old one. Everything that lived in the session goes with it, which means temporary tables, prepared statements, any parameter set with the set statement, and any advisory lock. The default application name in the second reading is the client's own, which is what a fresh connection reports.

```console runnable
$ psql -X -c "\c - app" -c "select current_user"
You are now connected to database "shop" as user "app".
 current_user 
--------------
 app
(1 row)
```

A dash in place of the database name means the same database, and a second argument is a role, which is how you become another role without typing a connection string. Under a trust record that needs no password, as here, it is two words. Under a password record it prompts.

```console runnable
$ psql -X -c "\c nosuchdb" -c "select 1 as still_here"; echo "exit $?"
\connect: connection to server on socket "/home/learner/lab/mc1/.s.PGSQL.5980" failed: FATAL:  database "nosuchdb" does not exist
You are currently not connected to a database.
exit 1
```

That is the behaviour to know about before putting a connect command in a script. The connection failed, the previous connection was not kept, the next statement never ran, and psql exited with status one. In an interactive session the old connection is kept and you are told so, which is where the folklore that it is always kept comes from. In a script it is not, and a connect command that cannot resolve its target ends the script on the spot.

```console runnable
$ psql -X -c "\encoding"
UTF8
```

The encoding command with no argument reports the client encoding, and with an argument it sets it. It is one of a handful of commands that read like settings and are in fact questions when no argument follows.

## Commands that answer a question people write a query for

The informational family is the next lesson's subject, but a few of its members are worth meeting now because each of them replaces something people do the long way.

```console runnable
$ printf '%s\n' 'select 1 as a, now() as b, 1.5 as c' '\gdesc' | psql -X
 Column |           Type           
--------+--------------------------
 a      | integer
 b      | timestamp with time zone
 c      | numeric
(3 rows)
```

That is the result description of a statement that was never run. You type the query, you do not finish it with a semicolon, and the describe command prints the name and type of every column the query would return. It is the fastest way to find out what type an expression produces, it costs nothing because the statement is only prepared, and it is the right tool when the question is about types rather than values.

```console runnable
$ printf '%s\n' 'select * from nosuch;' '\errverbose' | psql -X 2>&1
ERROR:  relation "nosuch" does not exist
LINE 1: select * from nosuch;
                      ^
ERROR:  42P01: relation "nosuch" does not exist
LINE 1: select * from nosuch;
                      ^
LOCATION:  parserOpenTable, parse_relation.c:1498
```

The first error is what psql printed when the statement failed. The second is the same error asked for again in full, with the five-character state code that an application would branch on and the location in the server's own source that raised it. Nothing was re-run, because psql kept the last error and the command prints it again, which is why this is the command to reach for after a failure you did not understand rather than before it.

```console runnable
$ psql -X -c "\dconfig log_statement"
List of configuration parameters
   Parameter   | Value 
---------------+-------
 log_statement | all
(1 row)
```

```console runnable
$ psql -X -c "\dconfig log_m*"
   List of configuration parameters
         Parameter          |  Value  
----------------------------+---------
 log_min_duration_sample    | -1
 log_min_duration_statement | -1
 log_min_error_statement    | error
 log_min_messages           | warning
(4 rows)
```

Two readings of the configuration catalog without writing a query against it. The command takes the same pattern language as the rest of the family, which is how the second reading printed the four parameters whose names begin the same way, including two that are at their built-in default. Given no pattern at all it prints only the parameters that differ from their default, which on a freshly installed cluster is a short and very informative list. The module on [[configuration]] is about what those values mean.

```console runnable
$ psql -X -c "\dp app.items"
                                Access privileges
 Schema | Name  | Type  |    Access privileges     | Column privileges | Policies 
--------+-------+-------+--------------------------+-------------------+----------
 app    | items | table | learner=arwdDxtm/learner+|                   | 
        |       |       | app=r/learner            |                   | 
(1 row)
```

```console runnable
$ psql -X -c "\df app.*"
                           List of functions
 Schema |     Name     | Result data type | Argument data types | Type 
--------+--------------+------------------+---------------------+------
 app    | double_price | numeric          | integer             | func
(1 row)
```

```console runnable
$ psql -X -c "\dx"
                          List of installed extensions
  Name   | Version | Default version |   Schema   |         Description          
---------+---------+-----------------+------------+------------------------------
 plpgsql | 1.0     | 1.0             | pg_catalog | PL/pgSQL procedural language
(1 row)
```

```console runnable
$ psql -X -c "\lo_list"
      Large objects
 ID | Owner | Description 
----+-------+-------------
(0 rows)
```

The privilege listing is the one to paste into a review, and it is the same access control list from the module on [[roles-and-security]] printed in a shape that does not need a query. The function listing, the extension listing and the large object listing are three more questions with a one-word answer, and the last of them is worth running once on any database you have inherited, because a database with large objects in it behaves differently in a dump, which is the subject of the module on [[backup-and-restore]].

## What a mistake gives you

Three kinds of failure are possible at the prompt, they report differently, and in a script the difference between them is the exit status.

```console runnable
$ psql -X -c "\nosuch"; echo "exit $?"
invalid command \nosuch
exit 1
```

A command that does not exist is a client-side error. The message is one line, it names what you typed, and the exit status is one.

```console runnable
$ psql -X -c "select * from nosuch"; echo "exit $?"
ERROR:  relation "nosuch" does not exist
LINE 1: select * from nosuch
                      ^
exit 1
```

A statement the server rejected is a server-side error. The message has the server's own shape, with the position marker under the offending word, and the exit status is also one.

```console runnable
$ psql -X -c "\dt app.*" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ psql -X -c "\echo a" -c "\q" -c "\echo b"; echo "exit $?"
a
b
exit 0
```

A meta-command that found nothing, as earlier, exits zero. And the quit command, which ends an interactive session, is ignored when psql is running commands from the command line, so the second echo ran and the status was zero. That is worth knowing because it means a quit command cannot be used to stop a script early. The lesson on scripting later in this module has the thing that can.

```console runnable
$ psql -X -c "\timing"
Timing is on.
```

That is the trap in the section above about commands that report when given no argument. The timing command is not one of them. With no argument it toggles, so a line meant to ask whether timing is on turns it on instead, and the only way to ask without changing anything is the help listing, which prints the current state in brackets beside the command. The same is true of several of the on-or-off commands, and the rule is to pass the word rather than leave it out.

## The same job in MySQL

MySQL's client has its own commands and they look the same from a distance, a backslash and a letter, and the two most important things about them are different. The list is a tenth of the size, and the describing commands are not in it at all, because in MySQL they are SQL.

```console runnable
$ mysql -S my/my.sock -u root -e "help" | head -14
?         (\?) Synonym for `help'.
clear     (\c) Clear the current input statement.
connect   (\r) Reconnect to the server. Optional arguments are db and host.
delimiter (\d) Set statement delimiter.
edit      (\e) Edit command with $EDITOR.
ego       (\G) Send command to mysql server, display result vertically.
exit      (\q) Exit mysql. Same as quit.
go        (\g) Send command to mysql server.
help      (\h) Display this help.
nopager   (\n) Disable pager, print to stdout.
notee     (\t) Don't write into outfile.
pager     (\P) Set PAGER [to_pager]. Print the query results via PAGER.
print     (\p) Print current command.
prompt    (\R) Change your mysql prompt.
```

```console runnable
$ mysql -S my/my.sock -u root -e "help" | grep -c "^[a-z?]"
27
```

```console runnable
$ mysql -S my/my.sock -u root -e "help" | grep -E "^(clear|connect|delimiter|source|tee)"
clear     (\c) Clear the current input statement.
connect   (\r) Reconnect to the server. Optional arguments are db and host.
delimiter (\d) Set statement delimiter.
source    (\.) Execute an SQL script file. Takes a file name as an argument.
tee       (\T) Set outfile [to_outfile]. Append everything into given outfile.
```

Twenty-seven commands against a hundred and twenty, and look at the three in the last reading. In psql a backslash followed by c connects to a database. In MySQL it clears the statement being typed. A backslash followed by r reconnects in MySQL, and a backslash followed by d, which in psql is the single most used command in the client, sets the statement delimiter in MySQL, which is the thing you need before writing a trigger body, as the module on [[triggers]] does. The two clients share a notation and almost none of its meanings, so the instinct built in one of them is actively wrong in the other.

The commands that are missing are the interesting half. There is no listing command, no describing command and no privilege command, because MySQL answers those questions with statements, and this instance has its general log turned on and writing to a table, so the question of what the server received can be settled rather than argued.

```console runnable
$ mysql -S my/my.sock -u root -e "truncate table mysql.general_log"
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "show tables"
Tables_in_shop
items
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "describe items"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL	
sku	varchar(10)	NO		NULL	
price	decimal(10,2)	NO		NULL	
```

```console runnable
$ mysql -S my/my.sock -u root -NB -e "select command_type, argument from mysql.general_log where command_type = 'Query' and argument not like 'select @@version_comment%' and argument not like 'select command_type%' order by event_time"
Query	show tables
Query	describe items
```

Both of them are in the log, as statements, because that is what they were. The consequence is the whole difference between the two clients. In MySQL a describing command is a statement, so it is parsed by the server, it is checked against privileges, it can appear inside a prepared statement, it shows up in the slow query log and in the digest table from the auditing lesson of the module on [[roles-and-security]], and it is filtered by what the account may see. In psql a describing command is a client feature that reads a catalog the server lets everybody read, so it is none of those things. Neither arrangement is better, but a review that asks how somebody listed the tables of a database gets an answer in MySQL and gets nothing in Postgres.

A client command can still talk to the server, though, which is worth one measurement so the rule does not get overstated.

```console runnable
$ mysql -S my/my.sock -u root -e "truncate table mysql.general_log"
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "status" | grep -E "^(Current database|Current user)"
Current database:	shop
Current user:		root@localhost
```

```console runnable
$ mysql -S my/my.sock -u root -NB -e "select command_type, argument from mysql.general_log where argument not like 'select @@version_comment%' and argument not like 'select command_type%' order by event_time"
Quit	
Connect	root@localhost on shop using Socket
Query	select DATABASE(), USER() limit 1
Query	select @@character_set_client, @@character_set_connection, @@character_set_server, @@character_set_database limit 1
Statistics	
Quit	
Connect	root@localhost on  using Socket
```

The status command is a client command, and the log shows what it asked the server for in order to answer. Two queries and a protocol-level statistics request, none of which was typed by anybody. The connection and disconnection rows are there because every one of these invocations is its own connection, which is the other thing the general log makes obvious.

Two more, one that sends nothing at all and one that sends something that is not a query.

```console runnable
$ mysql -S my/my.sock -u root -e "truncate table mysql.general_log"
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "delimiter ;;"
```

```console runnable
$ mysql -S my/my.sock -u root -e "use shop"
```

```console runnable
$ mysql -S my/my.sock -u root -NB -e "select command_type, argument from mysql.general_log where argument not like 'select @@version_comment%' and argument not like 'select command_type%' order by event_time"
Quit	
Connect	root@localhost on shop using Socket
Quit	
Connect	root@localhost on  using Socket
Query	SELECT DATABASE()
Init DB	shop
Quit	
Connect	root@localhost on  using Socket
```

The delimiter command produced a connection and no query, which makes it the purest client-side command in MySQL, and that matters because the delimiter is the one piece of MySQL syntax that exists only in clients, so a tool that is not the command line client has no delimiter and a script written with one in it will not run through that tool. The use command produced an Init DB row rather than a query row, because changing the current database is its own protocol message, with a query after it that the client sends to find out what the current database now is. So the three categories in MySQL are statements, client commands that send nothing, and client commands that send something other than a statement, and only the log can tell you which is which.

```console runnable
$ mysql -S my/my.sock -u root -e "\nosuch"; echo "exit $?"
PAGER set to stdout
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'osuch' at line 1
exit 1
```

That is the last difference and the sharpest one. MySQL matched only the first character after the backslash, carried out the command it names, which here is the one that turns the pager off, and sent the rest of the word to the server as SQL, where it became a syntax error complaining about a word nobody typed. psql reads the whole word and tells you the whole word was wrong. A mistyped command is a one-line message in one client and a syntax error about a fragment in the other.

## And in SQLite

The SQLite shell has dot-commands, the same idea with a different punctuation mark, and the same single fact behind all of their behaviour, which is that the library knows nothing about them.

```console runnable
$ sqlite3 shop.db ".help" | grep -c "^[.]"
63
```

```console runnable
$ sqlite3 shop.db ".help" | head -6
.archive ...             Manage SQL archives
.auth ON|OFF             Show authorizer callbacks
.backup ?DB? FILE        Backup DB (default "main") to FILE
.bail on|off             Stop after hitting an error.  Default OFF
.cd DIRECTORY            Change the working directory to DIRECTORY
.changes on|off          Show number of rows changed by SQL
```

```console runnable
$ sqlite3 shop.db ".help tables"
.tables ?TABLE?          List names of tables matching LIKE pattern TABLE
```

Sixty-three of them, and the help text is a one-line entry for each, so the help command with an argument is the fastest way to recall an option you half remember. The entry for the listing command is the one to read closely, because of what its argument is called.

```console runnable
$ sqlite3 shop.db ".tables"
items   orders
```

```console runnable
$ sqlite3 shop.db "select name from sqlite_schema where type = 'table' order by name"
items
orders
```

The listing command and the query it stands for. The dot-command is a query over the schema table, run by the shell on your behalf, exactly as psql does, and the argument its help entry calls a pattern is a LIKE pattern, which is the opposite of psql's rule. In the SQLite shell a per cent sign is the wildcard and an asterisk is not.

```console runnable
$ sqlite3 shop.db ".schema items"
CREATE TABLE items (id integer primary key, sku text not null, price real not null);
```

```console runnable
$ sqlite3 shop.db ".databases"
main: /home/learner/lab/mc1/shop.db r/w
```

The schema command prints the statement that created the object, which is possible because SQLite keeps that text verbatim in the schema table rather than reconstructing it, and the databases command prints the file behind each attached name, which is the only place the shell will tell you which file you are actually working on.

```console runnable
$ sqlite3 shop.db ".show"
        echo: off
         eqp: off
     explain: auto
     headers: off
        mode: list
   nullvalue: ""
      output: stdout
colseparator: "|"
rowseparator: "\n"
       stats: off
       width: 
    filename: shop.db
```

That is the shell's own state, every bit of it client-side, and none of it in the file. Twelve settings, of which the output mode and the header flag are the subject of the lesson on output formats later in this module.

```console runnable
$ sqlite3 shop.db ".nosuch"; echo "exit $?"
Error: unknown command or invalid arguments:  "nosuch". Enter ".help" for help
exit 1
```

```console runnable
$ sqlite3 shop.db "select 1; .tables"; echo "exit $?"
Error: in prepare, near ".": syntax error
  .tables
  ^--- error here
1
exit 1
```

An unknown dot-command is an error with a non-zero exit status, which is stricter than psql's unknown command and much stricter than its unknown pattern. And a dot-command is only recognised at the start of a line, so one placed after a statement on the same line went to the parser as SQL and produced a syntax error pointing at the dot, with the result of the statement before it printed first.

```console runnable
$ python3 -c "import sqlite3; sqlite3.connect('shop.db').execute('.tables')" 2>&1 | tail -2
                    ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~^^^^^^^^^^^
sqlite3.OperationalError: near ".": syntax error
```

The same thing from the other side, and the clearest demonstration in the lesson that these commands belong to a program rather than to a database. Handing a dot-command to the library through any other client is a syntax error, because the thing that understands it is the shell. Everything in this lesson is true of the three clients in the same way. The commands with the punctuation mark in front of them are features of a program that happens to speak to a database, and knowing which program you are typing into is the whole skill.

## What to remember

A line beginning with a backslash is read and carried out by psql, and the server never receives it, which is why no privilege can stop one and no server-side audit can record one.

The describing commands do send something, and it is a query against the catalog that psql has stored inside itself, which is why their output is a formatted table and why they change between releases.

That query reads a catalog every role may read, so listing the objects in a schema is not privilege-filtered, and a role that may read none of the rows can still enumerate all of the names.

A meta-command ends at the end of the line, so a semicolon after it is part of its last argument rather than a terminator.

Arguments are split on whitespace before the command sees them, and a single-quoted argument is one argument with its spaces intact.

A pattern in a describing command uses an asterisk and a question mark as its wildcards, passes everything else through to a regular expression, and treats a per cent sign as an ordinary character.

A pattern with no dot in it is matched only against the objects visible on the search path, which is why a table in a schema that is not on the path is not found by a bare pattern and is found by a qualified one.

A pattern that matches nothing and a help topic that does not exist are both messages with a zero exit status, so neither can be used as a test.

An unknown meta-command exits one, as does a statement the server rejected, and the two are told apart by whether the message has the server's shape.

The connect command opens a new connection and closes the old one, so every temporary table, prepared statement, session parameter and advisory lock goes with it.

In a script a connect command that fails leaves psql with no connection and ends the run, which is not what it does interactively.

The question mark command prints twelve section names and a hundred and twenty commands, and the sections are a better map than the list.

The letters in square brackets in that listing are modifiers that attach to the command name, and a word in capitals is an argument you supply.

The help command for SQL holds the syntax of every statement and ends each entry with the manual URL for the client's own major version, which is the fastest documentation lookup there is.

Commands that take an on or off word mostly report when given no argument, and the timing command is the exception that toggles instead, so pass the word.

MySQL's client has twenty-seven commands and no describing commands at all, because in MySQL those are statements, which the server parses, checks against privileges and writes to its logs.

MySQL matches only the first character after a backslash, so a mistyped command runs something and sends the rest to the server as SQL.

The SQLite shell's dot-commands are the same idea, its listing pattern is a LIKE pattern rather than psql's, and a dot-command handed to the library through any other client is a syntax error.

```quiz
id: mc-q1
question: You run the command that lists tables. What does the server receive?
options:
  - text: A query against the catalog that psql has stored inside itself, with the pattern pasted into it
    correct: true
    explain: The meta-command never leaves the client, and the log shows a select over pg_class and pg_namespace arriving in its place.
  - text: The meta-command itself, which the server expands into a catalog query
    why: The server has no idea the command exists, and the log holds no trace of its text.
  - text: Nothing at all, since the listing is built from what the client already knows
    why: Only the server has the catalog, and the log proves a query arrived.
  - text: A protocol message of its own, outside the statement path
    why: It arrives as an ordinary statement, which is why ordinary statement logging catches it.
```

```quiz
id: mc-q2
question: A role has select on one table of a schema and nothing on the other. What does the table listing show it?
options:
  - text: Both tables, because the catalog the listing reads is readable by every role that can connect
    correct: true
    explain: The listing is not privilege-filtered in Postgres, so the role sees both names and is refused only when it asks for a row.
  - text: Only the table it may read, since the listing is filtered the way the information schema is
    why: The standard views filter by privilege, but the listing commands query pg_class, which does not.
  - text: Neither, since listing a schema needs usage on it
    why: Usage governs resolving names in a statement, not reading the catalog rows that describe them.
  - text: Both, but with the one it may not read marked as refused
    why: There is no such marking, and nothing in the output distinguishes the two.
```

```quiz
id: mc-q3
question: Every table lives in a schema that is not on the search path. A pattern with no dot in it finds nothing. Why?
options:
  - text: Because a pattern with no schema part is matched only against the objects visible on the search path
    correct: true
    explain: Qualifying the pattern with the schema, or putting the schema on the path, makes the same pattern find the tables.
  - text: Because the pattern was folded to lower case and the names are not
    why: Folding affects case, not which schemas are searched, and the names here are lower case already.
  - text: Because the wildcards do not match across a dot
    why: There was no dot in the pattern, and the wildcards do match any run of characters within a name.
  - text: Because the role lacks usage on the schema
    why: The same command as a superuser gives the same empty answer, since the cause is the path.
```

```quiz
id: mc-q4
question: You type a per cent sign into the pattern of a describing command. What happens?
options:
  - text: It is matched literally, so nothing is found unless a name really contains one
    correct: true
    explain: The pattern language uses an asterisk and a question mark as wildcards and passes the rest to a regular expression, where a per cent sign has no special meaning.
  - text: It works as in LIKE, since the pattern is handed to the server as a LIKE expression
    why: That is the SQLite shell's rule, not psql's, and the measurement here finds nothing.
  - text: It is rejected as an invalid pattern
    why: There is no error, only the message that nothing was found.
  - text: It matches a single character, as the question mark does
    why: The single-character wildcard is the question mark, and the per cent sign is not a wildcard at all.
```

```quiz
id: mc-q5
question: A line in a script reads a meta-command followed by its argument and then a semicolon. What does psql do with the semicolon?
options:
  - text: It makes it part of the last argument, because a meta-command ends at the end of the line
    correct: true
    explain: The echo command printed the semicolon, which is the harmless version of a mistake that elsewhere puts a stray character into a value.
  - text: It ends the meta-command and starts a new statement
    why: A semicolon terminates a statement, and a meta-command is not one.
  - text: It is ignored, as trailing punctuation
    why: Nothing is ignored, as the printed output shows.
  - text: It raises an error about an unterminated command
    why: The command ran and the exit status was zero.
```

```quiz
id: mc-q6
question: A session creates a temporary table, then runs the connect command to reach another database. What became of the temporary table?
options:
  - text: It is gone, because the connect command opened a new connection and closed the old one
    correct: true
    explain: Everything that lived in the session goes with it, which the reading here shows with a session parameter that reverted to the client default.
  - text: It is still there, since the connect command switches database inside the same session
    why: There is no server-side switch between databases, and the reconnection is a new backend.
  - text: It moved with the session, since temporary objects follow the role
    why: A temporary table belongs to a session, and the session ended.
  - text: It is still there but invisible until you connect back
    why: A temporary schema is dropped when its session ends, so there is nothing to come back to.
```

```quiz
id: mc-q7
question: A script's connect command names a database that does not exist. What happens next?
options:
  - text: The script ends with no connection and psql exits with status one
    correct: true
    explain: The previous connection is kept only in an interactive session, so in a script the next statement never runs.
  - text: The previous connection is kept and the next statement runs against it
    why: That is the interactive behaviour, and in a script the reading says it is not connected to a database.
  - text: The connect command is skipped with a warning and the script continues
    why: The failure is reported and the run ends, which the exit status of one records.
  - text: psql retries the connection until it succeeds
    why: There is no retry, and the message arrives at once.
```

```quiz
id: mc-q8
question: Which of these exits with a status of zero?
options:
  - text: A describing command whose pattern matched nothing
    correct: true
    explain: Both an empty match and an unknown help topic are messages rather than errors, which is why neither can be used as a test in a script.
  - text: A meta-command that does not exist
    why: An unknown command is a client-side error and exits one.
  - text: A statement the server rejected
    why: A server error exits one, with the position marker in its message.
  - text: A connect command that could not reach its target
    why: That one ends the run with status one and no connection.
```

```quiz
id: mc-q9
question: A review asks how somebody listed the tables of a database. Which engine can answer from its logs, and why?
options:
  - text: MySQL, because its describing commands are statements that the server parses and logs
    correct: true
    explain: The general log holds the show and describe statements as text, while in Postgres the equivalent is a client feature and only the catalog query it generated could ever appear.
  - text: Postgres, because the client sends the meta-command for the server to carry out
    why: The meta-command never leaves the client, and the log has no trace of its text.
  - text: Both, since both clients send their describing commands to the server
    why: Only one of the two does, and the logs here show the difference.
  - text: Neither, since describing commands are client features in both
    why: In MySQL they are SQL, which is why they are also checked against privileges.
```

```task
id: mc-find
title: Finding a command without leaving psql
folder: /home/learner/lab/mc-find
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mc-find
  rm -f /home/learner/lab/mc-find/sections.txt /home/learner/lab/mc-find/count.txt /home/learner/lab/mc-find/help.txt /home/learner/lab/mc-find/nohelp.txt
goal: |
  Build a cluster on port 6040 whose socket lives in the task folder and which trusts every role over that socket. Then answer four questions about psql itself, using nothing but psql.

  Produce four files:

  1. `sections.txt` -- the section names of the backslash command listing, one per line and in the order the listing prints them
  2. `count.txt` -- how many command entries that listing holds, which is one number
  3. `help.txt` -- three lines of the help entry for the truncate statement, its command line, its description line and its manual link, in that order
  4. `nohelp.txt` -- the two lines psql prints for a help topic that does not exist, followed by a line reading the word exit and its exit status

  Every line of all four files comes out of psql, so no query is needed anywhere in this task.
hints:
  - 'The listing of backslash commands is the question mark command, and it can be passed to the -c option like any other.'
  - 'A section name is the only kind of line in that listing that begins at the left margin with a capital letter.'
  - 'Every command entry begins with two spaces and a backslash, which is enough to count them.'
  - 'The manual link is the last thing a help entry prints, with one blank line after it.'
solution: |
  cd /home/learner/lab/mc-find
  rm -f sections.txt count.txt help.txt nohelp.txt
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6040" "unix_socket_directories = '/home/learner/lab/mc-find'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l pg.log start > /dev/null
  export PGHOST=/home/learner/lab/mc-find
  export PGPORT=6040
  export PGDATABASE=postgres
  psql -w -X -c "\?" | grep -E "^[A-Z]" > sections.txt
  psql -w -X -c "\?" | grep -c '^  \\' > count.txt
  psql -w -X -c "\h truncate" | head -2 > help.txt
  psql -w -X -c "\h truncate" | tail -2 | head -1 >> help.txt
  psql -w -X -c "\h nosuchthing" > nohelp.txt 2>&1
  echo "exit $?" >> nohelp.txt
checks:
  - name: "the twelve sections"
    run: cd /home/learner/lab/mc-find && test -s sections.txt && cat sections.txt
    expect: |
      General
      Help
      Query Buffer
      Input/Output
      Conditional
      Informational
      Large Objects
      Formatting
      Connection
      Operating System
      Variables
      Extended Query Protocol
  - name: "and how many commands they hold"
    run: cd /home/learner/lab/mc-find && test -s count.txt && cat count.txt
    expect: |
      120
  - name: "one statement's syntax and where it is written up"
    run: cd /home/learner/lab/mc-find && test -s help.txt && cat help.txt
    expect: |
      Command:     TRUNCATE
      Description: empty a table or set of tables
      URL: https://www.postgresql.org/docs/18/sql-truncate.html
  - name: "a topic that does not exist is not an error"
    run: cd /home/learner/lab/mc-find && test -s nohelp.txt && cat nohelp.txt
    expect: |
      No help available for "nosuchthing".
      Try \h with no arguments to see available help.
      exit 0
```

```task
id: mc-parse
title: How psql reads an argument
folder: /home/learner/lab/mc-parse
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mc-parse
  rm -f /home/learner/lab/mc-parse/args.txt /home/learner/lab/mc-parse/percent.txt /home/learner/lab/mc-parse/path.txt /home/learner/lab/mc-parse/exits.txt
goal: |
  Build a cluster on port 6041 whose socket lives in the task folder and which trusts every role over that socket, a database called shop, and a schema called app inside it holding two tables named items and orders. Leave the search path alone.

  Then measure how psql parses what you give it.

  Produce four files:

  1. `args.txt` -- three lines from three echo commands, the first printing two words separated by three spaces with no quoting, the second printing the same text inside single quotes, and the third printing the word hi followed by a semicolon
  2. `percent.txt` -- the one line a table listing prints for the pattern app.item followed by the per cent sign
  3. `path.txt` -- two numbers, how many table rows the pattern that is a star, the word item and a star finds before and after the app schema is put on the search path
  4. `exits.txt` -- three lines, each reading the word exit and a status, for a backslash command that does not exist, a table listing whose pattern matched nothing, and a statement the server rejected

  Count the rows of a listing rather than its lines, since a listing has a title, a header and a rule above its rows.
hints:
  - 'The echo command prints its arguments with exactly one space between them, which is what the first two lines measure.'
  - 'Every row of a table listing begins with a space and the schema name, which is enough to count rows.'
  - 'A second -c option in the same invocation runs after the first, so the search path can be set and used in one command.'
  - 'Send the output of each failing command to the bin and keep only its status.'
solution: |
  cd /home/learner/lab/mc-parse
  rm -f args.txt percent.txt path.txt exits.txt
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6041" "unix_socket_directories = '/home/learner/lab/mc-parse'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l pg.log start > /dev/null
  export PGHOST=/home/learner/lab/mc-parse
  export PGPORT=6041
  export PGDATABASE=postgres
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app" -c "create table app.items (id int primary key, sku text)" -c "create table app.orders (id int primary key, qty int)"
  psql -w -X -c "\echo one   two" > args.txt
  psql -w -X -c "\echo 'one   two'" >> args.txt
  psql -w -X -c "\echo hi;" >> args.txt
  psql -w -X -c "\dt app.item%" > percent.txt 2>&1
  psql -w -X -c "\dt *item*" | grep -c "^ app" > path.txt
  psql -w -X -c "set search_path = app" -c "\dt *item*" | grep -c "^ app" >> path.txt
  psql -w -X -c "\nosuch" > /dev/null 2>&1
  echo "exit $?" > exits.txt
  psql -w -X -c "\dt nosuch" > /dev/null 2>&1
  echo "exit $?" >> exits.txt
  psql -w -X -c "select * from nosuch" > /dev/null 2>&1
  echo "exit $?" >> exits.txt
checks:
  - name: "three arguments, three results"
    run: cd /home/learner/lab/mc-parse && test -s args.txt && cat args.txt
    expect: |
      one two
      one   two
      hi;
  - name: "the wildcard that is not one"
    run: cd /home/learner/lab/mc-parse && test -s percent.txt && cat percent.txt
    expect: |
      Did not find any tables named "app.item%".
  - name: "a bare pattern searches the path"
    run: cd /home/learner/lab/mc-parse && test -s path.txt && cat path.txt
    expect: |
      0
      1
  - name: "which failures are failures"
    run: cd /home/learner/lab/mc-parse && test -s exits.txt && cat exits.txt
    expect: |
      exit 1
      exit 0
      exit 1
```

```task
id: mc-sent
title: What the server received
folder: /home/learner/lab/mc-sent
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mc-sent
  rm -f /home/learner/lab/mc-sent/sent.txt /home/learner/lab/mc-sent/listed.txt /home/learner/lab/mc-sent/newsession.txt /home/learner/lab/mc-sent/failed.txt
goal: |
  Build a cluster on port 6042 whose socket lives in the task folder, which trusts every role over that socket, which logs every statement, and whose log line prefix is empty. Create a role called app that can log in, a database called other, a database called shop, and inside shop a schema called app holding two tables named items and orders. Grant the role usage on the schema and select on items and nothing else.

  Then settle what the server does and does not receive.

  Produce four files:

  1. `sent.txt` -- two numbers, how many statement log lines the server received from a backslash command that prints a string, and how many it received from one that lists the tables of the app schema
  2. `listed.txt` -- the number of table rows the listing shows the application role, followed by the error line that role gets when it counts the rows of the table it was granted nothing on
  3. `newsession.txt` -- two lines, the application name a session set for itself, and the application name the same invocation reports after a connect command to the other database
  4. `failed.txt` -- a line reading the word exit and the status of an invocation whose connect command names a database that does not exist, followed by the last line that invocation printed

  Take a copy of the log before each of the first two measurements and count what the difference between the copy and the log holds, rather than counting the whole log.
hints:
  - 'A backslash command that prints a string sends nothing to the server at all, so the first number is zero.'
  - 'A listing sends one statement, which the log records as one line beginning with the word statement however many lines of SQL it holds.'
  - 'Quiet mode suppresses command tags and the message a connect command prints, and leaves the result row alone.'
  - 'Keep the output of the failing invocation in a file of its own so that its status and its last line can both be read afterwards.'
solution: |
  cd /home/learner/lab/mc-sent
  rm -f sent.txt listed.txt newsession.txt failed.txt conn.out b1.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6042" "unix_socket_directories = '/home/learner/lab/mc-sent'" "listen_addresses = ''" "log_statement = 'all'" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l pg.log start > /dev/null
  export PGHOST=/home/learner/lab/mc-sent
  export PGPORT=6042
  export PGDATABASE=postgres
  psql -w -q -c "create role app login"
  psql -w -q -c "create database other"
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app" -c "create table app.items (id int primary key, sku text)" -c "create table app.orders (id int primary key, qty int)"
  psql -w -q -c "grant usage on schema app to app" -c "grant select on app.items to app"
  cp pg.log b1.log
  psql -w -X -c "\echo nothing to send" > /dev/null
  diff b1.log pg.log | grep -c "statement:" > sent.txt
  psql -w -X -c "\dt app.*" > /dev/null
  diff b1.log pg.log | grep -c "statement:" >> sent.txt
  psql -w -X -U app -c "\dt app.*" | grep -c "^ app" > listed.txt
  psql -w -X -U app -c "select count(*) from app.orders" 2>&1 | grep -o "ERROR.*" >> listed.txt
  psql -w -X -q -tA -c "set application_name = 'before'" -c "show application_name" > newsession.txt
  psql -w -X -q -tA -c "set application_name = 'before'" -c "\c other" -c "show application_name" >> newsession.txt
  psql -w -X -c "\c nosuchdb" -c "select 1 as still_here" > conn.out 2>&1
  echo "exit $?" > failed.txt
  tail -1 conn.out >> failed.txt
checks:
  - name: "nothing, then one statement"
    run: cd /home/learner/lab/mc-sent && test -s sent.txt && cat sent.txt
    expect: |
      0
      1
  - name: "every name, one row"
    run: cd /home/learner/lab/mc-sent && test -s listed.txt && cat listed.txt
    expect: |
      2
      ERROR:  permission denied for table orders
  - name: "the session that was replaced"
    run: cd /home/learner/lab/mc-sent && test -s newsession.txt && cat newsession.txt
    expect: |
      before
      psql
  - name: "a connect command that could not"
    run: cd /home/learner/lab/mc-sent && test -s failed.txt && cat failed.txt
    expect: |
      exit 1
      You are currently not connected to a database.
```
