---
id: vacuumdb-reindexdb-and-clusterdb
title: "vacuumdb, reindexdb and clusterdb"
summary: "Three wrappers that turn one maintenance statement into a list of them, in parallel, across a whole database."
minutes: 40
objectives:
  - "Read the statement each of the three programs sends, and name the clause every option becomes."
  - "Choose what gets touched by table, by column, by schema or by transaction age."
  - "Say which program skips a table it may not touch and which one stops, and what a lock in the way does to each."
  - "Run the same three jobs in MySQL with mysqlcheck, and in SQLite with vacuum, analyze and reindex."
---

The previous two lessons were about a program that sends one statement and
a program that sends none. This one is about three programs that send a
list of statements, which is the only interesting thing they do. `VACUUM`,
`ANALYZE`, `REINDEX` and `CLUSTER` all name one object at a time. A
database with four hundred tables in it therefore needs four hundred
statements, in some order, ideally several at once, skipping the ones that
do not need it. That loop is what `vacuumdb`, `reindexdb` and `clusterdb`
are. Each one connects, asks the catalog for a list, and sends one
statement per entry.

So everything in this lesson is a fact about one of three things. The list
the program asks for, which is what the options that choose tables and
schemas change. The statement it sends per entry, which is what every
other option changes, because each one becomes a clause of the SQL command
you already know from the module on [[mvcc-and-vacuum]]. And what it does
when a statement fails, which is the part that differs between the three
programs and is the reason a nightly maintenance script either finishes or
stops in the middle.

The lab is one cluster on port 5944 with a database called shop and a
tablespace beside it, logging every authorised connection under an empty
log prefix so the lines in the log can be counted. Autovacuum is off in it,
so nothing moves unless this lesson moves it. The schema app holds four
tables: `t1` with two thousand rows and two indexes, `t2` and `t3` empty,
and `t4` with two thousand rows for the one measurement about size. There
is a role called plain1 that can reach the schema and owns nothing in it.
Beside the cluster there is a MySQL server of our own on port 3307 with its
general log in a table, and a SQLite database of four thousand rows.

## Three programs, one statement each

They are in the same directory as the rest of the client programs, and
they are the same version as the server.

```console runnable
$ ls /usr/bin/vacuumdb /usr/bin/reindexdb /usr/bin/clusterdb
/usr/bin/clusterdb
/usr/bin/reindexdb
/usr/bin/vacuumdb
```

```console runnable
$ vacuumdb --version; reindexdb --version; clusterdb --version
vacuumdb (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
reindexdb (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
clusterdb (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The help text is worth reading once in full, because it is a list of
`VACUUM` options with two or three additions, and knowing that is most of
the program.

```console runnable
$ vacuumdb --help
vacuumdb cleans and analyzes a PostgreSQL database.

Usage:
  vacuumdb [OPTION]... [DBNAME]

Options:
  -a, --all                       vacuum all databases
      --buffer-usage-limit=SIZE   size of ring buffer used for vacuum
  -d, --dbname=DBNAME             database to vacuum
      --disable-page-skipping     disable all page-skipping behavior
  -e, --echo                      show the commands being sent to the server
  -f, --full                      do full vacuuming
  -F, --freeze                    freeze row transaction information
      --force-index-cleanup       always remove index entries that point to dead tuples
  -j, --jobs=NUM                  use this many concurrent connections to vacuum
      --min-mxid-age=MXID_AGE     minimum multixact ID age of tables to vacuum
      --min-xid-age=XID_AGE       minimum transaction ID age of tables to vacuum
      --missing-stats-only        only analyze relations with missing statistics
      --no-index-cleanup          don't remove index entries that point to dead tuples
      --no-process-main           skip the main relation
      --no-process-toast          skip the TOAST table associated with the table to vacuum
      --no-truncate               don't truncate empty pages at the end of the table
  -n, --schema=SCHEMA             vacuum tables in the specified schema(s) only
  -N, --exclude-schema=SCHEMA     do not vacuum tables in the specified schema(s)
  -P, --parallel=PARALLEL_WORKERS use this many background workers for vacuum, if available
  -q, --quiet                     don't write any messages
      --skip-locked               skip relations that cannot be immediately locked
  -t, --table='TABLE[(COLUMNS)]'  vacuum specific table(s) only
  -v, --verbose                   write a lot of output
  -V, --version                   output version information, then exit
  -z, --analyze                   update optimizer statistics
  -Z, --analyze-only              only update optimizer statistics; no vacuum
      --analyze-in-stages         only update optimizer statistics, in multiple
                                  stages for faster results; no vacuum
  -?, --help                      show this help, then exit

Connection options:
  -h, --host=HOSTNAME       database server host or socket directory
  -p, --port=PORT           database server port
  -U, --username=USERNAME   user name to connect as
  -w, --no-password         never prompt for password
  -W, --password            force password prompt
  --maintenance-db=DBNAME   alternate maintenance database

Read the description of the SQL command VACUUM for details.

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Now the whole idea, in one run. The echo option prints every statement the
program sends, exactly as the four wrappers in the lesson on createdb do.
Asking for one table is the smallest possible job.

```console runnable
$ vacuumdb -e -t app.t2 shop
SELECT pg_catalog.set_config('search_path', '', false);
vacuumdb: vacuuming database "shop"
RESET search_path;
WITH listed_objects (object_oid, column_list) AS (
  VALUES ('app.t2'::pg_catalog.regclass, NULL::pg_catalog.text)
)
SELECT c.relname, ns.nspname, listed_objects.column_list FROM pg_catalog.pg_class c
 JOIN pg_catalog.pg_namespace ns ON c.relnamespace OPERATOR(pg_catalog.=) ns.oid
 CROSS JOIN LATERAL (SELECT c.relkind IN ('p', 'I')) as p (inherited)
 LEFT JOIN pg_catalog.pg_class t ON c.reltoastrelid OPERATOR(pg_catalog.=) t.oid
 LEFT JOIN listed_objects ON listed_objects.object_oid OPERATOR(pg_catalog.=) c.oid
 WHERE c.relpersistence OPERATOR(pg_catalog.!=) 't'
 AND listed_objects.object_oid IS NOT NULL
 ORDER BY c.relpages DESC;
SELECT pg_catalog.set_config('search_path', '', false);
VACUUM (SKIP_DATABASE_STATS) app.t2;
VACUUM (ONLY_DATABASE_STATS);
```

Five things in that output, and they explain the rest of the lesson.

The first statement empties the search path, on this program's own
connection, so that no schema on the path can shadow a catalog name. All
of these programs do it.

The second line is the program talking, on standard error, naming the
database it is about to work on. With several databases there is one such
line each, and it is how you know how far a long run got.

Then the catalog query, which is printed because the echo option prints
every query and not only the maintenance statements. This is the list. For
a single named table it is a trivial query, with the name cast to a
`regclass` so the server resolves it; for a whole database it is the same
query without the predicate that restricts it to the names you listed. Two
details in it matter later. It
excludes temporary relations, and it orders by `relpages` descending, so
the biggest table is vacuumed first and the order changes as soon as sizes
change.

Then the statement, one per entry in the list, with a clause this lesson
will come back to.

And then a second statement nobody asked for, which updates the
database-wide statistics that the per-table statements were told to skip.
Doing it once at the end rather than once per table is the whole reason the
skip clause is there.

The other two programs are smaller, because there is a form of each
statement that means the whole database and neither program needs a list
for it.

```console runnable
$ reindexdb -e shop; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
REINDEX DATABASE shop;
exit 0
```

```console runnable
$ clusterdb -e shop; echo "exit $?"
SELECT pg_catalog.set_config('search_path', '', false);
CLUSTER;
exit 0
```

