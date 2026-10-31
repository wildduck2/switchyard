---
id: createdb-and-friends
title: "createdb and friends"
summary: "The four wrapper programs that create and drop databases and roles, what each one sends, and the exit status a script can branch on."
minutes: 35
objectives:
  - "Read the statement a wrapper program sends, and name the database it connected to in order to send it."
  - "Translate every option of createdb, dropdb, createuser and dropuser into the SQL clause it becomes."
  - "Choose between a wrapper program and psql for a shell script, and branch on the exit status either way."
  - "Say which of the three engines ships a program for this job and which leaves it to SQL."
---

A Postgres installation ships about two dozen programs besides the client,
and four of them exist to do something you can already do in one line of
SQL. That sounds like a waste until you write the shell script that sets up
a new environment, where the four programs are shorter, quote nothing, and
give you an exit status per job instead of a transcript to parse.

The four are createdb, dropdb, createuser and dropuser. Each one connects,
sends exactly one statement, and exits. Nothing else. That is the sentence
to keep hold of for the whole lesson, because everything surprising about
them follows from it: they are not a layer with rules of its own, they are
a command line spelling of CREATE DATABASE, DROP DATABASE, CREATE ROLE and
DROP ROLE. Every option is a clause. Every refusal is the server's. The
statement that goes over the wire is one you could have typed, and there is
an option that prints it so you never have to wonder.

The lab is one cluster of its own on port 5970 in a directory with a
tablespace beside it, logging every statement and every authorised
connection with a prefix that names the role and the database, so the
claims in this lesson about what was sent and where it was sent are read
out of the log rather than asserted. The cluster's template1 has a table in
it on purpose. Beside the cluster there is the course MySQL server for the
one program it has, and a SQLite file for the comparison that is really a
lesson about what a database is.

## Four programs that send one statement

They live where every other client program lives, in a directory on the
path, and they are the same build as everything else.

```console runnable
$ command -v createdb; command -v createuser; command -v dropdb; command -v dropuser
/usr/bin/createdb
/usr/bin/createuser
/usr/bin/dropdb
/usr/bin/dropuser
```

```console runnable
$ createdb --version
createdb (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The cluster starts with the three databases every cluster starts with, and
the lesson will add and remove several of them.

```console runnable
$ psql -w -X -d postgres -tAc "select datname from pg_database order by 1"
postgres
template0
template1
```

## Watching one run

The option worth learning first is the echo option, spelled with one letter
or with the word, which prints each statement the program sends before
sending it. It is how you check what a long command line will do, and it is
the fastest way to learn the SQL behind any option you have not used before.

```console runnable
$ createdb -e shop; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE shop;
exit 0
```

Two statements, not one. The first resets the search path to nothing for the
program's own connection, which every one of these wrappers does before its
real work so that no schema on the path can shadow a catalog name; the
second is the statement you asked for. The exit status is zero.

The log settles where that connection went and what it carried. The prefix
in square brackets is the role and the database of the session that wrote
the line, and the application name is the program's own, which it sends in
its connection parameters.

```console runnable
$ grep "connection authorized" p.log | tail -1
[learner@postgres] LOG:  connection authorized: user=learner database=postgres application_name=createdb
```

```console runnable
$ grep "statement:" p.log | tail -2
[learner@postgres] LOG:  statement: SELECT pg_catalog.set_config('search_path', '', false);
[learner@postgres] LOG:  statement: CREATE DATABASE shop;
```

So createdb shop connected to the database postgres and sent CREATE DATABASE
shop. It did not connect to shop, which did not exist yet, and it could not
have. That is the first thing to understand about all four programs and the
subject of a section of its own further down.

## Every option is a clause

CREATE DATABASE takes a dozen clauses and createdb has an option for each.
Asking for several at once shows the shape of the translation.

```console runnable
$ createdb -e -O learner -T template0 -E UTF8 --locale=C --strategy=file_copy warm; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE warm OWNER learner ENCODING 'UTF8' STRATEGY file_copy TEMPLATE template0 LOCALE 'C';
exit 0
```

The owner option became OWNER, the template option became TEMPLATE, the
encoding option became ENCODING with the name quoted, the locale option
became LOCALE, and the strategy option became STRATEGY. The order of the
clauses in the statement is the program's, not the order they were typed in,
because the program fills in a template of its own. Nothing was interpreted,
nothing was checked, and nothing was defaulted by the program: the statement
it built is the statement the server has to accept or refuse.

A second argument after the database name is not a second database. It is a
comment, and it becomes a statement of its own.

```console runnable
$ createdb -e notes "the notes database"; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE notes;
COMMENT ON DATABASE notes IS 'the notes database';
exit 0
```

Which is to say createdb is the one program here that can send two real
statements, and they are not in a transaction, so a database can be created
and the comment then fail. The comment is read back with the function for a
shared object's description, since a database is not inside any one
database.

```console runnable
$ psql -w -X -d postgres -tAc "select shobj_description(oid, 'pg_database') from pg_database where datname = 'notes'"
the notes database
```

The locale provider has its own pair of options, and the measurement is
worth taking because the clause names are not the option names.

```console runnable
$ createdb -e -T template0 --locale-provider=builtin --builtin-locale=C b1; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE b1 TEMPLATE template0 BUILTIN_LOCALE 'C' LOCALE_PROVIDER builtin;
exit 0
```

```console runnable
$ psql -w -X -d postgres -tAc "select datlocprovider, datlocale from pg_database where datname = 'b1'"
b|C
```

The provider column is a single letter, b for the builtin provider, and the
locale column holds the name the clause asked for. The module on
[[localization]] is where the three providers and their differences live.

A database can be given a default tablespace, and the option for it is a
capital D, which is the one option letter in this lesson that is easy to
misremember as something to do with a directory.

```console runnable
$ createdb -e -D lab1 spaced; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE spaced TABLESPACE lab1;
exit 0
```

```console runnable
$ psql -w -X -d postgres -tAc "select t.spcname from pg_database d join pg_tablespace t on t.oid = d.dattablespace where d.datname = 'spaced'"
lab1
```

## What a new database starts with

CREATE DATABASE copies a template, and the default template is template1,
which means anything in template1 is in every new database. The lab's
template1 has a table in it.

```console runnable
$ createdb fromt1; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -tAc "select count(*) from pg_tables where tablename = 'seeded'" -d fromt1
1
```

Asking for template0 instead gives the empty one, which is what the earlier
reading did.

```console runnable
$ psql -w -X -tAc "select count(*) from pg_tables where tablename = 'seeded'" -d b1
0
```

That is not a fact about createdb at all, it is a fact about CREATE DATABASE,
and it is in the module on [[databases-and-tablespaces]] with the rest of
what a template is. It arrives here because the program's default is the
statement's default, which is the general rule for all four of them.

## When it refuses

A database that already exists is the server's error, printed with the
program's name in front of it and an exit status of one.

```console runnable
$ createdb shop; echo "exit $?"
createdb: error: database creation failed: ERROR:  database "shop" already exists
exit 1
```

A template that does not exist is the same shape, because it is the same
statement failing in the server.

```console runnable
$ createdb -T nosuch odd; echo "exit $?"
createdb: error: database creation failed: ERROR:  template database "nosuch" does not exist
exit 1
```

A server that is not there is a different kind of failure, since no statement
was sent at all, and the message is the client library's rather than the
server's. The status is still one, which is worth noticing if you have just
come from the module on [[psql-in-depth]], where psql exits two when it
cannot connect and one when a statement fails. These four programs make no
such distinction and exit one for everything.

```console runnable
$ createdb -p 5999 nowhere; echo "exit $?"
createdb: error: connection to server on socket "/home/learner/lab/cf/.s.PGSQL.5999" failed: No such file or directory
	Is the server running locally and accepting connections on that socket?
