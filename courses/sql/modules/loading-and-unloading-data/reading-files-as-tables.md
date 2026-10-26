---
id: reading-files-as-tables
title: "Reading files as tables"
summary: "A CSV file can be a table without being loaded into one. This lesson installs the wrapper that does it, builds the three objects it needs, queries a file from SQL, watches the table change when the file changes, reads the four statements it refuses, hands the reading to a program so the file can stay compressed, works out which role may point a foreign table at which file, joins the file to a real table, and ends on the one engine that stores a table as a CSV file and the one that has no such thing at all."
minutes: 45
objectives:
  - Install file_fdw and build the wrapper, server and foreign table it needs
  - Query a CSV file from SQL with no load step at all
  - Read a foreign scan in EXPLAIN and find the file name in it
  - Name the four statements a file_fdw table refuses
  - Know when the file is read, and what happens when it changes underneath
  - Handle a bad line with the on_error option, and read the notice it leaves
  - Read a compressed file by handing the reading to a program
  - Say which privilege a role needs to point a foreign table at a file, and which to point it at a program
  - Decide between reading a file in place and loading it into a table
  - Recognise the equivalents in MySQL and SQLite, and what each one costs
sources:
  - title: "PostgreSQL file_fdw"
    url: https://www.postgresql.org/docs/18/file-fdw.html
  - title: "PostgreSQL CREATE FOREIGN TABLE"
    url: https://www.postgresql.org/docs/18/sql-createforeigntable.html
resources:
  - kind: reference
    title: "MySQL CSV storage engine"
    url: https://dev.mysql.com/doc/refman/8.4/en/csv-storage-engine.html
  - kind: reference
    title: "PostgreSQL foreign data wrappers"
    url: https://www.postgresql.org/docs/18/ddl-foreign-data.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Loading a file into a table is the right thing to do most of the time. Sometimes it is not: the
file is produced by somebody else every hour and you only ever read the last one; the file is a
lookup table of forty rows that changes when a human edits it; the file is forty gigabytes and the
query you want to run reads it once and keeps a summary.

For those cases PostgreSQL can treat the file itself as a table. The mechanism is a foreign data
wrapper - the same mechanism that reads another PostgreSQL server, or a MySQL server, or an S3
bucket, depending on which wrapper you install - and the one that reads a file is called file_fdw.
It ships with PostgreSQL as one of [[the-supplied-modules]], so there is nothing to download.

What you get is a table you can select from, join, aggregate and grant privileges on, and which has
no storage of its own: every query re-reads the file. What you do not get is the ability to write to
it, or an index on it, or a row count that is right without asking the file.

## The wrapper, the server, the table

Three objects stand between SQL and the file, and each one exists for a reason. The wrapper is the
code; the server is a named configuration; the foreign table is the shape of one particular file.

First, somewhere the server process can read. The postmaster runs as the postgres operating system
user and cannot see into the learner's home directory, exactly as it could not for a server-side
COPY, so the lesson works in a directory the server owns and the learner may write to.
```console runnable
$ psql -q -c "DROP FOREIGN TABLE IF EXISTS ft_sales, ft_zip, ft_bad" -c "DROP TABLE IF EXISTS ff_copy" -c "DROP SERVER IF EXISTS files CASCADE" -c "DROP EXTENSION IF EXISTS file_fdw" -c "DROP ROLE IF EXISTS fr_read"
```
```console runnable
$ sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xread
```

The extension is available but not installed - the third column asks whether the installed version
is null, and it is.
```console runnable
$ psql -tA -F '|' -c "select name, default_version, installed_version is null from pg_available_extensions where name = 'file_fdw'"
file_fdw|1.0|t
```

Installing it needs a superuser, because the code it loads reads files on the server's behalf.
```console runnable
$ psql -c "CREATE EXTENSION file_fdw"
CREATE EXTENSION
```

The wrapper now exists as a catalog object with a handler and a validator function and no options
of its own. See [[extensions]] for what CREATE EXTENSION does in general; here the whole extension
is one wrapper.
```console runnable
$ psql -tA -F '|' -c "select fdwname, fdwhandler <> 0, fdwvalidator <> 0, fdwoptions from pg_foreign_data_wrapper"
file_fdw|t|t|
$ psql -c "\dew"
               List of foreign-data wrappers
   Name   |  Owner  |     Handler      |     Validator
----------+---------+------------------+--------------------
 file_fdw | learner | file_fdw_handler | file_fdw_validator
(1 row)
```

Second, a server. For a wrapper that talks to another database this is where the host name and port
would go. For file_fdw there is nothing to configure, so the statement is one line and the object is
there only because a foreign table has to belong to one.
```console runnable
$ psql -c "CREATE SERVER files FOREIGN DATA WRAPPER file_fdw"
CREATE SERVER
$ psql -c "\des"
        List of foreign servers
 Name  |  Owner  | Foreign-data wrapper
-------+---------+----------------------
 files | learner | file_fdw
(1 row)
```

Third, a file. This one is an ordinary CSV with a header line, written by the learner into the
shared directory, owned by the learner and readable by everyone.
```console runnable
$ printf 'id,name,amount\n1,alpha,10.50\n2,beta,20.25\n3,gamma,30.00\n' > /var/lib/postgresql/xread/data.csv
$ stat -c '%n %U %G %a %s' /var/lib/postgresql/xread/data.csv
/var/lib/postgresql/xread/data.csv learner learner 644 56
```

And now the table. The column list is a promise about the file: these names, these types, in this
order. Nothing checks it until the first query. The options are the same options COPY takes -
format, header, delimiter, quote, null, encoding - plus the one that matters most, the name of the
file.
```console runnable
$ psql -c "CREATE FOREIGN TABLE ft_sales (id int, name text, amount numeric) SERVER files OPTIONS (filename '/var/lib/postgresql/xread/data.csv', format 'csv', header 'true')"
CREATE FOREIGN TABLE
```

