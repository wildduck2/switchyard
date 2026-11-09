---
id: the-psqlrc-file
title: "The psqlrc file"
summary: "A startup file for a person, the option that skips it, and the four things a shared one must never do."
minutes: 35
objectives:
  - "Find the two startup files the client reads, and say which one wins when more than one exists"
  - "Set the prompt, the timing and the null display in a startup file, and silence what the file itself prints"
  - "Say what a shared startup file must never do, measured against a script that redirects its output"
  - "Skip the file from the command line, and put a risky setting behind a variable"
---

Every reading in this module was taken with an option that skips the startup file, and this lesson is why. psql reads a file of meta-commands before it does anything else, so a setting put there applies to every session, which is exactly what a person at a prompt wants and exactly what a script does not.

The file is ordinary. It holds the commands of the previous eight lessons, nothing more, and the only new things in this one are which file is read, which option skips it, and what happens to a script that did not skip it.

## The lab

One cluster on port 5968 with a database called shop and a schema called app holding three rows, one of which has a null in its third column, and a second schema holding a table of the same name with a different row in it. The database has a search path set on it so an unqualified name resolves in the first schema.

```console runnable
$ psql -w -X -c "select * from app.items order by id"
 id | sku  | note  
----+------+-------
  1 | AA-1 | one
  2 | BB-2 | 
  3 | CC-3 | three
(3 rows)
```

```console runnable
$ psql -w -X -tAc "show search_path"
app
```

## A file of your own

The user's file is a dot-file in the home directory. Writing one is writing the commands you would otherwise type.

```console runnable
$ printf '%s\n' "\echo the startup file ran" "\timing on" "\pset null '(null)'" > /home/learner/.psqlrc; cat /home/learner/.psqlrc
\echo the startup file ran
\timing on
\pset null '(null)'
```

Without the option that skips it, those three commands run before the statement does, and all three are visible in what comes out.

```console runnable
$ psql -w -c "select note from app.items order by id" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/'
the startup file ran
Timing is on.
Null display is "(null)".
  note  
--------
 one
 (null)
 three
(3 rows)

Time: <the time> ms
```

With the option they do not run at all, which is why the null in the second row has been printing as nothing throughout this module.

```console runnable
$ psql -w -X -c "select note from app.items order by id"
 note  
-------
 one
 
 three
(3 rows)
```

The option has a long spelling that says what it means.

```console runnable
$ psql -w --no-psqlrc -tAc "select 1 as plain"
1
```

The first thing to put in a file is the pair that silences it. Two of those three lines printed a confirmation, and a confirmation is output, which is the whole problem later in the lesson. Setting the quiet variable at the top and unsetting it at the bottom keeps the settings and loses the noise.

```console runnable
$ printf '%s\n' "\set QUIET on" "\timing on" "\pset null '(null)'" "\unset QUIET" > /home/learner/.psqlrc; cat /home/learner/.psqlrc
\set QUIET on
\timing on
\pset null '(null)'
\unset QUIET
```

```console runnable
$ psql -w -c "select note from app.items order by id" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/'
  note  
--------
 one
 (null)
 three
(3 rows)

Time: <the time> ms
```

## Which file, and how many

There are two files, not one. The system-wide file lives in the installation's configuration directory, which the configuration program will say, and the module on [[configuration]] is about the other files that live there.

```console runnable
$ pg_config --sysconfdir
/etc/postgresql-common
```

Neither exists in a fresh installation, which is worth checking before blaming a file for something.

```console runnable
$ ls -la /etc/postgresql-common/psqlrc /home/learner/.psqlrc 2>&1
ls: cannot access '/etc/postgresql-common/psqlrc': No such file or directory
ls: cannot access '/home/learner/.psqlrc': No such file or directory
```

Both names can carry a version, and the version that counts is the major one. A file named after the full version is not read at all.

```console runnable
$ rm -f /home/learner/.psqlrc; printf '%s\n' "\echo the minor file" > /home/learner/.psqlrc-18.6; psql -w -tAc "select 1 as one"
1
```

```console runnable
$ printf '%s\n' "\echo the major file" > /home/learner/.psqlrc-18; psql -w -tAc "select 1 as one"
the major file
1
```

A version-specific file replaces the plain one rather than being read after it, so a file named after the major version is the only one that runs.

```console runnable
$ printf '%s\n' "\echo the plain file" > /home/learner/.psqlrc; psql -w -tAc "select 1 as one"
the major file
1
```

```console runnable
$ rm -f /home/learner/.psqlrc-18 /home/learner/.psqlrc-18.6; psql -w -tAc "select 1 as one"
the plain file
1
```

The user's file can be moved with an environment variable, which is how a project keeps its own startup file in its own directory.

```console runnable
$ printf '%s\n' "\echo the project file" > project.psqlrc; PSQLRC=project.psqlrc psql -w -tAc "select 1 as one"
the project file
1
```

With both files present the system one runs first and the user's second, so the user's file has the last word on any setting the two of them share.