exit 1
```

An option the program does not know is caught before any of that, and the
message names the real binary behind the wrapper on the path.

```console runnable
$ createdb --nosuch x; echo "exit $?"
/usr/lib/postgresql/18/bin/createdb: unrecognized option '--nosuch'
createdb: hint: Try "createdb --help" for more information.
exit 1
```

A role with no CREATEDB attribute is refused by the server with no mention
of createdb anywhere in it.

```console runnable
$ psql -w -X -d postgres -q -c "create role plain login"
```

```console runnable
$ createdb -U plain junk; echo "exit $?"
createdb: error: database creation failed: ERROR:  permission denied to create database
exit 1
```

Give a role the attribute and the same command works. The attribute options
of createuser are the next section but one; the point here is only that the
privilege question is entirely the server's, and the module on
[[roles-and-security]] is where the attributes themselves are.

```console runnable
$ createuser -e -d maker; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE maker NOSUPERUSER CREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS;
exit 0
```

```console runnable
$ createdb -U maker -e theirs; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE theirs;
exit 0
```

```console runnable
$ psql -w -X -d postgres -tAc "select pg_get_userbyid(datdba) from pg_database where datname = 'theirs'"
maker
```

The new database is owned by the role that created it, which is CREATE
DATABASE's rule and not the program's.

## Where the name comes from

None of the four programs requires a name. Leaving it out is not an error,
and what happens instead is a rule it is better to know than to discover.
For createdb the name of the database to create is the default database
name, which is the value of the environment variable that names a database
if it is set.

```console runnable
$ PGDATABASE=fromenv createdb -e; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE fromenv;
exit 0
```

With nothing set it is the name of the operating system user, which is also
the default role name, which is why this is almost never what anybody
wanted.

```console runnable
$ createdb -e; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE learner;
exit 0
```

```console runnable
$ psql -w -X -d postgres -tAc "select datname from pg_database where datname = 'learner'"
learner
```

createuser does the same thing with a role name, which in a script that
forgot an argument means an attempt to recreate the role you are connected
as.

```console runnable
$ createuser; echo "exit $?"
createuser: error: creation of new role failed: ERROR:  role "learner" already exists
exit 1
```

The lesson there is that a missing argument in a loop is silent in these
programs rather than an error, so a script that builds names from a variable
should test the variable rather than trust the program to complain.

## The database it connects to

A program that creates a database has to connect to some other database
first, and a program that drops one has to connect to something that is not
being dropped. The database they use is the maintenance database, and it is
postgres by default, which the log line above already showed. The option
that names a different one is spelled with two words and exists for exactly
two situations, and the first of them is dropping the default maintenance
database itself.

```console runnable
$ dropdb --maintenance-db=template1 postgres; echo "exit $?"
exit 0
```

With postgres gone, the next createdb still works, because the programs try
postgres first and fall back to template1.

```console runnable
$ createdb -e afterwards; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE afterwards;
exit 0
```

```console runnable
$ grep "connection authorized" p.log | tail -1
[learner@template1] LOG:  connection authorized: user=learner database=template1 application_name=createdb
```

The log names template1 that time, with no error anywhere, which is a
fallback worth knowing about because it is also a trap: a cluster whose
template1 has been given a table, a search path or a startup setting is a
cluster where that fallback connection is not the plain connection you
imagine. The second situation for the option is a cluster where the role
running the script may not connect to postgres at all, which the module on
[[client-authentication]] covers from the other side.

Putting the default maintenance database back is the same program again,
pointed at template1 for one run.

```console runnable
$ createdb --maintenance-db=template1 -e postgres; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE postgres;
exit 0
```

## Dropping a database

dropdb is the same program the other way round, and its echo option prints
one statement.

```console runnable
$ dropdb -e notes; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
DROP DATABASE notes;
exit 0
```

A database that is not there is an error with the status of one, exactly like
createdb's.

```console runnable
$ dropdb notes; echo "exit $?"
dropdb: error: database removal failed: ERROR:  database "notes" does not exist
exit 1
```

The option that makes it survive that is the one spelled like the SQL clause
it adds, and it turns the error into a notice from the server and the status
into zero. Notice that the notice arrives before the echoed statements,
because the echo is printed by the program as it sends each statement while
the notice comes back from the server during the first one.

```console runnable
$ dropdb -e --if-exists notes; echo "exit $?"
NOTICE:  database "notes" does not exist, skipping
SELECT pg_catalog.set_config('search_path', '', false);
DROP DATABASE IF EXISTS notes;
exit 0
```

That option is the whole reason these programs are pleasant in a script. A
setup script that must work on a machine where it has already run once wants
exactly this and nothing more.

A database with a session connected to it cannot be dropped, which is the
server's rule and the most common reason a teardown script fails.

```console runnable
$ psql -w -X -q -d warm -c "select pg_sleep(60)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ until psql -w -X -d postgres -tAc "select count(*) from pg_stat_activity where datname = 'warm'" | grep -q '^1$'; do sleep 1; done
```

```console runnable
$ dropdb warm; echo "exit $?"
dropdb: error: database removal failed: ERROR:  database "warm" is being accessed by other users
DETAIL:  There is 1 other session using the database.
exit 1
```

The detail line counts the sessions, and the fix is the option that sends
the clause that terminates them.

```console runnable
$ dropdb -e --force warm; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
DROP DATABASE warm WITH (FORCE);
exit 0
```

Which is the same clause the module on [[databases-and-tablespaces]] covers,
with the same caveat: the sessions it terminates are killed, not asked, so a
transaction in flight is rolled back.

A template database refuses to be dropped while it is marked as a template,
and the message says so rather than talking about connections.

```console runnable
$ dropdb template1; echo "exit $?"
dropdb: error: database removal failed: ERROR:  cannot drop a template database
exit 1
```

## The question it can ask

dropdb has an interactive option that asks before it acts, and the
measurement is in two halves because the two halves go to different streams.
What it prints on standard output is a line naming what is about to go.

```console runnable
$ printf '%s\n' "y" | dropdb -i -e spaced 2> /dev/null; echo "exit $?"
Database "spaced" will be permanently removed.
SELECT pg_catalog.set_config('search_path', '', false);
DROP DATABASE spaced;
exit 0
```

What it prints on standard error is the question, with no newline after it,
which is why the exit line in the next reading is on the same line as the
question.

```console runnable
$ printf '%s\n' "n" | dropdb -i b1 2>&1 1> /dev/null; echo "exit $?"
Are you sure? (y/n) exit 0
```

Answering anything but yes exits zero with the database still there, which
is the trap in the whole section: a script that uses the interactive option
and checks only the status cannot tell a refusal from a drop.

```console runnable
$ psql -w -X -d postgres -tAc "select count(*) from pg_database where datname = 'b1'"
1
```

That answer reached the program through a pipe only because there is no
terminal anywhere in this probe. With a terminal present the question is
read from the terminal rather than from standard input, so a pipe is
ignored and the program waits for a keystroke that a script is never going
to provide. The way to answer it from a script that might be run at a
prompt is to put the program in a session of its own, which leaves it with
no terminal to read and sends it back to standard input.

```console runnable
$ printf '%s\n' "n" | setsid dropdb -i b1 2>&1 1> /dev/null; echo "exit $?"
Are you sure? (y/n) exit 0
```

Which is the same reading as before, and it is the form the practical task
below uses for exactly that reason.

## createuser spells everything out

createuser is the one that looks least like its SQL, because it never omits
an attribute. Every run names all seven of the attributes CREATE ROLE can
set, with the defaults written out as the negative form.

```console runnable
$ createuser -e app1; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE app1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS;
exit 0
```

Which means the echo of a createuser is a complete statement of what the
role is, and reading it is the fastest way to answer the question of what a
role created this way can do. The attribute options are mostly single
letters and each one flips one word in that list.

```console runnable
$ createuser -e -s -d -r -c 5 --valid-until 2027-01-01 boss; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE boss SUPERUSER CREATEDB CREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5 VALID UNTIL '2027-01-01';
exit 0
```

Four options changed five words there: the superuser, createdb and createrole
options flipped their three, the connection limit option added a clause, and
the valid-until option added another with its argument quoted as a literal.

The login attribute has its own pair of options and turning it off is how a
group role is made, since a role nobody logs in as is what a group is in
Postgres.

```console runnable
$ createuser -e --no-login grp1; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE grp1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT NOLOGIN NOREPLICATION NOBYPASSRLS;
exit 0
```

Membership has three options and they are not three spellings of one thing.
The first puts the new role into an existing role.

```console runnable
$ createuser -e -g grp1 member1; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE member1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS IN ROLE grp1;
exit 0
```

The second puts an existing role into the new one, which is the direction
people most often get backwards.

```console runnable
$ createuser -e -m grp1 lead1; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE lead1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS ROLE grp1;
exit 0
```

The third grants an existing role admin on the new one, which is the right
of granting membership in it to somebody else.

```console runnable
$ createuser -e -a learner adm1; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE adm1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS ADMIN learner;
exit 0
```

The attributes read back out of the catalog, where the connection limit of
minus one means no limit and an empty expiry means none.

```console runnable
$ psql -w -X -d postgres -tAc "select rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolconnlimit, coalesce(rolvaliduntil::text, '') from pg_roles where rolname in ('app1', 'boss', 'grp1', 'member1') order by 1"
app1|t|f|f|f|-1|
boss|t|t|t|t|5|2027-01-01 00:00:00+00
grp1|f|f|f|f|-1|
member1|t|f|f|f|-1|
```

And the memberships read back out of the membership catalog, which has one
row per grant with the role, the member, who granted it and whether the
admin option came with it.

```console runnable
$ psql -w -X -d postgres -tAc "select r.rolname as role, m.rolname as member, g.rolname as grantor, x.admin_option from pg_auth_members x join pg_roles r on r.oid = x.roleid join pg_roles m on m.oid = x.member join pg_roles g on g.oid = x.grantor where r.rolname in ('grp1', 'lead1', 'adm1') order by 1, 2"
adm1|learner|learner|t
grp1|member1|learner|f
lead1|grp1|learner|f
```

Three rows for three options, in three different arrangements, with the
admin option true only on the one that asked for it. The module on
[[roles-and-security]] has the whole of what a membership means.

A role that already exists is an error with the status of one, and there is
an if-exists option on the drop side but none on the create side, so a
script that creates roles idempotently has to swallow the error itself or
ask the catalog first.

```console runnable
$ createuser app1; echo "exit $?"
createuser: error: creation of new role failed: ERROR:  role "app1" already exists
exit 1
```

## The questions createuser can ask

createuser has an interactive option too, and it asks more than dropdb does.
Answering its questions from a pipe is how the readings below were taken,
which works here only because there is no terminal anywhere in this probe.
At a prompt the questions are read from the terminal exactly as dropdb's
question was, so a script that drives this option has to detach the program
from the terminal the same way.

```console runnable
$ printf '%s\n' "ask1" "n" "n" "n" | createuser --interactive -e 2> /dev/null; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE ask1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS;
exit 0
```

The role name came from the first answer, because the option makes the
missing argument a question instead of a default. The three answers after it
were no, and the statement shows the three attributes they were about.

The questions themselves go to standard error, which is why they were
invisible in the reading above, and reading them in order explains the shape
of the answers.

```console runnable
$ printf '%s\n' "ask2" "n" "n" "n" | createuser --interactive 2>&1 1> /dev/null; echo "exit $?"
Enter name of role to add: Shall the new role be a superuser? (y/n) Shall the new role be allowed to create databases? (y/n) Shall the new role be allowed to create more new roles? (y/n) exit 0
```

Four questions, each ending in a space with no newline, which is why they
come out as one line. The order is the name, then superuser, then createdb,
then createrole.

Answering yes to the first attribute question stops the other two, because a
superuser has every attribute anyway and asking would be pointless.

```console runnable
$ printf '%s\n' "ask3" "y" | createuser --interactive -e 2> /dev/null; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE ask3 SUPERUSER CREATEDB CREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS;
exit 0
```

The password option is the last of the useful ones, and it is the reason to
prefer createuser over typing the statement in some scripts, because it reads
the password twice without echoing it and sends the server a hashed verifier
rather than the password itself. The prompts, like the interactive ones, are
on standard error; the verifier is masked in the reading because a verifier
is a secret even in a lab.

```console runnable
$ printf '%s\n' "labpass" "labpass" | createuser -P -e pw3 2>&1 | sed -E "s/PASSWORD '[^']*'/PASSWORD '<the verifier>'/"; echo "exit $?"
Enter password for new role: 
Enter it again: 
SELECT pg_catalog.set_config('search_path', '', false);
CREATE ROLE pw3 PASSWORD '<the verifier>' NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS;
exit 0
```

What the server was sent carries that verifier in the statement, and because
this cluster logs every statement, the verifier is now in the log file.

```console runnable
$ grep "statement: CREATE ROLE pw3" p.log | sed -E "s/PASSWORD '[^']*'/PASSWORD '<the verifier>'/"
[learner@postgres] LOG:  statement: CREATE ROLE pw3 PASSWORD '<the verifier>' NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS;
```

That is the one thing to think about before using the option on a real
cluster: a hashed verifier is not a password, but it is enough to
authenticate with, and a cluster logging all statements writes it to a file
that is often less protected than the one holding the hash. The module on
[[roles-and-security]] has the alternative, which is to set the password in
a session with statement logging off, or with the client hashing it first.

## Dropping a role

dropuser is the shortest of the four, with one statement and the same
if-exists option.

```console runnable
$ dropuser -e member1; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
DROP ROLE member1;
exit 0
```

```console runnable
$ dropuser member1; echo "exit $?"
dropuser: error: removal of role "member1" failed: ERROR:  role "member1" does not exist
exit 1
```

```console runnable
$ dropuser -e --if-exists member1; echo "exit $?"
NOTICE:  role "member1" does not exist, skipping
SELECT pg_catalog.set_config('search_path', '', false);
DROP ROLE IF EXISTS member1;
exit 0
```

A role that owns something cannot be dropped, and the detail line names the
first thing it owns, one at a time, so a role owning twenty objects takes
twenty readings or one of the SQL statements that reassign and drop in bulk.

```console runnable
$ psql -w -X -d postgres -q -c "create schema s1 authorization app1"
```

```console runnable
$ dropuser app1; echo "exit $?"
dropuser: error: removal of role "app1" failed: ERROR:  role "app1" cannot be dropped because some objects depend on it
DETAIL:  owner of schema s1
exit 1
```

Those two statements are in the module on [[roles-and-security]]; neither of
them has a program of its own here, and that is the honest limit of these
four: they do the one-statement jobs and nothing else.

## Why not just psql

Everything above can be done by psql with a statement, and sometimes that is
the better answer. The case for the programs is the pair of lines that make a
script re-runnable with no SQL in them at all.

```console runnable
$ dropdb --if-exists shop > /dev/null && createdb shop && echo "both ran"; echo "exit $?"
both ran
exit 0
```

The case against them is that they can only send one statement, so anything
conditional, anything in a transaction, and anything that reads a catalog
first is psql's job. And psql's status is just as usable for a create: a
statement that fails exits one from psql too.

```console runnable
$ psql -w -X -d postgres -c "create database viapsql"; echo "exit $?"
CREATE DATABASE
exit 0
```

```console runnable
$ psql -w -X -d postgres -c "create database viapsql"; echo "exit $?"
ERROR:  database "viapsql" already exists
exit 1
```

The difference that matters in a script is not the status, it is the
quoting. A database name in createdb is an argument, where a database name in
psql is inside a SQL string inside a shell string, which is two levels of
quoting to get right and the reason generated SQL has its own lesson in the
module on [[psql-in-depth]].

## The same job in MySQL

MySQL has one program for this and it covers half the job. The
administration client has a create command and a drop command, each taking a
database name, and neither has anything to do with accounts.

```console runnable
$ mysqladmin --help | sed -n '/^  create /p;/^  drop /p'
  create databasename	Create a new database
  drop databasename	Delete a database and all its tables
