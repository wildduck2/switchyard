---
id: what-logical-decoding-is
title: "What logical decoding is"
summary: "Read one write-ahead log twice over, once as the bytes a standby replays and once as the row changes a decoder produces, then find out what a logical slot stops the server from throwing away."
minutes: 55
objectives:
  - "Compare one insert's WAL records at both log levels and name what the logical level actually adds"
  - "Say what makes a slot logical rather than physical, and meet the refusal at the wrong log level"
  - "Read a decoded change stream, and explain why a rollback and a CREATE TABLE both produce no row changes"
  - "Prove that a slot holds a WAL segment on disk and a dead row in the catalog, and watch both go when it is dropped"
  - "Compare the arrangement with MySQL's binary log and with a SQLite changeset"
---

The module before this one shipped the write-ahead log somewhere else. A standby received the bytes and replayed them, and what came out the far end was the same cluster again. The last two lessons of it shipped rows instead, and the thing that made that possible was never explained. This module explains it.

Logical decoding is the server reading its own write-ahead log and turning it back into inserts, updates and deletes. The log was not written for that. It was written so that recovery can put pages back the way they were, which is why a WAL record says things like page 1 of this file now holds these bytes at this offset. Getting from there to the sentence a row was inserted into public.orders with these column values is work, and the whole of this module is about that work, what it costs, and the one object that makes it survive a disconnection.

The lab is two ordinary clusters under /home/learner/lab/ld, built by the same initdb with the same schema, and differing in one setting. The one on port 5981 is at the logical log level. The one on 5982 is at the replica level, which is what a physical standby needs and what this module cannot use. Later there is a MySQL server on 3307 with a binary log of its own, and a SQLite file where the same idea is three dot commands.

## Two readings of one log

Start with the setting that the whole module depends on, read from both clusters.

```console runnable
$ for P in 5981 5982; do psql -w -p $P -d shop -c "show wal_level"; done
 wal_level 
-----------
 logical
(1 row)

 wal_level 
-----------
 replica
(1 row)
```

Five settings matter here and two of them will not come back until lesson seven.

```console runnable
$ psql -w -p 5981 -d shop -c "select name, setting, unit, context from pg_settings where name in ('wal_level','logical_decoding_work_mem','max_replication_slots','max_slot_wal_keep_size','wal_keep_size') order by name"
           name            | setting | unit |  context   
---------------------------+---------+------+------------
 logical_decoding_work_mem | 65536   | kB   | user
 max_replication_slots     | 10      |      | postmaster
 max_slot_wal_keep_size    | -1      | MB   | sighup
 wal_keep_size             | 0       | MB   | sighup
 wal_level                 | logical |      | postmaster
(5 rows)
```

The log level is a postmaster setting, which means a restart, and it is the only restart in this module. The slot count is a postmaster setting too. The work memory is a user setting, which is unusual and useful, because it means a session reading changes can decide for itself how much memory the decoder gets. The two keep settings are how much log the server will hold on to, and the minus one in the slot one means without limit, which is the default and the subject of the last lesson in this module.

Both clusters can describe their own log, with a supplied module that reads WAL files and prints a row per record.

```console runnable
$ for P in 5981 5982; do psql -w -p $P -d shop -c "create extension pg_walinspect"; done
CREATE EXTENSION
CREATE EXTENSION
```

Now an insert on the logical cluster, with the log position noted either side of it.

```console runnable
$ P1=$(psql -w -p 5981 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -p 5981 -d shop -c "insert into orders (amount, pad) values (42, 'probe')"
INSERT 0 1
```

```console runnable
$ P2=$(psql -w -p 5981 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -p 5981 -d shop -c "select resource_manager, record_type, count(*) as n from pg_get_wal_records_info('$P1', '$P2') where resource_manager <> 'Standby' group by 1, 2 order by 1, 2"
 resource_manager |   record_type   | n 
------------------+-----------------+---
 Btree            | INSERT_LEAF     | 1
 Heap             | INSERT          | 1
 Heap2            | PRUNE_ON_ACCESS | 1
 Transaction      | COMMIT          | 1
(4 rows)
```

Four records for one row. The heap record is the row itself. The btree record is its index entry. The prune record is routine page maintenance that the insert triggered on its way in. The commit record is the transaction ending, and it is the only one of the four that says anything about a transaction at all.

The same insert on the cluster at the replica level writes the same four records.

```console runnable
$ R1=$(psql -w -p 5982 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -p 5982 -d shop -c "insert into orders (amount, pad) values (42, 'probe')"
INSERT 0 1
```

```console runnable
$ R2=$(psql -w -p 5982 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -p 5982 -d shop -c "select resource_manager, record_type, count(*) as n from pg_get_wal_records_info('$R1', '$R2') where resource_manager <> 'Standby' group by 1, 2 order by 1, 2"
 resource_manager |   record_type   | n 
------------------+-----------------+---
 Btree            | INSERT_LEAF     | 1
 Heap             | INSERT          | 1
 Heap2            | PRUNE_ON_ACCESS | 1
 Transaction      | COMMIT          | 1
(4 rows)
```

That is the first thing worth being precise about. The logical log level does not change what an ordinary insert writes. Both clusters wrote a heap insert, an index insert, a prune and a commit, and a standby replaying either of them would do the same work. The difference between the two levels is not in this transaction.

It is worth looking at the heap record itself, because it is the thing a decoder has to read.

```console runnable
$ psql -w -p 5981 -d shop -c "select record_type, record_length, block_ref from pg_get_wal_records_info('$P1', '$P2') where resource_manager = 'Heap'"
 record_type | record_length |                    block_ref                    
-------------+---------------+-------------------------------------------------
 INSERT      |            74 | blkref #0: rel 1663/16384/16387 fork main blk 1
(1 row)
```

Seventy four bytes, a block reference naming a tablespace, a database and a relation by number, and a block number. There is no table name in it, no column names, and no types. The relation is an integer. That is the gap logical decoding has to close, and it closes it by reading the catalog, which is why the next section exists.

## What the logical level actually adds

A decoder reading that heap record has to answer a question recovery never asks, which is what the table looked like when the row was written. Recovery does not care. It is putting bytes back on a page and the page knows its own shape. A decoder has to produce column names and types, and those live in the catalog, and the catalog is a set of ordinary tables that anybody can change.

So the extra cost of the logical level falls on transactions that change the catalog. Here is one on the logical cluster, creating a table and writing a row to it in the same transaction.

```console runnable
$ C1=$(psql -w -p 5981 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -p 5981 -d shop -c "begin; create table cat_demo (id int); insert into cat_demo values (1); commit"
BEGIN
CREATE TABLE
INSERT 0 1
COMMIT
```

```console runnable
$ C2=$(psql -w -p 5981 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -p 5981 -d shop -c "select resource_manager, record_type, count(*) as n from pg_get_wal_records_info('$C1', '$C2') where record_type in ('NEW_CID', 'INVALIDATION', 'COMMIT') group by 1, 2 order by 1, 2"
 resource_manager | record_type  | n  
------------------+--------------+----
 Heap2            | NEW_CID      | 13
 Transaction      | COMMIT       |  1
 Transaction      | INVALIDATION |  1
(3 rows)
```

Thirteen records of a type that did not appear in the insert, and one more beside the commit. A new command id record is the server writing down, for each catalog row the transaction touched, which command inside the transaction created that version of it. That is what lets a decoder look at the catalog as it stood in the middle of somebody else's transaction, which is exactly what it has to do to decode the insert that happened after the table was created. The invalidation record is the list of cache entries the commit makes stale, written into the log so that a decoder can throw away the same cached catalog information a backend would have.

The same transaction on the cluster at the replica level writes neither.

```console runnable
$ D1=$(psql -w -p 5982 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -p 5982 -d shop -c "begin; create table cat_demo (id int); insert into cat_demo values (1); commit"
```

