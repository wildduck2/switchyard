---
id: scripting-with-psql
title: "Scripting with psql"
summary: "Run a file, decide what an error in the middle of it should do, and send the output somewhere other than the terminal."
minutes: 55
objectives:
  - "Run a file with the option and with the include commands, and say which directory each one resolves against"
  - "Choose between carrying on past an error, stopping at it, and undoing everything"
  - "Read the four exit statuses psql uses and branch on them from a shell"
  - "Send query output to a file, to a command, or to a session log"
  - "Compare the three clients, whose defaults for an error in a file are all different"
---

A psql script is a file of statements and meta-commands run without a
person at the keyboard. Everything in the two previous lessons still
applies, because a file is parsed by the same client parser that reads
the prompt. What is new is the part a person at the keyboard supplies by
being there: deciding what to do when a statement fails, and knowing
whether the thing that ran it succeeded.

That second question is the one this lesson is really about. A statement
in a file can fail and the file can carry on, which is the default and is
almost never what anybody wants, and the invocation can still report
success to the shell that started it, which is worse. There are three
answers to it in psql and their difference is exactly what a deployment
depends on, so each one is measured here against the rows in the table
afterwards and against the exit status.

The other half of the lesson is plumbing. Where a file comes from, where
its output goes, and the handful of options that decide how much of the
script's own text appears in the transcript, which matters because a
script nobody can read the output of is a script nobody will trust.

## The lab

One cluster on port 5964 with a database called shop and a schema called
app holding a table of three rows whose sku column is unique, which is
how every deliberate failure in this lesson is produced. Beside it a set
of small files, a MySQL database called shopsc with the same three rows,
and a SQLite file with them too.

## Running a file

The first file does two inserts and a count.

```console runnable
$ cat good.sql
insert into app.items values (10, 'JJ-1', 1.00);
insert into app.items values (11, 'KK-1', 2.00);
select count(*) as n from app.items;
```

The option runs it. Each statement's command tag is printed as it
finishes, and the last one's rows are printed too, which together are the
transcript of the run.

```console runnable
$ psql -X -f good.sql
INSERT 0 1
INSERT 0 1
 n 
---
 5
(1 row)
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 10"
```

The same file can be pulled in from inside a session with the include
command, which is the form to use when one script is assembled out of
several.

```console runnable
$ printf '%s\n' '\i good.sql' | psql -X -q
 n 
---
 5
(1 row)
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 10"
```

Include has a relative cousin, and the difference between them is the one
thing about this pair worth memorising. The relative form resolves
against the directory of the file that contains it.

```console runnable
$ cat sub/outer.sql
\ir inner.sql
```

```console runnable
$ psql -X -f sub/outer.sql
         said          
-----------------------
 the included file ran
(1 row)
```

The plain form resolves against the working directory of the process,
which is why the same include written the plain way cannot find a file
sitting beside it. Note the exit status, which is the first appearance of
this lesson's real subject.

```console runnable
$ printf '%s\n' '\i inner.sql' > sub/outer2.sql
```

```console runnable
$ psql -X -f sub/outer2.sql 2>&1; echo "exit $?"
psql:sub/outer2.sql:1: error: inner.sql: No such file or directory
exit 0
```

A missing file named by the option is a different thing. That one is
fatal, because nothing could be read at all.

```console runnable
$ psql -X -f nosuch.sql 2>&1; echo "exit $?"
psql: error: nosuch.sql: No such file or directory
exit 1
```

A single dash means standard input, which is how a heredoc in a shell
script becomes a psql script.

```console runnable
$ printf '%s\n' 'select 1 as from_standard_input;' | psql -X -f -
 from_standard_input 
---------------------
                   1
(1 row)
```

## How much of the script to show

A file usually has comments in it, and by default none of it is echoed.

```console runnable
$ cat commented.sql
-- how many rows are there
select count(*) as n from app.items;
```

One option echoes each statement before its result, which is the usual
choice for a deployment log because it pairs every tag with the statement
that produced it.

```console runnable
$ psql -X -e -f commented.sql
select count(*) as n from app.items;
 n 
---
 3
(1 row)
```

Its louder cousin echoes every line read, comments and all, which is the
one to use when the question is what the script actually contained.

```console runnable
$ psql -X -a -f commented.sql
-- how many rows are there
select count(*) as n from app.items;
 n 
---
 3
(1 row)
```

And the quiet option goes the other way, dropping the command tags and
leaving only what the statements returned.

```console runnable
$ psql -X -q -f commented.sql
 n 
---
 3
(1 row)
```

## An error in the middle

The second file has three inserts and the middle one collides with an
existing sku.

```console runnable
$ cat bad.sql
insert into app.items values (20, 'LL-1', 1.00);
insert into app.items values (21, 'AA-1', 2.00);
insert into app.items values (22, 'MM-1', 3.00);
```

Run it and three things happen, two of which are usually unwelcome. The
error is reported with the file name and the line number, the statements
after it still run, and the exit status is zero.

```console runnable
$ psql -X -f bad.sql 2>&1; echo "exit $?"
INSERT 0 1
psql:bad.sql:2: ERROR:  duplicate key value violates unique constraint "items_sku_key"
DETAIL:  Key (sku)=(AA-1) already exists.
INSERT 0 1
exit 0
```