```

Creating is silent and exits zero.

```console runnable
$ mysqladmin create shopcf; echo "exit $?"
exit 0
```

A second create is the server's error with the status of one, as it is in
Postgres, and the message is the client's wrapper around it.

```console runnable
$ mysqladmin create shopcf; echo "exit $?"
mysqladmin: CREATE DATABASE failed; error: 'Can't create database 'shopcf'; database exists'
exit 1
```

Dropping asks first, and the question is the difference worth measuring,
because the program warns rather than echoes. With nothing on standard input
it reads an end of file, treats that as no, says so, and exits one.

```console runnable
$ mysqladmin drop shopcf < /dev/null; echo "exit $?"
Dropping the database is potentially a very bad thing to do.
Any data stored in the database will be destroyed.

Do you really want to drop the 'shopcf' database [y/N] 
OK, aborting database drop!
exit 1
```

```console runnable
$ mysql -NB -e "show databases like 'shopcf'"
shopcf
```

The force option is what a script uses, and it reports what it did.

```console runnable
$ mysqladmin -f drop shopcf; echo "exit $?"
Database "shopcf" dropped
exit 0
```

There is no program for accounts at all. The one that used to exist in older
distributions is not installed here, and the current answer is a statement in
the client.

```console runnable
$ ls /usr/bin/mysql_setpermission; echo "exit $?"
ls: cannot access '/usr/bin/mysql_setpermission': No such file or directory
exit 2
```

```console runnable
$ mysql -e "create user cfuser@localhost"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -NB -e "select user, host from mysql.user where user = 'cfuser'"
cfuser	localhost
```

So the comparison in one line is that MySQL has the two database programs and
no account programs, and Postgres has both pairs. The other half of it is
that mysqladmin create prints nothing and has no echo option, so there is no
way to see the statement it sends, which for a program this thin matters less
than it would for createdb with its dozen clauses.

## And in SQLite

SQLite has none of these programs and cannot have them, because a database
is a file and a role does not exist. Asking the shell for a query against a
path that does not exist creates nothing at all.

```console runnable
$ sqlite3 s1.db "select 1"; stat -c '%n %s' s1.db
1
s1.db 0
```

The file appears when something is written to it, and the first write is a
page.

```console runnable
$ sqlite3 s1.db "create table t (a int)"; stat -c '%n %s' s1.db
s1.db 8192
```

Which means the SQLite equivalent of createdb is the first statement that
writes, and the equivalent of dropdb is removing a file. Even the shell's
command that lists the attached databases leaves the file empty, since
listing is not writing.

```console runnable
$ sqlite3 s2.db ".databases"; stat -c '%n %s' s2.db
main: /home/learner/lab/cf/s2.db r/w
s2.db 0
```

And there is nothing to create an account with, because there are no
accounts: the file's permissions are the whole of the access control, and
the word is not even in the grammar.

```console runnable
$ sqlite3 s1.db "create user bob"; echo "exit $?"
Error: in prepare, near "user": syntax error
  create user bob
         ^--- error here