```console runnable
$ printf '%s\n' "\echo the system file" | sudo tee /etc/postgresql-common/psqlrc > /dev/null; psql -w -tAc "select 1 as one"
the system file
the plain file
1
```

The option skips both of them, not just the user's.

```console runnable
$ psql -w -X -tAc "select 1 as one"
1
```

```console runnable
$ sudo rm -f /etc/postgresql-common/psqlrc; psql -w -tAc "select 1 as one"
the plain file
1
```

## The prompt

Three variables hold the prompts, and the first two have the same default.

```console runnable
$ psql -w -X -c "\set" | grep -E "^PROMPT"
PROMPT1 = '%/%R%x%# '
PROMPT2 = '%/%R%x%# '
PROMPT3 = '>> '
```

The percent sequences in them are expanded every time a prompt is printed. The database name, the user, the host, the port, whether a transaction is open and whether the session is a superuser all have one, and the pair of them worth knowing is the one that says what the client is waiting for and the one that says who you are, because those two are what stop a statement being run against the wrong thing. There is no prompt at all in anything this module measured, since a prompt is printed only to a terminal, so the two readings here are taken in one.

```console runnable
$ rm -f /home/learner/.psqlrc; { sleep 1; echo "select 1 as one;"; sleep 1; echo "select"; sleep 1; echo "2 as two;"; sleep 1; echo "\q"; } | TERM=dumb script -q -c "psql -w -X -P pager=off" /dev/null 2>&1 | tr -d '\r'
psql (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
Type "help" for help.

shop=# select 1 as one;
 one 
-----
   1
(1 row)

shop=# select
shop-# 2 as two;
 two 
-----
   2
(1 row)

shop=# \q
```

The second prompt is the continuation one, printed for every line after the first of an unfinished statement, and in the default it differs from the first only in the character the status sequence expands to.

Setting both in a startup file is the usual reason people have a startup file at all.

```console runnable
$ printf '%s\n' "\set QUIET on" "\pset pager off" "\set PROMPT1 '%n@%/ %x%# '" "\set PROMPT2 '    ...> '" "\unset QUIET" > /home/learner/.psqlrc; cat /home/learner/.psqlrc
\set QUIET on
\pset pager off
\set PROMPT1 '%n@%/ %x%# '
\set PROMPT2 '    ...> '
\unset QUIET
```

```console runnable
$ { sleep 1; echo "select 1 as one;"; sleep 1; echo "begin;"; sleep 1; echo "select"; sleep 1; echo "2 as two;"; sleep 1; echo "\q"; } | TERM=dumb script -q -c "psql -w" /dev/null 2>&1 | tr -d '\r'
psql (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
Type "help" for help.

learner@shop # select 1 as one;
 one 
-----
   1
(1 row)

learner@shop # begin;
BEGIN
learner@shop *# select
    ...> 2 as two;
 two 
-----
   2
(1 row)

learner@shop *# \q
```

That reading has the whole point of a prompt in it. The name before the at sign is the user and the name after it is the database, so a session against the wrong one is visible without a query. The character before the space is a hash because this role is a superuser and would be a greater-than sign otherwise. The star that appears after the transaction begins is the sequence that says a transaction is open, which is the one that saves you from leaving a lock held while you read something else, and the module on [[transactions]] is the long version of why that matters.

## What people put in it

A real file is a handful of settings, and the readings of the previous lessons are enough to say what each of them does.

```console runnable
$ printf '%s\n' "\set QUIET on" "\set PROMPT1 '%n@%/ %x%# '" "\timing on" "\pset null '(null)'" "\x auto" "\set VERBOSITY verbose" "\set HISTSIZE 2000" "\set HISTCONTROL ignoredups" "\set COMP_KEYWORD_CASE upper" "\unset QUIET" > /home/learner/.psqlrc; cat /home/learner/.psqlrc
\set QUIET on
\set PROMPT1 '%n@%/ %x%# '
\timing on
\pset null '(null)'
\x auto
\set VERBOSITY verbose
\set HISTSIZE 2000
\set HISTCONTROL ignoredups
\set COMP_KEYWORD_CASE upper
\unset QUIET
```

```console runnable
$ psql -w -c "select * from app.items where id = 2" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/'
 id | sku  |  note  
----+------+--------
  2 | BB-2 | (null)
(1 row)

Time: <the time> ms
```

The variables set in it are ordinary variables, so a session can read them back.

```console runnable
$ psql -w -c "\echo the history holds :HISTSIZE lines and the verbosity is :VERBOSITY"
the history holds 2000 lines and the verbosity is verbose
```

That is the file of somebody who lives at a psql prompt. The prompt names the user and the database, the timing prints how long each statement took, the null display makes a null distinguishable from an empty string, the automatic expanded display turns a row on its side when it does not fit, the verbose error setting adds the state code, the two history settings keep more lines and drop the duplicates, and the completion setting decides the case that tab completion types for you. Every one of them is a display or a convenience, and nothing in it changes what the server does.

## What a shared startup file must not do

This is the half of the lesson worth remembering, because everything above is harmless on a laptop and some of it is not harmless in a container image or a home directory a script runs under.

