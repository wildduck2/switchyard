---
id: client-copy
title: "Client-side copy"
summary: "The statement COPY runs inside the server, which is why it could not read the file in your home directory. The backslash copy in psql does the same job from the other end - psql opens the file, the server streams rows over the connection, and nobody needs a privilege at all. This lesson moves the same table both ways with it, finds out which end reports which error, reads the statement psql builds behind it, pipes it through a program, and ends on the two engines where the client-side load is a separate feature you have to switch on."
minutes: 45
objectives:
  - Load and unload a file psql can see but the server cannot, with backslash copy
  - Say which process opens the file, which user owns it, and which directory a relative path is taken from
  - Read the statement psql builds behind the backslash command, out of an option error
  - Explain why the client form needs no privilege, and name the three refusals the server form gives instead
  - Tell a client-side error from a server-side one by who printed it and what the exit status was
  - Keep a one-line restriction in mind, and recognise the parse error a wrapped line gives
  - Carry a bad line, a transaction and ON_ERROR_STOP through the client form
  - Use the same option list, the query form, a column list and the old option syntax
  - Send the output through a program on your own machine, and name the role the server-side form needs
  - Use the connection directly with STDIN, STDOUT and pstdout
sources:
  - title: "PostgreSQL psql"
    url: https://www.postgresql.org/docs/18/app-psql.html
  - title: "PostgreSQL COPY"
    url: https://www.postgresql.org/docs/18/sql-copy.html
resources:
  - kind: reference
    title: "MySQL LOAD DATA"
    url: https://dev.mysql.com/doc/refman/8.4/en/load-data.html
  - kind: reference
    title: "SQLite command line shell"
    url: https://www.sqlite.org/cli.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The last lesson ended with a file you owned, in a directory you owned, readable by everybody, that
the server refused to open. The hint on that refusal named the way out, and this lesson is that way
out: psql's backslash copy. It looks like SQL, it is not SQL, and the difference is the whole
lesson.

## The same file, the other end

