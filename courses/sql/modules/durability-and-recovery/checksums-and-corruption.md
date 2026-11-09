---
id: checksums-and-corruption
title: "Checksums and corruption"
summary: "Damage a page on purpose, read what the server says about it, and work out what can still be recovered."
minutes: 50
objectives:
  - "Read the checksum settings and say which one cannot be changed on a running cluster."
  - "Damage a page and read the error, the log line and the counter it moves."
  - "Say what ignoring a checksum failure costs, including the write that makes it permanent."
  - "Recover the readable part of a damaged table and prove what was lost."
  - "Check a cluster offline, and say what pg_checksums and amcheck each catch."
---

Everything in this module so far has been about surviving a crash. This lesson is about the other failure, the one where nothing crashed at all: a page on disk is not the page the server wrote. A cable, a controller with a cache it lies about, a firmware bug, a filesystem that reordered two writes, a stray write from something else on the machine. The server did its part correctly and the bytes came back wrong.

A write-ahead log cannot help here, because the log describes changes and this is not a change. Recovery would replay perfectly onto a page that is already wrong.

What a checksum does is small and exact: it tells you that a page is not what was written, at the moment you read it, rather than three months later when a report comes out odd. It does not repair anything. The whole of this lesson after the first section is about what to do once it has told you.

## The setting that cannot be changed

```console runnable
$ psql -w -c "select name, setting, context, vartype, boot_val from pg_settings where name in ('data_checksums', 'ignore_checksum_failure', 'zero_damaged_pages', 'full_page_writes', 'wal_log_hints') order by name"
          name           | setting |  context   | vartype | boot_val 
-------------------------+---------+------------+---------+----------
 data_checksums          | on      | internal   | bool    | off
 full_page_writes        | on      | sighup     | bool    | on
 ignore_checksum_failure | off     | superuser  | bool    | off
 wal_log_hints           | off     | postmaster | bool    | off
 zero_damaged_pages      | off     | superuser  | bool    | off
(5 rows)
```

Five settings, and only one of them is about whether checksums exist at all.

`data_checksums` is `internal` context, which is the context from the module on [[configuration]] meaning the value was decided when the cluster was created. The boot value is off, the actual value is on, and the difference is that since this version `initdb` turns them on unless told otherwise. On an older cluster, or one created by somebody who passed the switch, this says off and no page carries a checksum.

The other four come in two pairs. `ignore_checksum_failure` and `zero_damaged_pages` are what to do when a bad page is found, they are `superuser` context, and each has a section below. `full_page_writes` and `wal_log_hints` are about the log rather than about detection, and the first lesson of this module already covered the one that matters: a full page image in the WAL is what makes a page torn by a crash repairable, which is a different problem from the one here and is why both mechanisms exist.

```console runnable
$ pg_controldata pg | grep -iE 'checksum|block size'
Database block size:                  8192
WAL block size:                       8192
Data page checksum version:           1
```

The control file is the honest place to read it, because it is a property of the cluster and not of the running server. Version 1 means pages carry a checksum. The block size beside it matters because the checksum covers exactly one page of 8192 bytes, and the field it lives in is 2 bytes of that page.

```console runnable
$ initdb -D nc -U learner --locale=C --encoding=UTF8 --no-data-checksums > /dev/null 2>&1; pg_controldata nc | grep -i checksum
Data page checksum version:           0
```

A cluster created with the switch, for comparison. Version 0 means no page in it will ever carry one, every setting above still exists and reads the same, and nothing will ever report a damaged page.

The cost of having them on is a few per cent of processor time on page writes plus the full page images for hint bits that the first lesson of this module measured. The cost of having them off is that the first time you learn about bad data is from a person.

## A table with three pages

```console runnable
$ psql -w -c "create table t1 (i int, tag text)" -c "insert into t1 select g, 'row ' || g from generate_series(1, 500) g"
CREATE TABLE
INSERT 0 500
```

```console runnable
$ psql -w -q -c "create table t2 (i int, tag text)" -c "insert into t2 select g, 'row ' || g from generate_series(1, 500) g" -c "create table t3 (i int, tag text)" -c "insert into t3 select g, 'row ' || g from generate_series(1, 500) g"
```

Three tables of five hundred rows each, because each of the next three sections damages one of them and a page that has been read once is no longer a fair test.

```console runnable
$ psql -w -c "checkpoint"
CHECKPOINT
```

```console runnable
$ psql -w -c "select relname, pg_relation_filepath(oid) as path, pg_relation_size(oid) / 8192 as pages from pg_class where relname in ('t1', 't2', 't3') order by relname"
 relname |     path     | pages 
---------+--------------+-------
 t1      | base/5/16384 |     3
 t2      | base/5/16389 |     3
 t3      | base/5/16394 |     3
(3 rows)
```

Three pages each, and the path each table's file has inside the data directory. The first number is the tablespace, the second is the database, and the last is the file itself. Those paths are what the error messages later in this lesson print, so it is worth looking at them now.

```console runnable
$ psql -w -c "select min(i), max(i), count(*) from t1 where (ctid::text::point)[0] = 0"
 min | max | count 
-----+-----+-------
   1 | 185 |   185
(1 row)
```

Which rows are on the first page, read out of `ctid`, where the first number of the pair is the block. One hundred and eighty five rows, numbered 1 to 185, live in page 0. That is the page the next section damages, and this is the list of what is at stake.

```console runnable
$ psql -w -c "select min(g) as true_min, sum(g) as true_sum, sum(length('row ' || g)) as true_text from generate_series(1, 500) g"
 true_min | true_sum | true_text 
----------+----------+-----------
        1 |   125250 |      3392
(1 row)
```

And the three numbers that the table should answer, taken from the series rather than from the table so that they are arithmetic rather than a reading. Five hundred rows, the lowest is 1, they sum to 125250, and their text is 3392 characters in all. Keep those three numbers.

```console runnable
$ P1=$(psql -w -tAq -c "select pg_relation_filepath('t1')"); P2=$(psql -w -tAq -c "select pg_relation_filepath('t2')"); P3=$(psql -w -tAq -c "select pg_relation_filepath('t3')")
```

```console runnable
$ printf '%s\n' 'import sys' 'f = open(sys.argv[1], "r+b")' 'f.seek(int(sys.argv[2]), 2 if sys.argv[2][0] == "-" else 0)' 'f.write(b"X" * 16)' 'f.close()' 'print("changed 16 bytes at offset", sys.argv[2], "of", sys.argv[1])' > bend.py; cat bend.py
import sys
f = open(sys.argv[1], "r+b")
f.seek(int(sys.argv[2]), 2 if sys.argv[2][0] == "-" else 0)
f.write(b"X" * 16)
f.close()
print("changed 16 bytes at offset", sys.argv[2], "of", sys.argv[1])
```

A six line program that opens a file, moves to an offset, writes sixteen bytes, and says what it did. It takes the offset from the command line, and a negative one counts back from the end of the file, which the SQLite section at the end needs.