A file can run SQL, and a file that runs SQL prints its result before anything else does.

```console runnable
$ printf '%s\n' "select 'from the startup file' as where_from;" > /home/learner/.psqlrc; psql -w -tAc "select count(*) as items from app.items"
from the startup file
3
```

A file that opens a transaction is worse than that, because the statement that follows is inside it, nothing commits it, and the client exits without a word.

```console runnable
$ printf '%s\n' "begin;" > /home/learner/.psqlrc; psql -w -q -c "insert into app.items values (6, 'FF-6', 'six')" 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -tAc "select count(*) as items from app.items"
3
```

The row is gone and the status was zero, which is the quietest data loss in the course.

A file that sets the search path changes which table an unqualified name means, so the same statement reads a different table depending on whose home directory it ran in.

```console runnable
$ printf '%s\n' "set search_path = other;" > /home/learner/.psqlrc; psql -w -tAc "select note from items order by id"
SET
from the other schema
```

```console runnable
$ psql -w -X -tAc "select note from items order by id"
one

three
```

The module on [[roles-and-security]] has the schema rules that decide what that resolution does.

A file that sets the stop-on-error variable changes what a script does with a failure, which is a decision that belongs to the script.

```console runnable
$ printf '%s\n' "\set ON_ERROR_STOP on" > /home/learner/.psqlrc; psql -w -q -f load.sql 2>&1; echo "exit $?"
psql:load.sql:2: ERROR:  duplicate key value violates unique constraint "items_pkey"
DETAIL:  Key (id)=(1) already exists.
exit 3
```

```console runnable
$ psql -w -X -tAc "select count(*) as items from app.items"
4
```

A file that sets the output format changes the shape of everything the client prints, which is the one that breaks a consumer rather than a loader.

```console runnable
$ printf '%s\n' "\pset format csv" > /home/learner/.psqlrc; psql -w -c "select id, sku from app.items where id = 1" 2>&1
Output format is csv.
id,sku
1,AA-1
```

And all of it lands in the file a script redirects its output into, which is the measurement that makes the whole section concrete, since a load script that writes a file of identifiers gets the startup chatter and the timing line in the middle of its data.

```console runnable
$ printf '%s\n' "\echo starting up" "\timing on" > /home/learner/.psqlrc; psql -w -tAc "select id from app.items order by id" > out.csv 2>&1; sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/' out.csv
starting up
Timing is on.
1
2
3
4
Time: <the time> ms
```

The quiet option does not save you. It removes the confirmations, which are the settings talking, and leaves the file's own output and the timing line exactly where they were.

```console runnable
$ psql -w -q -tAc "select id from app.items where id = 1" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/'
starting up
1
Time: <the time> ms
```

A file that fails is reported with its own name and the line number, and the client carries on and runs the rest of the file and then the statement, with a status of zero.

```console runnable
$ printf '%s\n' "\pset format nosuch" "select nosuch;" "\echo still here" > /home/learner/.psqlrc; psql -w -tAc "select 1 as one" 2>&1
psql:/home/learner/.psqlrc:1: error: \pset: allowed formats are aligned, asciidoc, csv, html, latex, latex-longtable, troff-ms, unaligned, wrapped
psql:/home/learner/.psqlrc:2: ERROR:  column "nosuch" does not exist
LINE 1: select nosuch;
               ^
still here
1
```

```console runnable
$ psql -w -tAc "select 1 as one" > /dev/null 2>&1; echo "exit $?"
exit 0
```

So the rule for a shared file is short. It prints nothing, it runs no SQL, it opens no transaction, it sets no search path and no error handling and no output format, and anything that is only wanted sometimes goes behind a conditional on a variable handed in from the command line.

```console runnable
$ printf '%s\n' "\if :{?LAB}" "\set QUIET on" "\timing on" "\pset null '(null)'" "\unset QUIET" "\endif" > /home/learner/.psqlrc; cat /home/learner/.psqlrc
\if :{?LAB}
\set QUIET on
\timing on
\pset null '(null)'
\unset QUIET
\endif
```

```console runnable
$ psql -w -tAc "select note from app.items where id = 2" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/'
```

```console runnable
$ psql -w -v LAB=1 -tAc "select note from app.items where id = 2" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/'
(null)
Time: <the time> ms
```

```console runnable
$ rm -f /home/learner/.psqlrc; psql -w -tAc "select 1 as one"
1
```

And the rule for a script is shorter still, which is to pass the option that skips the file, every time, because a script cannot know what is in the home directory it will run under. The module on [[testing-and-ci]] is where that becomes somebody else's home directory.

## The same job in MySQL

MySQL has the same idea with a different shape, because its startup file is an option file rather than a file of commands. The client does not run anything in it; it reads options out of it as though they had been typed on the command line, which is a narrower and safer thing to be.

The file in the home directory is the user's own, and the lines in it belong to groups named in brackets.

```console runnable
$ printf '%s\n' "[mysql]" "skip-column-names" > /home/learner/.my.cnf; cat /home/learner/.my.cnf
[mysql]
skip-column-names
```

An option under the group named after the client applies to that client.