```console runnable
$ D2=$(psql -w -p 5982 -d shop -tAc "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -p 5982 -d shop -c "select resource_manager, record_type, count(*) as n from pg_get_wal_records_info('$D1', '$D2') where record_type in ('NEW_CID', 'INVALIDATION', 'COMMIT') group by 1, 2 order by 1, 2"
 resource_manager | record_type | n 
------------------+-------------+---
 Transaction      | COMMIT      | 1
(1 row)
```

That is the price of the logical level stated exactly. It is not paid by inserts, updates or deletes into ordinary tables. It is paid by every transaction that touches the catalog, which means data definition, and it is paid whether or not any slot exists to read it. A server at the logical level with no slots at all is still writing new command id records for every CREATE TABLE anybody runs.

The other half of the price is not visible in this lab and is worth stating anyway. At the logical level an update or a delete on a table whose replica identity is the whole row writes the whole old row as well as the new one, because a decoder has to be able to say which row changed. That is a property of the table rather than of the cluster, it is set with ALTER TABLE, and the lessons on [[replication]] measured it.

## What makes a slot logical

The log having what a decoder needs is not enough. Decoding also needs somewhere to record how far a consumer has got, and that is a slot. Lesson three of the previous module created slots for standbys. The ones in this module are a different kind, and the difference is visible from the first refusal.

```console runnable
$ psql -w -p 5982 -d shop -c "select pg_create_logical_replication_slot('nope', 'test_decoding')"
ERROR:  logical decoding requires "wal_level" >= "logical"
```

That is the cluster at the replica level saying no, and it is the error you will see on a real server whose log level somebody never changed. A physical slot on the same cluster is created without complaint.

```console runnable
$ psql -w -p 5982 -d shop -c "select slot_name from pg_create_physical_replication_slot('phys')"
 slot_name 
-----------
 phys
(1 row)
```

```console runnable
$ psql -w -p 5982 -d shop -c "select slot_name, slot_type, database is null as no_database, plugin is null as no_plugin from pg_replication_slots"
 slot_name | slot_type | no_database | no_plugin 
-----------+-----------+-------------+-----------
 phys      | physical  | t           | t
(1 row)
```

Those two columns are the whole of the difference. A physical slot has no database and no output plugin. It is a position in the log and nothing more, and a standby streaming from it gets records, not rows. A logical slot has both, and the plugin is a shared library the server loads.

```console runnable
$ ls -1 /usr/lib/postgresql/18/lib | grep -E 'decoding|pgoutput'
pgoutput.so
test_decoding.so
```

Two of them ship with the server. The one named after output is what logical replication uses, and it speaks a binary protocol meant for a Postgres subscriber. The one named after decoding is the one this module uses, because its output is text a person can read. Lesson four compares them properly.

Now a logical slot on the cluster that can have one.

```console runnable
$ psql -w -p 5981 -d shop -c "select slot_name from pg_create_logical_replication_slot('audit_slot', 'test_decoding')"
 slot_name  
------------
 audit_slot
(1 row)
```

```console runnable
$ psql -w -x -p 5981 -d shop -c "select slot_name, plugin, slot_type, database, temporary, active, two_phase, failover, restart_lsn is not null as has_restart_lsn, confirmed_flush_lsn is not null as has_confirmed_flush, catalog_xmin is not null as has_catalog_xmin, wal_status from pg_replication_slots"
-[ RECORD 1 ]-------+--------------
slot_name           | audit_slot
plugin              | test_decoding
slot_type           | logical
database            | shop
temporary           | f
active              | f
two_phase           | f
failover            | f
has_restart_lsn     | t
has_confirmed_flush | t
has_catalog_xmin    | t
wal_status          | reserved
```

Twelve columns, and almost everything in this module is in them. The plugin and the database are what the last section was about. The temporary flag decides whether the slot dies with the session that made it. The active flag says whether anybody is reading it, and it is false here because nothing is. The two phase and failover flags belong to later lessons. The last four are the ones to learn now.

A restart position is the oldest log position the decoder might still need to read, and it is the reason the server will not delete that part of the log. A confirmed flush position is how far the consumer has said it is finished with. A catalog cutoff is the oldest transaction whose catalog rows the decoder might still need, and it is the reason the server will not vacuum those rows away. The status column summarises the first of those three as one word, and reserved means the log the slot needs is still where it should be.

Three positions, two of which hold something back. The last two sections of this lesson are about exactly what.

## What the decoder produces

Three statements against a table with a primary key, one of each kind.

```console runnable
$ psql -w -p 5981 -d shop -c "insert into audit values (2, 'first')"
INSERT 0 1
```

```console runnable
$ psql -w -p 5981 -d shop -c "update audit set note = 'changed' where id = 2"
UPDATE 1
```

```console runnable
$ psql -w -p 5981 -d shop -c "delete from audit where id = 2"
DELETE 1
```

Reading them back is a function call, and it returns three columns.

```console runnable
$ psql -w -p 5981 -d shop -c "select * from pg_logical_slot_peek_changes('audit_slot', null, null) limit 0"
 lsn | xid | data 
-----+-----+------
(0 rows)
```

A log position, a transaction number, and the plugin's output. The position is where that change sits in the log, and lesson six is about remembering it. The transaction number is which transaction the change belonged to. The data column is whatever the output plugin produced, which for this plugin is a line of text.

```console runnable
$ psql -w -p 5981 -d shop -c "select data from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0')"
                             data                              
---------------------------------------------------------------
 BEGIN
 table public.audit: INSERT: id[bigint]:2 note[text]:'first'
 COMMIT
 BEGIN
 table public.audit: UPDATE: id[bigint]:2 note[text]:'changed'
 COMMIT
 BEGIN
 table public.audit: DELETE: id[bigint]:2
 COMMIT
(9 rows)
```

Nine rows for three statements. Each transaction is wrapped in a begin and a commit, and the three row changes are in the middle, one line each. The insert carries every column with its type. The update carries the new row. The delete carries the key and nothing else, because the key is all the identity this table has and a delete has no new values to report.

Those three lines are the whole claim of logical decoding. Nothing in the write-ahead log says public.audit, or bigint, or note. The decoder got all of that from the catalog, using the records the previous section was about, and what came out is a sentence another database could apply.

Reading is not consuming. The function used above only looks.

```console runnable
$ psql -w -p 5981 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0')"
9
```

```console runnable
$ psql -w -p 5981 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('audit_slot', null, null, 'include-xids', '0')"
9
```

```console runnable
$ psql -w -p 5981 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0')"
0
```

The first two calls returned the same nine rows. The third returned nothing, because the middle one was the consuming form, which moves the slot's confirmed position past what it returned. That difference is the subject of the next lesson, along with everything else the function takes. For this lesson all that matters is that a slot remembers, and that reading changes twice is a decision you make rather than a mistake you can avoid.

## Committed transactions only, in commit order

The log is not written in commit order. A transaction that runs for a minute writes records all the way through that minute, interleaved with every other transaction's records, and the commit record arrives at the end. A consumer of row changes cannot be given them in that order, because it would be applying changes that might still be rolled back.

So the decoder does not hand anything over until a commit record arrives. Everything a transaction wrote is held in memory, in commit order, and released as one unit. That machinery is called the reorder buffer, and three experiments are enough to see it from the outside.

The first is a transaction that is rolled back.

```console runnable
$ psql -w -p 5981 -d shop -c "begin" -c "insert into audit values (9, 'rolled back')" -c "rollback"
BEGIN
INSERT 0 1
ROLLBACK
```

The second is data definition, which this slot has no table to report.

```console runnable
$ psql -w -p 5981 -d shop -c "create table shelf (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -p 5981 -d shop -c "select data from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0')"
  data  
--------
 BEGIN
 COMMIT
(2 rows)
```

