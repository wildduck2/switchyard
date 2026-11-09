---
id: copy-from-the-client
title: "Copying from the client"
summary: 'Load and save data with \copy, and say how it differs from a server side COPY.'
minutes: 40
objectives:
  - "Load a CSV file into a table with the client side copy command, and read the row count it prints"
  - "Say which of the two copy commands reads the file, which directory a relative path resolves against, and which operating system account the file ends up owned by"
  - "Choose the format, the delimiter, the header handling and the null text for the data you actually have"
  - "Decide what a row the server will not accept should do, and name the three answers and the one kind of failure none of them covers"
---

The module on [[loading-and-unloading-data]] covered the `COPY` statement. This lesson is about the other copy, the one with a backslash in front of it, and about the single difference between them that explains everything else.

`COPY` is SQL. The server carries it out, so the server opens the file, which means the path is a path on the server's machine, the reading is done by the operating system account the server runs as, and a role needs a privilege to ask for it at all. `\copy` is a meta-command. As the first lesson of this module established, the client reads it and the server never sees it; what the client sends instead is `COPY ... FROM STDIN`, and then it opens the file itself and streams the bytes up the connection it already has.

That one sentence answers every question in the lesson. Which file is read, which directory a relative name resolves against, who owns a file that gets written, which role may do it, what appears in the server log, and what a backup script should use are all the same question asked six ways.

The options are the same in both, because the client passes them straight through. So this lesson spends its time on the difference and then on the options, since the options are where the data actually lives.

## The lab

One cluster on port 5965 with a database called `shop` and a schema called `app` holding a table of three columns, a second table to load into and a third for the delimiter example. The cluster logs every statement with no prefix, which is how the claim about what the server received gets settled. A role called `app1` holds select and insert on the tables and nothing else. Beside the cluster there is a MySQL instance of this lab's own on port 3307, a database on the course server, and a SQLite file.

The files to load are a comma separated one with a header, a tab separated one in the default format, and several deliberately broken ones.

```console runnable
$ cat items.csv
id,sku,price
1,AA-1,4.50
2,BB-2,19.00
3,CC-3,7.25
```

```console runnable
$ sed -n l items.txt
1\tAA-1\t4.50$
2\tBB-2\t19.00$
3\tCC-3\t\\N$
```

The tab separated file is the format `COPY` uses when nothing is specified: a tab between the columns, and a backslash and a capital N where a value is null.

```console runnable
$ psql -w -X -c "\d app.items"
                    Table "app.items"
 Column |     Type      | Collation | Nullable | Default 
--------+---------------+-----------+----------+---------
 id     | integer       |           | not null | 
 sku    | text          |           | not null | 
 price  | numeric(10,2) |           |          | 
Indexes:
    "items_pkey" PRIMARY KEY, btree (id)
```

## One job and two commands

The client side form reads the file in the client and prints the row count the server sent back.

```console runnable
$ psql -w -X -c "\copy app.items from 'items.csv' with (format csv, header)"
COPY 3
```

```console runnable
$ psql -w -X -tAc "select count(*) from app.items"
3
```

The server side form does the same job and wants an absolute path, because a relative one does not mean what you would guess and is the subject of a section of its own below.

```console runnable
$ psql -w -X -c "truncate app.items" -c "copy app.items from '/home/learner/lab/co1/items.csv' with (format csv, header)"
TRUNCATE TABLE
COPY 3
```

Now the same two commands as a role that is not a superuser. The first is refused, and the refusal is worth reading in full because it contains the answer.

```console runnable
$ psql -w -X -U app1 -c "copy app.items from '/home/learner/lab/co1/items.csv' with (format csv, header)"
ERROR:  permission denied to COPY from a file
DETAIL:  Only roles with privileges of the "pg_read_server_files" role may COPY from a file.
HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
```

```console runnable
$ psql -w -X -q -c "truncate app.items"
```

```console runnable
$ psql -w -X -U app1 -c "\copy app.items from 'items.csv' with (format csv, header)"
COPY 3
```

The hint in that refusal is the whole lesson in two sentences. Anyone may copy to standard output or from standard input, because that is the client's own connection and the client already has permission to send and receive rows. Reading or writing a file on the server is a different thing, and it is restricted because a role that could read any file the server can read would be reading the authentication file and the data directory.

Copying the other way to standard output needs no privilege either, which is why a report that has to come out as CSV never needs anything granted.

```console runnable
$ psql -w -X -U app1 -c "copy app.items to stdout with (format csv)"
1,AA-1,4.50
2,BB-2,19.00
3,CC-3,7.25
```

The privilege that lifts the restriction is membership in a predefined role, as the module on [[roles-and-security]] describes. Grant it and the server side form works.

```console runnable
$ psql -w -X -q -c "truncate app.items" -c "grant pg_read_server_files to app1"
```

```console runnable
$ psql -w -X -U app1 -c "copy app.items from '/home/learner/lab/co1/items.csv' with (format csv, header)"
COPY 3
```

Granting it is rarely the right answer. It is a cluster-wide read of the server's filesystem, handed out so that one load can skip a streaming step.

## What the server received

The claim is that the client side form sends a statement with `STDIN` in it rather than the path. The cluster logs every statement, so take a copy of the log, run one command, and read what arrived.

```console runnable
$ cp pg.log b1.log
```

```console runnable
$ psql -w -X -q -c "truncate app.items" -c "\copy app.items from 'items.csv' with (format csv, header)" > /dev/null
```

```console runnable
$ diff b1.log pg.log | grep "statement:"
> LOG:  statement: truncate app.items
> LOG:  statement: COPY  app.items FROM STDIN with (format csv, header)
```

The path is nowhere in it. The client rewrote the command as a copy from standard input and streamed the file's bytes after it.

The server side form logs the statement as it was written, path and all.

```console runnable
$ cp pg.log b2.log
```

```console runnable
$ psql -w -X -q -c "truncate app.items" -c "copy app.items from '/home/learner/lab/co1/items.csv' with (format csv, header)" > /dev/null
```