The rows prove it. Two of the three inserts are in the table, so the
database is now in a state the script never described.

```console runnable
$ psql -X -tAc "select count(*) from app.items"
5
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 10"
```

An option for this case echoes the statement that failed next to the
error, which costs nothing and turns a transcript into something a person
can act on without opening the file.

```console runnable
$ psql -X -b -f bad.sql 2>&1; echo "exit $?"
INSERT 0 1
psql:bad.sql:2: ERROR:  duplicate key value violates unique constraint "items_sku_key"
DETAIL:  Key (sku)=(AA-1) already exists.
psql:bad.sql:2: STATEMENT:  insert into app.items values (21, 'AA-1', 2.00);
INSERT 0 1
exit 0
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 10"
```

## The three answers

The first answer is to stop at the first error, which is a variable
rather than an option, set here from the command line. The script stops
where it failed and the exit status is three.

```console runnable
$ psql -X -v ON_ERROR_STOP=1 -f bad.sql 2>&1; echo "exit $?"
INSERT 0 1
psql:bad.sql:2: ERROR:  duplicate key value violates unique constraint "items_sku_key"
DETAIL:  Key (sku)=(AA-1) already exists.
exit 3
```

The rows show what stopping means. Everything before the error is
committed, because each statement was its own transaction, so a script
that fails halfway leaves half its work behind.

```console runnable
$ psql -X -tAc "select count(*) from app.items"
4
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 10"
```

The same thing can be written inside the file, which is the better place
for it because then the file carries its own policy and cannot be run
without it.

```console runnable
$ cat stop.sql
\set ON_ERROR_STOP on
insert into app.items values (30, 'NN-1', 1.00);
insert into app.items values (31, 'AA-1', 2.00);
insert into app.items values (32, 'OO-1', 3.00);
```

```console runnable
$ psql -X -f stop.sql 2>&1; echo "exit $?"
INSERT 0 1
psql:stop.sql:3: ERROR:  duplicate key value violates unique constraint "items_sku_key"
DETAIL:  Key (sku)=(AA-1) already exists.
exit 3
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 30"
```

The second answer is to make the whole file one transaction, which is an
option of its own. The error aborts the transaction, every statement
after it is refused with the message about the transaction being aborted,
and the final commit becomes a rollback.

```console runnable
$ psql -X --single-transaction -f bad.sql 2>&1; echo "exit $?"
INSERT 0 1
psql:bad.sql:2: ERROR:  duplicate key value violates unique constraint "items_sku_key"
DETAIL:  Key (sku)=(AA-1) already exists.
psql:bad.sql:3: ERROR:  current transaction is aborted, commands ignored until end of transaction block
exit 0
```

Nothing was applied, which is the point of it.

```console runnable
$ psql -X -tAc "select count(*) from app.items"
3
```

The two together are the arrangement to reach for by default. The file
stops at the first error and the transaction takes nothing with it, so
the database is exactly as it was and the exit status says what happened.

```console runnable
$ psql -X --single-transaction -v ON_ERROR_STOP=1 -f bad.sql 2>&1; echo "exit $?"
INSERT 0 1
psql:bad.sql:2: ERROR:  duplicate key value violates unique constraint "items_sku_key"
DETAIL:  Key (sku)=(AA-1) already exists.
exit 3
```

```console runnable
$ psql -X -tAc "select count(*) from app.items"
3
```

## What the shell sees

Four exit statuses cover everything. Zero is success.

```console runnable
$ psql -X -f good.sql > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 10"
```

Two is a connection that could not be made or was lost.

```console runnable
$ psql -X -h 127.0.0.1 -p 1 -f good.sql > /dev/null 2>&1; echo "exit $?"
exit 2
```

One is a fatal error before any statement ran, such as an option the
client does not recognise or a file it cannot open.

```console runnable
$ psql -X --nosuchoption -f good.sql > /dev/null 2>&1; echo "exit $?"
exit 1
```

Three is the one worth building on, because it means the script itself
failed and the stopping variable was set. A deployment script that checks
for three knows the difference between a database that refused the change
and a database it never reached.

## Undoing only the statement that failed

There is a fourth behaviour that sits between carrying on and stopping,
and it only applies inside a transaction. Without it, an error in a
transaction poisons everything after it.

```console runnable
$ printf '%s\n' 'begin;' 'select 1 as a;' 'select * from app.nosuch;' 'select 2 as b;' 'commit;' | psql -X 2>&1
BEGIN
 a 
---
 1
(1 row)

ERROR:  relation "app.nosuch" does not exist
LINE 1: select * from app.nosuch;
                      ^
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

With it on, the client sets a savepoint before each statement and rolls
back to it when one fails, so the failing statement is undone and the
rest of the transaction continues.

```console runnable
$ printf '%s\n' '\set ON_ERROR_ROLLBACK on' 'begin;' 'select 1 as a;' 'select * from app.nosuch;' 'select 2 as b;' 'commit;' | psql -X 2>&1
BEGIN
 a 
---
 1
(1 row)

ERROR:  relation "app.nosuch" does not exist
LINE 1: select * from app.nosuch;
                      ^
 b 
---
 2
(1 row)