This is the whole corruption apparatus of the lesson. Nothing it does is special: it is the same thing a failing disk does, with better aim.

## Sixteen bytes

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

The server has to be stopped, because the page we are about to change may be sitting in shared memory, and a running server would write its own version back over ours at the next checkpoint.

```console runnable
$ stat -c '%s %n' pg/$P1
24576 pg/base/5/16384
```

Three pages, 24576 bytes, which is what a file of three pages is.

```console runnable
$ python3 bend.py pg/$P1 8000
changed 16 bytes at offset 8000 of pg/base/5/16384
```

```console runnable
$ python3 bend.py pg/$P2 8000
changed 16 bytes at offset 8000 of pg/base/5/16389
```

```console runnable
$ python3 bend.py pg/$P3 8000
changed 16 bytes at offset 8000 of pg/base/5/16394
```

Sixteen bytes at offset 8000 in each of the three files. Offset 8000 is inside page 0, in the part of the page where the rows are, since rows are added from the end of the page backwards. The sixteen bytes land on the first rows that went in.

```console runnable
$ stat -c '%s %n' pg/$P1
24576 pg/base/5/16384
```

The file is exactly the size it was. This is the shape of the problem: nothing about the file has changed except its contents, there is no modification that a backup tool, a filesystem check or a size comparison could notice, and the only thing that knows anything is wrong is the two bytes in the page header that no longer match the rest of the page.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5787 -k /home/learner/lab/cc" start | tail -1
server started
```

## What the server does about it

```console runnable
$ psql -w -c "select count(*) from t1" > r.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat r.out
ERROR:  invalid page in block 0 of relation "base/5/16384"
```

A query that should have answered 500 and instead failed, with an error naming the block and the file. The exit status is 1, which is what a client program sees.

This is the behaviour to want. The server read a page, computed its checksum, found it did not match the one stored in the page, and refused to use it. It did not return four hundred rows and skip the bad page, and it did not return the page's contents as if they were rows. The transaction failed and nothing was reported that nobody could trust.

```console runnable
$ grep -m1 'invalid page' pg.log
LOG:  invalid page in block 0 of relation "base/5/16384"
```

The same sentence in the server log, at `LOG` level, written when the page was read. On a real cluster this line is the one to alert on, and the thing to notice is that it names the file rather than the table, because the code that reads a page does not know about tables. Turning a path like that into a name is `select relname from pg_class where pg_relation_filepath(oid) = ...`, and it is worth having that query written down before you need it.

```console runnable
$ psql -w -c "select checksum_failures, checksum_last_failure is not null as seen from pg_stat_database where datname = current_database()"
 checksum_failures | seen 
-------------------+------
                 1 | t
(1 row)
```

The counter. Two columns of `pg_stat_database`, one counting failures and one holding the time of the last one, both per database, both reset by the usual statistics reset. One failure so far, and a time to go with it.

```console runnable
$ psql -w -c "select count(*) from t1" > r.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ psql -w -tAq -c "select checksum_failures from pg_stat_database where datname = current_database()"
2
```

The second read of the same page is a second failure, because the page was never accepted into shared buffers and the next query reads it from disk again. So the counter counts reads of bad pages rather than bad pages, which is the right thing to graph but the wrong thing to divide by anything.

```console runnable
$ pg_checksums --check -D pg > ck.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat ck.out
pg_checksums: error: cluster must be shut down
```

And the program that would check every page in the cluster refuses, because the cluster is running. It has to: a page being written while it reads would look exactly like a damaged one. There is a section on this program below, after the two settings that decide what happens to a page like this one.

## Reading it anyway

Both of the next two settings exist for the same situation, which is a damaged page in a cluster you still need something out of. Neither is a repair, and neither should be set in a configuration file.

```console runnable
$ psql -w -c "set ignore_checksum_failure = on" -c "select count(*) from t2"
SET
WARNING:  ignoring checksum failure in block 0 of relation "base/5/16389"
 count 
-------
   500
(1 row)
```

`ignore_checksum_failure` turns the error into a warning and hands the page over as it is. The count is five hundred, which is the number of rows the table is supposed to have, and the warning above it is the only sign that anything happened.

```console runnable
$ psql -w -c "set ignore_checksum_failure = on" -c "select min(i), sum(i), sum(length(tag)) from t2"
SET
 min |  sum   | sum  
-----+--------+------
   0 | 125245 | 3387
(1 row)
```

And here is the price. Those three numbers should be 1, 125250 and 3392. The lowest value in a column of positive integers is now zero, the sum is five short, and the text is five characters shorter than it should be. One row has become something else, and the query did not fail, and nothing in that output says which row it was.

That is what ignoring a checksum failure means. Not an error instead of a row, but an answer instead of an error. A report built on that page is wrong by a little, consistently, for ever.

```console runnable
$ psql -w -c "checkpoint"
CHECKPOINT
```

```console runnable
$ pg_ctl -D pg -m fast restart -l pg.log -o "-p 5787 -k /home/learner/lab/cc" | tail -1
server started
```

```console runnable
$ psql -w -c "select min(i), sum(i), sum(length(tag)) from t2"
 min |  sum   | sum  
-----+--------+------
   0 | 125245 | 3387
(1 row)
```

And this is the trap worth the whole section. A checkpoint, a restart so that nothing is cached, a plain query with no settings at all, and the same wrong numbers come back without a warning, without an error, and without the counter moving.

The page on disk now has a checksum that matches its contents. Reading a row sets hint bits on the page, which is a write, and with checksums on a write recomputes the checksum over whatever the page currently holds, and the checkpoint then put that page on disk. The corruption has been blessed. From here on it is ordinary data as far as every part of the server is concerned.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_checksums --check -D pg > ck.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -vE 'Files scanned|Blocks scanned' ck.out
pg_checksums: error: checksum verification failed in file "pg/base/5/16394", block 0: calculated checksum 1D49 but block contains 1C79
pg_checksums: error: checksum verification failed in file "pg/base/5/16384", block 0: calculated checksum 1EB6 but block contains 333D
Checksum operation completed
Bad checksums:  2
Data checksum version: 1
```

The check program, run offline, proves it. Two files are reported as bad, the two tables that have not been read, and the report is five lines because the counts of files and blocks scanned are left out here.

```console runnable
$ grep -c "$P1" ck.out
1
```

```console runnable
$ grep -c "$P2" ck.out
0
```

Counted rather than read: the first table's file appears once in that report, and the second table's file, the one that was read with the setting on, does not appear at all.

So the sequence to hold on to is that `ignore_checksum_failure` is for reading a damaged page exactly once, with the intention of copying what you can out of it, on a cluster you are about to throw away. On a cluster you mean to keep, the read itself destroys the evidence.

## Losing the page on purpose

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5787 -k /home/learner/lab/cc" start | tail -1
server started
```

```console runnable
$ psql -w -c "select count(*) from t3" > r.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat r.out
ERROR:  invalid page in block 0 of relation "base/5/16394"
```

The third table, still untouched, still failing. This is the starting point for the other setting.

```console runnable
$ psql -w -c "set zero_damaged_pages = on" -c "select count(*) from t3"
SET
WARNING:  invalid page in block 0 of relation "base/5/16394"; zeroing out page
 count 
