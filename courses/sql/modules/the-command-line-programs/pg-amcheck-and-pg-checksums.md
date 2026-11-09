---
id: pg-amcheck-and-pg-checksums
title: "pg_amcheck and pg_checksums"
summary: "The two programs that look for corruption, what each one can see, and the two kinds of damage that prove they are not alternatives."
minutes: 45
objectives:
  - "Install amcheck and check heap tables and btree indexes with pg_amcheck, by table, index, schema or whole database."
  - "Verify, enable and disable data checksums with pg_checksums, and say what enable actually writes."
  - "Read a checksum failure and a damaged tuple header, and say which program finds which."
  - "Run the same checks in MySQL with check table and innochecksum, and in SQLite with the integrity pragmas."
---

Every program in this module so far has been a convenience. The four
wrappers in the first lesson send one statement each, `pg_isready` reads
one byte of a handshake, the three maintenance wrappers are a loop, and
`pgbench` is a load generator. The two programs in this lesson are
different in kind. They are the only programs in the distribution whose
job is to answer the question nobody wants to ask, which is whether the
bytes on disk still mean what the server thinks they mean.

They answer it in two completely different ways, and that difference is
the whole lesson. `pg_amcheck` connects to a running server and asks it to
walk the structures, so it can see that an index does not contain a row
the table has, or that a tuple header claims a transaction number that
cannot exist. `pg_checksums` works on a cluster that is shut down, reads
every page of every file, and recomputes the sixteen bit checksum stored
in each page header, so it can see that a byte changed without caring what
the byte meant. Neither can do the other's job. By the end of the lesson
we will damage a table twice, once in a way that only one program can see
and once in a way that only the other can, which is the most useful thing
to know about either of them.

The lab is two clusters under the home directory. The one on port 5947 is
called `p` and stays running for the whole first half, with a database
`shop` holding a schema `app`, a table with three indexes and a toast
table, an empty table, and a second table carrying a hash, a gin and a
brin index so that we can see which index types the program will touch. A
second database `other` in the same cluster starts without the extension
`pg_amcheck` needs, which is where the lesson begins. The cluster on port
5948 is called `k`, holds a database `wk` with two small fixed width
tables, and spends the second half being stopped, checked, flipped and
started again. Beside them is a MySQL server of our own on port 3307 and a
SQLite file, for the two comparisons. Everything below assumes `PGHOST`
and `PGPORT` point at the first cluster, so the blocks that talk to the
second one pass `-p 5948` by hand.

## Two programs, and where they are

```console runnable
$ command -v pg_amcheck
/usr/local/bin/pg_amcheck
```

That is not where the other programs in this module live. `createdb`,
`pg_isready` and `pgbench` are in `/usr/bin`, because this distribution
wraps them in a script that picks a server version. These two are not in
that wrapper set, so the image links them straight into `/usr/local/bin`.
Following the link says which package they came from.

```console runnable
$ dpkg -S $(readlink -f $(command -v pg_amcheck))
postgresql-client-18: /usr/lib/postgresql/18/bin/pg_amcheck
```

Both ship in the client package, both are built from the same source tree
as the server, and both carry its version number.

```console runnable
$ pg_amcheck --version
pg_amcheck (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ pg_checksums --version
pg_checksums (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

A program whose version has to match something is worth a thought here.
`pg_amcheck` talks to a server over the wire, so an older one against a
newer server is merely limited. `pg_checksums` reads the data directory
directly and understands exactly one page layout, which is the one its own
major version uses, so running the wrong one against a data directory is
not a mistake the lesson is going to make. The whole option surface of the
first program fits on one screen.

```console runnable
$ pg_amcheck --help
pg_amcheck checks objects in a PostgreSQL database for corruption.

Usage:
  pg_amcheck [OPTION]... [DBNAME]

Target options:
  -a, --all                       check all databases
  -d, --database=PATTERN          check matching database(s)
  -D, --exclude-database=PATTERN  do NOT check matching database(s)
  -i, --index=PATTERN             check matching index(es)
  -I, --exclude-index=PATTERN     do NOT check matching index(es)
  -r, --relation=PATTERN          check matching relation(s)
  -R, --exclude-relation=PATTERN  do NOT check matching relation(s)
  -s, --schema=PATTERN            check matching schema(s)
  -S, --exclude-schema=PATTERN    do NOT check matching schema(s)
  -t, --table=PATTERN             check matching table(s)
  -T, --exclude-table=PATTERN     do NOT check matching table(s)
      --no-dependent-indexes      do NOT expand list of relations to include indexes
      --no-dependent-toast        do NOT expand list of relations to include TOAST tables
      --no-strict-names           do NOT require patterns to match objects

Table checking options:
      --exclude-toast-pointers    do NOT follow relation TOAST pointers
      --on-error-stop             stop checking at end of first corrupt page
      --skip=OPTION               do NOT check "all-frozen" or "all-visible" blocks
      --startblock=BLOCK          begin checking table(s) at the given block number
      --endblock=BLOCK            check table(s) only up to the given block number

B-tree index checking options:
      --checkunique               check unique constraint if index is unique
      --heapallindexed            check that all heap tuples are found within indexes
      --parent-check              check index parent/child relationships
      --rootdescend               search from root page to refind tuples

Connection options:
  -h, --host=HOSTNAME             database server host or socket directory
  -p, --port=PORT                 database server port
  -U, --username=USERNAME         user name to connect as
  -w, --no-password               never prompt for password
  -W, --password                  force password prompt
      --maintenance-db=DBNAME     alternate maintenance database

Other options:
  -e, --echo                      show the commands being sent to the server
  -j, --jobs=NUM                  use this many concurrent connections to the server
  -P, --progress                  show progress information
  -v, --verbose                   write a lot of output
  -V, --version                   output version information, then exit
      --install-missing           install missing extensions
  -?, --help                      show this help, then exit

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Read that list as four groups, because the lesson is organized the same
way. The target options choose relations, and there are five pairs of them
where the lower case letter includes and the upper case letter excludes.
The table checking options are arguments to the heap check. The btree
index checking options are the four extra things the index check can be
asked to do. Everything else is the usual connection and output set, plus
two that matter later, which are `-j` for concurrency and
`--install-missing`.

The second program is smaller, because it has three jobs and no patterns.