Two rows. One empty transaction, with a begin and a commit and nothing between them. The rollback produced nothing at all, not even that. An aborted transaction never reaches a consumer, which is the guarantee the reorder buffer exists to give, and it costs nothing to get because the decoder was waiting for a commit record that never came.

The CREATE TABLE produced the empty transaction. It wrote plenty to the log, including the thirteen catalog records from earlier in this lesson, and none of it is a change to a published row, so the decoder reports a transaction that did nothing. The plugin has an option for hiding those.

```console runnable
$ psql -w -p 5981 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
0
```

That is the second thing to carry out of this lesson after the one about the log level. Logical decoding does not replicate data definition. A CREATE TABLE, an ALTER TABLE and a DROP TABLE all decode to nothing, and the reason the previous module had a whole section on a subscriber that stopped dead when a column appeared is this sentence.

Now commit order, which needs two sessions at once. The first writes a row and then sits in its transaction for five seconds.

```console runnable
$ printf '%s\n' "begin;" "insert into audit values (20, 'this one began first');" "select pg_sleep(5);" "commit;" > long.sql
```

```console runnable
$ cat long.sql
begin;
insert into audit values (20, 'this one began first');
select pg_sleep(5);
commit;
```

Run it in the background and write a second row from the foreground while it is still sleeping.

```console runnable
$ psql -w -q -p 5981 -d shop -f long.sql > long.out 2>&1 < /dev/null &
```

```console runnable
$ sleep 2
```

```console runnable
$ psql -w -p 5981 -d shop -c "insert into audit values (21, 'this one committed first')"
INSERT 0 1
```

The second row was written second and committed first. Read the slot while the first transaction is still open.

```console runnable
$ psql -w -p 5981 -d shop -c "select data from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
                                      data                                       
---------------------------------------------------------------------------------
 BEGIN
 table public.audit: INSERT: id[bigint]:21 note[text]:'this one committed first'
 COMMIT
(3 rows)
```

One transaction, and it is the one that started later. The row the background session wrote two seconds before this reading is not in the slot, not in a pending state, and not visible in any form. As far as a consumer is concerned it does not exist.

Wait for the background session to commit and read again.

```console runnable
$ wait
```

```console runnable
$ psql -w -p 5981 -d shop -c "select data from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
                                      data                                       
---------------------------------------------------------------------------------
 BEGIN
 table public.audit: INSERT: id[bigint]:21 note[text]:'this one committed first'
 COMMIT
 BEGIN
 table public.audit: INSERT: id[bigint]:20 note[text]:'this one began first'
 COMMIT
(6 rows)
```

Now both, in the order they committed rather than the order they began. That is the order every consumer of a logical slot sees, and it is the reason the position recorded against a transaction is the position of its commit rather than of its first change.

One more statement before moving on, because it is the one row change people are surprised to find here.

```console runnable
$ psql -w -p 5981 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('audit_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
6
```

```console runnable
$ psql -w -q -p 5981 -d shop -c "truncate table shelf"
```

```console runnable
$ psql -w -p 5981 -d shop -c "select data from pg_logical_slot_get_changes('audit_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
                   data                   
------------------------------------------
 BEGIN
 table public.shelf: TRUNCATE: (no-flags)
 COMMIT
(3 rows)
```

A truncate is decoded. It is not a row change, it names no row, and it arrives all the same, because a consumer that was not told would be left holding a copy of a table that has just been emptied.

## One database, not a cluster

A physical standby is a copy of a cluster. A logical slot is not. The database column read earlier is not decoration.

```console runnable
$ psql -w -p 5981 -d other -c "insert into elsewhere values (1, 'written in the other database')"
INSERT 0 1
```

```console runnable
$ psql -w -p 5981 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('audit_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
0
```

The write happened on the same server, through the same postmaster, into the same log. The slot saw nothing, because decoding filters by database and this slot belongs to another one. A cluster with five databases needs five slots to cover them, and there is no form of this that covers all of them at once.

The slot is not even readable from the wrong place.

```console runnable
$ psql -w -p 5981 -d other -c "select count(*) from pg_logical_slot_peek_changes('audit_slot', null, null)"
ERROR:  replication slot "audit_slot" was not created in this database
```

That error is the one to recognise when a consumer that worked yesterday starts failing. Nothing about the slot changed. Somebody changed the database in the connection string.

## What a slot holds back, part one, the log

Everything up to here has been about what comes out of a slot. The rest of this lesson is about what a slot does to the server it lives on while nobody is reading it, because that is the part that wakes people up at night.

Leave one change in the slot and do not consume it.

```console runnable
$ psql -w -p 5981 -d shop -c "insert into audit values (31, 'pending')"
INSERT 0 1
```

Now write enough to move the log along by a few segments, force a segment boundary, and checkpoint so the server has every opportunity to clean up.

```console runnable
$ psql -w -q -p 5981 -d shop -c "insert into orders (amount, pad) select 10, repeat('z', 60) from generate_series(1, 150000)"
```

```console runnable
$ psql -w -p 5981 -d shop -c "select pg_walfile_name(pg_switch_wal()) is not null as switched"
 switched 
----------
 t
(1 row)
```

```console runnable
$ psql -w -p 5981 -d shop -c "checkpoint"
CHECKPOINT
```

The restart position is now in an older segment than the one being written.

```console runnable
$ psql -w -p 5981 -d shop -c "select pg_walfile_name(restart_lsn) = pg_walfile_name(pg_current_wal_lsn()) as same_segment, wal_status from pg_replication_slots where slot_name = 'audit_slot'"
 same_segment | wal_status 
--------------+------------
 f            | reserved
(1 row)
```

And that older segment is still on disk, where a checkpoint would otherwise have recycled it.

```console runnable
$ RF=$(psql -w -p 5981 -d shop -tAc "select pg_walfile_name(restart_lsn) from pg_replication_slots where slot_name = 'audit_slot'")
```

```console runnable
$ test -f p1/pg_wal/$RF; echo "exit $?"
exit 0
```

That is the first thing a slot holds back. Its restart position names the oldest segment the decoder might need to read, and the server will not remove any segment from that point on. It is the same mechanism a physical slot uses for a standby, and the reason the lessons on [[durability-and-recovery]] insisted that a WAL directory growing without bound is almost always something holding a position in it.

Consume the pending change and let the server clean up again.

```console runnable
$ psql -w -p 5981 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('audit_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
150005
```

```console runnable
$ psql -w -p 5981 -d shop -c "checkpoint"
CHECKPOINT
```

```console runnable
$ psql -w -p 5981 -d shop -c "select pg_walfile_name(restart_lsn) = pg_walfile_name(pg_current_wal_lsn()) as same_segment, wal_status from pg_replication_slots where slot_name = 'audit_slot'"
 same_segment | wal_status 
--------------+------------
 t            | reserved
(1 row)
```

A hundred and fifty thousand of those rows came out as row changes, and the restart position is back in the segment the server is writing. The slot is no longer asking for anything old, so the next checkpoint is free to recycle everything behind it.

A slot nobody reads is a slot whose restart position never moves. The last lesson in this module is a disk that filled up for exactly this reason, and the two settings that put a limit on it were in the first table in this lesson.

## What a slot holds back, part two, the catalog

The other position is more interesting, because the thing it holds back is not the log at all.

Leave another change pending, and then churn the catalog, creating and dropping forty tables so that there are forty dead rows in the table that describes tables.

```console runnable
$ psql -w -p 5981 -d shop -c "insert into audit values (32, 'pending again')"
INSERT 0 1
```

```console runnable
$ psql -w -q -p 5981 -d shop -c "do 'begin for i in 1..40 loop execute format(''create table junk_%s (id int)'', i); execute format(''drop table junk_%s'', i); end loop; end'"
```

Vacuum that catalog table and read what it says about itself.

```console runnable
$ psql -w -p 5981 -d shop -c "vacuum (verbose) pg_class" > vac1.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -o '[0-9]* are dead but not yet removable' vac1.txt
40 are dead but not yet removable
```