```console runnable
$ diff b2.log pg.log | grep "statement:"
> LOG:  statement: truncate app.items
> LOG:  statement: copy app.items from '/home/learner/lab/co1/items.csv' with (format csv, header)
```

That difference matters twice. An audit of a server log, as the lesson on auditing in the module on [[roles-and-security]] measured, can tell you that a client loaded rows and cannot tell you which file they came from, because the server was never told. And a client side load works against a server you have no shell access to at all, which is the usual case.

## Which directory

A relative path in the client side form resolves against the client's own working directory, which is what anybody would expect. A relative path in the server side form resolves against the server's working directory, which is the data directory, and that is the surprise.

```console runnable
$ psql -w -X -c "copy app.target from 'sub/inner.csv' with (format csv, header)"
ERROR:  could not open file "sub/inner.csv" for reading: No such file or directory
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```

```console runnable
$ psql -w -X -c "\copy app.target from 'sub/inner.csv' with (format csv, header)"
COPY 1
```

The file is sitting right there in the subdirectory, and the client found it. To prove where the server was looking, put a copy of the same file in the data directory and ask again with the bare name.

```console runnable
$ cp sub/inner.csv d/inner.csv
```

```console runnable
$ psql -w -X -c "truncate app.target" -c "copy app.target from 'inner.csv' with (format csv, header)"
TRUNCATE TABLE
COPY 1
```

So a relative path in a `COPY` statement is relative to the data directory. Never write one. The error for a path that does not exist carries the same hint as the privilege refusal, which is the server telling you that you probably wanted the other command.

```console runnable
$ psql -w -X -c "\copy app.target from 'nosuch.csv' with (format csv)" > e1.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat e1.txt
nosuch.csv: No such file or directory
```

```console runnable
$ psql -w -X -c "copy app.target from '/home/learner/lab/co1/nosuch.csv' with (format csv)"
ERROR:  could not open file "/home/learner/lab/co1/nosuch.csv" for reading: No such file or directory
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```

The two failures differ in shape as well as in wording. The client side one is a client error, one line with no `ERROR` prefix and no state code, because no statement was ever sent. Both exit with status one.

## Which user writes the file

Writing goes the same way round. The client side form writes the file as the person running the client.

```console runnable
$ psql -w -X -c "\copy app.items to 'out1.csv' with (format csv, header)"
COPY 3
```

```console runnable
$ cat out1.csv
id,sku,price
1,AA-1,4.50
2,BB-2,19.00
3,CC-3,7.25
```

To see the other half, the two commands have to run against a server that is not running as you. The course cluster on this machine runs as its own operating system account, so writing the same one-row result both ways and looking at the two files settles it.

```console runnable
$ psql -w -X -h /var/run/postgresql -p 5432 -d postgres -c "copy (select 1 as n) to '/var/tmp/co-server.csv' with (format csv)"
COPY 1
```

```console runnable
$ psql -w -X -h /var/run/postgresql -p 5432 -d postgres -c "\copy (select 1 as n) to '/var/tmp/co-client.csv' with (format csv)"
COPY 1
```

```console runnable
$ stat -c '%U %a %n' /var/tmp/co-server.csv /var/tmp/co-client.csv
postgres 644 /var/tmp/co-server.csv
learner 644 /var/tmp/co-client.csv
```

The server wrote one file and the client wrote the other, and the ownership says which. This is the reason a nightly export written with `COPY ... TO` lands in a directory the application cannot read, and why the fix is almost always to use the client side form rather than to loosen the directory.

## The shape of the data

Everything from here on is options, and they are the same options in both commands because the client passes them through untouched.

With nothing specified the format is the text one: tab separated, with a backslash and a capital N for null.

```console runnable
$ psql -w -X -c "\copy app.items to stdout"
1	AA-1	4.50
2	BB-2	19.00
3	CC-3	7.25
```

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items from 'items.txt'"
TRUNCATE TABLE
COPY 3
```

```console runnable
$ psql -w -X -c "select * from app.items order by id"
 id | sku  | price 
----+------+-------
  1 | AA-1 |  4.50
  2 | BB-2 | 19.00
  3 | CC-3 |      
(3 rows)
```

The CSV format is the one for anything that came from or is going to a spreadsheet or another system. A header line is written on the way out and skipped on the way in only if it is asked for.

```console runnable
$ psql -w -X -c "\copy app.items to stdout with (format csv, header)"
id,sku,price
1,AA-1,4.50
2,BB-2,19.00
3,CC-3,
```

The text used for null is separate from the format, and defaults to the empty string in CSV, which is why the null price above came out as nothing at all. Say what you want it to be when the difference between empty and absent matters.

```console runnable
$ psql -w -X -c "\copy app.items to stdout with (format csv, null 'NULL')"
1,AA-1,4.50
2,BB-2,19.00
3,CC-3,NULL
```

Quoting on the way out is minimal by default, and can be forced for every column, which is what a consumer that cannot tell a number from a string of digits needs.

```console runnable
$ psql -w -X -c "\copy app.items to stdout with (format csv, force_quote *)"
"1","AA-1","4.50"
"2","BB-2","19.00"
"3","CC-3",
```

A column list restricts both directions. On the way out it chooses the columns; on the way in it says which columns the file's fields correspond to, and the columns left out take their defaults.

```console runnable
$ psql -w -X -c "\copy app.items (id, sku) to stdout with (format csv)"
1,AA-1
2,BB-2
3,CC-3
```

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items (id, sku) from 'two.csv' with (format csv, header)"
TRUNCATE TABLE
COPY 1
```

```console runnable
$ psql -w -X -c "select * from app.items"
 id | sku  | price 
----+------+-------
  5 | EE-5 |      
(1 row)
```

The delimiter, the quote character and the escape character are options too, so a semicolon separated file with a quoted field containing a semicolon loads without any preparation.

```console runnable
$ psql -w -X -c "\copy app.semi from 'semi.csv' with (format csv, delimiter ';', header)"
COPY 2
```

