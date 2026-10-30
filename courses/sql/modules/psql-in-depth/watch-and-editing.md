---
id: watch-and-editing
title: "Watching and editing"
summary: "Repeat a query on a timer, hand the last one to an editor, and say why a script has no history."
minutes: 35
objectives:
  - "Repeat a query on a timer with the watch command, and stop it after a count or when the result shrinks"
  - "Say what the watch command does that a shell loop around the client does not"
  - "Edit the query buffer, a function or a view in an editor, and say when the edited text is run and when it is thrown away"
  - "Read the history settings, and say why there is no history in a script at all"
---

Three things in this lesson are about the same idea: psql keeps a query buffer and a connection, and the commands here reuse them. The watch command re-sends the buffer on a timer over the same connection. The editor commands hand the buffer to a program and take back what it wrote. The history is the list of buffers you have already sent, which exists only when there is a person at a keyboard.

The watch command is the one worth learning first, because the thing people usually do instead is worse. Wrapping a shell loop around the client answers the same question and opens a new connection for every answer, which changes what the numbers mean as soon as the question is about connections or about a session.

## The lab

One cluster on port 5967 with a database called shop and a schema called app holding a table of three rows, an empty table to insert into, a function and a view. Beside them are two tiny shell scripts that stand in for an editor so this lesson can be measured at all: one prints the file it was given and changes nothing, and one overwrites it with a statement of its own.

```console runnable
$ psql -w -X -c "select * from app.items order by id"
 id | sku  | price 
----+------+-------
  1 | AA-1 |  4.50
  2 | BB-2 | 19.00
  3 | CC-3 |  7.25
(3 rows)
```

```console runnable
$ for P1 in show.sh write.sh; do echo "== $P1"; cat "$P1"; done
== show.sh
#!/bin/sh
cat "$1"
== write.sh
#!/bin/sh
printf '%s\n' "select 'from the editor' as what;" > "$1"
```

A real editor is interactive, so nothing in this lesson could be measured with one. Both scripts take the file name psql hands them, which is exactly what psql asks of an editor and all it asks.

## Repeating a query

The watch command re-sends the query buffer at an interval. It cannot be used in a command line argument, so every reading here arrives on standard input, which is also how a monitoring script would do it.

```console runnable
$ printf '%s\n' "select count(*) as items from app.items \watch i=1 c=2" | psql -w -X 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
<the date and time> (every 1s)

 items 
-------
     3
(1 row)

<the date and time> (every 1s)

 items 
-------
     3
(1 row)
```

Two things are in that output besides the rows. The first is the header line with the time and the interval, printed before each run, and the second is the interval itself, which came from the first parameter.

The header is the table's title rather than part of the result, so the quiet option, which removes the command tags, leaves it exactly where it was.

```console runnable
$ printf '%s\n' "select count(*) as items from app.items \watch i=1 c=2" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
<the date and time> (every 1s)

 items 
-------
     3
(1 row)

<the date and time> (every 1s)

 items 
-------
     3
(1 row)
```

The count parameter is the one that makes this measurable, and in ordinary use it is left out so the command runs until it is interrupted. The interval has a default of two seconds, which the command uses when it is given a count and no interval, and which is visible in the header.

```console runnable
$ printf '%s\n' "select 7 as seven;" "\watch c=1" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
 seven 
-------
     7
(1 row)

<the date and time> (every 2s)

 seven 
-------
     7
(1 row)
```

That reading is also the look-then-run pairing of the generating lesson from the other side: the query had already run because it ended in a semicolon, and the watch command re-sent what was still in the buffer.

The interval can be a fraction of a second.

```console runnable
$ printf '%s\n' "select 8 as eight \watch i=0.5 c=2" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
<the date and time> (every 0.5s)

 eight 
-------
     8
(1 row)

<the date and time> (every 0.5s)

 eight 
-------
     8
(1 row)
```

The parameters are named in this version, and the second positional value the older spelling allowed is now a second interval, which is an error rather than a count.

```console runnable
$ printf '%s\n' "select 1 \watch 1 2" | psql -w -X 2>&1
\watch: interval value is specified more than once
```

An unrecognised name is an error of its own, which is the quickest way to find out that a parameter you remember from somewhere else does not exist here.

```console runnable
$ printf '%s\n' "select 1 \watch x=1" | psql -w -X 2>&1
\watch: unrecognized parameter "x=1"
```

With nothing in the buffer there is nothing to repeat.

```console runnable
$ printf '%s\n' "\watch" | psql -w -X 2>&1
\watch cannot be used with an empty query
```

And the whole command belongs to the client, so putting it in a SQL argument sends it to the server, which reads the backslash as SQL and says so.

```console runnable
$ psql -w -X -c "select 1 \watch c=1" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "\"
LINE 1: select 1 \watch c=1
                 ^
exit 1
```

## Stopping on its own

The third parameter is the one that turns a watch into a wait. It is a minimum number of rows, and the command stops as soon as the result has fewer than that, which is how a watch over a work queue ends when the queue empties rather than when somebody notices.

```console runnable
$ printf '%s\n' "select * from app.queue \watch i=1 c=3 m=1" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
<the date and time> (every 1s)

 id | body 
----+------
(0 rows)
```

The status is zero, so a script can watch a condition and then carry on.

```console runnable
$ printf '%s\n' "select * from app.queue \watch i=1 c=3 m=1" | psql -w -X -q > /dev/null 2>&1; echo "exit $?"
exit 0
```