-------
   315
(1 row)
```

`zero_damaged_pages` does what it says. The page that failed verification is replaced, in memory, by a page of zeroes, and a page of zeroes is a valid empty page. The warning says which block it did it to, and the count comes back as 315, which is five hundred less the one hundred and eighty five rows that were on page 0.

That number is the whole value of the setting. One hundred and eighty five rows are gone and three hundred and fifteen are readable, and without the setting the table answers nothing at all.

```console runnable
$ grep -m1 'zeroing out page' pg.log
LOG:  invalid page in block 0 of relation "base/5/16394"; zeroing out page
```

The same line in the log, which is the record that a page of real data was discarded.

```console runnable
$ pg_ctl -D pg -m fast restart -l pg.log -o "-p 5787 -k /home/learner/lab/cc" | tail -1
server started
```

```console runnable
$ psql -w -c "select count(*) from t3" > r.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat r.out
ERROR:  invalid page in block 0 of relation "base/5/16394"
```

And the part people get wrong. The setting zeroed the page in a buffer, not in the file. After a restart the buffer is gone, the file still holds the damaged page, and the table is as unreadable as it was.

So `zero_damaged_pages` is not a repair and does not make the loss permanent. It is a way to read a table past a damaged page, for as long as that session's server keeps the zeroed page in memory. To make the result permanent, something has to write the table out.

```console runnable
$ psql -w -c "set zero_damaged_pages = on" -c "vacuum full t3"
SET
WARNING:  invalid page in block 0 of relation "base/5/16394"; zeroing out page
VACUUM
```

```console runnable
$ psql -w -c "select count(*) from t3"
 count 
-------
   315
(1 row)
```

```console runnable
$ psql -w -tAq -c "select pg_relation_filepath('t3')"
base/5/16399
```

A rewrite with the setting on. `vacuum full` copies every row it can read into a new file, and the warning says where it did the zeroing, and the new file is where the table lives now: the last component of the path has changed, which is a new relfilenode, which means a new file. The old file is deleted at the end of the command.

Copying the readable rows into a new table with `create table as` does the same job and leaves the original in place, which is the better choice when somebody might want to pick at the damaged page later.

```console runnable
$ pg_ctl -D pg -m fast restart -l pg.log -o "-p 5787 -k /home/learner/lab/cc" | tail -1
server started
```

```console runnable
$ psql -w -c "select count(*) from t3"
 count 
-------
   315
(1 row)
```

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_checksums --check -D pg > ck.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -vE 'Files scanned|Blocks scanned' ck.out
pg_checksums: error: checksum verification failed in file "pg/base/5/16384", block 0: calculated checksum 1EB6 but block contains 333D
Checksum operation completed
Bad checksums:  1
Data checksum version: 1
```

After the restart the table answers 315 from a file that is intact, and the offline check reports exactly one bad file left, which is the first table. The damage is now a known, permanent, measurable hole of one hundred and eighty five rows, which is a thing you can tell somebody about, and that is the best outcome available once a page has gone bad.

## Turning them off, and the worse thing you can do then

```console runnable
$ pg_checksums --disable -D pg
pg_checksums: syncing data directory
pg_checksums: updating control file
Checksums disabled in cluster
```

```console runnable
$ pg_controldata pg | grep -i 'checksum version'
Data page checksum version:           0
```

The program can take checksums off a stopped cluster. It is quick, because turning them off only writes the control file, and the version field goes to 0.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5787 -k /home/learner/lab/cc" start | tail -1
server started
```

```console runnable
$ psql -w -c "select min(i), sum(i), sum(length(tag)) from t1"
 min |  sum   | sum  
-----+--------+------
   0 | 125245 | 3387
(1 row)
```

And now the same damaged table reads without a word. The numbers are the wrong ones from earlier, there is no error, no warning, nothing in the log, and nothing to find.

This is the real argument for having checksums on, and it is not about the error message. It is that a cluster without them answers queries about a damaged page as confidently as about a good one, and the difference between a database with a known hole and a database with an unknown wrong number is the difference between a bad afternoon and a bad year.

```console runnable
$ psql -w -c "select checksum_failures, checksum_failures is null as no_counter from pg_stat_database where datname = current_database()"
 checksum_failures | no_counter 
-------------------+------------
                   | t
(1 row)
```

The counter does not read zero, it reads nothing at all. With checksums off the server is not asked to verify anything, so the question has no answer, and a monitoring check that alerts on a nonzero value here will stay quiet for ever on a cluster where somebody turned them off.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_checksums --enable -D pg > ck.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -vE 'Files scanned|Blocks scanned' ck.out
Checksum operation completed
Files written:  1
Blocks written: 1
pg_checksums: syncing data directory
pg_checksums: updating control file
Checksums enabled in cluster
```

Turning them on again is more work, since every page has to be read, have a checksum computed, and be written if it does not already carry the right one. Here that is one file and one block, because this cluster had checksums until a moment ago and only the damaged page disagrees with its own checksum.

Which is the problem. That one block is the damaged one.

```console runnable
$ pg_checksums --check -D pg > ck.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -vE 'Files scanned|Blocks scanned' ck.out
Checksum operation completed
Bad checksums:  0
Data checksum version: 1
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5787 -k /home/learner/lab/cc" start | tail -1
server started
```

```console runnable
$ psql -w -c "select min(i), sum(i), sum(length(tag)) from t1"
 min |  sum   | sum  
-----+--------+------
   0 | 125245 | 3387
(1 row)
```

The check is clean, and the data is still wrong. Enabling checksums computes them over whatever the pages currently hold, so running it on a cluster that is already damaged writes a correct checksum over the corruption and makes it undetectable for the rest of the cluster's life.

So the order matters, and the rule is short: check before you enable, and never enable checksums as a response to suspecting corruption. The same caution applies to a restore, since a backup taken from a cluster without checksums carries pages nobody ever verified, which is a reason to take the first check of a newly enabled cluster seriously rather than as a formality. The module on [[backup-and-restore]] has the other half of this, which is what to do when the check fails.

## What a checksum cannot tell you

```console runnable
$ psql -w -c "create extension amcheck"
CREATE EXTENSION
```

```console runnable
$ psql -w -c "select count(*) as problems from verify_heapam('t1')"
 problems 
----------
        2
(1 row)
```

```console runnable
$ psql -w -x -c "select * from verify_heapam('t1')"
-[ RECORD 1 ]----------------------------------------------------------------------------------------
blkno  | 0
offnum | 5
attnum | 
msg    | data begins at offset 88 beyond the tuple length 34
-[ RECORD 2 ]----------------------------------------------------------------------------------------
blkno  | 0
offnum | 5
attnum | 
msg    | tuple data should begin at byte 24, but actually begins at byte 88 (88 attributes, no nulls)
```