COMMIT
```

On a block of inserts that is the behaviour people usually mean when they
say they want the script to carry on. One row was refused and the other
two were committed as one transaction.

```console runnable
$ printf '%s\n' '\set ON_ERROR_ROLLBACK on' 'begin;' "insert into app.items values (40, 'PP-1', 1.00);" "insert into app.items values (41, 'AA-1', 2.00);" "insert into app.items values (42, 'QQ-1', 3.00);" 'commit;' | psql -X -q 2>&1
ERROR:  duplicate key value violates unique constraint "items_sku_key"
DETAIL:  Key (sku)=(AA-1) already exists.
```

```console runnable
$ psql -X -tAc "select count(*) from app.items"
5
```

```console runnable
$ psql -X -q -c "delete from app.items where id >= 40"
```

It is not free, because a savepoint per statement costs a transaction
identifier per statement, which the module on [[mvcc-and-vacuum]] is the
long version of. The interactive value exists for exactly this reason, so
that a person at the prompt gets the protection and a script does not.

## Deciding things inside the script

The conditional commands take the value the test form from the previous
lesson produces, and the capture word gives the script a number from the
database to print or to branch on.

```console runnable
$ cat cond.sql
select count(*) as n from app.items \gset
\if :{?limit}
\echo a limit was handed in
\elif :{?other}
\echo something else was
\else
\echo nothing was handed in
\endif
\echo the table holds :n rows
```

With nothing handed in, the middle branch is skipped and the count comes
out of the capture.

```console runnable
$ psql -X -f cond.sql
nothing was handed in
the table holds 3 rows
```

With a variable handed in on the command line, the first branch runs
instead. This is the whole mechanism by which one file serves two
purposes.

```console runnable
$ psql -X -v limit=10 -f cond.sql
a limit was handed in
the table holds 3 rows
```

A conditional needs something it can read as a boolean, and says so when
it does not get one. The exit status is zero, which is the argument for
setting the stopping variable at the top of any file with a conditional
in it.

```console runnable
$ printf '%s\n' '\if nonsense' '\echo yes' '\endif' | psql -X 2>&1; echo "exit $?"
unrecognized value "nonsense" for "\if expression": Boolean expected
exit 0
```

The quit command stops the file where it stands, which is how a script
ends early without an error.

```console runnable
$ cat quit.sql
select 'before' as where_we_are;
\q
select 'after' as where_we_are;
```

```console runnable
$ psql -X -f quit.sql 2>&1; echo "exit $?"
 where_we_are 
--------------
 before
(1 row)

exit 0
```

A script can also ask for something, and the prompt command reads a line
from standard input, which in a pipeline is the next line of whatever is
feeding it.

```console runnable
$ cat ask.sql
\prompt 'sku to look for: ' want
select id, price from app.items where sku = :'want';
```

```console runnable
$ printf '%s\n' 'AA-1' | psql -X -f ask.sql
sku to look for:  id | price 
----+-------
  1 |  4.50
(1 row)
```

## Where the output goes

The option that names an output file sends every query result there and
leaves the errors on standard error, which is the division a script
wants.

```console runnable
$ psql -X -o out.txt -f commented.sql; cat out.txt
 n 
---
 3
(1 row)
```

Inside a session the same thing is a command, and it is a switch rather
than a setting, so turning it off sends the next result back to the
terminal.

```console runnable
$ printf '%s\n' '\o rows.txt' 'select sku from app.items order by id;' '\o' 'select 1 as back_on_the_terminal;' | psql -X -q
 back_on_the_terminal 
----------------------
                    1
(1 row)
```

```console runnable
$ cat rows.txt
 sku  
------
 AA-1
 BB-2
 CC-3
(3 rows)
```

One statement at a time can be sent somewhere by ending it with the go
command and a file name instead of a semicolon, which is the form to use
when one query out of twenty is the one being captured.

```console runnable
$ printf '%s\n' 'select sku from app.items order by id \g g.txt' | psql -X -q
```

```console runnable
$ cat g.txt
 sku  
------
 AA-1
 BB-2
 CC-3
(3 rows)
```

The same command with a vertical bar sends that result to a command
instead, which is how a count gets taken without a second query.

```console runnable
$ printf '%s\n' 'select sku from app.items order by id \g | wc -l' | psql -X -q
7
```

And the log option records both sides of the session, each statement
wrapped in a marker and followed by its result, which is a different
thing from the output file because it holds the questions as well as the
answers.

```console runnable
$ psql -X -L session.log -f commented.sql > /dev/null
```

```console runnable
$ cat session.log
/******** QUERY *********/
select count(*) as n from app.items;
/************************/

 n 
---
 3