exit 1
```

The three engines line up as a spectrum of how much of this is the
distribution's job. Postgres ships four programs that send one statement
each, MySQL ships two commands of one program for the database half and
leaves accounts to SQL, and SQLite ships nothing because the operating
system already has the two commands it would need, which are touch and rm.

## What to remember

Each of createdb, dropdb, createuser and dropuser connects, sends one
statement, and exits, so every option is a clause of CREATE DATABASE, DROP
DATABASE, CREATE ROLE or DROP ROLE and every refusal is the server's.

The echo option prints each statement before it is sent, and it prints two
for every run, since all four programs first reset the search path on their
own connection.

A second argument to createdb is a comment and becomes a COMMENT ON DATABASE
statement sent separately, which means it can fail on its own after the
database exists.

createdb with no name creates a database named after the database
environment variable if it is set and after the operating system user
otherwise, and createuser with no name does the same with the role, so a
missing argument is silent rather than an error.

The programs connect to the maintenance database, which is postgres by
default with template1 as a silent fallback, and the option that names a
different one is needed for dropping postgres itself and for a cluster where
postgres cannot be connected to.

A new database copies template1 unless another template is named, so
anything sitting in template1 is in every database createdb makes.

Every one of the four exits one on any failure, whether the server refused
the statement or no connection could be made, unlike psql which separates
the two.

The if-exists option on the two drop programs turns a missing object into a
notice and the status into zero, and there is no such option on the create
side.

Dropping a database with a session connected to it fails with a detail line
counting the sessions, and the force option sends the clause that terminates
them rather than waiting for them.

The interactive option on dropdb prints its question on standard error and
exits zero whether the answer was yes or no, so a script that uses it cannot
tell a drop from a refusal by the status.

createuser always writes out all seven role attributes in the statement it
sends, with the defaults as their negative forms, so its echo is a complete
description of the role.

The three membership options are different directions, one putting the new
role into an existing role, one putting an existing role into the new one,
and one granting an existing role admin on the new one.

The password option prompts twice without echoing and sends a hashed
verifier, which a cluster logging all statements then writes into its log
file.

A role that owns an object cannot be dropped, and the detail line names one
owned object at a time, so bulk cases want the SQL statements that reassign
and drop instead.

MySQL has create and drop commands in its administration client and no
program for accounts, its drop asks first and exits one when the answer is
no, and its force option is what a script uses.

SQLite has none of this because a database is a file that appears on the
first write and a role does not exist at all.

```quiz
id: cf-q1
question: A run of createdb with the echo option prints two statements rather than one. Why?
options:
  - text: Because every one of these programs resets the search path on its own connection before doing the work it was asked for
    correct: true
    explain: The first statement is a call that sets the search path to the empty string, which all four programs send so that no schema on the path can shadow a catalog name, and the second is the statement you asked for.
  - text: Because createdb always sends a comment statement as well
    why: A comment statement is sent only when a second argument was given, and then there are three.
  - text: Because the program sends the statement once to check it and once to run it
    why: Nothing is checked in advance. There is one CREATE DATABASE and the server either accepts it or does not.
  - text: Because the echo option prints each statement before sending it and again afterwards
    why: Each statement is printed once, immediately before it is sent.