The backslash-d output says Foreign table at the top and prints the server and the options
underneath. A foreign table has no Nullable or Default to speak of, and the FDW options column is
empty because none of the options are per column yet.
```console runnable
$ psql -c "\d ft_sales"
                 Foreign table "public.ft_sales"
 Column |  Type   | Collation | Nullable | Default | FDW options
--------+---------+-----------+----------+---------+-------------
 id     | integer |           |          |         |
 name   | text    |           |          |         |
 amount | numeric |           |          |         |
Server: files
FDW options: (filename '/var/lib/postgresql/xread/data.csv', format 'csv', header 'true')
$ psql -c "\det+"
                                                 List of foreign tables
 Schema |  Table   | Server |                                 FDW options                                  | Description
--------+----------+--------+------------------------------------------------------------------------------+-------------
 public | ft_sales | files  | (filename '/var/lib/postgresql/xread/data.csv', format 'csv', header 'true') |
(1 row)
```

In the catalog the same thing is one row in pg_foreign_table, with the options as an array of
key-value strings.
```console runnable
$ psql -tA -F '|' -c "select ftrelid::regclass, (select srvname from pg_foreign_server where oid = ftserver), ftoptions from pg_foreign_table"
ft_sales|files|{filename=/var/lib/postgresql/xread/data.csv,format=csv,header=true}
```

## Reading it

It is a table.
```console runnable
$ psql -c "select * from ft_sales"
 id | name  | amount
----+-------+--------
  1 | alpha |  10.50
  2 | beta  |  20.25
  3 | gamma |  30.00
(3 rows)
```

It aggregates, it filters, it sorts. Everything SQL can do to a table it can do to this, because by
the time the executor sees the rows it cannot tell where they came from.
```console runnable
$ psql -tA -F '|' -c "select count(*), sum(amount), min(name), max(name) from ft_sales"
3|60.75|alpha|gamma
$ psql -tA -F '|' -c "select id, name from ft_sales where amount > 15 order by id"
2|beta
3|gamma
```

The plan is where the difference shows. A Foreign Scan rather than a Seq Scan, and under it the
name of the file - which is the single most useful line in this lesson when a query returns
something unexpected and you need to know which file it actually read.
```console runnable
$ psql -c "explain (costs off) select * from ft_sales"
                     QUERY PLAN
----------------------------------------------------
 Foreign Scan on ft_sales
   Foreign File: /var/lib/postgresql/xread/data.csv
(2 rows)
$ psql -c "explain (verbose, costs off) select name from ft_sales where id = 2"
                     QUERY PLAN
----------------------------------------------------
 Foreign Scan on public.ft_sales
   Output: name
   Filter: (ft_sales.id = 2)
   Foreign File: /var/lib/postgresql/xread/data.csv
(4 rows)
```

The filter is listed in the plan, but it is applied after the row has been read and parsed: there
is no index and no way to skip a line. See [[explain-and-the-planner]] for what the rest of these
plans mean. With ANALYZE the node reports the rows it really produced.
```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from ft_sales"
                        QUERY PLAN
-----------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Foreign Scan on ft_sales (actual rows=3.00 loops=1)
         Foreign File: /var/lib/postgresql/xread/data.csv
(3 rows)
```

## What it is not

Four statements that work on a table do not work here. file_fdw is read-only, and each one says so
in its own words.
```console runnable
$ psql -c "INSERT INTO ft_sales VALUES (4, 'delta', 40)" 2>&1 | head -2
ERROR:  cannot insert into foreign table "ft_sales"
$ psql -c "UPDATE ft_sales SET amount = 0" 2>&1 | head -2
ERROR:  cannot update foreign table "ft_sales"
$ psql -c "DELETE FROM ft_sales" 2>&1 | head -2
ERROR:  cannot delete from foreign table "ft_sales"
$ psql -c "TRUNCATE ft_sales" 2>&1 | head -2
ERROR:  cannot truncate foreign table "ft_sales"
```

It also has no storage, which the size functions report honestly as zero bytes. Whatever the file
costs on disk, the table costs nothing.
```console runnable
$ psql -tA -F '|' -c "select pg_relation_size('ft_sales'), pg_total_relation_size('ft_sales')"
0|0
```

## The file is the table

Append a row to the file and the table has an extra row. There is no reload, no refresh and no
cache: the next query opens the file again from the beginning.
```console runnable
$ printf '4,delta,40.00\n' >> /var/lib/postgresql/xread/data.csv
$ psql -tA -F '|' -c "select count(*), sum(amount) from ft_sales"
4|100.75
```

That is the feature and the trap at once. A query that runs twice in one transaction can see two
different files, and two queries that need to agree have to be given something that does not move
underneath them.

ANALYZE does work, and it is worth running: it reads the file, builds statistics and records an
estimated row count and page count against the foreign table, which is what lets the planner choose
sensibly when the file is joined to something.
```console runnable
$ psql -c "ANALYZE ft_sales"
ANALYZE
$ psql -tA -F '|' -c "select relname, relkind, reltuples, relpages from pg_class where relname = 'ft_sales'"
ft_sales|f|4|1
```

The statistics land in the same place as a real table's. Here every column is distinct in every row,
so the estimate of distinct values is the negative fraction that means all of them.
```console runnable
$ psql -tA -F '|' -c "select attname, null_frac, n_distinct from pg_stats where tablename = 'ft_sales' order by attname"
amount|0|-1
id|0|-1
name|0|-1
```

## A bad line

Nothing validated the column list when the table was created, so a line that does not fit it fails
at read time - and the error is a COPY error, with the line number counted in the file including
its header.
```console runnable
$ printf '5,epsilon,oops\n' >> /var/lib/postgresql/xread/data.csv
$ psql -c "select count(*) from ft_sales" 2>&1 | head -3
ERROR:  invalid input syntax for type numeric: "oops"
CONTEXT:  COPY ft_sales, line 6, column amount: "oops"
```