That `CLUSTER` with no argument is not a mistake. It means every table in
the database that has a clustered index, which may well be none, and that
is why it exits zero having done nothing.

## What it sends for a whole database

Leave the table out and the list is the database. Counting the statements
is more useful than reading them.

```console runnable
$ vacuumdb -e shop 2>&1 | grep -c "^VACUUM"
74
```

Seventy-three per-table statements and the one at the end. Most of them are
catalogs, because a plain run does not distinguish between a table you made
and a table the server made. The five that are ours are the four in the app
schema and the one in public.

```console runnable
$ vacuumdb -e shop 2>&1 | grep -E "^VACUUM \(SKIP_DATABASE_STATS\) (app|public)\." | sort
VACUUM (SKIP_DATABASE_STATS) app.t1;
VACUUM (SKIP_DATABASE_STATS) app.t2;
VACUUM (SKIP_DATABASE_STATS) app.t3;
VACUUM (SKIP_DATABASE_STATS) app.t4;
VACUUM (SKIP_DATABASE_STATS) public.pt;
```

And the last line is always the same one.

```console runnable
$ vacuumdb -e shop 2>&1 | tail -1
VACUUM (ONLY_DATABASE_STATS);
```

## Every option is a clause

Everything below changes the statement rather than the program. The option
spellings are the program's, the clause names are the server's, and the
mapping is the only thing to learn.

The two analyze options are the pair everybody meets first. One adds
analyze to the vacuum, and the other replaces the vacuum with an analyze.

```console runnable
$ vacuumdb -e -z -t app.t2 shop 2>&1 | grep -E "^(VACUUM|ANALYZE)"
VACUUM (SKIP_DATABASE_STATS, ANALYZE) app.t2;
VACUUM (ONLY_DATABASE_STATS);
```

```console runnable
$ vacuumdb -e -Z -t app.t2 shop 2>&1 | grep -E "^(VACUUM|ANALYZE)"
ANALYZE app.t2;
VACUUM (ONLY_DATABASE_STATS);
```

Notice that the second one still sends the final database statistics
statement, because that statement is about the database and not about the
vacuum. And if both are given, the one that does less wins.

```console runnable
$ vacuumdb -e -z -Z -t app.t2 shop 2>&1 | grep -E "^(VACUUM|ANALYZE)"
ANALYZE app.t2;
VACUUM (ONLY_DATABASE_STATS);
```

The staged form is the one to reach for after a restore or an upgrade, when
the planner has nothing at all to work with and the first useful statistics
matter more than the best ones. It makes three passes over the list, each
with its own settings, so a query that runs after the first pass has
something rather than nothing.

```console runnable
$ vacuumdb -e --analyze-in-stages -t app.t2 shop 2>&1 | grep -E "^(SET default|RESET default|ANALYZE)"
SET default_statistics_target=1; SET vacuum_cost_delay=0;
ANALYZE app.t2;
SET default_statistics_target=10; RESET vacuum_cost_delay;
ANALYZE app.t2;
RESET default_statistics_target;
ANALYZE app.t2;
```

The rest of the vacuum options are one clause each.

```console runnable
$ vacuumdb -e -f -t app.t2 shop 2>&1 | grep -E "^VACUUM"
VACUUM (SKIP_DATABASE_STATS, FULL) app.t2;
VACUUM (ONLY_DATABASE_STATS);
```

```console runnable
$ vacuumdb -e -F -t app.t2 shop 2>&1 | grep -E "^VACUUM"
VACUUM (SKIP_DATABASE_STATS, FREEZE) app.t2;
VACUUM (ONLY_DATABASE_STATS);
```

Four of them at once, to show that the order in the clause list is the
program's and not the order they were typed in.

```console runnable
$ vacuumdb -e --disable-page-skipping --no-index-cleanup --no-truncate --skip-locked -t app.t2 shop 2>&1 | grep -E "^VACUUM"
VACUUM (DISABLE_PAGE_SKIPPING, INDEX_CLEANUP FALSE, TRUNCATE FALSE, SKIP_DATABASE_STATS, SKIP_LOCKED) app.t2;
VACUUM (ONLY_DATABASE_STATS);
```

```console runnable
$ vacuumdb -e --no-process-main --no-process-toast -t app.t1 shop 2>&1 | grep -E "^VACUUM"
VACUUM (PROCESS_MAIN FALSE, PROCESS_TOAST FALSE, SKIP_DATABASE_STATS) app.t1;
VACUUM (ONLY_DATABASE_STATS);
```

```console runnable
$ vacuumdb -e --parallel 2 -t app.t1 shop 2>&1 | grep -E "^VACUUM \(S"
VACUUM (SKIP_DATABASE_STATS, PARALLEL 2) app.t1;
```

```console runnable
$ vacuumdb -e --buffer-usage-limit 2MB -t app.t1 shop 2>&1 | grep -E "^VACUUM \(S"
VACUUM (SKIP_DATABASE_STATS, BUFFER_USAGE_LIMIT '2MB') app.t1;
```

The parallel option is workers inside one statement, which is the server
parallelising the index scans of one table. The jobs option, further down,
is connections. They are different things with similar names, and the
module on [[parallel-query-and-jit]] is about the first of them.

## Choosing what to touch

The other half of the options change the list instead of the statement.
The first of them is the one that makes a nightly analyze cheap: only
relations with no statistics at all.

```console runnable
$ vacuumdb -e -Z --missing-stats-only -n app shop 2>&1 | grep -E "^ANALYZE" | sort
ANALYZE app.t1;
ANALYZE app.t2;
ANALYZE app.t3;
ANALYZE app.t4;
```

All four, because nothing in this lab has been analyzed yet. Run it again
and two of them are still missing.

```console runnable
$ vacuumdb -e -Z --missing-stats-only -n app shop 2>&1 | grep -E "^ANALYZE" | sort
ANALYZE app.t2;
ANALYZE app.t3;
```

That is not a bug and it is worth understanding before trusting the option.
A table with no rows produces no statistics rows, so it has missing
statistics for ever, and every run will analyze it again. The catalog says
so.

```console runnable
$ psql -w -X -d shop -tAc "select c.relname, count(*) from pg_statistic s join pg_class c on c.oid = s.starelid join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'app' group by 1 order by 1"
t1|2
t4|2
```

Only the two tables with rows in them left anything behind. So this option
means what it says, which is relations the planner has nothing for, and on
a database full of empty tables that is not the same as relations that
changed.

A table name can carry a column list, in which case only those columns are
analyzed. The parentheses have to survive the shell, so the whole argument
is quoted.

```console runnable
$ vacuumdb -e -Z -t "app.t1(a, b)" shop 2>&1 | grep -E "^ANALYZE"
ANALYZE app.t1(a, b);
```

A schema can be named instead of a table, which is the usual way to leave
the catalogs alone.

```console runnable
$ vacuumdb -e -n app shop 2>&1 | grep -E "^VACUUM \(S" | sort
VACUUM (SKIP_DATABASE_STATS) app.t1;
VACUUM (SKIP_DATABASE_STATS) app.t2;
VACUUM (SKIP_DATABASE_STATS) app.t3;
VACUUM (SKIP_DATABASE_STATS) app.t4;
```

Or excluded, which is the other way round and includes the catalogs.

```console runnable
$ vacuumdb -e -N app shop 2>&1 | grep -cE "^VACUUM \(S"
69
```

Four fewer than the full list of seventy-three, which is exactly the four
tables in the app schema. Their toast tables are not in the list
separately, because vacuuming a table takes its toast table with it unless
the option that skips it says otherwise.

The age options are the ones a wraparound emergency uses. They add a
predicate to the catalog query rather than a clause to the statement.