The `amcheck` extension asks a different question. A checksum compares a page against two bytes in its own header, and once those two bytes agree the page is above suspicion. `verify_heapam` reads the page as a page: line pointers, tuple headers, attribute counts, lengths, visibility. It does not care what the checksum says.

Two problems on the page that `pg_checksums` just blessed, both about the same tuple, item 5 of block 0. The first says the tuple claims its data starts 88 bytes in while the tuple is only 34 bytes long. The second says the data should start at byte 24, that it starts at 88, and that the header claims 88 attributes for a table that has two. The sixteen bytes we wrote landed on a tuple header, and this is what that looks like from the inside.

That is corruption a checksum cannot see any more and a query will happily read.

```console runnable
$ psql -w -q -c "create table u (i int primary key, tag text)" -c "insert into u select g, 'u ' || g from generate_series(1, 500) g"; psql -w -c "select 'checked' as result from bt_index_check('u_pkey'::regclass)"
 result  
---------
 checked
(1 row)
```

```console runnable
$ psql -w -c "select count(*) as problems from verify_heapam('u')"
 problems 
----------
        0
(1 row)
```

```console runnable
$ psql -w -tAq -c "select pg_get_function_arguments(oid) from pg_proc where proname = 'verify_heapam'" | fold -s -w 92
relation regclass, on_error_stop boolean DEFAULT false, check_toast boolean DEFAULT false, 
skip text DEFAULT 'none'::text, startblock bigint DEFAULT NULL::bigint, endblock bigint 
DEFAULT NULL::bigint, OUT blkno bigint, OUT offnum integer, OUT attnum integer, OUT msg text
```

The same two functions on a table nobody has damaged. `bt_index_check` returns nothing when an index is consistent, which is why it is wrapped in a select of a word here, and it is the index half of the same job: it walks the tree and checks the order, the links and the structure. Zero problems from `verify_heapam` on the undamaged table, which is what a healthy answer looks like.

The signature is worth reading. The second argument stops at the first problem instead of listing all of them, the third follows TOAST values into their own table and is off by default because it costs a second scan, the fourth can skip pages the visibility map calls all-visible, and the last two limit the check to a range of blocks, which is how a check of a large table is spread over several nights. Both functions need `pg_read_all_data` or an explicit grant, and both take an ordinary lock, so they can run on a live cluster.

The division of labour is the thing to keep: checksums catch a page that changed under the server, `amcheck` catches a page that is internally impossible, the log in the first lesson of this module catches a page that was half written, and none of the three can tell you whether the number in a column is the number somebody meant to put there.

## The one page with no table behind it

```console runnable
$ stat -c '%s %n' pg/global/pg_control
8192 pg/global/pg_control
```

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ cp -a pg c3; echo "copied the data directory"
copied the data directory
```

```console runnable
$ python3 bend.py c3/global/pg_control 60
changed 16 bytes at offset 60 of c3/global/pg_control
```

The control file is one page, in `global`, and the module on crash recovery already read half its fields. It carries its own CRC, which is not optional, cannot be turned off, and does not belong to the checksum setting at all.

```console runnable
$ pg_controldata c3 2>&1 | head -2
pg_controldata: warning: calculated CRC checksum does not match value stored in control file
pg_controldata: detail: Either the control file is corrupt, or it has a different layout than this program is expecting.  The results below are untrustworthy.
```

The program that reads it says so and carries on, which is the correct behaviour for a program whose job is to print fields: it warns, it explains that either the file is corrupt or it was written by a different version, and it prints the values with a note that they cannot be trusted.

```console runnable
$ pg_ctl -D c3 -l c3.log -o "-p 5788 -k /home/learner/lab/cc" start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ tail -2 c3.log
FATAL:  incorrect checksum in control file
LOG:  database system is shut down
```

The server does not carry on. One `FATAL` naming the control file, and a cluster that will not start, and there is no setting anywhere that makes it ignore this.

That is the right decision by a long way. Every number recovery needs to know is in that file: where the last checkpoint was, what the redo pointer is, which timeline this is, what the block size is. A server that started on a control file it could not verify would replay the wrong part of the log into the wrong pages.

What it leaves you with is the program from the crash recovery lesson, the one that writes a fresh control file and discards the log, plus everything that lesson said about it. It exists to get a dump out of a cluster whose control file is gone, and it is never a repair.

## The same job in MySQL

```console runnable
$ mysql -NB -e "select @@innodb_checksum_algorithm, @@innodb_page_size, @@innodb_force_recovery"
crc32	16384	0
```

```console runnable
$ mysql -t -e "show global variables like 'innodb_checksum%'"
+---------------------------+-------+
| Variable_name             | Value |
+---------------------------+-------+
| innodb_checksum_algorithm | crc32 |
+---------------------------+-------+
```

InnoDB has checksums and has had them for much longer, with no choice about whether to use them. The algorithm is a variable with six values, where `crc32` is the default and the fastest, `innodb` is the old software algorithm kept for compatibility, `none` writes a constant instead of a checksum, and each has a `strict_` form that refuses to accept a page written with a different one. The page is 16 KB rather than 8 KB, and `innodb_force_recovery` at the end of that row is the setting this section comes back to.

```console runnable
$ T=/home/learner/lab/cc/my
```

```console runnable
$ mkdir -p $T; mysqld --no-defaults --initialize-insecure --datadir=$T/data --basedir=/usr > my-init.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=$T/data --port=3307 --socket=$T/s.sock --mysqlx=0 --pid-file=$T/pid --log-error=$T/err.log --log-error-verbosity=3 < /dev/null > /dev/null 2>&1 &
```

```console runnable
$ timeout 60 sh -c 'until [ -S /home/learner/lab/cc/my/s.sock ]; do sleep 0.3; done'; echo "ready $?"
ready 0
```

```console runnable
$ mysql --socket=$T/s.sock -u root -e "create database shop; create table shop.t (i int primary key, tag varchar(20))"
```

```console runnable
$ mysql --socket=$T/s.sock -u root shop -e "insert into t with recursive s (n) as (select 1 union all select n + 1 from s where n < 500) select n, concat('row ', n) from s"
```

```console runnable
$ mysql --socket=$T/s.sock -u root -t -e "select count(*) as rows_now, sum(i) as total from shop.t"
+----------+--------+
| rows_now | total  |
+----------+--------+
|      500 | 125250 |
+----------+--------+
```

A second server of its own, since the one this course has been using should not be the subject of an experiment about damage. Five hundred rows, summing to the same 125250 as the Postgres table, in its own tablespace file.

```console runnable
$ mysql --socket=$T/s.sock -u root -t -e "check table shop.t"
+--------+-------+----------+----------+
| Table  | Op    | Msg_type | Msg_text |
+--------+-------+----------+----------+
| shop.t | check | status   | OK       |
+--------+-------+----------+----------+
```

```console runnable
$ mysqladmin --socket=$T/s.sock -u root shutdown; echo "exit $?"
exit 0
```

`check table` first, on a healthy table, because it is the command people reach for and it is not the one that answers this question. It walks the index structures and compares them against the rows, which is the `amcheck` job rather than the checksum job, and it needs the server running.

```console runnable
$ stat -c '%s %n' $T/data/shop/t.ibd
131072 /home/learner/lab/cc/my/data/shop/t.ibd
```

```console runnable
$ innochecksum --count $T/data/shop/t.ibd
Number of pages:8
```

```console runnable
$ innochecksum --page-type-summary $T/data/shop/t.ibd | head -9