```console runnable
$ psql -w -X -c "select * from app.semi order by id"
 id |     note     
----+--------------
  1 | plain
  2 | has ; inside
(2 rows)
```

The header option takes a third value, which is the one to use in anything automated: rather than skipping the first line it checks that the names in it are the columns of the table, in order, and refuses the load if they are not.

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items from 'swapped.csv' with (format csv, header match)"
TRUNCATE TABLE
ERROR:  column name mismatch in header line field 1: got "sku", expected "id"
CONTEXT:  COPY items, line 1: "sku,id,price"
```

```console runnable
$ psql -w -X -c "\copy app.items from 'items.csv' with (format csv, header match)"
COPY 3
```

That is worth turning on everywhere. A file whose columns have been reordered by whoever generated it loads perfectly well without it, into the wrong columns, as long as the types happen to be compatible.

## The binary format

There is a third format, which is the server's own on-the-wire representation of each value written out with no parsing or formatting at all.

```console runnable
$ psql -w -X -c "\copy app.items to 'items.bin' with (format binary)"
COPY 3
```

```console runnable
$ head -c 11 items.bin | od -c | head -2
0000000   P   G   C   O   P   Y  \n 377  \r  \n  \0
0000013
```

It is recognisable by its header, it is faster than text in both directions, and it is not portable: it depends on the server version, the architecture and the types of the columns. Use it to move a table between two clusters you control, and never as an archive format, which is what the module on [[backup-and-restore]] is for.

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items from 'items.bin' with (format binary)"
TRUNCATE TABLE
COPY 3
```

## A query rather than a table

Either command will take a parenthesised query instead of a table name, which is how a copy out becomes an export of exactly the rows wanted.

```console runnable
$ psql -w -X -c "\copy (select sku, price from app.items where price > 5 order by 1) to stdout with (format csv)"
BB-2,19.00
CC-3,7.25
```

The query has to fit on one line, because a meta-command ends at the end of the line. A client that was happy to read a statement over three lines will not do it here, and the error comes from the client rather than the server.

```console runnable
$ printf '%s\n' "\copy (select id," "price from app.items) to stdout" | psql -w -X 2>&1
\copy: parse error at end of line
ERROR:  syntax error at or near "price"
LINE 1: price from app.items) to stdout
        ^
```

Copying a query to standard output as SQL needs no privilege, so the one-line restriction has an escape: write the statement rather than the meta-command when the query is long.

```console runnable
$ psql -w -X -c "copy (select count(*) as n from app.items) to stdout"
3
```

## From and to a program

Both commands can take a program instead of a file, and the difference between them is the same difference again: the client side form runs the program on the client, the server side form runs it on the server.

Take a copy of the log and run the client side form.

```console runnable
$ cp pg.log b3.log
```

```console runnable
$ printf '%s\n' "\copy app.target from program 'printf \"8,TT-8,2.00\\n\"' with (format csv)" | psql -w -X
COPY 1
```

```console runnable
$ diff b3.log pg.log | grep "statement:"
> LOG:  statement: COPY  app.target FROM STDIN with (format csv)
```

The statement that reached the server is a copy from standard input, exactly as it was for a file, so the program ran in the client. That makes it the way to load the output of a command that only exists on your machine, and it is also how a load from a compressed file is written, by decompressing to standard output.

The server side form runs the program as the account the server runs as, which is why it needs a privilege of its own.

```console runnable
$ psql -w -X -c "copy app.target from program 'printf 9,UU-9,2.00' with (format csv)"
COPY 1
```

```console runnable
$ psql -w -X -U app1 -c "copy app.target from program 'printf 10,VV-10,2.00' with (format csv)"
ERROR:  permission denied to COPY to or from an external program
DETAIL:  Only roles with privileges of the "pg_execute_server_program" role may COPY to or from an external program.
HINT:  Anyone can COPY to stdout or from stdin. psql's \copy command also works for anyone.
```

Writing to a program works the same way round, and the program's own output comes out beside the row count.

```console runnable
$ psql -w -X -c "\copy app.items to program 'wc -l' with (format csv)"
COPY 3
3
```

```console runnable
$ psql -w -X -c "select id, sku from app.target order by id"
 id | sku  
----+------
  7 | SS-7
  8 | TT-8
  9 | UU-9
(3 rows)
```

## A row the server will not take

A copy is one statement, so by default one bad row fails the whole load and nothing is applied.

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items from 'bad.csv' with (format csv, header)" > e2.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat e2.txt
TRUNCATE TABLE
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY items, line 3, column id: "x"
```

```console runnable
$ psql -w -X -tAc "select count(*) from app.items"
0
```

The error names the line of the file, the column and the value, which is enough to find it in a file of a million lines. The exit status is one, so a shell can branch on it, which is the one thing the previous lesson's measurements say not to take for granted.

Since version seventeen there is an option to skip the rows that cannot be converted rather than failing.

```console runnable
$ psql -w -X -c "\copy app.items from 'bad.csv' with (format csv, header, on_error ignore)"
NOTICE:  1 row was skipped due to data type incompatibility
COPY 2
```

```console runnable
$ psql -w -X -tAc "select count(*) from app.items"
2
```

The notice counts them. To find out which ones they were, ask for the verbose form, which prints a line per skipped row with its line number, its column and its value.

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items from 'bad.csv' with (format csv, header, on_error ignore, log_verbosity verbose)"
TRUNCATE TABLE
NOTICE:  skipping row due to data type incompatibility at line 3 for column "id": "x"
NOTICE:  1 row was skipped due to data type incompatibility
COPY 2
```