With rows coming back it keeps going, so the same command with the same minimum runs its full count against a table that is not empty.

```console runnable
$ printf '%s\n' "select id from app.items \watch i=1 c=2 m=1" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
<the date and time> (every 1s)

 id 
----
  1
  2
  3
(3 rows)

<the date and time> (every 1s)

 id 
----
  1
  2
  3
(3 rows)
```

## Watching something that is not a query

Any statement can be repeated, not only a query. The header is not printed for a statement with no result, so what comes out is the command tag once per run.

```console runnable
$ printf '%s\n' "insert into app.queue (body) values ('a') \watch i=1 c=2" | psql -w -X 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
INSERT 0 1
INSERT 0 1
```

```console runnable
$ psql -w -X -tAc "select count(*) as rows_inserted from app.queue"
2
```

That is worth knowing twice over, because it is a convenient way to generate load and an easy way to insert the same row ten thousand times by walking away from a terminal.

## When the statement fails

An error stops the repetition at once rather than carrying on to the next interval.

```console runnable
$ printf '%s\n' "select nosuch \watch i=1 c=3" | psql -w -X -q 2>&1
ERROR:  column "nosuch" does not exist
LINE 1: select nosuch 
               ^
```

The status is still zero, which is the part to remember: a script that watches a query and checks the status cannot tell a watch that ran its count from one that stopped on an error after the first run.

```console runnable
$ printf '%s\n' "select nosuch \watch i=1 c=3" | psql -w -X -q > /dev/null 2>&1; echo "exit $?"
exit 0
```

## The header and the format

Being the title is also what decides where it is not printed, because a format that prints no title prints no timestamp either. In comma separated output there is no date at all, and the only sign that a second run happened is the column header appearing again.

```console runnable
$ printf '%s\n' "select sku from app.items order by id \watch i=1 c=2" | psql -w -X -q --csv 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/'
sku
AA-1
BB-2
CC-3
sku
AA-1
BB-2
CC-3
```

So a file of comma separated results gets a header line per run, which is the same thing two queries in one invocation did in the formatting lesson of this module, and is the reason a file wants the shell loop while a terminal wants the watch.

## One connection, not many

This is the measurement that justifies the command. The cluster is logging authorisations, so the lines in the log count the connections.

```console runnable
$ grep -c "connection authorized" p.log > c0.txt; printf '%s\n' "select 1 \watch i=1 c=3" | psql -w -X -q > /dev/null 2>&1; grep -c "connection authorized" p.log > c1.txt
```

```console runnable
$ for P2 in 1 2 3; do psql -w -X -q -c "select 1" > /dev/null; done; grep -c "connection authorized" p.log > c2.txt
```

```console runnable
$ awk 'NR == 1 {a = $1} NR == 2 {b = $1} NR == 3 {c = $1} END {print "the watch opened " (b - a) " connection and the loop opened " (c - b)}' c0.txt c1.txt c2.txt
the watch opened 1 connection and the loop opened 3
```

One connection against three. That is the difference, and it is not only about load: a temporary table, a prepared statement, a session setting, an advisory lock and a transaction all belong to a session, so a shell loop that reconnects cannot watch any of them, while this command can because every run is the same session. The module on [[locking]] has the query whose repeated reading is the usual reason to reach for this, and the module on [[monitoring]] has the rest of them.

## The query buffer

The buffer is the text psql has read and not yet sent. Three commands work on it directly, and all three are about the same text the watch command repeats.

The print command shows it.

```console runnable
$ printf '%s\n' "select 1 as a" "\p" | psql -w -X 2>&1
select 1 as a
 a 
---
 1
(1 row)
```

The reset command empties it, and then there is nothing to print.

```console runnable
$ printf '%s\n' "select 1 as a" "\r" "\p" | psql -w -X 2>&1
Query buffer reset (cleared).
Query buffer is empty.
```

The write command puts it in a file, which is the quickest way to keep a statement that took four attempts to get right.

```console runnable
$ printf '%s\n' "select 2 as b" "\w buf.sql" | psql -w -X -q 2>&1; cat buf.sql
 b 
---
 2
(1 row)

select 2 as b
```

It takes a program as well, with the same vertical bar the output commands take.

```console runnable
$ printf '%s\n' "select 3 as c" "\w | wc -c" | psql -w -X -q 2>&1
14
 c 
---
 3
(1 row)
```

One thing about the buffer catches people reading a script: at the end of the input psql sends what is left even though it never saw a semicolon.

```console runnable
$ printf '%s\n' "select 5 as e" | psql -w -X
 e 
---
 5
(1 row)
```

## The editor

The editor commands write the buffer to a temporary file, run a program on it, and read the file back. That is the whole mechanism, and everything surprising about them follows from the last step.

An editor that changes nothing leaves the buffer as it was, and the buffer is then sent at the end of the input like any other.

```console runnable
$ printf '%s\n' "select 1 as a" "\e" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
select 1 as a
 a 
---
 1
(1 row)
```

An editor that writes something else replaces the buffer with what it wrote, and because what it wrote ends in a semicolon it is sent immediately.

```console runnable
$ printf '%s\n' "select 1 as a" "\e" | PSQL_EDITOR=./write.sh psql -w -X 2>&1
      what       
-----------------
 from the editor
(1 row)
```

That immediacy is the one thing to be careful about. A statement edited into shape runs the moment the editor exits if it ends in a semicolon, with no further keystroke, so an editor is not a safe place to leave a half-finished delete.