(1 row)
```

## The same job in MySQL

MySQL runs a file by having the shell feed it, and its default is the
opposite of the psql one. The first error stops the client and the exit
status is one, with no option needed.

```console runnable
$ cat mbad.sql
insert into items values (20, 'LL-1', 1.00);
insert into items values (21, 'AA-1', 2.00);
insert into items values (22, 'MM-1', 3.00);
```

```console runnable
$ mysql shopsc < mbad.sql 2>&1; echo "exit $?"
ERROR 1062 (23000) at line 2: Duplicate entry 'AA-1' for key 'items.sku'
exit 1
```

The rows show what stopped means, which is the same as the psql stopping
behaviour. Everything before the error is committed and nothing after it
ran.

```console runnable
$ mysql shopsc -NB -e "select count(*) from items"
4
```

```console runnable
$ mysql shopsc -e "delete from items where id >= 20"
```

The option that turns that off is the one to be careful with. It carries
on past the error, which is what it says, and it also reports success,
which it does not say. A shell that checks the exit status learns nothing
about the row that was refused.

```console runnable
$ mysql shopsc --force < mbad.sql 2>&1; echo "exit $?"
ERROR 1062 (23000) at line 2: Duplicate entry 'AA-1' for key 'items.sku'
exit 0
```

```console runnable
$ mysql shopsc -NB -e "select count(*) from items"
5
```

```console runnable
$ mysql shopsc -e "delete from items where id >= 20"
```

The client also has a command of its own for reading a file, and the only
visible difference is that the error names the file as well as the line.

```console runnable
$ mysql shopsc -e "source mbad.sql" 2>&1; echo "exit $?"
ERROR 1062 (23000) at line 2 in file: 'mbad.sql': Duplicate entry 'AA-1' for key 'items.sku'
exit 1
```

```console runnable
$ mysql shopsc -NB -e "select count(*) from items"
4
```

```console runnable
$ mysql shopsc -e "delete from items where id >= 20"
```

A file that cannot be opened is reported by the same mechanism, with a
numbered error rather than a sentence.

```console runnable
$ mysql shopsc -e "source nosuch.sql" 2>&1; echo "exit $?"
ERROR at line 1: Failed to open file 'nosuch.sql', error: 2
exit 1
```

The verbose option prints each statement between rules, which is the
MySQL equivalent of echoing a script.

```console runnable
$ mysql shopsc -v < mgood.sql
--------------
select count(*) as n from items
--------------