Skipping without a limit turns a load of garbage into a load of nothing with a notice. Version eighteen added a limit, so a load that skips more rows than you are willing to lose fails instead.

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items from 'bad2.csv' with (format csv, header, on_error ignore, reject_limit 1)"
TRUNCATE TABLE
ERROR:  skipped more than REJECT_LIMIT (1) rows due to data type incompatibility
CONTEXT:  COPY items, line 4, column id: "y"
```

The option covers exactly one kind of failure, which is a value that cannot be converted to the column's type. A row that converts perfectly well and then violates a constraint is not skipped, and the whole load fails as it always did.

```console runnable
$ psql -w -X -c "truncate app.items" -c "\copy app.items from 'empty.csv' with (format csv, header, on_error ignore)"
TRUNCATE TABLE
ERROR:  null value in column "sku" of relation "items" violates not-null constraint
DETAIL:  Failing row contains (2, null, 19.00).
CONTEXT:  COPY items, line 3: "2,,19.00"
```

That is worth knowing before trusting it. It makes a load survive a column of free text where a number was expected; it does nothing about a duplicate key, a null in a not-null column or a check constraint. The option is also refused on the way out, because there is nothing to skip.

```console runnable
$ psql -w -X -c "copy (select 1) to stdout with (on_error ignore)"
ERROR:  COPY ON_ERROR cannot be used with COPY TO
LINE 1: copy (select 1) to stdout with (on_error ignore)
                                        ^
```

## Freezing, and the shape a dump takes

One more option belongs to loading rather than to formatting. Rows written by a copy are ordinarily visible only to transactions that start after the commit, like any other rows; asking for them to be frozen writes them as already visible to everybody, which saves the first vacuum of the table a pass over every page. The server only allows it when the table was created or truncated in the same transaction, so it has to be written as a file rather than typed.

```console runnable
$ cat freeze.sql
begin;
create table app.f1 (like app.items);
\copy app.f1 from 'items.csv' with (format csv, header, freeze)
commit;
```

```console runnable
$ psql -w -X -f freeze.sql
BEGIN
CREATE TABLE
COPY 3
COMMIT
```

```console runnable
$ psql -w -X -c "\copy app.target from 'items.csv' with (format csv, header, freeze)"
ERROR:  cannot perform COPY FREEZE because the table was not created or truncated in the current subtransaction
```

The restriction is not arbitrary. Freezing rows in a table another transaction might already be reading would make rows appear in a snapshot that was taken before they existed. The module on [[large-tables]] covers the loading pattern this belongs to.

The last shape is the one that every dump file in the module on [[backup-and-restore]] is made of: the statement, then the data, then a line holding a backslash and a dot. The client recognises that terminator while it is reading a file or standard input, and feeds everything between as the copy's data.

```console runnable
$ cat stdin.sql
copy app.target from stdin with (format csv);
20,KK-20,5.00
21,LL-21,6.00
\.
```

```console runnable
$ psql -w -X -f stdin.sql
COPY 2
```

```console runnable
$ psql -w -X -tAc "select count(*) from app.target"
5
```

That is why a plain dump restores through the client with no file paths in it at all, and why it restores into a server you have no filesystem access to.

## The same job in MySQL

MySQL has the same split and draws the line in the same place, with one word rather than a backslash. `LOAD DATA INFILE` reads a file on the server; `LOAD DATA LOCAL INFILE` reads a file on the client and streams it. The differences are in what is switched off by default.

The server side form is restricted by a setting rather than by a privilege. It names a directory, and a file anywhere else is refused.

```console runnable
$ mysql shopco2 -e "load data infile '/home/learner/lab/co1/items.csv' into table items fields terminated by ',' ignore 1 lines"
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --secure-file-priv option so it cannot execute this statement
```

```console runnable
$ mysql -NB -e "select @@secure_file_priv, @@local_infile"
/var/lib/mysql-files/	0
```

So the server side form only reads files out of one directory, which exists for exactly this purpose and which an application account cannot write to either. The setting is read-only at run time, so this is a decision made when the server is installed.

The client side form is refused too, and the message says where the switch is.

```console runnable
$ mysql --local-infile=1 shopco2 -e "load data local infile '/home/learner/lab/co1/items.csv' into table items fields terminated by ',' ignore 1 lines"
ERROR 3948 (42000) at line 1: Loading local data is disabled; this must be enabled on both the client and server sides
```

It has to be enabled on both ends, and the server end is a global setting rather than something a session can turn on. This lab has an instance of its own with it enabled, which is the only way to show the working form.

```console runnable
$ mysql -u root -S my.sock -NB -e "select @@local_infile, length(@@secure_file_priv) as len"
1	0
```

```console runnable
$ mysql -u root -S my.sock --local-infile=1 -NB shopco -e "load data local infile 'items.csv' into table items fields terminated by ',' ignore 1 lines; select count(*) as n from items;"
3
```

The sharpest difference from Postgres is not the syntax. It is what happens to a row the column cannot hold.

```console runnable
$ mysql -u root -S my.sock --local-infile=1 -t shopco -e "truncate items; load data local infile 'bad.csv' into table items fields terminated by ',' ignore 1 lines; show warnings;"
+---------+------+-------------------------------------------------------+
| Level   | Code | Message                                               |
+---------+------+-------------------------------------------------------+
| Warning | 1366 | Incorrect integer value: 'x' for column 'id' at row 2 |
+---------+------+-------------------------------------------------------+
```

```console runnable
$ mysql -u root -S my.sock -t shopco -e "select * from items order by id"
+----+------+-------+
| id | sku  | price |
+----+------+-------+
|  0 | BB-2 | 19.00 |
|  1 | AA-1 |  4.50 |
|  3 | CC-3 |  7.25 |
+----+------+-------+
```

The load succeeded, with a warning, and the unconvertible value became a zero. There was no error and no skipped row; a value that Postgres refuses outright MySQL coerces and records a warning about, and a client that does not ask for the warnings never hears. A load with a hundred of those is a load of a hundred rows of wrong data and an exit status of zero.

Writing is where the symmetry breaks. The server side form exists.

```console runnable
$ mysql -u root -S my.sock shopco -e "select id, sku from items order by id into outfile '/home/learner/lab/co1/out-my.csv' fields terminated by ','"
```

```console runnable
$ cat out-my.csv
0,BB-2
1,AA-1
3,CC-3
```

The client side form does not. There is no local version of writing to a file, so an export always writes on the server, in the restricted directory, owned by the server's account.

```console runnable
$ mysql -u root -S my.sock shopco -e "select id, sku from items into outfile local '/home/learner/lab/co1/x.csv'"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'local '/home/learner/lab/co1/x.csv'' at line 1
```

What there is instead is a program that does the client side half for you, which is the import utility; it is a client that reads the file and sends a load statement with the local keyword, which is the same thing the Postgres client side command does, packaged.

```console runnable
$ mysql -u root -S my.sock -NB shopco -e "truncate items"
```

```console runnable
$ mysqlimport -u root -S my.sock --local --fields-terminated-by=, --ignore-lines=1 shopco items.csv
shopco.items: Records: 3  Deleted: 0  Skipped: 0  Warnings: 0
```

## And in SQLite

SQLite has no server, so none of this applies, and the shell still has to be able to read a file. The import command is a dot-command, which means it is the shell's and not the library's, and it does the obvious thing.

```console runnable
$ sqlite3 shop.db ".import --csv --skip 1 items.csv items" "select count(*) from items;"
3
```

The option that makes it treat the file as CSV is separate from the option that skips the header, and without a column list it matches fields to columns in order. If the table does not exist it is created, taking the column names from the first row and making every column text, which is the shell's way of saying it has no idea what the types should be.

```console runnable
$ sqlite3 shop.db ".import --csv bad.csv loaded" "select id, typeof(id) from loaded;"
1|text
x|text
3|text
```

```console runnable
$ sqlite3 shop.db ".schema loaded"
CREATE TABLE IF NOT EXISTS "loaded"(
"id" TEXT, "sku" TEXT, "price" TEXT);
```

Every column is text because nothing was declared, and the values went in exactly as they appeared in the file, including the one that is not a number. A file of mixed garbage loads completely and silently, which is the other end of the spectrum from the Postgres default and worth holding next to it: Postgres refuses the file, MySQL coerces the value and warns, SQLite stores the text.

That the command belongs to the shell rather than the library is easy to show. The same word as SQL is a syntax error.

```console runnable
$ sqlite3 shop.db "import items.csv items"
Error: in prepare, near "import": syntax error
  import items.csv items
  ^--- error here