Forty dead rows that vacuum found, looked at, and left alone. The reason is in the same report, on the line that names the cutoff it was willing to remove below.

```console runnable
$ C3=$(grep -o 'removable cutoff: [0-9]*' vac1.txt | tr -dc '0-9')
```

```console runnable
$ psql -w -p 5981 -d shop -tAc "select $C3 = catalog_xmin::text::bigint as vacuum_stopped_at_the_slot from pg_replication_slots where slot_name = 'audit_slot'"
t
```

That is as precise as this gets. The cutoff vacuum used on a catalog table is the slot's catalog position, to the number. The slot might still have to decode a transaction from before that point, decoding means reading the catalog as it stood then, and a vacuum that removed those rows would leave the decoder unable to say what a table looked like. So vacuum stops where the slot says to stop, on every catalog table, in every database, for as long as the slot exists.

Drop the slot and ask the same question again.

```console runnable
$ psql -w -p 5981 -d shop -c "select pg_drop_replication_slot('audit_slot')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -w -p 5981 -d shop -c "vacuum (verbose) pg_class" > vac2.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -o '[0-9]* are dead but not yet removable' vac2.txt
0 are dead but not yet removable
```

```console runnable
$ C4=$(grep -o 'removable cutoff: [0-9]*' vac2.txt | tr -dc '0-9')
```

```console runnable
$ psql -w -p 5981 -d shop -tAc "select $C4 > $C3 as cutoff_moved_forward"
t
```

```console runnable
$ psql -w -p 5981 -d shop -c "select count(*) as slots from pg_replication_slots"
 slots 
-------
     0
(1 row)
```

Zero. The same forty rows, the same vacuum, one fewer slot, and the cutoff moved far enough forward to cover them. Nothing else changed.

This is the failure that is hard to diagnose from the symptoms. A catalog table bloats, autovacuum runs on it constantly and reclaims nothing, queries that read the catalog get slower, and the cause is an object in a different database that nobody has looked at for a month. The lessons on [[mvcc-and-vacuum]] named the general shape of it, which is that something old is holding a cutoff. A logical slot is the one kind of something old that survives a restart, because it is written to disk on purpose.

## The reorder buffer, and what it spills

Holding a whole transaction in memory until it commits raises the obvious question, which is what happens to a transaction that does not fit. The answer is that it goes to disk, and the server counts it when it does.

Start with a fresh slot and the counters it comes with.

```console runnable
$ psql -w -p 5981 -d shop -c "select slot_name from pg_create_logical_replication_slot('spill_slot', 'test_decoding')"
 slot_name  
------------
 spill_slot
(1 row)
```

```console runnable
$ psql -w -x -p 5981 -d shop -c "select * from pg_stat_replication_slots"
-[ RECORD 1 ]+-----------
slot_name    | spill_slot
spill_txns   | 0
spill_count  | 0
spill_bytes  | 0
stream_txns  | 0
stream_count | 0
stream_bytes | 0
total_txns   | 0
total_bytes  | 0
stats_reset  | 
```

Nine columns and a reset time, all empty, because nothing has been decoded through this slot yet. The spill columns are the ones this section is about. The stream columns belong to lesson five. The totals are every transaction and every byte this slot has decoded since the last reset.

The memory the buffer is allowed is one setting, and its default is generous.

```console runnable
$ psql -w -p 5981 -d shop -c "show logical_decoding_work_mem"
 logical_decoding_work_mem 
---------------------------
 64MB
(1 row)
```

Sixty four megabytes, per decoding session rather than per server, and it is a user setting, so a session can lower it. Write one transaction too large for a much smaller limit, and decode it with that limit in place.

```console runnable
$ psql -w -q -p 5981 -d shop -c "insert into audit select g, 'bulk' from generate_series(1000, 60000) g"
```

```console runnable
$ psql -w -p 5981 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select count(*) from pg_logical_slot_get_changes('spill_slot', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')"
SET
 count 
-------
 59003
(1 row)
```

Sixty thousand rows out of one transaction, through a decoder allowed sixty four kilobytes of memory. The difference went to files on disk, and the counters say so.

```console runnable
$ psql -w -p 5981 -d shop -c "select slot_name, spill_txns, spill_count > 0 as spilled, spill_bytes > 0 as spill_bytes_nonzero, total_txns, total_bytes > 0 as bytes_nonzero from pg_stat_replication_slots"
 slot_name  | spill_txns | spilled | spill_bytes_nonzero | total_txns | bytes_nonzero 
------------+------------+---------+---------------------+------------+---------------
 spill_slot |          1 | t       | t                   |          1 | t
(1 row)
```

One transaction spilled, a non zero number of spill events, a non zero number of bytes written, and one transaction decoded in total. Those three spill numbers are the monitoring query worth keeping from this lesson. A slot whose spill count climbs steadily is a slot whose consumer is being fed from disk, and the fix is either a larger limit or smaller transactions, which in practice means smaller batches in the application.

The counters are per slot and they can be reset.

```console runnable
$ psql -w -p 5981 -d shop -c "select pg_stat_reset_replication_slot('spill_slot')"
 pg_stat_reset_replication_slot 
--------------------------------
 
(1 row)
```

```console runnable
$ psql -w -p 5981 -d shop -c "select spill_txns, total_txns from pg_stat_replication_slots"
 spill_txns | total_txns 
------------+------------
          0 |          0
(1 row)
```

A reset is the only way to get a before and after reading, because these counters have no timestamps of their own. The reset time column in the view is how you tell whether a zero means nothing happened or somebody cleared it a minute ago.

## The same job in MySQL

MySQL does not have logical decoding, and the reason is that it does not need any. Its log is already row changes. There is no second log of pages, there is nothing to decode, and the questions that take this whole lesson to answer in Postgres have one word answers there. What MySQL has instead is a different set of problems, and they are the ones this section is for.

A lab server with a binary log, on its own port, with nothing else on it.

```console runnable
$ MY=/home/learner/lab/ld/my
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=$MY/d1 --user=learner > $MY/init.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=$MY/d1 --port=3307 --socket=$MY/s1.sock --mysqlx=0 --pid-file=$MY/s1.pid --log-error=$MY/s1.err --server-id=1 --log-bin=$MY/binlog --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do if mysqladmin -h 127.0.0.1 -P 3307 -u root --protocol=TCP ping > /dev/null 2>&1; then break; fi; sleep 1; done
```

Four settings describe the whole arrangement.

```console runnable
$ mysql -h 127.0.0.1 -P 3307 -u root --protocol=TCP -t -e "select @@log_bin as log_bin, @@binlog_format as format, @@binlog_row_image as row_image, @@binlog_rows_query_log_events as query_events"
+---------+--------+-----------+--------------+
| log_bin | format | row_image | query_events |
+---------+--------+-----------+--------------+
|       1 | ROW    | FULL      |            0 |
+---------+--------+-----------+--------------+
```

The log is on, which has been the default since 8.0. The format is rows, which means the log records the rows that changed rather than the statements that changed them. The row image is full, which means every column of them. The last one is off, which means the statement that caused the change is not in the log at all. Taken together, that is a log whose entire content is row changes, written by default, on every server, whether or not anybody has ever connected a replica.

Create a table and make three changes to one row.

```console runnable
$ mysql -h 127.0.0.1 -P 3307 -u root --protocol=TCP -e "create database shop; create table shop.orders (id bigint primary key, amount decimal(10,2))"
```

```console runnable
$ mysql -h 127.0.0.1 -P 3307 -u root --protocol=TCP shop -e "insert into orders values (1, 25.00); update orders set amount = 30.00 where id = 1; delete from orders where id = 1"
```

Then a transaction that is rolled back, so that the comparison with the Postgres half of this lesson is exact.

```console runnable
$ mysql -h 127.0.0.1 -P 3307 -u root --protocol=TCP shop -e "start transaction; insert into orders values (9, 7.00); rollback"
```