An editor that exits with a failure is treated as a cancellation. Nothing is sent, the buffer is empty afterwards, and nothing at all is said about it.

```console runnable
$ printf '%s\n' "select 1 as a" "\e" "\p" | PSQL_EDITOR=/bin/false psql -w -X 2>&1; echo "exit $?"
Query buffer is empty.
exit 0
```

An editor that does not exist produces the message from the shell psql asked to run it, which is the clearest evidence that an editor here is just a program name.

```console runnable
$ printf '%s\n' "select 1 as a" "\e" | PSQL_EDITOR=./nosuch.sh psql -w -X 2>&1
sh: 1: exec: ./nosuch.sh: not found
```

The program comes from an environment variable, and the client's own name for it beats the general one.

```console runnable
$ printf '%s\n' "select 1 as a" "\e" | PSQL_EDITOR=./write.sh EDITOR=./show.sh psql -w -X 2>&1
      what       
-----------------
 from the editor
(1 row)
```

```console runnable
$ printf '%s\n' "select 1 as a" "\e" | EDITOR=./write.sh psql -w -X 2>&1
      what       
-----------------
 from the editor
(1 row)
```

With no buffer and no file name there is nothing for the command to do, and this is the one failure in the lesson that is a client error with a status of its own.

```console runnable
$ psql -w -X -c "\e" 2>&1; echo "exit $?"
no query buffer
exit 1
```

## Editing a file rather than the buffer

Given a file name the command edits that file, and what happens next depends on whether the editor changed it. An editor that changed nothing loads nothing, so the buffer stays as it was, which here means empty.

```console runnable
$ printf '%s\n' "\e one.sql" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
select count(*) as items from app.items;
```

```console runnable
$ printf '%s\n' "\e one.sql" "\p" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
select count(*) as items from app.items;
Query buffer is empty.
```

An editor that did change the file has its new content loaded into the buffer, sent at once because it ends in a semicolon, and left in the buffer afterwards where the print command finds it.

```console runnable
$ cp one.sql edit-me.sql; printf '%s\n' "\e edit-me.sql" "\p" | PSQL_EDITOR=./write.sh psql -w -X 2>&1; cat edit-me.sql
      what       
-----------------
 from the editor
(1 row)

select 'from the editor' as what;
select 'from the editor' as what;
```

So this form is for editing a script in place and running it in one keystroke, and the file on disk keeps the change.

## Editing a function or a view

Two more commands fetch an object's definition rather than the buffer, which is the difference between editing a statement and editing something that is already in the database.

The function one wraps the body in a create or replace statement, so saving it is the same thing as deploying it. The module on [[functions-and-procedures]] is about what goes inside.

```console runnable
$ printf '%s\n' "\ef app.total" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
CREATE OR REPLACE FUNCTION app.total()
 RETURNS numeric
 LANGUAGE sql
AS $function$select sum(price) from app.items$function$
No changes
```

A line number can be given after the name, and it needs one more environment variable than most people have set, which is the one holding the option that tells the editor to open at a line.

```console runnable
$ printf '%s\n' "\ef app.total 2" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
environment variable PSQL_EDITOR_LINENUMBER_ARG must be set to specify a line number
```

The view one does the same for a view, and prints the definition as the server stores it rather than as it was typed, which the describing lesson of this module measured from the other side. The module on [[views]] has the rest.

```console runnable
$ printf '%s\n' "\ev app.cheap" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
CREATE OR REPLACE VIEW app.cheap AS
 SELECT id,
    sku
   FROM app.items
  WHERE price < 10::numeric
No changes
```

With no name at all both commands produce a template, which is a quicker start on a new function than typing the clause names from memory.

```console runnable
$ printf '%s\n' "\ef" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
CREATE FUNCTION ( )
 RETURNS 
 LANGUAGE 
 -- common options:  IMMUTABLE  STABLE  STRICT  SECURITY DEFINER
AS $function$

$function$
No changes
```

```console runnable
$ printf '%s\n' "\ev" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
CREATE VIEW  AS
 SELECT 
  -- something...
No changes
```

A name that does not exist is an error from the server rather than from the client, and the status is zero.

```console runnable
$ printf '%s\n' "\ef nosuch.fn" | PSQL_EDITOR=./show.sh psql -w -X 2>&1; echo "exit $?"
ERROR:  function "nosuch.fn" does not exist
exit 0
```

```console runnable
$ printf '%s\n' "\ev app.nosuch" | PSQL_EDITOR=./show.sh psql -w -X 2>&1
ERROR:  relation "app.nosuch" does not exist
```

## The history

The history is the list of statements already sent. It is readline's rather than psql's, which is the single fact that explains everything about it: there is no history at all unless there is a terminal.

The command that prints it prints nothing here, and says nothing about why.

```console runnable
$ printf '%s\n' "select 9 as nine;" "\s" | psql -w -X -q 2>&1; echo "exit $?"
 nine 
------
    9
(1 row)


exit 0
```

The same command with a file name writes no file, and the client says nothing about it, so the only sign is the missing file, and the status in that reading comes from the listing rather than from psql.

```console runnable
$ printf '%s\n' "select 9 as nine;" "\s hist.txt" | psql -w -X -q > /dev/null 2>&1; ls hist.txt 2>&1; echo "exit $?"
ls: cannot access 'hist.txt': No such file or directory
exit 2
```

The settings are there whether or not anything is recorded. Two of them are in the listing of a fresh session.