```console runnable
$ vacuumdb -e --min-xid-age 1000000 shop 2>&1 | grep GREATEST
 AND GREATEST(pg_catalog.age(c.relfrozenxid), pg_catalog.age(t.relfrozenxid))  OPERATOR(pg_catalog.>=) '1000000'::pg_catalog.int4
```

Nothing in this cluster is a million transactions old, so the list comes
back empty and the program sends no maintenance statement at all.

```console runnable
$ vacuumdb -e --min-xid-age 1000000 shop 2>&1 | grep -cE "^VACUUM"
0
```

That is the shape of an anti-wraparound script: run it often, name a high
age, and most nights it does nothing. The module on
[[transaction-internals]] is where the number itself comes from.

And the quiet option, which is the one a cron job wants, removes the
program's own progress lines and leaves the server's warnings alone.

```console runnable
$ vacuumdb -q -t app.t2 shop; echo "exit $?"
exit 0
```

## All databases, and the table that is not in them

The all-databases option connects to each database in turn, in name order,
and does the whole job in each. Combining it with a table name is allowed
and is almost always a mistake, because the name has to exist everywhere.

```console runnable
$ vacuumdb -a -Z -t app.t2 2>&1 | head -2
vacuumdb: vacuuming database "postgres"
vacuumdb: error: query failed: ERROR:  relation "app.t2" does not exist
```

```console runnable
$ vacuumdb -a -Z -t app.t2 > /dev/null 2>&1; echo "exit $?"
exit 1
```

The first database it reached was postgres, which has no schema called app,
so the catalog query failed and the program stopped there. It did not carry
on to the next database. That is the answer to the question this lesson
keeps coming back to: a failure stops the run.

## Three connections instead of one

The jobs option is the reason to use these programs rather than a shell
loop. It opens that many connections and hands out the list between them,
so a database of four hundred tables is vacuumed four at a time rather than
one at a time. The log counts the connections, because this cluster logs
every authorised one.

```console runnable
$ cp p.log b1.log; vacuumdb -j 3 -e -n app shop 2>&1 | grep -cE "^VACUUM \(S"
4
```

```console runnable
$ echo "connections $(( $(grep -c 'database=shop' p.log) - $(grep -c 'database=shop' b1.log) ))"
connections 3
```

Four statements over three connections. And the log says who they were.

```console runnable
$ grep 'database=shop' p.log | tail -1
LOG:  connection authorized: user=learner database=shop application_name=vacuumdb
```

The application name is the program's own, which is how a long maintenance
run is recognised in `pg_stat_activity` and in the log while it is
happening, exactly as the health check was recognised in the previous
lesson. The module on [[monitoring]] has the view.

Two warnings about the number. One connection per job means one more
backend, so the number competes with `max_connections` and with whatever
else runs at that hour. And `VACUUM FULL` and `CLUSTER` take a lock that
excludes everything else on the table, so running several of those at once
is several tables unavailable at once rather than one.

## What a vacuum gives back, and what it does not

This is the measurement that decides whether a maintenance script should
ever say full. The table starts at seventeen pages.

```console runnable
$ psql -w -X -d shop -tAc "select pg_relation_size('app.t4')"
139264
```

```console runnable
$ psql -w -X -q -d shop -c "delete from app.t4 where a % 2 = 0"
```

```console runnable
$ psql -w -X -d shop -tAc "select pg_relation_size('app.t4')"
139264
```

Half the rows are gone and the file is exactly the size it was, which is
the whole point of the module on [[mvcc-and-vacuum]]. Now vacuum it, with
the verbose option, which prints the server's own report on standard error.

```console runnable
$ vacuumdb -v -t app.t4 shop 2> v1.txt > /dev/null; grep -E "index scans|^tuples:|^pages:" v1.txt | head -3
INFO:  finished vacuuming "shop.app.t4": index scans: 1
pages: 0 removed, 17 remain, 17 scanned (100.00% of total), 0 eagerly scanned
tuples: 1000 removed, 1000 remain, 0 are dead but not yet removable
```

A thousand tuples removed, seventeen pages remaining, nothing removed. The
space inside those pages is now free for new rows in this table, and that
is all a plain vacuum ever does.

```console runnable
$ psql -w -X -d shop -tAc "select pg_relation_size('app.t4')"
139264
```

The file is the same size as before. The full form is a different
operation: it writes a new file with the live rows packed into it and
replaces the old one.

```console runnable
$ vacuumdb -f -v -t app.t4 shop 2> v2.txt > /dev/null; grep -E "^INFO" v2.txt | head -1
INFO:  vacuuming "app.t4"
```

```console runnable
$ psql -w -X -d shop -tAc "select pg_relation_size('app.t4')"
73728
```

Seventy-two kilobytes instead of a hundred and thirty-six, and the
difference went back to the filesystem. The price is in the lesson on
rewriting a table online in the module on [[large-tables]]: an exclusive
lock for the whole rewrite, and enough free space for a second copy of the
table while it happens. A nightly script that says full is a nightly
outage.

## Privileges, and the three different answers

A role that may not touch a table gets three different behaviours from
three programs, which is the most important difference between them.

```console runnable
$ vacuumdb -U plain1 -t app.t2 shop; echo "exit $?"
vacuumdb: vacuuming database "shop"
WARNING:  permission denied to vacuum "t2", skipping it
exit 0
```

```console runnable
$ vacuumdb -U plain1 -Z -t app.t2 shop; echo "exit $?"
vacuumdb: vacuuming database "shop"
WARNING:  permission denied to analyze "t2", skipping it
exit 0
```

A warning per table, and a zero status. The run went on to the next table.
That is deliberate: a maintenance account that can reach most of a database
should do most of the job rather than none of it.

```console runnable
$ reindexdb -U plain1 -t app.t1 shop; echo "exit $?"
reindexdb: error: processing of database "shop" failed: ERROR:  permission denied for table t1
exit 1
```

```console runnable
$ clusterdb -U plain1 -t app.t1 shop; echo "exit $?"
clusterdb: error: clustering of table "app.t1" in database "shop" failed: ERROR:  permission denied for table t1
exit 1
```

The other two programs stop, with the server's error and a status of one.
There is no skipping, so a reindex run under an account that does not own
everything fails on the first table it does not own and leaves the rest
untouched. Which privileges those are is the lesson on ownership in the
module on [[roles-and-security]]; what matters here is that the three
programs disagree about what to do with the refusal.

## reindexdb and its five shapes

The same idea with a different statement, and this program has five forms
of it because `REINDEX` does. A table, which means every index on it.

```console runnable
$ reindexdb -e -t app.t1 shop 2>&1 | grep -E "^REINDEX"
REINDEX TABLE app.t1;
```

One index by name.

```console runnable
$ reindexdb -e -i app.t1_pkey shop 2>&1 | grep -E "^REINDEX"
REINDEX INDEX app.t1_pkey;
```

A schema, which the server expands itself, so there is no list and no jobs
to hand out.

```console runnable
$ reindexdb -e -S app shop 2>&1 | grep -E "^REINDEX"
REINDEX SCHEMA app;
```

The whole catalog, which is a statement of its own and names the database
in it.

```console runnable
$ reindexdb -e -s shop 2>&1 | grep -E "^REINDEX"
REINDEX SYSTEM shop;
```

And both at once, which is two statements and is how a full rebuild is
written.

```console runnable
$ reindexdb -e -s -t app.t1 shop 2>&1 | grep -E "^REINDEX"
REINDEX SYSTEM shop;
REINDEX TABLE app.t1;
```

The concurrent form builds the new index beside the old one and swaps them,
so readers and writers are not locked out for the duration. It is a clause
in the statement, exactly like the vacuum options.