```

Writing is the output commands of the formatting lesson rather than a command of its own, which is the one place SQLite is tidier than either of the others: the thing that writes CSV is the same thing that prints it.

```console runnable
$ sqlite3 shop.db ".mode csv" ".headers on" ".output out-lite.csv" "select * from items;" ".output"
```

```console runnable
$ cat out-lite.csv
id,sku,price
1,AA-1,4.5
2,BB-2,19.0
3,CC-3,7.25
```

```console runnable
$ sqlite3 shop.db ".mode list" ".separator ;" "select id, sku from items order by id;"
1;AA-1
2;BB-2
3;CC-3
```

The import command will read from a program as well, with a vertical bar in front of the name, which is the same facility by a different spelling.

```console runnable
$ sqlite3 shop.db ".import --csv '|printf \"4,DD-4,1.00\\n\"' items" "select count(*) from items;"
4
```

And a file with fewer fields than the table has columns is not an error. The shell fills the rest with null and says so on standard error, which is the last of the three philosophies in one line.

```console runnable
$ sqlite3 shop.db ".import --csv --skip 1 two.csv items"
two.csv:2: expected 3 columns but found 2 - filling the rest with NULL
```

## What to remember

`COPY` is SQL and the server opens the file; `\copy` is a meta-command and the client opens the file and sends the bytes as a copy from standard input. Every other difference follows from that.

The server side form needs membership in the file-reading or file-writing predefined role, and the refusal's own hint tells you to use the client side form instead.

Copying to standard output or from standard input needs no privilege at all, in either direction, because it is the client's own connection.

A relative path in the client side form is relative to your working directory; in the server side form it is relative to the data directory, so always write an absolute path there.

A file written by the server side form is owned by the account the server runs as, which is usually not you, and that is the reason a nightly export lands unreadable.

The server log holds the statement, so a client side load appears in it as a copy from standard input with no file name anywhere, and a server side one appears with the path.

The options are identical in both commands because the client passes them through. The format, the delimiter, the quote, the escape, the null text and the header handling are all on the statement rather than on the command.

The header option's third value checks the names against the columns rather than skipping the line, and it is the one to use in anything automated, because a reordered file otherwise loads into the wrong columns.

The binary format is the server's own representation, faster and not portable across versions, architectures or column types, so it is for moving a table and never for keeping one.

Either command will take a parenthesised query, but the meta-command has to fit on one line because a meta-command ends at the end of the line.

By default one unconvertible value fails the whole load and nothing is applied, with the file's line number, the column and the value in the message, and the exit status is one.

The skip option covers values that cannot be converted to the column's type and nothing else, so a duplicate key, a null in a not-null column or a failed check still fails the whole load.

The reject limit turns the skip option from an unbounded one into one that gives up, which is what makes it safe to leave on.

Freezing rows is only allowed when the table was created or truncated in the same transaction, which is why it appears in load scripts and never at a prompt.

A statement, its data and a line holding a backslash and a dot is the shape every plain dump takes, and the reason a dump restores through the client with no server paths in it.

MySQL draws the same line with the local keyword, restricts the server side form to one directory by a setting rather than a privilege, needs the client side form enabled on both ends, has no local form of writing a file at all, and coerces a value the column cannot hold rather than refusing it.

SQLite's import is the shell's, not the library's, creates a missing table with every column text, stores whatever the file said, and fills missing fields with null after telling you it did.

```quiz
id: co-q1
question: What is the one difference between the SQL copy statement and the backslash copy command?
options:
  - text: The server opens the file for the statement, and the client opens it for the command
    correct: true
    explain: Everything else follows from that. The command sends a copy from standard input and streams the bytes it reads, so the path, the privileges, the ownership and the log entry are all the client's rather than the server's.
  - text: The statement is faster because it does not go through the client
    why: It usually is faster, but that is a consequence of who reads the file, not the difference itself.
  - text: The command only works on CSV files
    why: Both take the same format options, because the client passes them through untouched.
  - text: The command runs the copy in a transaction and the statement does not
    why: Neither opens a transaction of its own. A copy is one statement either way.