```console runnable
$ pg_checksums --help
pg_checksums enables, disables, or verifies data checksums in a PostgreSQL database cluster.

Usage:
  pg_checksums [OPTION]... [DATADIR]

Options:
 [-D, --pgdata=]DATADIR    data directory
  -c, --check              check data checksums (default)
  -d, --disable            disable data checksums
  -e, --enable             enable data checksums
  -f, --filenode=FILENODE  check only relation with specified filenode
  -N, --no-sync            do not wait for changes to be written safely to disk
  -P, --progress           show progress information
      --sync-method=METHOD set method for syncing files to disk
  -v, --verbose            output verbose messages
  -V, --version            output version information, then exit
  -?, --help               show this help, then exit

If no data directory (DATADIR) is specified, the environment variable PGDATA
is used.

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Note the default in that text. With no mode option at all it checks,
which means a careless invocation reads but does not write. Note also that
there is no option naming a database, a schema or a table. The unit of
work is the whole cluster, and the only narrowing available is `-f`, which
takes a filenode number rather than a name.

## The extension pg_amcheck needs

`pg_checksums` needs nothing installed, because it does the work itself.
`pg_amcheck` does almost none of the work itself. The checking happens
inside the server, in functions that come from a contrib extension called
`amcheck`, which the module on [[the-supplied-modules]] covers as a
module. The program is the thing that finds the relations and calls the
functions. The second database in the lab does not have it.

```console runnable
$ psql -w -X -d other -tAc "select count(*) from pg_extension where extname = 'amcheck'"
0
```

```console runnable
$ pg_amcheck -d other 2>&1; echo "exit $?"
pg_amcheck: warning: skipping database "other": amcheck is not installed
pg_amcheck: error: no relations to check
exit 1
```

Two lines and a status worth memorizing, because this is the first failure
everybody meets. The warning is per database, since the extension is a
per database object, and the error is the program noticing that after
skipping everything it has nothing left to do. The exit status is one,
which is the status for the program declining or failing to run a check,
not for finding corruption.

The fix is one option.

```console runnable
$ pg_amcheck --install-missing -d other 2>&1; echo "exit $?"
exit 0
```

Silence and a zero status. It created the extension and then checked
everything in the database, including the relations we never asked about.
Where it put the extension is worth reading.

```console runnable
$ psql -w -X -d other -tAc "select e.extname, e.extversion, n.nspname from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'amcheck'"
amcheck|1.5|pg_catalog
```

```console runnable
$ psql -w -X -d shop -tAc "select n.nspname from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'amcheck'"
public
```

The same extension, the same version, two different schemas. The one in
`shop` was created by hand in the lab setup, so it landed in `public`,
which is where `create extension` puts things by default. The one
`--install-missing` created is in `pg_catalog`, because the program asks
for it there deliberately. That is the right choice for a program that has
to work against a database whose search path it knows nothing about, and
it means the extension is invisible to anybody listing the objects in
`public`. Using the option twice is harmless.

```console runnable
$ pg_amcheck --install-missing -d other 2>&1 | grep -i notice
NOTICE:  extension "amcheck" already exists, skipping
```

The notice comes from the server, through the program's connection, which
is why it is printed with the server's prefix rather than the program's.
What the extension provides is four functions.

```console runnable
$ psql -w -X -d shop -tAc "select distinct p.proname from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'amcheck' order by 1"
bt_index_check
bt_index_parent_check
gin_index_check
verify_heapam
```

Three of those four are index checks and one is a table check. The program
calls two of them. `bt_index_check` is the cheap index check, which reads
the index and takes no stronger lock than a reader does.
`bt_index_parent_check` is the thorough one, which also verifies that
every downlink from a parent page to a child page is where it claims to
be. `verify_heapam` is the heap check, and its arguments are the whole of
the program's table checking option list.

```console runnable
$ psql -w -X -d shop -tAc "select pg_get_function_arguments(oid) from pg_proc where proname = 'verify_heapam'"
relation regclass, on_error_stop boolean DEFAULT false, check_toast boolean DEFAULT false, skip text DEFAULT 'none'::text, startblock bigint DEFAULT NULL::bigint, endblock bigint DEFAULT NULL::bigint, OUT blkno bigint, OUT offnum integer, OUT attnum integer, OUT msg text
```

Every option in the help text under table checking options is one of those
arguments. `on_error_stop`, `check_toast`, `skip`, `startblock` and
`endblock` are not things the program does, they are things it passes
through. The fourth function, `gin_index_check`, is the one the program
never calls. It exists, it works if you call it yourself, and no option of
`pg_amcheck` will reach it.

## A clean run

With the extension in place, a check of the whole database is one word.

```console runnable
$ pg_amcheck -d shop; echo "exit $?"
exit 0
```

Nothing printed, status zero. That is the output of a healthy cluster, and
it is the reason the program is pleasant in a cron entry. Everything it
prints, it prints because something is wrong, with one exception.

```console runnable
$ pg_amcheck -d shop -v 2>&1 | head -2
pg_amcheck: including database "shop"
pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
```

The verbose option is the exception. Two lines of preamble per database,
naming the database it is working on and the version and schema of the
extension it found there, which answers the question the last section
raised without a catalog query. After the preamble comes one line per
relation. On a whole database that is hundreds of lines, so the lesson
asks for one schema.

```console runnable
$ pg_amcheck -d shop -s app -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g'
pg_amcheck: including database "shop"
pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
pg_amcheck: checking heap table "shop.app.t1"
pg_amcheck: checking btree index "shop.app.t1_tag_id"
pg_amcheck: checking heap table "shop.app.ix"
pg_amcheck: checking btree index "shop.app.t1_tag"
pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
pg_amcheck: checking btree index "shop.app.t1_pkey"
pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
pg_amcheck: checking btree index "shop.app.ix_pkey"
pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
pg_amcheck: checking heap table "shop.app.t2"
pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
```

Eleven lines for five relations, which is the first thing to understand
about the target options. The schema holds two tables with indexes, an
empty table, and the two toast tables that belong to the tables with a
text column. The program expanded the schema into every heap table in it,
then expanded each heap table into its indexes and its toast table, then
expanded each toast table into its own index. The order is the order of
the query it sends, which is by size rather than by name, and nothing in
the program sorts it for display.

The progress option counts the same work.

```console runnable
$ pg_amcheck -d shop -s app -P 2>&1 | tr '\r' '\n' | tail -1
11/11 relations (100%), 45/45 pages (100%)
```

Eleven relations and forty five pages, which is the whole of this schema.
On a real database that line is the only way to know whether a check that
has been running for twenty minutes is nearly done, and it is printed with
a carriage return rather than a newline, so it overwrites itself in a
terminal and needs the carriage returns turned into newlines before it can
be read out of a pipe.

## Choosing what to check

Naming one table expands the same way.

```console runnable
$ pg_amcheck -d shop -t app.t1 -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g'
pg_amcheck: including database "shop"
pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
pg_amcheck: checking heap table "shop.app.t1"
pg_amcheck: checking btree index "shop.app.t1_tag_id"
pg_amcheck: checking btree index "shop.app.t1_tag"
pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
pg_amcheck: checking btree index "shop.app.t1_pkey"
pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
```

Six relations from one name. For a table with three indexes and a toasted
column that is the honest unit of work, because a table whose index is
corrupt is a corrupt table from the point of view of anybody reading it.
Both halves of the expansion can be turned off.

```console runnable
$ pg_amcheck -d shop -t app.t1 --no-dependent-indexes -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g'
pg_amcheck: including database "shop"
pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
pg_amcheck: checking heap table "shop.app.t1"
pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
```

```console runnable
$ pg_amcheck -d shop -t app.t1 --no-dependent-toast -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g'
pg_amcheck: including database "shop"
pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
pg_amcheck: checking heap table "shop.app.t1"
pg_amcheck: checking btree index "shop.app.t1_tag_id"
pg_amcheck: checking btree index "shop.app.t1_tag"
pg_amcheck: checking btree index "shop.app.t1_pkey"
```

The first leaves the heap tables, which is the table and its toast table.
The second leaves the table and its three real indexes and drops the toast
table and the toast index with it. Those two options are how a check gets
cheap. On a large table the indexes are most of the pages, and
`--no-dependent-indexes` is what turns a nightly check of everything into
a nightly check of the heap only.

An index can also be named directly.

```console runnable
$ pg_amcheck -d shop -i app.t1_pkey -v 2>&1 | tail -1
pg_amcheck: checking btree index "shop.app.t1_pkey"
```

That form checks the index and nothing else, not even the table it belongs
to, which is what `--heapallindexed` later changes. Patterns work in the
target options exactly as they do in the describing commands of `psql`,
covered in the module on [[psql-in-depth]].

```console runnable
$ pg_amcheck -d shop -t "app.t*" -v 2>&1 | grep -c "checking"
7
```

Seven relations from one pattern, which is the two tables whose names start
with `t` and everything that depends on them. The upper case half of each
pair excludes.

```console runnable
$ pg_amcheck -d shop -s app -T app.t1 -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g' | sort
pg_amcheck: checking btree index "shop.app.ix_pkey"
pg_amcheck: checking btree index "shop.app.t1_pkey"
pg_amcheck: checking btree index "shop.app.t1_tag"
pg_amcheck: checking btree index "shop.app.t1_tag_id"
pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
pg_amcheck: checking heap table "shop.app.ix"
pg_amcheck: checking heap table "shop.app.t2"
pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
pg_amcheck: including database "shop"
```

Sorted, because what matters here is which lines are gone rather than the
order. The schema has eleven relations and this run checked eight. The
table `t1` is not there and neither is its toast table or its toast index,
and all three of its indexes are. That is worth knowing before writing a
nightly script: `-T` excludes a table from the list of tables, and the
indexes of an excluded table arrive through their own list, so excluding a
table does not exclude its indexes.

## Only btree indexes

The second table in the schema carries four indexes of four different
kinds.

```console runnable
$ psql -w -X -d shop -tAc "select c.relname, a.amname from pg_class c join pg_am a on a.oid = c.relam where c.relnamespace = 'app'::regnamespace order by 1"
ix|heap
ix_brin|brin
ix_gin|gin
ix_hash|hash
ix_pkey|btree
t1|heap
t1_pkey|btree
t1_tag|btree
t1_tag_id|btree
t2|heap
```

The access methods are in the module on [[the-other-index-types]]. What
matters here is what the program does with them.

```console runnable
$ pg_amcheck -d shop -t app.ix -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g'
pg_amcheck: including database "shop"
pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
pg_amcheck: checking heap table "shop.app.ix"
pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
pg_amcheck: checking btree index "shop.app.ix_pkey"
pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
```

The heap table, its toast table, the toast index and the btree primary
key. The hash, gin and brin indexes were silently left out. There is no
warning, because from the program's point of view they are not index
targets at all. Naming one proves it.

```console runnable
$ pg_amcheck -d shop -i app.ix_gin 2>&1; echo "exit $?"
pg_amcheck: error: no btree indexes to check matching "app.ix_gin"
exit 1
```

The error says btree indexes, not indexes. The `amcheck` extension has no
hash or brin check to call, and the gin check it does have is one the
program does not use, so for three of the four index types in that list
the answer is that this program cannot check them and will not pretend to.
A nightly `pg_amcheck` over a database full of gin indexes is checking the
heap and the btrees and nothing else.

## The four btree options

The default index check verifies that the index is internally consistent,
which means every key is in order and every page is reachable. The four
extra options each add a different question, and each one costs something.

```console runnable
$ pg_amcheck -d shop -i app.t1_pkey --heapallindexed -v 2>&1 | tail -1
pg_amcheck: checking btree index "shop.app.t1_pkey"
```

That one asks the opposite direction of the usual check. Instead of asking
whether every index entry points at something sane, it asks whether every
visible row in the table is present in the index. It has to scan the table
as well as the index, and it builds a bloom filter to do it, so it is the
expensive one, and it is the only option that would catch an index missing
an entry that should be there.

```console runnable
$ pg_amcheck -d shop -i app.t1_pkey --parent-check --rootdescend 2>&1; echo "exit $?"
exit 0
```

Two options and no output. `--parent-check` upgrades the cheap check to
the thorough one, which verifies the parent and child relationships of
every page. It takes a stronger lock than the cheap check does, which
blocks writers to the table for the duration, so it belongs in a
maintenance window rather than in a cron entry. `--rootdescend` adds a
search from the root page for every tuple the leaf scan found, which is
the check for the one failure mode that a leaf level scan cannot see.

```console runnable
$ pg_amcheck -d shop -i app.t1_tag_id --checkunique 2>&1; echo "exit $?"
exit 0
```

That one is newer than the others and applies only to a unique index. It
verifies that the uniqueness the index promises is actually true, which is
a different question from whether the index is well formed. It is the
check for a unique index that was built while a collation changed
underneath it.

The heap check can be given a range of blocks.

```console runnable
$ pg_amcheck -d shop -t app.t1 --startblock 2 --endblock 3 2>&1; echo "exit $?"
exit 0
```

Two blocks of one table, silently. That is the option for a table too
large to check in one window, and for the case where a page number is
already known from an error in the log. The same options against an index
are accepted and do nothing.

```console runnable
$ pg_amcheck -d shop -i app.t1_pkey --startblock 1 2>&1; echo "exit $?"
exit 0
```

No complaint, no effect. Block ranges come from `verify_heapam`, and the
index check has no such argument, so a run that names only indexes ignores
them. The skip option is the other way of doing less.

```console runnable
$ pg_amcheck -d shop -t app.t1 --skip=all-frozen 2>&1; echo "exit $?"
exit 0
```

That tells the heap check to leave out every block the visibility map
marks, which on a mostly static table is nearly all of them. It takes two
values and only two.

```console runnable
$ pg_amcheck -d shop -t app.t1 --skip=nosuch 2>&1; echo "exit $?"
pg_amcheck: error: invalid argument for option --skip
exit 1
```

The last of the table options turns off the one part of the heap check
that follows a pointer out of the page.

```console runnable
$ pg_amcheck -d shop -t app.t1 --exclude-toast-pointers 2>&1; echo "exit $?"
exit 0
```

Toast pointers are the reason a heap check can be slow on a table with
large values, because following one means reading another relation. The
option is how a check of the heap stops being a check of the toast table
as well, and it is worth pairing with `--no-dependent-toast` in a script
that checks the toast tables separately.

Finally, the work can be spread over connections.

```console runnable
$ pg_amcheck -d shop -s app -j 4 -v 2>&1 | grep -c checking
11
```

Eleven relations again, the same eleven. Each connection takes the next
relation off the list, so the number is a parallelism knob and nothing
else, with the same two warnings as the maintenance wrappers in the
previous lesson. The connections count against the connection limit, and
a check that uses `--parent-check` takes a lock on every table it is
working on at once.

## Every database, and the queries behind it

The all databases option does what it does everywhere else.

```console runnable
$ pg_amcheck -a 2>&1; echo "exit $?"
pg_amcheck: warning: skipping database "postgres": amcheck is not installed
pg_amcheck: warning: skipping database "template1": amcheck is not installed
exit 0
```

Two warnings and a zero status. It found three databases it could connect
to, skipped the two without the extension, checked the one that has it,
and did not treat a database it could not check as a failure. Note which
two were skipped. `template1` is in the list because it allows
connections, and `template0` is not, because it does not. On a real
cluster this is the shape of the problem: the option that checks
everything also needs the extension everywhere, which is what
`--install-missing` is for.

```console runnable
$ pg_amcheck -a -d shop 2>&1; echo "exit $?"
pg_amcheck: warning: skipping database "postgres": amcheck is not installed
pg_amcheck: warning: skipping database "template1": amcheck is not installed
exit 0
```

The two options together are not refused. Asking for all databases and
naming one is a contradiction, and all three of the maintenance wrappers
in the previous lesson refuse exactly this combination with a message. This
program takes the union and carries on. There is no message anywhere to
tell you that the `-d` you typed did nothing.

The echo option prints the queries rather than the statements, because
this program sends queries.

```console runnable
$ pg_amcheck -d shop -t app.t2 -e 2>&1 | head -2
SELECT pg_catalog.set_config('search_path', '', false);
WITH include_raw (pattern_id, rgx) AS (
```

The first is the same search path reset the maintenance wrappers send, for
the same reason, which is that the program is about to name catalog
objects and will not have them shadowed. The second is the start of one
very long query that turns the include and exclude patterns into a
relation list. That query is the program. Everything in the target
options becomes a row in that pattern list, and the result set is the list
of relations the program will then check one at a time.

## What pg_amcheck refuses

```console runnable
$ pg_amcheck -d shop -t app.nosuch 2>&1; echo "exit $?"
pg_amcheck: error: no heap tables to check matching "app.nosuch"
exit 1
```

A pattern that matches nothing is an error, which is the opposite of the
listing commands in `psql` and the right choice for a program meant to run
unattended. A typo in a table name in a nightly script should not pass
silently.

```console runnable
$ pg_amcheck -d shop -t app.nosuch --no-strict-names 2>&1; echo "exit $?"
pg_amcheck: warning: no heap tables to check matching "app.nosuch"
pg_amcheck: error: no relations to check
exit 1
```

That option turns the error into a warning. It does not turn it into
success. With nothing left to check the program still fails, with the same
status, so `--no-strict-names` is for a run that names many objects of
which some may be gone, not for making a broken script exit zero.

```console runnable
$ pg_amcheck --nosuch 2>&1; echo "exit $?"
pg_amcheck: unrecognized option '--nosuch'
pg_amcheck: hint: Try "pg_amcheck --help" for more information.
exit 1
```

Caught before anything connects, with a hint naming the program. And with
no argument at all:

```console runnable
$ pg_amcheck 2>&1 | head -2
pg_amcheck: error: connection to server on socket "/home/learner/lab/am/.s.PGSQL.5947" failed: FATAL:  database "learner" does not exist
```

```console runnable
$ pg_amcheck > /dev/null 2>&1; echo "exit $?"
exit 1
```

There is no default database name here. With nothing on the command line
the libraries ask for a database named after the operating system user,
and on this cluster there is no such database, so a run with a forgotten
argument fails with a message about a database nobody mentioned. Three
failure statuses so far, all one. There is a second status, and it belongs
to the thing the program is for.

## The one privilege it needs

The lab has a role that is not a superuser and can read every table in the
schema.

```console runnable
$ pg_amcheck -U plain1 -d shop -t app.t1 2>&1 | grep ERROR | sort -u
    ERROR:  permission denied for function bt_index_check
    ERROR:  permission denied for function verify_heapam
```

```console runnable
$ pg_amcheck -U plain1 -d shop -t app.t1 2>&1 | grep -c ERROR
6
```

```console runnable
$ pg_amcheck -U plain1 -d shop -t app.t1 > /dev/null 2>&1; echo "exit $?"
exit 2
```

Six errors from six relations, of two kinds, and a status of two. This is
the status that means the check ran and found something, and it is why a
monitoring script cannot treat any nonzero status as corruption. The
errors themselves are the interesting part. They are not about tables.
`verify_heapam` and `bt_index_check` are ordinary functions, and an
ordinary function is executable by anybody the owner granted execute to.

```console runnable
$ psql -w -X -d shop -c "grant execute on all functions in schema public to plain1"
GRANT
```

```console runnable
$ pg_amcheck -U plain1 -d shop -t app.t1 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g'; echo "exit $?"
exit 0
```

Silence and zero, from a role with no ownership of anything and no
superuser attribute. That is the whole privilege story for `pg_amcheck`.
It needs connect on the database, it needs to be able to see the relations
in the catalog, and it needs execute on the two amcheck functions. The
module on [[roles-and-security]] covers why that is worth setting up: a
monitoring account that can verify every table in a database without being
able to read a single row of it is a reasonable thing to want, and it is
one grant away.

## pg_checksums, and a cluster that is up

The second cluster holds two tables of four hundred rows each, with a
fixed width column so that every tuple is the same size. Before touching
anything, we need to know where one of them lives.

```console runnable
$ psql -w -X -p 5948 -d wk -tAc "select pg_relation_filepath('c1') as path, pg_relation_size('c1') / 8192 as blocks" | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g'
base/<the database>/<the filenode>|7
```

That is the path of the table's main fork, relative to the data directory,
and the number of blocks in it. The last component of the path is the
filenode, which is the number `-f` takes, and the middle component is the
database. Both of them are object identifiers rather than names, which is
why the lesson masks them: they are assigned in order as objects are
created, so they are stable for a script that builds the same cluster the
same way and mean nothing anywhere else. The module on
[[physical-storage]] is where that layout belongs.

```console runnable
$ P1=$(psql -w -X -p 5948 -d wk -tAc "select pg_relation_filepath('c1')")
```

```console runnable
$ P2=$(psql -w -X -p 5948 -d wk -tAc "select pg_relation_filepath('c2')")
```

```console runnable
$ F1=$(basename $P1)
```

Three shell variables, because in a moment the server will be down and
`pg_relation_filepath` will not be available to ask. The control file
knows whether checksums are on.

```console runnable
$ pg_controldata k | grep -i checksum
Data page checksum version:           1
```

Version one, which is the only version there is, and on this cluster it
is on because `initdb` in this release turns data checksums on by default.
On a cluster created by an older release they are off unless somebody
asked, which is the single most common reason a production cluster cannot
answer the question this lesson is about. The module on
[[installing-and-starting]] is where that default lives.

```console runnable
$ pg_checksums --check -D k 2>&1; echo "exit $?"
pg_checksums: error: cluster must be shut down
exit 1
```

The first refusal, and the one that defines the program. It cannot read a
data directory while a server is writing to it, because a page it reads
halfway through a write is a page that fails its checksum for a reason
that is nobody's fault. There is no option to override that, and the
check for it is the postmaster lock file rather than anything clever, so
the program will also refuse while a crashed server's lock file is lying
around.

```console runnable
$ pg_ctl -D k -m fast stop | tail -1
server stopped
```

## Checking a whole cluster

```console runnable
$ pg_checksums --check -D k 2>&1 | grep -v scanned
Checksum operation completed
Bad checksums:  0
Data checksum version: 1
```

Three lines, with two filtered out. The ones that were filtered count the
files and the blocks it read, and they are left out here because they
count every file of every database in the cluster and change as soon as
anything does. The ones that are left are the answer. `Bad checksums` is
the number that matters, and `Data checksum version` is the program
repeating what the control file said, which is worth having in the same
output as the result.

```console runnable
$ pg_checksums --check -D k > /dev/null 2>&1; echo "exit $?"
exit 0
```

Zero for a clean cluster. The narrowing option takes the filenode from
earlier.

```console runnable
$ pg_checksums --check -D k -f $F1 -v 2>&1 | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g'
pg_checksums: checksums verified in file "k/base/<the database>/<the filenode>_fsm"
pg_checksums: checksums verified in file "k/base/<the database>/<the filenode>"
Checksum operation completed
Files scanned:   2
Blocks scanned:  10
Bad checksums:  0
Data checksum version: 1
```

Two files and ten blocks for a table of seven, because the filenode
covers the main fork and the free space map that goes with it, and the
free space map has pages of its own. The verbose option prints one line
per file rather than per block, which on a whole cluster is thousands of
lines and on one filenode is two. That is the form to reach for when the
log has already named a relation and the question is whether the rest of
the file is also damaged.

## Turning them off, and on again

```console runnable
$ pg_checksums --disable -D k 2>&1
pg_checksums: syncing data directory
pg_checksums: updating control file
Checksums disabled in cluster
```

Three lines for three steps. It writes nothing to any data file at all. It
syncs the directory, so that nothing is left half done if the machine
stops, and it sets the flag in the control file. That is the whole
operation, and it is instant on a cluster of any size.

```console runnable
$ pg_controldata k | grep -i checksum
Data page checksum version:           0
```

```console runnable
$ pg_checksums --check -D k 2>&1; echo "exit $?"
pg_checksums: error: data checksums are not enabled in cluster
exit 1
```

With the flag off, the check has nothing to compare against, so the
program refuses rather than reporting zero bad pages. That distinction
matters for a monitoring script. A check that cannot run and a check that
found nothing both print little and exit differently, and only one of them
is good news.

Enabling is the expensive direction, and this run shows why not always.

```console runnable
$ pg_checksums --enable -D k 2>&1 | grep -v scanned
Checksum operation completed
Files written:  0
Blocks written: 0
pg_checksums: syncing data directory
pg_checksums: updating control file
Checksums enabled in cluster
```

Zero blocks written, on a cluster that was checksummed a moment ago. That
is not a bug and it is the most useful measurement in this half of the
lesson. Disabling only flipped the flag, so every page still carries the
checksum it had. Enabling reads every page, computes the checksum, and
writes the page back only if the stored value differs. On a cluster that
was never checksummed, or that has been running with the flag off, that is
a rewrite of the entire data directory. Here it was a read of the entire
data directory and nothing else.

```console runnable
$ pg_checksums --check -D k 2>&1 | grep -E "Bad|version"
Bad checksums:  0
Data checksum version: 1
```

The check passes immediately afterwards, which closes the loop: a disable
and an enable back to back cost one full read and change nothing.

```console runnable
$ pg_checksums --disable -D k -N 2>&1
pg_checksums: updating control file
Checksums disabled in cluster
```

With `-N` the syncing step is gone, which is the difference between a
program that has made its change durable and one that has merely made it.
Using it means that a crash before the next checkpoint can leave the
cluster with the flag set and some pages not yet on disk, so it is for a
cluster you are about to rebuild anyway, or for a lab. Asking for a change
that has already happened is a refusal of its own.

```console runnable
$ pg_checksums --disable -D k -N 2>&1; echo "exit $?"
pg_checksums: error: data checksums are already disabled in cluster
exit 1
```

## What enable actually writes

To show the other side of that measurement, the cluster runs for a moment
with checksums off and writes to a table.

```console runnable
$ pg_ctl -D k -l k.log start | tail -1
server started
```

```console runnable
$ psql -w -X -p 5948 -d wk -c "update c3 set b = 'y'" -c "checkpoint"
UPDATE 400
CHECKPOINT
```

```console runnable
$ pg_ctl -D k -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_checksums --enable -D k 2>&1 | awk '/written/ {print $1, $2, ($3 > 0 ? "more than zero" : "zero")}'
Files written: more than zero
Blocks written: more than zero
```

The counts are replaced by a comparison, because the exact number depends
on which pages the server happened to write, and the number is not the
point. The point is that it is no longer zero. Those pages were written
while the flag was off, so they carry a zero where the checksum should be,
and enabling has to put a real one there. That is the rule for planning
the work: enabling checksums rewrites every page that is not already
correct, which on a cluster that has been running without them is every
page that holds data, at the speed of the disk and with no way to pause
it.

Two modes at once is the other combination worth testing.

```console runnable
$ pg_checksums --enable --disable -D k 2>&1 | tail -1
Checksums disabled in cluster
```

```console runnable
$ pg_controldata k | grep -i checksum
Data page checksum version:           0
```

Not refused, and the last one given wins. Both programs in this lesson are
relaxed about contradictory options in a way the maintenance wrappers in
the previous lesson are not, which is a reason to be careful with a
command line assembled by a script.

## What pg_checksums refuses

```console runnable
$ pg_checksums --nosuch -D k 2>&1; echo "exit $?"
pg_checksums: unrecognized option '--nosuch'
pg_checksums: hint: Try "pg_checksums --help" for more information.
exit 1
```

```console runnable
$ pg_checksums --check -D nosuch 2>&1; echo "exit $?"
pg_checksums: error: could not open file "nosuch/global/pg_control" for reading: No such file or directory
exit 1
```

Two statuses of one, both from a program that never got as far as reading
a page. The second message is worth recognizing, because it is what a
wrong `-D` looks like, and it names the control file rather than the
directory. Before the next section, the flag goes back on.

```console runnable
$ pg_checksums --enable -D k -N 2>&1 | tail -1
Checksums enabled in cluster
```

```console runnable
$ pg_controldata k | grep -i checksum
Data page checksum version:           1
```

## One flipped byte, with checksums on

Everything so far has been an option surface. The rest of the lesson is
two kinds of damage. The first is four bytes written into the middle of a
page of a real table, in the padding of a row that holds a fixed width
value.

```console runnable
$ od -An -t x1 -j 9000 -N 4 k/$P1
 20 20 20 20
```

```console runnable
$ printf '\377\377\377\377' | dd of=k/$P1 bs=1 seek=9000 conv=notrunc 2>/dev/null
```

```console runnable
$ od -An -t x1 -j 9000 -N 4 k/$P1
 ff ff ff ff
```

Four spaces became four ones. Nothing about that is a structural problem.
The tuple header is untouched, the row is still the length it says it is,
every pointer in the page still points where it did, and the only thing
that changed is the content of one column of one row. No amount of walking
the structures would find it. The page's checksum, on the other hand, is
computed over the whole page.

```console runnable
$ pg_checksums --check -D k 2>&1 | grep -v scanned | sed -E 's/checksum [0-9A-F]+ but (block contains|expected) [0-9A-F]+/checksum <one value> but \1 <the other>/' | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g'
pg_checksums: error: checksum verification failed in file "k/base/<the database>/<the filenode>", block 1: calculated checksum <one value> but block contains <the other>
Checksum operation completed
Bad checksums:  1
Data checksum version: 1
```

```console runnable
$ pg_checksums --check -D k > /dev/null 2>&1; echo "exit $?"
exit 1
```

One bad page out of a whole cluster, named by file and block number, with
the computed and the stored value printed so that a human can tell a
flipped bit from a page that was never written. The status is one. That is
the same status the program uses for refusing to run, which is the one
real inconvenience in its design: a script has to read the output, not
just the status, to tell a corrupt cluster from a typo in the path.

With the server started again, the same page is now the server's problem.

```console runnable
$ pg_ctl -D k -l k.log start | tail -1
server started
```

```console runnable
$ pg_amcheck -p 5948 -d wk -t c1 2>&1 | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g'
heap table "wk.public.c1":
    ERROR:  invalid page in block 1 of relation "base/<the database>/<the filenode>"
```

```console runnable
$ pg_amcheck -p 5948 -d wk -t c1 > /dev/null 2>&1; echo "exit $?"
exit 2
```

A status of two and an error rather than a finding. `pg_amcheck` never got
to check anything, because the page could not be read at all. Checksum
verification happens in the layer that reads a page into shared buffers,
below everything else, so the heap check got an error from the read and
reported it the same way it reports anything else the server said. Any
other reader gets the same thing.

```console runnable
$ psql -w -X -p 5948 -d wk -tAc "select count(*) from c1" 2>&1 | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g'
ERROR:  invalid page in block 1 of relation "base/<the database>/<the filenode>"
```

That is what corruption looks like to an application. Not a wrong answer,
an error, and an error that names a file and a block rather than a table,
because the layer that raised it does not know about tables. The module on
[[physical-storage]] has the rest of that path.

There is one escape hatch, and it is a superuser setting.

```console runnable
$ psql -w -X -q -tA -p 5948 -d wk -c "set ignore_checksum_failure = on" -c "select count(*) from c1" 2>&1 | sed -E 's/checksum [0-9A-F]+ but (block contains|expected) [0-9A-F]+/checksum <one value> but \1 <the other>/' | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g'
WARNING:  ignoring checksum failure in block 1 of relation "base/<the database>/<the filenode>"
400
```

A warning instead of an error, and the four hundred rows come back,
including the row whose bytes are wrong. That setting exists for exactly
one situation, which is a cluster with no good backup where getting most
of the data out is better than getting none of it. It is not a repair, it
turns off the only thing that noticed, and the right thing to do with it
is to set it for one session, copy the table somewhere else, and then
restore from the backup the module on [[backup-and-restore]] told you to
take.

## The same byte, with checksums off

Now the same four bytes, on a cluster whose checksums have been turned
off.

```console runnable
$ pg_ctl -D k -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_checksums --disable -D k -N 2>&1
pg_checksums: updating control file
Checksums disabled in cluster
```

```console runnable
$ pg_ctl -D k -l k.log start | tail -1
server started
```

```console runnable
$ pg_amcheck -p 5948 -d wk -t c1 2>&1; echo "exit $?"
exit 0
```

Silence and a zero status. The bytes are still wrong. Nothing has been
repaired. The only thing that changed is that the page no longer carries a
value to compare against, so the read succeeds and the structure check
finds nothing to complain about, because there was never anything
structurally wrong.

```console runnable
$ psql -w -X -p 5948 -d wk -tAc "select count(*) from c1"
400
```

```console runnable
$ psql -w -X -p 5948 -d wk -tAc "select count(distinct b) from c1"
2
```

All four hundred rows come back. The second number is the whole point of
this section. The table was loaded with one value in that column, so a
healthy table has exactly one distinct value in it, and this one has two.
Somewhere in those four hundred rows is a row whose data is not what was
written, every query that reads it will quietly return the wrong bytes,
and no program in the distribution will ever tell you which row it is. On
a cluster without data checksums, that is the situation, and it is why the
default changed.

## A damaged tuple header

The second kind of damage is the one `pg_amcheck` exists for. The table
has fixed width rows of a hundred and twenty eight bytes, and tuples are
laid out from the end of a page downwards, so the first tuple of the
second block starts a hundred and twenty eight bytes before the end of
that block, at byte sixteen thousand two hundred and fifty six of the
file. The first four bytes of a tuple are its `xmin`, the transaction that
inserted it.

```console runnable
$ pg_ctl -D k -m fast stop | tail -1
server stopped
```

```console runnable
$ od -An -t x1 -j 16256 -N 4 k/$P2
 f5 02 00 00
```

Little endian, so that is transaction seven hundred and fifty seven, which
is about right for a cluster this new. The module on
[[transaction-internals]] is where those numbers come from. We replace it
with the largest value a signed thirty two bit number can hold, which is
not a transaction that has ever existed or ever will.

```console runnable
$ printf '\377\377\377\177' | dd of=k/$P2 bs=1 seek=16256 conv=notrunc 2>/dev/null
```

```console runnable
$ pg_ctl -D k -l k.log start | tail -1
server started
```

```console runnable
$ pg_amcheck -p 5948 -d wk -t c2 2>&1 | sed -E 's/transaction ID [0-9]+:[0-9]+/transaction ID <the next transaction id>/'
heap table "wk.public.c2", block 1, offset 1:
    xmin 2147483647 equals or exceeds next valid transaction ID <the next transaction id>
```

```console runnable
$ pg_amcheck -p 5948 -d wk -t c2 > /dev/null 2>&1; echo "exit $?"
exit 2
```

Block one, offset one, and a sentence that says exactly what is wrong. The
tuple claims to have been inserted by a transaction that has not happened
yet. That is impossible rather than merely unlikely, and it is the kind of
statement a structure check can make and a checksum cannot. Note the two
numbers in the message. The first is what the tuple says, the second is
the cluster's next transaction identifier, and comparing them is the whole
test. The status is two, the same status as the unreadable page, because
both are findings.

Notice also that the checksums are off on this cluster, and they had to
be. A four byte write into a page of a checksummed cluster makes that page
unreadable, so the structure check would have got the same error as the
last section and would never have looked at the tuple header. The two
programs are complementary in a stricter sense than it first appears: with
checksums on, `pg_checksums` sees any changed byte and `pg_amcheck` sees
nothing but a read error, and with checksums off, `pg_checksums` cannot
run and `pg_amcheck` is the only thing left.

```console runnable
$ psql -w -X -p 5948 -d wk -tAc "select count(*) from c2" 2>&1
399
```

Three hundred and ninety nine. No error, no warning, and one row fewer
than the table has. The row is still there, it is still being read, and
every snapshot decides it cannot see it, because a transaction identifier
that far in the future is in nobody's past. This is the quietest failure
in the lesson and the one worth remembering: a damaged tuple header does
not produce an error, it produces a wrong answer.

## Putting it back

There is no repair option in either program, and that is deliberate. What
there is, for a table whose damage is confined to it, is the same thing
you would do with any other unwanted table.

```console runnable
$ psql -w -X -p 5948 -d wk -c "drop table c1" -c "drop table c2"
DROP TABLE
DROP TABLE
```

```console runnable
$ pg_ctl -D k -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_checksums --enable -D k -N 2>&1 | awk '/written/ {print $1, $2, ($3 > 0 ? "more than zero" : "zero")}'
Files written: more than zero
Blocks written: more than zero
```

```console runnable
$ pg_checksums --check -D k 2>&1 | grep -E "Bad|version"
Bad checksums:  0
Data checksum version: 1
```

Enabling again writes the pages that were written while the flag was off,
and the check passes. Note what that means for the cluster that still had
the flipped byte in it: an enable computes a checksum from whatever is on
disk and stores it, so a page that is wrong becomes a page that is wrong
and verifiable. Enabling checksums blesses the current contents. It is
worth doing before anything goes wrong, and it is worth checking the
cluster before doing it on one you have doubts about.

## The same job in MySQL

MySQL splits the work the same way Postgres does, and puts the two halves
in different places. The structure check is a statement rather than a
program, which the previous lesson already met through the wrapper that
sends it for every table in a database.

```console runnable
$ mysql -u root -S my/s.sock -NB -e "check table lab1.t1; check table lab1.t1 quick; check table lab1.t1 extended"
lab1.t1	check	status	OK
lab1.t1	check	status	OK
lab1.t1	check	status	OK
```

Three forms, one answer each, and all three say the same word. For the
default storage engine the quick and the extended forms are not three
different depths of check, they are three spellings that the engine maps
onto what it is able to do, which is to walk the index structures and the
rows and report one line per table. There is no equivalent of
`--heapallindexed` to ask for, no block range, and no way to check one
index instead of all of them. There is also nothing to install, because
the check is part of the engine rather than an extension.

The page level check is a different program, and the engine's answer to
the question `pg_checksums` asks is in two server variables.

```console runnable
$ mysql -u root -S my/s.sock -NB -e "select @@innodb_checksum_algorithm, @@innodb_page_size"
crc32	16384
```

Every page carries a checksum, computed with the named algorithm, and the
page size is sixteen kilobytes rather than eight. The program that reads
them is `innochecksum`, and like `pg_checksums` it works on files rather
than through the server, so the server comes down first.

```console runnable
$ mysqladmin -u root -S my/s.sock shutdown
```

```console runnable
$ innochecksum -c my/data/lab1/t1.ibd
Number of pages:10
```

Ten pages in a file holding nine hundred rows, counted without checking
anything. A plain run is the check.

```console runnable
$ innochecksum my/data/lab1/t1.ibd; echo "exit $?"
exit 0
```

Silence and zero, the same convention as both Postgres programs. Note the
unit. The argument is one file, which in this engine is one table, so
there is no whole cluster form and no filenode option, because the file
name is the table name. A script that wants to check everything loops over
the files itself.

The program can also summarize what is in the file rather than verify it.

```console runnable
$ innochecksum -S my/data/lab1/t1.ibd

File::my/data/lab1/t1.ibd
================PAGE TYPE SUMMARY==============
#PAGE_COUNT	PAGE_TYPE
===============================================
       5	Index page
       1	SDI Index page
       0	Undo log page
       1	Inode page
       0	Insert buffer free list page
       1	Freshly allocated page
       1	Insert buffer bitmap
       0	System page
       0	Transaction system page
       1	File Space Header
       0	Extent descriptor page
       0	BLOB page
       0	Compressed BLOB page
       0	Subsequent Compressed BLOB page
       0	SDI BLOB page
       0	Compressed SDI BLOB page
       0	Other type of page
===============================================
Additional information:
Undo page type: 0 insert, 0 update, 0 other
Undo page state: 0 active, 0 cached, 0 to_free, 0 to_purge, 0 prepared, 0 other
```

That is a different kind of output from anything in the Postgres pair.
Five pages of index, which for this engine means the rows as well, since
the rows live in the leaf pages of the primary key, plus one page of
serialized dictionary information, one inode page, one page that has been
allocated and not used, a bitmap page and the file space header. The
module on [[other-engines]] has the layout. It is a reminder of how much
more the file tells you when the page checksum is the only thing standing
between you and reading it directly.

Now the same four byte flip, into a page of this file.

```console runnable
$ printf '\377\377\377\377' | dd of=my/data/lab1/t1.ibd bs=1 seek=100000 conv=notrunc 2>/dev/null
```

```console runnable
$ innochecksum my/data/lab1/t1.ibd 2>&1; echo "exit $?"
Fail: page 6 invalid
Exceeded the maximum allowed checksum mismatch count::0
exit 1
```

Page six, named, and a second line that is the program's mismatch counter
giving up. The status is one. Compare that with the Postgres message: both
name the page, neither names the row, and only one of them prints the two
values it compared. The counter in the second line is an option.

```console runnable
$ innochecksum -a 5 my/data/lab1/t1.ibd 2>&1; echo "exit $?"
Fail: page 6 invalid
exit 0
```

With an allowance of five mismatches the same failure is still printed and
the status is zero, which is a trap worth knowing: this program can be
told to report corruption and succeed. A script that reads only the status
will call that file clean.

```console runnable
$ innochecksum -n my/data/lab1/t1.ibd 2>&1; echo "exit $?"
Error: --no-check must be associated with --write option.
exit 1
```

The last of the interesting options is a refusal, and it is the only sign
in this program of something the Postgres pair does not do at all. There
is a write mode, which recomputes and rewrites the checksums of a file,
and `-n` is how that mode is told not to verify first. On its own it means
nothing. That rewrite is `pg_checksums --enable` in a single file form,
with the same consequence: it blesses whatever is on disk.

## And in SQLite

There is no server, no cluster and no separate program. There is also no
page checksum, which is the first thing to know.

```console runnable
$ sqlite3 s.db "pragma page_size; pragma page_count"
4096
155
```

A page size and a page count and nothing about verification, because a
page in this file carries no checksum at all unless an extension is
compiled in to add one. What the library has instead is a structure check,
as a pragma, in two depths.

```console runnable
$ sqlite3 s.db "pragma integrity_check"
ok
```

```console runnable
$ sqlite3 s.db "pragma quick_check"
ok
```

Both say the word that means healthy, and the difference between them is
exactly the difference between `bt_index_check` and the thorough forms
above it. The full check walks the tables and then verifies that every
index entry matches a row and every row has an entry in every index. The
quick one skips the second half. On a healthy file they agree, which is
why the difference only shows up when something is wrong.

```console runnable
$ printf '\377\377\377\377\377\377\377\377' | dd of=s.db bs=1 seek=20000 conv=notrunc 2>/dev/null
```

Eight bytes into the middle of the file, as before.

```console runnable
$ sqlite3 s.db "pragma integrity_check"
row 67 missing from index t_b
```

```console runnable
$ sqlite3 s.db "pragma quick_check"
ok
```

One finding from the full check, naming a row number and an index, and
nothing at all from the quick one. That is the clearest demonstration in
the lesson of why a quick check is not a check. The bytes that were
overwritten were in an index page, the index no longer contains an entry
for one of the rows, and the only question that notices is the one the
quick form does not ask.

```console runnable
$ sqlite3 s.db "select count(*) from t"
4000
```

Four thousand rows, because the table is intact and the damage is in the
index. A query that scans the table gets the right answer and a query that
uses that index does not, which is the same silent wrong answer as the
damaged tuple header above, in a different place.

```console runnable
$ sqlite3 s.db "reindex t_b"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 s.db "pragma integrity_check"
ok
```

And this one can be repaired, which neither of the Postgres programs can
do, because the thing that is broken is derived data. Rebuilding the index
from the table makes the finding go away. That is the shape of the whole
lesson in one file: structure damage in something derived is repairable,
structure damage in the rows is not, and byte damage is only ever visible
if something wrote down what the bytes were supposed to add up to.

## What to remember

`pg_amcheck` connects to a running server and asks the `amcheck`
extension to walk the structures, so it needs the extension installed in
every database it is asked about, which is what the warning about skipping
a database means and what `--install-missing` fixes.

The program finds relations and calls two functions. Everything under
target options becomes a pattern in one long catalog query, and everything
under table checking options is an argument to `verify_heapam`.

It checks heap tables and btree indexes. Hash, gin and brin indexes are
left out silently, and naming one directly gives an error that says btree
rather than index.

Naming a table expands to its indexes and its toast table. The two
`--no-dependent` options turn each half of that expansion off, and
excluding a table with `-T` does not exclude its indexes.

Its statuses are worth separating. One means it could not run or found
nothing to check, including a pattern that matched nothing, and two means
it ran and found something.

The only privilege it needs is execute on the two amcheck functions, so a
monitoring role that owns nothing and reads nothing can still verify every
table in a database.

`pg_checksums` works on a cluster that is shut down and refuses outright
while a server is running, because a page read halfway through a write
fails its checksum for no reason.

Disabling checksums writes no data pages, only the control file, so a
disable followed by an enable costs one full read and nothing else.
Enabling writes back only the pages whose stored checksum is wrong, which
on a cluster that has been running without them is every page with data in
it.

Enabling also blesses whatever is on disk, so a page that is already wrong
becomes a page that is wrong and verifiable. Check before enabling on a
cluster you have doubts about.

A flipped byte in a page is invisible to a structure check and fatal to a
checksum check. With checksums on, every reader gets an error naming a
file and a block, and `ignore_checksum_failure` turns that error into a
warning for one session so that the rest of the table can be copied out.

A damaged tuple header is invisible to a checksum check once checksums are
off, and it does not produce an error. It produces a wrong answer, which
in this lesson was a count of three hundred and ninety nine rows in a
table holding four hundred.

Neither program repairs anything. In MySQL the two halves are the
statement that checks a table and the program `innochecksum`, which takes
one file and can be told to report a failure and still exit zero. In
SQLite there is no page checksum at all, only `integrity_check` and the
`quick_check` that skips the half of it that finds index damage.

```quiz
id: am-q1
question: A nightly pg_amcheck run against a database prints one warning about skipping that database and then an error saying there are no relations to check. What is wrong?
options:
  - text: The amcheck extension is not installed in that database
    correct: true
    explain: The checking functions come from a contrib extension, and the extension is a per database object, so a cluster where one database has it and another does not will skip the one that does not and then fail for having nothing left to do.
  - text: The role has no privileges on the tables in that database
    why: A privilege problem shows up as an error per relation from the server, with a status of two, rather than as a warning about the database as a whole.
  - text: The database contains no tables
    why: An empty database would still be included. The warning names the extension rather than the relation list, and a database with no matching tables gives a different message.
  - text: The server version does not match the program version
    why: Nothing in this program compares versions that way. It reads the extension version out of the database and tells you which one it found when asked to be verbose.
```

```quiz
id: am-q2
question: A database has a btree, a hash, a gin and a brin index on the same table. A pg_amcheck run that names the table checks how many of them?
options:
  - text: One, the btree index, and the other three are left out with no warning
    correct: true
    explain: The extension has no hash or brin check at all and the gin check it does have is one the program never calls, so only btree indexes are index targets and the others are silently not in the list.
  - text: All four, since the program asks the index access method for a check
    why: There is no such interface. The program calls two named functions, and both of them are btree and heap specific.
  - text: Two, the btree and the gin index, because the extension has a gin check
    why: The function exists and works if you call it in SQL, but no option of this program reaches it.
  - text: None, because a table with an unsupported index type is skipped entirely
    why: The heap table and the btree index are checked normally. The unsupported indexes are simply not in the relation list.
```

```quiz
id: am-q3
question: A pg_amcheck run names a schema and excludes one table in it with -T. Which relations of the excluded table are still checked?
options:
  - text: Its indexes, because indexes arrive through their own list
    correct: true
    explain: The exclusion removes the table from the list of heap tables, and its toast table with it, but the indexes of a schema are collected as index targets, so excluding a table is not the same as leaving it alone.
  - text: None of them, since excluding a table excludes everything that depends on it
    why: That is what the option looks like it does. The measured relation list says otherwise, and the three indexes of the excluded table are still in it.
  - text: Its toast table, but not its indexes
    why: It is the other way round. The toast table goes with the heap table it belongs to.
  - text: All of them, because -T only excludes the name from the output
    why: The heap table really is not checked. Only the indexes survive the exclusion.
```

```quiz
id: am-q4
question: A monitoring script treats any nonzero exit status from pg_amcheck as corruption. What will it get wrong?
options:
  - text: It will report corruption for a pattern that matched nothing, an unknown option or a database it could not connect to, all of which exit one
    correct: true
    explain: One is the status for the program failing or declining to run a check, and two is the status for a check that ran and found something, so the two cases have to be told apart rather than lumped together.
  - text: Nothing, since the program only exits nonzero when it finds corruption
    why: Three of the failures in this lesson exit one without checking anything, including a table name with a typo in it.
  - text: It will miss corruption, because findings are reported with a zero status
    why: Findings exit two. The problem is the other direction.
  - text: It will report corruption whenever the verbose option is used
    why: The output options do not change the status at all.
```

```quiz
id: am-q5
question: What is the least a role needs in order to run pg_amcheck successfully over a whole database?
options:
  - text: Connect on the database and execute on the amcheck functions the program calls
    correct: true
    explain: The checks are ordinary functions, so execute is the only unusual grant, and a role with no ownership, no superuser attribute and no select on anything can still verify every table in the database.
  - text: Superuser, because the functions read pages directly
    why: Reading pages directly is what they do, and it is still a plain function call that the owner can grant.
  - text: Ownership of every table being checked
    why: Ownership is what the reindex and cluster wrappers in the previous lesson need. This program needs execute on two functions.
  - text: Select on every table being checked
    why: Select is not consulted. The measured run that succeeds was made by a role whose only new grant was execute.
```

```quiz
id: am-q6
question: Why does pg_checksums refuse to run against a data directory whose server is up?
options:
  - text: Because a page read while the server is writing it would fail its checksum for no reason
    correct: true
    explain: The program reads files behind the server's back, so a page caught halfway through a write looks exactly like a corrupt page, and there is no option to override the refusal.
  - text: Because it would need a lock on every table
    why: It never connects to the server and knows nothing about tables or locks.
  - text: Because the server keeps the checksums in shared memory while it runs
    why: The checksum lives in the page header on disk. The refusal is about torn reads, not about where the value is kept.
  - text: Because only the server is allowed to open its own data files
    why: Nothing prevents it from opening them. The program chooses to refuse, by looking for the postmaster lock file.
```

```quiz
id: am-q7
question: A cluster has checksums enabled. Somebody disables them and immediately enables them again. What does the enable write?
options:
  - text: Nothing, because every page still carries the checksum it had and only pages whose stored value is wrong are written
    correct: true
    explain: Disabling touches only the control file, so the stored checksums survive it, and enabling reads every page and writes back only the ones that do not already match.
  - text: Every page in the cluster, since enabling always rewrites the whole data directory
    why: It reads the whole data directory. It writes only what it has to, which on this cluster was nothing at all.
  - text: Only the control file, since the pages are untouched either way
    why: The read really happens, and on a cluster that has been running with checksums off it writes a great many pages. The point is which pages, not whether it writes.
  - text: Every page of every table but not of the catalogs
    why: There is no such distinction. The unit is the file, and every file in the cluster is read.
```

```quiz
id: am-q8
question: Four bytes in the middle of a row are overwritten on a cluster whose data checksums are turned off. Which program finds it?
options:
  - text: Neither, and the only trace is that the table now holds a value nobody wrote
    correct: true
    explain: With no stored checksum there is nothing to compare the page against, and nothing structural is wrong, so the structure check is silent and every query happily returns the wrong bytes.
  - text: pg_amcheck, because verify_heapam reads every byte of every tuple
    why: It reads tuple headers and follows toast pointers. The content of a column is not something it can have an opinion about.
  - text: pg_checksums, because it recomputes the checksum from the page contents
    why: It would, if the cluster had a stored checksum to compare with. With checksums off it refuses to run at all.
  - text: Both, since the page changed and the row changed
    why: A changed page is only detectable against a value written down beforehand, and this cluster never wrote one.
```

```quiz
id: am-q9
question: The xmin of one tuple is overwritten with a number larger than the cluster's next transaction identifier. What does a plain count of the table return?
options:
  - text: One row fewer than the table holds, with no error and no warning
    correct: true
    explain: The row is read and then found invisible, because a transaction that has not happened yet is in nobody's past, so a damaged tuple header produces a wrong answer rather than a failure.
  - text: An error naming the file and the block
    why: That is what a checksum failure looks like. A tuple header that is merely impossible is read without complaint.
  - text: The full count, since the count does not look at tuple headers
    why: Visibility is decided from the tuple header on every read, which is exactly why the count comes back short.
  - text: A warning for the bad tuple and then the full count
    why: There is no warning anywhere. The only program that says anything about it is pg_amcheck, and it has to be run deliberately.
```

```task
id: am-targets
title: What pg_amcheck checks, and what it refuses
folder: /home/learner/lab/am-targets
timeout: 300
setup: |
  mkdir -p /home/learner/lab/am-targets
  rm -f /home/learner/lab/am-targets/install.txt /home/learner/lab/am-targets/targets.txt /home/learner/lab/am-targets/btree.txt /home/learner/lab/am-targets/refusals.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6086 whose socket lives in the task folder, with autovacuum off and an empty log prefix. Give it a database called shop holding a schema app, with a table of two thousand rows that has a primary key, a text column and an index on a third column, and a second table of five hundred rows with a primary key and a gin index on a jsonb column. Give it a second database called other with nothing in it.

  Then produce four files:

  1. `install.txt` -- the warning and the error a check of the database without the extension prints followed by its exit status, then the exit status of a run that installs the extension, then the schema the extension ended up in
  2. `targets.txt` -- three sorted verbose relation lists with every toast object identifier replaced by the words the oid, which are the whole schema, then the first table on its own, then the same table with its indexes left out
  3. `btree.txt` -- the name and the access method of every relation in the schema one per line, then the error and the exit status a run that names the gin index gives
  4. `refusals.txt` -- four refusals with the exit status of each behind the word exit, which are a table name that matches nothing, the same name with strict name checking turned off, an option the program does not know, and an invalid value for the skip option
hints:
  - 'The extension is a per database object, so the database that has it and the database that does not are both in the same cluster.'
  - 'Taking the output and the exit status of one command on one line gives you the status of the last program in the pipeline, so send the output to the file first and ask for the status on the next line.'
  - 'The relation lists are only stable once sorted, and the toast table names carry an object identifier that is different every time the cluster is built.'
  - 'Two of the four refusals print nothing on standard output, so redirect standard error into the file as well.'
solution: |
  cd /home/learner/lab/am-targets
  rm -f install.txt targets.txt btree.txt refusals.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6086" "unix_socket_directories = '/home/learner/lab/am-targets'" "listen_addresses = ''" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  PGHOST=/home/learner/lab/am-targets
  PGPORT=6086
  export PGHOST PGPORT
  createdb shop
  createdb other
  psql -w -X -q -d shop -c "create extension amcheck"
  psql -w -X -q -d shop -c "create schema app"
  psql -w -X -q -d shop -c "create table app.t1 (id int primary key, body text, tag text)"
  psql -w -X -q -d shop -c "insert into app.t1 select i, md5(i::text), 'tag' || (i % 7) from generate_series(1, 2000) i"
  psql -w -X -q -d shop -c "create index t1_tag on app.t1 (tag)"
  psql -w -X -q -d shop -c "create table app.g1 (a int primary key, c jsonb)"
  psql -w -X -q -d shop -c "insert into app.g1 select i, jsonb_build_object('k', i) from generate_series(1, 500) i"
  psql -w -X -q -d shop -c "create index g1_gin on app.g1 using gin (c)"
  psql -w -X -q -d shop -c "vacuum"
  pg_amcheck -d other > install.txt 2>&1
  echo "exit $?" >> install.txt
  pg_amcheck --install-missing -d other >> install.txt 2>&1
  echo "exit $?" >> install.txt
  psql -w -X -d other -tAc "select n.nspname from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'amcheck'" >> install.txt
  pg_amcheck -d shop -s app -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g' | sort > targets.txt
  pg_amcheck -d shop -t app.t1 -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g' | sort >> targets.txt
  pg_amcheck -d shop -t app.t1 --no-dependent-indexes -v 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the oid>/g' | sort >> targets.txt
  psql -w -X -d shop -tAc "select c.relname, a.amname from pg_class c join pg_am a on a.oid = c.relam where c.relnamespace = 'app'::regnamespace order by 1" > btree.txt
  pg_amcheck -d shop -i app.g1_gin >> btree.txt 2>&1
  echo "exit $?" >> btree.txt
  pg_amcheck -d shop -t app.nosuch > refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
  pg_amcheck -d shop -t app.nosuch --no-strict-names >> refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
  pg_amcheck --nosuch >> refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
  pg_amcheck -d shop -t app.t1 --skip=nosuch >> refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
checks:
  - name: "What the extension costs"
    run: cd /home/learner/lab/am-targets && test -s install.txt && cat install.txt
    expect: |
      pg_amcheck: warning: skipping database "other": amcheck is not installed
      pg_amcheck: error: no relations to check
      exit 1
      exit 0
      pg_catalog
  - name: "Three relation lists"
    run: cd /home/learner/lab/am-targets && test -s targets.txt && cat targets.txt
    expect: |
      pg_amcheck: checking btree index "shop.app.g1_pkey"
      pg_amcheck: checking btree index "shop.app.t1_pkey"
      pg_amcheck: checking btree index "shop.app.t1_tag"
      pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
      pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
      pg_amcheck: checking heap table "shop.app.g1"
      pg_amcheck: checking heap table "shop.app.t1"
      pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
      pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
      pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
      pg_amcheck: including database "shop"
      pg_amcheck: checking btree index "shop.app.t1_pkey"
      pg_amcheck: checking btree index "shop.app.t1_tag"
      pg_amcheck: checking btree index "shop.pg_toast.pg_toast_<the oid>_index"
      pg_amcheck: checking heap table "shop.app.t1"
      pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
      pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
      pg_amcheck: including database "shop"
      pg_amcheck: checking heap table "shop.app.t1"
      pg_amcheck: checking heap table "shop.pg_toast.pg_toast_<the oid>"
      pg_amcheck: in database "shop": using amcheck version "1.5" in schema "public"
      pg_amcheck: including database "shop"
  - name: "Only btree indexes"
    run: cd /home/learner/lab/am-targets && test -s btree.txt && cat btree.txt
    expect: |
      g1|heap
      g1_gin|gin
      g1_pkey|btree
      t1|heap
      t1_pkey|btree
      t1_tag|btree
      pg_amcheck: error: no btree indexes to check matching "app.g1_gin"
      exit 1
  - name: "Four refusals"
    run: cd /home/learner/lab/am-targets && test -s refusals.txt && cat refusals.txt
    expect: |
      pg_amcheck: error: no heap tables to check matching "app.nosuch"
      exit 1
      pg_amcheck: warning: no heap tables to check matching "app.nosuch"
      pg_amcheck: error: no relations to check
      exit 1
      pg_amcheck: unrecognized option '--nosuch'
      pg_amcheck: hint: Try "pg_amcheck --help" for more information.
      exit 1
      pg_amcheck: error: invalid argument for option --skip
      exit 1
```

```task
id: am-checksums
title: Checking, disabling and enabling data checksums
folder: /home/learner/lab/am-checksums
timeout: 300
setup: |
  mkdir -p /home/learner/lab/am-checksums
  rm -f /home/learner/lab/am-checksums/state.txt /home/learner/lab/am-checksums/check.txt /home/learner/lab/am-checksums/cycle.txt /home/learner/lab/am-checksums/written.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6087 whose socket lives in the task folder, with autovacuum off and an empty log prefix, holding a database called wk with one table of four hundred rows whose two columns are an integer and a fixed width character column of ninety six characters, checkpointed after the rows are loaded.

  Then produce four files:

  1. `state.txt` -- the control file line about checksums, then the error and the exit status a check gives while the server is still running
  2. `check.txt` -- the whole check of the stopped cluster with the two counting lines left out, then its exit status, then a verbose check of only that table's filenode with the database and filenode numbers replaced by the words the database and the filenode
  3. `cycle.txt` -- the output of a disable, then the control file line about checksums, then the error and the exit status a check gives now, then the output of an enable with the two counting lines left out
  4. `written.txt` -- after the cluster has been disabled again and run long enough to rewrite the table, one line per written count saying whether it is more than zero, then the bad checksum and version lines of a check
hints:
  - 'The program refuses to read a data directory whose server is up, so every reading after the first one needs the cluster stopped.'
  - 'The two lines that count files and blocks change with the size of the cluster, which is why the goal asks for them to be left out.'
  - 'Nothing may happen between the disable and the enable of the third file, because what makes that measurement worth taking is that no page was written in between.'
  - 'The exact counts in the fourth file are not the point, so turn each one into a comparison with awk before writing it down.'
solution: |
  cd /home/learner/lab/am-checksums
  rm -f state.txt check.txt cycle.txt written.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6087" "unix_socket_directories = '/home/learner/lab/am-checksums'" "listen_addresses = ''" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  PGHOST=/home/learner/lab/am-checksums
  PGPORT=6087
  export PGHOST PGPORT
  createdb wk
  psql -w -X -q -d wk -c "create table c1 (a int, b char(96))"
  psql -w -X -q -d wk -c "insert into c1 select i, 'x' from generate_series(1, 400) i"
  psql -w -X -q -d wk -c "checkpoint"
  P1=$(psql -w -X -d wk -tAc "select pg_relation_filepath('c1')")
  F1=$(basename $P1)
  pg_controldata p | grep -i checksum > state.txt
  pg_checksums --check -D p >> state.txt 2>&1
  echo "exit $?" >> state.txt
  pg_ctl -D p -m fast stop | tail -1
  pg_checksums --check -D p 2>&1 | grep -v scanned > check.txt
  pg_checksums --check -D p > /dev/null 2>&1
  echo "exit $?" >> check.txt
  pg_checksums --check -D p -f $F1 -v 2>&1 | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g' >> check.txt
  pg_checksums --disable -D p > cycle.txt 2>&1
  pg_controldata p | grep -i checksum >> cycle.txt
  pg_checksums --check -D p >> cycle.txt 2>&1
  echo "exit $?" >> cycle.txt
  pg_checksums --enable -D p 2>&1 | grep -v scanned >> cycle.txt
  pg_checksums --disable -D p -N > /dev/null 2>&1
  pg_ctl -D p -l p.log start
  psql -w -X -q -d wk -c "update c1 set b = 'y'" -c "checkpoint"
  pg_ctl -D p -m fast stop | tail -1
  pg_checksums --enable -D p 2>&1 | awk '/written/ {print $1, $2, ($3 > 0 ? "more than zero" : "zero")}' > written.txt
  pg_checksums --check -D p 2>&1 | grep -E "Bad|version" >> written.txt
checks:
  - name: "A cluster that is up"
    run: cd /home/learner/lab/am-checksums && test -s state.txt && cat state.txt
    expect: |
      Data page checksum version:           1
      pg_checksums: error: cluster must be shut down
      exit 1
  - name: "A clean check"
    run: cd /home/learner/lab/am-checksums && test -s check.txt && cat check.txt
    expect: |
      Checksum operation completed
      Bad checksums:  0
      Data checksum version: 1
      exit 0
      pg_checksums: checksums verified in file "p/base/<the database>/<the filenode>_fsm"
      pg_checksums: checksums verified in file "p/base/<the database>/<the filenode>"
      Checksum operation completed
      Files scanned:   2
      Blocks scanned:  10
      Bad checksums:  0
      Data checksum version: 1
  - name: "Off and on again"
    run: cd /home/learner/lab/am-checksums && test -s cycle.txt && cat cycle.txt
    expect: |
      pg_checksums: syncing data directory
      pg_checksums: updating control file
      Checksums disabled in cluster
      Data page checksum version:           0
      pg_checksums: error: data checksums are not enabled in cluster
      exit 1
      Checksum operation completed
      Files written:  0
      Blocks written: 0
      pg_checksums: syncing data directory
      pg_checksums: updating control file
      Checksums enabled in cluster
  - name: "What enable writes"
    run: cd /home/learner/lab/am-checksums && test -s written.txt && cat written.txt
    expect: |
      Files written: more than zero
      Blocks written: more than zero
      Bad checksums:  0
      Data checksum version: 1
```

```task
id: am-corrupt
title: Two kinds of damage, and which program sees which
folder: /home/learner/lab/am-corrupt
timeout: 300
setup: |
  mkdir -p /home/learner/lab/am-corrupt
  rm -f /home/learner/lab/am-corrupt/onpage.txt /home/learner/lab/am-corrupt/reads.txt /home/learner/lab/am-corrupt/off.txt /home/learner/lab/am-corrupt/header.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6088 whose socket lives in the task folder, with autovacuum off and an empty log prefix, holding a database called wk with the amcheck extension and two tables called c1 and c2 of four hundred rows each, whose two columns are an integer and a fixed width character column of ninety six characters, checkpointed after the rows are loaded.

  Then produce four files, every one of them with the database and filenode numbers of any path replaced by the words the database and the filenode:

  1. `onpage.txt` -- the four bytes at offset nine thousand of the first table's file as two hex digits each, before and after four bytes of all ones are written there, then the check of the stopped cluster with the counting lines left out and the two checksum values replaced by the words one value and the other, then its exit status
  2. `reads.txt` -- with the server started again, the two lines a check of that table prints and its exit status, then the error an ordinary count of its rows gives, then the warning and the count the same query gives in a session that has been told to ignore checksum failures
  3. `off.txt` -- with the cluster's checksums disabled, the output of the same check and its exit status, then the number of rows in the table and the number of distinct values of its character column
  4. `header.txt` -- the four bytes written over the first tuple header of the second block of the second table, then the finding a check of that table prints with the next transaction identifier replaced by the words the next transaction id, then its exit status, then the number of rows that table returns
hints:
  - 'A tuple of an integer and ninety six fixed width characters is a hundred and twenty eight bytes, and tuples are laid out from the end of a page downwards, so the first tuple of the second block starts a hundred and twenty eight bytes before the end of that block.'
  - 'Writing four bytes into the middle of a file without truncating the rest of it is one dd with a one byte block size, a seek and the no truncate conversion.'
  - 'A page that fails its checksum cannot be read at all, so the finding about the tuple header is only reachable once checksums are off.'
  - 'An od of four bytes starts its line with a space, which is one word of awk to remove, and the two checksum values and the next transaction identifier change every run.'
solution: |
  cd /home/learner/lab/am-corrupt
  rm -f onpage.txt reads.txt off.txt header.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6088" "unix_socket_directories = '/home/learner/lab/am-corrupt'" "listen_addresses = ''" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  PGHOST=/home/learner/lab/am-corrupt
  PGPORT=6088
  export PGHOST PGPORT
  createdb wk
  psql -w -X -q -d wk -c "create extension amcheck"
  psql -w -X -q -d wk -c "create table c1 (a int, b char(96))"
  psql -w -X -q -d wk -c "insert into c1 select i, 'x' from generate_series(1, 400) i"
  psql -w -X -q -d wk -c "create table c2 (a int, b char(96))"
  psql -w -X -q -d wk -c "insert into c2 select i, 'x' from generate_series(1, 400) i"
  psql -w -X -q -d wk -c "checkpoint"
  P1=$(psql -w -X -d wk -tAc "select pg_relation_filepath('c1')")
  P2=$(psql -w -X -d wk -tAc "select pg_relation_filepath('c2')")
  pg_ctl -D p -m fast stop | tail -1
  od -An -t x1 -j 9000 -N 4 p/$P1 | awk '{print $1, $2, $3, $4}' > onpage.txt
  printf '\377\377\377\377' | dd of=p/$P1 bs=1 seek=9000 conv=notrunc 2>/dev/null
  od -An -t x1 -j 9000 -N 4 p/$P1 | awk '{print $1, $2, $3, $4}' >> onpage.txt
  pg_checksums --check -D p 2>&1 | grep -v scanned | sed -E 's/checksum [0-9A-F]+ but (block contains|expected) [0-9A-F]+/checksum <one value> but \1 <the other>/' | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g' >> onpage.txt
  pg_checksums --check -D p > /dev/null 2>&1
  echo "exit $?" >> onpage.txt
  pg_ctl -D p -l p.log start
  pg_amcheck -d wk -t c1 2>&1 | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g' > reads.txt
  pg_amcheck -d wk -t c1 > /dev/null 2>&1
  echo "exit $?" >> reads.txt
  psql -w -X -d wk -tAc "select count(*) from c1" 2>&1 | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g' >> reads.txt
  psql -w -X -q -tA -d wk -c "set ignore_checksum_failure = on" -c "select count(*) from c1" 2>&1 | sed -E 's|base/[0-9]+/[0-9]+|base/<the database>/<the filenode>|g' >> reads.txt
  pg_ctl -D p -m fast stop | tail -1
  pg_checksums --disable -D p -N > /dev/null 2>&1
  pg_ctl -D p -l p.log start
  pg_amcheck -d wk -t c1 > off.txt 2>&1
  echo "exit $?" >> off.txt
  psql -w -X -d wk -tAc "select count(*) from c1" >> off.txt
  psql -w -X -d wk -tAc "select count(distinct b) from c1" >> off.txt
  pg_ctl -D p -m fast stop | tail -1
  printf '\377\377\377\177' | dd of=p/$P2 bs=1 seek=16256 conv=notrunc 2>/dev/null
  od -An -t x1 -j 16256 -N 4 p/$P2 | awk '{print $1, $2, $3, $4}' > header.txt
  pg_ctl -D p -l p.log start
  pg_amcheck -d wk -t c2 2>&1 | sed -E 's/transaction ID [0-9]+:[0-9]+/transaction ID <the next transaction id>/' >> header.txt
  pg_amcheck -d wk -t c2 > /dev/null 2>&1
  echo "exit $?" >> header.txt
  psql -w -X -d wk -tAc "select count(*) from c2" >> header.txt
checks:
  - name: "One page, two readings and a failure"
    run: cd /home/learner/lab/am-corrupt && test -s onpage.txt && cat onpage.txt
    expect: |
      20 20 20 20
      ff ff ff ff
      pg_checksums: error: checksum verification failed in file "p/base/<the database>/<the filenode>", block 1: calculated checksum <one value> but block contains <the other>
      Checksum operation completed
      Bad checksums:  1
      Data checksum version: 1
      exit 1
  - name: "What every reader gets"
    run: cd /home/learner/lab/am-corrupt && test -s reads.txt && cat reads.txt
    expect: |
      heap table "wk.public.c1":
          ERROR:  invalid page in block 1 of relation "base/<the database>/<the filenode>"
      exit 2
      ERROR:  invalid page in block 1 of relation "base/<the database>/<the filenode>"
      WARNING:  ignoring checksum failure in block 1 of relation "base/<the database>/<the filenode>"
      400
  - name: "The same byte with checksums off"
    run: cd /home/learner/lab/am-corrupt && test -s off.txt && cat off.txt
    expect: |
      exit 0
      400
      2
  - name: "A tuple header nobody can see"
    run: cd /home/learner/lab/am-corrupt && test -s header.txt && cat header.txt
    expect: |
      ff ff ff 7f
      heap table "wk.public.c2", block 1, offset 1:
          xmin 2147483647 equals or exceeds next valid transaction ID <the next transaction id>
      exit 2
      399
```