The count never comes back at all: a bad line in the middle of the file takes the whole query with
it. Version 17 added the option that makes COPY skip such a line, and file_fdw takes it too.
```console runnable
$ psql -c "ALTER FOREIGN TABLE ft_sales OPTIONS (ADD on_error 'ignore')" 2>&1 | head -2
ALTER FOREIGN TABLE
$ psql -c "select count(*) from ft_sales" 2>&1 | head -5
NOTICE:  1 row was skipped due to data type incompatibility
 count
-------
     4
(1 row)
```

Four rows and a notice counting the one that was skipped. The option is stored with the table like
any other.
```console runnable
$ psql -tA -F '|' -c "select ftoptions from pg_foreign_table where ftrelid = 'ft_sales'::regclass"
{filename=/var/lib/postgresql/xread/data.csv,format=csv,header=true,on_error=ignore}
```

Dropping the option and the bad line puts things back.
```console runnable
$ psql -q -c "ALTER FOREIGN TABLE ft_sales OPTIONS (DROP on_error)" ; sed -i '$d' /var/lib/postgresql/xread/data.csv ; psql -tA -c "select count(*) from ft_sales"
4
```

## When the file is not there, or not readable

The file name can be changed in place, which is how a nightly file with a dated name gets pointed at
the newest one. Changing it to something that does not exist is accepted without complaint, because
nothing is checked until a query runs.
```console runnable
$ psql -c "ALTER FOREIGN TABLE ft_sales OPTIONS (SET filename '/var/lib/postgresql/xread/missing.csv')"
ALTER FOREIGN TABLE
$ psql -c "select count(*) from ft_sales" 2>&1 | head -2
ERROR:  could not open file "/var/lib/postgresql/xread/missing.csv" for reading: No such file or directory
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```

The hint is the familiar one: it is the server process doing the opening, not psql, so there is
nothing a client-side facility can do about a file the server cannot reach - except read it itself.
```console runnable
$ psql -q -c "ALTER FOREIGN TABLE ft_sales OPTIONS (SET filename '/var/lib/postgresql/xread/data.csv')" ; psql -tA -c "select count(*) from ft_sales"
4
```

The permission version of the same error is worth seeing, because it is the one that happens on a
real machine. Here is a file in the learner's home directory, which is readable by its owner and
nobody else.
```console runnable
$ printf 'id,name,amount\n9,home,1.00\n' > /home/learner/lab/home.csv
$ psql -c "CREATE FOREIGN TABLE ft_bad (id int, name text, amount numeric) SERVER files OPTIONS (filename '/home/learner/lab/home.csv', format 'csv', header 'true')"
CREATE FOREIGN TABLE
$ psql -c "select * from ft_bad" 2>&1 | head -3
ERROR:  could not open file "/home/learner/lab/home.csv" for reading: Permission denied
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```

Created happily, unreadable at query time.
```console runnable
$ psql -q -c "DROP FOREIGN TABLE ft_bad"
```

## A program instead of a file

The other way to feed a foreign table is to name a program and read its standard output. The usual
reason is compression: keep the file gzipped and let gzip do the decompressing.
```console runnable
$ gzip -kf /var/lib/postgresql/xread/data.csv ; ls -1 /var/lib/postgresql/xread
data.csv
data.csv.gz
```

The table is defined the same way, with program where filename was.
```console runnable
$ psql -c "CREATE FOREIGN TABLE ft_zip (id int, name text, amount numeric) SERVER files OPTIONS (program 'gzip -dc /var/lib/postgresql/xread/data.csv.gz', format 'csv', header 'true')"
CREATE FOREIGN TABLE
$ psql -tA -F '|' -c "select count(*), sum(amount) from ft_zip"
4|100.75
```

The plan names the program instead of the file. Everything else is the same scan.
```console runnable
$ psql -c "explain (verbose, costs off) select count(*) from ft_zip"
                               QUERY PLAN
-------------------------------------------------------------------------
 Aggregate
   Output: count(*)
   ->  Foreign Scan on public.ft_zip
         Output: id, name, amount
         Foreign Program: gzip -dc /var/lib/postgresql/xread/data.csv.gz
(5 rows)
```

Both at once is refused, neither at all is refused, and an option the wrapper does not know is
refused by its validator - which is what the validator function in the catalog is for.
```console runnable
$ psql -c "CREATE FOREIGN TABLE ft_two (a int) SERVER files OPTIONS (filename '/var/lib/postgresql/xread/data.csv', program 'cat x')" 2>&1 | head -2
ERROR:  conflicting or redundant options
$ psql -c "CREATE FOREIGN TABLE ft_none (a int) SERVER files OPTIONS (format 'csv')" 2>&1 | head -2
ERROR:  either filename or program is required for file_fdw foreign tables
$ psql -c "CREATE FOREIGN TABLE ft_opt (a int) SERVER files OPTIONS (filename '/var/lib/postgresql/xread/data.csv', nosuch '1')" 2>&1 | head -3
ERROR:  invalid option "nosuch"
```

One statement that other wrappers support is not supported here. A wrapper that talks to a database
can be asked to go and look at what tables exist; a wrapper that reads a file has nothing to look
at, so the column list is always written by hand.
```console runnable
$ psql -c "IMPORT FOREIGN SCHEMA public FROM SERVER files INTO public" 2>&1 | head -2
ERROR:  foreign-data wrapper "file_fdw" does not support IMPORT FOREIGN SCHEMA
```

## Who may read what

