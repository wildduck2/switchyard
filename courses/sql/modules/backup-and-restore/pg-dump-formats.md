---
id: pg-dump-formats
title: "pg_dump formats"
summary: "Dump one database four ways, and say what each format costs and what it allows on restore."
minutes: 50
objectives:
  - "Name the four output formats and say which program restores each one"
  - "Read a plain dump in order and explain why the indexes come last"
  - "List and reproduce a custom dump without a running server"
  - "Say which format can be dumped in parallel and which cannot be compressed"
  - "Predict what happens when a dump is restored over objects that already exist"
---

The [[durability-and-recovery]] module was about physical backup. Pages, segments, positions, a copy of a data directory and a log to replay through it. Every one of those things is tied to the version of the server that wrote it and the architecture it ran on.

A dump is the other kind. It is a description of what a database contains, written in terms of tables, rows and definitions rather than blocks and offsets. It is slower to take and much slower to restore, and it cannot give you the state of the database at a moment five minutes ago. In exchange it can be restored into a different major version on a different machine with a different page size and a different byte order, and you can read it.

This lesson is about the four shapes that description can take, because the choice of format decides four separate things: which program restores the dump, whether it can be compressed, whether it can be written or read by several processes at once, and whether you can restore only part of it.

## Four formats and one program

```console runnable
$ pg_dump --version
pg_dump (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The formats are a single letter each.

```console runnable
$ pg_dump --help | grep -A1 'format=c'
  -F, --format=c|d|t|p         output file format (custom, directory, tar,
                               plain text (default))
```

Plain is the default, and it is SQL text. The other three are archives, which means they carry a table of contents and the data separately, and they are restored by `pg_restore` rather than by `psql`.

Two more switches matter for the rest of the lesson.

```console runnable
$ pg_dump --help | grep -E 'jobs=NUM|compress=METHOD'
  -j, --jobs=NUM               use this many parallel jobs to dump
  -Z, --compress=METHOD[:DETAIL]
```

The parallel switch and the compression switch are not available in every format, and which ones refuse is most of what distinguishes them.

## A database to dump

Something with more than one table in it, so that order and dependencies have something to work on.

```console runnable
$ createdb shop
```

```console runnable
$ psql -w -q -d shop -c "create table customer (id int primary key, name text not null)" -c "create table orders (id int primary key, customer_id int not null references customer(id), total numeric(10,2) not null, placed date not null)"
```

A primary key on each table, a foreign key from the orders to the customers, an index that is not a constraint, a view that reads both tables, and a sequence that nothing uses.

```console runnable
$ psql -w -q -d shop -c "create index orders_placed on orders (placed)" -c "create view recent as select o.id, c.name from orders o join customer c on c.id = o.customer_id where o.placed > '2025-01-01'" -c "create sequence ticket start 100"
```

```console runnable
$ psql -w -q -d shop -c "insert into customer select g, 'name ' || g from generate_series(1, 200) g" -c "insert into orders select g, 1 + (g % 200), (g % 997) + 0.5, '2025-01-01'::date + (g % 300) from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -d shop -c "select count(*) as customers from customer" -c "select count(*) as orders from orders"
 customers 
-----------
       200
(1 row)

 orders 
--------
   2000
(1 row)
```

```console runnable
$ psql -w -d shop -tAq -c "select pg_size_pretty(pg_database_size('shop'))"
8054 kB
```

Eight megabytes, of which the two tables are a small part. The rest is the empty catalog every new database starts with, and none of it appears in a dump, which is the first thing worth knowing about dumps: they describe one database's contents, not its size on disk.

## Plain text

```console runnable
$ pg_dump -d shop > plain.sql; echo "exit $?"
exit 0
```

The output went to a file because without `-f` or a redirection it goes to standard output, which is how the dump ends up in a pipe later in this lesson.

```console runnable
$ wc -l plain.sql
2339 plain.sql
```

```console runnable
$ stat -c '%s bytes' plain.sql
56893 bytes
```

Two thousand three hundred lines and fifty seven kilobytes for two thousand two hundred rows. A plain dump is one line per row plus a header, and the header is worth reading in full once.

```console runnable
$ head -24 plain.sql | sed -E 's/^(.restrict) .*/\1 <nonce>/'
--
-- PostgreSQL database dump
--

\restrict <nonce>

-- Dumped from database version 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
-- Dumped by pg_dump version 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

SET default_tablespace = '';