```console runnable
$ psql -w -X -c "\set" | grep -E "^HIST"
HISTCONTROL = 'none'
HISTSIZE = '500'
```

The one naming the file is not, because it has no value until something sets it.

```console runnable
$ psql -w -X -c "\echo :HISTFILE"
:HISTFILE
```

The control one decides what is not recorded, and takes four values.

```console runnable
$ printf '%s\n' "\set HISTCONTROL ignoreboth" "\echo :HISTCONTROL" | psql -w -X 2>&1
ignoreboth
```

```console runnable
$ printf '%s\n' "\set HISTCONTROL nosuch" | psql -w -X 2>&1
unrecognized value "nosuch" for "HISTCONTROL"
Available values are: none, ignorespace, ignoredups, ignoreboth.
```

The size one is a count of lines.

```console runnable
$ printf '%s\n' "\set HISTSIZE 100" "\echo :HISTSIZE" | psql -w -X 2>&1
100
```

So in an interactive session the history is a file per user, the up arrow walks it, and these two settings decide how much of it is kept and whether duplicates and lines beginning with a space go in. In a script none of it exists, and a statement worth keeping has to be written somewhere by the write command above.

## The same job in MySQL

The MySQL client has the editor command and no watch command, which is the whole comparison in one line. Its editor command reads the same environment variable every other program does, with no client-specific one, and what it hands back is run.

```console runnable
$ EDITOR=./write.sh mysql shopwa -e "\e" 2>&1; echo "exit $?"
what
from the editor
exit 0
```

An editor that changes nothing leaves nothing to run, exactly as in psql.

```console runnable
$ EDITOR=./show.sh mysql shopwa -e "\e" 2>&1; echo "exit $?"
exit 0
```

The command has a long spelling as well, and the two are the same thing.

```console runnable
$ EDITOR=./write.sh mysql shopwa -e "edit" 2>&1
what
from the editor
```

There is no watch command, and because the client sends anything it does not recognise to the server, asking for one produces a syntax error from the server rather than a message from the client.

```console runnable
$ mysql shopwa -e "watch" 2>&1 | head -1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'watch' at line 1
exit 0
```

The status printed there belongs to the program the output was piped through rather than to the client, which is the trap the scripting lesson of this module measured in full.

What MySQL has instead of a watch command is a separate program with a repeat option, which pings the server on an interval. The module on [[the-command-line-programs]] has the rest of what it does.

```console runnable
$ mysqladmin -i 1 -c 2 ping 2>&1
mysqld is alive
mysqld is alive
```

That program repeats its own work rather than a query, so repeating a query in MySQL is a shell loop, and a shell loop reconnects.

```console runnable
$ for P3 in 1 2; do mysql -NB shopwa -e "select count(*) from items"; done
3
3
```

Four more client commands belong with the ones above because they decide where the output goes and what the client says. The first copies everything to a file.

```console runnable
$ mysql shopwa -e "tee out.txt" 2>&1
Logging to file 'out.txt'
```

In batch mode that file comes out empty, because what the option copies is the session transcript and there is no session.

```console runnable
$ mysql shopwa --tee=out.txt -e "select count(*) as items from items" 2>&1; echo "--- the tee file holds"; cat out.txt; echo "--- end"
Logging to file 'out.txt'
items
3
--- the tee file holds
--- end
```

Turning it off has a message of its own.

```console runnable
$ mysql shopwa -e "notee" 2>&1
Outfile disabled.
```

The pager command takes a program and says nothing.

```console runnable
$ mysql shopwa -e "pager cat" 2>&1; echo "exit $?"
exit 0
```

The warnings command, which makes the client fetch the warnings after every statement, says nothing either, and the loading lesson of this module is the reason to want it.

```console runnable
$ mysql shopwa -e "warnings" 2>&1
```

And the prompt can be set, which matters here only because it confirms what it did.

```console runnable
$ mysql shopwa -e "prompt mysql> " 2>&1
PROMPT set to 'mysql> '
```

## And in SQLite

The SQLite shell has neither command. It has the read command, which is the include command of the scripting lesson, and that is the closest thing to either of them.

```console runnable
$ sqlite3 shop.db ".read q.sql"
3
```

Both of the words this lesson is about are unknown commands, and unlike MySQL the shell does not send them anywhere, so the message is the shell's own and the status is one.

```console runnable
$ sqlite3 shop.db ".watch" 2>&1; echo "exit $?"
Error: unknown command or invalid arguments:  "watch". Enter ".help" for help
exit 1
```

```console runnable
$ sqlite3 shop.db ".edit" 2>&1; echo "exit $?"
Error: unknown command or invalid arguments:  "edit". Enter ".help" for help
exit 1
```

```console runnable
$ sqlite3 shop.db ".once" 2>&1; echo "exit $?"
exit 0
```

The output commands are there, and so is a command that runs a program, which is what a dot-command that does not exist in the other two clients usually turns out to be.

```console runnable
$ sqlite3 shop.db ".shell echo from the shell"
from the shell
```

The open command replaces the database the shell is attached to, which is how a one-off reading is taken without a file name on the command line.

```console runnable
$ sqlite3 ":memory:" ".open shop.db" "select count(*) as items from items;"
3
```

And repeating a query is a shell loop here too, which is cheap because there is no connection to open, so the thing the watch command saves in Postgres is the thing SQLite never had to pay for. The module on [[other-engines]] is the long version of that difference.