A foreign table is an ordinary object as far as privileges go. A new role cannot read it.
```console runnable
$ psql -q -c "CREATE ROLE fr_read LOGIN PASSWORD 'labpass'"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U fr_read -d learner -c "select count(*) from ft_sales" 2>&1 | head -2
ERROR:  permission denied for foreign table ft_sales
```

A grant of SELECT is enough, and note what it is not: the role has no access to the file at all.
The server reads the file as the postgres user and hands over the rows, which is exactly the same
arrangement as a server-side COPY wrapped in a view.
```console runnable
$ psql -c "GRANT SELECT ON ft_sales TO fr_read"
GRANT
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U fr_read -d learner -tA -c "select count(*) from ft_sales"
4
```

Creating a foreign table is a different matter, and the refusals come one at a time. First the
server: using somebody else's foreign server needs USAGE on it.
```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U fr_read -d learner -c "CREATE FOREIGN TABLE ft_mine (a int) SERVER files OPTIONS (filename '/var/lib/postgresql/xread/data.csv')" 2>&1 | head -3
ERROR:  permission denied for foreign server files
$ psql -c "GRANT USAGE ON FOREIGN SERVER files TO fr_read"
GRANT
```

Then the file itself. Pointing a foreign table at a path is as good as reading that path, so the
option can only be set by a role with the privileges of the predefined role for reading server
files - and the error says exactly that, naming the role in the detail line.
```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U fr_read -d learner -c "CREATE FOREIGN TABLE ft_mine (a int) SERVER files OPTIONS (filename '/var/lib/postgresql/xread/data.csv')" 2>&1 | head -3
ERROR:  permission denied to set the "filename" option of a file_fdw foreign table
DETAIL:  Only roles with privileges of the "pg_read_server_files" role may set this option.
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U fr_read -d learner -c "CREATE FOREIGN TABLE ft_prog (a int) SERVER files OPTIONS (program 'echo 1')" 2>&1 | head -3
ERROR:  permission denied to set the "program" option of a file_fdw foreign table
DETAIL:  Only roles with privileges of the "pg_execute_server_program" role may set this option.
```

The program option has its own predefined role, for the same reason and with more force: a program
runs as the operating system user the server runs as.

Granting the file role lets the create through, and the role can read its own table.
```console runnable
$ psql -c "GRANT pg_read_server_files TO fr_read"
GRANT ROLE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U fr_read -d learner -c "CREATE FOREIGN TABLE ft_mine (id int, name text, amount numeric) SERVER files OPTIONS (filename '/var/lib/postgresql/xread/data.csv', format 'csv', header 'true')"
CREATE FOREIGN TABLE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U fr_read -d learner -tA -c "select count(*) from ft_mine"
4
```

The catalog shows who owns what - the role's table belongs to the role, and the two from earlier
belong to the learner.
```console runnable
$ psql -tA -F '|' -c "select relname, (select rolname from pg_roles where oid = relowner) from pg_class where relname like 'ft_%' order by 1"
ft_mine|fr_read
ft_sales|learner
ft_zip|learner
```

Tidy up the grants before moving on.
```console runnable
$ PGPASSWORD=labpass psql -q -h 127.0.0.1 -U fr_read -d learner -c "DROP FOREIGN TABLE ft_mine" ; psql -q -c "REVOKE pg_read_server_files FROM fr_read" -c "REVOKE USAGE ON FOREIGN SERVER files FROM fr_read"
```

## Joining it to a real table

The point of a foreign table over a loader script is that the file is available to SQL as it is. A
lookup table lives in the database, the file is joined to it, and the aggregate comes out in one
statement.
```console runnable
$ psql -q -c "CREATE TABLE ff_local (name text primary key, region text)" -c "INSERT INTO ff_local VALUES ('alpha', 'north'), ('beta', 'south'), ('gamma', 'north')"
$ psql -tA -F '|' -c "select l.region, count(*), sum(s.amount) from ft_sales s join ff_local l on l.name = s.name group by l.region order by 1"
north|2|40.50
south|1|20.25
```

The plan shows the foreign scan on the inner side of a hash join. The file is read once, in full,
and that is the cost to keep in mind: there is no index on it, so every join reads every line.
```console runnable
$ psql -c "explain (costs off) select l.region, sum(s.amount) from ft_sales s join ff_local l on l.name = s.name group by l.region"
                                 QUERY PLAN
----------------------------------------------------------------------------
 GroupAggregate
   Group Key: l.region
   ->  Sort
         Sort Key: l.region
         ->  Hash Join
               Hash Cond: (l.name = s.name)
               ->  Seq Scan on ff_local l
               ->  Hash
                     ->  Foreign Scan on ft_sales s
                           Foreign File: /var/lib/postgresql/xread/data.csv
(10 rows)
```

Which is the argument for loading it after all. One CREATE TABLE AS turns the file into storage that
can be indexed, analysed, joined repeatedly and backed up - and the size functions start reporting
something other than zero.
```console runnable
$ psql -c "CREATE TABLE ff_copy AS select * from ft_sales"
SELECT 4
$ psql -tA -F '|' -c "select count(*), pg_relation_size('ff_copy') > 0, pg_relation_size('ft_sales') from ff_copy"
4|t|0
```

The rule of thumb: read the file in place when it changes often and is queried rarely, or when the
query is a one-off. Load it when the query is a report that runs all day, or when the rows need an
index, a constraint or a backup.

## Column options

Two of the COPY options are per column rather than per table, and they are set on the column.
```console runnable
$ psql -c "ALTER FOREIGN TABLE ft_sales ALTER COLUMN name OPTIONS (force_not_null 'true')"
ALTER FOREIGN TABLE
$ psql -c "\d+ ft_sales"
                                           Foreign table "public.ft_sales"
 Column |  Type   | Collation | Nullable | Default |       FDW options       | Storage  | Stats target | Description
--------+---------+-----------+----------+---------+-------------------------+----------+--------------+-------------
 id     | integer |           |          |         |                         | plain    |              |
 name   | text    |           |          |         | (force_not_null 'true') | extended |              |
 amount | numeric |           |          |         |                         | main     |              |
Server: files
FDW options: (filename '/var/lib/postgresql/xread/data.csv', format 'csv', header 'true')
```