```

```quiz
id: cf-q2
question: createdb has to be connected to a database in order to send CREATE DATABASE. Which one does it use?
options:
  - text: The maintenance database, which is postgres by default and template1 when postgres cannot be connected to
    correct: true
    explain: The fallback is silent, so a cluster whose template1 has been customised is a cluster where that fallback connection is not a plain one, and the option spelled with two words names a different maintenance database.
  - text: The database it is about to create, as soon as the statement has succeeded
    why: The connection has to exist before the statement is sent, and at that point the new database does not.
  - text: template1, since that is the template being copied
    why: template1 is the fallback rather than the default, and the template being copied has nothing to do with where the statement is sent from.
  - text: No database at all, because CREATE DATABASE is a cluster level statement
    why: Every statement runs in a session and every session is connected to one database, whatever the statement operates on.
```

```quiz
id: cf-q3
question: What is the second argument in a createdb run that was given a database name and then a quoted string?
options:
  - text: A comment, which becomes a COMMENT ON DATABASE statement sent after the create
    correct: true
    explain: The two statements are sent separately and not in a transaction, so the database can exist while the comment failed, and the comment is read back with the function for a shared object description.
  - text: A second database with that name
    why: Only the first argument is a name. A second one is a comment.
  - text: The owner of the new database
    why: The owner has an option of its own, which becomes an OWNER clause in the same statement.
  - text: The template to copy
    why: The template has an option of its own, which becomes a TEMPLATE clause in the same statement.