n
3
```

For a whole file in one transaction there is no option at all, which is
the real difference between the two clients. The transaction has to be in
the file, and then the default stopping behaviour does the rest, because
the client exits before the commit and the connection closing rolls the
transaction back.

```console runnable
$ printf '%s\n' "start transaction;" "insert into items values (20, 'LL-1', 1.00);" "insert into items values (21, 'AA-1', 2.00);" "commit;" > mtx.sql
```

```console runnable
$ mysql shopsc < mtx.sql 2>&1; echo "exit $?"
ERROR 1062 (23000) at line 3: Duplicate entry 'AA-1' for key 'items.sku'
exit 1
```

```console runnable
$ mysql shopsc -NB -e "select count(*) from items"
3
```

The two put together are the trap. With the carry-on option the file
reaches its commit, so the transaction commits with one of its statements
missing, and the exit status is zero. There is no arrangement in MySQL
that both continues past errors and refuses to commit, which is the
argument for never using that option on anything that writes.

```console runnable
$ mysql shopsc --force < mtx.sql 2>&1; echo "exit $?"
ERROR 1062 (23000) at line 3: Duplicate entry 'AA-1' for key 'items.sku'
exit 0
```

```console runnable
$ mysql shopsc -NB -e "select count(*) from items"
4
```

```console runnable
$ mysql shopsc -e "delete from items where id >= 20"
```

## And in SQLite

The SQLite shell reads a file with a dot-command, and its default is the
third of the three possible defaults. It carries on past the error, like
psql, and it reports failure, like MySQL.

```console runnable
$ cat sbad.sql
insert into items values (20, 'LL-1', 1.0);
insert into items values (21, 'AA-1', 2.0);
insert into items values (22, 'MM-1', 3.0);
```

```console runnable
$ sqlite3 shop.db ".read sbad.sql" 2>&1; echo "exit $?"
Runtime error near line 2: UNIQUE constraint failed: items.sku (19)
exit 1
```

Two of the three rows arrived, which is the carrying-on half.

```console runnable
$ sqlite3 shop.db "select count(*) as n from items"
5
```

```console runnable
$ sqlite3 shop.db "delete from items where id >= 20"
```

The setting that stops it is a dot-command, and with it on the file stops
at the error.

```console runnable
$ sqlite3 shop.db ".bail on" ".read sbad.sql" 2>&1; echo "exit $?"
Runtime error near line 2: UNIQUE constraint failed: items.sku (19)
exit 1
```

Only the row before the error arrived, which is the difference between
the two runs. The exit status was one both times, so the status alone
cannot tell them apart and the rows are the only evidence.

```console runnable
$ sqlite3 shop.db "select count(*) as n from items"
4
```

```console runnable
$ sqlite3 shop.db "delete from items where id >= 20"
```

The same setting exists as a command line option, for the usual reason
that a file being read may not be yours to edit.

```console runnable
$ sqlite3 -bail shop.db ".read sbad.sql" 2>&1; echo "exit $?"
Runtime error near line 2: UNIQUE constraint failed: items.sku (19)
exit 1
```

```console runnable
$ sqlite3 shop.db "select count(*) as n from items"
4
```

```console runnable
$ sqlite3 shop.db "delete from items where id >= 20"
```

A missing file is an error with a non-zero status here, which is stricter
than the psql include and about the same as the MySQL one.

```console runnable
$ sqlite3 shop.db ".read nosuch.sql" 2>&1; echo "exit $?"
Error: cannot open "nosuch.sql"
exit 1
```

Output redirection is two dot-commands, one for the next statement and
one until further notice. The first one is per statement when the
statements come from a file, which is the arrangement that matches the
psql go command.

```console runnable
$ printf '%s\n' '.once once.txt' 'select sku from items order by id;' "select 'this one is not redirected' as said;" > once.sql
```

```console runnable
$ sqlite3 shop.db ".read once.sql"
this one is not redirected
```

```console runnable
$ cat once.txt
AA-1
BB-2
CC-3
```

Given as command line arguments it behaves differently, because the
arguments are not separate statements to the shell's own loop, so the
redirect holds for the rest of them. That is worth one measurement
because it is the kind of difference that turns up as an empty terminal
and a surprisingly long file.

```console runnable
$ sqlite3 shop.db ".once f1.txt" "select 1 as a" "select 2 as b"
```

```console runnable
$ cat f1.txt
1
2
```

The other form holds until it is turned off, which is the same shape as
the psql output command.

```console runnable
$ sqlite3 shop.db ".output out2.txt" "select sku from items order by id" ".output" "select 'back on the terminal' as said"
back on the terminal
```

```console runnable
$ cat out2.txt
AA-1
BB-2
CC-3
```

## What to remember

A psql script is parsed by the same client parser as the prompt, so
variables, interpolation and meta-commands all work the same way in a
file.

The relative include resolves against the directory of the file that
contains it and the plain one against the working directory of the
process.

A missing file named by the option is fatal, while a missing file named
by an include is an ordinary error the script carries on past.

By default an error in a file is reported, the rest of the file still
runs, and the exit status is zero.

The stopping variable makes the script stop where it failed and exit with
status three, leaving everything before the error committed.

The single-transaction option makes the whole file one transaction, so
the error aborts it and the commit becomes a rollback.

The two together are the default worth adopting, because the database is
left as it was and the status says what happened.

Zero, one, two and three mean success, a fatal error before any
statement, a connection problem and a script error, which is enough for a
shell to branch on.

The error-rollback variable puts a savepoint before each statement in a
transaction, so only the failing statement is undone, at the cost of a
transaction identifier per statement.

The echo options decide how much of the script appears in its transcript,
and the one that echoes a failed statement next to its error is nearly
free.

Query output goes to a file with an option or a command, one statement at
a time with the go command, and to another program through a vertical
bar.

MySQL stops at the first error by default, and the option that carries on
also reports success, so a shell checking the status learns nothing.

MySQL has no single-transaction option, so the transaction goes in the
file and the default stopping behaviour leaves it uncommitted.

The SQLite shell carries on past an error and still exits non-zero, so
only the rows distinguish a run that stopped from one that did not.

```quiz
id: sc-q1
question: A file of three statements is given to psql with the file option, and the second statement fails. Nothing else is set. What happens?
options:
  - text: The error is printed, the third statement still runs, and psql exits with status 0
    correct: true
    explain: Carrying on is the default. The first and third statements are applied, each in its own transaction, and the exit status says nothing about the error, which is why a script that cares has to set something.
  - text: psql stops at the failing statement and exits with status 3
    why: That is what the stop-on-error variable does, and it has to be asked for.
  - text: Everything the file did is rolled back and psql exits with status 0
    why: That is what the single-transaction option does, and it also has to be asked for.
  - text: The error is printed, the third statement still runs, and psql exits with status 1
    why: Status 1 is a fatal client error such as an unrecognised option, not a statement the server rejected.
```

```quiz
id: sc-q2
question: The same file is run with the stop-on-error variable set to 1 on the command line. What is true when psql returns?
options:
  - text: The first statement is committed, the third never ran, and the exit status is 3
    correct: true
    explain: Stopping is not undoing. Each statement before the error was its own transaction and committed as it went, so the file has been applied halfway and the status tells the shell that something went wrong.
  - text: Nothing was applied and the exit status is 3
    why: Nothing being applied needs the single-transaction option as well, since without it each statement commits by itself.
  - text: The first statement is committed, the third never ran, and the exit status is 1
    why: A script error under this variable is status 3, which exists so a shell can tell it from a connection failure.
  - text: The first and third statements are committed and the exit status is 3
    why: The whole point of the variable is that the rest of the file is not read.
```

```quiz
id: sc-q3
question: The same file is run with the single-transaction option and nothing else. What is the exit status and what has been applied?
options:
  - text: Status 0, and nothing was applied
    correct: true
    explain: The failure aborts the one transaction, so every later statement is refused with a message about the transaction being aborted and the final commit becomes a rollback. The file left the database exactly as it found it, and the status still does not say so.
  - text: Status 3, and nothing was applied
    why: Status 3 comes from the stop-on-error variable, which this run does not set.
  - text: Status 0, and the first and third statements were applied
    why: Inside one transaction a failed statement poisons the rest, so the third was never carried out.
  - text: Status 2, and nothing was applied
    why: Status 2 is a connection that could not be made.