The FDW options column that was empty earlier now has an entry against one column. Drop it again,
and count what the catalog holds before taking it all down.
```console runnable
$ psql -q -c "ALTER FOREIGN TABLE ft_sales ALTER COLUMN name OPTIONS (DROP force_not_null)"
$ psql -tA -c "select count(*) from pg_foreign_table"
2
```

## Taking it all down

The dependency runs from the foreign tables to the server, so the server cannot go first.
```console runnable
$ psql -c "DROP SERVER files" 2>&1 | head -3
ERROR:  cannot drop server files because other objects depend on it
DETAIL:  foreign table ft_sales depends on server files
foreign table ft_zip depends on server files
```

In the right order it all comes apart, and dropping the extension takes the wrapper with it.
```console runnable
$ psql -q -c "DROP FOREIGN TABLE ft_sales, ft_zip" -c "DROP SERVER files" -c "DROP TABLE ff_local, ff_copy" -c "DROP ROLE fr_read"
$ psql -c "DROP EXTENSION file_fdw"
DROP EXTENSION
$ psql -tA -c "select count(*) from pg_foreign_data_wrapper"
0
```

The files themselves are untouched by any of it, which is the last thing to remember: dropping a
foreign table deletes nothing.
```console runnable
$ sudo rm -rf /var/lib/postgresql/xread ; rm -f /home/learner/lab/home.csv
```

## Other engines

MySQL comes at this from the other end. It has no wrapper that reads an arbitrary file, but it has
a storage engine that keeps a table as a CSV file - so instead of describing a file you already
have, you create a table and MySQL writes the file.
```console runnable
$ mysql learner -e "drop table if exists fc_t" ; mysql learner -e "create table fc_t (id int not null, name char(10) not null) engine=CSV"
$ mysql -B -N learner -e "select table_name, engine from information_schema.tables where table_name = 'fc_t'"
fc_t	CSV
```

It is writable, which the PostgreSQL version is not.
```console runnable
$ mysql learner -e "insert into fc_t values (1, 'alpha'), (2, 'beta')" ; mysql -B -N learner -e "select * from fc_t"
1	alpha
2	beta
```

And the file is a CSV, quoted the way MySQL quotes, sitting in the database directory beside a
metadata file and an index-state file of its own.
```console runnable
$ sudo cat /var/lib/mysql/learner/fc_t.CSV
1,"alpha"
2,"beta"
$ sudo ls -1 /var/lib/mysql/learner | grep fc_t | sed 's/_[0-9]*[.]sdi/_N.sdi/'
fc_t.CSM
fc_t.CSV
fc_t_N.sdi
```

What it costs is everything else. No nullable columns, because the format has nowhere to put a
null; and no indexes at all, which the error counts as a maximum of zero keys.
```console runnable
$ mysql learner -e "create table fc_null (id int, name char(10)) engine=CSV" 2>&1 | head -2
ERROR 1178 (42000) at line 1: The storage engine for the table doesn't support nullable columns
$ mysql learner -e "create index fc_idx on fc_t (id)" 2>&1 | head -2
ERROR 1069 (42000) at line 1: Too many keys specified; max 0 keys allowed
```

```console runnable
$ mysql learner -e "drop table fc_t"
```

SQLite has a CSV virtual table in its source tree as an optional extension, but the shell as shipped
here does not carry the module.
```console runnable
$ sqlite3 :memory: "create virtual table t using csv(filename='/tmp/x.csv')" 2>&1 | head -2
Error: stepping, no such module: csv
```

So the only route is the one from the previous lessons: the shell reads the file itself and copies
it into a real table, inventing text columns from the header line.
```console runnable
$ printf 'id,name\n1,alpha\n' > /home/learner/lab/sq.csv ; sqlite3 /home/learner/lab/sq.db ".import --csv /home/learner/lab/sq.csv t" "select count(*) from t;" ".schema t"
1
CREATE TABLE IF NOT EXISTS "t"(
"id" TEXT, "name" TEXT);
$ rm -f /home/learner/lab/sq.db /home/learner/lab/sq.csv
```
## Check yourself

```quiz
id: ff-three-objects
question: "Which three objects stand between a SELECT and a CSV file read by file_fdw?"
options:
  - text: The foreign data wrapper, a foreign server, and a foreign table
    correct: true
  - text: The extension, a tablespace, and a view
    correct: false
  - text: A foreign server and a foreign table, with no wrapper
    correct: false
  - text: Only a foreign table, which names the file directly
    correct: false
explain: "The wrapper is the code, installed by the extension. The server is a named configuration, empty for this wrapper but required because a foreign table has to belong to one. The table is the shape of one file."
```

```quiz
id: ff-size
question: "What does pg_relation_size report for a file_fdw foreign table?"
options:
  - text: Zero, because the table has no storage of its own
    correct: true
  - text: The size of the file on disk
    correct: false
  - text: An error, because the function does not apply
    correct: false
  - text: The size of the statistics ANALYZE collected
    correct: false
explain: "Nothing about the file is copied into the database. The catalog holds the column list, the options and whatever statistics ANALYZE collected, and the rows live in the file."
```

```quiz
id: ff-readonly
question: "Which of these statements does a file_fdw foreign table accept?"
options:
  - text: None of them - INSERT, UPDATE, DELETE and TRUNCATE are all refused
    correct: true
  - text: INSERT only, which appends to the file
    correct: false
  - text: TRUNCATE only, which empties the file
    correct: false
  - text: All of them, as long as the server may write to the file
    correct: false
explain: "The wrapper is read-only, and each statement has its own error message saying so. Writing the file is the job of whatever produces it."
```