```console runnable
$ mysql -h 127.0.0.1 -P 3307 -u root --protocol=TCP shop -t -e "select count(*) as rows_now from orders"
+----------+
| rows_now |
+----------+
|        0 |
+----------+
```

Now read the log back, with the tool that prints row changes in a readable form.

```console runnable
$ mysqlbinlog --verbose $MY/binlog.000001 | grep '^###'
### INSERT INTO `shop`.`orders`
### SET
###   @1=1
###   @2=25.00
### UPDATE `shop`.`orders`
### WHERE
###   @1=1
###   @2=25.00
### SET
###   @1=1
###   @2=30.00
### DELETE FROM `shop`.`orders`
### WHERE
###   @1=1
###   @2=30.00
```

That is the thing Postgres builds a decoder to produce, sitting in a file, written by the server as it worked. The insert carries the new values. The update carries the old row and then the new row, which is more than the Postgres decoder gave for an update, and the reason is the row image setting rather than anything deeper. The delete carries the old row.

The rolled back transaction is not there.

```console runnable
$ mysqlbinlog --verbose $MY/binlog.000001 | grep -c '@1=9'
0
```

That is the same guarantee the reorder buffer gives, reached differently. MySQL buffers a transaction's row events in a per session cache and writes them to the binary log at commit, so a rollback throws away the cache and the log never hears about it.

Data definition is where the two engines part company completely.

```console runnable
$ mysqlbinlog $MY/binlog.000001 | grep -i 'CREATE TABLE shop.orders'
create table shop.orders (id bigint primary key, amount decimal(10,2))
```

The statement is in the log, verbatim, as the text somebody typed. MySQL replication ships data definition because its log carries statements for data definition and rows for data, and a replica runs the statement. That is why a column added on a MySQL source appears on its replicas by itself and a column added on a Postgres publisher stops a subscription dead. One engine is shipping an instruction and the other is shipping the result of one, and neither choice is free. A statement that is not deterministic replicates differently on the far side, and a result that cannot be applied stops the stream.

```console runnable
$ mysqladmin -h 127.0.0.1 -P 3307 -u root --protocol=TCP shutdown; echo "exit $?"
exit 0
```

The trade in one line. MySQL pays for its log on every server, whether anybody reads it or not, and gets a log that is already what a consumer wants. Postgres pays almost nothing on an ordinary insert, pays for catalog records on data definition at the logical level, and pays the decoding work at the moment somebody reads. The Postgres arrangement is cheaper when nobody is reading and more expensive when somebody is, and the slot is the price of the difference, because there has to be somewhere to say how far the reader got.

## And in SQLite

SQLite has a write-ahead log and it is a log of pages, exactly like the one at the start of this lesson, with no decoder anywhere. It also has something Postgres does not, which is a way of recording row changes directly while statements run, and the two together make the distinction this lesson is about visible in a few hundred bytes.

```console runnable
$ cd /home/learner/lab/ld/lite
```

```console runnable
$ printf '%s\n' "create table orders (id integer primary key, note text);" ".session open main s1" ".session s1 attach orders" "insert into orders values (1, 'marker-row-one');" "update orders set note = 'marker-row-two' where id = 1;" "insert into orders values (2, 'second row');" "delete from orders where id = 2;" ".session s1 isempty" ".session s1 changeset cs.bin" ".session s1 close" > do.sql
```

```console runnable
$ cat do.sql
create table orders (id integer primary key, note text);
.session open main s1
.session s1 attach orders
insert into orders values (1, 'marker-row-one');
update orders set note = 'marker-row-two' where id = 1;
insert into orders values (2, 'second row');
delete from orders where id = 2;
.session s1 isempty
.session s1 changeset cs.bin
.session s1 close
```

The first line creates a table. The two dot commands after it open a recorder on the database and tell it which table to watch. Then four statements, two against one row and two against another, and the recorder writes what it saw into a file.

```console runnable
$ sqlite3 s.db < do.sql; echo "exit $?"
session s1 isempty flag = 0
exit 0
```

```console runnable
$ wc -c cs.bin
38 cs.bin
```

Thirty eight bytes for four statements. Look at them.

```console runnable
$ od -c cs.bin
0000000   T 002 001  \0   o   r   d   e   r   s  \0 022  \0 001  \0  \0
0000020  \0  \0  \0  \0  \0 001 003 016   m   a   r   k   e   r   -   r
0000040   o   w   -   t   w   o
0000046
```

```console runnable
$ strings cs.bin
orders
marker-row-two
```

A table name, one operation byte, and one value. That is all of it, and the two things missing are the point.

The first missing thing is the second row. It was inserted and then deleted inside the recording, and what the recorder wrote down is nothing, because the net effect of those two statements on the table is nothing. The second missing thing is the first value of the first row. It was inserted as one string and updated to another, and what the recorder wrote down is one insert of the second string.

```console runnable
$ sqlite3 s.db "select id, note from orders"
1|marker-row-two
```

So this is not a stream of changes. It is the difference between two states, computed as it went, which SQLite calls a changeset. A Postgres logical slot would have given four lines for those four statements, in order, including the row that no longer exists. A changeset gives the shortest set of operations that turns the old database into the new one.

That difference matters more than it looks. A stream can be replayed on anything that will take the statements, and it can drive a queue, an audit trail, a search index, or anything else that cares what happened. A changeset can only be applied, and it can only tell you where things ended up. Every consumer in this module wants the first kind, which is why the rest of these lessons are about a slot and not about a diff.

The database file itself has neither.

```console runnable
$ strings s.db | grep -c 'marker-row-two'
1
```

```console runnable
$ strings s.db | grep -c -i 'update orders'
0
```

The row is in there, because the file holds pages and the page holds the row. The statement is not, and never was. A file full of rows cannot tell you how those rows got there, which is the whole reason a log exists and the whole reason this module reads one.

## What to remember

Logical decoding is the server reading its own write-ahead log and turning it back into inserts, updates and deletes. The log was written for recovery, which is why the work is not free and why a plugin has to say what the output looks like.

The logical log level adds nothing to an ordinary insert. Both levels wrote the same four records for the same row. What it adds is a new command id record for every catalog row a transaction changes, plus an invalidation record at commit, so data definition is what costs extra and it costs that whether or not any slot exists.

A physical slot has no database and no plugin. A logical slot has both, and the plugin is a shared library the server loads. Creating one at the replica log level is refused in a single line that names the setting.

A logical slot belongs to one database. A write in another database of the same cluster decodes to nothing at all, and reading the slot from the wrong database is an error rather than an empty result.

Nothing reaches a consumer until the transaction commits, and transactions arrive in commit order rather than the order they started. A rolled back transaction produces nothing, which is the guarantee the reorder buffer exists to give.

Data definition decodes to an empty transaction. A CREATE TABLE writes plenty to the log and not one row change, so no logical feed and no subscription has ever replicated a schema change by itself.

A truncate is decoded even though it names no row, because a consumer that was not told would be left holding a copy of a table that has just been emptied.

A slot holds back the log from its restart position, and that segment stays on disk through every checkpoint until the slot moves. It holds back vacuum on catalog tables at its catalog position, and vacuum's own cutoff on a catalog table is that number exactly.

Both of those stop the moment the slot is dropped. Forty dead catalog rows that vacuum had refused to touch were removable in the next run with nothing else changed.

A transaction too large for the decoder's work memory is written to disk, and the slot's own statistics count the transactions, the events and the bytes. A climbing spill count means a consumer is being fed from disk.

MySQL has no decoding step because its binary log is already row changes, written by default on every server whether anybody reads it or not. It ships data definition as the statement text, which is why a column added there appears on a replica by itself and the same change in Postgres stops a subscription.

A SQLite changeset is the net difference between two states, not a stream of changes. An insert followed by a delete leaves nothing in it. Every consumer in this module wants the stream.