```

```quiz
id: sc-q4
question: A file in a subdirectory includes another file that sits beside it. Which include command finds it, and against what?
options:
  - text: The relative form, because it resolves against the directory of the file doing the including
    correct: true
    explain: The plain include command resolves against the process working directory, so running the outer file from the directory above makes it look for the inner file there and fail. The relative form is the one to use in a script that may be run from anywhere.
  - text: The plain form, because it resolves against the directory of the file doing the including
    why: That is what the relative form does. The plain form uses the process working directory.
  - text: Either form, because psql searches the directory of the including file first
    why: There is no search. The two commands resolve against two different directories and that is their only difference.
  - text: The plain form, because psql changes its working directory to the file being read
    why: psql never changes its working directory by itself. The change-directory command exists for that and has to be asked for.
```

```quiz
id: sc-q5
question: A shell script runs psql and gets exit status 2. What does that mean?
options:
  - text: The connection could not be made
    correct: true
    explain: Status 2 is reserved for a session that could not be established or was lost, which is the one failure where retrying later makes sense. It is worth branching on separately for exactly that reason.
  - text: A statement in the script was rejected by the server
    why: That is status 3, and only when the stop-on-error variable is set.
  - text: psql was given an option it does not recognise
    why: That is status 1, a fatal error in the client itself.
  - text: The script ran but matched no rows
    why: Matching no rows is not an error at all and exits 0.
```

```quiz
id: sc-q6
question: What does the error-rollback variable do when it is on and a statement inside a transaction fails?
options:
  - text: It puts a savepoint before each statement, so only the failing statement is undone and the rest of the transaction carries on
    correct: true
    explain: With it on the commit at the end prints COMMIT rather than ROLLBACK and the statements that worked are applied. The cost is a savepoint and a transaction identifier per statement, which is why it is off by default.
  - text: It turns each statement into its own transaction, so a failure cannot reach the others
    why: That is what autocommit does outside a transaction block. Inside one the block is still one transaction, with savepoints in it.
  - text: It rolls the whole transaction back as soon as a statement fails
    why: That is what happens without it, and the commit then prints ROLLBACK.
  - text: It retries the failing statement once before giving up
    why: Nothing in psql retries a statement. The variable only arranges for the failure to be undone.
```

```quiz
id: sc-q7
question: A script sends the result of one query to a file and wants every later result on the terminal as usual. Which command does that?
options:
  - text: The go command with a file name after it, which applies to that one statement
    correct: true
    explain: The go command runs the query buffer and sends that one result where it is told, then the output goes back to where it was. The output command is the other shape and holds until it is given no argument.
  - text: The output command with a file name, which applies to that one statement
    why: The output command holds until a bare one turns it off, so everything after it goes to the file too.
  - text: The output option on the command line, which applies to that one statement
    why: That option is for the whole invocation, so it cannot apply to one statement among several.
  - text: The log option on the command line, which applies to that one statement
    why: That option writes a transcript of queries and results for the whole session and does not redirect anything.
```

```quiz
id: sc-q8
question: The same file with a failing statement in the middle is fed to the MySQL client on standard input. What is the default, and what does the option that changes it do to the exit status?
options:
  - text: It stops at the first error and exits 1, and the option that carries on exits 0 even though a statement failed
    correct: true
    explain: The defaults of the two clients are opposites, and the second half is the part that costs people an afternoon, because a shell checking the status of a run that carried on learns nothing about the statement that failed.
  - text: It carries on past the error and exits 0, and the option makes it stop and exit 1
    why: That is psql's default, not MySQL's. The MySQL client stops unless it is told otherwise.
  - text: It stops at the first error and exits 1, and the option that carries on also exits 1
    why: The carrying-on option reports success, which is exactly why it cannot be used with a status check.
  - text: It rolls the file back and exits 1
    why: There is no client-side single-transaction option in MySQL, so nothing is rolled back unless the file itself opened a transaction.
```

```quiz
id: sc-q9
question: A file with a failing statement in the middle is read by the SQLite shell with the read command, once as it comes and once with the bail setting on. How do the two runs differ?
options:
  - text: The first runs the rest of the file and the second stops, and both exit 1
    correct: true
    explain: The shell reports the error in its exit status either way, so the status cannot tell a run that stopped from one that carried on. Only the rows in the database say which happened.
  - text: The first runs the rest of the file and exits 0, the second stops and exits 1
    why: The read command exits 1 on an error even when it carried on past it, which is the surprising half.
  - text: Both run the rest of the file, and the bail setting only affects the command line
    why: The bail setting stops the file being read, and the command line option does the same thing.
  - text: The first stops and the second runs the rest of the file
    why: It is the other way round. Carrying on is the default and the bail setting is what stops it.
```

```task
id: sc-answers
title: The three answers, measured
folder: /home/learner/lab/sc-answers
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sc-answers
  rm -f /home/learner/lab/sc-answers/plain.txt /home/learner/lab/sc-answers/stop.txt /home/learner/lab/sc-answers/one.txt /home/learner/lab/sc-answers/both.txt
goal: |
  Build a cluster on port 6051 whose socket lives in the task folder. Create a schema called s holding a table called items with an integer primary key and a not-null text column called sku with a unique constraint, and put three rows in it with the skus AA-1, BB-2 and CC-3.

  Write a file called load.sql holding three inserts, the second of which repeats the sku AA-1. Then run that file four ways, putting the table back to its three rows before each run, and produce four files of two lines each, the exit status of the run and the row count afterwards:

  1. `plain.txt` -- the file run with nothing set
  2. `stop.txt` -- the file run with the stop-on-error variable set on the command line
  3. `one.txt` -- the file run with the single-transaction option
  4. `both.txt` -- the file run with both