File::/home/learner/lab/cc/my/data/shop/t.ibd
================PAGE TYPE SUMMARY==============
#PAGE_COUNT	PAGE_TYPE
===============================================
       3	Index page
       1	SDI Index page
       0	Undo log page
       1	Inode page
```

The file, its size, its page count, and what those pages are. Eight pages of 16 KB in a 128 KB file, of which three hold the index that is the table, one holds the table's own definition, one is the file's allocation map and one is its inode page. The two with a count of zero in this listing are kinds of page this file has none of.

```console runnable
$ innochecksum $T/data/shop/t.ibd; echo "exit $?"
exit 0
```

The tool is `innochecksum`, it works on a file rather than on a server, and it must not be pointed at the file of a running server for exactly the reason `pg_checksums` refuses to run against one. On a good file it says nothing at all and exits 0, which is the Unix way of saying there is nothing to report.

```console runnable
$ cp $T/data/shop/t.ibd $T/bad.ibd; python3 bend.py $T/bad.ibd 65736
changed 16 bytes at offset 65736 of /home/learner/lab/cc/my/bad.ibd
```

```console runnable
$ innochecksum $T/bad.ibd > m.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat m.out
Fail: page 4 invalid
Exceeded the maximum allowed checksum mismatch count::0
```

The same sixteen bytes, into a copy of the file, at an offset inside page 4. The tool names the page and stops, and the second line is its way of saying it stopped because the number of mismatches it is allowed to tolerate is zero, which is a thing the `--allow-mismatches` option can change.

```console runnable
$ innochecksum --no-check --write=crc32 $T/bad.ibd; echo "exit $?"
exit 0
```

```console runnable
$ innochecksum $T/bad.ibd; echo "exit $?"
exit 0
```

And the same mistake as before, available here too. `--no-check` with `--write` tells the tool not to verify before it rewrites, so the checksums are recomputed over the damaged page, and the file then passes its check for ever. The parallel with enabling checksums over corruption is exact, and so is the rule.

What MySQL does with a page like this at run time is the real difference from Postgres. There is no setting that turns the failure into a warning and no setting that zeroes the page: InnoDB treats a page whose checksum does not match as an unrecoverable condition, writes what it found to the error log, and stops the server rather than carry on. The way back in is `innodb_force_recovery`, a number from 1 to 6 set at startup, where each level gives up more: 1 lets the server run and ignore corrupt pages, 3 stops rolling back transactions, 6 stops reading the redo log altogether. Anything above 3 is for getting a dump out and nothing else, the manual says so, and that is the same advice this lesson gave about the program that resets a Postgres control file.

## And in SQLite

```console runnable
$ sqlite3 s.db "create table t (i integer primary key, tag text); insert into t select value, 'row ' || value from generate_series(1, 500); select count(*) as rows_now from t;"
500
```

```console runnable
$ sqlite3 s.db "pragma page_size; pragma integrity_check; pragma quick_check;"
4096
ok
ok
```

```console runnable
$ stat -c '%s %n' s.db
16384 s.db
```

Five hundred rows in a 16 KB file of 4 KB pages, and the two checks the engine offers. `integrity_check` reads every page, walks every tree, and verifies that the structure is consistent with itself, which takes as long as reading the database. `quick_check` does the same without the row-by-row index checks.

Both answer `ok`, and neither of them is a checksum, because the SQLite file format does not have one. A page is a page, and nothing in the file says what it should have been. That is a deliberate choice for a format that is meant to be readable in a century, and it means detection here is structural: SQLite notices that a page cannot be a page, not that a page has changed.

```console runnable
$ cp s.db b.db; python3 bend.py b.db 4104
changed 16 bytes at offset 4104 of b.db
```

```console runnable
$ sqlite3 b.db "pragma integrity_check;" > s.out 2>&1; echo "exit $?"
exit 11
```

```console runnable
$ head -4 s.out
Error: stepping, database disk image is malformed (11)
*** in database main ***
Tree 2 page 2 cell 0: invalid page number 1482184792
Tree 2 page 2 cell 0: Offset 22616 out of range 4090..4092
```

The same sixteen bytes, eight bytes into page 2, which is where that page's header is. What comes back is two kinds of output at once: an error saying the database disk image is malformed, and then the findings. The number in the first finding, 1482184792, is our sixteen bytes read as a page number, which is a neat demonstration of what structural detection means. The number was not wrong when it was written; it is wrong because nothing like it can be a page number in a file this size.

```console runnable
$ sqlite3 b.db "select count(*) from t;" > s.out 2>&1; echo "exit $?"
exit 11
```

```console runnable
$ cat s.out
Error: stepping, database disk image is malformed (11)
```

An ordinary query gets the same sentence and nothing else. The status 11 is `SQLITE_CORRUPT`, which an application can test for rather than matching on the words.

```console runnable
$ sqlite3 b.db ".dump" > dmp.sql 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ cat dmp.sql
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE t (i integer primary key, tag text);
/****** CORRUPTION ERROR *******/
ROLLBACK; -- due to errors
```

The first thing people try is a dump, and a dump gives up. Five lines: the pragma, the begin, the one table definition it managed to read, a comment saying there was a corruption error, and a rollback instead of a commit. Which is correct of it, since a dump is meant to be a faithful copy, and it stops rather than write a file that looks complete.

```console runnable
$ sqlite3 b.db ".recover" > rec.sql 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c '^INSERT' rec.sql
500
```

```console runnable
$ grep -o 'INSERT INTO [a-z_]*' rec.sql | sort -u
INSERT INTO lost_and_found
```

The other command is the one to know about. `.recover` does not read the database as a database. It walks the file looking for anything that is shaped like a row, and writes SQL for everything it finds, and here it found all five hundred of them.

Notice where it put them. The rows are intact, but the page that said which table they belong to is the page we damaged, so they go into a table called `lost_and_found` with the engine making no claim about what they are.

```console runnable
$ sqlite3 fix.db < rec.sql > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 fix.db "select count(*) as in_t from t; select count(*) as in_lost_and_found from lost_and_found; pragma integrity_check;"
0
500
ok
```

Loaded into a new file: the original table is there and empty, five hundred rows are in `lost_and_found`, and the result passes its integrity check. That is the shape of a SQLite recovery, and it is worth being clear about the trade. Five hundred rows came back, which is better than the three hundred and fifteen the Postgres table managed, because the damage here was in a header rather than in the rows. What did not come back is the knowledge of which table they were in, and in a database with thirty tables that is a real afternoon's work.

```console runnable
$ printf '%s\n' 'import os, sqlite3' 'c = sqlite3.connect("w.db")' 'c.execute("pragma journal_mode = wal")' 'c.execute("pragma wal_autocheckpoint = 0")' 'c.execute("create table t (i integer primary key, tag text)")' 'c.commit()' 'for b in range(10):' '    c.executemany("insert into t values (?, ?)", [(b * 100 + k, "row") for k in range(100)])' '    c.commit()' 'print("committed", c.execute("select count(*) from t").fetchone()[0], "rows", flush=True)' 'print("log bytes", os.path.getsize("w.db-wal"), flush=True)' 'os._exit(0)' > wal.py; cat wal.py
import os, sqlite3
c = sqlite3.connect("w.db")
c.execute("pragma journal_mode = wal")
c.execute("pragma wal_autocheckpoint = 0")
c.execute("create table t (i integer primary key, tag text)")
c.commit()
for b in range(10):
    c.executemany("insert into t values (?, ?)", [(b * 100 + k, "row") for k in range(100)])
    c.commit()