```quiz
id: ld-q1
question: A colleague says that turning wal_level up to logical made their write-heavy application slower, and that the write path now does more work per insert. What does the evidence in this lesson say?
options:
  - text: An ordinary insert writes the same records at both levels, so the extra cost falls on transactions that change the catalog
    correct: true
    explain: The same insert on both clusters produced a heap insert, an index insert, a prune and a commit. The difference showed up only in a transaction that created a table, as thirteen new command id records and an invalidation.
  - text: Every insert writes an extra record at the logical level to identify the row
    why: Nothing extra was written. An insert carries the whole row already, so a decoder needs nothing more to describe it.
  - text: The cost is only paid once a slot exists
    why: The records are written by the transaction, not by a reader. A cluster at the logical level with no slots writes them anyway.
  - text: The cost is in the commit record, which grows at the logical level
    why: There was one commit record in both cases. The extra records were the catalog ones and a separate invalidation record.
```

```quiz
id: ld-q2
question: What is the practical difference between a physical slot and a logical slot, as the catalog reports it?
options:
  - text: A logical slot names a database and an output plugin, and a physical slot has neither
    correct: true
    explain: A physical slot is a position in the log. A logical slot has to know which database's catalog to read and which library turns records into output, so both columns are filled in.
  - text: A physical slot holds back the log and a logical slot does not
    why: Both hold the log from their restart position. A logical slot holds back the catalog as well, which is the extra thing it does.
  - text: A logical slot can only be created by a replication connection
    why: It was created here with an ordinary SQL function call on an ordinary connection.
  - text: A physical slot works at any log level and a logical slot needs a restart to create
    why: The log level needs a restart, but that is a setting rather than the slot. Creating a logical slot on a cluster already at the logical level takes no restart at all.
```

```quiz
id: ld-q3
question: A long transaction inserts a row and then stays open for a minute. A second session inserts a row and commits immediately. A consumer reading the slot during that minute sees what?
options:
  - text: Only the second row, because nothing is released until a transaction commits
    correct: true
    explain: The reading taken while the background transaction was still sleeping returned one transaction, and it was the one that started later. The other row was not visible in any form.
  - text: Both rows, with the first marked as uncommitted
    why: There is no such marking. A consumer is never shown a change it might have to take back.
  - text: Only the first row, because it was written first
    why: The order is commit order. The first row did not arrive until its transaction committed, a minute later.
  - text: Neither row, because one of the transactions is still open
    why: An open transaction holds back only its own changes. The second transaction committed and was decoded immediately.
```

```quiz
id: ld-q4
question: A team adds a column on the publisher, sees nothing arrive on the consumer, and concludes that decoding is broken. What is actually true?
options:
  - text: Data definition decodes to an empty transaction, so no schema change has ever travelled through a logical slot
    correct: true
    explain: The CREATE TABLE in this lesson produced a begin and a commit with nothing between them, and the plugin has an option that hides those entirely.
  - text: Schema changes travel but need a refresh on the consumer first
    why: A refresh is about which tables a subscription synchronizes. The change itself is never decoded, so there is nothing to refresh into.
  - text: The change travels only if the publication includes the table
    why: Publication membership decides which row changes are sent. A CREATE TABLE produces no row changes to include.
  - text: The change is in the log but the plugin dropped it
    why: The plugin is handed row changes, and there were none. What the log holds for a CREATE TABLE is catalog rows, which are a decoder's input rather than its output.
```

```quiz
id: ld-q5
question: A WAL directory has grown to many times its usual size and will not shrink after a manual checkpoint. Which reading names the cause?
options:
  - text: The oldest slot's restart position, and the segment it names, which is still on disk
    correct: true
    explain: The server will not remove any segment from a slot's restart position onwards. The segment named by that position was still present here after a checkpoint, and the directory only cleared once the slot's position moved.
  - text: The checkpoint interval, which must be too long
    why: A checkpoint ran and removed nothing. The limit was not when the cleanup happened but how far back it was allowed to go.
  - text: The keep size setting, which must be too high
    why: It was zero on this cluster. A slot holds log regardless of that setting unless the separate slot limit is set.
  - text: An open transaction, which holds its own log
    why: An open transaction holds its own records in memory and holds back vacuum. Log retention past a checkpoint is a slot or an archiver that is behind.
```

```quiz
id: ld-q6
question: A catalog table bloats, autovacuum runs on it repeatedly, and nothing is reclaimed. What does this lesson suggest you read, and what will it say?
options:
  - text: The catalog position of every logical slot, because vacuum's cutoff on a catalog table is that number
    correct: true
    explain: The cutoff printed by a verbose vacuum of the catalog table was equal to the slot's catalog position exactly, and forty dead rows it had refused to remove were removable in the next run once the slot was dropped.
  - text: The oldest open transaction, because only a transaction can hold a cutoff
    why: A transaction can, and so can a slot, and a slot survives a restart. That is what makes it the harder one to find.
  - text: The table's own autovacuum settings, which must be disabled for catalog tables
    why: Autovacuum was running. It was running and finding nothing it was allowed to remove, which is a different problem from not running.
  - text: The number of relations, because a catalog table cannot be vacuumed below a certain size
    why: There is no such floor. The same vacuum on the same table removed the rows once the slot was gone.
```

```quiz
id: ld-q7
question: A consumer is reading a feed and the slot's spill count rises every day. What is happening and what are the two fixes?
options:
  - text: Transactions are too large for the decoder's work memory and are being written to disk, so raise the memory or make the transactions smaller
    correct: true
    explain: The reorder buffer holds a whole transaction until it commits. Sixty thousand rows decoded through a sixty four kilobyte limit spilled, and the slot's statistics counted the transaction, the events and the bytes.
  - text: The consumer is too slow, so the changes are queued on disk until it catches up
    why: A slow consumer leaves the log unconsumed, which moves the restart position rather than the spill counters. Spilling is about one transaction's size against the memory limit.
  - text: The work memory is per server, so the fix is more memory on the machine
    why: It is per decoding session, and it is a user setting, so a session can raise it for itself without touching the server.
  - text: The slot statistics need resetting, because the count is cumulative and means nothing
    why: The count is cumulative, which is why the rate matters rather than the value. A reset gives you a before and after, it does not make the spilling stop.
```

```quiz
id: ld-q8
question: Why does MySQL need no equivalent of logical decoding, and what does that cost it?
options:
  - text: Its binary log is already row changes, and it is written on every server whether anybody reads it or not
    correct: true
    explain: The log format is rows by default, the row image is full, and the statement text is not even recorded. There is nothing to decode, and the price is paid by every transaction on every server.
  - text: It decodes in the replica rather than in the source
    why: Nothing decodes anywhere. The row events in the log are what a replica applies, as they are.
  - text: It has no write-ahead log, so the question does not arise
    why: It has a redo log for recovery as well. The binary log is a second, separate, logical log, which is exactly why no decoding is needed.
  - text: It needs a plugin pair on source and replica to do the same job
    why: That pair is the semisynchronous feature, which is about when a commit returns. The log format needs nothing installed.
```

```quiz
id: ld-q9
question: A SQLite changeset recorded an insert of a row and a later delete of the same row. What is in the changeset, and what does that tell you about the difference from a logical slot?
options:
  - text: Nothing, because a changeset is the net difference between two states rather than a stream of changes
    correct: true
    explain: The second row was inserted and deleted inside the recording and left nothing behind, and an insert followed by an update collapsed into one insert of the final value. A slot would have reported all four statements in order.
  - text: An insert and a delete, in the order they happened
    why: That is what a slot gives. The changeset was thirty eight bytes and held one table name, one operation and one value.
  - text: A delete, since that was the last statement
    why: A delete of a row that was not there before the recording has nothing to say about the difference between the two states, so nothing is recorded.
  - text: An insert, because a changeset records the first version of each row
    why: It records the net effect. For a row that exists at the start and at the end, that is the final value, and for one that exists at neither, it is nothing.
```