```console runnable
$ mysql shoppr -e "select sku from items where id = 1"
AA-1
```

The option that skips every option file is the one to put in a script, and it is the same idea as the psql option with a different name.

```console runnable
$ mysql --no-defaults shoppr -e "select sku from items where id = 1"
sku
AA-1
```

An option under the group of another program does nothing here, which is what the groups are for.

```console runnable
$ printf '%s\n' "[mysqldump]" "skip-column-names" > /home/learner/.my.cnf; mysql shoppr -e "select sku from items where id = 1"
sku
AA-1
```

The group for every client applies to this one too, so an option put there reaches the dump program and the administration program and everything else the module on [[the-command-line-programs]] covers.

```console runnable
$ printf '%s\n' "[client]" "skip-column-names" > /home/learner/.my.cnf; mysql shoppr -e "select sku from items where id = 1"
AA-1
```

A file somewhere else is named on the command line, and naming one means only that one is read.

```console runnable
$ printf '%s\n' "[mysql]" "skip-column-names" > my.cnf; mysql --defaults-file=my.cnf shoppr -e "select sku from items where id = 1"
AA-1
```

The prompt is an option rather than a variable, and setting it in the user's file is the same habit as setting it in psql.

```console runnable
$ printf '%s\n' "[mysql]" "prompt=lab> " > /home/learner/.my.cnf; cat /home/learner/.my.cnf
[mysql]
prompt=lab> 
```

```console runnable
$ { sleep 1; echo "select sku from items where id = 1;"; sleep 2; echo "quit"; } | TERM=dumb script -q -c "mysql shoppr" /dev/null 2>&1 | tr -d '\r' | sed -n '/^lab>/,$p' | sed -E 's/\(0\.[0-9]+ sec\)/(<the time>)/'
lab>select sku from items where id = 1;
+------+
| sku  |
+------+
| AA-1 |
+------+
1 row in set (<the time>)

lab>quit
Bye
```

```console runnable
$ rm -f /home/learner/.my.cnf; mysql shoppr -e "select sku from items where id = 1"
sku
AA-1
```

The sharp difference from psql is that an option file cannot print anything, cannot run a statement and cannot open a transaction, so none of the hazards of the previous section exist. What it can still do is change the shape of the output, which is the one hazard that survives, and the reading above is that hazard measured since a script that reads the first line of a result as a header gets a row instead.

## And in SQLite

The SQLite shell is the other extreme, since its startup file is a file of dot-commands like the psql one, and it is read even for a single statement on the command line.

```console runnable
$ printf '%s\n' ".headers on" ".mode json" > /home/learner/.sqliterc; cat /home/learner/.sqliterc
.headers on
.mode json
```

```console runnable
$ sqlite3 shop.db "select * from items where id = 1;"
[{"id":1,"sku":"AA-1"}]
```

The way to skip it is to name another file, because there is no option that means no file at all, and the conventional way to spell that is to name the empty device.

```console runnable
$ sqlite3 -init /dev/null shop.db "select * from items where id = 1;"
1|AA-1
```

Naming a real file reads that one instead.

```console runnable
$ printf '%s\n' ".mode line" > init.sql; sqlite3 -init init.sql shop.db "select * from items where id = 1;"
   id = 1
  sku = AA-1
```

A command in the file that fails is reported and the shell carries on, the same way psql does, and the status is zero.

```console runnable
$ printf '%s\n' ".headers on" ".mode nosuch" > /home/learner/.sqliterc; sqlite3 shop.db "select * from items where id = 1;" 2>&1; echo "exit $?"
Error: mode should be one of: ascii box column csv html insert json line list markdown qbox quote table tabs tcl
id|sku
1|AA-1
exit 0
```

The prompt is a dot-command too, so it goes in the same file, and the shell says which file it loaded when there is a terminal to say it to.

```console runnable
$ printf '%s\n' '.prompt "lab> "' > /home/learner/.sqliterc; cat /home/learner/.sqliterc
.prompt "lab> "
```

```console runnable
$ { sleep 1; echo "select * from items where id = 1;"; sleep 1; echo ".quit"; } | TERM=dumb script -q -c "sqlite3 shop.db" /dev/null 2>&1 | tr -d '\r'
-- Loading resources from /home/learner/.sqliterc
SQLite version 3.46.1 2024-08-13 09:16:08
Enter ".help" for usage hints.
lab> select * from items where id = 1;
1|AA-1
lab> .quit
```

```console runnable
$ rm -f /home/learner/.sqliterc; sqlite3 shop.db "select * from items where id = 1;"
1|AA-1
```

## What to remember

psql reads a startup file of meta-commands before anything else, which is why every reading in this module was taken with the option that skips it.

There are two files, a system-wide one in the installation's configuration directory and a dot-file in the home directory, and the system one runs first so the user's has the last word.

Either name can carry the major version, and a version-specific file replaces the plain one rather than running after it, while a name carrying the full version is not read at all.

An environment variable moves the user's file, which is how a project keeps a startup file of its own in its own directory.

The option that skips the file skips both of them, and it has a short spelling and a long one.