```

```quiz
id: cf-q4
question: A setup script runs createdb with no name because the shell variable holding the name was empty. What happens?
options:
  - text: A database is created, named from the database environment variable if it is set and from the operating system user otherwise
    correct: true
    explain: A missing name is not an error in any of these four programs, which is why a script building names from a variable should test the variable rather than wait for the program to complain.
  - text: The program reports a missing argument and exits one
    why: There is no required argument. The name has a default and the default is used in silence.
  - text: Nothing is created and the program exits zero
    why: Something is created, which is worse than nothing, because it has a name nobody chose.
  - text: The program asks for a name
    why: It asks only with the interactive option, and then only createuser does.
```

```quiz
id: cf-q5
question: A script runs dropdb against a port where no server is listening. What status does it get?
options:
  - text: One, which is the status every failure in these four programs gives
    correct: true
    explain: The message comes from the client library rather than the server because no statement was sent, but the status is the same one a refused statement gives, so a script cannot tell the two apart from the status alone.
  - text: Two, the way psql separates a connection failure from a statement failure
    why: psql does make that distinction. These four programs do not and exit one for everything.
  - text: Zero, since no statement was refused
    why: Failing to connect is a failure of the whole job, and the program says so.
  - text: A status of 127, which is what a missing program gives
    why: The program ran. It was the connection that did not happen.
```

```quiz
id: cf-q6
question: A teardown script uses the interactive option of dropdb and the answer given was no. What does the script see?
options:
  - text: A status of zero with the database still there
    correct: true
    explain: That is the trap in the option, since the same zero comes back whether the database was dropped or spared, so a script that checks only the status has to count the database in the catalog to know what happened.
  - text: A status of one, because nothing was dropped
    why: Nothing failed either. The program asked, was told no, and stopped, which it treats as success.
  - text: A status of two, as for a cancelled operation
    why: There is no such status here. Every success is zero and every failure is one.
  - text: The database dropped anyway, because the question is only informational
    why: The answer is acted on. Only the status fails to reflect it.
```

```quiz
id: cf-q7
question: createuser is given the membership option spelled with a lower case m, naming an existing role, and then the name of a new role. What does the statement do?
options:
  - text: It makes the existing role a member of the new one
    correct: true
    explain: That option becomes a ROLE clause, which lists roles to be added as members of the role being created, and it is the direction people most often get backwards.
  - text: It makes the new role a member of the existing one
    why: That is the other option, spelled with a g, which becomes an IN ROLE clause.
  - text: It grants the existing role admin on the new one
    why: That is the third option, spelled with an a, which becomes an ADMIN clause.
  - text: It copies the attributes of the existing role onto the new one
    why: No option copies attributes. Every attribute is written out in the statement from the options given or their defaults.
```

```quiz
id: cf-q8
question: createuser is run with the password option against a cluster that logs every statement. Where does the verifier end up?
options:
  - text: In the server log, because the statement that carries it is logged in full
    correct: true
    explain: The program hashes the password and sends a verifier rather than the password, which is the reason to use the option, but the verifier is in the statement and the statement is logged, and a verifier is enough to authenticate with.
  - text: Nowhere, since the program keeps the whole statement out of the log
    why: The program has no say in what the server logs. It sends an ordinary statement.
  - text: Nowhere, since hashing it means nothing sensitive reaches the server
    why: The verifier is exactly what reaches the server, and it has to, because that is what the server stores.
  - text: On the terminal, because the password is echoed as it is typed
    why: The prompts are read without echo, which is the other half of why the option exists.
```

```quiz
id: cf-q9
question: A script runs the MySQL administration client to drop a database, without the force option and with nothing on its standard input. What happens?
options:
  - text: It reads the end of file as a no, prints that it is aborting, and exits one
    correct: true
    explain: That is why a script uses the force option, which drops the database and prints a line naming it, and it is also why the status is worth checking rather than the output.
  - text: It aborts and exits zero, the way dropdb does when it is answered no
    why: The two programs differ here. The MySQL one treats the abort as a failure.
  - text: It drops the database, because the question is only asked when there is a terminal
    why: The question is asked either way and the answer is read from standard input, whatever that happens to be.
  - text: It waits for an answer until something arrives
    why: There is nothing to wait for once standard input is at its end.
```

```task
id: cf-what
title: What the program sends
folder: /home/learner/lab/cf-what
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cf-what
  rm -f /home/learner/lab/cf-what/echo.txt /home/learner/lab/cf-what/where.txt /home/learner/lab/cf-what/names.txt /home/learner/lab/cf-what/fail.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6073 whose socket lives in the task folder, logging every authorised connection with a prefix that names the role and the database.

  Then produce four files:

  1. `echo.txt` -- the statements three createdb runs send, one plain, one given an owner and a template and an encoding and a locale, and one given a comment
  2. `where.txt` -- the authorised connection line a createdb run leaves in the log, once while the default maintenance database exists and once after it has been dropped
  3. `names.txt` -- the create statement a createdb with no name argument sends, once with the database environment variable set to fromenv and once with nothing set
  4. `fail.txt` -- the exit status of four failures, each on its own line behind a label, which are a database that already exists, a template that does not exist, a port with no server on it, and an option the program does not know
hints:
  - 'The echo option prints every statement the program sends, and there are two for every run, so the file holds more lines than there were commands.'
  - 'Set the connection logging to the value that reports authorisations and the line prefix to a role and a database in square brackets, then read the last matching line out of the log file.'
  - 'Dropping the default maintenance database needs the option that names a different one, and the next createdb then falls back on its own with nothing said about it.'
  - 'All four failures give the same status, so label each line to tell them apart, and remember that a status taken through a pipe is the status of the last program in the pipe.'