```quiz
id: ff-when-read
question: "You append a line to the file. When does the foreign table show it?"
options:
  - text: On the next query, with no reload of any kind
    correct: true
  - text: After the next ANALYZE
    correct: false
  - text: After the foreign table is dropped and recreated
    correct: false
  - text: Never - the rows were copied in when the table was created
    correct: false
explain: "Every query opens the file from the beginning. That is the feature and the trap: two queries in one transaction can read two different files."
```

```quiz
id: ff-analyze
question: "What does ANALYZE on a file_fdw foreign table do?"
options:
  - text: Reads the file and stores statistics and row and page estimates against the table
    correct: true
  - text: Nothing, because there is no storage to sample
    correct: false
  - text: Refuses, because the table is read-only
    correct: false
  - text: Rewrites the file in a canonical form
    correct: false
explain: "The estimates matter as soon as the file is joined to anything - without them the planner is guessing at how many rows the scan will produce, and picks the join order accordingly."
```

```quiz
id: ff-bad-line
question: "A line in the middle of the file does not fit the column types. What does a count over the table do?"
options:
  - text: Fails with a COPY error naming the line number, and returns nothing
    correct: true
  - text: Returns a count of the lines that did parse
    correct: false
  - text: Returns the full count and logs a warning
    correct: false
  - text: Returns the count of lines before the bad one
    correct: false
explain: "The whole query dies, exactly as a COPY of the same file would. The on_error option set to ignore skips the line instead and leaves a notice counting what it skipped."
```

```quiz
id: ff-filename-priv
question: "A role with USAGE on the foreign server tries to create a foreign table with a filename option. What stops it?"
options:
  - text: The filename option itself, which needs the privileges of pg_read_server_files
    correct: true
  - text: Nothing - USAGE on the server is enough
    correct: false
  - text: The CREATE privilege on the schema, which it also needs
    correct: false
  - text: Ownership of the extension
    correct: false
explain: "Pointing a foreign table at a path is as good as reading that path, so the option is gated on the predefined role for reading server files. The program option is gated on the one for running server programs."
```

```quiz
id: ff-select-priv
question: "A role has SELECT on the foreign table and no operating system access to the file at all. What can it read?"
options:
  - text: Every row, because the server reads the file and hands over the rows
    correct: true
  - text: Nothing, until it is granted pg_read_server_files as well
    correct: false
  - text: Nothing, until the file is made world readable
    correct: false
  - text: Only the rows the planner can satisfy from the statistics
    correct: false
explain: "The file is opened by the server process, as the operating system user the server runs as. A foreign table is therefore a way of publishing a file to roles that cannot see it - which is a reason to think about who you grant SELECT to."
```

```quiz
id: ff-import
question: "Why does IMPORT FOREIGN SCHEMA not work with file_fdw?"
options:
  - text: There is no remote catalog to ask - a file has no list of tables
    correct: true
  - text: It works, but only for files with a header line
    correct: false
  - text: It needs a superuser, and the statement was run as a plain role
    correct: false
  - text: It is supported only from version 19
    correct: false
explain: "Wrappers that talk to a database can be asked what tables exist there. A wrapper that reads a file has nothing to ask, so the column list is always written by hand - and nothing checks it until a query runs."
```

```mistakes
- mistake: Pointing the filename option at a file in your home directory
  fix: Put the file where the server can read it, or read it from the client with a copy instead. The server process opens the file as its own operating system user, and a home directory is closed to it.
- mistake: Expecting a filter on a foreign table to skip lines in the file
  fix: Assume every query reads every line. The filter appears in the plan but is applied after the line has been read and parsed, and there is no index to help.
- mistake: Assuming two queries in one transaction see the same file
  fix: Load the file into a table first if the answers have to agree. Each query opens the file again, so a file that changes between them gives two different answers.
- mistake: Trusting the column list because CREATE FOREIGN TABLE succeeded
  fix: Run a count straight away. The column list is a promise about the file that nothing checks until the first query reads it.
- mistake: Leaving a report running all day against a foreign table
  fix: Load it. One CREATE TABLE AS gives you storage that can be indexed, analysed and backed up, and the file is read once instead of once per query.
- mistake: Dropping the server while foreign tables still point at it
  fix: Drop the tables first, or use CASCADE deliberately. The dependency runs from the table to the server, and the error lists every table that depends on it.
- mistake: Expecting DROP FOREIGN TABLE to delete the file
  fix: Delete the file yourself if that is what you meant. Dropping any of these objects removes catalog rows and nothing else.
- mistake: Joining a freshly created foreign table and wondering about the plan
  fix: ANALYZE it. Without statistics the planner has no idea how many rows the file holds, and the join order it picks will show it.
- mistake: Treating MySQL's CSV engine as the same feature
  fix: Read the restrictions first. It writes the file rather than reading one you have, it allows no nullable columns, and it allows no indexes at all.
- mistake: Looking for the same thing in SQLite because the CSV virtual table exists in its source
  fix: Check whether the module is compiled in, and fall back to the shell's import. The shell as shipped on most systems has no csv module, so the file has to be copied into a real table.
```

## Practice