```console runnable
$ reindexdb -e --concurrently -t app.t1 shop 2>&1 | grep -E "^REINDEX"
REINDEX TABLE CONCURRENTLY app.t1;
```

With one thing to know about it. A table with no indexes at all produces a
notice rather than nothing, because the concurrent code path says so.

```console runnable
$ reindexdb --concurrently -t app.t2 shop; echo "exit $?"
NOTICE:  table "t2" has no indexes that can be reindexed concurrently
exit 0
```

## Jobs, a tablespace and the verbose output

The jobs option has a consequence here that it does not have for vacuumdb.
A schema cannot be handed out between connections as one statement, so the
program replaces it with a list of tables.

```console runnable
$ cp p.log b2.log; reindexdb -e -j 2 -S app shop 2>&1 | grep -E "^REINDEX" | sort
REINDEX TABLE app.t1;
REINDEX TABLE app.t2;
REINDEX TABLE app.t3;
REINDEX TABLE app.t4;
```

```console runnable
$ echo "connections $(( $(grep -c 'database=shop' p.log) - $(grep -c 'database=shop' b2.log) ))"
connections 2
```

So asking for a schema and asking for jobs gives a different set of
statements than asking for a schema alone, which is worth knowing when
reading the server log afterwards.

The tablespace option is the one that makes this program more than a loop,
because it rebuilds the indexes somewhere else, and there is no other way
to move an index without dropping it. The module on
[[databases-and-tablespaces]] is where the tablespace came from.

```console runnable
$ reindexdb -e --tablespace=lab1 -t app.t1 shop 2>&1 | grep -E "^REINDEX"
REINDEX (TABLESPACE lab1) TABLE app.t1;
```

```console runnable
$ reindexdb -e --tablespace=lab1 --concurrently -t app.t1 shop 2>&1 | grep -E "^REINDEX"
REINDEX (TABLESPACE lab1) TABLE CONCURRENTLY app.t1;
```

The verbose option prints one line per index, and the count is the honest
answer to how many indexes a table has.

```console runnable
$ reindexdb -v -t app.t1 shop 2> r1.txt > /dev/null; grep -c "^INFO" r1.txt; grep "^INFO" r1.txt | grep -v pg_toast | sort
3
INFO:  index "t1_b" was reindexed
INFO:  index "t1_pkey" was reindexed
```

Three, from a table with two indexes on it, because the toast table has an
index of its own and a reindex of the table rebuilds it too. Its name
carries an object identifier, so it is not printed here.

## What reindexdb refuses

```console runnable
$ reindexdb -s --concurrently shop; echo "exit $?"
reindexdb: error: processing of database "shop" failed: ERROR:  cannot reindex system catalogs concurrently
exit 1
```

The catalogs cannot be rebuilt concurrently, which is the one combination
of its own options the program rejects on the server's behalf rather than
its own.

```console runnable
$ reindexdb -t nosuch shop 2>&1 | head -1
reindexdb: error: query failed: ERROR:  relation "nosuch" does not exist
```

```console runnable
$ reindexdb -t nosuch shop > /dev/null 2>&1; echo "exit $?"
exit 1
```

A table that does not exist fails in the catalog query, before any
maintenance statement, with a status of one.

```console runnable
$ reindexdb --nosuch; echo "exit $?"
/usr/lib/postgresql/18/bin/reindexdb: unrecognized option '--nosuch'
reindexdb: hint: Try "reindexdb --help" for more information.
exit 1
```

An unrecognised option is caught by the program before it connects to
anything, and the message names the real binary behind the wrapper on the
path. That is the same arrangement as the four wrappers in the first lesson
of this module.

## clusterdb, and the index it needs you to name

This program is the shortest of the three and the only one that usually
does nothing, because `CLUSTER` needs to be told once, in the table
definition, which index to order by.

```console runnable
$ clusterdb -e -t app.t1 shop 2>&1 | grep -E "^(CLUSTER|clusterdb)"
CLUSTER app.t1;
clusterdb: error: clustering of table "app.t1" in database "shop" failed: ERROR:  there is no previously clustered index for table "t1"
```

```console runnable
$ clusterdb -t app.t1 shop > /dev/null 2>&1; echo "exit $?"
exit 1
```

The statement went to the server and the server refused it, which is the
division of labour in all three programs. Tell the table which index it
is clustered on and the same command works.

```console runnable
$ psql -w -X -q -d shop -c "alter table app.t1 cluster on t1_b"
```

```console runnable
$ clusterdb -e -t app.t1 shop 2>&1 | grep -E "^(CLUSTER|clusterdb)"; echo "exit $?"
CLUSTER app.t1;
exit 0
```

And with no table named, the statement is the bare one from the beginning
of the lesson, which now has exactly one table to work on.

```console runnable
$ clusterdb -e shop 2>&1 | grep -E "^CLUSTER"; echo "exit $?"
CLUSTER;
exit 0
```

The verbose option prints how the rewrite was done, which is either a
sequential scan and a sort or an index scan, and is the same choice the
planner makes everywhere else.

```console runnable
$ clusterdb -v -t app.t1 shop 2> c1.txt > /dev/null; grep -c "^INFO" c1.txt; grep "^INFO" c1.txt | head -1
2
INFO:  clustering "app.t1" using sequential scan and sort
```

The one refusal worth measuring is the combination that means two different
things at once.

```console runnable
$ clusterdb -a -d shop; echo "exit $?"
clusterdb: error: cannot cluster all databases and a specific one at the same time
exit 1
```

All three programs have that pair and all three refuse it the same way.

## A lock in the way

A maintenance run meets locks. This is the behaviour that decides what a
nightly script does at two in the morning when a long transaction is still
open. Take an exclusive lock on one table in the background and wait for it
to appear.