solution: |
  cd /home/learner/lab/cf-what
  rm -f echo.txt where.txt names.txt fail.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6073" "unix_socket_directories = '/home/learner/lab/cf-what'" "listen_addresses = ''" "log_connections = 'authorization'" "log_line_prefix = '[%u@%d] '" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/cf-what
  export PGPORT=6073
  createdb -e plain > echo.txt 2>&1
  createdb -e -O learner -T template0 -E UTF8 --locale=C warm >> echo.txt 2>&1
  createdb -e noted "a note" >> echo.txt 2>&1
  grep "connection authorized" p.log | tail -1 > where.txt
  dropdb --maintenance-db=template1 postgres
  createdb after
  grep "connection authorized" p.log | tail -1 >> where.txt
  PGDATABASE=fromenv createdb -e | grep "^CREATE" > names.txt
  createdb -e | grep "^CREATE" >> names.txt
  createdb plain > /dev/null 2>&1; echo "exists $?" > fail.txt
  createdb -T nosuch odd > /dev/null 2>&1; echo "template $?" >> fail.txt
  createdb -p 5999 nowhere > /dev/null 2>&1; echo "noserver $?" >> fail.txt
  createdb --nosuch x > /dev/null 2>&1; echo "option $?" >> fail.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "Two statements a run, and a comment is a third"
    run: cd /home/learner/lab/cf-what && test -s echo.txt && cat echo.txt
    expect: |
      SELECT pg_catalog.set_config('search_path', '', false);
      CREATE DATABASE plain;
      SELECT pg_catalog.set_config('search_path', '', false);
      CREATE DATABASE warm OWNER learner ENCODING 'UTF8' TEMPLATE template0 LOCALE 'C';
      SELECT pg_catalog.set_config('search_path', '', false);
      CREATE DATABASE noted;
      COMMENT ON DATABASE noted IS 'a note';
  - name: "The maintenance database, and the fallback when it is gone"
    run: cd /home/learner/lab/cf-what && test -s where.txt && cat where.txt
    expect: |
      [learner@postgres] LOG:  connection authorized: user=learner database=postgres application_name=createdb
      [learner@template1] LOG:  connection authorized: user=learner database=template1 application_name=createdb
  - name: "A missing name comes from the environment or the user"
    run: cd /home/learner/lab/cf-what && test -s names.txt && cat names.txt
    expect: |
      CREATE DATABASE fromenv;
      CREATE DATABASE learner;
  - name: "Every failure exits one"
    run: cd /home/learner/lab/cf-what && test -s fail.txt && cat fail.txt
    expect: |
      exists 1
      template 1
      noserver 1
      option 1
```

```task
id: cf-drop
title: Dropping a database
folder: /home/learner/lab/cf-drop
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cf-drop
  rm -f /home/learner/lab/cf-drop/ifex.txt /home/learner/lab/cf-drop/busy.txt /home/learner/lab/cf-drop/ask.txt /home/learner/lab/cf-drop/tmpl.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6074 whose socket lives in the task folder, with a database called warm and a database called keep in it.

  Then produce four files:

  1. `ifex.txt` -- a dropdb of a database that is not there with its exit status, then the same drop with the option that tolerates it, echoed, with its status
  2. `busy.txt` -- the refusal a drop gets while one session is connected, with its detail line and its exit status, and then the statement the forcing option sends
  3. `ask.txt` -- the line the interactive option prints on standard output when the answer is no, the question it prints on standard error with its trailing space removed, and the number of databases called keep that are left
  4. `tmpl.txt` -- the refusal dropping a template database gives, with its exit status
hints:
  - 'Open the session that blocks the drop in the background and wait for it to appear in the activity view rather than sleeping for a guessed number of seconds.'
  - 'The if-exists option turns the error into a notice from the server and the status into zero, and the notice arrives in front of the echoed statements because it comes back from the server during the first of them.'
  - 'The question is read from the terminal when there is one, so the answer only arrives through a pipe if the program is put in a session of its own, and the question has no newline after it, so strip the trailing space and add the newline yourself before anything else is appended.'
  - 'Answering no exits zero, so the only way to show the database survived is to count it in the catalog.'
solution: |
  cd /home/learner/lab/cf-drop
  rm -f ifex.txt busy.txt ask.txt tmpl.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6074" "unix_socket_directories = '/home/learner/lab/cf-drop'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/cf-drop
  export PGPORT=6074
  createdb warm
  createdb keep
  dropdb missing > ifex.txt 2>&1; echo "exit $?" >> ifex.txt
  dropdb -e --if-exists missing >> ifex.txt 2>&1; echo "exit $?" >> ifex.txt
  psql -w -X -q -d warm -c "select pg_sleep(60)" > /dev/null 2>&1 &
  until psql -w -X -d postgres -tAc "select count(*) from pg_stat_activity where datname = 'warm'" | grep -q '^1$'; do sleep 1; done
  dropdb warm > busy.txt 2>&1; echo "exit $?" >> busy.txt
  dropdb -e --force warm | grep "^DROP" >> busy.txt
  printf '%s\n' "n" | setsid dropdb -i keep > ask.txt 2> /dev/null
  printf '%s\n' "n" | setsid dropdb -i keep 2>&1 1> /dev/null | sed -E 's/ $//' >> ask.txt
  echo "" >> ask.txt
  psql -w -X -d postgres -tAc "select count(*) from pg_database where datname = 'keep'" >> ask.txt
  dropdb template1 > tmpl.txt 2>&1; echo "exit $?" >> tmpl.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "A missing database is an error until the option tolerates it"
    run: cd /home/learner/lab/cf-drop && test -s ifex.txt && cat ifex.txt
    expect: |
      dropdb: error: database removal failed: ERROR:  database "missing" does not exist
      exit 1
      NOTICE:  database "missing" does not exist, skipping
      SELECT pg_catalog.set_config('search_path', '', false);
      DROP DATABASE IF EXISTS missing;
      exit 0
  - name: "One session blocks the drop and the forcing option sends a clause"
    run: cd /home/learner/lab/cf-drop && test -s busy.txt && cat busy.txt
    expect: |
      dropdb: error: database removal failed: ERROR:  database "warm" is being accessed by other users
      DETAIL:  There is 1 other session using the database.
      exit 1
      DROP DATABASE warm WITH (FORCE);
  - name: "The question and the answer leave the database in place"
    run: cd /home/learner/lab/cf-drop && test -s ask.txt && cat ask.txt
    expect: |
      Database "keep" will be permanently removed.
      Are you sure? (y/n)
      1
  - name: "A template database refuses for a reason of its own"
    run: cd /home/learner/lab/cf-drop && test -s tmpl.txt && cat tmpl.txt
    expect: |
      dropdb: error: database removal failed: ERROR:  cannot drop a template database
      exit 1