```console runnable
$ for P4 in 1 2; do sqlite3 shop.db "select count(*) from items;"; done
3
3
```

## What to remember

The watch command re-sends the query buffer on a timer over the same connection, and it works only when the input is a file or standard input, never a command line argument.

Its parameters are named, the interval defaults to two seconds, and the older second positional value is now a second interval rather than a count.

The minimum rows parameter stops the repetition when the result shrinks below it, which is how a watch becomes a wait, and the status is zero either way.

An error stops the repetition at once and the status is still zero, so a script cannot tell a watch that finished from one that failed on its first run.

A statement with no result can be watched too, and then there is no timestamp header and one command tag per run.

One watch is one connection and a shell loop is one connection per iteration, which is the whole reason the command exists and the reason it can watch a temporary table, a session setting or a transaction.

The timestamp is the table's title, so the quiet option keeps it and the comma separated format never prints it, which leaves a repeated column header as the only sign of a second run.

The query buffer is what psql has read and not yet sent, and the print, reset and write commands show it, empty it and save it, with the write command also taking a program after a vertical bar.

At the end of its input psql sends whatever is left in the buffer, semicolon or no semicolon.

The editor commands write the buffer to a file, run a program on it and read the file back, so the editor is only a program name and everything surprising follows from the reading back.

An editor whose text ends in a semicolon has that text sent the moment it exits, with no further keystroke.

An editor that exits with a failure cancels the edit, empties the buffer and says nothing at all about it.

With a file name the command edits that file, loads nothing if the editor left it alone, and loads, runs and keeps the new content if the editor changed it.

The function and view forms fetch a definition as a create or replace statement, which makes saving the edit the same thing as deploying it.

The history belongs to readline, so in a script there is none, the command that prints it prints nothing, and the command that saves it writes no file.

MySQL has the editor command and no watch command, and what it has instead repeats a ping rather than a query, so repeating a query there is a shell loop with a connection per iteration.