```task
id: ld-levels
title: One insert at both log levels
folder: /home/learner/lab/ld-levels
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ld-levels
  rm -f /home/learner/lab/ld-levels/levels.txt /home/learner/lab/ld-levels/same.txt /home/learner/lab/ld-levels/catalog.txt /home/learner/lab/ld-levels/refused.txt
goal: |
  Build two clusters on ports 5991 and 5992 that differ only in their log level, write the same insert to each, and find out what the logical level really costs. Write four files:

  1. `levels.txt` -- two lines, each with a port and that cluster's log level, the logical one first
  2. `same.txt` -- one line, the words true or false, saying whether the two clusters wrote the same set of WAL record types for the same single-row insert
  3. `catalog.txt` -- one line with two words, saying whether each cluster wrote new command id records for a transaction that created a table, the logical one first
  4. `refused.txt` -- what the cluster at the replica level says when you ask it for a logical slot
hints:
  - The log level is a postmaster setting, so it goes in postgresql.conf before the first start rather than into a running server.
  - A supplied module reads WAL files and returns a row per record. Create it in both clusters and note the log position either side of the statement you want to measure.
  - Compare record types rather than counts. Aggregating the distinct resource manager and record type pairs into one sorted string makes the two clusters trivially comparable.
  - A transaction that creates a table and writes a row to it in one statement is the cheapest way to make the catalog records appear, and the record type to count is named after a command id.
solution: |
  cd /home/learner/lab/ld-levels
  rm -f levels.txt same.txt catalog.txt refused.txt la.txt lb.txt a.log b.log
  for d in a b; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf a b
  initdb -D a -U learner --locale=C --encoding=UTF8 > /dev/null
  initdb -D b -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5991" "unix_socket_directories = '/home/learner/lab/ld-levels'" >> a/postgresql.conf
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = replica" "port = 5992" "unix_socket_directories = '/home/learner/lab/ld-levels'" >> b/postgresql.conf
  pg_ctl -D a -l a.log start
  pg_ctl -D b -l b.log start
  export PGHOST=/home/learner/lab/ld-levels PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5991 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  timeout 90 sh -c 'until psql -w -p 5992 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -p 5991 -tA -c "select current_setting('port') || ' ' || current_setting('wal_level')" > levels.txt
  psql -w -p 5992 -tA -c "select current_setting('port') || ' ' || current_setting('wal_level')" >> levels.txt
  for P in 5991 5992; do psql -w -q -p $P -c "create extension pg_walinspect" -c "create table t (id bigserial primary key, pad text)" -c "insert into t (pad) select 'x' from generate_series(1, 200)" > /dev/null; done
  A1=$(psql -w -p 5991 -tAc "select pg_current_wal_lsn()")
  psql -w -q -p 5991 -c "insert into t (pad) values ('one')" > /dev/null
  A2=$(psql -w -p 5991 -tAc "select pg_current_wal_lsn()")
  psql -w -p 5991 -tAc "select string_agg(distinct resource_manager || '/' || record_type, ' ' order by resource_manager || '/' || record_type) from pg_get_wal_records_info('$A1', '$A2') where resource_manager <> 'Standby'" > la.txt
  B1=$(psql -w -p 5992 -tAc "select pg_current_wal_lsn()")
  psql -w -q -p 5992 -c "insert into t (pad) values ('one')" > /dev/null
  B2=$(psql -w -p 5992 -tAc "select pg_current_wal_lsn()")
  psql -w -p 5992 -tAc "select string_agg(distinct resource_manager || '/' || record_type, ' ' order by resource_manager || '/' || record_type) from pg_get_wal_records_info('$B1', '$B2') where resource_manager <> 'Standby'" > lb.txt
  if cmp -s la.txt lb.txt; then echo true > same.txt; else echo false > same.txt; fi
  C1=$(psql -w -p 5991 -tAc "select pg_current_wal_lsn()")
  psql -w -q -p 5991 -c "begin; create table cat_demo (id int); insert into cat_demo values (1); commit" > /dev/null
  C2=$(psql -w -p 5991 -tAc "select pg_current_wal_lsn()")
  NA=$(psql -w -p 5991 -tAc "select count(*) from pg_get_wal_records_info('$C1', '$C2') where record_type = 'NEW_CID'")
  D1=$(psql -w -p 5992 -tAc "select pg_current_wal_lsn()")
  psql -w -q -p 5992 -c "begin; create table cat_demo (id int); insert into cat_demo values (1); commit" > /dev/null
  D2=$(psql -w -p 5992 -tAc "select pg_current_wal_lsn()")
  NB=$(psql -w -p 5992 -tAc "select count(*) from pg_get_wal_records_info('$D1', '$D2') where record_type = 'NEW_CID'")
  psql -w -p 5991 -tAc "select ($NA > 0)::text || ' ' || ($NB > 0)::text" > catalog.txt
  psql -w -p 5992 -c "select pg_create_logical_replication_slot('nope', 'test_decoding')" > refused.txt 2>&1
  pg_ctl -D a -m fast stop
  pg_ctl -D b -m fast stop
checks:
  - name: "the two clusters, and their levels"
    run: cd /home/learner/lab/ld-levels && test -s levels.txt && cat levels.txt
    expect: |
      5991 logical
      5992 replica
  - name: "one insert, the same records on both"
    run: cd /home/learner/lab/ld-levels && test -s same.txt && cat same.txt
    expect: |
      true
  - name: "and the catalog records only one of them writes"
    run: cd /home/learner/lab/ld-levels && test -s catalog.txt && cat catalog.txt
    expect: |
      true false
  - name: "the refusal at the wrong level"
    run: cd /home/learner/lab/ld-levels && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  logical decoding requires "wal_level" >= "logical"
```