Set up a table and the file that defeated the server.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cc_t, cc_l CASCADE" -c "DROP ROLE IF EXISTS cc_u"
$ mkdir -p /home/learner/lab/cc ; rm -f /home/learner/lab/cc/* ; sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/load ; sudo rm -f /var/lib/postgresql/load/*
$ psql -q -c "CREATE TABLE cc_t (id int, name text, amount numeric(10,2))" -c "INSERT INTO cc_t VALUES (1, 'alpha', 10.50), (2, 'beta', 20.00), (3, NULL, 30.25)" -c "CREATE TABLE cc_l (LIKE cc_t)"
$ printf '4\tdelta\t40.00\n' > /home/learner/lab/cc/in.txt
```


Three rows in the table and one row in the file, tab separated, in a directory under your own home.
Here is the refusal again, so the two statements sit next to each other.

```console runnable
$ psql -c "COPY cc_t FROM '/home/learner/lab/cc/in.txt'" 2>&1 | head -2
ERROR:  could not open file "/home/learner/lab/cc/in.txt" for reading: Permission denied
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```


Now the same path, through psql.

```console runnable
$ psql -c "\copy cc_t FROM '/home/learner/lab/cc/in.txt'"
COPY 1
$ psql -tAc "select count(*) from cc_t"
4
```


`COPY 1`, and the table has four rows. Nothing about the file changed. Nothing about the server
changed. What changed is who opened the file: `psql` did, running as you, and then it sent the
bytes to the server over the connection it already had. The server never saw the path.

That is the whole mechanism, and everything else in this lesson follows from it.

## Whose file is it now

The other direction writes a file, and the file belongs to whoever ran psql.

```console runnable
$ psql -c "\copy cc_t TO '/home/learner/lab/cc/out.txt'"
COPY 4
$ stat -c '%n %U %G %a %s' /home/learner/lab/cc/out.txt
/home/learner/lab/cc/out.txt learner learner 644 52
$ cat /home/learner/lab/cc/out.txt
1	alpha	10.50
2	beta	20.00
3	\N	30.25
4	delta	40.00
```


Owner `learner`, group `learner`, mode 644, fifty-two bytes - your file, in your directory, with
your umask applied. Compare that with the previous lesson, where the server wrote the file and the
file came out owned by `postgres`. Same statement, same format, different process doing the writing.

The second thing that follows from a client-side open: a relative path is relative to the directory
psql was started in.

```console runnable
$ (cd /home/learner/lab/cc && psql -c "\copy cc_t TO 'rel.txt'")
COPY 4
$ stat -c '%n %s' /home/learner/lab/cc/rel.txt
/home/learner/lab/cc/rel.txt 52
$ psql -c "COPY cc_t TO 'rel2.txt'" 2>&1 | head -2
ERROR:  relative path not allowed for COPY to file
```


`rel.txt` landed in `/home/learner/lab/cc` because that is where the subshell ran psql. The server
form does not take a relative path at all - there is no directory it could sensibly be relative to,
so it refuses rather than guess, and the error says exactly that.

And because psql is the one opening the file, it can write into a directory the server owns, as
long as you may write there.

```console runnable
$ psql -c "\copy cc_t TO '/var/lib/postgresql/load/c.txt'"
COPY 4
$ stat -c '%n %U %G %a' /var/lib/postgresql/load/c.txt
/var/lib/postgresql/load/c.txt learner learner 644
```


That is the directory from the last lesson, owned by `postgres` with group `learner` and mode 775.
The server-side COPY wrote files there owned by `postgres`. The client-side copy writes a file there
owned by `learner`, because the writer is psql. The directory did not change; the process did.

## The statement psql builds

Backslash copy is a psql command, not a SQL statement. psql parses it, builds a real COPY statement
with `STDIN` or `STDOUT` in place of the path, sends that, and then streams the file through the
protocol. If you expected `--echo-hidden` to show you that statement, it does not - the backslash
command is handled before any query is built.

```console runnable
$ psql --echo-hidden -c "\copy cc_t TO '/home/learner/lab/cc/e.txt'"
COPY 4
```


There is a way to see the statement, and it is an error message, a few sections from now. For the
moment, take the shape on trust: `COPY cc_t TO STDOUT`, with the options you gave, and psql on the
other end of the stream writing the bytes into your file. Reading back in is the same thing mirrored
- `COPY cc_l FROM STDIN`, with psql feeding it.

```console runnable
$ psql -c "\copy cc_l FROM '/home/learner/lab/cc/out.txt'" -c "select count(*) from cc_l"
COPY 4
 count
-------
     4
(1 row)
$ psql -q -c "TRUNCATE cc_l"
```


Four rows read out of a file psql opened, four rows written into a table through one statement that
named no file at all. The second `-c` is there to prove the rows arrived in the same session, and
the `TRUNCATE` puts the load table back to empty for the next experiment.

## Why it needs no privilege

The server form needed membership in `pg_read_server_files` or `pg_write_server_files`, and those
are broad rights - any file the server's operating system user can touch. The client form needs
neither, because there is no server-side file in it. Here is a role with nothing but table
privileges.

```console runnable
$ psql -q -c "CREATE ROLE cc_u LOGIN PASSWORD 'labpass'" -c "GRANT ALL ON cc_t, cc_l TO cc_u"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cc_u -d learner -c "\copy cc_t TO '/home/learner/lab/cc/u.txt'"
COPY 4
$ stat -c '%n %U %G' /home/learner/lab/cc/u.txt
/home/learner/lab/cc/u.txt learner learner
```


`COPY 4` as `cc_u`, and the file it wrote is owned by `learner` - the operating system user running
psql, which has nothing to do with the database role. The database role decides whether you may read
the table. The operating system user decides whether you may write the file. Two different
questions, answered by two different systems.

The server form, as the same role, is still refused, and the hint at the bottom of that refusal is
the one this lesson is about.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cc_u -d learner -c "COPY cc_t TO '/var/lib/postgresql/load/u.txt'" 2>&1 | head -3
ERROR:  permission denied to COPY to a file
DETAIL:  Only roles with privileges of the "pg_write_server_files" role may COPY to a file.
HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
$ psql -tAc "select count(*) from pg_auth_members where member = 'cc_u'::regrole"
0
```


`pg_auth_members` has no row for `cc_u` at all - it is a member of nothing. And it loads a file just
fine.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cc_u -d learner -c "\copy cc_l FROM '/home/learner/lab/cc/in.txt'" -c "select count(*) from cc_l"
COPY 1
 count
-------
     1
(1 row)
$ psql -q -c "TRUNCATE cc_l"
```


This is the practical answer for an application account, a reporting account, or anybody you do not
want reading `/etc` through the database: give them table privileges and let them use the client
form. More on what those privileges are in [[roles-and-security]].

## Who reports what

When something goes wrong, the error tells you which end hit the problem, and knowing which end is
most of the debugging. A file that is not there is a client-side problem, and the message has no
`ERROR:` prefix because it did not come from the server.

```console runnable
$ psql -c "\copy cc_l FROM '/home/learner/lab/cc/nope.txt'" 2>&1 ; echo "exit $?"
/home/learner/lab/cc/nope.txt: No such file or directory
exit 1
```


Bare path, a colon, the system's own words, and psql exits 1. No `ERROR:`, no `CONTEXT:`, no
`HINT:`. Compare with the server-side version of the same mistake in the last lesson, which was an
`ERROR:` with a hint attached. A permission problem on the client side reads the same way.

```console runnable
$ psql -c "\copy cc_t TO '/root/x.txt'" 2>&1 | head -2
/root/x.txt: Permission denied
```


That is psql, running as you, failing to open a file under `/root`. The server was never asked.

A mistake in the backslash command itself never reaches the server either.

```console runnable
$ psql -c "\copy cc_t FROM" 2>&1 | head -2
\copy: parse error at end of line
```


Now the error that shows you the statement psql builds. Give it an option the server does not know,
and the server quotes the whole statement back.

```console runnable
$ psql -c "\copy cc_t TO '/home/learner/lab/cc/w.txt' WITH (FORMAT nope)" 2>&1 | head -2
ERROR:  COPY format "nope" not recognized
LINE 1: COPY  cc_t TO STDOUT WITH (FORMAT nope)
```


There it is: `COPY  cc_t TO STDOUT WITH (FORMAT nope)`, with two spaces where the column list would
have gone. The path you wrote is nowhere in it. That is the proof of what the backslash command does
with its argument.

One more client-side rule, and it is the one that catches people writing scripts: a backslash command
ends at the end of the line. There is no continuation.

```console runnable
$ printf '\\copy cc_t TO\n' > /home/learner/lab/cc/two.sql ; printf "  '/home/learner/lab/cc/x.txt'\n" >> /home/learner/lab/cc/two.sql
$ cat /home/learner/lab/cc/two.sql
\copy cc_t TO
  '/home/learner/lab/cc/x.txt'
$ psql -f /home/learner/lab/cc/two.sql 2>&1 | head -3
psql:/home/learner/lab/cc/two.sql:1: error: \copy: parse error at end of line
psql:/home/learner/lab/cc/two.sql:2: ERROR:  syntax error at or near "'/home/learner/lab/cc/x.txt'"
LINE 1: '/home/learner/lab/cc/x.txt'
```


Two errors from a two-line command. The first line parsed as a backslash copy with its argument
missing. The second line was then read as SQL, which is why the complaint about it is a syntax error
quoting a file path. Keep a backslash copy on one line, however long it gets. More psql rules in
[[psql-in-depth]].

## A bad line, a transaction and a stop

A bad line in the file is the server's problem, because the server is the one parsing values. The
error comes back with the line number counted in the file psql is reading, exactly as the server
form reported it.

```console runnable
$ printf '5\tepsilon\t50.00\nx\tbad\t1.00\n6\tzeta\t60.00\n' > /home/learner/lab/cc/bad.txt
$ psql -c "\copy cc_l FROM '/home/learner/lab/cc/bad.txt'" 2>&1 | head -2
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY cc_l, line 2, column id: "x"
$ psql -tAc "select count(*) from cc_l"
0
```


Same error, same context line, same all-or-nothing outcome: zero rows in the table. The options from
the last lesson work here too, because they are passed straight through to the real statement.

```console runnable
$ psql -c "\copy cc_l FROM '/home/learner/lab/cc/bad.txt' WITH (ON_ERROR ignore)" 2>&1 | head -2
NOTICE:  1 row was skipped due to data type incompatibility
COPY 2
$ psql -tAc "select count(*) from cc_l"
2
```


One notice, two rows loaded. Now the part that is specific to the client form: the copy runs in
whatever transaction the session is in, and a failure inside a transaction block poisons the rest of
it.

```console runnable
$ psql -q -c "TRUNCATE cc_l"
```


`BEGIN`, then the error, then the next statement refused because the transaction is already dead,
then `ROLLBACK` instead of `COMMIT` on the way out. If you are loading several files in one session
and you want all or none of them, that is the shape you want - and it is the reason a script that
loads twenty files without a transaction block can end up half loaded. More in [[transactions]].

By default psql keeps going after an error, which is what let the `select` above run at all. Turn
that off and the exit status changes with it.

```console runnable
$ psql -c "BEGIN" -c "\copy cc_l FROM '/home/learner/lab/cc/bad.txt'" -c "select count(*) from cc_l" -c "COMMIT" 2>&1 | head -8
BEGIN
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY cc_l, line 2, column id: "x"
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```


The `select` never ran, and psql exited 1. In a shell script that is the difference between a loader
that stops on the first bad file and one that reports success after loading nothing.

## The same options, and the query form

Everything in the option list of a real COPY is available, because it is the same option list.

```console runnable
$ psql -v ON_ERROR_STOP=1 -c "\copy cc_l FROM '/home/learner/lab/cc/bad.txt'" -c "select 'reached'" 2>&1 ; echo "exit $?"
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY cc_l, line 2, column id: "x"
exit 1
$ psql -c "\copy cc_t TO '/home/learner/lab/cc/h.csv' WITH (FORMAT csv, HEADER)"
COPY 4
```


Comma separated, a header line naming the three columns, and the null written as nothing at all
between two commas - that is CSV, and the next lesson is about the places it bites. The query form
works the same way, and it is the only form where the order of the file is yours to decide.

```console runnable
$ cat /home/learner/lab/cc/h.csv
id,name,amount
1,alpha,10.50
2,beta,20.00
3,,30.25
4,delta,40.00
$ psql -c "\copy (select id, upper(name) as name from cc_t where name is not null order by id) TO '/home/learner/lab/cc/q.txt'"
COPY 3
```


Three rows, upper-cased, in id order, from a filtered query. A column list works too.

```console runnable
$ cat /home/learner/lab/cc/q.txt
1	ALPHA
2	BETA
4	DELTA
$ psql -c "\copy cc_t (id, name) TO '/home/learner/lab/cc/cols.txt'"
COPY 4
```


Two columns out of three, with the null still written as backslash N because this is still the text
format. And there is an older option syntax, from before the parenthesised list existed, which psql
still accepts.

```console runnable
$ cat /home/learner/lab/cc/cols.txt
1	alpha
2	beta
3	\N
4	delta
$ psql -c "\copy cc_t TO '/home/learner/lab/cc/old.txt' WITH DELIMITER '|'" 2>&1 | head -2
COPY 4
```


`WITH DELIMITER '|'` with no parentheses - deprecated, documented, and still working. You will meet
it in old scripts. Write the parenthesised form in new ones.

## Through a program, and through the connection

The argument can be a program instead of a file, and the program runs on your machine, as you.

```console runnable
$ cat /home/learner/lab/cc/old.txt 2>&1 | head -2
1|alpha|10.50
2|beta|20.00
$ psql -c "\copy cc_t TO PROGRAM 'gzip -c > /home/learner/lab/cc/t.gz'"
COPY 4
```


Four rows into `gzip`, a compressed file owned by `learner`, and the same four lines back out of it.
That is the one-liner for a compressed export, and nothing on the server knew about it.

The server has a matching feature, `COPY ... TO PROGRAM`, which runs the program on the server as
the server's operating system user. It is gated behind a role of its own, and the refusal names it.

```console runnable
$ stat -c '%n %U %G' /home/learner/lab/cc/t.gz ; zcat /home/learner/lab/cc/t.gz | head -2
/home/learner/lab/cc/t.gz learner learner
1	alpha	10.50
2	beta	20.00
```


`pg_execute_server_program` - a third predefined role, the strongest of the three, and the hint
points at the client-side forms again. If what you actually wanted was to compress an export, the
`\copy ... TO PROGRAM` above did it without anybody granting anything.

The plain connection forms work from the shell as well, which is how a loader in a pipeline usually
looks.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cc_u -d learner -c "COPY cc_t TO PROGRAM 'wc -l'" 2>&1 | head -3
ERROR:  permission denied to COPY to or from an external program
DETAIL:  Only roles with privileges of the "pg_execute_server_program" role may COPY to or from an external program.
HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
$ printf '7\teta\t70.00\n' | psql -c "\copy cc_l FROM STDIN"
COPY 1
```


One row piped into psql's standard input, and the table holds it. The other direction writes to
psql's standard output, so a pipe gets the rows and nothing else.

```console runnable
$ psql -tA -F '|' -c "select * from cc_l order by id"
7|eta|70.00
```


There is a second spelling for the output side, `pstdout`, which means psql's own standard output
rather than wherever `\o` has sent query results. In a script that is doing both, the difference
matters.

```console runnable
$ psql -c "\copy cc_t TO STDOUT" | head -2
1	alpha	10.50
2	beta	20.00
$ printf '\\o /home/learner/lab/cc/o.txt\nselect count(*) from cc_t;\n\\copy cc_t TO pstdout\n' > /home/learner/lab/cc/p.sql
$ cat /home/learner/lab/cc/p.sql
\o /home/learner/lab/cc/o.txt
select count(*) from cc_t;
\copy cc_t TO pstdout
$ psql -q -f /home/learner/lab/cc/p.sql | head -2
1	alpha	10.50
2	beta	20.00
```


The `select` went into the file `\o` named, formatted as a table. The copy went to the terminal,
because `pstdout` ignores `\o`. Swap `pstdout` for `stdout` and the rows would have joined the
count in the file.

That is every file this lesson wrote.

```console runnable
$ cat /home/learner/lab/cc/o.txt
 count
-------
     4
(1 row)
```


Fifteen of them, and one is worth a second look: `w.txt` is the file from the failed option list.
psql opened it before it sent the statement, the server rejected the statement, and the empty file
stayed behind. A loader that retries on error should not assume the absence of a file means the copy
never started.

## Other engines

MySQL has both ends too, and the client-side one is switched off at both ends by default. Start with
a file and a table.

```console runnable
$ ls -1 /home/learner/lab/cc
bad.txt
cols.txt
e.txt
h.csv
in.txt
o.txt
old.txt
out.txt
p.sql
q.txt
rel.txt
t.gz
two.sql
u.txt
w.txt
$ printf '1\talpha\n2\tbeta\n' > /home/learner/lab/cc/m.txt
$ mysql -e "drop table if exists learner.cc_m" ; mysql learner -e "create table cc_m (id int, name varchar(20))"
```


`local_infile` is `0` - the server will not accept a local load - and `secure_file_priv` is the
directory the server-side form is pinned to, from the last lesson. Ask for a local load with the
client flag on and the server still says no.

```console runnable
$ mysql -B -N -e "select @@global.local_infile, @@global.secure_file_priv"
0	/var/lib/mysql-files/
```


The number is 3948 and the sentence names both sides. Turn the server side on and leave the client
side alone, and the refusal moves to the client, with a different number.

```console runnable
$ mysql --local-infile=1 learner -e "load data local infile '/home/learner/lab/cc/m.txt' into table cc_m" 2>&1 | head -2
ERROR 3948 (42000) at line 1: Loading local data is disabled; this must be enabled on both the client and server sides
$ mysql -e "set global local_infile = on"
```


2068, from the client library, which will not send a file unless it was asked to. Turn both on and
the load goes through.

```console runnable
$ mysql learner -e "load data local infile '/home/learner/lab/cc/m.txt' into table cc_m" 2>&1 | head -2
ERROR 2068 (HY000) at line 1: LOAD DATA LOCAL INFILE file request rejected due to restrictions on access.
$ mysql --local-infile=1 learner -e "load data local infile '/home/learner/lab/cc/m.txt' into table cc_m"
```


The other direction has no client-side statement at all. There is no `LOAD DATA` in reverse: the
server-side `SELECT ... INTO OUTFILE` writes a file where the server allows, and if you want a file
on your own machine you redirect the client's output like any other command.

```console runnable
$ mysql -B -N learner -e "select * from cc_m"
1	alpha
2	beta
```


Tab separated, because that is what the client prints with `-B -N`. It is not a COPY format and it
will not survive a value containing a tab, which is the reason the proper client-side load exists in
the first place. Put the setting back the way it was.

```console runnable
$ mysql -B -N learner -e "select * from cc_m" > /home/learner/lab/cc/m_out.txt ; cat /home/learner/lab/cc/m_out.txt
1	alpha
2	beta
```


SQLite has no server, so every load is a client-side load and the question never comes up. The shell
reads the file itself.

```console runnable
$ mysql -e "set global local_infile = off" ; mysql -e "drop table learner.cc_m" ; mysql -B -N -e "select @@global.local_infile"
0
$ printf 'id,name\n1,alpha\n2,beta\n' > /home/learner/lab/cc/s.csv
```


Two rows, and a table the shell invented from the header line with every column typed `TEXT` - which
is the thing to watch for, because the next lesson shows what the same file does to a table you
declared yourself. Writing out is a pair of dot commands.

```console runnable
$ rm -f /home/learner/lab/cc/cc.db ; sqlite3 /home/learner/lab/cc/cc.db ".import --csv /home/learner/lab/cc/s.csv t" "select count(*) from t;"
2
$ sqlite3 /home/learner/lab/cc/cc.db ".schema t"
CREATE TABLE IF NOT EXISTS "t"(
"id" TEXT, "name" TEXT);
```


Header on, comma separated, straight into a file, with the flags given on the command line instead
of as dot commands. Clean up.

```console runnable
$ sqlite3 -csv -header /home/learner/lab/cc/cc.db ".output /home/learner/lab/cc/s_out.csv" "select * from t;" ; cat /home/learner/lab/cc/s_out.csv
id,name
1,alpha
2,beta
$ rm -f /home/learner/lab/cc/cc.db
$ psql -q -c "DROP TABLE cc_t, cc_l" -c "DROP ROLE cc_u"
$ rm -rf /home/learner/lab/cc ; sudo rm -rf /var/lib/postgresql/load
```


Backslash copy is the form you will use most, and the reason is in the first block of this lesson:
it works on the files you actually have, from the account you actually have, with no privilege
anybody has to grant. The server-side form is for files that are already on the server and for
loads big enough that one network hop per block matters - which is [[large-tables]] - and the
driver-level equivalent, which is the same `COPY ... FROM STDIN` without psql in the middle, is in
[[from-application-code]].
## Check yourself

```quiz
id: cc-who-opens
question: "In a backslash copy, which process opens the file, and as which user?"
options:
  - text: psql, as the operating system user who started it
    correct: true
  - text: The server, as its own operating system user
    correct: false
  - text: The server, as the operating system user matching the database role
    correct: false
  - text: psql, as the operating system user the database role is named after
    correct: false
explain: "That one fact explains the rest. The path is resolved on your machine, the file is owned by you, no server-side privilege is involved, and a missing file is reported by psql rather than by the server."
```

```quiz
id: cc-what-is-sent
question: "What does psql send to the server for a backslash copy of a table to a file?"
options:
  - text: COPY the_table TO STDOUT with the options you gave, and then reads the stream
    correct: true
  - text: The same statement with the path in it, which the server opens
    correct: false
  - text: One INSERT per row
    correct: false
  - text: Nothing; psql reads the table with a SELECT and formats the output itself
    correct: false
explain: "An option the server does not recognise makes it quote the statement back, which is how you can see it. The path appears nowhere in it, because the path is the client's business."
```

```quiz
id: cc-relative
question: "A relative path works with the client form and is refused by the server form. Why?"
options:
  - text: The client resolves it against the directory psql was started in; the server has no directory it could sensibly use
    correct: true
  - text: The client resolves it against your home directory; the server resolves it against the data directory
    correct: false
  - text: Both resolve it against the data directory, but the server checks permissions first
    correct: false
  - text: The server would accept it if the path existed
    correct: false
explain: "The server's refusal is a flat statement that a relative path is not allowed, not a permission error. Writing the absolute path is the fix, and it is why server-side load scripts are full of them."
```

```quiz
id: cc-privilege
question: "Which database privilege does the client form need?"
options:
  - text: Only the table privilege the direction requires
    correct: true
  - text: Membership in pg_read_server_files for loading and pg_write_server_files for unloading
    correct: false
  - text: Membership in pg_write_server_files for both directions
    correct: false
  - text: Superuser
    correct: false
explain: "The role needs SELECT to unload and INSERT to load, and nothing else. The predefined roles exist for the server-side forms, where the server touches the filesystem - and granting one of them hands over every file the server's user can reach."
```

```quiz
id: cc-whose-error
question: "A copy reports a bare path followed by no such file or directory. Which end failed?"
options:
  - text: The client, which is why the message has no ERROR prefix and no hint
    correct: true
  - text: The server, which strips the prefix for file errors
    correct: false
  - text: Either; the message is the same from both
    correct: false
  - text: The client, but the server logged it too
    correct: false
explain: "Server messages arrive with a severity, often a detail and a hint. A bare path and a system error string is psql talking. Looking for that line in the server log is a long afternoon."
```

```quiz
id: cc-one-line
question: "What happens to a backslash copy wrapped across two lines for readability?"
options:
  - text: The first line is a parse error with the argument missing, and the second line is then read as SQL
    correct: true
  - text: psql joins the lines, as it does for a SQL statement
    correct: false
  - text: The copy runs, and the second line is ignored
    correct: false
  - text: psql waits for a terminating semicolon
    correct: false
explain: "A backslash command ends at the end of the line - there is no continuation character. The second error, a syntax error quoting a file path, is the telltale sign of a wrapped one in a script."
```

```quiz
id: cc-transaction
question: "A backslash copy in a transaction block hits a bad line. What is the state of the session?"
options:
  - text: The transaction is aborted, every later statement in it is refused, and the block ends in a rollback
    correct: true
  - text: The copy rolled back on its own and the transaction carries on
    correct: false
  - text: The rows before the bad line stayed, and the transaction carries on
    correct: false
  - text: psql exits
    correct: false
explain: "That is ordinary transaction behaviour, and it is the tool for loading several files all or nothing. Without the block, each copy is its own statement, so a script that loads twenty files can stop halfway and leave nineteen loaded."
```

```quiz
id: cc-program
question: "A client-side copy to a program - where does the program run, and who may do it?"
options:
  - text: On the client, as the user running psql, and anybody who may read the table
    correct: true
  - text: On the server, as the server's user, and only a member of pg_execute_server_program
    correct: false
  - text: On the client, but only a member of pg_execute_server_program
    correct: false
  - text: On the server, as the user running psql
    correct: false
explain: "Nothing on the server knows about it, which is why a compressed export needs no grant. The server has its own program form, and the role that gates it is the strongest of the three predefined file roles - it runs a command as the server's operating system user."
```

```quiz
id: cc-pstdout
question: "What is the difference between stdout and pstdout as a copy destination?"
options:
  - text: The second always means psql's own standard output, even while a query output redirection is in force
    correct: true
  - text: The second means the server's standard output
    correct: false
  - text: The second is the older spelling of the same thing
    correct: false
  - text: The second writes the rows as a formatted table
    correct: false
explain: "With a query output redirection in force, a copy to the first spelling joins the query results in the file while the second still goes to the terminal. In a script doing both, that is the difference between a clean data file and one with a row count at the top."
```

```mistakes
- mistake: Hunting for the filename in the server log
  fix: Look at psql instead. The server never saw the path - what it got was a copy to or from the connection, and that is all its log will show.
- mistake: Expecting the file the client wrote to be owned by the server
  fix: Remember which process writes. The client form writes as you, with your umask, in your current directory if the path is relative. The server form writes as the server's user, wherever the server can reach.
- mistake: Using a relative path with the server form
  fix: Write the absolute path. The server refuses a relative one outright, with no permission error and nothing to debug.
- mistake: Granting a file role to an application account
  fix: Have it use the client form. A role with table privileges and nothing else can load and unload all day, while a role with the read file role can read any file the server's user can read.
- mistake: Wrapping a long backslash copy over two lines
  fix: Keep it on one line. The continuation does not exist, and the second line gets parsed as SQL, which makes the second error look unrelated to the first.
- mistake: Loading several files in one session and expecting all or nothing
  fix: Wrap them in a transaction block. Each copy is one statement, so without the block a failure on the tenth file leaves nine loaded.
- mistake: Leaving the stop-on-error setting off in a loader script
  fix: Pass it. By default psql carries on after an error and exits 0, so a cron job can report success after loading nothing.
- mistake: Treating a missing output file as proof the copy never started
  fix: Check for an empty one. psql opens the destination before the server has validated the statement, so a rejected option list can leave a zero-length file behind.
- mistake: Expecting the hidden-query echo to show the statement
  fix: Trigger an option error instead. The backslash command is handled inside psql before any query is built, so the echo shows nothing, while the server quotes the statement back in full when it rejects an option.
- mistake: Exporting from MySQL by redirecting the client's output
  fix: Use a real format for anything you will load back. The batch output is tab separated with no quoting, so one value containing a tab or a newline makes the file unreadable.
```

## Practice

```task
id: xk-both-ends
title: "The same path, both ends"
goal: |
  Work in `/home/learner/lab/cc-lab/both`. The setup has built `xk_t (id int, name text)` with three
  rows and an empty `xk_c` with the same columns.

  Unload `xk_t` into `t.txt` in the task folder with the client-side copy, then try to load that same
  file back with the server-side statement, then load it back with the client-side form.

  Write four files:

  1. `tag.txt`: one line, the command tag the unload printed.
  2. `owner.txt`: one line, the owning user, the owning group and the octal mode of `t.txt`, space separated.
  3. `denied.txt`: two lines, the error and the hint the server-side load gave.
  4. `back.txt`: one line, pipe separated - the number of rows in `xk_c` and the number of rows of `xk_t` that are not in it.
folder: /home/learner/lab/cc-lab/both
setup: |
  mkdir -p /home/learner/lab/cc-lab/both
  rm -f /home/learner/lab/cc-lab/both/*.txt
  psql -q -c "DROP TABLE IF EXISTS xk_t, xk_c" 2>/dev/null
  psql -q -c "CREATE TABLE xk_t (id int, name text)" 2>/dev/null
  psql -q -c "INSERT INTO xk_t VALUES (1, 'alpha'), (2, 'beta'), (3, 'gamma')" 2>/dev/null
  psql -q -c "CREATE TABLE xk_c (LIKE xk_t)" 2>/dev/null
hints:
  - 'The client-side form is a psql command, so it goes inside the -c argument like a statement would.'
  - 'stat -c with its percent escapes prints the owner, the group and the mode in one line.'
  - 'The server-side refusal is an error and a hint, and both go to standard error.'
checks:
  - name: Three rows went out through the client
    run: cd /home/learner/lab/cc-lab/both && test -s tag.txt && cat tag.txt
    expect: "COPY 3"
  - name: The file belongs to you
    run: cd /home/learner/lab/cc-lab/both && test -s owner.txt && cat owner.txt
    expect: "learner learner 644"
  - name: The server could not read the same path
    run: cd /home/learner/lab/cc-lab/both && test -s denied.txt && cat denied.txt
    expect: |
      ERROR:  could not open file "/home/learner/lab/cc-lab/both/t.txt" for reading: Permission denied
      HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
  - name: The client form loaded every row
    run: cd /home/learner/lab/cc-lab/both && test -s back.txt && cat back.txt
    expect: "3|0"
solution: |
  cd ~/lab/cc-lab/both
  psql -c "\copy xk_t TO '/home/learner/lab/cc-lab/both/t.txt'" > tag.txt
  stat -c '%U %G %a' t.txt > owner.txt
  psql -c "COPY xk_c FROM '/home/learner/lab/cc-lab/both/t.txt'" 2>&1 | head -2 > denied.txt
  psql -q -c "\copy xk_c FROM '/home/learner/lab/cc-lab/both/t.txt'"
  psql -q -tA -F '|' -c "select (select count(*) from xk_c), (select count(*) from (select * from xk_t except select * from xk_c) d)" > back.txt
  cat tag.txt owner.txt denied.txt back.txt
```

```task
id: xk-who-may
title: "A role with nothing but the table"
goal: |
  Work in `/home/learner/lab/cc-lab/who`. The setup has built `xk_r (id int, note text)` with four
  rows, a login role `xk_u` with the password `labpass` and every privilege on that table, and the
  server-writable directory `/var/lib/postgresql/xload`.

  Connect over TCP as `xk_u` and unload the table into `u.txt` in the task folder with the
  client-side form, then try the server-side form into `/var/lib/postgresql/xload/u.txt`, and show
  that the role is a member of nothing.

  Write four files:

  1. `tag.txt`: one line, the command tag the client-side unload printed.
  2. `owner.txt`: one line, the owning user and group of `u.txt`, space separated.
  3. `denied.txt`: three lines, the error, the detail and the hint from the server-side attempt.
  4. `members.txt`: one line, the number of rows `pg_auth_members` has for that role.
folder: /home/learner/lab/cc-lab/who
setup: |
  mkdir -p /home/learner/lab/cc-lab/who
  rm -f /home/learner/lab/cc-lab/who/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xload
  psql -q -c "DROP TABLE IF EXISTS xk_r" 2>/dev/null
  psql -q -c "DROP ROLE IF EXISTS xk_u" 2>/dev/null
  psql -q -c "CREATE TABLE xk_r (id int, note text)" 2>/dev/null
  psql -q -c "INSERT INTO xk_r SELECT g, 'n' || g FROM generate_series(1,4) g" 2>/dev/null
  psql -q -c "CREATE ROLE xk_u LOGIN PASSWORD 'labpass'" -c "GRANT ALL ON xk_r TO xk_u" 2>/dev/null
hints:
  - 'PGPASSWORD=labpass psql -h 127.0.0.1 -U xk_u -d learner opens a session as that role.'
  - 'The owner of the file is the operating system user running psql, not the database role.'
  - 'A role that was granted nothing has no row at all in pg_auth_members, so the count is a number and not an error.'
checks:
  - name: The plain role unloaded the table
    run: cd /home/learner/lab/cc-lab/who && test -s tag.txt && cat tag.txt
    expect: "COPY 4"
  - name: The file belongs to the operating system user
    run: cd /home/learner/lab/cc-lab/who && test -s owner.txt && cat owner.txt
    expect: "learner learner"
  - name: The server-side form named the role it wanted
    run: cd /home/learner/lab/cc-lab/who && test -s denied.txt && cat denied.txt
    expect: |
      ERROR:  permission denied to COPY to a file
      DETAIL:  Only roles with privileges of the "pg_write_server_files" role may COPY to a file.
      HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
  - name: The role is a member of nothing
    run: cd /home/learner/lab/cc-lab/who && test -s members.txt && cat members.txt
    expect: "0"
solution: |
  cd ~/lab/cc-lab/who
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xk_u -d learner -c "\copy xk_r TO '/home/learner/lab/cc-lab/who/u.txt'" > tag.txt
  stat -c '%U %G' u.txt > owner.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xk_u -d learner -c "COPY xk_r TO '/var/lib/postgresql/xload/u.txt'" 2>&1 | head -3 > denied.txt
  psql -q -tAc "select count(*) from pg_auth_members where member = 'xk_u'::regrole" > members.txt
  cat tag.txt owner.txt denied.txt members.txt
```

```task
id: xk-errors-and-stop
title: "Four ways a loader goes wrong"
goal: |
  Work in `/home/learner/lab/cc-lab/errs`. The setup has built `xk_l (id int, name text)` with no
  rows and a file `bad.txt` in the task folder whose second of three lines has a word where the id
  belongs.

  Collect four failures. Ask the client-side form for a file that does not exist and record the exit
  status. Write a two-line backslash copy into `two.sql` and run it with the file option, naming the
  script by its bare name from inside the task folder. Load `bad.txt` inside a transaction block,
  with a count after it and a commit at the end. Then load it
  again with the stop-on-error setting turned on, followed by a select, and record the exit status.

  Write four files:

  1. `missing.txt`: two lines, what psql said about the file that is not there, and the word exit followed by the status.
  2. `two.txt`: two lines, the first two lines of what the two-line script produced.
  3. `txn.txt`: five lines, everything the transaction block printed.
  4. `stop.txt`: one line, the word exit followed by the status, and nothing else.
folder: /home/learner/lab/cc-lab/errs
setup: |
  mkdir -p /home/learner/lab/cc-lab/errs
  rm -f /home/learner/lab/cc-lab/errs/*.txt /home/learner/lab/cc-lab/errs/*.sql
  psql -q -c "DROP TABLE IF EXISTS xk_l" 2>/dev/null
  psql -q -c "CREATE TABLE xk_l (id int, name text)" 2>/dev/null
  printf '1\talpha\nx\tbad\n3\tgamma\n' > /home/learner/lab/cc-lab/errs/bad.txt
hints:
  - 'echo "exit $?" right after the psql call puts the status in the same stream as the message.'
  - 'printf twice, with the second call appending, writes a two-line file without a heredoc.'
  - 'Four -c arguments in one psql call run in one session, which is what keeps the transaction block together.'
  - 'The stop-on-error setting is a psql variable, set with -v on the command line.'
checks:
  - name: The client reported the missing file and psql exited 1
    run: cd /home/learner/lab/cc-lab/errs && test -s missing.txt && cat missing.txt
    expect: |
      /home/learner/lab/cc-lab/errs/nope.txt: No such file or directory
      exit 1
  - name: The wrapped command failed twice
    run: cd /home/learner/lab/cc-lab/errs && test -s two.txt && cat two.txt
    expect: |
      psql:two.sql:1: error: \copy: parse error at end of line
      psql:two.sql:2: ERROR:  syntax error at or near "'/home/learner/lab/cc-lab/errs/x.txt'"
  - name: The bad line killed the transaction
    run: cd /home/learner/lab/cc-lab/errs && test -s txn.txt && cat txn.txt
    expect: |
      BEGIN
      ERROR:  invalid input syntax for type integer: "x"
      CONTEXT:  COPY xk_l, line 2, column id: "x"
      ERROR:  current transaction is aborted, commands ignored until end of transaction block
      ROLLBACK
  - name: With stop-on-error the select never ran
    run: cd /home/learner/lab/cc-lab/errs && test -s stop.txt && cat stop.txt
    expect: "exit 1"
solution: |
  cd ~/lab/cc-lab/errs
  psql -c "\copy xk_l FROM '/home/learner/lab/cc-lab/errs/nope.txt'" > missing.txt 2>&1 ; echo "exit $?" >> missing.txt
  printf '\\copy xk_l TO\n' > two.sql
  printf "  '/home/learner/lab/cc-lab/errs/x.txt'\n" >> two.sql
  psql -f two.sql 2>&1 | head -2 > two.txt
  psql -c "BEGIN" -c "\copy xk_l FROM '/home/learner/lab/cc-lab/errs/bad.txt'" -c "select count(*) from xk_l" -c "COMMIT" 2>&1 | head -5 > txn.txt
  psql -v ON_ERROR_STOP=1 -c "\copy xk_l FROM '/home/learner/lab/cc-lab/errs/bad.txt'" -c "select 'reached'" > /dev/null 2>&1 ; echo "exit $?" > stop.txt
  cat missing.txt two.txt txn.txt stop.txt
```