```

```quiz
id: co-q2
question: A client side copy loads a file into a table on a server that logs every statement. What does the log show?
options:
  - text: A copy from standard input, with no file name anywhere in it
    correct: true
    explain: The client rewrote the command before sending it, so the server was never told the path. An audit of the log can say that rows were loaded and cannot say where they came from.
  - text: The command exactly as it was typed, backslash and all
    why: A meta-command never reaches the server, so there is nothing for it to log.
  - text: The statement with the path in it, the same as the SQL form
    why: The path stayed in the client. Only the SQL form puts it in the log.
  - text: Nothing at all, since the client did the work
    why: The copy from standard input is a statement like any other and is logged.
```

```quiz
id: co-q3
question: Both forms are given the relative path sub/inner.csv. What happens?
options:
  - text: The client side form finds it next to your working directory and the server side form looks for it in the data directory
    correct: true
    explain: The server's working directory is the data directory, which is why a relative path in a copy statement almost never finds what you meant. Write an absolute path there, always.
  - text: Both find it, since both resolve against your working directory
    why: Only the client knows your working directory. The server resolves the path in its own.
  - text: Both fail, since a relative path is not allowed in either
    why: Both accept one. They just disagree about where it starts.
  - text: The server side form looks in the directory the configuration file is in
    why: It is the server process's working directory that matters, and that is the data directory.
```

```quiz
id: co-q4
question: A nightly export writes a file with a server side copy and the application cannot read it. Why?
options:
  - text: The server wrote it, so it is owned by the operating system account the server runs as
    correct: true
    explain: That is the usual reason an export lands unreadable, and the usual fix is the client side form rather than loosening the directory, because then the file belongs to whoever ran the client.
  - text: The server writes every file with no read permission at all
    why: The permissions are ordinary. It is the owner that is not who you expected.
  - text: The file is still open until the transaction commits
    why: The file is closed when the statement finishes.
  - text: The export has to be read by a role with the file-reading privilege
    why: Once written, it is an ordinary file. Database privileges have nothing to say about reading it.
```

```quiz
id: co-q5
question: A role that is not a superuser needs to load a file and to produce a CSV report. What does it need granted?
options:
  - text: Nothing, as long as both are done through the client, because copying from standard input and to standard output needs no privilege
    correct: true
    explain: That is exactly what the refusal's own hint says. The restriction is on reading and writing files on the server, which needs membership in one of the two predefined roles, and handing that out is a cluster-wide read or write of the server's filesystem.
  - text: Membership in the file-reading predefined role, for both halves
    why: That is only needed for the server side form. The client side form needs nothing.
  - text: The insert privilege on the table and nothing else, even for the server side form
    why: The table privilege is needed in both cases, but the server side form needs the file privilege as well.
  - text: Superuser, since copying is a superuser operation
    why: Anyone can copy through the client, which is the point of the command.
```

```quiz
id: co-q6
question: What does the third value of the header option do?
options:
  - text: It checks that the names in the first line are the table's columns in order, and refuses the load if they are not
    correct: true
    explain: It is the one to use in anything automated. Without it a file whose columns have been reordered loads perfectly well into the wrong columns, as long as the types happen to be compatible.
  - text: It writes the header on the way out as well as skipping it on the way in
    why: Writing on the way out is what the plain value already does for a copy to.
  - text: It uses the names in the first line to decide which columns to load, in any order
    why: It checks the order rather than adapting to it. A reordered file is refused, not accommodated.
  - text: It skips the first line only if it looks like a header
    why: There is no guessing. It compares the names and either proceeds or raises.
```

```quiz
id: co-q7
question: A load is run with the option that ignores errors. Which row still fails the whole load?
options:
  - text: A row whose values convert fine but whose key already exists in the table
    correct: true
    explain: The option covers exactly one kind of failure, a value that cannot be converted to the column's type. A duplicate key, a null in a not-null column and a failed check all still fail the whole statement, which is worth knowing before trusting it.
  - text: A row with a letter in an integer column
    why: That is precisely the case the option skips, counting it in a notice.
  - text: A row with more fields than the table has columns
    why: That is a format error in the file rather than a row the server rejected, and it fails with or without the option.
  - text: None of them, since the option ignores every error
    why: Its name is about data type incompatibility, and that is all it covers.
```

```quiz
id: co-q8
question: A copy has to export the result of a three-line query. What works?
options:
  - text: Writing the query on one line for the meta-command, or using the SQL statement to standard output, which has no such limit
    correct: true
    explain: A meta-command ends at the end of the line, so the parenthesised query has to fit on one. Copying a query to standard output as SQL needs no privilege either, so nothing is lost by writing the statement when the query is long.
  - text: Nothing, since neither form takes a query
    why: Both take a parenthesised query in place of the table name.
  - text: Continuing the meta-command on the next line with a backslash at the end
    why: There is no continuation. The client reports a parse error at the end of the line.
  - text: Only the server side form, since a query result has to be materialised on the server
    why: The client side form takes a query too. The restriction is the line, not the query.
```

```quiz
id: co-q9
question: How do the other two engines do the same job?
options:
  - text: MySQL splits the two with the local keyword and has no local form of writing a file, and SQLite has an import dot-command that belongs to the shell
    correct: true
    explain: MySQL restricts the server side read to one directory by a setting rather than a privilege, needs the local form enabled on both ends, and coerces a value the column cannot hold rather than refusing it. SQLite creates a missing table with every column text and stores whatever the file said.
  - text: Both have the same pair of commands with the same names
    why: Neither has a client command with a backslash in front of it, and SQLite has no server to read a file at all.
  - text: MySQL refuses an unconvertible value the way Postgres does
    why: It loads the row with a warning and a coerced value, which a client that does not ask for warnings never hears about.
  - text: SQLite's import is a SQL statement, so it can be used from any client
    why: It is a dot-command. The same word as SQL is a syntax error, which the lesson measures.