Two of the commands most often put in a file print a confirmation, so a file should set the quiet variable at the top and unset it at the bottom.

The prompt variables expand percent sequences every time a prompt is printed, and the ones worth having are the user, the database and the one that marks an open transaction.

A prompt is printed only to a terminal, so nothing in a script or a pipe shows one at all.

A shared startup file must print nothing, run no SQL, open no transaction and set no search path, no error handling and no output format, because all of those change what a script does or what a script reads.

Everything a startup file prints lands in the file a script redirects its output into, and the quiet option removes only the confirmations.

A failing command in a startup file is reported with the file name and the line number, and the client carries on and exits zero.

Anything only wanted sometimes goes behind a conditional on a variable handed in from the command line, which is the one safe way to share a file.

MySQL has an option file rather than a file of commands, so it cannot print or run anything, and its options are grouped by the program that should read them.

The group for every client reaches every client, the group named after one program reaches only that program, and there are options to skip every file or to read exactly one.

The SQLite shell has a file of dot-commands that is read even for a single statement on the command line, and the only way to skip it is to name the empty device instead.

```quiz
id: pr-q1
question: A home directory holds both a plain startup file and one whose name carries the major version. Which of them runs?
options:
  - text: Only the one carrying the major version, because a version-specific file replaces the plain one
    correct: true
    explain: The client looks for the version-specific name first and stops when it finds it, so the plain file is never read at all.
  - text: Both of them, the plain one first and the version one second
    why: That is how the system file and the user file combine. Two user files do not combine, one replaces the other.
  - text: Both of them, the version one first and the plain one second
    why: Nothing runs twice here. Only one of the two names is read.
  - text: Only the plain one, because the version suffix is for the system file
    why: Either name can carry the version. The version-specific one is the one that wins.
```

```quiz
id: pr-q2
question: A file is named after the full version of the server rather than the major version. What happens to it?
options:
  - text: Nothing reads it, so the plain file runs instead
    correct: true
    explain: The suffix the client looks for is the major version. A name carrying the minor number as well matches nothing.
  - text: It runs, because the suffix is matched as a prefix of the version
    why: The name is compared whole. A longer name is a different file, not a closer match.
  - text: It runs only when the server is exactly that version
    why: That would be a reasonable design and it is not this one. The suffix is the major version only.
  - text: The client reports that it could not read it
    why: A startup file that is not there is not an error in either name. Nothing is said about it.
```

```quiz
id: pr-q3
question: Both startup files exist, the one in the installation directory and the one in the home directory. Which runs first?
options:
  - text: The one in the installation directory, so the home one has the last word on anything both of them set
    correct: true
    explain: The order is deliberate. A site sets defaults in the system file and a person overrides them in their own.
  - text: The home one, so the system file has the last word
    why: That would make a shared default impossible to override, which is the opposite of what the order is for.
  - text: Whichever was modified more recently
    why: Nothing about either file is compared. The order is fixed.
  - text: Only one of them runs, the home one
    why: Both run. It is only two files with the same name in one directory where one replaces the other.
```

```quiz
id: pr-q4
question: What does the environment variable that names a startup file change?
options:
  - text: Which file is read in place of the one in the home directory, which is how a project keeps a startup file of its own beside its scripts
    correct: true
    explain: The system file is unaffected. Only the user file moves.
  - text: Which directory both files are looked for in
    why: The system file stays where the installation put it.
  - text: Whether the startup file is read at all
    why: That is the option that skips it. This variable moves it.
  - text: The directory the client resolves a relative include against
    why: That is the working directory and the including file, and it is a different lesson. This variable names one file.
```

```quiz
id: pr-q5
question: A startup file sets the quiet variable on its first line and unsets it on its last. What does that change?
options:
  - text: The settings still apply and the confirmations the commands print no longer appear
    correct: true
    explain: The variable suppresses what the client says about its own settings, not the settings themselves.
  - text: The commands between the two lines are skipped
    why: Nothing is skipped. They run and their effect is kept.
  - text: The commands run and are then undone at the end of the file
    why: Unsetting the variable turns the messages back on. It does not undo a setting.
  - text: Only the echoed lines are suppressed, and the confirmations still print
    why: It is the other way round. What a file prints on purpose with the echo command is printed whatever the variable says.
```

```quiz
id: pr-q6
question: A startup file sets both prompt variables. What does a script that runs a statement with the client see of them?
options:
  - text: Nothing at all, because a prompt is printed only when there is a terminal to print it to
    correct: true
    explain: It is why the prompt is the one safe thing to put in a shared file, and why it had to be measured here through a pseudo-terminal.
  - text: The first prompt printed once in front of the output
    why: There is no prompt in a pipe or a redirect. The reading is the result and nothing else.
  - text: Both prompts, since the variables are expanded whenever they are set
    why: They are expanded when a prompt is printed, and in a script none is.
  - text: The prompt only when the output is going to a file
    why: A file is not a terminal either. Neither case prints one.
```