```console runnable
$ { echo "begin; lock table app.t3 in access exclusive mode;"; sleep 25; } < /dev/null | psql -w -X -q -d shop > /dev/null 2>&1 &
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -X -d shop -tAc "select count(*) from pg_locks where relation is not null and strpos(mode, chr(69)) > 0")" -ge 1 ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Now vacuum that table, telling the program to skip what it cannot lock
immediately.

```console runnable
$ vacuumdb --skip-locked -t app.t3 shop; echo "exit $?"
vacuumdb: vacuuming database "shop"
WARNING:  skipping vacuum of "t3" --- lock not available
exit 0
```

A warning, the table untouched, and a status of zero. The run would have
gone on to the next table. Without that option the statement waits for the
lock for as long as the lock is held, which is the default and is usually
wrong for a maintenance window; the way to bound it is the server setting,
handed to the program through the environment variable every client reads.

```console runnable
$ PGOPTIONS="-c lock_timeout=2000" vacuumdb -t app.t3 shop; echo "exit $?"
vacuumdb: vacuuming database "shop"
vacuumdb: error: processing of database "shop" failed: ERROR:  canceling statement due to lock timeout
exit 1
```

Two seconds and then the server cancelled the statement, and this time the
program stopped with a status of one. So the two options are not
alternatives: one of them skips the table and carries on, the other gives
up on the whole run. The module on [[locking]] is where both of these live.

## The same job in MySQL

MySQL puts all four jobs in one program, with an option per job, and it
reads the same table list from the server rather than from a catalog query
of its own. The default job is a check.

```console runnable
$ mysqlcheck -S /home/learner/lab/md/my.sock -u root mch1; echo "exit $?"
mch1.t1                                            OK
exit 0
```

The column width is the program's; the word at the end is the server's
answer per table. Analyze is an option rather than a program.

```console runnable
$ mysqlcheck -S /home/learner/lab/md/my.sock -u root --analyze mch1
mch1.t1                                            OK
```

Optimize is where the output stops being one word, because what it does
depends on the storage engine, and for the default one it is a rewrite.

```console runnable
$ mysqlcheck -S /home/learner/lab/md/my.sock -u root --optimize mch1
mch1.t1
note     : Table does not support optimize, doing recreate + analyze instead
status   : OK
```

And repair is the one that does not exist for the default engine at all.

```console runnable
$ mysqlcheck -S /home/learner/lab/md/my.sock -u root --repair mch1; echo "exit $?"
mch1.t1
note     : The storage engine for the table doesn't support repair
exit 0
```

Both of those are notes rather than errors, and both exit zero, which is
the trap: a script that checks only the status cannot tell a table that was
repaired from a table whose engine has no repair. The general log of this
server shows what it actually sent.

```console runnable
$ mysql -S /home/learner/lab/md/my.sock -u root -NB -e "select argument from mysql.general_log where command_type = 'Query' and argument not like 'select%'"
SHOW /*!50002 FULL*/ TABLES
CHECK TABLE `t1`
SHOW /*!50002 FULL*/ TABLES
ANALYZE TABLE `t1`
SHOW /*!50002 FULL*/ TABLES
OPTIMIZE TABLE `t1`
SHOW /*!50002 FULL*/ TABLES
REPAIR TABLE `t1`
```

One list query per run and one statement per table, which is exactly the
shape of the three Postgres programs. The help text explains the one thing
that is genuinely different about it, which is that the four jobs are one
program and the last option given wins.

```console runnable
$ mysqlcheck --help | sed -n '/This program can be used/,/^$/p'
This program can be used to CHECK (-c, -m, -C), REPAIR (-r), ANALYZE (-a),
or OPTIMIZE (-o) tables. Some of the options (like -e or -q) can be
used at the same time. Not all options are supported by all storage engines.
Please consult the MySQL manual for latest information about the
above. The options -c, -r, -a, and -o are exclusive to each other, which
means that the last option will be used, if several was specified.
```

The distribution also installs this program under three more names, so that
a script can say what it means: the program looks at the name it was
invoked under and picks the default job from it. There is nothing here for
the fourth Postgres job, because MySQL has no notion of clustering a table
by a chosen index; the primary key is the physical order and always was,
which the module on [[other-engines]] goes through.

## And in SQLite

There is no server, no catalog query and no list, so all three jobs are
statements typed at the shell. The page counts are the measurement, because
a file is all there is.

```console runnable
$ sqlite3 a.db "pragma page_size; pragma page_count; pragma freelist_count"
4096
155
0
```

```console runnable
$ sqlite3 a.db "delete from t where a % 2 = 0"; sqlite3 a.db "pragma page_count; pragma freelist_count"
155
2
```

Delete half the rows and the file has not moved: a hundred and fifty-five
pages still, two of them now on the free list. Pages that go entirely empty
are added to that list and reused by later inserts, which is a plain vacuum
and an autovacuum in one sentence.

```console runnable
$ stat -c '%n %s' a.db
a.db 634880
```

The statement that gives the space back is the same word Postgres uses and
does what `VACUUM FULL` does rather than what `VACUUM` does: it writes the
whole database out again.

```console runnable
$ sqlite3 a.db "vacuum"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 a.db "pragma page_count; pragma freelist_count"; stat -c '%n %s' a.db
79
0
a.db 323584
```

Half the pages and half the file. The analyze statement is the same word
too, and writes its results into an ordinary table.

```console runnable
$ sqlite3 a.db "analyze"; sqlite3 a.db "select tbl, idx, stat from sqlite_stat1 order by 1, 2"
t|sqlite_autoindex_t_1|2000 1
t|t_b|2000 1
```

Two rows, because the table has two indexes: the one we made and the one
the primary key needed. Each row says how many rows the index covers and
how many of them a lookup of one value finds, which is the whole of what
the SQLite planner has to work with, against the pages of statistics in
the module on [[explain-and-the-planner]].

```console runnable
$ sqlite3 a.db "reindex"; echo "exit $?"
exit 0
```

Reindex is there as well, and so is the pragma that is the nearest thing to
a maintenance script: it looks at what has changed since the last analyze
and analyzes only that.

```console runnable
$ sqlite3 a.db "pragma optimize"; echo "exit $?"
exit 0
```

And the one thing SQLite has that the others do not is a vacuum that writes
somewhere else, which is a backup of a live database with the free pages
left out.

```console runnable
$ sqlite3 a.db "vacuum into 'b.db'"; stat -c '%n %s' a.db b.db
a.db 327680
b.db 327680
```

```console runnable
$ sqlite3 a.db "vacuum into 'b.db'"; echo "exit $?"
Error: stepping, output file already exists
exit 1
```

It refuses to overwrite, which is the opposite of almost every other file
the shell writes, and is worth knowing before putting it in a cron job that
runs twice.

## What to remember

All three programs are a catalog query and a loop. The query is the list of
objects, the loop sends one statement per entry, and the echo option prints
both so nothing has to be guessed.

Every option that is not about choosing objects is a clause of the
statement. The analyze options turn a vacuum into a vacuum with analyze or
into an analyze alone, the full and freeze options are the clauses of those
names, and the four skip options become one clause list in an order the
program chose.

A per-table statement always carries the clause that skips the
database-wide statistics, and one final statement updates them once. That
is a saving, not an omission.

The option that analyzes only what has no statistics will analyze an empty
table on every run for ever, because an empty table produces no statistics
rows to find.

The jobs option is connections and the parallel option is workers inside
one statement. Jobs compete with the connection limit; parallel workers
compete with the server's worker pool.

A plain vacuum gives space back to the table and not to the filesystem. The
full form gives it back to the filesystem, and takes an exclusive lock and
a second copy of the table to do it.

The three programs disagree about refusals. vacuumdb warns and carries on;
reindexdb and clusterdb stop with a status of one. A table it cannot lock
is the same story: the skip option warns and continues, a lock timeout ends
the run.

In MySQL the four jobs are one program with an option each, and a note
saying the engine does not support what you asked for still exits zero. In
SQLite the three jobs are three statements, vacuum is the full form, and
the vacuum that writes to another file refuses to overwrite it.

```quiz
id: md-q1
question: A single-table vacuumdb run under the echo option prints two maintenance statements rather than one. What is the second one?
options:
  - text: A statement that updates the database-wide statistics, which every per-table statement was told to skip
    correct: true
    explain: Each per-table statement carries the clause that skips the database statistics, and one final statement updates them once for the whole run, which is cheaper than doing it per table.
  - text: A repeat of the same vacuum, because the program vacuums the toast table separately
    why: A vacuum of a table takes its toast table with it, in the same statement, unless the option that skips the toast table says otherwise.
  - text: A commit, because the program wraps the run in a transaction
    why: None of these programs opens a transaction. Vacuum cannot run inside one, which is why each statement is sent on its own.
  - text: An analyze, which the program always sends after a vacuum
    why: Analyze is sent only when one of the analyze options asks for it, and then it is a clause of the vacuum or a statement that replaces it.
```
```quiz
id: md-q2
question: Both analyze options are given on the same command line. What does the program send?
options:
  - text: An analyze on its own, because the analyze-only option wins
    correct: true
    explain: The option that does less wins, so a command line carrying both sends the bare analyze and no vacuum at all, which is a surprise if the intention was to vacuum.
  - text: A vacuum with the analyze clause, because the earlier option wins
    why: The order the options were typed in does not come into it. The analyze-only option takes precedence whichever way round they are given.
  - text: An error, because the two options contradict each other
    why: They are not refused together. Only a few combinations are refused, such as the full option together with the analyze-only option.
  - text: A vacuum with the analyze clause followed by a second bare analyze
    why: One statement per table is the rule for all three programs, apart from the one database-wide statement at the end.