hints:
  - 'The exit status has to be read immediately after the run, so send the output of psql to the bin and echo the status on the same line.'
  - 'Putting the table back is a truncate and an insert, which can be two statement options of one psql invocation.'
  - 'The stop-on-error variable is given to psql with the variable option as a name and a value joined by an equals sign.'
  - 'A row count on its own line is unaligned output with no header.'
solution: |
  cd /home/learner/lab/sc-answers
  rm -f plain.txt stop.txt one.txt both.txt load.sql p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6051" "unix_socket_directories = '/home/learner/lab/sc-answers'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/sc-answers
  export PGPORT=6051
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null unique)"
  printf '%s\n' "insert into s.items values (20, 'LL-1');" "insert into s.items values (21, 'AA-1');" "insert into s.items values (22, 'MM-1');" > load.sql
  psql -w -X -q -c "truncate s.items" -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -q -f load.sql > /dev/null 2>&1; echo "$?" > plain.txt
  psql -w -X -q -tAc "select count(*) from s.items" >> plain.txt
  psql -w -X -q -c "truncate s.items" -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -q -v ON_ERROR_STOP=1 -f load.sql > /dev/null 2>&1; echo "$?" > stop.txt
  psql -w -X -q -tAc "select count(*) from s.items" >> stop.txt
  psql -w -X -q -c "truncate s.items" -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -q --single-transaction -f load.sql > /dev/null 2>&1; echo "$?" > one.txt
  psql -w -X -q -tAc "select count(*) from s.items" >> one.txt
  psql -w -X -q -c "truncate s.items" -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -q --single-transaction -v ON_ERROR_STOP=1 -f load.sql > /dev/null 2>&1; echo "$?" > both.txt
  psql -w -X -q -tAc "select count(*) from s.items" >> both.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The default run carried on and said nothing"
    run: cd /home/learner/lab/sc-answers && test -s plain.txt && cat plain.txt
    expect: |
      0
      5
  - name: "The stop-on-error run stopped halfway and said so"
    run: cd /home/learner/lab/sc-answers && test -s stop.txt && cat stop.txt
    expect: |
      3
      4
  - name: "The single-transaction run applied nothing and still exited 0"
    run: cd /home/learner/lab/sc-answers && test -s one.txt && cat one.txt
    expect: |
      0
      3
  - name: "Both together applied nothing and said so"
    run: cd /home/learner/lab/sc-answers && test -s both.txt && cat both.txt
    expect: |
      3
      3
```

```task
id: sc-status
title: What the shell learns
folder: /home/learner/lab/sc-status
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sc-status
  rm -f /home/learner/lab/sc-status/codes.txt /home/learner/lab/sc-status/off.txt /home/learner/lab/sc-status/on.txt /home/learner/lab/sc-status/rows.txt
goal: |
  Build a cluster on port 6052 whose socket lives in the task folder, with the same schema s and table items as before and the same three rows. Write a file called good.sql holding one select of the row count, and a file called tx.sql that opens a transaction, inserts three rows of which the second repeats the sku AA-1, and commits.

  Then produce four files:

  1. `codes.txt` -- four exit statuses one per line, from a successful run of good.sql, a run that tries to connect to port 1 on the loopback address, a run given an option the client does not recognise, and a run of tx.sql with the stop-on-error variable set
  2. `off.txt` -- the last line psql printed on standard output when tx.sql was run as it comes
  3. `on.txt` -- the same line when it was run with the error-rollback variable on
  4. `rows.txt` -- the row count after that second run

  Put the table back to its three rows before each run of tx.sql.
hints:
  - 'The unrecognised option run needs no server at all, since the client refuses before it connects.'
  - 'The last line on standard output is the tag the commit printed, so standard error has to go to the bin before the tail.'
  - 'The quiet option would hide the command tags, so the two runs of tx.sql are made without it.'
  - 'The error-rollback variable takes the value on and is given with the same variable option as the stop-on-error one.'