```task
id: xf-build
title: "A file that answers a query"
goal: |
  Work in `/home/learner/lab/ff-lab/build`. The setup has made
  `/var/lib/postgresql/ffread` writable by you and owned by the server, put a four-row CSV with a
  header line in it as `sales.csv`, and removed any wrapper, server or foreign table left from
  before.

  Install the extension, create a server called `xb_files`, and create a foreign table `xb_t` over
  the file with columns `id int`, `name text` and `amount numeric`. Then read it, read its plan,
  and ask what it costs on disk.

  Write four files:

  1. `made.txt`: three lines, the command tags from the three statements that built it, in that order.
  2. `rows.txt`: one line, pipe separated - the number of rows and the sum of the amounts.
  3. `plan.txt`: two lines, the plan of a plain select with costs turned off, with the leading spaces of each line removed.
  4. `size.txt`: one line, pipe separated - the relation size and the total relation size of the foreign table.
folder: /home/learner/lab/ff-lab/build
setup: |
  mkdir -p /home/learner/lab/ff-lab/build
  rm -f /home/learner/lab/ff-lab/build/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/ffread
  printf 'id,name,amount\n1,alpha,10.50\n2,beta,20.25\n3,gamma,30.00\n4,delta,40.00\n' > /var/lib/postgresql/ffread/sales.csv
  psql -q -c "DROP FOREIGN TABLE IF EXISTS xb_t" -c "DROP SERVER IF EXISTS xb_files CASCADE" -c "DROP EXTENSION IF EXISTS file_fdw CASCADE" 2>/dev/null
hints:
  - 'The three statements are CREATE EXTENSION file_fdw, CREATE SERVER with FOREIGN DATA WRAPPER file_fdw, and CREATE FOREIGN TABLE with a SERVER clause.'
  - 'The options the foreign table needs are filename, format and header, in the same parenthesised list.'
  - 'Redirect each statement to the same file with a double angle bracket so the three tags end up in one file in order, and take the plan with -tA so psql pads nothing.'
checks:
  - name: The three objects were built
    run: cd /home/learner/lab/ff-lab/build && test -s made.txt && cat made.txt
    expect: |
      CREATE EXTENSION
      CREATE SERVER
      CREATE FOREIGN TABLE
  - name: The file answered the query
    run: cd /home/learner/lab/ff-lab/build && test -s rows.txt && cat rows.txt
    expect: "4|100.75"
  - name: A foreign scan naming the file
    run: cd /home/learner/lab/ff-lab/build && test -s plan.txt && cat plan.txt
    expect: |
      Foreign Scan on xb_t
      Foreign File: /var/lib/postgresql/ffread/sales.csv
  - name: No storage of its own
    run: cd /home/learner/lab/ff-lab/build && test -s size.txt && cat size.txt
    expect: "0|0"
solution: |
  cd ~/lab/ff-lab/build
  psql -c "CREATE EXTENSION file_fdw" > made.txt
  psql -c "CREATE SERVER xb_files FOREIGN DATA WRAPPER file_fdw" >> made.txt
  psql -c "CREATE FOREIGN TABLE xb_t (id int, name text, amount numeric) SERVER xb_files OPTIONS (filename '/var/lib/postgresql/ffread/sales.csv', format 'csv', header 'true')" >> made.txt
  psql -tA -F '|' -c "select count(*), sum(amount) from xb_t" > rows.txt
  psql -tA -c "explain (costs off) select * from xb_t" | sed 's/^ *//' > plan.txt
  psql -tA -F '|' -c "select pg_relation_size('xb_t'), pg_total_relation_size('xb_t')" > size.txt
  cat made.txt rows.txt plan.txt size.txt
```

```task
id: xf-refusals
title: "Four refusals and a bad line"
goal: |
  Work in `/home/learner/lab/ff-lab/refuse`. The setup has built the wrapper, a server called
  `xr_files` and a foreign table `xr_t` over a four-row CSV at
  `/var/lib/postgresql/ffread/refuse.csv`.

  Collect the error from each of the four statements that change rows, append a line whose amount is
  not a number and collect what a count does then, add the option that skips such a line and collect
  the notice and the count, and finally point the table at a file that does not exist and collect
  that error.

  Write four files:

  1. `nowrite.txt`: four lines, one error each from an insert, an update, a delete and a truncate, in that order.
  2. `badline.txt`: two lines, the error and its context line from a count over the file with the bad line in it.
  3. `skipped.txt`: two lines, the notice and the count, after adding the option that ignores such a line.
  4. `gone.txt`: one line, the error a count gives once the filename option names a file that is not there.
folder: /home/learner/lab/ff-lab/refuse
setup: |
  mkdir -p /home/learner/lab/ff-lab/refuse
  rm -f /home/learner/lab/ff-lab/refuse/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/ffread
  printf 'id,name,amount\n1,alpha,10.50\n2,beta,20.25\n3,gamma,30.00\n4,delta,40.00\n' > /var/lib/postgresql/ffread/refuse.csv
  psql -q -c "CREATE EXTENSION IF NOT EXISTS file_fdw" -c "DROP SERVER IF EXISTS xr_files CASCADE" -c "CREATE SERVER xr_files FOREIGN DATA WRAPPER file_fdw" -c "CREATE FOREIGN TABLE xr_t (id int, name text, amount numeric) SERVER xr_files OPTIONS (filename '/var/lib/postgresql/ffread/refuse.csv', format 'csv', header 'true')" 2>/dev/null
hints:
  - 'Each refusal is one line, so pipe each statement through head -1 and append to the same file.'
  - 'The option is on_error set to ignore, added with ALTER FOREIGN TABLE and an OPTIONS (ADD ...) clause.'
  - 'The notice goes to standard error, so fold it in with 2>&1 before piping.'
checks:
  - name: Four statements, four refusals
    run: cd /home/learner/lab/ff-lab/refuse && test -s nowrite.txt && cat nowrite.txt
    expect: |
      ERROR:  cannot insert into foreign table "xr_t"
      ERROR:  cannot update foreign table "xr_t"
      ERROR:  cannot delete from foreign table "xr_t"
      ERROR:  cannot truncate foreign table "xr_t"
  - name: The bad line names its line number
    run: cd /home/learner/lab/ff-lab/refuse && test -s badline.txt && cat badline.txt
    expect: |
      ERROR:  invalid input syntax for type numeric: "oops"
      CONTEXT:  COPY xr_t, line 6, column amount: "oops"
  - name: Ignored, counted and noticed
    run: cd /home/learner/lab/ff-lab/refuse && test -s skipped.txt && cat skipped.txt
    expect: |
      NOTICE:  1 row was skipped due to data type incompatibility
      4
  - name: A file that is not there
    run: cd /home/learner/lab/ff-lab/refuse && test -s gone.txt && cat gone.txt
    expect: 'ERROR:  could not open file "/var/lib/postgresql/ffread/nosuch.csv" for reading: No such file or directory'
solution: |
  cd ~/lab/ff-lab/refuse
  psql -c "INSERT INTO xr_t VALUES (9, 'x', 1)" 2>&1 | head -1 > nowrite.txt
  psql -c "UPDATE xr_t SET amount = 0" 2>&1 | head -1 >> nowrite.txt
  psql -c "DELETE FROM xr_t" 2>&1 | head -1 >> nowrite.txt
  psql -c "TRUNCATE xr_t" 2>&1 | head -1 >> nowrite.txt
  printf '5,epsilon,oops\n' >> /var/lib/postgresql/ffread/refuse.csv
  psql -c "select count(*) from xr_t" 2>&1 | head -2 > badline.txt
  psql -q -c "ALTER FOREIGN TABLE xr_t OPTIONS (ADD on_error 'ignore')"
  psql -tA -c "select count(*) from xr_t" 2>&1 | head -2 > skipped.txt
  psql -q -c "ALTER FOREIGN TABLE xr_t OPTIONS (SET filename '/var/lib/postgresql/ffread/nosuch.csv')"
  psql -c "select count(*) from xr_t" 2>&1 | head -1 > gone.txt
  cat nowrite.txt badline.txt skipped.txt gone.txt
```