SET default_table_access_method = heap;
```

The first thing in it is a restriction. This is new in version 18: the dump wraps itself in a token so that a dump restored with `psql` cannot be made to run something else by a table or column name that was chosen to look like a `psql` backslash command. The token is random in every dump, which is why it is masked here and why two dumps of the same database are not byte-identical in plain format.

Then two comment lines naming the version of the server the dump came from and the version of the program that wrote it. These are the lines `pg_restore` and a human both read first, because a dump from a newer server is not restorable into an older one.

Then twelve settings.

```console runnable
$ grep -c '^SET' plain.sql
12
```

Each of them is defensive. The three timeouts and the transaction timeout are set to zero so that a long restore is not killed by whatever the server's defaults are. The client encoding is pinned so the data is interpreted the way it was written. The search path is emptied and every object in the dump is named with its schema, so that a restore cannot be tricked into writing into a schema that happens to be first on somebody's path. Function bodies are not checked, because a function may refer to a table that has not been created yet. Messages below warning are suppressed. Row security is off, so that a policy cannot silently drop rows out of the restore.

The body is next, and its order is the whole point of the format.

```console runnable
$ grep -c '^COPY' plain.sql
2
```

```console runnable
$ grep -n -E '^(CREATE|ALTER TABLE ONLY|COPY|SELECT pg_catalog.setval)' plain.sql
30:CREATE TABLE public.customer (
42:CREATE TABLE public.orders (
56:CREATE VIEW public.recent AS
70:CREATE SEQUENCE public.ticket
84:COPY public.customer (id, name) FROM stdin;
292:COPY public.orders (id, customer_id, total, placed) FROM stdin;
2300:SELECT pg_catalog.setval('public.ticket', 100, false);
2307:ALTER TABLE ONLY public.customer
2315:ALTER TABLE ONLY public.orders
2323:CREATE INDEX orders_placed ON public.orders USING btree (placed);
2330:ALTER TABLE ONLY public.orders
```

Read that list from the top. The four definitions come first, in dependency order: the two tables, then the view that reads them, then the sequence. Then the data, as two `COPY` blocks. Then the sequence value. Then the primary keys, then the index, and last of all the foreign key.

That ordering is not cosmetic. Loading two thousand rows into a table with a primary key and a foreign key means two index maintenance operations and one lookup per row. Loading them into a bare table and building the index afterwards is a sort, which for anything larger than this is several times faster, and the foreign key is checked once as a single statement rather than two thousand times. It also means a restore cannot fail on a foreign key whose other table has not been loaded yet.

The data itself is the text format of `COPY`, not `INSERT` statements.

```console runnable
$ sed -n '84,88p' plain.sql
COPY public.customer (id, name) FROM stdin;
1	name 1
2	name 2
3	name 3
4	name 4
```

Tab separated, one row per line, no quoting of the ordinary cases. This is both the fastest thing to load and the easiest thing to read with other tools, and it is the reason a plain dump is roughly the size of the data it contains.

```console runnable
$ tail -12 plain.sql | sed -E 's/^(.unrestrict) .*/\1 <nonce>/'
--

ALTER TABLE ONLY public.orders
    ADD CONSTRAINT orders_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES public.customer(id);


--
-- PostgreSQL database dump complete
--

\unrestrict <nonce>
```

The end is the constraint that had to be last, the completion comment, and the closing half of the restriction token.

## Restoring a plain dump

A plain dump has no restore program of its own. It is SQL, so the thing that restores it is the thing that runs SQL.

```console runnable
$ createdb t_plain
```

```console runnable
$ psql -w -q -d t_plain -f plain.sql; echo "exit $?"
 set_config 
------------
 
(1 row)

 setval 
--------
    100
(1 row)

exit 0
```

The two rows of output are the dump doing its own work: the `set_config` call that emptied the search path, and the `setval` that put the sequence back where it was. The exit status is zero and `psql` is quiet because of `-q`, which suppresses the per-statement tags and not the result of a query.

```console runnable
$ psql -w -d t_plain -c "select count(*) as orders from orders" -c "select count(*) as names from recent"
 orders 
--------
   2000
(1 row)

 names 
-------
  1994
(1 row)
```

```console runnable
$ psql -w -d t_plain -tAq -c "select last_value, is_called from ticket"
100|f
```

The view came back as a view, which is what the fourteen hundred and ninety four means, and the sequence came back at one hundred with its called flag off, which is to say it will hand out one hundred as the next value exactly as the original would have. A dump carries that flag, not just the number.

## The custom format

The custom format is the one to use unless there is a reason not to. It is a single file, it is compressed, it carries a table of contents, and it can be restored in any order, in parallel, or in part.

```console runnable
$ pg_dump -d shop -F c -f custom.dump; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s bytes' custom.dump
16154 bytes
```

Sixteen kilobytes against fifty seven. The data is compressed; the definitions are not much of it either way.

```console runnable
$ file custom.dump
custom.dump: PostgreSQL custom database dump - v1.16-0
```

```console runnable
$ head -c 5 custom.dump | od -c | head -1
0000000   P   G   D   M   P
```

Five bytes of magic at the front, which is where `file` gets its name for the format from. The bytes after them hold the archive version and the time the dump was taken, and that timestamp is why two custom dumps of the same database are not byte-identical either.

The table of contents is the difference between this and a text file. It can be read without a server.

```console runnable
$ pg_restore -l custom.dump | head -13 | sed -E 's/(Archive created at).*/\1 <when>/'
;
; Archive created at <when>
;     dbname: shop
;     TOC Entries: 15
;     Compression: gzip
;     Dump Version: 1.16-0
;     Format: CUSTOM
;     Integer: 4 bytes
;     Offset: 8 bytes
;     Dumped from database version: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
;     Dumped by pg_dump version: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
;
;
```

Thirteen lines before any object: the time, the database the dump came from, how many entries it holds, the compression method, the archive version, the format, the width of an integer and of a file offset in this file, and the two version lines the plain dump also carried.

The integer and offset widths are there because the format is portable. A dump written on a machine with eight byte offsets says so, and a reader on another machine knows how to walk it.

Fifteen entries, of which eleven are selectable.

```console runnable
$ pg_restore -l custom.dump | grep -c '^[0-9]'
11
```

```console runnable
$ pg_restore -l custom.dump | sed -E 's/(Archive created at).*/\1 <when>/'
;
; Archive created at <when>
;     dbname: shop
;     TOC Entries: 15
;     Compression: gzip
;     Dump Version: 1.16-0
;     Format: CUSTOM
;     Integer: 4 bytes
;     Offset: 8 bytes
;     Dumped from database version: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
;     Dumped by pg_dump version: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
;
;
; Selected TOC Entries:
;
219; 1259 16385 TABLE public customer learner
220; 1259 16394 TABLE public orders learner
221; 1259 16409 VIEW public recent learner
222; 1259 16413 SEQUENCE public ticket learner
3486; 0 16385 TABLE DATA public customer learner
3487; 0 16394 TABLE DATA public orders learner
3495; 0 0 SEQUENCE SET public ticket learner
3333; 2606 16393 CONSTRAINT public customer customer_pkey learner
3335; 2606 16402 CONSTRAINT public orders orders_pkey learner
3336; 1259 16408 INDEX public orders_placed learner
3337; 2606 16403 FK CONSTRAINT public orders orders_customer_id_fkey learner
```

That listing is the format's whole argument. Each line is an entry: a dump id, then the catalog table id and the object id it came from, then what kind of thing it is, then its schema, name and owner. The four entries that are not listed are the ones that are not objects, such as the encoding and the standard conforming strings setting, which are applied unconditionally.

Everything the plain dump expressed as ordering is here expressed as data. The restore can therefore do the same work in a different order, or skip part of it, which is the next lesson.

```console runnable
$ createdb t_custom
```

```console runnable
$ pg_restore -d t_custom custom.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d t_custom -c "select count(*) as orders from orders" -c "select count(*) as names from recent"
 orders 
--------
   2000
(1 row)

 names 
-------
  1994
(1 row)
```

Same counts. The restore printed nothing at all, which is the normal case; `pg_restore` is quiet when it succeeds.

The archive can also be turned back into the text it would have run, with no server involved at all.

```console runnable
$ pg_restore -f from_custom.sql custom.dump
```

```console runnable
$ wc -l from_custom.sql plain.sql
  2339 from_custom.sql
  2339 plain.sql
  4678 total
```

Two thousand three hundred and thirty nine lines each. The same number is not a coincidence, so it is worth proving they are the same text. Comments and the restriction token are dropped from both, because those are the parts that differ in every dump.

```console runnable
$ grep -v -E '^(--|.restrict|.unrestrict)' plain.sql > a.txt
```

```console runnable
$ grep -v -E '^(--|.restrict|.unrestrict)' from_custom.sql > b.txt
```

```console runnable
$ diff a.txt b.txt; echo "exit $?"
exit 0
```

No output and a zero exit status from `diff`, which is to say the custom dump and the plain dump are the same SQL in a different container. This is the single most useful fact about the custom format for anybody who has to defend it: nothing is hidden in it. If you can run `pg_restore` you can read it, and if you cannot, the dump can be unpacked into something `psql` can run.

The restore can also use more than one process.

```console runnable
$ createdb t_j
```

```console runnable
$ pg_restore -d t_j -j 3 custom.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d t_j -tAq -c "select count(*) from orders"
2000
```

Three jobs, and the data for the two tables and the building of the index are spread across them. The restore respects the dependencies in the table of contents, which is what makes this safe: the entries that must come first are done first, and only the independent ones are handed out in parallel.

Dumping in parallel is a different matter.

```console runnable
$ pg_dump -d shop -F c -j 3 -f cj.dump 2>&1; echo "exit $?"
pg_dump: error: parallel backup only supported by the directory format
exit 1
```

A single file cannot be written by three processes at once without a seek protocol nobody wants to debug, so the custom format refuses. That refusal is the reason the next format exists.

## The directory format

```console runnable
$ pg_dump -d shop -F d -f dir; echo "exit $?"
exit 0
```

```console runnable
$ ls dir
3486.dat.gz
3487.dat.gz
toc.dat
```

```console runnable
$ stat -c '%s %n' dir/toc.dat dir/3486.dat.gz dir/3487.dat.gz
3875 dir/toc.dat
808 dir/3486.dat.gz
11409 dir/3487.dat.gz
```

A directory with one table of contents and one file per table, named by the dump id the listing showed and compressed individually.

```console runnable
$ pg_restore -l dir | grep 'TABLE DATA'
3486; 0 16385 TABLE DATA public customer learner
3487; 0 16394 TABLE DATA public orders learner
```

Entry three thousand four hundred and eighty six is the customers and three thousand four hundred and eighty seven is the orders, which are exactly the two names in the directory. Nothing about this format is hidden either: a single table's data can be read out of its own file with `zcat`.

Because the data lives in separate files, each one can be written by its own process.

```console runnable
$ pg_dump -d shop -F d -j 3 -f dirp; echo "exit $?"
exit 0
```

```console runnable
$ ls dirp
3486.dat.gz
3487.dat.gz
toc.dat
```

```console runnable
$ cmp dir/toc.dat dirp/toc.dat; echo "exit $?"
exit 0
```

```console runnable
$ cmp dir/3487.dat.gz dirp/3487.dat.gz; echo "exit $?"
exit 0
```

Both files compared byte for byte identical to the serial dump. The parallelism changes who writes which file and not what is in it, and a parallel dump takes a snapshot first so that the three processes all see the same instant. That snapshot is why a parallel dump needs a server that supports exporting one, and why it holds a transaction open for the whole dump.

The directory format is also the only one that can be dumped in parallel at all. That is the reason to choose it: a dump of a terabyte with sixteen jobs is a different kind of operation from a dump of a terabyte with one.

```console runnable
$ createdb t_dir
```

```console runnable
$ pg_restore -d t_dir -j 3 dir; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d t_dir -tAq -c "select count(*) from orders"
2000
```

## The tar format

```console runnable
$ pg_dump -d shop -F t -f tar.tar; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s bytes' tar.tar
65536 bytes
```

```console runnable
$ tar -tvf tar.tar | awk '{print $3, $6}'
3875 toc.dat
2389 3486.dat
51586 3487.dat
3715 restore.sql
```

The same three members as the directory, uncompressed, plus one more.

```console runnable
$ tar -xOf tar.tar restore.sql | head -8
--
-- NOTE:
--
-- File paths need to be edited. Search for $$PATH$$ and
-- replace it with the path to the directory containing
-- the extracted data files.
--
--
```

The extra member is a script for restoring the archive by hand after extracting it, with a placeholder where the path has to go. It exists for the case where `pg_restore` is not available, and it is the only part of any of these formats that expects a human to edit it.

```console runnable
$ createdb t_tar
```

```console runnable
$ pg_restore -d t_tar tar.tar; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d t_tar -tAq -c "select count(*) from orders"
2000
```

It restores like the others, and then the two refusals.

```console runnable
$ createdb j_tar
```

```console runnable
$ pg_restore -d j_tar -j 3 tar.tar 2>&1; echo "exit $?"
pg_restore: error: parallel restore is not supported with this archive file format
exit 1
```

```console runnable
$ pg_dump -d shop -F t -Z 9 -f tarz.tar 2>&1; echo "exit $?"
pg_dump: error: compression is not supported by tar archive format
exit 1
```

Parallel restore needs to seek to an entry's data directly, and a tar member can only be found by reading the members before it. Compression needs each member's size written in its header before the member is written, which a compressor cannot promise. Both refusals come from the container and not from the dump.

That leaves the tar format with no advantage over the other two except that `tar` can open it, and one disadvantage the others do not have, which is that a single member cannot be larger than eight gigabytes. It is in the lesson so that you can recognise it and choose one of the other two.

## Compression

The compression switch takes a method and an optional level.

```console runnable
$ pg_dump -d shop -F c -Z 0 -f z0.dump
```

```console runnable
$ pg_dump -d shop -F c -Z gzip:1 -f g1.dump
```

```console runnable
$ pg_dump -d shop -F c -Z zstd -f zs.dump
```

```console runnable
$ pg_dump -d shop -F c -Z lz4 -f l4.dump
```

```console runnable
$ stat -c '%s %n' z0.dump g1.dump custom.dump zs.dump l4.dump
68926 z0.dump
18733 g1.dump
16154 custom.dump
15714 zs.dump
29556 l4.dump
```

Sixty nine kilobytes with compression turned off, which is the real size of the archive, and the default is gzip at level six. Level one gives up two and a half kilobytes to save processor time; zstd beats gzip by a little here and by much more on larger dumps; lz4 is nearly twice the size and is chosen for speed rather than size.

The method is recorded in the archive, so a restore does not have to be told.

```console runnable
$ pg_restore -l zs.dump | grep Compression
;     Compression: zstd
```

Plain format can be compressed too, which produces a gzip file rather than an archive.

```console runnable
$ pg_dump -d shop -F p -Z 9 -f plain.sql.gz; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s' plain.sql.gz | awk '{printf "%d KB compressed\n", $1 / 1024}'
13 KB compressed
```

```console runnable
$ createdb t_gz
```

```console runnable
$ zcat plain.sql.gz | psql -w -q -d t_gz > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d t_gz -tAq -c "select count(*) from orders"
2000
```

Thirteen kilobytes, smaller than the custom dump, because gzip at level nine over the whole text beats gzip at level six over the data alone. The size of a compressed plain dump moves by a few bytes between runs because of the random token in the header, which is why it is reported here in kilobytes.

What it bought is nothing. The file cannot be listed, cannot be restored in part, cannot be restored in parallel, and has to be fed through a decompressor by hand. A compressed plain dump is a reasonable thing to hand to somebody who wants to read it. It is not a backup format.

## Restoring over what is already there

Neither format drops anything by default. A dump restored into a database that already holds those objects is a pile of failures, and the two programs disagree about what to do with them.

`psql` first, into the database that was restored at the top of the lesson.

```console runnable
$ psql -w -q -d t_plain -f plain.sql > again.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c 'ERROR' again.out
10
```

```console runnable
$ grep -m2 'ERROR' again.out
psql:plain.sql:33: ERROR:  relation "customer" already exists
psql:plain.sql:47: ERROR:  relation "orders" already exists
```

Ten errors and an exit status of zero. That combination is the one to remember. Every `CREATE` failed because the object exists, every `COPY` failed on a duplicate key, and `psql` exited successfully because `psql` exits on whether it could read the script, not on whether the script worked. A restore script in a cron job that checks the exit status will report a successful restore here.

The switch that changes it is a variable rather than an option.

```console runnable
$ psql -w -q -v ON_ERROR_STOP=1 -d t_plain -f plain.sql > stop.out 2>&1; echo "exit $?"
exit 3
```

```console runnable
$ grep 'ERROR' stop.out
psql:plain.sql:33: ERROR:  relation "customer" already exists
```

Exit status three, which is what `psql` uses for a script error, and it stopped at the first one. Any automated restore with `psql` needs that variable set, and a restore that is not automated needs it more, because fifty screens of errors ending in a prompt look exactly like a restore that worked.

`pg_restore` behaves the other way round.

```console runnable
$ pg_restore -d t_custom custom.dump > again2.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -c 'error' again2.out
11
```

```console runnable
$ tail -2 again2.out

pg_restore: warning: errors ignored on restore: 10
```

Eleven lines matching the word, which is ten errors plus the warning that counts them, and an exit status of one. `pg_restore` carried on through every entry and then told the truth about it at the end. The count is the useful part: a restore that reports errors ignored is a restore that did not do what it was asked.

Stopping at the first error is a switch here, not a variable.

```console runnable
$ pg_restore -e -d t_custom custom.dump > stop2.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat stop2.out
pg_restore: error: could not execute query: ERROR:  relation "customer" already exists
Command was: CREATE TABLE public.customer (
    id integer NOT NULL,
    name text NOT NULL
);
```

The error is quoted with the command that produced it, which is the other thing `pg_restore` does better than `psql`, and the exit status is one again. There is no status that distinguishes stopping early from carrying on, so the output is the only way to tell.

The strongest form wraps the whole restore in one transaction.

```console runnable
$ createdb t_st
```

```console runnable
$ pg_restore --single-transaction -d t_st custom.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d t_st -tAq -c "select count(*) from orders"
2000
```

With that switch the restore either happens completely or leaves the database exactly as it was, which is what you want for a restore into a database that holds something you cannot afford to half replace. It implies stopping at the first error, it cannot be combined with parallel jobs, and it holds one transaction open for the length of the restore, which on a large dump is long enough to matter to vacuum.

And the form that makes a repeat restore succeed is to remove the objects first.

```console runnable
$ pg_restore --clean --if-exists -d t_custom custom.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d t_custom -tAq -c "select count(*) from orders"
2000
```

Silent, zero, and the rows are the dump's rows rather than two copies of them. The clean switch issues a `DROP` before each `CREATE`, and the if-exists switch makes those drops tolerate the objects not being there, which is what makes this safe to run into an empty database as well. Without if-exists, the drops themselves fail noisily and are counted as errors.

Two mistakes are worth seeing because the programs catch them for you.

```console runnable
$ pg_restore -d t_dir plain.sql 2>&1; echo "exit $?"
pg_restore: error: input file appears to be a text format dump. Please use psql.
exit 1
```

```console runnable
$ psql -w -d postgres -f custom.dump 2>&1; echo "exit $?"
The input is a PostgreSQL custom-format dump.
Use the pg_restore command-line client to restore this dump to a database.

exit 1
```

Each program recognises the other's file and says which one to use. Neither of them tries.

## Writing to a pipe

A dump that goes to standard output can be piped straight into something else, and for the archive formats that costs something.

```console runnable
$ pg_dump -d shop -F c > stream.dump; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s %n' custom.dump stream.dump
16154 custom.dump
19937 stream.dump
```

Sixteen kilobytes written to a file, nineteen written to a pipe, for the same database and the same format.

```console runnable
$ strings custom.dump | grep -c customer
15
```

```console runnable
$ strings stream.dump | grep -c customer
30
```

The strings that name the customers table appear fifteen times in the file and thirty times in the pipe. A custom dump written to a file is written in two passes: the data goes down, then the program seeks back to the table of contents and fills in the offset of every entry. A pipe cannot be seeked, so the table of contents is written twice, once at the front without offsets and once at the end with them.

```console runnable
$ pg_restore -l stream.dump | grep -c '^[0-9]'
11
```

The listing is identical and the restore works, so the only cost is the size and the loss of the ability to restore a single entry efficiently, since without offsets a selective restore has to read the whole archive. If the dump is going to a file, give `pg_dump` the filename.

## Schema and data apart

Two switches split the dump in half along the line the table of contents already draws.

```console runnable
$ pg_dump -d shop -F c --schema-only -f s.dump
```

```console runnable
$ pg_dump -d shop -F c --data-only -f d.dump
```

```console runnable
$ stat -c '%s %n' s.dump d.dump
3330 s.dump
13699 d.dump
```

```console runnable
$ pg_restore -l s.dump | grep -c '^[0-9]'
8
```

```console runnable
$ pg_restore -l d.dump | grep '^[0-9]'
3486; 0 16385 TABLE DATA public customer learner
3487; 0 16394 TABLE DATA public orders learner
3495; 0 0 SEQUENCE SET public ticket learner
```

Eight entries of definition and three of content, and the three are exactly the `TABLE DATA` and `SEQUENCE SET` lines from the full listing. The pair is useful for the case where the schema is in version control and only the rows need backing up, and for loading a dump into a database whose schema has already been created by a migration tool.

What the data-only dump does not carry is the order problem. Restoring data into a table whose foreign keys already exist checks every row, and restoring it into one whose indexes already exist maintains every index. A data-only restore of a large table is therefore much slower than the same rows inside a full restore, and that is not a defect of the switch but the consequence of the ordering the full dump was careful about.

## The same job in MySQL

```console runnable
$ mysqldump --version
mysqldump  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
```

There is one format and it is text. No archive, no table of contents, no parallelism in the program itself, and no equivalent of `pg_restore`, because the thing that restores a MySQL dump is the client.

The same two tables, in the lab database on the course server.

```console runnable
$ mysql learner -e "create table df_customer (id int primary key, name varchar(40) not null)"
```

```console runnable
$ mysql learner -e "create table df_orders (id int primary key, customer_id int not null, total decimal(10,2) not null, placed date not null, key (placed), constraint df_fk foreign key (customer_id) references df_customer(id))"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 5000; insert into df_customer select g, concat('name ', g) from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 200) select g from s) x"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 5000; insert into df_orders select g, 1 + (g % 200), (g % 997) + 0.5, date_add('2025-01-01', interval (g % 300) day) from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) x"
```

```console runnable
$ mysql -t learner -e "select count(*) as customers from df_customer"
+-----------+
| customers |
+-----------+
|       200 |
+-----------+
```

```console runnable
$ mysqldump learner df_customer df_orders > my.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l my.sql
80 my.sql
```

```console runnable
$ stat -c '%s bytes' my.sql
65533 bytes
```

Eighty lines and sixty five kilobytes against the plain dump's two thousand three hundred lines and fifty seven kilobytes, for the same two thousand two hundred rows. The size is comparable and the line count is not, which is the one thing to know about a MySQL dump.

```console runnable
$ head -6 my.sql
-- MySQL dump 10.13  Distrib 8.4.11, for Linux (aarch64)
--
-- Host: localhost    Database: learner
-- ------------------------------------------------------
-- Server version	8.4.11-0ubuntu0.26.04.1
```

The header names the dump format version, the server, the host and the database.

```console runnable
$ grep -n -E '^(DROP|CREATE TABLE|LOCK|INSERT|UNLOCK)' my.sql | cut -c 1-64
22:DROP TABLE IF EXISTS `df_customer`;
25:CREATE TABLE `df_customer` (
36:LOCK TABLES `df_customer` WRITE;
38:INSERT INTO `df_customer` VALUES (1,'name 1'),(2,'name 2'),(3
40:UNLOCK TABLES;
46:DROP TABLE IF EXISTS `df_orders`;
49:CREATE TABLE `df_orders` (
65:LOCK TABLES `df_orders` WRITE;
67:INSERT INTO `df_orders` VALUES (1,2,1.50,'2025-01-02'),(2,3,2
69:UNLOCK TABLES;
```

Read the shape of it. Each table gets a `DROP TABLE IF EXISTS`, which is the behaviour Postgres only gives you when you ask for it, then the `CREATE TABLE`, then a `LOCK TABLES` and a single `INSERT` and an `UNLOCK TABLES`.

One `INSERT` per table.

```console runnable
$ awk '/^INSERT/ {print "line " NR " is " length($0) " characters"}' my.sql
line 38 is 3217 characters
line 67 is 59612 characters
```

Three thousand characters for the customers and sixty thousand for the orders. That is the extended insert format: all the rows of a table in one statement, which loads much faster than one statement per row and is the reason the dump is only eighty lines. It is also why a MySQL dump is awkward to read, awkward to edit, and impossible to split with line-based tools.

The switch that turns it off exists for exactly those reasons.

```console runnable
$ mysqldump --skip-extended-insert learner df_customer > my7.sql
```

```console runnable
$ wc -l my7.sql
250 my7.sql
```

```console runnable
$ grep -c '^INSERT' my7.sql
200
```

Two hundred statements for two hundred rows, which is a file a person can read and a version control system can diff, and a load that is several times slower.

Two more switches worth knowing.

```console runnable
$ mysqldump --compact learner df_customer | wc -l
9
```

```console runnable
$ mysqldump --no-data learner df_customer | sed -n '/CREATE TABLE/,/ENGINE/p'
CREATE TABLE `df_customer` (
  `id` int NOT NULL,
  `name` varchar(40) NOT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
```

The compact form drops the comments, the settings and the locking, leaving nine lines. The no-data form is the schema-only dump.

There is a format that writes data separately, and on this server it refuses.

```console runnable
$ mkdir -p tabout
```

```console runnable
$ mysqldump --tab=/home/learner/lab/df/tabout learner df_customer 2>&1; echo "exit $?"
mysqldump: Got error: 1290: The MySQL server is running with the --secure-file-priv option so it cannot execute this statement when executing 'SELECT INTO OUTFILE'
exit 2
```

```console runnable
$ mysql -NB -e "select @@secure_file_priv"
/var/lib/mysql-files/
```

The tab form writes one definition file and one tab separated data file per table, through the server's own `SELECT INTO OUTFILE`, which means the files are written by the server and not by the client, into a directory the server is configured to allow. On this installation that directory is set and is not where the dump was asked to go, so the attempt is an error with exit status two. It is a reasonable thing to want and it is not a backup you can take from the outside.

The equivalent of taking a consistent dump is a switch here too.

```console runnable
$ mysqldump --help | grep -E 'single-transaction|lock-tables ' | head -4
                      --single-transaction is specified too (in which case a
                      --single-transaction below). In all cases any action on
                      automatically turns --lock-tables off.
                      whole dump. Automatically turns --single-transaction and
```

For InnoDB the single transaction form takes the dump inside one repeatable read transaction, which is the same mechanism Postgres uses by default. Locking the tables is the alternative for engines without transactions, and the two switches turn each other off.

Reloading is the client reading the file.

```console runnable
$ mysql -e "create database df_copy"
```

```console runnable
$ mysql df_copy < my.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql -NB df_copy -e "select count(*) from df_customer; select count(*) from df_orders"
200
2000
```

Zero and the right counts. There is no error counting here, no ignored-errors warning and no switch to stop at the first error, because the client is doing what it does with any script. The nearest equivalent is to pass the client its own flag for stopping on error, which is the same decision `psql` makes with its variable.

```console runnable
$ mysqldump learner df_orders | gzip > my.sql.gz
```

```console runnable
$ stat -c '%s %n' my.sql my.sql.gz
65533 my.sql
13006 my.sql.gz
```

Compression is not a `mysqldump` feature at all. It is a pipe.

## And in SQLite

```console runnable
$ sqlite3 s.db "create table customer (id integer primary key, name text not null)" "create table orders (id integer primary key, customer_id int not null references customer(id), total real not null, placed text not null)" "create index orders_placed on orders (placed)"
```

```console runnable
$ printf '%s\n' "import sqlite3" "c = sqlite3.connect('s.db')" "c.executemany('insert into customer values (?, ?)', [(g, 'name %d' % g) for g in range(1, 201)])" "c.executemany('insert into orders values (?, ?, ?, ?)', [(g, 1 + g % 200, (g % 997) + 0.5, '2025-01-01') for g in range(1, 2001)])" "c.commit()" "c.close()" > fill.py
```

```console runnable
$ python3 fill.py
```

```console runnable
$ stat -c '%s bytes' s.db
118784 bytes
```

```console runnable
$ sqlite3 s.db "pragma page_count" "pragma freelist_count"
29
0
```

A hundred and sixteen kilobytes in twenty nine pages with nothing on the free list.

SQLite has three ways to get the contents out, and the first is the one that corresponds to a dump.

```console runnable
$ sqlite3 s.db ".dump" > s.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l s.sql
2206 s.sql
```

```console runnable
$ stat -c '%s %n' s.db s.sql
118784 s.db
118671 s.sql
```

Two thousand two hundred lines of SQL, almost exactly the size of the database file, because SQLite's storage is compact and its text is not.

```console runnable
$ head -4 s.sql
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE customer (id integer primary key, name text not null);
INSERT INTO customer VALUES(1,'name 1');
```

```console runnable
$ tail -3 s.sql
INSERT INTO orders VALUES(2000,1,6.5,'2025-01-01');
CREATE INDEX orders_placed on orders (placed);
COMMIT;
```

It opens with foreign keys turned off and a transaction, which is the same defensive move the Postgres dump makes with its settings, and it closes with the index and a commit. The index comes after the rows here too, and for the same reason.

The second way is a copy of the file taken through the engine.

```console runnable
$ sqlite3 s.db ".backup copy.db"
```

The third rebuilds the database into a new file as it copies.

```console runnable
$ sqlite3 s.db "vacuum into 'vac.db'"
```

```console runnable
$ stat -c '%s %n' s.db copy.db vac.db
118784 s.db
118784 copy.db
114688 vac.db
```

The same size for the copy, four kilobytes smaller for the rebuild, which is the free space and the page fragmentation being left behind. Both of these are physical: they are the database, not a description of it, and they are the equivalent of a base backup rather than of a dump.

There is also the format people actually want for one table.

```console runnable
$ sqlite3 -csv s.db "select * from customer limit 2"
1,"name 1"
2,"name 2"
```

And the reload is the client again.

```console runnable
$ sqlite3 r.db < s.sql; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 r.db "select count(*) from orders" "pragma integrity_check"
2000
ok
```

Two thousand rows and a clean integrity check, which is the one thing to do to any restored database before trusting it.

## What to remember

A dump is a description of a database's contents. It restores into a different version and a different machine, which a copy of a data directory does not, and it cannot give you a moment in the past, which a copy of a data directory plus a log can.

There are four formats. Plain is SQL text restored by `psql`. Custom is a compressed single file restored by `pg_restore`. Directory is a table of contents plus one compressed file per table. Tar is the directory contents in a tar file, with no compression and no parallel restore.

Use custom unless you need parallel dumping, and then use directory. Tar has no advantage over either. Compressed plain is for reading, not for restoring.

A plain dump defines, then loads, then indexes and constrains. That order is why a restore is fast and why it cannot fail on a dependency.

A custom dump's table of contents can be read with no server, and the archive can be turned back into exactly the SQL the plain dump would have contained. Nothing is hidden in it.

Only the directory format can be dumped in parallel. Tar cannot be compressed and cannot be restored in parallel. An archive written to a pipe is larger, because the table of contents has to be written twice.

Restoring over existing objects fails object by object. With `psql` the exit status is still zero unless `ON_ERROR_STOP` is set. With `pg_restore` the exit status is one and the warning counts the errors. For a restore that must not half happen, use the single transaction form; for a restore that must replace what is there, use clean with if-exists.

MySQL has one text format with one enormous `INSERT` per table, no table of contents, and no restore program other than the client. Its consistent dump is a switch, its compression is a pipe, and its separate-data format is written by the server into a directory the server allows.

SQLite's dump is a text file, and its other two copying commands produce databases rather than descriptions. The rebuild-into-a-new-file form is smaller because it leaves the free space behind.

```quiz
id: df-q1
question: A dump of a two terabyte database has to finish inside a four hour window, and one process is not fast enough. Which format?
options:
  - text: Directory, because it is the only format pg_dump can write with several jobs at once
    correct: true
  - text: Custom, because the compressed single file is the fastest to write
    why: Custom refuses the jobs switch with an error saying parallel backup is only supported by the directory format.
  - text: Tar, because tar members can be written independently
    why: Tar members have to be written in order, and the format refuses parallel restore for the same reason.
  - text: Plain through a pipe into several compressors
    why: There is nothing in the plain format to split on, and pg_dump still writes it with one process.
explain: And the restore of a directory dump can use jobs as well, which is the other half of the window.
```

```quiz
id: df-q2
question: Why does a plain dump create the indexes and foreign keys after loading the rows rather than with the table?
options:
  - text: Because building an index once over a loaded table is much cheaper than maintaining it row by row, and a constraint checked once cannot fail on a table that has not been loaded yet
    correct: true
  - text: Because the SQL standard requires constraints to be added separately
    why: It does not. The ordering is pg_dump's choice and it is made for the cost.
  - text: Because an index cannot be created in the same transaction as its table
    why: It can. Both happen in one restore and, with the single transaction switch, in one transaction.
  - text: Because the data is loaded with COPY, which ignores indexes
    why: COPY maintains every index on the table. That is exactly the cost the ordering avoids.
explain: Which is also why a data-only restore into an already indexed table is slower than the same rows inside a full restore.
```

```quiz
id: df-q3
question: A nightly script runs psql against a plain dump and checks the exit status. The dump is restored into a database that already holds the tables. What does the script report?
options:
  - text: Success, because psql exits zero after a script whose statements all failed
    correct: true
  - text: Failure with status 1, because the statements failed
    why: psql's status reflects whether it could read and run the script, not whether the statements succeeded.
  - text: Failure with status 3, which is the script error status
    why: That is the status with ON_ERROR_STOP set. Without it, psql carries on and exits zero.
  - text: Success, because the restore actually worked
    why: Every CREATE failed on an existing object and every COPY failed on a duplicate key. Nothing was restored.
explain: Which is why ON_ERROR_STOP belongs in every automated psql restore.
```

```quiz
id: df-q4
question: pg_restore finishes and prints a warning that errors were ignored on restore. What is its exit status?
options:
  - text: One, and the number in the warning is how many entries failed
    correct: true
  - text: Zero, since the warning says the errors were ignored
    why: Ignored means it carried on, not that it succeeded. The status is one.
  - text: Three, matching psql's script error status
    why: Three is a psql status. pg_restore uses one.
  - text: One, and the restore stopped at the first error
    why: Carrying on is the default. Stopping at the first error needs the exit-on-error switch.
explain: So a restore is checked by its status and by that count, and the two together are the only honest report.
```

```quiz
id: df-q5
question: Which of these does the tar format refuse?
options:
  - text: Compression, because a member's size has to be in its header before the member is written
    correct: true
  - text: A restore into a database of a different name
    why: No format cares about the name of the target database. That is the restore's choice.
  - text: Being listed without a server
    why: Tar carries the same table of contents as the others and lists fine.
  - text: Holding more than one table
    why: It holds one member per table plus the table of contents and a hand-restore script.
explain: And it refuses parallel restore too, because a member can only be found by reading the members before it.
```

```quiz
id: df-q6
question: The same custom dump is written once to a file and once to standard output. The piped one is three kilobytes larger. Why?
options:
  - text: Because a pipe cannot be seeked, so the table of contents is written twice, once without offsets and once with them
    correct: true
  - text: Because compression is turned off when the output is a pipe
    why: The method is the same in both, and the listing of the piped dump reports it.
  - text: Because the pipe adds a block of padding at the end
    why: There is no padding. The extra bytes are a second copy of the entry list.
  - text: Because the data is written twice
    why: Only the table of contents is. Three kilobytes is far too little for a second copy of the data.
explain: Which also means a selective restore from a piped archive has to read all of it, since there are no offsets to seek to.
```

```quiz
id: df-q7
question: Somebody objects that a custom dump is a binary file nobody can audit. What answers them?
options:
  - text: pg_restore with an output file turns the archive into exactly the SQL the plain dump would have held, with no server involved
    correct: true
  - text: Nothing, which is the price of the format
    why: The archive is a container around the same statements, and the program that unpacks it ships with the server.
  - text: The strings command, which shows the statements
    why: It shows the uncompressed parts. The full text comes from pg_restore with an output file.
  - text: A restore into a scratch database followed by a dump in plain format
    why: That works and needs a server. The archive can be converted without one.
explain: Comments and the random restriction token differ, and the statements are identical.
```

```quiz
id: df-q8
question: A restore into a production database must either happen completely or leave the database untouched. Which switch?
options:
  - text: The single transaction form, which also implies stopping at the first error and cannot be combined with jobs
    correct: true
  - text: Clean with if-exists, which replaces what is there
    why: That drops each object before creating it, so a failure halfway leaves some objects dropped and some restored.
  - text: The exit-on-error form, which stops at the first failure
    why: Stopping early still leaves behind everything restored before the failure.
  - text: A parallel restore, since the jobs are rolled back together
    why: Each job has its own transaction, and the switch is refused alongside the single transaction form.
explain: The cost is one transaction held open for the length of the restore.
```

```quiz
id: df-q9
question: What is in a mysqldump file for a two thousand row table?
options:
  - text: One INSERT statement sixty thousand characters long, between a LOCK TABLES and an UNLOCK TABLES
    correct: true
  - text: Two thousand INSERT statements, one per row
    why: That is what the skip-extended-insert switch produces, and it loads several times more slowly.
  - text: A COPY block with one tab separated line per row
    why: COPY is the Postgres text format. MySQL writes SQL statements.
  - text: A compressed data section after a table of contents
    why: There is no table of contents and no compression. A MySQL dump is one text file, and compression is a pipe.
explain: Which is why a MySQL dump is only eighty lines for two tables, and why line-based tools are useless on it.
```

```task
id: df-three
title: "One database, three formats"
goal: |
  In this folder, build a cluster on port 5807 with autovacuum off, create a database called shop in it with one table of 300 rows, and dump that database in custom format into a file called custom.dump and in directory format into a directory called dir. Then write four files.

  1. `magic.txt` -- the five bytes at the front of the custom dump, as text, on a line of their own.
  2. `entries.txt` -- how many entries pg_restore lists for the custom dump, the number only.
  3. `files.txt` -- the number of files in the directory dump on the first line, and the name of the one that is not table data on the second.
  4. `refused.txt` -- the one line pg_dump prints when it is asked for a dump in custom format with three jobs.
folder: /home/learner/lab/df-lab/three
setup: |
  mkdir -p /home/learner/lab/df-lab/three
  rm -f /home/learner/lab/df-lab/three/magic.txt /home/learner/lab/df-lab/three/entries.txt /home/learner/lab/df-lab/three/files.txt /home/learner/lab/df-lab/three/refused.txt
  if [ -f /home/learner/lab/df-lab/three/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/df-lab/three/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'head -c takes a fixed number of bytes off the front of a file.'
  - 'A table of contents line for an object starts with a dump id, so grep -c for a leading digit counts them.'
  - 'A directory dump holds one table of contents and one compressed file per table.'
  - 'The jobs switch is -j, and the refusal goes to standard error.'
checks:
  - name: the five bytes
    run: cd /home/learner/lab/df-lab/three && test -s magic.txt && cat magic.txt
    expect: |
      PGDMP
  - name: how many entries
    run: cd /home/learner/lab/df-lab/three && test -s entries.txt && cat entries.txt
    expect: |
      3
  - name: what the directory holds
    run: cd /home/learner/lab/df-lab/three && test -s files.txt && cat files.txt
    expect: |
      2
      toc.dat
  - name: and the dump it would not do
    run: cd /home/learner/lab/df-lab/three && test -s refused.txt && cat refused.txt
    expect: |
      pg_dump: error: parallel backup only supported by the directory format
solution: |
  cd /home/learner/lab/df-lab/three
  rm -f magic.txt entries.txt files.txt refused.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log custom.dump dir
  T=/home/learner/lab/df-lab/three
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5807 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5807 PGDATABASE=postgres
  createdb shop
  psql -w -q -d shop -c "create table t (id int primary key, v text not null)" -c "insert into t select g, 'row ' || g from generate_series(1, 300) g"
  pg_dump -d shop -F c -f custom.dump
  pg_dump -d shop -F d -f dir
  head -c 5 custom.dump > magic.txt
  echo >> magic.txt
  pg_restore -l custom.dump | grep -c '^[0-9]' > entries.txt
  ls dir | wc -l > files.txt
  ls dir | grep -v 'dat.gz' >> files.txt
  pg_dump -d shop -F c -j 3 -f cj.dump 2> refused.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: df-again
title: "Restoring over what is there"
goal: |
  In this folder, build a cluster on port 5808 with autovacuum off, create a database called shop in it with one table of 500 rows, and dump it in both custom and plain format. Restore the custom dump into a new database called copy, then do the same restores again over that database and write four files.

  1. `first.txt` -- the row count in copy after the first restore, the number only.
  2. `again.txt` -- the exit status of a second pg_restore into copy on the first line, and the last line of what it printed on the second.
  3. `stop.txt` -- the exit status psql reports when it runs the plain dump into copy with ON_ERROR_STOP set, the number only.
  4. `clean.txt` -- the exit status of a restore with the clean and if-exists switches on the first line, and the row count after it on the second.
folder: /home/learner/lab/df-lab/again
setup: |
  mkdir -p /home/learner/lab/df-lab/again
  rm -f /home/learner/lab/df-lab/again/first.txt /home/learner/lab/df-lab/again/again.txt /home/learner/lab/df-lab/again/stop.txt /home/learner/lab/df-lab/again/clean.txt
  if [ -f /home/learner/lab/df-lab/again/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/df-lab/again/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The exit status of the command just run is in the question mark variable, and it has to be read before anything else runs.'
  - 'pg_restore writes its errors and its warning to standard error, so redirect both streams into a file.'
  - 'ON_ERROR_STOP is set with the -v switch of psql, not with a server setting.'
  - 'The clean switch wants if-exists beside it, or the drops themselves become errors.'
checks:
  - name: what the first restore left
    run: cd /home/learner/lab/df-lab/again && test -s first.txt && cat first.txt
    expect: |
      500
  - name: the second restore
    run: cd /home/learner/lab/df-lab/again && test -s again.txt && cat again.txt
    expect: |
      1
      pg_restore: warning: errors ignored on restore: 3
  - name: what psql does when told to stop
    run: cd /home/learner/lab/df-lab/again && test -s stop.txt && cat stop.txt
    expect: |
      3
  - name: and the restore that replaces
    run: cd /home/learner/lab/df-lab/again && test -s clean.txt && cat clean.txt
    expect: |
      0
      500
solution: |
  cd /home/learner/lab/df-lab/again
  rm -f first.txt again.txt stop.txt clean.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log custom.dump plain.sql again.out
  T=/home/learner/lab/df-lab/again
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5808 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5808 PGDATABASE=postgres
  createdb shop
  psql -w -q -d shop -c "create table t (id int primary key, v text not null)" -c "insert into t select g, 'row ' || g from generate_series(1, 500) g"
  pg_dump -d shop -F c -f custom.dump
  pg_dump -d shop -f plain.sql
  createdb copy
  pg_restore -d copy custom.dump
  psql -w -d copy -tAq -c "select count(*) from t" > first.txt
  pg_restore -d copy custom.dump > again.out 2>&1; echo "$?" > again.txt
  tail -1 again.out >> again.txt
  psql -w -q -v ON_ERROR_STOP=1 -d copy -f plain.sql > stop.out 2>&1; echo "$?" > stop.txt
  pg_restore --clean --if-exists -d copy custom.dump; echo "$?" > clean.txt
  psql -w -d copy -tAq -c "select count(*) from t" >> clean.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: df-refused
title: "Four refusals"
goal: |
  In this folder, build a cluster on port 5809 with autovacuum off, create a database called shop in it with one small table, and dump it in tar, custom and plain format. Then ask for four things the programs will not do, and write what each one said.

  1. `tarz.txt` -- the line pg_dump prints when a tar dump is asked for compression level 9.
  2. `jobs.txt` -- the line pg_restore prints when asked to restore the tar archive with three jobs.
  3. `pgr.txt` -- the line pg_restore prints when it is handed the plain dump.
  4. `psql.txt` -- the first line psql prints when it is handed the custom dump.
folder: /home/learner/lab/df-lab/refused
setup: |
  mkdir -p /home/learner/lab/df-lab/refused
  rm -f /home/learner/lab/df-lab/refused/tarz.txt /home/learner/lab/df-lab/refused/jobs.txt /home/learner/lab/df-lab/refused/pgr.txt /home/learner/lab/df-lab/refused/psql.txt
  if [ -f /home/learner/lab/df-lab/refused/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/df-lab/refused/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'Each of the four messages goes to standard error, so redirect both streams or just the second one.'
  - 'A refusal that needs a target database still needs one to exist, even though nothing is restored into it.'
  - 'head -1 is enough when the program prints more than one line.'
  - 'The compression switch is -Z and takes a level or a method name.'
checks:
  - name: compression in a tar
    run: cd /home/learner/lab/df-lab/refused && test -s tarz.txt && cat tarz.txt
    expect: |
      pg_dump: error: compression is not supported by tar archive format
  - name: jobs from a tar
    run: cd /home/learner/lab/df-lab/refused && test -s jobs.txt && cat jobs.txt
    expect: |
      pg_restore: error: parallel restore is not supported with this archive file format
  - name: the wrong program for a text dump
    run: cd /home/learner/lab/df-lab/refused && test -s pgr.txt && cat pgr.txt
    expect: |
      pg_restore: error: input file appears to be a text format dump. Please use psql.
  - name: and the wrong program for an archive
    run: cd /home/learner/lab/df-lab/refused && test -s psql.txt && cat psql.txt
    expect: |
      The input is a PostgreSQL custom-format dump.
solution: |
  cd /home/learner/lab/df-lab/refused
  rm -f tarz.txt jobs.txt pgr.txt psql.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log tar.tar custom.dump plain.sql
  T=/home/learner/lab/df-lab/refused
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5809 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5809 PGDATABASE=postgres
  createdb shop
  psql -w -q -d shop -c "create table t (id int primary key, v text not null)" -c "insert into t select g, 'row ' || g from generate_series(1, 50) g"
  pg_dump -d shop -F t -f tar.tar
  pg_dump -d shop -F c -f custom.dump
  pg_dump -d shop -f plain.sql
  createdb target
  pg_dump -d shop -F t -Z 9 -f tarz.tar 2> tarz.txt
  pg_restore -d target -j 3 tar.tar 2> jobs.txt
  pg_restore -d target plain.sql 2> pgr.txt
  psql -w -d target -f custom.dump 2>&1 | head -1 > psql.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