solution: |
  cd /home/learner/lab/sc-status
  rm -f codes.txt off.txt on.txt rows.txt good.sql tx.sql p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6052" "unix_socket_directories = '/home/learner/lab/sc-status'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/sc-status
  export PGPORT=6052
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null unique)"
  printf '%s\n' "select count(*) as n from s.items;" > good.sql
  printf '%s\n' "begin;" "insert into s.items values (20, 'LL-1');" "insert into s.items values (21, 'AA-1');" "insert into s.items values (22, 'MM-1');" "commit;" > tx.sql
  psql -w -X -q -c "truncate s.items" -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -q -f good.sql > /dev/null 2>&1; echo "$?" > codes.txt
  psql -w -X -q -h 127.0.0.1 -p 1 -c "select 1" > /dev/null 2>&1; echo "$?" >> codes.txt
  psql -w -X --nosuchoption > /dev/null 2>&1; echo "$?" >> codes.txt
  psql -w -X -q -v ON_ERROR_STOP=1 -f tx.sql > /dev/null 2>&1; echo "$?" >> codes.txt
  psql -w -X -q -c "truncate s.items" -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -f tx.sql 2>/dev/null | tail -1 > off.txt
  psql -w -X -q -c "truncate s.items" -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  psql -w -X -v ON_ERROR_ROLLBACK=on -f tx.sql 2>/dev/null | tail -1 > on.txt
  psql -w -X -q -tAc "select count(*) from s.items" > rows.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The four exit statuses"
    run: cd /home/learner/lab/sc-status && test -s codes.txt && cat codes.txt
    expect: |
      0
      2
      1
      3
  - name: "Without the variable the commit became a rollback"
    run: cd /home/learner/lab/sc-status && test -s off.txt && cat off.txt
    expect: |
      ROLLBACK
  - name: "With it on the transaction committed"
    run: cd /home/learner/lab/sc-status && test -s on.txt && cat on.txt
    expect: |
      COMMIT
  - name: "Two of the three statements were applied"
    run: cd /home/learner/lab/sc-status && test -s rows.txt && cat rows.txt
    expect: |
      5
```

```task
id: sc-clients
title: The same error in three clients
folder: /home/learner/lab/sc-clients
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sc-clients
  rm -f /home/learner/lab/sc-clients/pg.txt /home/learner/lab/sc-clients/my.txt /home/learner/lab/sc-clients/myf.txt /home/learner/lab/sc-clients/lite.txt
goal: |
  Build a cluster on port 6053 whose socket lives in the task folder, a MySQL database called scdb, and a SQLite file called shop.db, each holding a table called items with a unique sku and the three rows AA-1, BB-2 and CC-3. Write the same three inserts for each of them, the second repeating the sku AA-1.

  Then produce four files of two lines each, the exit status of the run and the row count afterwards:

  1. `pg.txt` -- psql reading its file with the file option
  2. `my.txt` -- the MySQL client reading its file on standard input with nothing set
  3. `myf.txt` -- the same run with the option that makes it carry on, from the same three rows
  4. `lite.txt` -- the SQLite shell reading its file with the read command
hints:
  - 'The MySQL table has to be put back to its three rows between the two MySQL runs.'
  - 'A MySQL row count with no header and no table borders is two short options to the client.'
  - 'The read command is given to the SQLite shell as its one statement argument, in quotes so the shell of the terminal leaves the dot alone.'
  - 'Each exit status is echoed immediately after its run, with the output of the run sent to the bin.'
solution: |
  cd /home/learner/lab/sc-clients
  rm -f pg.txt my.txt myf.txt lite.txt load.sql mload.sql sload.sql shop.db p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6053" "unix_socket_directories = '/home/learner/lab/sc-clients'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/sc-clients
  export PGPORT=6053
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null unique)"
  psql -w -X -q -c "insert into s.items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  printf '%s\n' "insert into s.items values (20, 'LL-1');" "insert into s.items values (21, 'AA-1');" "insert into s.items values (22, 'MM-1');" > load.sql
  psql -w -X -q -f load.sql > /dev/null 2>&1; echo "$?" > pg.txt
  psql -w -X -q -tAc "select count(*) from s.items" >> pg.txt
  printf '%s\n' "insert into items values (20, 'LL-1');" "insert into items values (21, 'AA-1');" "insert into items values (22, 'MM-1');" > mload.sql
  mysql -e "drop database if exists scdb; create database scdb"
  mysql scdb -e "create table items (id int primary key, sku varchar(20) not null unique)"
  mysql scdb -e "insert into items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  mysql scdb < mload.sql > /dev/null 2>&1; echo "$?" > my.txt
  mysql -NB scdb -e "select count(*) from items" >> my.txt
  mysql scdb -e "truncate items"
  mysql scdb -e "insert into items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3')"
  mysql --force scdb < mload.sql > /dev/null 2>&1; echo "$?" > myf.txt
  mysql -NB scdb -e "select count(*) from items" >> myf.txt
  sqlite3 shop.db "create table items (id integer primary key, sku text not null unique);" "insert into items values (1, 'AA-1'), (2, 'BB-2'), (3, 'CC-3');" > /dev/null
  printf '%s\n' "insert into items values (20, 'LL-1');" "insert into items values (21, 'AA-1');" "insert into items values (22, 'MM-1');" > sload.sql
  sqlite3 shop.db ".read sload.sql" > /dev/null 2>&1; echo "$?" > lite.txt
  sqlite3 shop.db "select count(*) from items;" >> lite.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "psql carried on and exited 0"
    run: cd /home/learner/lab/sc-clients && test -s pg.txt && cat pg.txt
    expect: |
      0
      5
  - name: "The MySQL client stopped and exited 1"
    run: cd /home/learner/lab/sc-clients && test -s my.txt && cat my.txt
    expect: |
      1
      4
  - name: "Carrying on in MySQL reports success"
    run: cd /home/learner/lab/sc-clients && test -s myf.txt && cat myf.txt
    expect: |
      0
      5
  - name: "The SQLite shell carried on and still exited 1"
    run: cd /home/learner/lab/sc-clients && test -s lite.txt && cat lite.txt
    expect: |
      1
      5
```
