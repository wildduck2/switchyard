---
id: copy-from-and-to
title: "COPY FROM and COPY TO"
summary: "COPY is the statement that moves rows between a table and a file, and it is an order of magnitude faster than the inserts you would write by hand. This lesson loads and unloads a table in both directions, finds out whose files the server is actually allowed to touch and why your own home directory is not one of them, reads the text format byte by byte with its tabs and its backslash escapes, collects every refusal a bad line can produce with the line number the server counts to, skips the bad lines on purpose with the options version 17 and 18 added, and ends on the two roles that let somebody who is not a superuser do any of it."
minutes: 50
objectives:
  - Load a file into a table and unload a table into a file with server-side COPY
  - Say which operating system user opens the file, and why a path under your home directory fails
  - Read the default text format - the tab delimiter, the backslash N for null, and the escapes
  - Change the shape of the file with NULL, DELIMITER and HEADER
  - Read the error a bad line gives, with its line and column, and prove the load is all or nothing
  - Recognise the refusals for a short line, a long line and a file that is not there
  - Skip bad rows with ON_ERROR ignore, report them with LOG_VERBOSITY, and bound them with REJECT_LIMIT
  - Name the two roles that let a non-superuser read and write server files, and what works without them
  - Copy the result of a query, a subset of columns, and a filtered subset of lines
  - Archive and delete rows in one statement with a data-modifying CTE inside COPY
  - Use the binary format and recognise the signature and the error when it is missing
  - Load a partitioned table and a table with a generated column
sources:
  - title: "PostgreSQL COPY"
    url: https://www.postgresql.org/docs/18/sql-copy.html
  - title: "PostgreSQL Populating a Database"
    url: https://www.postgresql.org/docs/18/populate.html
resources:
  - kind: reference
    title: "PostgreSQL generated columns"
    url: https://www.postgresql.org/docs/18/ddl-generated-columns.html
  - kind: reference
    title: "PostgreSQL predefined roles"
    url: https://www.postgresql.org/docs/18/predefined-roles.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A million rows arrive as a file and they have to go into a table. You can write a million INSERT
statements, and the database will take them, one parse and one round trip at a time, and you will
wait. Or you can hand the whole file to the server in one statement and let it read the rows
straight into the table with no SQL parsing per row at all. That statement is COPY, and the
difference is not a few percent - it is the difference between a load you watch and a load you miss
because it finished.

COPY goes both ways. COPY FROM reads a file into a table, COPY TO writes a table or a query into a
file. There is only one statement and one set of options for both directions, which is why they
belong in one lesson. The part that catches everybody the first time is not the syntax, it is the
question of who opens the file: the server does, as its own operating system user, on the server's
own filesystem. That single fact explains most of the errors in this lesson, and it is why
[[psql-in-depth]] has a client-side version of the same thing that the next lesson is about.

## Two directions, one statement