```

```task
id: co-two-commands
title: The two copies, side by side
folder: /home/learner/lab/co-two
timeout: 300
setup: |
  mkdir -p /home/learner/lab/co-two
  rm -f /home/learner/lab/co-two/denied.txt /home/learner/lab/co-two/client.txt /home/learner/lab/co-two/logged.txt /home/learner/lab/co-two/owner.txt
goal: |
  Build a cluster on port 6057 whose socket lives in the task folder and which logs every statement with no prefix. Give it a schema called s holding a table called items with an integer primary key, a not-null text sku and a numeric price, and a role called r1 that may connect and holds select and insert on that table and nothing else. Put a three-row comma separated file with a header in the task folder.

  Then produce four files:

  1. `denied.txt` -- the first line of what r1 gets when it asks for a server side copy from that file by its absolute path
  2. `client.txt` -- what r1 gets when it asks for the client side copy of the same file
  3. `logged.txt` -- the statement the server logged for that client side copy, with the log prefix cut off the front
  4. `owner.txt` -- the owner of two one-row files written against the course cluster on port 5432, one by a server side copy and one by a client side copy, in that order, one name per line
hints:
  - 'A statement log with no prefix is two settings in the configuration file, and the log itself is wherever the start command was told to put it.'
  - 'The refusal has three lines and only the first is wanted, so it has to be cut down before it is stored.'
  - 'The logged statement is the only line in the log containing the word COPY in capitals.'
  - 'The course cluster runs as its own operating system account, so a file it writes and a file you write differ in exactly one field of the status output.'
solution: |
  cd /home/learner/lab/co-two
  rm -f denied.txt client.txt logged.txt owner.txt p.log /var/tmp/co-t1-server.csv /var/tmp/co-t1-client.csv
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6057" "unix_socket_directories = '/home/learner/lab/co-two'" "listen_addresses = ''" "log_min_messages = warning" "log_statement = 'all'" "log_line_prefix = ''" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/co-two
  export PGPORT=6057
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null, price numeric(10,2))"
  psql -w -X -q -c "create role r1 login"
  psql -w -X -q -c "grant usage on schema s to r1"
  psql -w -X -q -c "grant select, insert on s.items to r1"
  printf '%s\n' 'id,sku,price' '1,AA-1,4.50' '2,BB-2,19.00' '3,CC-3,7.25' > items.csv
  psql -w -X -U r1 -c "copy s.items from '/home/learner/lab/co-two/items.csv' with (format csv, header)" 2>&1 | head -1 > denied.txt
  psql -w -X -U r1 -c "\copy s.items from 'items.csv' with (format csv, header)" > client.txt 2>&1
  grep "statement: COPY" p.log | sed 's/^LOG:  statement: //' > logged.txt
  psql -w -X -h /var/run/postgresql -p 5432 -d postgres -q -c "copy (select 1 as n) to '/var/tmp/co-t1-server.csv' with (format csv)" > /dev/null
  psql -w -X -h /var/run/postgresql -p 5432 -d postgres -q -c "\copy (select 1 as n) to '/var/tmp/co-t1-client.csv' with (format csv)" > /dev/null
  stat -c '%U' /var/tmp/co-t1-server.csv /var/tmp/co-t1-client.csv > owner.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The server side form is refused"
    run: cd /home/learner/lab/co-two && test -s denied.txt && cat denied.txt
    expect: |
      ERROR:  permission denied to COPY from a file
  - name: "The client side form works for the same role"
    run: cd /home/learner/lab/co-two && test -s client.txt && cat client.txt
    expect: |
      COPY 3
  - name: "The server was sent a copy from standard input"
    run: cd /home/learner/lab/co-two && test -s logged.txt && cat logged.txt
    expect: |
      COPY  s.items FROM STDIN with (format csv, header)
  - name: "Two writers, two owners"
    run: cd /home/learner/lab/co-two && test -s owner.txt && cat owner.txt
    expect: |
      postgres
      learner
```

```task
id: co-formats
title: The shape of the file
folder: /home/learner/lab/co-formats
timeout: 300
setup: |
  mkdir -p /home/learner/lab/co-formats
  rm -f /home/learner/lab/co-formats/header.txt /home/learner/lab/co-formats/match.txt /home/learner/lab/co-formats/nulls.txt /home/learner/lab/co-formats/cols.txt
goal: |
  Build a cluster on port 6058 whose socket lives in the task folder, with a schema called s holding a table called items with an integer primary key, a not-null text sku and a numeric price. Put three comma separated files in the folder: a three-row one with a header whose last row has no price, one whose header has the first two names the other way round, and one holding only an id and a sku column with one row for id five.

  Load the first file and produce four files:

  1. `header.txt` -- the table copied to standard output as CSV with a header
  2. `match.txt` -- the first line of the error you get loading the file with the swapped header using the header value that checks the names
  3. `nulls.txt` -- the table copied to standard output as CSV with the text NONE standing for null, and no header
  4. `cols.txt` -- after emptying the table and loading the two-column file through a column list, the one row as id, sku and the price rendered as the word none when it is null, separated by vertical bars
hints:
  - 'The copy to standard output of a client side command lands on the client standard output, so it can be redirected into a file like anything else.'
  - 'The error has a second line of context that is not wanted.'
  - 'The text that stands for null is an option of its own, separate from the format.'
  - 'A column list goes in parentheses after the table name and says which columns the fields of the file correspond to.'