```quiz
id: pr-q7
question: A shared startup file opens a transaction on its first line. A script connects, inserts a row and exits without a commit. What does the next reading show?
options:
  - text: The row is gone and the client exited zero, because the disconnect rolled back the transaction the file opened
    correct: true
    explain: This is the worst of the hazards. Nothing failed, nothing was reported, and the work was thrown away.
  - text: The row is there, because each statement is its own transaction
    why: It is when nothing opened one. The file opened one, so the insert joined it.
  - text: The row is gone and the client exited with a failure
    why: Nothing failed. A disconnect inside a transaction is a rollback, not an error.
  - text: The client refuses the insert because a transaction is already open
    why: A statement inside an open transaction is ordinary. There is nothing to refuse.
```

```quiz
id: pr-q8
question: A script redirects its output to a file, and the startup file echoes a line and turns the timing on. What is in the file?
options:
  - text: The echoed line, the confirmation of the timing setting, the result, and a timing line underneath it
    correct: true
    explain: Everything the client prints goes where the output goes, which is why a shared file must print nothing.
  - text: Only the result, because what the startup file prints goes to the error stream
    why: The client prints both on standard output, and that is what was redirected.
  - text: Only the result and the timing line, since the confirmations are not part of the output
    why: A confirmation is printed like anything else. The option that removes it is a different thing.
  - text: Nothing, because a redirected output file is written only by the output command
    why: A shell redirect takes everything the client writes to standard output.
```

```quiz
id: pr-q9
question: A MySQL option file holds a group named after the dump program and an option inside it. What does the interactive client do with it?
options:
  - text: Ignores it, because a client reads the group for every client and the group named after itself and nothing else
    correct: true
    explain: It is the whole mechanism of the file, and the reason one file can configure a dozen programs without them colliding.
  - text: Applies it, because every option in the file applies to every program
    why: Then one program could not be configured without configuring all of them. The groups exist for exactly that reason.
  - text: Refuses to start, because the group names a different program
    why: A group a program does not read is skipped in silence.
  - text: Applies it only when the client is run in batch mode
    why: The mode has nothing to do with it. The group name decides.
```

```task
id: pr-which
title: Which file the client reads
folder: /home/learner/lab/pr-which
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pr-which
  rm -f /home/learner/lab/pr-which/which.txt /home/learner/lab/pr-which/skipped.txt /home/learner/lab/pr-which/project.txt /home/learner/lab/pr-which/quiet.txt
  rm -f /home/learner/.psqlrc /home/learner/.psqlrc-18 /home/learner/.psqlrc-18.6
goal: |
  Build a cluster on port 6066 whose socket lives in the task folder, and give it a table called items holding two rows, one of which has a null in its second column.

  Then produce four files:

  1. `which.txt` -- three readings of the same query, the first with a plain startup file that echoes one line, the second with a file named after the major version beside it echoing a different line, and the third after the version file has been removed again
  2. `skipped.txt` -- the same query twice with the startup file skipped, once with the short spelling of the option and once with the long one
  3. `project.txt` -- the same query with the environment variable pointing at a startup file kept in the task folder
  4. `quiet.txt` -- the null of the second row read through a startup file that sets the timing and the null display between the quiet pair, with the timing masked

  Each reading is a single value on a line of its own, so ask for it with the options that print neither a header nor a frame.
hints:
  - 'The version suffix the client looks for is the major version of the server, which is the first number of the version this cluster reports.'
  - 'The option that skips the file has a one-letter spelling and a two-word one, and both of them skip the system file as well.'
  - 'A startup file that sets the quiet variable on its first line and unsets it on its last still applies its settings, so the only thing missing from the reading is the two confirmations.'
  - 'A timing line is a measurement, so replace the number with a substitution before the reading is kept.'
solution: |
  cd /home/learner/lab/pr-which
  rm -f which.txt skipped.txt project.txt quiet.txt p.log
  rm -f /home/learner/.psqlrc /home/learner/.psqlrc-18 /home/learner/.psqlrc-18.6
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6066" "unix_socket_directories = '/home/learner/lab/pr-which'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pr-which
  export PGPORT=6066
  export PGDATABASE=postgres
  psql -w -X -q -c "create table items (id int, note text)"
  psql -w -X -q -c "insert into items values (1, 'one'), (2, null)"
  printf '%s\n' "\echo the plain file" > /home/learner/.psqlrc
  psql -w -tAc "select 1 as one" > which.txt 2>&1
  printf '%s\n' "\echo the major file" > /home/learner/.psqlrc-18
  psql -w -tAc "select 1 as one" >> which.txt 2>&1
  rm -f /home/learner/.psqlrc-18
  psql -w -tAc "select 1 as one" >> which.txt 2>&1
  psql -w -X -tAc "select 1 as one" > skipped.txt 2>&1
  psql -w --no-psqlrc -tAc "select 1 as one" >> skipped.txt 2>&1
  printf '%s\n' "\echo the project file" > project.psqlrc
  PSQLRC=project.psqlrc psql -w -tAc "select 1 as one" > project.txt 2>&1
  printf '%s\n' "\set QUIET on" "\timing on" "\pset null '(null)'" "\unset QUIET" > /home/learner/.psqlrc
  psql -w -tAc "select note from items where id = 2" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/' > quiet.txt
  rm -f /home/learner/.psqlrc
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "A version file replaces the plain one rather than running beside it"
    run: cd /home/learner/lab/pr-which && test -s which.txt && cat which.txt
    expect: |
      the plain file
      1
      the major file
      1
      the plain file
      1
  - name: "Both spellings of the option skip the file"
    run: cd /home/learner/lab/pr-which && test -s skipped.txt && cat skipped.txt
    expect: |
      1
      1
  - name: "The environment variable moves the user file"
    run: cd /home/learner/lab/pr-which && test -s project.txt && cat project.txt
    expect: |
      the project file
      1
  - name: "The quiet pair keeps the settings and loses the confirmations"
    run: cd /home/learner/lab/pr-which && test -s quiet.txt && cat quiet.txt
    expect: |
      (null)
      Time: <the time> ms
```