The SQLite shell has neither command and says so itself with a status of one, and a shell loop costs it nothing because there is no connection to open.
```quiz
id: wa-q1
question: Where can the watch command be used?
options:
  - text: Only where psql is reading its input, which means standard input or a file or a heredoc
    correct: true
    explain: A monitoring script feeds it on standard input. In a command line SQL argument the text is handed to the server untouched.
  - text: Anywhere, including a SQL argument on the command line
    why: That argument goes to the server as it stands, and the server reads the backslash as SQL and gives a syntax error.
  - text: Only in an interactive session, because it needs a terminal to repaint
    why: Standard input and a file both work, which is the only way it could be measured here.
  - text: Only after a statement that was ended with a semicolon
    why: It repeats an unterminated buffer too. What it needs is a buffer that is not empty.
```
```quiz
id: wa-q2
question: What does the minimum rows parameter of the watch command do?
options:
  - text: It stops the repetition as soon as a result comes back with fewer rows than that
    correct: true
    explain: Over an empty queue the watch ran once and stopped, with a status of zero, which is how a watch becomes a wait.
  - text: It waits, without printing anything, until a result has at least that many rows
    why: Every run is printed. The parameter decides when to stop, not when to start.
  - text: It limits how many rows each run prints
    why: Nothing in the watch command touches the result. That is a limit clause.
  - text: It stops as soon as a result has at least that many rows
    why: It is the other way round, which is what makes it useful over a queue that is emptying.
```
```quiz
id: wa-q3
question: A watched statement fails on its second run. What does psql do, and what does the shell see?
options:
  - text: It prints the error, stops repeating, and exits zero
    correct: true
    explain: So the status cannot tell a watch that ran its whole count from one that stopped on an error, which is worth knowing before a script branches on it.
  - text: It prints the error and carries on at the next interval
    why: The repetition stops at the error rather than retrying.
  - text: It prints the error and exits three, as a script with the stop variable does
    why: The status is zero. The three in the scripting lesson comes from the stop-on-error variable, which is a different mechanism.
  - text: It rolls the statement back and repeats it
    why: There is nothing to roll back and nothing is retried.
```
```quiz
id: wa-q4
question: The line of date and time above each run is the table's title. What follows from that?
options:
  - text: The quiet option keeps it and the comma separated format never prints it
    correct: true
    explain: A watch in comma separated output has no date in it at all, and the repeated column header is the only sign that a second run happened.
  - text: The quiet option removes it, like the command tags
    why: The quiet option removes the tags and leaves the title exactly where it was.
  - text: Every format prints it, since the client prints it before sending the query
    why: The comma separated reading has no date in it, because that format prints no title.
  - text: No format prints it unless an option asks for it
    why: The aligned format prints it before every run, which is what makes a watch readable.
```
```quiz
id: wa-q5
question: Three readings of a query, once with the watch command and once with a shell loop around the client. How many connections does each open?
options:
  - text: One for the whole watch and one per iteration for the loop
    correct: true
    explain: The log counted one against three, and it is why a watch can read a temporary table, a session setting or an open transaction while a loop cannot.
  - text: One per iteration either way, since each run sends a new query
    why: The watch re-sends the buffer on the connection it already has.
  - text: One each way, because the loop reuses the connection through the socket
    why: Each client in the loop is a new process making its own connection.
  - text: Three for the watch and one for the loop
    why: It is the other way round, which is the whole reason the command exists.
```
```quiz
id: wa-q6
question: An editor hands back a statement that ends in a semicolon. When does it run?
options:
  - text: The moment the editor exits
    correct: true
    explain: There is no further keystroke, which is why an editor is not a safe place to leave a half-finished delete.
  - text: At the next go command, since the client only fills the buffer
    why: The client reads the file back and then behaves as if the text had been typed, semicolon included.
  - text: Never, because text loaded from an editor is only kept in the buffer
    why: The measurement shows the result printed with no further input.
  - text: At the end of the input, like a buffer with no semicolon
    why: That is what happens to text without a semicolon. A semicolon sends it at once.
```
```quiz
id: wa-q7
question: The editor exits with a failure. What has happened to the buffer?
options:
  - text: Nothing was sent, the buffer is empty, and nothing at all was said about it
    correct: true
    explain: The status is still zero and the print command afterwards says the buffer is empty, which is the quietest way in the lesson to lose a statement.
  - text: The buffer is kept as it was, since the edit was cancelled
    why: The buffer is emptied. A failing editor is not the same thing as an editor that changed nothing.
  - text: The client reports the editor's status and exits non-zero
    why: Nothing is reported and the status is zero.
  - text: The temporary file is run anyway, because the client already wrote the buffer into it
    why: Nothing is sent at all.
```
```quiz
id: wa-q8
question: What does the function form of the editor command put in front of the editor?
options:
  - text: The body wrapped in a create or replace statement, with the language and the return type
    correct: true
    explain: Which makes saving the edit the same thing as deploying it. A line number after the name needs the environment variable that holds the editor's line number option.
  - text: Only the body of the function, so the surrounding statement has to be typed
    why: The whole create or replace statement is there, which is the point of the command.
  - text: The source file the function was created from
    why: The server keeps the definition, not the file, and the command rebuilds the statement from it.
  - text: A describing listing of the function, as the backslash df command prints
    why: That command describes. This one produces an editable definition.
```
```quiz
id: wa-q9
question: A script runs the command that prints the history. What comes out?
options:
  - text: Nothing at all, because the history belongs to readline and there is none without a terminal
    correct: true
    explain: The command with a file name writes no file either, so the only way to keep a statement from a script is the write command.
  - text: Every statement the session has sent so far
    why: The client does not keep that list. Readline does, and only when there is a terminal.
  - text: An error saying there is no history file
    why: There is no message at all, which is what makes it confusing.
  - text: The statements, but only once the history file variable has been set
    why: That variable is unset and substitutes as its own name. Setting it does not create a history where there is no terminal.
```
```task
id: wa-watch
title: One connection, three readings
folder: /home/learner/lab/wa-watch
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wa-watch
  rm -f /home/learner/lab/wa-watch/watch.txt /home/learner/lab/wa-watch/wait.txt /home/learner/lab/wa-watch/refuse.txt /home/learner/lab/wa-watch/conns.txt
goal: |
  Build a cluster on port 6063 whose socket lives in the task folder and whose log names every authorised connection with no prefix in front of it, and give it a schema called app holding a table called items with three rows and an empty table called queue.

  Then produce four files:

  1. `watch.txt` -- two runs of a watch of the row count with the date and time masked, and underneath them the same watch in the comma separated format
  2. `wait.txt` -- a watch of the empty queue with a minimum of one row, with the date and time masked, and its exit status on a line of its own
  3. `refuse.txt` -- the three things the client refuses, which are two intervals, a parameter it does not know, and an empty buffer
  4. `conns.txt` -- one line saying how many connections a watch of three runs opened and how many a shell loop of three clients opened
hints:
  - 'The watch command cannot be used in a command line SQL argument, so the statement has to arrive on standard input.'
  - 'Mask the header with a substitution that keeps the interval and replaces everything in front of it, since only the date varies.'
  - 'A command whose output goes through another program reports that program status, so the run that needs the status has to be a run of its own with the output thrown away.'
  - 'Count the authorised connections in the log before and after each of the two measurements, and let awk print the two differences.'
solution: |
  cd /home/learner/lab/wa-watch
  rm -f watch.txt wait.txt refuse.txt conns.txt p.log c0.txt c1.txt c2.txt
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6063" "unix_socket_directories = '/home/learner/lab/wa-watch'" "listen_addresses = ''" "log_connections = 'authorization'" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/wa-watch
  export PGPORT=6063
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema app"
  psql -w -X -q -c "create table app.items (id int, sku text)"
  psql -w -X -q -c "insert into app.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -q -c "create table app.queue (id serial, body text)"
  printf '%s\n' "select count(*) as items from app.items \watch i=1 c=2" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/' > watch.txt
  printf '%s\n' "select count(*) as items from app.items \watch i=1 c=2" | psql -w -X -q --csv 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/' >> watch.txt
  printf '%s\n' "select * from app.queue \watch i=1 c=3 m=1" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/' > wait.txt
  printf '%s\n' "select * from app.queue \watch i=1 c=3 m=1" | psql -w -X -q > /dev/null 2>&1
  echo "exit $?" >> wait.txt
  printf '%s\n' "select 1 \watch 1 2" | psql -w -X > refuse.txt 2>&1
  printf '%s\n' "select 1 \watch x=1" | psql -w -X >> refuse.txt 2>&1
  printf '%s\n' "\watch" | psql -w -X >> refuse.txt 2>&1
  grep -c "connection authorized" p.log > c0.txt
  printf '%s\n' "select 1 \watch i=1 c=3" | psql -w -X -q > /dev/null 2>&1
  grep -c "connection authorized" p.log > c1.txt
  for U in 1 2 3; do psql -w -X -q -c "select 1" > /dev/null; done
  grep -c "connection authorized" p.log > c2.txt
  awk 'NR == 1 {a = $1} NR == 2 {b = $1} NR == 3 {c = $1} END {print "the watch opened " (b - a) " connection and the loop opened " (c - b)}' c0.txt c1.txt c2.txt > conns.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The timestamp is a title, so one format prints it and one does not"
    run: cd /home/learner/lab/wa-watch && test -s watch.txt && cat watch.txt
    expect: |
      <the date and time> (every 1s)

       items 
      -------
           3
      (1 row)

      <the date and time> (every 1s)

       items 
      -------
           3
      (1 row)


      items
      3
      items
      3
  - name: "The watch stops when the queue is empty"
    run: cd /home/learner/lab/wa-watch && test -s wait.txt && cat wait.txt
    expect: |
      <the date and time> (every 1s)

       id | body 
      ----+------
      (0 rows)


      exit 0
  - name: "The three refusals"
    run: cd /home/learner/lab/wa-watch && test -s refuse.txt && cat refuse.txt
    expect: |
      \watch: interval value is specified more than once
      \watch: unrecognized parameter "x=1"
      \watch cannot be used with an empty query
  - name: "One connection against three"
    run: cd /home/learner/lab/wa-watch && test -s conns.txt && cat conns.txt
    expect: |
      the watch opened 1 connection and the loop opened 3
```
```task
id: wa-editor
title: What the editor hands back
folder: /home/learner/lab/wa-edit
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wa-edit
  rm -f /home/learner/lab/wa-edit/kept.txt /home/learner/lab/wa-edit/replaced.txt /home/learner/lab/wa-edit/cancelled.txt /home/learner/lab/wa-edit/fn.txt /home/learner/lab/wa-edit/edit-me.sql
  printf '%s\n' '#!/bin/sh' 'cat "$1"' > /home/learner/lab/wa-edit/show.sh
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "select 2 + 3 as sum;" > "$1"' > /home/learner/lab/wa-edit/write.sh
  printf '%s\n' "select count(*) as items from app.items;" > /home/learner/lab/wa-edit/one.sql
  chmod 755 /home/learner/lab/wa-edit/show.sh /home/learner/lab/wa-edit/write.sh
goal: |
  The task folder already holds two scripts that stand in for an editor, one that prints the file it is given and changes nothing, and one that overwrites it with a statement that adds two and three.

  Build a cluster on port 6064 whose socket lives in the task folder, and give it a schema called app holding a table called items with a price column of three rows and a function called total that sums those prices.

  Then produce four files:

  1. `kept.txt` -- what happens to a buffer handed to the editor that changes nothing, read with the tuples-only and unaligned options so the result is the bare value
  2. `replaced.txt` -- what the editor that writes a statement produces from the buffer, and then from the file called edit-me.sql with the buffer printed afterwards, read the same bare way
  3. `cancelled.txt` -- what the print command says after an editor that exits with a failure, with the status, and then what the editor command says with no buffer at all, with its status
  4. `fn.txt` -- the definition the function form of the command hands the editor, and the message the same command gives when a line number is asked for
hints:
  - 'The editor is named by an environment variable in front of the client, and the client has one of its own that beats the general one.'
  - 'A file called edit-me.sql has to exist before it can be edited, and one.sql is there to be copied.'
  - 'A program that always fails is the shortest way to make the editor exit with a failure.'
  - 'A line number goes after the function name, and the message names the variable it wanted.'
solution: |
  cd /home/learner/lab/wa-edit
  rm -f kept.txt replaced.txt cancelled.txt fn.txt edit-me.sql p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6064" "unix_socket_directories = '/home/learner/lab/wa-edit'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/wa-edit
  export PGPORT=6064
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema app"
  psql -w -X -q -c "create table app.items (id int, price numeric)"
  psql -w -X -q -c "insert into app.items values (1, 4.50), (2, 19.00), (3, 7.25)"
  psql -w -X -q -c "create function app.total() returns numeric language sql as 'select sum(price) from app.items'"
  printf '%s\n' "select 1 as a" "\e" | PSQL_EDITOR=./show.sh psql -w -X -tA > kept.txt 2>&1
  printf '%s\n' "select 1 as a" "\e" | PSQL_EDITOR=./write.sh psql -w -X -tA > replaced.txt 2>&1
  cp one.sql edit-me.sql
  printf '%s\n' "\e edit-me.sql" "\p" | PSQL_EDITOR=./write.sh psql -w -X -tA >> replaced.txt 2>&1
  printf '%s\n' "select 1 as a" "\e" "\p" | PSQL_EDITOR=/bin/false psql -w -X > cancelled.txt 2>&1
  echo "exit $?" >> cancelled.txt
  psql -w -X -c "\e" >> cancelled.txt 2>&1
  echo "exit $?" >> cancelled.txt
  printf '%s\n' "\ef app.total" | PSQL_EDITOR=./show.sh psql -w -X > fn.txt 2>&1
  printf '%s\n' "\ef app.total 2" | PSQL_EDITOR=./show.sh psql -w -X >> fn.txt 2>&1
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "An editor that changes nothing leaves the buffer alone"
    run: cd /home/learner/lab/wa-edit && test -s kept.txt && cat kept.txt
    expect: |
      select 1 as a
      1
  - name: "An editor that writes is run at once, from the buffer and from a file"
    run: cd /home/learner/lab/wa-edit && test -s replaced.txt && cat replaced.txt
    expect: |
      5
      5
      select 2 + 3 as sum;
  - name: "A failing editor is silent and no buffer is an error"
    run: cd /home/learner/lab/wa-edit && test -s cancelled.txt && cat cancelled.txt
    expect: |
      Query buffer is empty.
      exit 0
      no query buffer
      exit 1
  - name: "The function form produces a create or replace statement"
    run: cd /home/learner/lab/wa-edit && test -s fn.txt && cat fn.txt
    expect: |
      CREATE OR REPLACE FUNCTION app.total()
       RETURNS numeric
       LANGUAGE sql
      AS $function$select sum(price) from app.items$function$
      No changes
      environment variable PSQL_EDITOR_LINENUMBER_ARG must be set to specify a line number
```
```task
id: wa-clients
title: Repeating and editing in three clients
folder: /home/learner/lab/wa-cli
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wa-cli
  rm -f /home/learner/lab/wa-cli/pg.txt /home/learner/lab/wa-cli/my.txt /home/learner/lab/wa-cli/lite.txt /home/learner/lab/wa-cli/loop.txt /home/learner/lab/wa-cli/shop.db
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "select 2 + 3 as sum;" > "$1"' > /home/learner/lab/wa-cli/write.sh
  printf '%s\n' "select count(*) as items from items;" > /home/learner/lab/wa-cli/q.sql
  chmod 755 /home/learner/lab/wa-cli/write.sh
goal: |
  The task folder already holds a script that stands in for an editor and a one-line SQL file for the SQLite shell to read.

  Build a cluster on port 6065 whose socket lives in the task folder with a schema called app holding a table called items of three rows, a MySQL database called shopwa3 with the same three rows in a table called items, and a SQLite file called shop.db with them too.

  Then produce four files:

  1. `pg.txt` -- a single run of a watch of the row count with the date and time masked, and underneath it what the editor command produces
  2. `my.txt` -- what the MySQL editor command produces, and the first line of what the client says when it is given the word watch
  3. `lite.txt` -- what the SQLite shell says about a dot-command called watch, with its status, and then the count the read command produces from the SQL file
  4. `loop.txt` -- a shell loop of two readings of the row count in each of the three clients, each group under a line naming the client
hints:
  - 'The MySQL editor command reads the general environment variable, since that client has none of its own.'
  - 'The word watch is not a client command in MySQL, so it reaches the server and the message is long enough to need its first line only.'
  - 'A dot-command the SQLite shell does not know is an error of its own with a status of one.'
  - 'Label each group in the loop file with a line of its own before the loop that fills it.'
solution: |
  cd /home/learner/lab/wa-cli
  rm -f pg.txt my.txt lite.txt loop.txt shop.db p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6065" "unix_socket_directories = '/home/learner/lab/wa-cli'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/wa-cli
  export PGPORT=6065
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema app"
  psql -w -X -q -c "create table app.items (id int, sku text)"
  psql -w -X -q -c "insert into app.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  mysql -e "drop database if exists shopwa3"
  mysql -e "create database shopwa3"
  mysql shopwa3 -e "create table items (id int, sku varchar(8))"
  mysql shopwa3 -e "insert into items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  sqlite3 shop.db "create table items (id integer, sku text);" "insert into items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3');"
  printf '%s\n' "select count(*) as items from app.items \watch i=1 c=1" | psql -w -X -q 2>&1 | sed -E 's/^.*\(every ([0-9.]+)s\)$/<the date and time> (every \1s)/' > pg.txt
  printf '%s\n' "select 1 as a" "\e" | PSQL_EDITOR=./write.sh psql -w -X -q -tA >> pg.txt 2>&1
  EDITOR=./write.sh mysql -NB shopwa3 -e "\e" > my.txt 2>&1
  mysql shopwa3 -e "watch" 2>&1 | head -1 >> my.txt
  sqlite3 shop.db ".watch" > lite.txt 2>&1
  echo "exit $?" >> lite.txt
  sqlite3 shop.db ".read q.sql" >> lite.txt 2>&1
  echo "== postgres" > loop.txt
  for U in 1 2; do psql -w -X -tAc "select count(*) from app.items" >> loop.txt; done
  echo "== mysql" >> loop.txt
  for U in 1 2; do mysql -NB shopwa3 -e "select count(*) from items" >> loop.txt; done
  echo "== sqlite" >> loop.txt
  for U in 1 2; do sqlite3 shop.db "select count(*) from items;" >> loop.txt; done
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The watch and the editor in psql"
    run: cd /home/learner/lab/wa-cli && test -s pg.txt && cat pg.txt
    expect: |
      <the date and time> (every 1s)

       items 
      -------
           3
      (1 row)


      5
  - name: "MySQL has the editor and no watch"
    run: cd /home/learner/lab/wa-cli && test -s my.txt && cat my.txt
    expect: |
      5
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'watch' at line 1
  - name: "The SQLite shell has neither"
    run: cd /home/learner/lab/wa-cli && test -s lite.txt && cat lite.txt
    expect: |
      Error: unknown command or invalid arguments:  "watch". Enter ".help" for help
      exit 1
      3
  - name: "A shell loop is the answer in two of the three"
    run: cd /home/learner/lab/wa-cli && test -s loop.txt && cat loop.txt
    expect: |
      == postgres
      3
      3
      == mysql
      3
      3
      == sqlite
      3
      3
```