```
```quiz
id: md-q3
question: A nightly job runs vacuumdb with the option that analyzes only relations with missing statistics. It reports the same two tables every night. What is the most likely reason?
options:
  - text: Those tables are empty, so an analyze of them writes no statistics rows and they are missing statistics for ever
    correct: true
    explain: The option looks for relations the planner has nothing for, and an empty table produces nothing to find, so it qualifies on every run no matter how often it is analyzed.
  - text: The analyze is failing silently on those two tables
    why: A failure would print the server's error, and for an analyze under vacuumdb it would be a warning or would stop the run, not silence.
  - text: Autovacuum is removing the statistics between runs
    why: Autovacuum writes statistics; it does not remove them. In this lab it is switched off entirely.
  - text: The option only looks at tables that changed, and those two change every night
    why: It is the other way round, since the option ignores whether anything changed and looks only at whether statistics exist.
```
```quiz
id: md-q4
question: What is the difference between the jobs option and the parallel option?
options:
  - text: Jobs is how many connections the program opens; parallel is how many workers the server uses inside one statement
    correct: true
    explain: Jobs hands the table list out between that many connections, so it competes with the connection limit, while parallel becomes a clause of the vacuum and competes with the server's worker pool.
  - text: Jobs is for vacuumdb and parallel is for reindexdb
    why: Jobs exists in vacuumdb and reindexdb; parallel is a vacuum clause and belongs to vacuumdb alone.
  - text: Jobs runs the databases in parallel and parallel runs the tables in parallel
    why: The all-databases option works through databases strictly one at a time, and jobs is what parallelises the tables within one.
  - text: They are two spellings of the same thing, kept for compatibility
    why: They are measurable as different things, since the jobs option changes the number of authorised connections in the server log while the parallel option changes the text of the statement.
```
```quiz
id: md-q5
question: A table had half its rows deleted. A plain vacuumdb run reports a thousand tuples removed and no pages removed, and the file on disk is the size it was. Why?
options:
  - text: A plain vacuum makes the space inside the pages reusable by that table and does not give pages back to the filesystem
    correct: true
    explain: That is the division this whole lesson rests on, since the space is free for new rows in the same table and only the full form writes a new file and returns the difference to the filesystem.
  - text: The vacuum has not finished; the file shrinks when the next checkpoint runs
    why: Nothing later shrinks the file. The report is the end of the operation, and a second run reports the same thing.
  - text: The pages are not removed because the deleted rows are still visible to an open transaction
    why: The report says the tuples were removed, which means they were not visible to anybody. Even with every tuple removed, pages in the middle of a file cannot be given back.
  - text: The truncate option was off, so trailing empty pages were kept
    why: That option affects empty pages at the end of the table only. Here the free space is spread through the file, where no option can return it.
```
```quiz
id: md-q6
question: A maintenance script runs as a role that owns some of a database and not the rest. What happens?
options:
  - text: vacuumdb warns per table and exits zero, while reindexdb and clusterdb stop at the first refusal with a status of one
    correct: true
    explain: The three programs genuinely disagree, and it decides what a nightly script does, since the vacuum gets through most of the database while the reindex stops and leaves the rest untouched.
  - text: All three warn and carry on, because they are built from the same code
    why: They share the connection code, not the error handling. Only vacuumdb turns a refusal into a warning.
  - text: All three stop at the first refusal
    why: A privilege refusal from a vacuum is a warning from the server and vacuumdb treats it as one, which is deliberate.
  - text: None of them is refused, because these programs connect as the server's own account
    why: They are ordinary clients and connect as whichever role was named. Every privilege check applies to them.
```
```quiz
id: md-q7
question: A vacuum meets a table locked by somebody else. What is the difference between the skip-locked option and a lock timeout?
options:
  - text: The skip option warns, leaves the table and carries on with a status of zero; a lock timeout cancels the statement and the run stops with a status of one
    correct: true
    explain: They are not two spellings of the same caution. One is per table and survivable, the other ends the whole run, so a maintenance window usually wants the first.
  - text: Both skip the table and carry on; the timeout only changes how long it waits first
    why: The cancelled statement is an error from the server, and an error other than a privilege refusal stops a vacuumdb run.
  - text: The skip option waits for the lock for the length of the timeout, then skips
    why: The skip option does not wait at all. It asks for the lock without waiting and gives up immediately if it cannot have it.
  - text: Both stop the run, but with different exit statuses
    why: The skip option exits zero. That is the whole reason it exists.
```
```quiz
id: md-q8
question: What does a clusterdb run with no table named do on a database where nothing has ever been clustered?
options:
  - text: It sends one bare cluster statement, which does nothing, and exits zero
    correct: true
    explain: The statement with no argument means every table that has a clustered index, so on a database where no table names one it is a successful statement that touches nothing.
  - text: It refuses, because there is nothing to cluster
    why: Nothing refuses it. The server has a form of the statement that means the whole database, and an empty set of tables is not an error.
  - text: It clusters every table by its primary key
    why: A primary key is not a clustered index until a table is told that it is. That is what the clause in the table definition does.
  - text: It asks the catalog for a list and sends one statement per table
    why: It needs no list for this case. The list is only built when tables are named or a schema is given.
```
```quiz
id: md-q9
question: A script calls mysqlcheck with the repair option against an InnoDB table and checks only the exit status. What does it conclude?
options:
  - text: That the repair succeeded, because a note saying the engine does not support repair still exits zero
    correct: true
    explain: The output carries the note and the status carries nothing, which is the same shape of trap as the MySQL health check in the previous lesson, where the text and the status say different things.
  - text: That the repair failed, because the status is one
    why: The status is zero. Nothing about this counts as a failure to the program.
  - text: Nothing, because the program refuses the option for that engine before connecting
    why: It connects, lists the tables and sends the repair statement. The note comes back from the server per table.
  - text: That the table does not exist, because that is the only error the program reports
    why: A missing table is reported per table like everything else, and the run still exits zero for it.
```
```task
id: md-sends
title: What the three programs send
folder: /home/learner/lab/md-sends
timeout: 300
setup: |
  mkdir -p /home/learner/lab/md-sends
  rm -f /home/learner/lab/md-sends/one.txt /home/learner/lab/md-sends/clauses.txt /home/learner/lab/md-sends/scope.txt /home/learner/lab/md-sends/other.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6080 whose socket lives in the task folder, with autovacuum off, a database called shop, a schema called app holding a table t1 of five hundred rows with a primary key and an empty table t2.

  Then produce four files, each one made with the echo option so that what you keep is the statements the programs sent:

  1. `one.txt` -- every search path statement and every vacuum statement of a single run that names the table t2, in the order they were sent
  2. `clauses.txt` -- one statement per line for four more runs on t2, which are the analyze option, the analyze-only option, the full and freeze options together, and the no-truncate and skip-locked options together
  3. `scope.txt` -- the number of per-table statements a run over the schema app sends, then the statement a run that analyzes only the columns a and b of t1 sends, then the number of vacuum statements a run with a minimum transaction age of a million sends
  4. `other.txt` -- the statement reindexdb sends for the whole database, then for the schema app, then for the table t1 concurrently, and then the statement clusterdb sends for the whole database
hints:
  - 'The echo option prints the catalog query as well as the maintenance statements, so grep for the beginnings of the lines you want rather than keeping everything.'
  - 'The analyze-only option sends a statement that starts with the word ANALYZE, so that one needs a different pattern from the others.'
  - 'The combination of no-truncate and skip-locked produces a clause list that does not begin with the skip clause, which is worth remembering when writing the pattern for it.'
  - 'Counting statements rather than reading them is what grep does with its count option, and it is the right answer for two of the three lines in the third file.'