```task
id: pr-haz
title: What a shared file must not do
folder: /home/learner/lab/pr-haz
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pr-haz
  rm -f /home/learner/lab/pr-haz/lost.txt /home/learner/lab/pr-haz/path.txt /home/learner/lab/pr-haz/stop.txt /home/learner/lab/pr-haz/dirty.txt
  rm -f /home/learner/.psqlrc
goal: |
  Build a cluster on port 6067 whose socket lives in the task folder, give it two schemas each holding a table called items, two rows in the first and one row in the second, set the search path of the database to the first schema, and write a file of three inserts whose second one repeats a key that is already there.

  Then produce four files, each of them a reading taken with one hazard in the startup file:

  1. `lost.txt` -- the row count, then the exit status of an insert run under a file that opens a transaction, then the row count again
  2. `path.txt` -- the same unqualified query twice, once under a file that sets the search path and once with the startup file skipped
  3. `stop.txt` -- the exit status of the three-insert file run under a startup file that turns the error handling on, and the row count afterwards
  4. `dirty.txt` -- everything that lands in a redirected output file when the startup file echoes a line and turns the timing on, with the timing masked
hints:
  - 'A disconnect inside an open transaction is a rollback, so the insert needs no error for its row to disappear.'
  - 'The second reading of the unqualified query has to skip the startup file, otherwise it reads the same table as the first.'
  - 'The exit status for a statement the server rejected under the error handling variable is three, and the statement in front of the failure had already committed.'
  - 'Take the fourth reading with an ordinary shell redirect rather than the output command, since the question is what a script collects.'
solution: |
  cd /home/learner/lab/pr-haz
  rm -f lost.txt path.txt stop.txt dirty.txt out.txt p.log
  rm -f /home/learner/.psqlrc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6067" "unix_socket_directories = '/home/learner/lab/pr-haz'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pr-haz
  export PGPORT=6067
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema app" -c "create schema other"
  psql -w -X -q -c "create table app.items (id int primary key, note text)"
  psql -w -X -q -c "insert into app.items values (1, 'one'), (2, 'two')"
  psql -w -X -q -c "create table other.items (id int primary key, note text)"
  psql -w -X -q -c "insert into other.items values (9, 'from the other schema')"
  psql -w -X -q -c "alter database postgres set search_path = app"
  printf '%s\n' "insert into app.items values (3, 'three');" "insert into app.items values (1, 'again');" "insert into app.items values (4, 'four');" > load.sql
  printf '%s\n' "begin;" > /home/learner/.psqlrc
  psql -w -X -tAc "select count(*) as items from app.items" > lost.txt
  psql -w -q -c "insert into app.items values (7, 'seven')" >> lost.txt 2>&1
  echo "exit $?" >> lost.txt
  psql -w -X -tAc "select count(*) as items from app.items" >> lost.txt
  printf '%s\n' "set search_path = other;" > /home/learner/.psqlrc
  psql -w -tAc "select note from items order by id" > path.txt 2>&1
  psql -w -X -tAc "select note from items order by id" >> path.txt 2>&1
  printf '%s\n' "\set ON_ERROR_STOP on" > /home/learner/.psqlrc
  psql -w -q -f load.sql > /dev/null 2>&1
  echo "exit $?" > stop.txt
  psql -w -X -tAc "select count(*) as items from app.items" >> stop.txt
  printf '%s\n' "\echo starting up" "\timing on" > /home/learner/.psqlrc
  psql -w -tAc "select id from app.items order by id" > out.txt 2>&1
  sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/' out.txt > dirty.txt
  rm -f /home/learner/.psqlrc
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "A transaction in the startup file loses the row with no error at all"
    run: cd /home/learner/lab/pr-haz && test -s lost.txt && cat lost.txt
    expect: |
      2
      exit 0
      2
  - name: "A search path in the startup file sends an unqualified name elsewhere"
    run: cd /home/learner/lab/pr-haz && test -s path.txt && cat path.txt
    expect: |
      SET
      from the other schema
      one
      two
  - name: "The error handling variable changes the status and what was applied"
    run: cd /home/learner/lab/pr-haz && test -s stop.txt && cat stop.txt
    expect: |
      exit 3
      3
  - name: "Everything the file prints lands in the redirected output"
    run: cd /home/learner/lab/pr-haz && test -s dirty.txt && cat dirty.txt
    expect: |
      starting up
      Timing is on.
      1
      2
      3
      Time: <the time> ms
```