print("committed", c.execute("select count(*) from t").fetchone()[0], "rows", flush=True)
print("log bytes", os.path.getsize("w.db-wal"), flush=True)
os._exit(0)
```

```console runnable
$ python3 wal.py
committed 1000 rows
log bytes 74192
```

```console runnable
$ python3 bend.py w.db-wal -200
changed 16 bytes at offset -200 of w.db-wal
```

```console runnable
$ sqlite3 w.db "select count(*) as rows_now from t;"
900
```

```console runnable
$ sqlite3 w.db "pragma integrity_check;"
ok
```

And the one place SQLite does have checksums, which is the log from the first lesson of this module. Every frame in a write-ahead log carries two checksums over the frame and everything before it, so a frame that does not verify ends the log.

A thousand rows committed in ten transactions with the automatic checkpoint off, so that all of them are in the log and none in the database file. Sixteen bytes into the last two hundred of that log, and the next connection reports nine hundred rows, and the integrity check says the database is fine.

Nothing is wrong with it. The last hundred rows were committed and are gone, because the frame holding them did not verify and recovery stopped where the log stopped being trustworthy, which is exactly what Postgres does at the end of its own log and what the crash recovery lesson read in a log line. The difference is that Postgres logs two lines about where it stopped and SQLite says nothing whatsoever, so the only way to notice is to count the rows.

## What to remember

A checksum tells you a page is not what was written. It does not repair, and it does not protect, and that one sentence is the whole of what it buys you.

`data_checksums` is decided by `initdb` and is `internal` context afterwards. Turning it on or off later is a job for `pg_checksums` on a stopped cluster.

A damaged page is an error, not a wrong answer, and the counters in `pg_stat_database` count reads of bad pages rather than bad pages.

`ignore_checksum_failure` gives you the page as it is, which means answers that are quietly wrong rather than an error. Worse, the hint-bit write that read triggers recomputes the checksum, so a later checkpoint makes the corruption permanent and invisible.

`zero_damaged_pages` lets a scan step over the bad page at the price of every row on it, in memory only. Nothing is permanent until something rewrites the table, which is what `vacuum full` or a `create table as` does.

Enabling checksums on a cluster that is already corrupt writes a valid checksum over the corruption. Check first, always, and the same goes for `innochecksum --no-check --write`.

`amcheck` is the other half of the job: `verify_heapam` and `bt_index_check` find pages that are internally impossible, including ones whose checksum is perfect.

The control file carries its own CRC, nothing can turn it off, and a server whose control file does not verify refuses to start rather than guess.

InnoDB has no ignore setting and no zeroing setting: a page that fails its checksum stops the server, and `innodb_force_recovery` is how you get a dump out afterwards.

SQLite has no page checksums at all, so detection there is structural and `.recover` is the tool, but its log frames do carry checksums, which is why a damaged log ends quietly at the last good frame.

```quiz
id: cc-q1
question: A cluster was created three years ago without data checksums. What does it take to have them?
options:
  - text: Stop the cluster and run pg_checksums with the enable option, which reads and may rewrite every page
    correct: true
  - text: Set data_checksums to on and reload
    why: The setting is internal context. It reports what the cluster has and cannot be assigned.
  - text: Nothing, since checksums are computed on read from the page header
    why: The checksum is stored in the page when it is written. A page written without one has nothing to compare.
  - text: A dump and reload into a new cluster, because the on-disk format differs
    why: That works but is not required. The format is the same, and pg_checksums rewrites in place.
explain: Which is why the decision is usually made at initdb time and left alone.
```

```quiz
id: cc-q2
question: What does the counter in pg_stat_database count after four queries each hit the same damaged page once?
options:
  - text: Four, because it counts failed verifications and the page is read from disk every time
    correct: true
  - text: One, because it counts distinct damaged pages
    why: There is no record of which pages have failed. Each verification that fails is counted.
  - text: One, because the page enters shared buffers on the first read
    why: A page that fails verification is never accepted into a buffer, so every read goes to disk again.
  - text: Nothing, because the counter only moves when a page is zeroed
    why: It moves on the failure itself, whatever the two settings are.
explain: Which makes it a good thing to alert on and a bad thing to divide by anything.
```

```quiz
id: cc-q3
question: Why is reading a damaged page with ignore_checksum_failure dangerous on a cluster you mean to keep?
options:
  - text: The read sets hint bits, which recomputes the checksum over the damaged contents, so the next checkpoint makes the corruption valid and undetectable
    correct: true
  - text: It can crash the server, since the page may not be a page at all
    why: A nonsense page gives an error from the tuple decoder at worst. The lasting damage is to the evidence.
  - text: It writes the warning to the log on every read, which fills the disk
    why: One line per read is not the problem here.
  - text: It resets the checksum failure counters
    why: The counters keep counting. What changes is that there is soon nothing left to count.
explain: Which is why that setting belongs on a cluster you are copying data out of and throwing away.
```

```quiz
id: cc-q4
question: A table of 500 rows has a damaged first page holding 185 of them. With zero_damaged_pages on, a scan answers 315. What is on disk?
options:
  - text: The damaged page, unchanged, so the table is unreadable again after a restart
    correct: true
  - text: A page of zeroes, so the 185 rows are gone for good
    why: The zeroing happens in the buffer. Nothing has written the file.
  - text: The damaged page with a corrected checksum
    why: Nothing recomputes a checksum for a page the server zeroed in memory.
  - text: A truncated file of two pages
    why: No part of this changes the length of the file.
explain: Which is why making the loss permanent takes a rewrite, with vacuum full or a create table as.
```

```quiz
id: cc-q5
question: A cluster is suspected of having bad pages. Somebody suggests running pg_checksums with the enable option to start catching them. What happens?
options:
  - text: Every page gets a checksum computed from what it currently holds, so any existing corruption becomes permanently valid
    correct: true
  - text: Nothing, since the cluster already has checksums if it reports version 1
    why: If it does, the command refuses. The suggestion only makes sense on a cluster without them, which is where it does the damage.
  - text: The command refuses on any page whose contents look wrong
    why: Nothing about a page looks wrong without a checksum to compare it to. That is the whole problem.
  - text: Corrupt pages are reported and skipped
    why: There is nothing to report against. A page without a checksum cannot be judged.