```task
id: xf-privileges
title: "Who may point a table at a file"
goal: |
  Work in `/home/learner/lab/ff-lab/priv`. The setup has built the wrapper, a server called
  `xp_files`, a foreign table `xp_t` over a four-row CSV, and a login role `xp_r` whose password is
  `labpass`.

  Connect as that role over the loopback address and collect what it gets from a count before any
  grant. Grant it SELECT and collect the count it gets then. Have it try to create a foreign table
  of its own and collect the refusal about the server, then grant USAGE on the server and collect
  the refusal about the filename option, with the line that names the role it would need.

  Write four files:

  1. `denied.txt`: one line, the error the count gives before any grant.
  2. `allowed.txt`: one line, the count after SELECT is granted.
  3. `server.txt`: one line, the error creating a foreign table gives before USAGE is granted.
  4. `filename.txt`: two lines, the error and the detail line creating it gives after USAGE is granted.
folder: /home/learner/lab/ff-lab/priv
setup: |
  mkdir -p /home/learner/lab/ff-lab/priv
  rm -f /home/learner/lab/ff-lab/priv/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/ffread
  printf 'id,name,amount\n1,alpha,10.50\n2,beta,20.25\n3,gamma,30.00\n4,delta,40.00\n' > /var/lib/postgresql/ffread/priv.csv
  psql -q -c "CREATE EXTENSION IF NOT EXISTS file_fdw" -c "DROP SERVER IF EXISTS xp_files CASCADE" -c "DROP ROLE IF EXISTS xp_r" -c "CREATE SERVER xp_files FOREIGN DATA WRAPPER file_fdw" -c "CREATE FOREIGN TABLE xp_t (id int, name text, amount numeric) SERVER xp_files OPTIONS (filename '/var/lib/postgresql/ffread/priv.csv', format 'csv', header 'true')" -c "CREATE ROLE xp_r LOGIN PASSWORD 'labpass'" 2>/dev/null
hints:
  - 'The connection is PGPASSWORD=labpass psql -h 127.0.0.1 -U xp_r -d learner, the same form the lesson used.'
  - 'Use -tA for the count so that the file holds the number and nothing else.'
  - 'The second refusal is two lines, an ERROR and a DETAIL, so take two lines rather than one.'
checks:
  - name: Nothing without a grant
    run: cd /home/learner/lab/ff-lab/priv && test -s denied.txt && cat denied.txt
    expect: "ERROR:  permission denied for foreign table xp_t"
  - name: Four rows with one
    run: cd /home/learner/lab/ff-lab/priv && test -s allowed.txt && cat allowed.txt
    expect: "4"
  - name: The server comes first
    run: cd /home/learner/lab/ff-lab/priv && test -s server.txt && cat server.txt
    expect: "ERROR:  permission denied for foreign server xp_files"
  - name: Then the file itself
    run: cd /home/learner/lab/ff-lab/priv && test -s filename.txt && cat filename.txt
    expect: |
      ERROR:  permission denied to set the "filename" option of a file_fdw foreign table
      DETAIL:  Only roles with privileges of the "pg_read_server_files" role may set this option.
solution: |
  cd ~/lab/ff-lab/priv
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xp_r -d learner -c "select count(*) from xp_t" 2>&1 | head -1 > denied.txt
  psql -q -c "GRANT SELECT ON xp_t TO xp_r"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xp_r -d learner -tA -c "select count(*) from xp_t" > allowed.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xp_r -d learner -c "CREATE FOREIGN TABLE xp_mine (a int) SERVER xp_files OPTIONS (filename '/var/lib/postgresql/ffread/priv.csv')" 2>&1 | head -1 > server.txt
  psql -q -c "GRANT USAGE ON FOREIGN SERVER xp_files TO xp_r"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xp_r -d learner -c "CREATE FOREIGN TABLE xp_mine (a int) SERVER xp_files OPTIONS (filename '/var/lib/postgresql/ffread/priv.csv')" 2>&1 | head -2 > filename.txt
  cat denied.txt allowed.txt server.txt filename.txt
```