```

```task
id: cf-roles
title: Roles from the shell
folder: /home/learner/lab/cf-roles
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cf-roles
  rm -f /home/learner/lab/cf-roles/attrs.txt /home/learner/lab/cf-roles/member.txt /home/learner/lab/cf-roles/owned.txt /home/learner/lab/cf-roles/other.txt /home/learner/lab/cf-roles/s.db
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6075 whose socket lives in the task folder, and use the course MySQL server and a SQLite file in the task folder for the last reading.

  Then produce four files:

  1. `attrs.txt` -- the create statement for a plain role and for one given the superuser and createdb and createrole options together with a connection limit of five and an expiry of the first of January 2027, keeping only the lines that start with the word CREATE
  2. `member.txt` -- the create statements for a role with no login and for the three membership options applied to it, again only the lines starting with CREATE, and then the membership rows in the catalog with the role and the member and the admin flag
  3. `owned.txt` -- the refusal dropuser gets for a role that owns a schema with its detail line and its exit status, and then the echoed drop of a role that was never there under the if-exists option with its status
  4. `other.txt` -- seven labelled or quoted readings, which are the status of a MySQL database creation, the last line of a second creation of the same name, the status of a drop with nothing on its standard input, the line a forced drop prints, the status of a test for the account program MySQL does not have, the status of creating an account with a statement instead, and the first line of the error SQLite gives for the same idea
hints:
  - 'The echo option writes out all seven attributes every time, so keeping the lines that start with CREATE gives one line per run.'
  - 'The three membership options go in three different directions, so read the role and the member and the admin flag out of the membership catalog to tell which did which.'
  - 'Drop the MySQL database and the MySQL account at the start of the solution if they are there, so the whole thing can be run twice.'
  - 'A drop in the MySQL client with nothing on standard input reads the end of file as a no and exits one, so take its status with the output thrown away.'
solution: |
  cd /home/learner/lab/cf-roles
  rm -f attrs.txt member.txt owned.txt other.txt s.db p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6075" "unix_socket_directories = '/home/learner/lab/cf-roles'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/cf-roles
  export PGPORT=6075
  createuser -e app1 | grep "^CREATE" > attrs.txt
  createuser -e -s -d -r -c 5 --valid-until 2027-01-01 boss | grep "^CREATE" >> attrs.txt
  createuser -e --no-login grp1 | grep "^CREATE" > member.txt
  createuser -e -g grp1 member1 | grep "^CREATE" >> member.txt
  createuser -e -m grp1 lead1 | grep "^CREATE" >> member.txt
  createuser -e -a learner adm1 | grep "^CREATE" >> member.txt
  psql -w -X -d postgres -tAc "select r.rolname, m.rolname, x.admin_option from pg_auth_members x join pg_roles r on r.oid = x.roleid join pg_roles m on m.oid = x.member where r.rolname in ('grp1', 'lead1', 'adm1') order by 1" >> member.txt
  psql -w -X -d postgres -q -c "create schema s1 authorization app1"
  dropuser app1 > owned.txt 2>&1; echo "exit $?" >> owned.txt
  dropuser -e --if-exists nobody1 >> owned.txt 2>&1; echo "exit $?" >> owned.txt
  mysql -e "drop database if exists shopcf3" > /dev/null 2>&1
  mysql -e "drop user if exists cfx@localhost" > /dev/null 2>&1
  mysqladmin create shopcf3; echo "create $?" > other.txt
  mysqladmin create shopcf3 2>&1 | tail -1 >> other.txt
  mysqladmin drop shopcf3 < /dev/null > /dev/null 2>&1; echo "ask $?" >> other.txt
  mysqladmin -f drop shopcf3 >> other.txt 2>&1
  test -x /usr/bin/mysql_setpermission; echo "program $?" >> other.txt
  mysql -e "create user cfx@localhost" > /dev/null 2>&1; echo "sql $?" >> other.txt
  sqlite3 s.db "create user bob" 2>&1 | head -1 >> other.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "Every attribute is written out, and four options change five words"
    run: cd /home/learner/lab/cf-roles && test -s attrs.txt && cat attrs.txt
    expect: |
      CREATE ROLE app1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS;
      CREATE ROLE boss SUPERUSER CREATEDB CREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5 VALID UNTIL '2027-01-01';
  - name: "Three membership options in three directions"
    run: cd /home/learner/lab/cf-roles && test -s member.txt && cat member.txt
    expect: |
      CREATE ROLE grp1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT NOLOGIN NOREPLICATION NOBYPASSRLS;
      CREATE ROLE member1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS IN ROLE grp1;
      CREATE ROLE lead1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS ROLE grp1;
      CREATE ROLE adm1 NOSUPERUSER NOCREATEDB NOCREATEROLE INHERIT LOGIN NOREPLICATION NOBYPASSRLS ADMIN learner;
      adm1|learner|t
      grp1|member1|f
      lead1|grp1|f
  - name: "An owner cannot be dropped and a missing role can be tolerated"
    run: cd /home/learner/lab/cf-roles && test -s owned.txt && cat owned.txt
    expect: |
      dropuser: error: removal of role "app1" failed: ERROR:  role "app1" cannot be dropped because some objects depend on it
      DETAIL:  owner of schema s1
      exit 1
      NOTICE:  role "nobody1" does not exist, skipping
      SELECT pg_catalog.set_config('search_path', '', false);
      DROP ROLE IF EXISTS nobody1;
      exit 0
  - name: "Two database commands, no account program, and no accounts at all"
    run: cd /home/learner/lab/cf-roles && test -s other.txt && cat other.txt
    expect: |
      create 0
      mysqladmin: CREATE DATABASE failed; error: 'Can't create database 'shopcf3'; database exists'
      ask 1
      Database "shopcf3" dropped
      program 1
      sql 0
      Error: in prepare, near "user": syntax error
```