A table with four columns, one of them nullable, and three rows.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cp_t, cp_e, cp_e2, cp_h, cp_b, cp_g, cp_p CASCADE" -c "DROP VIEW IF EXISTS cp_v" -c "DROP ROLE IF EXISTS cp_r"
$ mkdir -p /home/learner/lab/cp ; sudo rm -rf /var/lib/postgresql/load ; rm -f /home/learner/lab/cp/*
$ psql -q -c "CREATE TABLE cp_t (id int, name text, amount numeric(10,2), at date)"
$ psql -q -c "INSERT INTO cp_t VALUES (1, 'alpha', 10.50, '2026-01-02'), (2, 'beta', 20.00, '2026-02-03'), (3, NULL, 30.25, NULL)"
```


Nothing surprising yet. The `DROP ... IF EXISTS` line at the top is how every lesson here starts
from a known state, and the two directories are the two places this lesson writes files - one that
belongs to you, one that will belong to the server.

Now a file to load. Four fields on one line, separated by tabs, written with `printf` so the tabs
really are tab characters rather than runs of spaces.

```console runnable
$ printf '4\tdelta\t40.00\t2026-03-04\n' > /home/learner/lab/cp/in.txt
$ stat -c '%n %U %G %a %s' /home/learner/lab/cp/in.txt
/home/learner/lab/cp/in.txt learner learner 644 25
```


The file is yours - owner `learner`, readable by anybody who can reach it. Hand it to COPY.

```console runnable
$ psql -c "COPY cp_t FROM '/home/learner/lab/cp/in.txt'"
ERROR:  could not open file "/home/learner/lab/cp/in.txt" for reading: Permission denied
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```


Permission denied, on a file that you own and that is readable by everybody. The hint is the whole
explanation in one sentence: COPY FROM instructs the PostgreSQL server process to read a file. Not
psql. Not you. The server.

## Whose files are they

The server is a process running as some operating system user, and when COPY opens a path it opens
it as that user, with that user's permissions, on that user's filesystem. Look at the directories
between the root and the file, and at the user the server runs as.

```console runnable
$ stat -c '%n %U %a' /home/learner /home/learner/lab /var/lib/postgresql
/home/learner learner 750
/home/learner/lab learner 755
/var/lib/postgresql postgres 755
$ ps -o user= -o comm= -C postgres | head -2
postgres postgres
postgres postgres
```


There it is. Your home directory is mode 750 - owner read, write and execute, group read and
execute, and nothing at all for anybody else. The server runs as `postgres`, which is in neither
your user nor your group, so it cannot traverse `/home/learner` and therefore cannot see anything
below it. The file's own permissions never came into it; the directory stopped the server at the
door.

So a server-side COPY needs a directory the server's user can reach. The conventional place is
under the server's own home, `/var/lib/postgresql`, which is owned by `postgres` and world
traversable. Make a directory there that the server owns and your group may write to.

```console runnable
$ sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/load
$ stat -c '%n %U %G %a' /var/lib/postgresql/load
/var/lib/postgresql/load postgres learner 775
```


One `install` call does four things: it creates the directory, sets the owner to `postgres` so the
server may write in it, sets the group to `learner` so you may write in it too, and sets mode 775 so
both of those are actually permitted. This needs `sudo` because you are not `postgres`, and it is
the only privileged step in the lesson.

Now the same file, in a place the server can get to.

```console runnable
$ cp /home/learner/lab/cp/in.txt /var/lib/postgresql/load/in.txt
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/in.txt'"
COPY 1
$ psql -tAc "select count(*) from cp_t"
4
```


`COPY 1` is the command tag, and it counts rows, not lines. The table has four rows now.

The other direction writes the whole table out.

```console runnable
$ psql -c "COPY cp_t TO '/var/lib/postgresql/load/out.txt'"
COPY 4
$ stat -c '%n %U %G %a %s' /var/lib/postgresql/load/out.txt
/var/lib/postgresql/load/out.txt postgres postgres 644 88
```


Four rows out, and look at the owner of the file that appeared: `postgres`. The server created it,
so the server owns it. You can read it because the server's umask left it world readable, and you
can delete it because you have write permission on the directory it is in - that is what the group
in the `install` call bought.

## What the text format looks like

Here is the file COPY just wrote.

```console runnable
$ cat /var/lib/postgresql/load/out.txt
1	alpha	10.50	2026-01-02
2	beta	20.00	2026-02-03
3	\N	30.25	\N
4	delta	40.00	2026-03-04
$ cat -A /var/lib/postgresql/load/out.txt
1^Ialpha^I10.50^I2026-01-02$
2^Ibeta^I20.00^I2026-02-03$
3^I\N^I30.25^I\N$
4^Idelta^I40.00^I2026-03-04$
```


Plain `cat` shows four lines of fields. `cat -A` shows what is actually in them: `^I` for every tab
and `$` at the end of every line. That is the default format, called `text`, and its rules are
short. Fields are separated by a single tab. Lines are separated by a newline. A null is written as
a backslash followed by a capital N, which is why row three has `\N` where the name and the date
should be - and why a literal two-character string of backslash and N would be ambiguous if the
format did not also escape backslashes.

It does. A value containing a tab, a backslash or a newline cannot be written raw, because all three
mean something to the format. Build one value that contains all three.

```console runnable
$ psql -q -c "CREATE TABLE cp_e (id int, s text)" -c "INSERT INTO cp_e VALUES (1, 'a' || chr(9) || 'b' || chr(92) || 'c' || chr(10) || 'd')"
$ psql -tA -F '|' -c "select length(s), position(chr(9) in s), position(chr(92) in s), position(chr(10) in s) from cp_e"
7|2|4|6
```


Seven characters: `a`, tab, `b`, backslash, `c`, newline, `d`. The three positions confirm where
each special character sits. Write it out.

```console runnable
$ psql -c "COPY cp_e TO '/var/lib/postgresql/load/esc.txt'"
COPY 1
$ cat -A /var/lib/postgresql/load/esc.txt
1^Ia\tb\\c\nd$
$ wc -l < /var/lib/postgresql/load/esc.txt
1
```


One line in the file, and `wc -l` agrees: one. The tab inside the value became the two characters
backslash and `t`, the backslash became two backslashes, and the newline became backslash and `n`.
Only the separator tab is still a real tab - that is the `^I` after the `1`. The format escapes
exactly the characters that would otherwise be read as structure.

Which means it round trips. Load the file into an identical table and compare the values.

```console runnable
$ psql -q -c "CREATE TABLE cp_e2 (LIKE cp_e)" -c "COPY cp_e2 FROM '/var/lib/postgresql/load/esc.txt'"
$ psql -tAc "select (select s from cp_e) = (select s from cp_e2)"
t
```


`t`. The value that went out came back, through a format that is plain text and that any program can
write, as long as it writes those escapes.

## The options that change the shape

Three options are worth knowing before the CSV lesson. The null marker, the delimiter, and the
header line.

```console runnable
$ psql -c "COPY cp_t TO '/var/lib/postgresql/load/null.txt' WITH (NULL '(none)')"
COPY 4
$ sed -n '3p' /var/lib/postgresql/load/null.txt
3	(none)	30.25	(none)
$ psql -c "COPY cp_t TO '/var/lib/postgresql/load/pipe.txt' WITH (DELIMITER '|')"
COPY 4
$ sed -n '1p' /var/lib/postgresql/load/pipe.txt
1|alpha|10.50|2026-01-02
```


`NULL '(none)'` replaces the backslash-N marker with a string of your choosing, which matters when
the other end of the pipe is a program with its own idea of what a missing value looks like.
`DELIMITER '|'` changes the field separator. Both are symmetrical: the same option on a COPY FROM
tells the server how to read the file, and the two sides have to agree or you get the errors in the
next section.

A header line is a column name per field, written first.

```console runnable
$ psql -c "COPY cp_t TO '/var/lib/postgresql/load/head.txt' WITH (HEADER)"
COPY 4
$ head -2 /var/lib/postgresql/load/head.txt
id	name	amount	at
1	alpha	10.50	2026-01-02
```


The names are the table's own, in the table's column order. Reading it back needs the same option,
because otherwise the header is just the first line of data.

```console runnable
$ psql -q -c "CREATE TABLE cp_h (LIKE cp_t)" -c "COPY cp_h FROM '/var/lib/postgresql/load/head.txt' WITH (HEADER)"
$ psql -tAc "select count(*) from cp_h"
4
$ psql -c "COPY cp_h FROM '/var/lib/postgresql/load/head.txt'"
ERROR:  invalid input syntax for type integer: "id"
CONTEXT:  COPY cp_h, line 1, column id: "id"
```


With `HEADER`, four rows. Without it, the server tries to turn the word `id` into an integer and
says so, at line 1, column `id`. Forgetting `HEADER` on the way in is one of the two most common
load failures, and it names itself clearly enough that you will only do it once.

## What a bad line costs

A file with three lines, the middle one holding a word where the id should be.

```console runnable
$ printf '6\tzeta\t60.00\t2026-04-05\nx\tbad\t1.00\t2026-04-06\n7\teta\t70.00\t2026-04-07\n' > /var/lib/postgresql/load/bad.txt
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad.txt'"
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY cp_t, line 2, column id: "x"
$ psql -tAc "select count(*) from cp_t"
4
```


Two things to read here. The error names the problem - `invalid input syntax for type integer` - and
the CONTEXT line names where: COPY cp_t, line 2, column id, and the offending text. That is the
single most useful error message in the whole statement, because a load that fails on line 400,000
of a file tells you exactly which line to go and look at.

The second thing is the count: still four. The good first line was not kept. COPY is a single
statement, so it is all or nothing like any other statement - the rows it had already written are
rolled back with the one that failed. A half-loaded table is not a thing COPY can leave behind,
unless you put several COPY statements in one script and let the earlier ones commit.

The line number counts lines in the file, including a header if there is one.

```console runnable
$ printf 'id\tname\tamount\tat\n6\tzeta\t60.00\t2026-04-05\nx\tbad\t1.00\t2026-04-06\n' > /var/lib/postgresql/load/hbad.txt
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/hbad.txt' WITH (HEADER)"
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY cp_t, line 3, column id: "x"
```


Line 3, not line 2. The header was line 1 even though it was not a row. When you are matching an
error against a file, count from the top of the file.

Two more refusals, for files whose shape does not match the table.

```console runnable
$ printf '8\ttheta\n' > /var/lib/postgresql/load/short.txt
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/short.txt'"
ERROR:  missing data for column "amount"
CONTEXT:  COPY cp_t, line 1: "8	theta"
$ printf '9\tiota\t90.00\t2026-05-06\textra\n' > /var/lib/postgresql/load/long.txt
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/long.txt'"
ERROR:  extra data after last expected column
CONTEXT:  COPY cp_t, line 1: "9	iota	90.00	2026-05-06	extra"
```


Too few fields gives `missing data for column` and names the first column it ran out of data for.
Too many gives `extra data after last expected column`. In both cases the CONTEXT line reproduces
the whole offending line, which is usually enough to see the problem - a stray tab, a field that
contained the delimiter, a line that was never meant to be in the file.

And a path that is not there at all.

```console runnable
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/missing.txt'"
ERROR:  could not open file "/var/lib/postgresql/load/missing.txt" for reading: No such file or directory
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```


`No such file or directory`, from the server's point of view, with the same hint about the
client-side facility. Worth remembering that the server not finding a file and the server not being
allowed to read a file produce two different errors, and that both of them are about the server's
filesystem rather than yours.

## Skipping the bad lines on purpose

Until version 17 the only answer to a bad line was to fix the file and start again. There is now an
option for the case where you want the rest of the data anyway. Its default is the behaviour you
have already seen, and the default has a name.

```console runnable
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad.txt' WITH (ON_ERROR stop)"
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY cp_t, line 2, column id: "x"
```


`ON_ERROR stop` is the default, spelled out. The other value keeps going.

```console runnable
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad.txt' WITH (ON_ERROR ignore)"
NOTICE:  1 row was skipped due to data type incompatibility
COPY 2
$ psql -tAc "select count(*) from cp_t"
6
$ psql -q -c "DELETE FROM cp_t WHERE id >= 6"
```


A notice telling you how many rows were skipped, a tag counting the rows that made it, and two of
the three lines in the table. The bad row is gone and nothing says which one it was - which is fine
for a load you are going to reconcile by count, and useless for one where you have to go and fix the
source.

For that, ask for every skipped row.

```console runnable
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad.txt' WITH (ON_ERROR ignore, LOG_VERBOSITY verbose)"
NOTICE:  skipping row due to data type incompatibility at line 2 for column "id": "x"
NOTICE:  1 row was skipped due to data type incompatibility
COPY 2
$ psql -q -c "DELETE FROM cp_t WHERE id >= 6"
```


One notice per skipped row, naming the line, the column and the value, and then the summary notice.
`LOG_VERBOSITY verbose` is new in version 18, and it turns a silent skip into a report you can keep.
The notices go to standard error, so redirect that stream if you want them in a file.

Ignoring errors without a limit is a trap, though: a file whose columns are in the wrong order will
skip every row and report success. Version 18 added the bound.

```console runnable
$ printf 'x\tone\t1.00\t2026-04-06\ny\ttwo\t2.00\t2026-04-07\n10\tkappa\t10.00\t2026-04-08\n' > /var/lib/postgresql/load/bad2.txt
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad2.txt' WITH (ON_ERROR ignore, REJECT_LIMIT 1)"
ERROR:  skipped more than REJECT_LIMIT (1) rows due to data type incompatibility
CONTEXT:  COPY cp_t, line 2, column id: "y"
$ psql -tAc "select count(*) from cp_t"
4
```


Two bad rows, a limit of one, and the statement fails - `skipped more than REJECT_LIMIT (1) rows`,
with the CONTEXT line naming the row that broke the camel's back. The count confirms the load was
rolled back whole: nothing from that file landed. Raise the limit by one and the same file goes
through.

```console runnable
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad2.txt' WITH (ON_ERROR ignore, REJECT_LIMIT 2)"
NOTICE:  2 rows were skipped due to data type incompatibility
COPY 1
$ psql -tAc "select count(*) from cp_t"
5
```


Two rows skipped, one loaded, five in the table. That is the shape of a sensible bulk load - skip
what you must, but fail the whole thing if more than a handful of lines are bad, because at that
point the file is wrong rather than dirty.

The limit has to be a positive number.

```console runnable
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad2.txt' WITH (ON_ERROR ignore, REJECT_LIMIT 0)"
ERROR:  REJECT_LIMIT (0) must be greater than zero
$ psql -q -c "DELETE FROM cp_t WHERE id >= 6"
```


Zero is refused in its own sentence rather than being read as no tolerance, which is a small mercy -
the natural reading of zero is ambiguous and the server refuses to guess.

## Who may read and write server files

Everything so far ran as a superuser. A role that is not one gets a different answer. Give a plain
login role every privilege on the table and watch it still fail.

```console runnable
$ psql -q -c "CREATE ROLE cp_r LOGIN PASSWORD 'labpass'" -c "GRANT ALL ON cp_t TO cp_r"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cp_r -d learner -c "COPY cp_t TO '/var/lib/postgresql/load/r.txt'"
ERROR:  permission denied to COPY to a file
DETAIL:  Only roles with privileges of the "pg_write_server_files" role may COPY to a file.
HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cp_r -d learner -c "COPY cp_t FROM '/var/lib/postgresql/load/in.txt'"
ERROR:  permission denied to COPY from a file
DETAIL:  Only roles with privileges of the "pg_read_server_files" role may COPY from a file.
HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
```


Two refusals, one per direction, each naming the exact role that would grant it:
`pg_write_server_files` for COPY TO a file, `pg_read_server_files` for COPY FROM one. The hint names
the way out that needs no privilege at all.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cp_r -d learner -c "COPY (select count(*) from cp_t) TO STDOUT"
4
```


`COPY ... TO STDOUT` writes to the connection instead of to a file, and anybody who may read the
table may do it. Same for `COPY ... FROM STDIN`, which reads from the connection. Those two are the
basis of the client-side copy in the next lesson, and of every driver's fast-load path in
[[from-application-code]].

Grant the two roles and the file forms start working.

```console runnable
$ psql -q -c "GRANT pg_write_server_files, pg_read_server_files TO cp_r"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cp_r -d learner -c "COPY cp_t TO '/var/lib/postgresql/load/r.txt'"
COPY 4
$ stat -c '%n %U %G %a %s' /var/lib/postgresql/load/r.txt
/var/lib/postgresql/load/r.txt postgres postgres 644 88
$ psql -tAc "select string_agg(roleid::regrole::text, ', ' order by roleid::regrole::text) from pg_auth_members where member = 'cp_r'::regrole"
pg_read_server_files, pg_write_server_files
```


`COPY 4` from the unprivileged role, and the file it wrote is owned by `postgres` just like the one
the superuser wrote - because it is the same server process doing the writing either way. That is
the thing to think about before granting these roles: a role with `pg_write_server_files` can write
any file the server's user can write, anywhere on the server, and a role with
`pg_read_server_files` can read any file the server's user can read. They are not narrow
privileges, and [[roles-and-security]] is where the general shape of that problem lives. There is a
third role of the same family, `pg_execute_server_program`, which allows the PROGRAM forms of COPY
that pipe through a shell command on the server; it is the same kind of decision and a larger one.

The last command reads the grants back. They are plain role memberships, sitting in the same catalog
as any other membership, which means you can audit who has them with one query and take them away
with a REVOKE.

## What COPY will not read, and the query form

COPY FROM and COPY TO name a table. Not everything that looks like a table qualifies.

```console runnable
$ psql -q -c "CREATE VIEW cp_v AS SELECT id, name FROM cp_t"
$ psql -c "COPY cp_v TO '/var/lib/postgresql/load/view.txt'"
ERROR:  cannot copy from view "cp_v"
HINT:  Try the COPY (SELECT ...) TO variant.
```


`cannot copy from view`, with a hint naming the fix. A view has no rows of its own, so there is
nothing for COPY to walk; what you want is to copy the result of a query, which is a different
syntax.

```console runnable
$ psql -c "COPY (SELECT id, name FROM cp_v ORDER BY id) TO '/var/lib/postgresql/load/view.txt'"
COPY 4
$ head -2 /var/lib/postgresql/load/view.txt
1	alpha
2	beta
$ psql -c "COPY cp_t (id, name) TO '/var/lib/postgresql/load/cols.txt'"
COPY 4
$ head -1 /var/lib/postgresql/load/cols.txt
1	alpha
```


`COPY (query) TO` takes any SELECT, which means any join, any aggregate, any CTE - whatever you can
write. Note that this is the only form where an ORDER BY means anything: a plain `COPY table TO`
writes the rows in whatever order it finds them. And a column list after the table name does the
simple case without a subquery, writing just those columns in just that order.

Going the other way, a WHERE clause filters the file as it is read.

```console runnable
$ printf '5\tepsilon\t50.00\t2026-03-05\n6\tzeta\t60.00\t2026-03-06\n' > /var/lib/postgresql/load/two.txt
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/two.txt' WHERE id = 6"
COPY 1
$ psql -tA -F '|' -c "select id, name from cp_t order by id"
1|alpha
2|beta
3|
4|delta
6|zeta
```


A two-line file, one line kept. The condition is evaluated per row, before the row is written to the
table, so this is a way to load a subset of a file without splitting the file first. The clause goes
after the WITH list, which is the kind of thing you only learn by getting a syntax error once.

It composes with error skipping, too.

```console runnable
$ psql -c "COPY cp_t FROM '/var/lib/postgresql/load/bad.txt' WITH (ON_ERROR ignore) WHERE id = 7"
NOTICE:  1 row was skipped due to data type incompatibility
COPY 1
$ psql -tAc "select count(*) from cp_t"
6
```


The bad line is skipped and the good lines are filtered, in one pass.

The query form has one more trick, and it is the one worth remembering. The query may contain a
data-modifying CTE.

```console runnable
$ psql -c "COPY (WITH gone AS (DELETE FROM cp_t WHERE id >= 6 RETURNING *) SELECT * FROM gone ORDER BY id) TO '/var/lib/postgresql/load/arch.txt'"
COPY 2
$ cat /var/lib/postgresql/load/arch.txt
6	zeta	60.00	2026-03-06
7	eta	70.00	2026-04-07
$ psql -tAc "select count(*) from cp_t"
4
```


That statement deleted two rows and wrote them to a file, atomically, in one pass. Archive and
delete with no window in between where the rows are in both places or neither - which is exactly the
job that every retention script does badly. [[transactions]] is where the guarantee comes from;
COPY is just carrying it.

## The binary format

The text format is portable and readable and it costs something: every value is converted to text on
the way out and parsed back on the way in. The binary format skips that.

```console runnable
$ psql -c "COPY cp_t TO '/var/lib/postgresql/load/t.bin' WITH (FORMAT binary)"
COPY 4
$ od -c -N 11 /var/lib/postgresql/load/t.bin | head -2
0000000   P   G   C   O   P   Y  \n 377  \r  \n  \0
0000013
```


The file starts with an eleven-byte signature: the characters `PGCOPY`, a newline, an octal 377
byte, a carriage return, a newline, and a zero byte. Those bytes are chosen to make the file
unmistakable and to break early if something strips carriage returns or mangles the high bit. After
them come flags, an extension area, and then the rows, each one a count of fields followed by a
length and the raw bytes per field.

It round trips into an identical table.

```console runnable
$ psql -q -c "CREATE TABLE cp_b (LIKE cp_t)" -c "COPY cp_b FROM '/var/lib/postgresql/load/t.bin' WITH (FORMAT binary)"
$ psql -tA -F '|' -c "select (select count(*) from cp_b), (select count(*) from cp_t)"
4|4
$ psql -c "COPY cp_b FROM '/var/lib/postgresql/load/out.txt' WITH (FORMAT binary)"
ERROR:  COPY file signature not recognized
```


Same counts. And the last command is the useful failure: pointing the binary reader at a text file
gets `COPY file signature not recognized` rather than a thousand lines of garbage, because the
signature is checked first.

Binary is not portable. The bytes are the server's internal representation, so the same file read by
a different major version or a different architecture may be rejected or, worse, misread. Use it for
moving data between two clusters you control, at the same version, and use text or CSV for anything
that leaves the building.

## STDIN, generated columns and partitions

Three smaller things that come up in real loads. First, the stream forms work from a shell pipe,
which is how a loader without file permissions does its job.

```console runnable
$ printf '11\tlambda\t110.00\t2026-06-07\n' | psql -c "COPY cp_t FROM STDIN"
COPY 1
$ psql -tAc "select count(*) from cp_t"
5
```


Second, a generated column is not data. It is computed from the other columns, so COPY leaves it
out of what it writes.

```console runnable
$ psql -q -c "CREATE TABLE cp_g (id int, qty int, total int GENERATED ALWAYS AS (qty * 2) STORED)" -c "INSERT INTO cp_g (id, qty) VALUES (1, 5)"
$ psql -c "COPY cp_g TO STDOUT"
1	5
```


Two fields out of a three-column table. Trying to put a value back into it fails, even if the value
is the right one.

```console runnable
$ printf '2\t7\t14\n' | psql -c "COPY cp_g FROM STDIN"
ERROR:  extra data after last expected column
CONTEXT:  COPY cp_g, line 1: "2	7	14"
$ printf '2\t7\n' | psql -c "COPY cp_g (id, qty) FROM STDIN"
COPY 1
$ psql -tA -F '|' -c "select id, qty, total from cp_g order by id"
1|5|10
2|7|14
```


`extra data after last expected column`, because the column list COPY uses by default is the columns
you may write. Name the writable columns explicitly and the load goes through, and the generated
column is computed for the new row like any other.

Third, a partitioned table. COPY FROM routes each row to the partition its key belongs to.

```console runnable
$ psql -q -c "CREATE TABLE cp_p (id int, at date) PARTITION BY RANGE (at)" -c "CREATE TABLE cp_p_jan PARTITION OF cp_p FOR VALUES FROM ('2026-01-01') TO ('2026-02-01')" -c "CREATE TABLE cp_p_feb PARTITION OF cp_p FOR VALUES FROM ('2026-02-01') TO ('2026-03-01')"
$ printf '1\t2026-01-15\n2\t2026-02-15\n3\t2026-01-20\n' > /var/lib/postgresql/load/part.txt
$ psql -c "COPY cp_p FROM '/var/lib/postgresql/load/part.txt'"
COPY 3
$ psql -tA -F '|' -c "select tableoid::regclass, count(*) from cp_p group by 1 order by tableoid::regclass::text"
cp_p_feb|1
cp_p_jan|2
```


Three rows in, two in the January partition and one in February, decided per row from the date.
Reading a partitioned table out is the one thing that does not work.

```console runnable
$ psql -c "COPY cp_p TO STDOUT"
ERROR:  cannot copy from partitioned table "cp_p"
HINT:  Try the COPY (SELECT ...) TO variant.
$ psql -c "COPY (SELECT * FROM cp_p ORDER BY id) TO STDOUT"
1	2026-01-15
2	2026-02-15
3	2026-01-20
```


The same refusal as a view, with the same hint, for a different reason - a partitioned parent has no
storage of its own, so there is nothing to walk. `COPY (SELECT ...)` reads through it happily.
[[large-tables]] is where partitioning proper lives.

A row that fits no partition stops the load the way any other bad row does.

```console runnable
$ printf '4\t2026-05-01\n' | psql -c "COPY cp_p FROM STDIN"
ERROR:  no partition of relation "cp_p" found for row
DETAIL:  Partition key of the failing row contains (at) = (2026-05-01).
CONTEXT:  COPY cp_p, line 1: "4	2026-05-01"
$ psql -q -c "DROP TABLE cp_t, cp_e, cp_e2, cp_h, cp_b, cp_g, cp_p CASCADE" -c "REVOKE pg_write_server_files, pg_read_server_files FROM cp_r" -c "DROP ROLE cp_r"
NOTICE:  drop cascades to view cp_v
```


The error names the relation, the DETAIL prints the partition key that could not be placed, and the
CONTEXT line gives you the line in the file. Three pieces of information, which between them tell
you whether to add a partition or fix the data.

## Other engines

MySQL has both directions too, and a setting that fences them in.

```console runnable
$ mysql -B -N -e "select @@global.secure_file_priv, @@global.local_infile"
/var/lib/mysql-files/	0
$ mysql -e "select 1 into outfile '/var/lib/postgresql/load/m.txt'"
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --secure-file-priv option so it cannot execute this statement
```


`secure_file_priv` names one directory, and `SELECT ... INTO OUTFILE` to anywhere else is refused
outright - not because of filesystem permissions but because the server was configured to allow only
that one place. PostgreSQL has no equivalent setting; it relies on the operating system's
permissions and on the two predefined roles.

Inside the blessed directory it works, and reads back.

```console runnable
$ mysql -e "use learner; drop table if exists cp_m; create table cp_m (id int, name varchar(20)); select id, name into outfile '/var/lib/mysql-files/cp_m.txt' from (select 1 as id, 'alpha' as name) s"
$ sudo cat /var/lib/mysql-files/cp_m.txt
1	alpha
$ mysql -e "use learner; load data infile '/var/lib/mysql-files/cp_m.txt' into table cp_m"
$ mysql -B -N -e "select id, name from learner.cp_m"
1	alpha
```


`INTO OUTFILE` writes tab-separated text much like PostgreSQL's text format, and `LOAD DATA INFILE`
reads it. The file is owned by the `mysql` user, so reading it from a shell takes `sudo` here.

MySQL's answer to the permission problem is a client-side variant, `LOAD DATA LOCAL INFILE`, where
the client reads the file and streams it. It is off by default on both ends.

```console runnable
$ mysql --local-infile=1 -e "use learner; load data local infile '/var/lib/postgresql/load/in.txt' into table cp_m"
ERROR 3948 (42000) at line 1: Loading local data is disabled; this must be enabled on both the client and server sides
$ mysql -e "use learner; drop table cp_m" ; sudo rm -f /var/lib/mysql-files/cp_m.txt
```


Both sides have to opt in - the client with a flag and the server with `local_infile` - because a
server that can ask a client to send it any file is a server that can read the client's filesystem.
PostgreSQL avoids that shape entirely by putting the client-side copy in psql rather than in the
protocol.

SQLite does it in the shell rather than in SQL. There is no COPY statement; there are dot commands.

```console runnable
$ printf 'id,name\n1,alpha\n2,beta\n' > /home/learner/lab/cp/s.csv
$ sqlite3 /home/learner/lab/cp/s.db ".import --csv /home/learner/lab/cp/s.csv t" "select count(*) from t;" ".schema t"
2
CREATE TABLE IF NOT EXISTS "t"(
"id" TEXT, "name" TEXT);
```


`.import --csv` into a table that does not exist creates it from the header line, with every column
typed TEXT - which is SQLite being SQLite about types. Writing out is a mode change and an output
redirect.

```console runnable
$ sqlite3 /home/learner/lab/cp/s.db ".mode csv" ".headers on" ".output /home/learner/lab/cp/s_out.csv" "select * from t;"
$ cat /home/learner/lab/cp/s_out.csv
id,name
1,alpha
2,beta
$ sqlite3 /home/learner/lab/cp/s.db ".import --csv /home/learner/lab/cp/s.csv t" "select id, name from t order by rowid;"
1|alpha
2|beta
id|name
1|alpha
2|beta
```


The first two commands write the table out as CSV with a header. The third is the trap: importing
the same file again, into a table that now exists, does not skip the header, so the words `id` and
`name` land as a row of data. The row list shows it sitting there between the real rows.

```console runnable
$ sqlite3 /home/learner/lab/cp/s.db "delete from t where id = 'id';" ".import --csv --skip 1 /home/learner/lab/cp/s.csv t" "select count(*) from t;"
6
$ sudo rm -rf /var/lib/postgresql/load ; rm -rf /home/learner/lab/cp ; ls -d /var/lib/postgresql/load /home/learner/lab/cp
ls: cannot access '/var/lib/postgresql/load': No such file or directory
ls: cannot access '/home/learner/lab/cp': No such file or directory
```


`--skip 1` is the fix, and the count goes up by two instead of three. Then everything this lesson
made comes off: the directory the server owned, the directory of your own, and the proof that both
are gone.
## Check yourself

```quiz
id: cp-whose-file
question: "A file in your home directory is readable by everybody, and COPY FROM on it says permission denied. Why?"
options:
  - text: The server opens the file as its own operating system user, which cannot traverse a home directory at mode 750
    correct: true
  - text: COPY may only read files inside the data directory
    correct: false
  - text: The file has to be owned by the role running the statement
    correct: false
  - text: COPY FROM needs the file to be writable, not just readable
    correct: false
explain: "The server process does the opening, as `postgres` here, so every directory in the path has to let that user through. The file's own mode never came into it. The hint on the error names the client-side alternative, which reads the file as you."
```

```quiz
id: cp-null-marker
question: "In the default text format, what is a null written as, and what makes that unambiguous?"
options:
  - text: A backslash and a capital N, unambiguous because a literal backslash in a value is doubled
    correct: true
  - text: An empty field, unambiguous because the delimiters are still there
    correct: false
  - text: The word NULL, unambiguous because it is reserved
    correct: false
  - text: A backslash and a capital N, unambiguous because a value may not contain a backslash
    correct: false
explain: "The marker is `\\N` and the format escapes backslashes, tabs and newlines inside values, so the two characters of the marker can never be produced by a value that happens to start with a backslash. An empty field is an empty string, which is a different thing from a null."
```

```quiz
id: cp-all-or-nothing
question: "A COPY FROM of a thousand-line file fails on line 400. How many rows are in the table afterwards?"
options:
  - text: As many as before the statement, because COPY is one statement and it rolled back
    correct: true
  - text: 399, because the rows before the bad line were already written
    correct: false
  - text: 999, because only the bad line was skipped
    correct: false
  - text: It depends on whether the table had an index
    correct: false
explain: "One statement, one outcome. The rows it had already written go away with the failure. Several COPY statements in one script are several statements, so the earlier ones can commit - which is the usual way a load ends up half done."
```

```quiz
id: cp-line-number
question: "A file has a header line and COPY FROM WITH (HEADER) reports an error at line 3. Which line of the file is wrong?"
options:
  - text: The third line of the file, which is the second row of data
    correct: true
  - text: The third row of data, which is the fourth line of the file
    correct: false
  - text: It cannot be determined, because the header is not counted
    correct: false
  - text: The third line after the last successful row
    correct: false
explain: "The counter counts lines in the file from the top, header included. That makes the number directly usable with sed or an editor, which is the point of reporting it that way."
```

```quiz
id: cp-reject-limit
question: "A load runs with ON_ERROR ignore and REJECT_LIMIT 5, and the file has six unparseable rows. What happens?"
options:
  - text: The statement fails and loads nothing, naming the limit and the row that exceeded it
    correct: true
  - text: Five rows are skipped and the sixth stops the load, leaving the earlier good rows in place
    correct: false
  - text: All six are skipped and a notice reports the count
    correct: false
  - text: The limit applies per column, so six rows across different columns are allowed
    correct: false
explain: "Exceeding the limit is an error like any other, so the whole statement rolls back and nothing lands. That is the behaviour you want: tolerate a few dirty rows, refuse a file that is simply wrong."
```

```quiz
id: cp-roles
question: "Which privilege does a non-superuser need to run COPY table TO STDOUT?"
options:
  - text: None beyond SELECT on the table, because nothing touches the server's filesystem
    correct: true
  - text: Membership in pg_write_server_files
    correct: false
  - text: Membership in pg_read_server_files
    correct: false
  - text: Superuser, because COPY is a superuser statement
    correct: false
explain: "STDOUT and STDIN are the connection, not a file, so the file-access roles do not apply. The two roles are needed only for the forms that name a path - write for TO, read for FROM - and both of them are broad, because they cover every file the server's user can touch."
```

```quiz
id: cp-view
question: "COPY a_view TO 'f' is refused. What does the hint suggest, and why is it needed?"
options:
  - text: The COPY (SELECT ...) TO form, because a view has no rows of its own to walk
    correct: true
  - text: A materialized view, because only stored rows can be copied
    correct: false
  - text: COPY FROM, because a view can only be written to
    correct: false
  - text: Granting SELECT on the view, because the refusal is about privileges
    correct: false
explain: "The same refusal and the same hint come up for a partitioned parent, for the same reason - no storage of its own. The query form takes any SELECT, which also means it is the only form where an ORDER BY changes the order of the file."
```

```quiz
id: cp-binary
question: "What are the first bytes of a binary COPY file, and what does that buy you?"
options:
  - text: An eleven-byte signature starting with PGCOPY, which makes a wrong file fail immediately rather than be misread
    correct: true
  - text: A four-byte row count, which lets a reader preallocate
    correct: false
  - text: The table's name, which is how the reader checks it is loading the right thing
    correct: false
  - text: Nothing; a binary file starts with the first row
    correct: false
explain: "The signature is `PGCOPY` then a newline, an octal 377 byte, a carriage return, a newline and a zero. Pointing the binary reader at a text file gets one clean error. What the format does not give you is portability - the values are the server's internal bytes, so the same major version and architecture on both ends or nothing."
```

```quiz
id: cp-generated
question: "A table has a generated column. What does COPY do with it?"
options:
  - text: Leaves it out of COPY TO, and refuses a value for it on COPY FROM unless the column list omits it
    correct: true
  - text: Writes it on COPY TO and recomputes it on COPY FROM
    correct: false
  - text: Writes it on COPY TO and requires the same value back on COPY FROM
    correct: false
  - text: Treats it as an ordinary column in both directions
    correct: false
explain: "A generated column is derived, not data, so the default column list is the columns you may write. Giving a value anyway produces `extra data after last expected column`, which is confusing until you remember the default list is shorter than the table."
```

```mistakes
- mistake: Expecting the server to read a file in your home directory
  fix: Put the file somewhere the server's operating system user can reach, or use the client-side copy. The error says permission denied even on a world-readable file, because a directory in the path refused the server's user.
- mistake: Forgetting HEADER on the way in after using it on the way out
  fix: Pass the same option in both directions. Without it the header is data, and the first field of it fails to parse as the first column's type, at line 1.
- mistake: Assuming a failed load left the good rows behind
  fix: Check the count. One COPY is one statement and it rolls back whole. If you want the good rows, that is ON_ERROR ignore, with a REJECT_LIMIT so a badly aligned file still fails.
- mistake: Counting the reported line number from the first row of data
  fix: Count from the top of the file. The header counts as a line, so an error at line 3 of a file with a header is the second row of data.
- mistake: Running ON_ERROR ignore with no limit
  fix: Add REJECT_LIMIT. Without one, a file whose columns are in the wrong order skips every row and reports success, and the only sign is a count nobody looked at.
- mistake: Granting pg_read_server_files to make one load work
  fix: Treat it as what it is - the right to read any file the server's user can read. The STDIN and STDOUT forms need no privilege at all, and the client-side copy covers most of what people want these roles for.
- mistake: Expecting COPY table TO to write the rows in order
  fix: Use COPY (SELECT ... ORDER BY ...) TO if the order matters. A plain table copy walks the heap and gives you whatever order it finds.
- mistake: Moving data between clusters with the binary format
  fix: Use it only between the same major version on the same architecture. The bytes are the server's internal representation, so a mismatch is rejected if you are lucky and misread if you are not.
- mistake: Including a generated column in the file
  fix: Name the writable columns in the COPY column list. The default list omits generated columns, so a file that has them produces an error about extra data.
- mistake: Treating the file COPY TO wrote as yours
  fix: Remember it belongs to the server's user. You can read it if the umask allowed it and delete it if you own the directory, and neither of those is the same as owning the file.
```

## Practice

```task
id: xc-round-trip
title: "Unload a table and load it back"
goal: |
  Work in `/home/learner/lab/cp-load/trip`. The setup has built `xc_t (id int, name text, amount
  numeric(10,2))` with four rows - one with a null name, one whose name contains a tab, one whose
  name contains a backslash - and an empty `xc_c` with the same columns.

  Make a directory `/var/lib/postgresql/xload` that the server owns and your group may write to,
  unload `xc_t` into `/var/lib/postgresql/xload/t.txt` with the default format, then load that file
  into `xc_c`.

  Write four files:

  1. `tag.txt`: one line, the command tag the unload printed.
  2. `bytes.txt`: lines two to four of the file as `cat -A` renders them.
  3. `owner.txt`: one line, the owning user and the octal mode of the file the server wrote, space separated.
  4. `same.txt`: one line, pipe separated - the number of rows in `xc_c`, the number of rows in `xc_t` that are not in `xc_c`, and the number in `xc_c` that are not in `xc_t`.
folder: /home/learner/lab/cp-load/trip
setup: |
  mkdir -p /home/learner/lab/cp-load/trip
  rm -f /home/learner/lab/cp-load/trip/*.txt
  sudo rm -rf /var/lib/postgresql/xload
  psql -q -c "DROP TABLE IF EXISTS xc_t, xc_c" 2>/dev/null
  psql -q -c "CREATE TABLE xc_t (id int, name text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xc_t VALUES (1, 'alpha', 10.50), (2, NULL, 20.00), (3, 'x' || chr(9) || 'y', 30.00), (4, 'z' || chr(92) || 'w', 40.00)" 2>/dev/null
  psql -q -c "CREATE TABLE xc_c (LIKE xc_t)" 2>/dev/null
hints:
  - "sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xload creates it with the owner, group and mode in one command."
  - "The tag goes to standard output, so it lands in the file without any redirection of standard error."
  - "EXCEPT in both directions is how you prove two tables hold the same rows."
checks:
  - name: Four rows went out
    run: cd /home/learner/lab/cp-load/trip && test -s tag.txt && cat tag.txt
    expect: "COPY 4"
  - name: The format escaped the null, the tab and the backslash
    run: cd /home/learner/lab/cp-load/trip && test -s bytes.txt && cat bytes.txt
    expect: |
      2^I\N^I20.00$
      3^Ix\ty^I30.00$
      4^Iz\\w^I40.00$
  - name: The file belongs to the server's user
    run: cd /home/learner/lab/cp-load/trip && test -s owner.txt && cat owner.txt
    expect: "postgres 644"
  - name: Everything came back, with nothing missing either way
    run: cd /home/learner/lab/cp-load/trip && test -s same.txt && cat same.txt
    expect: "4|0|0"
solution: |
  cd ~/lab/cp-load/trip
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xload
  psql -c "COPY xc_t TO '/var/lib/postgresql/xload/t.txt'" > tag.txt
  cat -A /var/lib/postgresql/xload/t.txt | sed -n '2,4p' > bytes.txt
  stat -c '%U %a' /var/lib/postgresql/xload/t.txt > owner.txt
  psql -q -c "COPY xc_c FROM '/var/lib/postgresql/xload/t.txt'"
  psql -q -tA -F '|' -c "select (select count(*) from xc_c), (select count(*) from (select * from xc_t except select * from xc_c) d), (select count(*) from (select * from xc_c except select * from xc_t) d)" > same.txt
  cat tag.txt bytes.txt owner.txt same.txt
```

```task
id: xc-bad-lines
title: "Three answers to a bad line"
goal: |
  Work in `/home/learner/lab/cp-load/bad`. The setup has built `xc_b (id int, name text, amount
  numeric(10,2))` holding one row, and two files in `/var/lib/postgresql/xload` - `one.txt` with
  three lines of which the second has a word where the id belongs, and `two.txt` with three lines of
  which the first two are bad that way.

  Load `one.txt` plainly, then with the bad line skipped, then load `two.txt` with a tolerance of
  one skipped row. Each time, capture what the server said.

  Write four files:

  1. `err.txt`: two lines, the error and its context line from the plain load.
  2. `count.txt`: one line, the number of rows in `xc_b` after that failure.
  3. `skip.txt`: two lines, the notice and the command tag from the load that skips.
  4. `limit.txt`: two lines, the error and its context line from the load of `two.txt` with the tolerance of one.
folder: /home/learner/lab/cp-load/bad
setup: |
  mkdir -p /home/learner/lab/cp-load/bad
  rm -f /home/learner/lab/cp-load/bad/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xload
  psql -q -c "DROP TABLE IF EXISTS xc_b" 2>/dev/null
  psql -q -c "CREATE TABLE xc_b (id int, name text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xc_b VALUES (1, 'alpha', 10.50)" 2>/dev/null
  printf '2\tbeta\t20.00\nx\tbad\t1.00\n3\tgamma\t30.00\n' > /var/lib/postgresql/xload/one.txt
  printf 'x\tone\t1.00\ny\ttwo\t2.00\n4\tdelta\t40.00\n' > /var/lib/postgresql/xload/two.txt
hints:
  - "Errors and notices go to standard error, so redirect it into the pipe before filtering."
  - "The option that keeps going is ON_ERROR ignore, and the one that bounds it is REJECT_LIMIT."
  - "head -2 is enough for each of these, because the server prints the error and its context first."
checks:
  - name: The error names the value, the line and the column
    run: cd /home/learner/lab/cp-load/bad && test -s err.txt && cat err.txt
    expect: |
      ERROR:  invalid input syntax for type integer: "x"
      CONTEXT:  COPY xc_b, line 2, column id: "x"
  - name: The good line before the bad one was rolled back with it
    run: cd /home/learner/lab/cp-load/bad && test -s count.txt && cat count.txt
    expect: "1"
  - name: Skipping reports how many it dropped and how many it kept
    run: cd /home/learner/lab/cp-load/bad && test -s skip.txt && cat skip.txt
    expect: |
      NOTICE:  1 row was skipped due to data type incompatibility
      COPY 2
  - name: Exceeding the tolerance failed the whole statement
    run: cd /home/learner/lab/cp-load/bad && test -s limit.txt && cat limit.txt
    expect: |
      ERROR:  skipped more than REJECT_LIMIT (1) rows due to data type incompatibility
      CONTEXT:  COPY xc_b, line 2, column id: "y"
solution: |
  cd ~/lab/cp-load/bad
  psql -c "COPY xc_b FROM '/var/lib/postgresql/xload/one.txt'" 2>&1 | head -2 > err.txt
  psql -q -tAc "select count(*) from xc_b" > count.txt
  psql -c "COPY xc_b FROM '/var/lib/postgresql/xload/one.txt' WITH (ON_ERROR ignore)" 2>&1 | head -2 > skip.txt
  psql -c "COPY xc_b FROM '/var/lib/postgresql/xload/two.txt' WITH (ON_ERROR ignore, REJECT_LIMIT 1)" 2>&1 | head -2 > limit.txt
  cat err.txt count.txt skip.txt limit.txt
```

```task
id: xc-roles-and-archive
title: "What a plain role may copy, and an archive in one statement"
goal: |
  Work in `/home/learner/lab/cp-load/roles`. The setup has built `xc_r (id int, note text)` with six
  rows and a login role `xc_u` with the password `labpass` and every privilege on the table, and the
  directory `/var/lib/postgresql/xload`.

  Connect over TCP as `xc_u` and try to write the table to
  `/var/lib/postgresql/xload/u.txt`. Collect the refusal, then show that the same role can count the
  table through standard output with no extra privilege, then grant it the one role that makes the
  file form work and do it again. Finally, back as yourself, move the rows with an id above four out
  of the table and into `/var/lib/postgresql/xload/arch.txt` in a single statement.

  Write four files:

  1. `denied.txt`: three lines, the refusal with its detail and its hint.
  2. `stdout.txt`: one line, the count the role got through standard output.
  3. `granted.txt`: one line, the command tag after the grant.
  4. `arch.txt`: three lines - the two archived rows with the tab turned into a pipe, then the number of rows left in the table.
folder: /home/learner/lab/cp-load/roles
setup: |
  mkdir -p /home/learner/lab/cp-load/roles
  rm -f /home/learner/lab/cp-load/roles/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xload
  sudo rm -f /var/lib/postgresql/xload/u.txt /var/lib/postgresql/xload/arch.txt
  psql -q -c "DROP TABLE IF EXISTS xc_r" 2>/dev/null
  psql -q -c "DROP ROLE IF EXISTS xc_u" 2>/dev/null
  psql -q -c "CREATE TABLE xc_r (id int, note text)" 2>/dev/null
  psql -q -c "INSERT INTO xc_r SELECT g, 'n' || g FROM generate_series(1,6) g" 2>/dev/null
  psql -q -c "CREATE ROLE xc_u LOGIN PASSWORD 'labpass'" -c "GRANT ALL ON xc_r TO xc_u" 2>/dev/null
hints:
  - "PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_u -d learner opens a session as that role."
  - "The role that covers writing a file is named in the detail line of the refusal."
  - "A data-modifying CTE is allowed inside COPY (SELECT ...), so one statement can delete and write."
checks:
  - name: The refusal names the role that would allow it
    run: cd /home/learner/lab/cp-load/roles && test -s denied.txt && cat denied.txt
    expect: |
      ERROR:  permission denied to COPY to a file
      DETAIL:  Only roles with privileges of the "pg_write_server_files" role may COPY to a file.
      HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
  - name: Standard output needed no privilege at all
    run: cd /home/learner/lab/cp-load/roles && test -s stdout.txt && cat stdout.txt
    expect: "6"
  - name: With the role granted, the file form works
    run: cd /home/learner/lab/cp-load/roles && test -s granted.txt && cat granted.txt
    expect: "COPY 6"
  - name: The two rows left the table and landed in the file
    run: cd /home/learner/lab/cp-load/roles && test -s arch.txt && cat arch.txt
    expect: |
      5|n5
      6|n6
      4
solution: |
  cd ~/lab/cp-load/roles
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_u -d learner -c "COPY xc_r TO '/var/lib/postgresql/xload/u.txt'" 2>&1 | head -3 > denied.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_u -d learner -tAc "COPY (select count(*) from xc_r) TO STDOUT" > stdout.txt
  psql -q -c "GRANT pg_write_server_files TO xc_u"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_u -d learner -c "COPY xc_r TO '/var/lib/postgresql/xload/u.txt'" > granted.txt
  psql -q -c "COPY (WITH gone AS (DELETE FROM xc_r WHERE id > 4 RETURNING *) SELECT * FROM gone ORDER BY id) TO '/var/lib/postgresql/xload/arch.txt'"
  tr '\t' '|' < /var/lib/postgresql/xload/arch.txt > arch.txt
  psql -q -tAc "select count(*) from xc_r" >> arch.txt
  cat denied.txt stdout.txt granted.txt arch.txt
```