explain: Check first, with amcheck and whatever the application can verify, because enabling is a one-way door.
```

```quiz
id: cc-q6
question: pg_checksums reports a clean cluster and a query still returns a wrong value from one table. What is worth running?
options:
  - text: verify_heapam on that table, which reads the page as a page rather than comparing it against its own header
    correct: true
  - text: pg_checksums again with the strict option, since the first run may have been cached
    why: There is no such option, and the program reads files directly.
  - text: A checkpoint followed by another check, to flush any dirty pages
    why: The program refuses to run on a running cluster at all, so it never sees a dirty page.
  - text: Nothing, since a clean check means the pages are correct
    why: A clean check means each page matches its own checksum, including a checksum computed over damage.
explain: Checksums and amcheck answer different questions, and the second one is the one that survives a blessed page.
```

```quiz
id: cc-q7
question: A server will not start and the log holds one line about an incorrect checksum in the control file. Which setting helps?
options:
  - text: None, because the control file CRC is not optional and there is no way to ignore it
    correct: true
  - text: ignore_checksum_failure, which covers every page the server reads
    why: That setting is about data pages. The control file is read before any setting is loaded.
  - text: zero_damaged_pages, since a zeroed control file would be rebuilt
    why: A zeroed control file holds no checkpoint location, so there would be nothing to recover from.
  - text: data_checksums off, which stops verification everywhere
    why: The control file carries its own CRC whatever that setting says.
explain: What is left is the program that writes a fresh control file and discards the log, to get a dump out and nothing more.
```

```quiz
id: cc-q8
question: How does InnoDB behave when it reads a page whose checksum does not match?
options:
  - text: It logs what it found and stops the server, since it has no equivalent of ignoring or zeroing the page
    correct: true
  - text: It returns the page with a warning, as Postgres does with ignore_checksum_failure on
    why: There is no such setting in MySQL. The behaviour is not configurable.
  - text: It rereads the page from the redo log
    why: The redo log holds changes, not whole pages to replace a damaged one with.
  - text: It marks the page free and carries on
    why: That would silently discard rows. It stops instead.
explain: Which is why innodb_force_recovery exists, and why anything above level 3 is for getting a dump out.
```

```quiz
id: cc-q9
question: A SQLite database in WAL mode had a thousand rows committed with the checkpoint turned off. The last part of the log file is damaged. What does the next connection see?
options:
  - text: The rows up to the last frame that verifies, with no error and a clean integrity check
    correct: true
  - text: An error saying the database disk image is malformed
    why: The database file is intact. Only the log is damaged, and the log is where recovery stops.
  - text: All thousand rows, since the frame checksums are only advisory
    why: A frame that does not verify is the end of the log. Nothing after it is replayed.
  - text: Nothing at all, since the whole log is discarded
    why: Recovery uses the frames up to the bad one.
explain: The log frames are the one place SQLite does carry checksums, and the silence is the only thing wrong with its behaviour.
```

```task
id: cc-find
title: "Find the damage"
goal: |
  In this folder, build a cluster on port 5789 with autovacuum off and a log prefix of nothing. Make a table of 500 rows written as the number and the text row followed by the number, checkpoint it, stop the cluster, write sixteen bytes over offset 8000 of the table's file, and start it again. Then read the table and write four files.

  1. `error.txt` -- the part of the error from the words invalid page up to the block number.
  2. `failures.txt` -- what the checksum failure counter says for this database after one failed read, the number only.
  3. `bad.txt` -- the number of bad checksums the offline check reports once the cluster is stopped again.
  4. `version.txt` -- the data page checksum version the control file reports, the number only.