solution: |
  cd /home/learner/lab/md-sends
  rm -f one.txt clauses.txt scope.txt other.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6080" "unix_socket_directories = '/home/learner/lab/md-sends'" "listen_addresses = ''" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/md-sends
  export PGPORT=6080
  createdb shop
  psql -w -X -q -d shop -c "create schema app"
  psql -w -X -q -d shop -c "create table app.t1 (a int primary key, b text)"
  psql -w -X -q -d shop -c "insert into app.t1 select i, md5(i::text) from generate_series(1, 500) i"
  psql -w -X -q -d shop -c "create table app.t2 (a int)"
  vacuumdb -e -t app.t2 shop 2>&1 | grep -E "^(SELECT pg_catalog|VACUUM)" > one.txt
  vacuumdb -e -z -t app.t2 shop 2>&1 | grep -E "^VACUUM \(S" > clauses.txt
  vacuumdb -e -Z -t app.t2 shop 2>&1 | grep -E "^ANALYZE" >> clauses.txt
  vacuumdb -e -f -F -t app.t2 shop 2>&1 | grep -E "^VACUUM \(S" >> clauses.txt
  vacuumdb -e --no-truncate --skip-locked -t app.t2 shop 2>&1 | grep -E "^VACUUM \(T" >> clauses.txt
  vacuumdb -e -n app shop 2>&1 | grep -cE "^VACUUM \(S" > scope.txt
  vacuumdb -e -Z -t "app.t1(a, b)" shop 2>&1 | grep -E "^ANALYZE" >> scope.txt
  vacuumdb -e --min-xid-age 1000000 shop 2>&1 | grep -cE "^VACUUM" >> scope.txt
  reindexdb -e shop 2>&1 | grep -E "^REINDEX" > other.txt
  reindexdb -e -S app shop 2>&1 | grep -E "^REINDEX" >> other.txt
  reindexdb -e --concurrently -t app.t1 shop 2>&1 | grep -E "^REINDEX" >> other.txt
  clusterdb -e shop 2>&1 | grep -E "^CLUSTER" >> other.txt
checks:
  - name: "The statements of one run"
    run: cd /home/learner/lab/md-sends && test -s one.txt && cat one.txt
    expect: |
      SELECT pg_catalog.set_config('search_path', '', false);
      SELECT pg_catalog.set_config('search_path', '', false);
      VACUUM (SKIP_DATABASE_STATS) app.t2;
      VACUUM (ONLY_DATABASE_STATS);
  - name: "The clause for each option"
    run: cd /home/learner/lab/md-sends && test -s clauses.txt && cat clauses.txt
    expect: |
      VACUUM (SKIP_DATABASE_STATS, ANALYZE) app.t2;
      ANALYZE app.t2;
      VACUUM (SKIP_DATABASE_STATS, FULL, FREEZE) app.t2;
      VACUUM (TRUNCATE FALSE, SKIP_DATABASE_STATS, SKIP_LOCKED) app.t2;
  - name: "What got chosen"
    run: cd /home/learner/lab/md-sends && test -s scope.txt && cat scope.txt
    expect: |
      2
      ANALYZE app.t1(a, b);
      0
  - name: "The other two programs"
    run: cd /home/learner/lab/md-sends && test -s other.txt && cat other.txt
    expect: |
      REINDEX DATABASE shop;
      REINDEX SCHEMA app;
      REINDEX TABLE CONCURRENTLY app.t1;
      CLUSTER;
```
```task
id: md-choose
title: Choosing, jobs and refusals
folder: /home/learner/lab/md-choose
timeout: 300
setup: |
  mkdir -p /home/learner/lab/md-choose
  rm -f /home/learner/lab/md-choose/missing.txt /home/learner/lab/md-choose/jobs.txt /home/learner/lab/md-choose/priv.txt /home/learner/lab/md-choose/refuse.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6081 whose socket lives in the task folder, with autovacuum off, an empty log prefix and authorised connections logged. Give it a database called shop, a schema called app holding a table t1 of five hundred rows and two empty tables t2 and t3, and a role called plain1 that may use the schema and owns nothing in it.

  Then produce four files:

  1. `missing.txt` -- the analyze statements of two consecutive runs over the schema app that analyze only relations with missing statistics, each run's statements sorted
  2. `jobs.txt` -- the number of per-table statements a run over the schema app with three jobs sends, then behind the label connections the number of connections that run authorised
  3. `priv.txt` -- the warning vacuumdb prints when it runs as plain1 against t2 and its exit status behind the label vacuumdb, then the server error reindexdb gets for t1 and its status behind the label reindexdb, then the status clusterdb gets behind the label clusterdb
  4. `refuse.txt` -- the server error for a concurrent reindex of the catalogs, then the exit status of a reindex of a table that does not exist behind the label missing table, then the whole line clusterdb prints when it is asked for all databases and one database at the same time
hints:
  - 'Count the connections by copying the log before the run and subtracting the count of authorised lines for the database from the count after it.'
  - 'Taking the output and taking the exit status of the same command in one line gives you the status of the last program in the pipeline, so run each of these twice, once for the text and once with the output thrown away for the status.'
  - 'The server errors are easier to keep with a grep that prints only the matching part of the line, starting at the word ERROR.'
  - 'The last command of the file is a program that exits one on purpose, so end the solution with something that succeeds or it will look like a failure.'
solution: |
  cd /home/learner/lab/md-choose
  rm -f missing.txt jobs.txt priv.txt refuse.txt p.log b1.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6081" "unix_socket_directories = '/home/learner/lab/md-choose'" "listen_addresses = ''" "log_line_prefix = ''" "log_connections = 'authorization'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/md-choose
  export PGPORT=6081
  createdb shop
  psql -w -X -q -d shop -c "create schema app"
  psql -w -X -q -d shop -c "create table app.t1 (a int primary key, b text)"
  psql -w -X -q -d shop -c "insert into app.t1 select i, md5(i::text) from generate_series(1, 500) i"
  psql -w -X -q -d shop -c "create table app.t2 (a int)"
  psql -w -X -q -d shop -c "create table app.t3 (a int)"
  psql -w -X -q -d shop -c "create role plain1 login"
  psql -w -X -q -d shop -c "grant usage on schema app to plain1"
  vacuumdb -e -Z --missing-stats-only -n app shop 2>&1 | grep -E "^ANALYZE" | sort > missing.txt
  vacuumdb -e -Z --missing-stats-only -n app shop 2>&1 | grep -E "^ANALYZE" | sort >> missing.txt
  cp p.log b1.log
  vacuumdb -j 3 -e -n app shop 2>&1 | grep -cE "^VACUUM \(S" > jobs.txt
  echo "connections $(( $(grep -c 'database=shop' p.log) - $(grep -c 'database=shop' b1.log) ))" >> jobs.txt
  vacuumdb -U plain1 -t app.t2 shop 2>&1 | grep WARNING > priv.txt
  vacuumdb -U plain1 -t app.t2 shop > /dev/null 2>&1
  echo "vacuumdb exit $?" >> priv.txt
  reindexdb -U plain1 -t app.t1 shop 2>&1 | grep -o "ERROR.*" >> priv.txt
  reindexdb -U plain1 -t app.t1 shop > /dev/null 2>&1
  echo "reindexdb exit $?" >> priv.txt
  clusterdb -U plain1 -t app.t1 shop > /dev/null 2>&1
  echo "clusterdb exit $?" >> priv.txt
  reindexdb -s --concurrently shop 2>&1 | grep -o "ERROR.*" > refuse.txt
  reindexdb -t nosuch shop > /dev/null 2>&1
  echo "missing table exit $?" >> refuse.txt
  clusterdb -a -d shop >> refuse.txt 2>&1
  test -s refuse.txt