```task
id: pr-clients
title: A startup file in three clients
folder: /home/learner/lab/pr-cli
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pr-cli
  rm -f /home/learner/lab/pr-cli/pg.txt /home/learner/lab/pr-cli/my.txt /home/learner/lab/pr-cli/lite.txt /home/learner/lab/pr-cli/groups.txt /home/learner/lab/pr-cli/shop.db
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster on port 6068 whose socket lives in the task folder, a MySQL database called shoppr3 on the course server, and a SQLite file called shop.db in the task folder, each holding a table called items with the same two rows.

  Then produce four files:

  1. `pg.txt` -- the same query twice in psql, once under a startup file that sets the null display and echoes a line, and once with the startup file skipped
  2. `my.txt` -- the same query twice in the MySQL client, once under an option file whose group for this client drops the column names, and once with the option that ignores every option file
  3. `lite.txt` -- the same query twice in the SQLite shell, once under a startup file that turns the headers on and asks for the JSON mode, and once with the startup file skipped
  4. `groups.txt` -- the same query twice in the MySQL client, once with that option under the group named after the dump program and once with it under the group for every client
hints:
  - 'The MySQL file is a file of options rather than a file of commands, so the option is written without the dashes in front of it under a group heading in square brackets.'
  - 'The option that makes the MySQL client ignore every option file has to be the first one on the command line.'
  - 'The SQLite shell reads its startup file even for a single statement on the command line, the only way to skip it is to name the empty device as the file to read instead, and it names the file it loaded when there is a terminal in front of it, so that line has to be filtered out of the reading.'
  - 'Remove all three files at the end of the solution, since every later reading in the course would otherwise be taken through them.'
solution: |
  cd /home/learner/lab/pr-cli
  rm -f pg.txt my.txt lite.txt groups.txt shop.db p.log
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6068" "unix_socket_directories = '/home/learner/lab/pr-cli'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pr-cli
  export PGPORT=6068
  export PGDATABASE=postgres
  psql -w -X -q -c "create table items (id int primary key, sku text)"
  psql -w -X -q -c "insert into items values (1, 'a-1'), (2, 'b-2')"
  mysql -e "drop database if exists shoppr3"
  mysql -e "create database shoppr3"
  mysql shoppr3 -e "create table items (id int primary key, sku text)"
  mysql shoppr3 -e "insert into items values (1, 'a-1'), (2, 'b-2')"
  sqlite3 shop.db "create table items (id integer primary key, sku text)" "insert into items values (1, 'a-1'), (2, 'b-2')"
  printf '%s\n' "\pset null '(null)'" "\echo the startup file ran" > /home/learner/.psqlrc
  psql -w -tAc "select sku from items order by id" > pg.txt 2>&1
  psql -w -X -tAc "select sku from items order by id" >> pg.txt 2>&1
  printf '%s\n' "[mysql]" "skip-column-names" > /home/learner/.my.cnf
  mysql shoppr3 -e "select sku from items order by id" > my.txt 2>&1
  mysql --no-defaults shoppr3 -e "select sku from items order by id" >> my.txt 2>&1
  printf '%s\n' "[mysqldump]" "skip-column-names" > /home/learner/.my.cnf
  mysql shoppr3 -e "select sku from items order by id" > groups.txt 2>&1
  printf '%s\n' "[client]" "skip-column-names" > /home/learner/.my.cnf
  mysql shoppr3 -e "select sku from items order by id" >> groups.txt 2>&1
  printf '%s\n' ".headers on" ".mode json" > /home/learner/.sqliterc
  sqlite3 shop.db "select sku from items order by id" 2>&1 | grep -v "^-- Loading resources from" > lite.txt
  sqlite3 -init /dev/null shop.db "select sku from items order by id" 2>&1 | grep -v "^-- Loading resources from" >> lite.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The psql startup file prints and sets, and the option skips both"
    run: cd /home/learner/lab/pr-cli && test -s pg.txt && cat pg.txt
    expect: |
      Null display is "(null)".
      the startup file ran
      a-1
      b-2
      a-1
      b-2
  - name: "A MySQL option file is read unless every file is ignored"
    run: cd /home/learner/lab/pr-cli && test -s my.txt && cat my.txt
    expect: |
      a-1
      b-2
      sku
      a-1
      b-2
  - name: "The SQLite startup file reaches a single statement on the command line"
    run: cd /home/learner/lab/pr-cli && test -s lite.txt && cat lite.txt
    expect: |
      [{"sku":"a-1"},
      {"sku":"b-2"}]
      a-1
      b-2
  - name: "A group named after another program is skipped in silence"
    run: cd /home/learner/lab/pr-cli && test -s groups.txt && cat groups.txt
    expect: |
      sku
      a-1
      b-2
      a-1
      b-2
```