folder: /home/learner/lab/cc-lab/find
setup: |
  mkdir -p /home/learner/lab/cc-lab/find
  rm -f /home/learner/lab/cc-lab/find/error.txt /home/learner/lab/cc-lab/find/failures.txt /home/learner/lab/cc-lab/find/bad.txt /home/learner/lab/cc-lab/find/version.txt
  if [ -f /home/learner/lab/cc-lab/find/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/cc-lab/find/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'pg_relation_filepath gives the path of the table file relative to the data directory.'
  - 'The server has to be stopped while the file is changed, or a checkpoint will write its own copy back over yours.'
  - 'A short python call can open a file in r+b mode, seek, and write sixteen bytes.'
  - 'grep -o takes one phrase out of a line, and awk can print one field of the control file or the check report.'
checks:
  - name: what the read said
    run: cd /home/learner/lab/cc-lab/find && test -s error.txt && cat error.txt
    expect: |
      invalid page in block 0
  - name: and what it counted
    run: cd /home/learner/lab/cc-lab/find && test -s failures.txt && cat failures.txt
    expect: |
      1
  - name: the offline count
    run: cd /home/learner/lab/cc-lab/find && test -s bad.txt && cat bad.txt
    expect: |
      1
  - name: and the version in the control file
    run: cd /home/learner/lab/cc-lab/find && test -s version.txt && cat version.txt
    expect: |
      1
timeout: 300
solution: |
  cd /home/learner/lab/cc-lab/find
  rm -f error.txt failures.txt bad.txt version.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cc-lab/find
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5789 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5789 PGDATABASE=postgres
  psql -w -q -c "create table t (i int, tag text)" -c "insert into t select g, 'row ' || g from generate_series(1, 500) g"
  psql -w -q -c "checkpoint"
  P=$(psql -w -tAq -c "select pg_relation_filepath('t')")
  pg_ctl -D pg -m fast stop > /dev/null
  python3 -c "f = open('pg/$P', 'r+b'); f.seek(8000); f.write(b'X' * 16); f.close()"
  pg_ctl -D pg -l pg.log -o "-p 5789 -k $T" start > /dev/null
  psql -w -c "select count(*) from t" > read.out 2>&1
  grep -o 'invalid page in block 0' read.out | head -1 > error.txt
  psql -w -tAq -c "select checksum_failures from pg_stat_database where datname = current_database()" > failures.txt
  pg_controldata pg | awk '/Data page checksum version/ {print $5}' > version.txt
  pg_ctl -D pg -m fast stop > /dev/null
  pg_checksums --check -D pg > check.out 2>&1
  awk '/Bad checksums/ {print $3}' check.out > bad.txt
```

```task
id: cc-read
title: "Two ways to read it anyway"
goal: |
  In this folder, build a cluster on port 5790 with autovacuum off and a log prefix of nothing. Make two tables of 500 rows each, written as the number and the text row followed by the number, checkpoint, stop the cluster, write sixteen bytes over offset 8000 of each table's file, and start it again. Then read one table with each of the two settings and write four files.

  1. `ignored.txt` -- the sum of the integer column of the first table read with the failure ignored, the number only.
  2. `zeroed.txt` -- how many rows of the second table a scan returns with damaged pages zeroed, the number only.
  3. `warned.txt` -- the three words the log uses for what it did to that page.
  4. `again.txt` -- the exit status of a plain read of the second table after a restart, with no settings.
folder: /home/learner/lab/cc-lab/read
setup: |
  mkdir -p /home/learner/lab/cc-lab/read
  rm -f /home/learner/lab/cc-lab/read/ignored.txt /home/learner/lab/cc-lab/read/zeroed.txt /home/learner/lab/cc-lab/read/warned.txt /home/learner/lab/cc-lab/read/again.txt
  if [ -f /home/learner/lab/cc-lab/read/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/cc-lab/read/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'Both settings are superuser context, so a session can set its own with no restart.'
  - 'A set and the query that needs it go in separate -c flags of one psql command, since session state carries across them.'
  - 'The sum under the ignored failure is not the sum the table should have, and that is the point of the file.'
  - 'The last file wants a status, so redirect the output away and echo the status of the command.'
checks:
  - name: the answer that looks fine
    run: cd /home/learner/lab/cc-lab/read && test -s ignored.txt && cat ignored.txt
    expect: |
      125245
  - name: what a scan can still see
    run: cd /home/learner/lab/cc-lab/read && test -s zeroed.txt && cat zeroed.txt
    expect: |
      315
  - name: what the log called it
    run: cd /home/learner/lab/cc-lab/read && test -s warned.txt && cat warned.txt
    expect: |
      zeroing out page
  - name: and the next morning
    run: cd /home/learner/lab/cc-lab/read && test -s again.txt && cat again.txt
    expect: |
      1
timeout: 300
solution: |
  cd /home/learner/lab/cc-lab/read
  rm -f ignored.txt zeroed.txt warned.txt again.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cc-lab/read
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5790 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5790 PGDATABASE=postgres
  psql -w -q -c "create table t1 (i int, tag text)" -c "insert into t1 select g, 'row ' || g from generate_series(1, 500) g"
  psql -w -q -c "create table t2 (i int, tag text)" -c "insert into t2 select g, 'row ' || g from generate_series(1, 500) g"
  psql -w -q -c "checkpoint"
  P1=$(psql -w -tAq -c "select pg_relation_filepath('t1')")
  P2=$(psql -w -tAq -c "select pg_relation_filepath('t2')")
  pg_ctl -D pg -m fast stop > /dev/null
  python3 -c "f = open('pg/$P1', 'r+b'); f.seek(8000); f.write(b'X' * 16); f.close()"
  python3 -c "f = open('pg/$P2', 'r+b'); f.seek(8000); f.write(b'X' * 16); f.close()"
  pg_ctl -D pg -l pg.log -o "-p 5790 -k $T" start > /dev/null
  psql -w -tAq -c "set ignore_checksum_failure = on" -c "select sum(i) from t1" 2> /dev/null > ignored.txt
  psql -w -tAq -c "set zero_damaged_pages = on" -c "select count(*) from t2" 2> /dev/null > zeroed.txt
  grep -o 'zeroing out page' pg.log | head -1 > warned.txt
  pg_ctl -D pg -m fast restart -l pg.log -o "-p 5790 -k $T" > /dev/null 2>&1
  psql -w -c "select count(*) from t2" > /dev/null 2>&1; echo "$?" > again.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cc-repair
title: "The hole you can describe"
goal: |
  In this folder, build a cluster on port 5791 with autovacuum off and a log prefix of nothing. Make a table of 500 rows written as the number and the text row followed by the number, checkpoint, stop the cluster, write sixteen bytes over offset 8000 of the table's file, and start it again. Then rewrite the table so that what can be read is kept and the damaged file is left behind, and write four files.

  1. `rows.txt` -- how many rows the table holds after the rewrite, the number only.
  2. `moved.txt` -- the word same if the table's file path is the one it had before the rewrite, and the word different if it is not.
  3. `bad.txt` -- the number of bad checksums the offline check reports after the rewrite.
  4. `survived.txt` -- how many rows the table holds after the cluster has been started again, the number only.
folder: /home/learner/lab/cc-lab/repair
setup: |
  mkdir -p /home/learner/lab/cc-lab/repair
  rm -f /home/learner/lab/cc-lab/repair/rows.txt /home/learner/lab/cc-lab/repair/moved.txt /home/learner/lab/cc-lab/repair/bad.txt /home/learner/lab/cc-lab/repair/survived.txt
  if [ -f /home/learner/lab/cc-lab/repair/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/cc-lab/repair/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'Reading past the damaged page needs zero_damaged_pages on in the session doing the rewrite.'
  - 'vacuum full copies every row it can read into a new file, and it will not run inside a transaction block, so give it its own -c flag.'
  - 'Take the file path before the rewrite and again afterwards, and compare the two strings in the shell.'
  - 'The offline check needs the cluster stopped, and its report has a line naming the count.'
checks:
  - name: what was saved
    run: cd /home/learner/lab/cc-lab/repair && test -s rows.txt && cat rows.txt
    expect: |
      315
  - name: the file it lives in now
    run: cd /home/learner/lab/cc-lab/repair && test -s moved.txt && cat moved.txt
    expect: |
      different
  - name: and the cluster is clean
    run: cd /home/learner/lab/cc-lab/repair && test -s bad.txt && cat bad.txt
    expect: |
      0
  - name: still there after a restart
    run: cd /home/learner/lab/cc-lab/repair && test -s survived.txt && cat survived.txt
    expect: |
      315
timeout: 300
solution: |
  cd /home/learner/lab/cc-lab/repair
  rm -f rows.txt moved.txt bad.txt survived.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cc-lab/repair
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5791 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5791 PGDATABASE=postgres
  psql -w -q -c "create table t (i int, tag text)" -c "insert into t select g, 'row ' || g from generate_series(1, 500) g"
  psql -w -q -c "checkpoint"
  P=$(psql -w -tAq -c "select pg_relation_filepath('t')")
  pg_ctl -D pg -m fast stop > /dev/null
  python3 -c "f = open('pg/$P', 'r+b'); f.seek(8000); f.write(b'X' * 16); f.close()"
  pg_ctl -D pg -l pg.log -o "-p 5791 -k $T" start > /dev/null
  psql -w -q -c "set zero_damaged_pages = on" -c "vacuum full t" 2> /dev/null
  psql -w -tAq -c "select count(*) from t" > rows.txt
  Q=$(psql -w -tAq -c "select pg_relation_filepath('t')")
  if [ "$P" = "$Q" ]; then echo "same" > moved.txt; else echo "different" > moved.txt; fi
  pg_ctl -D pg -m fast restart -l pg.log -o "-p 5791 -k $T" > /dev/null 2>&1
  psql -w -tAq -c "select count(*) from t" > survived.txt
  pg_ctl -D pg -m fast stop > /dev/null
  pg_checksums --check -D pg > check.out 2>&1
  awk '/Bad checksums/ {print $3}' check.out > bad.txt
```