checks:
  - name: "Missing statistics, twice"
    run: cd /home/learner/lab/md-choose && test -s missing.txt && cat missing.txt
    expect: |
      ANALYZE app.t1;
      ANALYZE app.t2;
      ANALYZE app.t3;
      ANALYZE app.t2;
      ANALYZE app.t3;
  - name: "Statements and connections"
    run: cd /home/learner/lab/md-choose && test -s jobs.txt && cat jobs.txt
    expect: |
      3
      connections 3
  - name: "Three answers to a refusal"
    run: cd /home/learner/lab/md-choose && test -s priv.txt && cat priv.txt
    expect: |
      WARNING:  permission denied to vacuum "t2", skipping it
      vacuumdb exit 0
      ERROR:  permission denied for table t1
      reindexdb exit 1
      clusterdb exit 1
  - name: "Three refusals"
    run: cd /home/learner/lab/md-choose && test -s refuse.txt && cat refuse.txt
    expect: |
      ERROR:  cannot reindex system catalogs concurrently
      missing table exit 1
      clusterdb: error: cannot cluster all databases and a specific one at the same time
```
```task
id: md-engines
title: Size, a lock and two other engines
folder: /home/learner/lab/md-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/md-engines
  rm -f /home/learner/lab/md-engines/size.txt /home/learner/lab/md-engines/lock.txt /home/learner/lab/md-engines/mysql.txt /home/learner/lab/md-engines/sqlite.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6082 whose socket lives in the task folder, with autovacuum off and an empty log prefix, holding a database called shop with a schema called app, an empty table t3 and a table t4 of two thousand rows with a primary key.

  Then produce four files:

  1. `size.txt` -- the size of t4 in bytes four times, which are before anything, after deleting every row with an even key, after a plain vacuumdb run on it, and after a full one
  2. `lock.txt` -- with an exclusive lock held on t3 by another session, the warning a vacuumdb run with the skip-locked option prints and its status behind the label skip, then the server error a run with a lock timeout of two seconds gets and its status behind the label timeout
  3. `mysql.txt` -- the output of mysqlcheck against a table called mdt1 of two rows in the learner database on the course MySQL server, run four times with no option, with the analyze option, with the optimize option and with the repair option, and the status of the last of them behind the label repair
  4. `sqlite.txt` -- for a SQLite database of four thousand rows with an index, the page count, then the page count and free list count after deleting every row with an even key, then both again after a vacuum, then the rows of the statistics table after an analyze
hints:
  - 'Hold the lock from a session that ends by itself, by piping a statement and a sleep into psql in the background, and wait for the lock to appear in pg_locks before running the vacuum.'
  - 'The lock timeout is a server setting and these programs have no option for it, so hand it to the program through the environment variable that carries options to the server.'
  - 'The MySQL program takes the database and the table as two arguments and needs no option for a check, because a check is what it does by default.'
  - 'In SQLite the page count and the free list count are pragmas, and the statistics an analyze leaves behind are rows in an ordinary table called sqlite_stat1.'
solution: |
  cd /home/learner/lab/md-engines
  rm -f size.txt lock.txt mysql.txt sqlite.txt a.db p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6082" "unix_socket_directories = '/home/learner/lab/md-engines'" "listen_addresses = ''" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/md-engines
  export PGPORT=6082
  createdb shop
  psql -w -X -q -d shop -c "create schema app"
  psql -w -X -q -d shop -c "create table app.t3 (a int)"
  psql -w -X -q -d shop -c "create table app.t4 (a int primary key, b text)"
  psql -w -X -q -d shop -c "insert into app.t4 select i, md5(i::text) from generate_series(1, 2000) i"
  psql -w -X -d shop -tAc "select pg_relation_size('app.t4')" > size.txt
  psql -w -X -q -d shop -c "delete from app.t4 where a % 2 = 0"
  psql -w -X -d shop -tAc "select pg_relation_size('app.t4')" >> size.txt
  vacuumdb -t app.t4 shop
  psql -w -X -d shop -tAc "select pg_relation_size('app.t4')" >> size.txt
  vacuumdb -f -t app.t4 shop
  psql -w -X -d shop -tAc "select pg_relation_size('app.t4')" >> size.txt
  { echo "begin; lock table app.t3 in access exclusive mode;"; sleep 20; } < /dev/null | psql -w -X -q -d shop > /dev/null 2>&1 &
  timeout 30 sh -c 'until [ "$(psql -w -X -d shop -tAc "select count(*) from pg_locks where relation is not null and strpos(mode, chr(69)) > 0")" -ge 1 ]; do sleep 1; done'
  vacuumdb --skip-locked -t app.t3 shop 2>&1 | grep WARNING > lock.txt
  vacuumdb --skip-locked -t app.t3 shop > /dev/null 2>&1
  echo "skip exit $?" >> lock.txt
  PGOPTIONS="-c lock_timeout=2000" vacuumdb -t app.t3 shop 2>&1 | grep -o "ERROR.*" >> lock.txt
  PGOPTIONS="-c lock_timeout=2000" vacuumdb -t app.t3 shop > /dev/null 2>&1
  echo "timeout exit $?" >> lock.txt
  mysql learner -e "drop table if exists mdt1"
  mysql learner -e "create table mdt1 (a int primary key, b varchar(20))"
  mysql learner -e "insert into mdt1 values (1, 'x'), (2, 'y')"
  mysqlcheck learner mdt1 > mysql.txt
  mysqlcheck --analyze learner mdt1 >> mysql.txt
  mysqlcheck --optimize learner mdt1 >> mysql.txt
  mysqlcheck --repair learner mdt1 >> mysql.txt
  echo "repair exit $?" >> mysql.txt
  sqlite3 a.db "create table t (a int primary key, b text); insert into t select value, printf('%060d', value) from generate_series(1, 4000); create index t_b on t(b)"
  sqlite3 a.db "pragma page_count" > sqlite.txt
  sqlite3 a.db "delete from t where a % 2 = 0"
  sqlite3 a.db "pragma page_count; pragma freelist_count" >> sqlite.txt
  sqlite3 a.db "vacuum"
  sqlite3 a.db "pragma page_count; pragma freelist_count" >> sqlite.txt
  sqlite3 a.db "analyze"
  sqlite3 a.db "select tbl, idx, stat from sqlite_stat1 order by 1, 2" >> sqlite.txt
checks:
  - name: "Four sizes"
    run: cd /home/learner/lab/md-engines && test -s size.txt && cat size.txt
    expect: |
      139264
      139264
      139264
      73728
  - name: "Two answers to a lock"
    run: cd /home/learner/lab/md-engines && test -s lock.txt && cat lock.txt
    expect: |
      WARNING:  skipping vacuum of "t3" --- lock not available
      skip exit 0
      ERROR:  canceling statement due to lock timeout
      timeout exit 1
  - name: "Four runs in MySQL"
    run: cd /home/learner/lab/md-engines && test -s mysql.txt && cat mysql.txt
    expect: |
      learner.mdt1                                       OK
      learner.mdt1                                       OK
      learner.mdt1
      note     : Table does not support optimize, doing recreate + analyze instead
      status   : OK
      learner.mdt1
      note     : The storage engine for the table doesn't support repair
      repair exit 0
  - name: "Pages in SQLite"
    run: cd /home/learner/lab/md-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      155
      155
      2
      79
      0
      t|sqlite_autoindex_t_1|2000 1
      t|t_b|2000 1
```