solution: |
  cd /home/learner/lab/co-formats
  rm -f header.txt match.txt nulls.txt cols.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6058" "unix_socket_directories = '/home/learner/lab/co-formats'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/co-formats
  export PGPORT=6058
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null, price numeric(10,2))"
  printf '%s\n' 'id,sku,price' '1,AA-1,4.50' '2,BB-2,19.00' '3,CC-3,' > items.csv
  printf '%s\n' 'sku,id,price' 'ZZ-9,9,1.00' > swapped.csv
  printf '%s\n' 'id,sku' '5,EE-5' > two.csv
  psql -w -X -q -c "\copy s.items from 'items.csv' with (format csv, header)"
  psql -w -X -c "\copy s.items to stdout with (format csv, header)" > header.txt
  psql -w -X -c "\copy s.items from 'swapped.csv' with (format csv, header match)" 2>&1 | head -1 > match.txt
  psql -w -X -c "\copy s.items to stdout with (format csv, null 'NONE')" > nulls.txt
  psql -w -X -q -c "truncate s.items" -c "\copy s.items (id, sku) from 'two.csv' with (format csv, header)"
  psql -w -X -tAc "select id, sku, coalesce(price::text, 'none') from s.items" > cols.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "CSV with a header, and an empty last field"
    run: cd /home/learner/lab/co-formats && test -s header.txt && cat header.txt
    expect: |
      id,sku,price
      1,AA-1,4.50
      2,BB-2,19.00
      3,CC-3,
  - name: "The checking header value names the field"
    run: cd /home/learner/lab/co-formats && test -s match.txt && cat match.txt
    expect: |
      ERROR:  column name mismatch in header line field 1: got "sku", expected "id"
  - name: "A chosen text for null"
    run: cd /home/learner/lab/co-formats && test -s nulls.txt && cat nulls.txt
    expect: |
      1,AA-1,4.50
      2,BB-2,19.00
      3,CC-3,NONE
  - name: "A column list leaves the rest to the defaults"
    run: cd /home/learner/lab/co-formats && test -s cols.txt && cat cols.txt
    expect: |
      5|EE-5|none
```

```task
id: co-errors
title: A row the column cannot hold
folder: /home/learner/lab/co-errors
timeout: 300
setup: |
  mkdir -p /home/learner/lab/co-errors
  rm -f /home/learner/lab/co-errors/plain.txt /home/learner/lab/co-errors/skip.txt /home/learner/lab/co-errors/limit.txt /home/learner/lab/co-errors/others.txt
goal: |
  Build a cluster on port 6059 whose socket lives in the task folder, with a schema called s holding a table called items with an integer primary key, a not-null text sku and a numeric price. Put two comma separated files with headers in the folder, one of three rows whose second has a letter where the id belongs, and one of three rows whose second and third both do.

  Then produce four files:

  1. `plain.txt` -- the exit status of loading the first file with nothing set, and the row count afterwards, one per line
  2. `skip.txt` -- the same two numbers for a load of the same file with the option that ignores unconvertible values
  3. `limit.txt` -- the first line of the error from loading the second file with that option and a reject limit of one
  4. `others.txt` -- three lines, being the error number MySQL gives for a server side load of the first file, the error number it gives for the local form of the same load, and the value a SQLite import of that file stored for the row whose id is not a number
hints:
  - 'The exit status has to be read on the same line as the command that produced it.'
  - 'Empty the table before the load whose row count is being measured on its own.'
  - 'Both MySQL numbers come out of the first word of the message, which can be cut out of it rather than typed.'
  - 'A SQLite import into a table that does not exist takes the column names from the first row and makes every column text.'
solution: |
  cd /home/learner/lab/co-errors
  rm -f plain.txt skip.txt limit.txt others.txt p.log ce.db
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6059" "unix_socket_directories = '/home/learner/lab/co-errors'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/co-errors
  export PGPORT=6059
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.items (id int primary key, sku text not null, price numeric(10,2))"
  printf '%s\n' 'id,sku,price' '1,AA-1,4.50' 'x,BB-2,19.00' '3,CC-3,7.25' > bad.csv
  printf '%s\n' 'id,sku,price' '1,AA-1,4.50' 'x,BB-2,19.00' 'y,CC-3,7.25' > bad2.csv
  psql -w -X -c "\copy s.items from 'bad.csv' with (format csv, header)" > /dev/null 2>&1; echo "$?" > plain.txt
  psql -w -X -tAc "select count(*) from s.items" >> plain.txt
  psql -w -X -c "\copy s.items from 'bad.csv' with (format csv, header, on_error ignore)" > /dev/null 2>&1; echo "$?" > skip.txt
  psql -w -X -tAc "select count(*) from s.items" >> skip.txt
  psql -w -X -q -c "truncate s.items"
  psql -w -X -c "\copy s.items from 'bad2.csv' with (format csv, header, on_error ignore, reject_limit 1)" 2>&1 | head -1 > limit.txt
  mysql -e "drop database if exists cedb; create database cedb" > /dev/null
  mysql cedb -e "create table items (id int primary key, sku varchar(20) not null, price decimal(10,2))" > /dev/null
  mysql cedb -e "load data infile '/home/learner/lab/co-errors/bad.csv' into table items fields terminated by ',' ignore 1 lines" 2>&1 | grep -o 'ERROR [0-9]*' > others.txt
  mysql --local-infile=1 cedb -e "load data local infile '/home/learner/lab/co-errors/bad.csv' into table items fields terminated by ',' ignore 1 lines" 2>&1 | grep -o 'ERROR [0-9]*' >> others.txt
  sqlite3 ce.db ".import --csv bad.csv loaded" "select id from loaded where sku = 'BB-2';" >> others.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "By default the whole load fails"
    run: cd /home/learner/lab/co-errors && test -s plain.txt && cat plain.txt
    expect: |
      1
      0
  - name: "Ignoring leaves the good rows and says nothing in the status"
    run: cd /home/learner/lab/co-errors && test -s skip.txt && cat skip.txt
    expect: |
      0
      2
  - name: "The limit turns skipping back into a failure"
    run: cd /home/learner/lab/co-errors && test -s limit.txt && cat limit.txt
    expect: |
      ERROR:  skipped more than REJECT_LIMIT (1) rows due to data type incompatibility
  - name: "Two shut doors and one stored letter"
    run: cd /home/learner/lab/co-errors && test -s others.txt && cat others.txt
    expect: |
      ERROR 1290
      ERROR 3948
      x
```