```task
id: ld-stream
title: What comes out of a slot
folder: /home/learner/lab/ld-stream
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ld-stream
  rm -f /home/learner/lab/ld-stream/changes.txt /home/learner/lab/ld-stream/empty.txt /home/learner/lab/ld-stream/order.txt /home/learner/lab/ld-stream/truncate.txt
goal: |
  Build one cluster on port 5993 at the logical log level, create a logical slot with the readable output plugin, and record four things about what the decoder produces. Write four files:

  1. `changes.txt` -- the three row-change lines an insert, an update and a delete on one keyed row produce, in order, with the transaction wrappers left out
  2. `empty.txt` -- one line with two numbers, the number of decoded rows after a rolled back transaction and a CREATE TABLE when empty transactions are skipped, and the number when they are not
  3. `order.txt` -- the two row-change lines two concurrent inserts produce, where the one that began first commits last
  4. `truncate.txt` -- the one line a TRUNCATE produces
hints:
  - The readable plugin is the one named after decoding, and it has an option that turns transaction numbers off, which is what makes its output the same on every run.
  - Reading changes and consuming them are two different functions. Consume between sections so that each reading only shows what that section produced.
  - To get two transactions to commit out of order, put one in a file with a sleep in the middle of it, run it in the background, and write the second row from the foreground while the first is still sleeping.
  - A row-change line starts with the word table, which is enough to filter the transaction wrappers out in SQL.
solution: |
  cd /home/learner/lab/ld-stream
  rm -f changes.txt empty.txt order.txt truncate.txt long.sql long.out p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5993" "unix_socket_directories = '/home/learner/lab/ld-stream'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/ld-stream PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5993 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5993 -c "create table audit (id bigint primary key, note text)" -c "create table shelf (id int)" > /dev/null
  psql -w -q -p 5993 -c "select pg_create_logical_replication_slot('s1', 'test_decoding')" > /dev/null
  psql -w -q -p 5993 -c "insert into audit values (2, 'first')" -c "update audit set note = 'changed' where id = 2" -c "delete from audit where id = 2" > /dev/null
  psql -w -p 5993 -tAc "select data from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0') where data like 'table%'" > changes.txt
  psql -w -q -p 5993 -c "begin" -c "insert into audit values (9, 'rolled back')" -c "rollback" > /dev/null
  psql -w -q -p 5993 -c "create table junk (id int)" > /dev/null
  N=$(psql -w -p 5993 -tAc "select count(*) from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')")
  M=$(psql -w -p 5993 -tAc "select count(*) from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0')")
  echo "$N $M" > empty.txt
  printf '%s\n' "begin;" "insert into audit values (20, 'this one began first');" "select pg_sleep(5);" "commit;" > long.sql
  psql -w -q -p 5993 -f long.sql > long.out 2>&1 < /dev/null &
  sleep 2
  psql -w -q -p 5993 -c "insert into audit values (21, 'this one committed first')" > /dev/null
  wait
  psql -w -p 5993 -tAc "select data from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0') where data like 'table%'" > order.txt
  psql -w -q -p 5993 -c "truncate table shelf" > /dev/null
  psql -w -p 5993 -tAc "select data from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0') where data like 'table%'" > truncate.txt
  psql -w -q -p 5993 -c "select pg_drop_replication_slot('s1')" > /dev/null
  pg_ctl -D p -m fast stop
checks:
  - name: "one row, three statements, three lines"
    run: cd /home/learner/lab/ld-stream && test -s changes.txt && cat changes.txt
    expect: |
      table public.audit: INSERT: id[bigint]:2 note[text]:'first'
      table public.audit: UPDATE: id[bigint]:2 note[text]:'changed'
      table public.audit: DELETE: id[bigint]:2
  - name: "a rollback and a CREATE TABLE, counted both ways"
    run: cd /home/learner/lab/ld-stream && test -s empty.txt && cat empty.txt
    expect: |
      0 2
  - name: "commit order, not the order they began"
    run: cd /home/learner/lab/ld-stream && test -s order.txt && cat order.txt
    expect: |
      table public.audit: INSERT: id[bigint]:21 note[text]:'this one committed first'
      table public.audit: INSERT: id[bigint]:20 note[text]:'this one began first'
  - name: "and the statement that names no row"
    run: cd /home/learner/lab/ld-stream && test -s truncate.txt && cat truncate.txt
    expect: |
      table public.shelf: TRUNCATE: (no-flags)
```

```task
id: ld-holds
title: What a slot holds back
folder: /home/learner/lab/ld-holds
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ld-holds
  rm -f /home/learner/lab/ld-holds/wal.txt /home/learner/lab/ld-holds/drained.txt /home/learner/lab/ld-holds/catalog.txt /home/learner/lab/ld-holds/dropped.txt
goal: |
  Build one cluster on port 5994 at the logical log level, leave a change unconsumed in a logical slot, and measure the two things the slot stops the server from doing. Write four files:

  1. `wal.txt` -- one line with two words, saying whether the slot's restart position is in the segment the server is writing, and whether the segment that position names is still on disk, after a few segments of writes and a checkpoint
  2. `drained.txt` -- one line, the word true or false, saying whether the restart position is back in the current segment once the changes have been consumed
  3. `catalog.txt` -- one line with a number and a word, the dead rows a verbose vacuum of pg_class reported it could not yet remove while the slot held a second pending change, and whether the cutoff that vacuum printed is the slot's own catalog position
  4. `dropped.txt` -- one line with a number and a word, the same dead row count after the slot is dropped, and whether vacuum's cutoff moved forward
hints:
  - A slot holds the log from its restart position, so the way to see it is to write several segments worth of rows, force a segment boundary, and checkpoint. The function that names the file holding a position takes the position from the catalog row.
  - Consuming the pending changes is what moves the restart position. Nothing else will.
  - A verbose vacuum prints two lines worth having here, one naming the dead rows it could not remove and one naming the cutoff it was willing to remove below. Both are in the output rather than in any view.
  - Creating and dropping forty tables leaves forty dead rows in pg_class, and the catalog position in pg_replication_slots is a transaction id type that will not compare with a number until it is cast.
solution: |
  cd /home/learner/lab/ld-holds
  rm -f wal.txt drained.txt catalog.txt dropped.txt vac1.txt vac2.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5994" "unix_socket_directories = '/home/learner/lab/ld-holds'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/ld-holds PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5994 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5994 -c "create table audit (id bigint primary key, note text)" -c "create table bulk (id bigserial primary key, pad text)" > /dev/null
  psql -w -q -p 5994 -c "select pg_create_logical_replication_slot('s1', 'test_decoding')" > /dev/null
  psql -w -q -p 5994 -c "insert into audit values (1, 'pending')" > /dev/null
  psql -w -q -p 5994 -c "insert into bulk (pad) select repeat('z', 60) from generate_series(1, 150000)" > /dev/null
  psql -w -q -p 5994 -c "select pg_switch_wal()" > /dev/null
  psql -w -q -p 5994 -c "checkpoint" > /dev/null
  RF=$(psql -w -p 5994 -tAc "select pg_walfile_name(restart_lsn) from pg_replication_slots where slot_name = 's1'")
  SAME=$(psql -w -p 5994 -tAc "select (pg_walfile_name(restart_lsn) = pg_walfile_name(pg_current_wal_lsn()))::text from pg_replication_slots where slot_name = 's1'")
  if [ -f p/pg_wal/$RF ]; then echo "$SAME true" > wal.txt; else echo "$SAME false" > wal.txt; fi
  psql -w -q -p 5994 -c "select count(*) from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0', 'skip-empty-xacts', '1')" > /dev/null
  psql -w -q -p 5994 -c "checkpoint" > /dev/null
  psql -w -p 5994 -tAc "select (pg_walfile_name(restart_lsn) = pg_walfile_name(pg_current_wal_lsn()))::text from pg_replication_slots where slot_name = 's1'" > drained.txt
  psql -w -q -p 5994 -c "insert into audit values (2, 'pending again')" > /dev/null
  psql -w -q -p 5994 -c "do 'begin for i in 1..40 loop execute format(''create table junk_%s (id int)'', i); execute format(''drop table junk_%s'', i); end loop; end'" > /dev/null
  psql -w -p 5994 -c "vacuum (verbose) pg_class" > vac1.txt 2>&1
  N1=$(grep -o '[0-9]* are dead but not yet removable' vac1.txt | tr -dc '0-9')
  C1=$(grep -o 'removable cutoff: [0-9]*' vac1.txt | tr -dc '0-9')
  PIN=$(psql -w -p 5994 -tAc "select ($C1 = catalog_xmin::text::bigint)::text from pg_replication_slots where slot_name = 's1'")
  echo "$N1 $PIN" > catalog.txt
  psql -w -q -p 5994 -c "select pg_drop_replication_slot('s1')" > /dev/null
  psql -w -p 5994 -c "vacuum (verbose) pg_class" > vac2.txt 2>&1
  N2=$(grep -o '[0-9]* are dead but not yet removable' vac2.txt | tr -dc '0-9')
  C2=$(grep -o 'removable cutoff: [0-9]*' vac2.txt | tr -dc '0-9')
  MOVED=$(psql -w -p 5994 -tAc "select ($C2 > $C1)::text")
  echo "$N2 $MOVED" > dropped.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "the segment the slot will not let go of"
    run: cd /home/learner/lab/ld-holds && test -s wal.txt && cat wal.txt
    expect: |
      false true
  - name: "and the position once the changes are consumed"
    run: cd /home/learner/lab/ld-holds && test -s drained.txt && cat drained.txt
    expect: |
      true
  - name: "the dead catalog rows, and the cutoff that left them"
    run: cd /home/learner/lab/ld-holds && test -s catalog.txt && cat catalog.txt
    expect: |
      40 true
  - name: "the same vacuum with the slot gone"
    run: cd /home/learner/lab/ld-holds && test -s dropped.txt && cat dropped.txt
    expect: |
      0 true
```
