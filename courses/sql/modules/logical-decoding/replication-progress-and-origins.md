---
id: replication-progress-and-origins
title: "Progress and origins"
summary: "Keep a consumer's own position on the server with a replication origin, and make a feed that can be re-read without applying anything twice."
minutes: 50
objectives:
  - "Create a replication origin and read its position out of the catalog and out of the status view"
  - "Tag a transaction with the position it came from, and say which end of that transaction writes the position"
  - "Use a recorded position to skip changes a consumer has already applied, and keep a change from being applied twice"
  - "Say what a subscription's own origin is called, who may read one, and how many a cluster can hold at once"
  - "Compare it with a replica that keeps its position in an ordinary table, and with a file where the position and the data commit together"
---

Every lesson in this module so far has read changes out of a slot, and the slot has kept one position: how far the consumer said it was finished. That position is the one the server cares about, because it is what decides which part of the log may be recycled and which changes are offered again.

It is not the position a consumer cares about. A consumer that reads a change, writes it somewhere, and then crashes needs to know, when it comes back, whether that write happened. The slot cannot answer that. The slot only knows what it handed over, and the whole of the third lesson was about the gap between handing over and confirming.

A replication origin is the other position. It belongs to the consumer, it is written by the consumer, and the server keeps it only as a favour. A transaction can be tagged with it, so the position and the work land in the same commit record, which is the nearest thing Postgres has to applying a change and recording that you applied it in one step. This lesson is about how close that gets, and about the two places where it does not get close enough.

The lab is one cluster under /home/learner/lab/og on port 5987 at the logical log level, with two databases: shop with a table orders and a publication over everything, and copy with the same table and nothing else. After that there is the course MySQL server, which keeps the same information in an ordinary table, a second MySQL instance of my own with GTIDs turned on, and a SQLite file under lite where a consumer's position is a row.

## What an origin is, and what it is not

There are eleven functions, and no DDL at all. An origin is created by calling a function, not by a CREATE statement.

```console runnable
$ psql -w -p 5987 -d shop -c "select proname, pg_get_function_arguments(oid) as arguments from pg_proc where proname like 'pg_replication_origin%' order by 1"
                proname                 |            arguments             
----------------------------------------+----------------------------------
 pg_replication_origin_advance          | text, pg_lsn
 pg_replication_origin_create           | text
 pg_replication_origin_drop             | text
 pg_replication_origin_oid              | text
 pg_replication_origin_progress         | text, boolean
 pg_replication_origin_session_is_setup | 
 pg_replication_origin_session_progress | boolean
 pg_replication_origin_session_reset    | 
 pg_replication_origin_session_setup    | text
 pg_replication_origin_xact_reset       | 
 pg_replication_origin_xact_setup       | pg_lsn, timestamp with time zone
(11 rows)
```

Four groups. The create, drop and oid functions manage the name. The progress function reads a position back, and its boolean argument decides whether to read the one in memory or the one that has been flushed to disk. The five session functions are how a process claims an origin for itself, and the two xact functions are the ones that tie a position to a transaction.

Only one of them takes a position as an argument twice over: advance takes a name and a position, and xact_setup takes a position and a timestamp. Everything else is bookkeeping.

The catalog holds almost nothing.

```console runnable
$ psql -w -p 5987 -d shop -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_replication_origin'::regclass and attnum > 0"
roident roname
```

Two columns. A number the server assigns and a name the consumer chose, and no position anywhere in it. The position is not in the catalog because it changes constantly and the catalog is a table like any other, with row versions and vacuum. It lives in shared memory, and it is readable through a view.

```console runnable
$ psql -w -p 5987 -d shop -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_replication_origin_status'::regclass and attnum > 0"
local_id external_id remote_lsn local_lsn
```

The local id is the roident from the catalog, the external id is the name, and the two positions are the subject of most of this lesson. The remote position is the one the consumer recorded for itself. The local position is where in this cluster's own log that record landed.

Shared memory means a fixed number of them.

```console runnable
$ psql -w -p 5987 -d shop -c "select name, setting, context from pg_settings where name = 'max_active_replication_origins'"
              name              | setting |  context   
--------------------------------+---------+------------
 max_active_replication_origins | 10      | postmaster
(1 row)
```

Ten, and a restart to change it. This is the number of origins that may have a position in memory at the same time, which is not the same as the number of origins that may exist, and the last section before MySQL is about the difference.

## Creating one

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_create('feed_a')"
 pg_replication_origin_create 
------------------------------
                            1
(1 row)
```

The create returns the id, which is the roident the catalog will hold.

```console runnable
$ psql -w -p 5987 -d shop -c "select * from pg_replication_origin"
 roident | roname 
---------+--------
       1 | feed_a
(1 row)
```

One row, two columns, and that is the whole of what is on disk.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_oid('feed_a')"
 pg_replication_origin_oid 
---------------------------
                         1
(1 row)
```

The oid function is the same lookup, which matters because the error messages in this lesson name origins by id rather than by name.

A new origin has no position.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_progress('feed_a', false) is null as nothing_yet"
 nothing_yet 
-------------
 t
(1 row)
```

Null, not zero, and that is how the progress function reports a position that has never been set.

```console runnable
$ psql -w -p 5987 -d shop -c "select count(*) from pg_replication_origin_status"
 count 
-------
     0
(1 row)
```

And no row at all in the status view. An origin that exists on disk is not using one of the ten shared memory states until something claims it.

## A session that claims it

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_session_setup('feed_a')" -c "select pg_replication_origin_session_is_setup()" -c "select pg_replication_origin_session_progress(false) is null as nothing_yet"
 pg_replication_origin_session_setup 
-------------------------------------
 
(1 row)

 pg_replication_origin_session_is_setup 
----------------------------------------
 t
(1 row)

 nothing_yet 
-------------
 t
(1 row)
```

Three things happened. The session is now set up for feed_a, the function that reports it says so, and the position is still null, because claiming an origin is not the same as recording a position with it.

```console runnable
$ psql -w -p 5987 -d shop -c "select * from pg_replication_origin_status"
 local_id | external_id | remote_lsn | local_lsn 
----------+-------------+------------+-----------
        1 | feed_a      | 0/0        | 0/0
(1 row)
```

Now there is a row. The state was allocated by the session setup, and it is the state rather than the position that the row is evidence of, because both positions in it read 0/0 and nothing has recorded anything yet. So null and 0/0 are two renderings of the same nothing, one by the function and one by the view, and what the view's row actually tells you is that one of the ten states is in use.

## A bookmark that moves in both directions

The advance function writes a position without anything being decoded or applied.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_advance('feed_a', '0/3000000')"
 pg_replication_origin_advance 
-------------------------------
 
(1 row)
```

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_progress('feed_a', false)"
 pg_replication_origin_progress 
--------------------------------
 0/3000000
(1 row)
```

It reads back exactly what was written. Now the part that makes an origin different from a slot.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_advance('feed_a', '0/2000000')"
 pg_replication_origin_advance 
-------------------------------
 
(1 row)
```

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_progress('feed_a', false)"
 pg_replication_origin_progress 
--------------------------------
 0/2000000
(1 row)
```

It went backwards, and the server said nothing at all. An origin is a value the consumer owns, so the server does not have an opinion about which values are sensible.

```console runnable
$ psql -w -p 5987 -d shop -c "select * from pg_replication_origin_status"
 local_id | external_id | remote_lsn | local_lsn 
----------+-------------+------------+-----------
        1 | feed_a      | 0/2000000  | 0/0
(1 row)
```

The remote position moved to what was written. The local position is still 0/0, because nothing in this cluster's log was written on behalf of that origin: the advance recorded a remote position only.

## A slot that will not

The contrast is worth taking in one command, so there is a slot here too.

```console runnable
$ psql -w -p 5987 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_og','test_decoding')"
s_og
```

```console runnable
$ psql -w -q -p 5987 -d shop -c "insert into orders values (1, 10.00)"
```

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_slot_advance('s_og', '0/1000000')" 2>&1 | sed -E 's|0/[0-9A-F]{6,}|<a position>|g' | head -2
ERROR:  cannot advance replication slot to <a position>, minimum is <a position>
```

A slot refuses, and the error says what the minimum is. That is the asymmetry the whole lesson rests on. A slot is the server's record of what it has protected and may recycle, so moving one backwards would mean promising log that is already gone. An origin is the consumer's record of what the consumer has done, so moving one backwards means asking to be sent some changes again, which is the consumer's business and nobody else's.

## A commit that remembers where it came from

The session is still set up for feed_a. What that changes is every commit the session makes from now on.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_session_setup('feed_a')" -c "insert into orders values (2, 20.00)" -c "select pg_replication_origin_session_progress(false) is null as nothing_yet"
 pg_replication_origin_session_setup 
-------------------------------------
 
(1 row)

INSERT 0 1
 nothing_yet 
-------------
 f
(1 row)
```

The insert worked, and the session's own progress is no longer null, which is the f in the last row. Nothing in that command mentioned a position, so the position it recorded is one the server worked out: the commit record this session just wrote carries the origin's id, and the progress is where that record landed.

```console runnable
$ psql -w -p 5987 -d shop -c "select local_id, external_id, remote_lsn = '0/2000000' as remote_unchanged, local_lsn > '0/0' as local_set from pg_replication_origin_status"
 local_id | external_id | remote_unchanged | local_set 
----------+-------------+------------------+-----------
        1 | feed_a      | t                | t
(1 row)
```

The remote position is exactly where the advance left it, and the local position has moved. A commit made by a session with an origin set up records where in this log it landed, and leaves the remote position alone unless the transaction says otherwise.

That id in the commit record is readable by a decoder, which is the next section, and it is also the whole mechanism behind the one option this lesson needs from test_decoding.

## The filter that stops a loop

There are two rows in orders now, and one of them was written by a session with an origin set up.

```console runnable
$ psql -w -p 5987 -d shop -c "select data from pg_logical_slot_peek_changes('s_og', null, null, 'include-xids', 'off')"
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:1 amount[numeric]:10.00
 COMMIT
 BEGIN
 table public.orders: INSERT: id[integer]:2 amount[numeric]:20.00
 COMMIT
(6 rows)
```

Six lines, and nothing in them says which insert came from where. The decoder has the information, though, because it is in the commit record.

```console runnable
$ psql -w -p 5987 -d shop -c "select data from pg_logical_slot_peek_changes('s_og', null, null, 'include-xids', 'off', 'only-local', 'on')"
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:1 amount[numeric]:10.00
 COMMIT
(3 rows)
```

Three lines. The second transaction is gone entirely, because its commit record carries an origin id and this reading asked for local changes only.

That option is how a two-way arrangement avoids a loop. If two clusters both publish to each other, every change applied on one is a change written on one, and without a filter it would be decoded and sent back. The subscriber sets up an origin before applying, every transaction it applies is tagged, and the publisher's side declines to hand those transactions back. The last lesson read that callback out of the plugin header and called it the origin filter; this is it working.

The same option is also why a consumer that writes into the database it is reading from needs to think about this. Its own writes are in the same log.

## The position and the data

This is the part the whole arrangement exists for, and it is easier to see with a second database standing in for a second system. The database copy has the same table and no publication, and it is going to apply the changes shop produced, as a consumer would.

```console runnable
$ psql -w -p 5987 -d copy -tAc "select pg_replication_origin_create('to_copy')"
2
```

The id is 2, because origins are numbered across the cluster rather than per database.

```console runnable
$ psql -w -p 5987 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('s_og', null, null)"
6
```

Six changes waiting, which is what a consumer is about to apply. First it has to know how far shop's log has got, because that is the position it will record.

```console runnable
$ P1=$(psql -w -A -t -p 5987 -d shop -c "select pg_current_wal_lsn()")
```

That is the consumer's claim written down before it applies anything: when it finishes, it will have applied everything up to this position. Now the apply itself.

```console runnable
$ psql -w -p 5987 -d copy -c "begin" -c "select pg_replication_origin_session_setup('to_copy')" -c "insert into orders values (1, 10.00)" -c "insert into orders values (2, 20.00)" -c "select pg_replication_origin_xact_setup('$P1', now())" -c "commit"
BEGIN
 pg_replication_origin_session_setup 
-------------------------------------
 
(1 row)

INSERT 0 1
INSERT 0 1
 pg_replication_origin_xact_setup 
----------------------------------
 
(1 row)

COMMIT
```

One transaction with four things in it: the session claims the origin, two rows are written, and the last statement before the commit attaches the position. Nothing between the begin and the commit is visible to anybody else until the commit, and the position is attached inside it.

```console runnable
$ psql -w -p 5987 -d copy -c "select pg_replication_origin_progress('to_copy', false) = '$P1' as recorded, (select count(*) from orders) as rows"
 recorded | rows 
----------+------
 t        |    2
(1 row)
```

The position recorded is exactly the one that was handed to xact_setup, and the two rows are there. One commit, two rows and a position, and no window anywhere in which the rows exist and the position does not.

```console runnable
$ psql -w -p 5987 -d copy -c "select local_id, external_id, remote_lsn = '$P1' as remote_set, local_lsn > '0/0' as local_set from pg_replication_origin_status where external_id = 'to_copy'"
 local_id | external_id | remote_set | local_set 
----------+-------------+------------+-----------
        2 | to_copy     | t          | t
(1 row)
```

Both positions are set now. The remote one is the position in shop's log that this consumer claims to have applied through, and the local one is where in copy's log that claim landed.

What makes it useful is reading it back on the way in.

```console runnable
$ psql -w -p 5987 -d copy -tAc "select pg_replication_origin_progress('to_copy', false) >= '$P1' as already_applied"
t
```

A consumer that starts up, reads its origin, and finds a position at or past the changes it is about to be handed knows it has already applied them. Which matters, because applying them again is not harmless.

```console runnable
$ psql -w -p 5987 -d copy -c "insert into orders values (1, 10.00)" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "orders_pkey"
DETAIL:  Key (id)=(1) already exists.
```

That is the duplicate this arrangement is for. A table with a primary key happens to refuse, so the second attempt fails loudly, but a table without one would simply end up with two of everything and nothing anywhere would say so.

```console runnable
$ psql -w -p 5987 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('s_og', null, null)"
6
```

And now the slot is consumed, which is the other half: the consumer confirmed to the server that it is finished, having already recorded for itself that it is finished.

## Which end of the transaction writes it

The last section looks like it settles the matter, and the obvious conclusion from it is wrong. The position and the rows went in under one commit, so it is tempting to say the position is part of the transaction and will be undone with it. Five measurements, on one origin of their own, say what actually happens.

```console runnable
$ psql -w -p 5987 -d copy -tAc "select pg_replication_origin_create('t1')"
3
```

First the case that already worked, read a second way.

```console runnable
$ psql -w -p 5987 -d copy -c "begin" -c "select pg_replication_origin_session_setup('t1')" -c "select pg_replication_origin_xact_setup('0/3000000', now())" -c "insert into orders values (3, 30.00)" -c "commit" 2>&1 | grep -E "^(ERROR|COMMIT|INSERT)"
INSERT 0 1
COMMIT
```

```console runnable
$ psql -w -p 5987 -d copy -c "select pg_replication_origin_progress('t1', false) as in_memory, pg_replication_origin_progress('t1', true) as flushed"
 in_memory |  flushed  
-----------+-----------
 0/3000000 | 0/3000000
(1 row)
```

Both readings agree, which is what the boolean argument to the progress function is for: the first is the value in shared memory and the second is the value that has been written to disk, which is the distinction [[durability-and-recovery]] spends a module on. A commit flushes it, so after a commit they are the same.

Now the same shape with a rollback at the end.

```console runnable
$ psql -w -p 5987 -d copy -c "begin" -c "select pg_replication_origin_session_setup('t1')" -c "select pg_replication_origin_xact_setup('0/4000000', now())" -c "insert into orders values (4, 40.00)" -c "rollback" 2>&1 | grep -E "^(ERROR|ROLLBACK|INSERT)"
INSERT 0 1
ROLLBACK
```

```console runnable
$ psql -w -p 5987 -d copy -c "select pg_replication_origin_progress('t1', false) as in_memory, (select count(*) from orders where id = 4) as rows"
 in_memory | rows 
-----------+------
 0/4000000 |    0
(1 row)
```

The row is gone and the position is not. The transaction was abandoned, the insert left nothing behind, and the origin now claims to have applied everything up to a position it never finished applying.

That is worth saying slowly, because it is the opposite of what the last section implied. The position is not undone by a rollback.

What decides it is whether the transaction wrote anything to the log at all.

```console runnable
$ psql -w -p 5987 -d copy -c "begin" -c "select pg_replication_origin_session_setup('t1')" -c "insert into orders values (5, 50.00)" -c "rollback" 2>&1 | grep -E "^(ERROR|ROLLBACK|INSERT)"
INSERT 0 1
ROLLBACK
```

```console runnable
$ psql -w -p 5987 -d copy -c "select pg_replication_origin_progress('t1', false)"
 pg_replication_origin_progress 
--------------------------------
 0/4000000
(1 row)
```

Unmoved, because this transaction attached no position. So it is not that a rollback always writes a position.

```console runnable
$ psql -w -p 5987 -d copy -c "begin" -c "select pg_replication_origin_session_setup('t1')" -c "select pg_replication_origin_xact_setup('0/5000000', now())" -c "rollback" 2>&1 | grep -E "^(ERROR|ROLLBACK)"
ROLLBACK
```

```console runnable
$ psql -w -p 5987 -d copy -c "select pg_replication_origin_progress('t1', false)"
 pg_replication_origin_progress 
--------------------------------
 0/4000000
(1 row)
```

Also unmoved, and this one did attach a position. The difference is that it wrote nothing else, so the transaction never reached the log, and a transaction that never reaches the log cannot carry anything in it.

Put the two together and the rule is: the position attached by xact_setup is written when the transaction writes to the log, and whether it then commits or rolls back makes no difference. The commit is what flushes it, not what decides it.

The other function is not transactional either, and is more obvious about it.

```console runnable
$ psql -w -p 5987 -d copy -c "begin" -c "insert into orders values (6, 60.00)" -c "select pg_replication_origin_advance('t1', '0/7000000')" -c "rollback" 2>&1 | grep -E "^(ERROR|ROLLBACK|INSERT)"
INSERT 0 1
ROLLBACK
```

```console runnable
$ psql -w -p 5987 -d copy -c "select pg_replication_origin_progress('t1', false) as in_memory, (select count(*) from orders where id = 6) as rows"
 in_memory | rows 
-----------+------
 0/7000000 |    0
(1 row)
```

The advance moved it, the row is gone, and this time there was no xact_setup anywhere. The advance function writes a position when it is called, and a rollback around it is decoration.

So what is the arrangement actually good for. It is good for the direction that matters: a consumer that crashes between applying a change and recording the position finds the position already recorded, so it does not apply the change twice. It is not good for the other direction. A consumer whose apply transaction fails, and which had already attached its position, comes back believing it is further along than it is, and the changes it never applied are changes it will never ask for again. The practical shape is therefore to attach the position as the last statement before the commit, as the earlier section did, and to treat a failed apply as something that has to be investigated rather than retried blindly.

The honest summary is that an origin gets a consumer most of the way to exactly once and not all of the way, and the two engines at the end of the lesson both get there by keeping the position somewhere a rollback does reach.

## A subscription's own origin

Nothing so far has used a subscription, and a subscription has been using one all along. This needs a publication and a subscriber, which the two databases can be.

```console runnable
$ psql -w -q -p 5987 -d shop -c "create table ships (id int primary key, port text)"
```

```console runnable
$ psql -w -q -p 5987 -d shop -c "create publication p2 for table ships"
```

```console runnable
$ psql -w -q -p 5987 -d copy -c "create table ships (id int primary key, port text)"
```

```console runnable
$ psql -w -q -p 5987 -d shop -c "insert into ships values (1, 'genoa')"
```

A same-cluster subscription has one wrinkle: creating the slot from inside the CREATE SUBSCRIPTION would wait for the creating transaction, which is in the same cluster, so the slot is made first and the subscription is told to use it.

```console runnable
$ psql -w -p 5987 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('sub2_slot','pgoutput')"
sub2_slot
```

```console runnable
$ psql -w -p 5987 -d copy -c "create subscription sub2 connection 'host=/home/learner/lab/og port=5987 dbname=shop' publication p2 with (create_slot = false, slot_name = 'sub2_slot')"
CREATE SUBSCRIPTION
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -A -t -p 5987 -d copy -c "select count(*) from ships")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The row arrived. Now the origin list.

```console runnable
$ psql -w -p 5987 -d copy -c "select local_id, regexp_replace(external_id, '^pg_[0-9]+$', 'pg_N') as external_id, remote_lsn > '0/0' as has_position from pg_replication_origin_status order by local_id"
 local_id | external_id | has_position 
----------+-------------+--------------
        1 | feed_a      | t
        2 | to_copy     | t
        3 | t1          | t
        4 | pg_N        | f
(4 rows)
```

Four rows, and the fourth one is not mine. A subscription's origin is called pg_ followed by the subscription's own id, it was created by the CREATE SUBSCRIPTION that [[replication]] built, and it has no position yet because the id has only just been through its first transaction.

```console runnable
$ psql -w -p 5987 -d copy -c "select subname, suborigin from pg_subscription"
 subname | suborigin 
---------+-----------
 sub2    | any
(1 row)
```

That column is the subscription's end of the filter from earlier in the lesson. The value any means apply everything the publisher sends; the other value, none, means refuse any transaction that carries an origin, which is how a two-way arrangement is set up without a loop.

```console runnable
$ psql -w -q -p 5987 -d shop -c "insert into ships values (2, 'lisbon')"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -A -t -p 5987 -d copy -c "select count(*) from ships")" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5987 -d copy -c "select count(*) from pg_replication_origin_status where external_id like 'pg_%'"
 count 
-------
     1
(1 row)
```

One subscription, one origin, which is the whole relationship: a subscription's progress is an origin, and the worker that applies its transactions sets that origin up before applying and attaches a position inside each applied transaction, exactly as the earlier section did by hand.

```console runnable
$ psql -w -p 5987 -d copy -c "drop subscription sub2"
NOTICE:  dropped replication slot "sub2_slot" on publisher
DROP SUBSCRIPTION
```

```console runnable
$ psql -w -p 5987 -d copy -c "select count(*) from pg_replication_origin where roname like 'pg%'"
 count 
-------
     0
(1 row)
```

Dropping the subscription removed the origin with it, and the notice is about the slot on the publisher rather than the origin. Nothing has to be cleaned up by hand, which is the difference between an origin a subscription owns and an origin a consumer of your own has made: the second one is yours to drop.

## Who is allowed to, and the other refusals

Four ways to be told no, and each one is a different part of the arrangement.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_create('feed_a')" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "pg_replication_origin_roname_index"
DETAIL:  Key (roname)=(feed_a) already exists.
```

A name is unique across the cluster, and the refusal is the plain unique constraint on the catalog table, because that is all it is.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_drop('nosuch')" 2>&1 | head -2
ERROR:  replication origin "nosuch" does not exist
```

A drop of something that is not there is an error rather than a silent success, which is worth knowing for a start script that tries to tidy up.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_create('feed_b')" -c "select pg_replication_origin_session_setup('feed_b')" -c "select pg_replication_origin_drop('feed_b')" 2>&1 | sed -E 's/PID [0-9]+/PID <a number>/' | tail -1
ERROR:  could not drop replication origin with ID 4, in use by PID <a number>
```

An origin a session has claimed cannot be dropped, and the error names the process holding it. This is the error that greets the obvious reaction to a consumer that looks stuck, and the answer is the same as it was for a slot: find out what that process is doing before taking its position away.

```console runnable
$ psql -w -q -p 5987 -d shop -c "create role weak login"
```

```console runnable
$ psql -w -p 5987 -d shop -U weak -c "select pg_replication_origin_create('feed_c')" 2>&1 | head -1
ERROR:  permission denied for function pg_replication_origin_create
```

```console runnable
$ psql -w -p 5987 -d shop -U weak -c "select count(*) from pg_replication_origin_status" 2>&1 | head -1
ERROR:  permission denied for view pg_replication_origin_status
```

A role that can log in and nothing else is refused both the function and the view. Neither refusal is about the tables whose changes a consumer would be applying, and that is the thing to weigh before granting it: a role that can create and advance origins can tell the server that changes have been applied when they have not, on any feed in the cluster.

## How many positions a cluster can hold

The setting at the top of the lesson said ten, and the catalog said nothing about a limit. Both are true at once.

```console runnable
$ for N in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -w -p 5987 -d shop -tAc "select pg_replication_origin_create('f$N')" > /dev/null; done
```

```console runnable
$ psql -w -p 5987 -d shop -tAc "select count(*) from pg_replication_origin"
16
```

Sixteen origins on disk, with no complaint from anywhere. The catalog is a table and a table does not have a fixed size.

```console runnable
$ for N in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -w -p 5987 -d shop -tAc "select pg_replication_origin_advance('f$N', '0/1000000')" > /dev/null 2>&1 || echo "f$N refused"; done
f7 refused
f8 refused
f9 refused
f10 refused
f11 refused
f12 refused
```

Six of the twelve were refused. The first six found a free shared memory state and the rest did not, because feed_a, to_copy, t1 and feed_b are still holding four of the ten.

```console runnable
$ psql -w -p 5987 -d shop -c "select pg_replication_origin_advance('f12', '0/1000000')" 2>&1 | sed -E 's/ID [0-9]+/ID <a number>/' | head -3
ERROR:  could not find free replication state slot for replication origin with ID <a number>
HINT:  Increase "max_active_replication_origins" and try again.
```

The error names an id rather than a name, which is why the oid function exists, and the hint names the setting, which needs a restart.

```console runnable
$ psql -w -p 5987 -d shop -c "select count(*) from pg_replication_origin_status"
 count 
-------
    10
(1 row)
```

```console runnable
$ psql -w -p 5987 -d shop -tAc "select count(*) from pg_replication_origin"
16
```

Ten states and sixteen origins. So the limit is on how many consumers may have a live position at one moment, not on how many feeds a cluster can have records for, and an origin that nothing has claimed costs a catalog row and nothing else. A consumer that has finished for the day can release its state with the session reset function and leave its position on disk, and the next consumer along gets the state.

That also means the refusal arrives at the worst time, exactly as the slot limit did: at the moment a consumer starts up, after some other consumer has already taken the last state.

## The same job in MySQL

MySQL answers all of this with a table, and the answer starts with the one thing the course server has already got.

```console runnable
$ mysql -e "select @@gtid_mode, @@log_bin, @@server_id, length(@@server_uuid)"
@@gtid_mode	@@log_bin	@@server_id	length(@@server_uuid)
OFF	1	1	36
```

GTIDs are off here, the binary log is on, and the server has an id and a uuid. Two of those matter: a replica's position can be a file and an offset, which is what the course server would give, or it can be a set of transaction identifiers, which is what GTIDs give and which is much closer to what an origin is for.

```console runnable
$ mysql -e "show variables like '%info_repository%'"; echo "exit $?"
exit 0
```

Nothing at all, and a successful exit. Those settings were how a replica used to be told whether to keep its position in a file or in a table, and they are gone in 8.4 because the table is the only answer now.

```console runnable
$ mysql -e "select table_name, engine from information_schema.tables where table_schema = 'mysql' and table_name like 'slave%' order by 1"
TABLE_NAME	ENGINE
slave_master_info	InnoDB
slave_relay_log_info	InnoDB
slave_worker_info	InnoDB
```

```console runnable
$ mysql -e "select column_name from information_schema.columns where table_schema = 'mysql' and table_name = 'slave_relay_log_info' and ordinal_position <= 7 order by ordinal_position"
COLUMN_NAME
Number_of_lines
Relay_log_name
Relay_log_pos
Master_log_name
Master_log_pos
Sql_delay
Number_of_workers
```

```console runnable
$ mysql -e "select count(*) from mysql.slave_relay_log_info"
count(*)
0
```

Three tables, all InnoDB, and empty because this server is not a replica. The columns are the interesting part: a relay log name and position, a source log name and position, a worker count and a delay. That is a consumer's position, in a transactional table, in the same database as the data it is applying.

Which is the whole difference. A replica applies a transaction and updates that row in the same transaction, so a rollback takes both. The measurement earlier in this lesson, where a rolled-back apply left its position recorded anyway, cannot happen here, because the position is a row and a row obeys the rules rows obey.

The other half of the answer needs GTIDs, so this is a second instance of my own.

```console runnable
$ rm -rf /home/learner/lab/og/my/data
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/og/my/data --basedir=/usr > /home/learner/lab/og/my/init.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --daemonize --datadir=/home/learner/lab/og/my/data --basedir=/usr --port=3307 --socket=/home/learner/lab/og/my/s.sock --pid-file=/home/learner/lab/og/my/m.pid --log-error=/home/learner/lab/og/my/err.log --server-id=11 --log-bin=/home/learner/lab/og/my/binlog --gtid-mode=ON --enforce-gtid-consistency=ON --mysqlx=0; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -e "select @@gtid_mode, @@server_id, length(@@server_uuid)"
@@gtid_mode	@@server_id	length(@@server_uuid)
ON	11	36
```

GTIDs on, a server id of its own, and a uuid of its own. Now three transactions.

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -e "create database shop"
```

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -e "create table shop.orders (id int primary key, amount decimal(10,2)) engine=innodb"
```

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -e "insert into shop.orders values (1, 10.00), (2, 20.00)"
```

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -NB -e "select replace(@@gtid_executed, char(10), ' ')" | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<this server>/'
<this server>:1-3
```

Three transactions, numbered one to three, recorded against this server's uuid. That value is the position, and it is not a position in a file: it is the set of transactions this server has executed. A replica that has applied all of them has the same set, and comparing two sets answers whether a transaction has been applied without anybody having to know where it was written.

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -e "select column_name, column_type from information_schema.columns where table_schema = 'mysql' and table_name = 'gtid_executed' order by ordinal_position"
COLUMN_NAME	COLUMN_TYPE
source_uuid	char(36)
interval_start	bigint
interval_end	bigint
gtid_tag	char(32)
```

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -e "select engine from information_schema.tables where table_schema = 'mysql' and table_name = 'gtid_executed'"
ENGINE
InnoDB
```

The set is also kept in a table, in InnoDB, with the uuid and a range of numbers, so the same transactional argument applies to it. The table is written when the log rotates rather than on every commit, so the live set comes from the variable and the table is the durable record behind it.

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -e "start transaction; insert into shop.orders values (3, 30.00); rollback; select count(*) from shop.orders"
count(*)
2
```

```console runnable
$ mysql --socket=/home/learner/lab/og/my/s.sock -u root -NB -e "select replace(@@gtid_executed, char(10), ' ')" | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<this server>/'
<this server>:1-3
```

The rolled-back transaction left the table with two rows and the set unchanged. It did not get a number, because a number is assigned at commit, which is the same rule the log itself follows and the reason a rolled-back transaction leaves nothing in a MySQL binary log at all.

```console runnable
$ mysqladmin --socket=/home/learner/lab/og/my/s.sock -u root shutdown; echo "exit $?"
exit 0
```

So the trade reads like this. Postgres gives the consumer a position the consumer writes, in shared memory, outside the transaction system, and hands it the problem of attaching it at the right moment. MySQL gives the consumer a position in a table and a transaction identifier for every committed transaction, and takes the atomicity problem away entirely. What Postgres gets for it is that the position means whatever the consumer wants it to mean, so anything at all can be a consumer, while a GTID only means something to something that replays MySQL transactions.

## And in SQLite

The simplest version of the whole subject, and the one that gets the guarantee for free. The file has a table t with two rows and a one-row table applied holding how far a consumer has got.

```console runnable
$ cd /home/learner/lab/og/lite
```

```console runnable
$ sqlite3 app.db "begin" "insert into t values (3, 'three')" "update applied set upto = 3" "rollback" "select (select count(*) from t where id = 3) as row, (select upto from applied) as upto"
0|0
```

A row that was inserted and a cursor that was moved, both abandoned by one rollback, and the readings afterwards are zero and zero. There is no version of this where one of them survives, because they are rows in one file under one commit.

```console runnable
$ sqlite3 app.db "begin" "insert into t values (3, 'three')" "update applied set upto = 3" "commit" "select (select count(*) from t where id = 3) as row, (select upto from applied) as upto"
1|3
```

And committed, both are there. That is the same experiment as the apply transaction near the start of this lesson, with the opposite result at the rollback, and the reason is the position's address: in Postgres it is in shared memory and its own file on disk, and in SQLite it is a row in the same database as the data.

The price is everything the first half of this lesson had. Nothing stops a second consumer from sharing the one cursor row, nothing anywhere knows a consumer exists, and no part of the engine will hold a change back for one. There is also the question of what a consumer does when it is handed a change it has already applied, which is a decision rather than an error.

```console runnable
$ sqlite3 app.db "insert or ignore into t values (3, 'three')" "select count(*) from t where id = 3"
1
```

```console runnable
$ sqlite3 app.db "insert into t values (3, 'three')" 2>&1 | head -2
Error: stepping, UNIQUE constraint failed: t.id (19)
```

Two answers to the same duplicate, and the choice between them is the consumer's. The first makes an apply idempotent so a change handed over twice is harmless, which is the pattern worth reaching for whenever the position cannot be made atomic with the work. The second refuses, which is the right answer when a duplicate means something has gone wrong and somebody should hear about it.

```console runnable
$ cd /home/learner/lab/og
```

```console runnable
$ psql -w -p 5987 -d copy -c "select o.roname, s.local_id is not null as active, coalesce(s.remote_lsn > '0/0', false) as has_position from pg_replication_origin o left join pg_replication_origin_status s on s.external_id = o.roname where o.roname in ('feed_a','feed_b','to_copy','t1') order by o.roident"
 roname  | active | has_position 
---------+--------+--------------
 feed_a  | t      | t
 to_copy | t      | t
 t1      | t      | t
 feed_b  | t      | f
(4 rows)
```

Four origins left on the cluster, three with a position and one without, and all four holding a shared memory state because nothing in this lesson released one. Which is the thing to leave with: an origin is cheap on disk and limited in memory, it is written by whoever claims it, and the server will not argue with any value it is given.

## What to remember

A replication origin is the consumer's position, not the server's. A slot says how far the server may recycle its log; an origin says how far the consumer claims to have applied. The two are read with different functions and neither is derivable from the other.

An origin is a catalog row with a number and a name, and a position in shared memory read through pg_replication_origin_status. Null progress means no shared memory state; 0/0 means a state with nothing recorded yet.

An origin moves in both directions and the server never objects, where a slot refuses to move backwards and names the minimum it will accept. That is the point: a slot is a promise the server made, an origin is a claim the consumer made.

A session that sets up an origin tags every commit it makes with that origin's id, which is what the only-local option filters on and what stops a two-way arrangement looping for ever.

Attaching a position with pg_replication_origin_xact_setup puts it in the same commit record as the work, which is what makes a feed restartable: a consumer reads its own position on the way in and skips what it has already applied.

The position is not undone by a rollback. A transaction that attached a position and wrote anything at all records that position whether it commits or rolls back, and a transaction that wrote nothing records nothing. The advance function is not transactional either.

So attach the position as the last statement before the commit, and treat a failed apply as something to investigate. The failure mode is a consumer that believes it is further along than it is, and the changes it skipped will not be offered again.

Every subscription has an origin called pg_ followed by its id, created and dropped with the subscription, and the suborigin column is that subscription's end of the loop filter.

The catalog holds as many origins as you like; max_active_replication_origins caps how many may hold a shared memory state at once, and it needs a restart. A consumer that is finished can release its state and leave its position on disk.

Creating or advancing an origin needs more than login, and the privilege is not about the tables being applied to. A role that has it can tell the server a change was applied when it was not.

MySQL keeps the same information in InnoDB tables and gives every committed transaction a GTID, so a replica's position is a set of transaction identifiers updated in the same transaction as the work. SQLite has no notion of a consumer at all, and a position kept as a row in the same file is atomic with the data for free.

```quiz
id: og-q1
question: What is the difference between a slot's confirmed flush position and a replication origin's position
options:
  - text: The slot position is the server's record of what a consumer confirmed, and the origin position is the consumer's own record of what it applied
    correct: true
    explain: The slot decides what the server may recycle and what it will offer again. The origin decides nothing on the server; it is a value the consumer writes for its own use when it comes back.
  - text: They are the same value, read through two different views
    why: They were measured separately all through the lesson and they moved independently. The advance of an origin to 0/2000000 had no effect on any slot.
  - text: The slot position is in shared memory and the origin position is in the catalog
    why: It is the other way round for the origin, whose catalog row holds only an id and a name, with the position in shared memory and in its own file on disk.
  - text: The origin position decides which part of the log may be recycled
    why: Only a slot holds the log back. An origin has no effect at all on what the server keeps, which is why a forgotten origin costs a catalog row and a forgotten slot costs a disk.
```

```quiz
id: og-q2
question: An origin was advanced to 0/3000000 and then advanced to 0/2000000. What happened
options:
  - text: It moved back to 0/2000000 and the server said nothing
    correct: true
    explain: An origin is a value the consumer owns, so the server has no opinion about which values make sense. Asking to go back means asking to be sent some changes again, which is the consumer's business.
  - text: It was refused, with an error naming 0/3000000 as the minimum
    why: That is what a slot does, and the lesson put the two side by side for exactly this reason. The slot refused and named its minimum; the origin accepted.
  - text: It stayed at 0/3000000 silently
    why: The progress function read back 0/2000000 immediately afterwards. Nothing was ignored.
  - text: It moved back and logged a warning
    why: There was no warning anywhere. The advance returned an empty value and the reading afterwards showed the new position.
```

```quiz
id: og-q3
question: An origin has a row in pg_replication_origin_status with both positions reading 0/0. What does that row tell you
options:
  - text: That one of the ten shared memory states is in use by that origin, and that nothing has recorded a position with it yet
    correct: true
    explain: The session setup allocated the state, which is what put the row there. The 0/0 is the view's rendering of a position that has never been set, and the progress function renders the same nothing as null.
  - text: That the origin has been advanced to the beginning of the log
    why: There is no such position. The advance in the next section wrote 0/3000000 and the reading changed, which is what a recorded position looks like.
  - text: That the origin exists in the catalog
    why: The catalog row existed before any of this, while the status view had no row at all and the progress function read null. Existing and holding a state are two different things.
  - text: That a consumer has applied everything up to the start of the log
    why: Nothing has been applied by anything at that point in the lesson. The row appeared at the session setup, which claims an origin and records nothing.
```

```quiz
id: og-q4
question: A session set up an origin and then committed an ordinary insert, naming no position anywhere. What did the origin's position become
options:
  - text: The remote position was unchanged and the local position moved to where that commit landed in this cluster's log
    correct: true
    explain: A commit made by a session with an origin set up carries the origin's id, and the server records where that record landed as the local position. The remote position is only changed by something that says what it should be.
  - text: Both positions moved to where the commit landed
    why: The reading right after it showed the remote position still exactly where the earlier advance had left it, and only the local position above zero.
  - text: Nothing changed, because the transaction attached no position
    why: The session's own progress stopped being null at that commit, which is how the section began. Something was recorded.
  - text: The remote position moved and the local one stayed at 0/0
    why: That is what the advance function did earlier in the lesson, which records a remote position and writes nothing to this cluster's log. A commit is the other way round.
```

```quiz
id: og-q5
question: What does the test_decoding option only-local do
options:
  - text: It hides every transaction whose commit record carries a replication origin id
    correct: true
    explain: Six lines became three, and the transaction that disappeared was the one written by a session with an origin set up. That is the filter a two-way arrangement needs so applied changes are not handed back to where they came from.
  - text: It hides transactions from other databases in the cluster
    why: Decoding already filters by database, as the first lesson in this module measured. A change in another database decodes to nothing with or without this option.
  - text: It hides transactions made by other sessions
    why: Both inserts were made by separate sessions and the unfiltered reading showed both. What distinguished them was the origin, not the session.
  - text: It restricts the output to changes that have been flushed to disk
    why: Nothing beyond the flush position is ever decoded in the first place, so there would be nothing for such an option to do.
```

```quiz
id: og-q6
question: A transaction set up an origin, attached a position with pg_replication_origin_xact_setup, inserted a row, and then rolled back. What did the origin's position do
options:
  - text: It moved to the attached position, although the row is not there
    correct: true
    explain: The position is written when the transaction writes to the log, and whether it then commits or rolls back makes no difference. The commit flushes it rather than deciding it.
  - text: It stayed where it was, because the transaction was undone
    why: That is the measurement the lesson exists to correct. The reading afterwards showed the attached position and a count of zero rows.
  - text: It moved to the attached position and the row is there too
    why: The same reading counted the rows, and there were none. The rollback undid the insert and not the position.
  - text: The rollback failed, because a position had been attached
    why: The rollback was reported plainly. Nothing in this arrangement refuses a rollback.
```

```quiz
id: og-q7
question: Why does the lesson say to attach the position as the last statement before the commit
options:
  - text: Because a failed apply that already attached its position leaves the consumer believing it is further along than it is, and those changes will not be offered again
    correct: true
    explain: The dangerous direction is skipping, not duplicating. Attaching last narrows the window in which the transaction can still fail after the position has been written.
  - text: Because the server refuses an xact_setup before any rows have been written
    why: The lesson attached one before the insert in one measurement and after it in another, and neither was refused.
  - text: Because the position would otherwise be flushed before the rows
    why: The flush order is not the problem, and a commit flushes both together. The problem is a transaction that never commits at all.
  - text: Because only the last statement in a transaction is written to the log
    why: Every statement that writes is in the log. The whole reason a rolled-back apply recorded its position is that the transaction reached the log.
```

```quiz
id: og-q8
question: A cluster has max_active_replication_origins at 10 and sixteen rows in pg_replication_origin. What does that mean
options:
  - text: Sixteen origins exist on disk and at most ten of them may hold a live position in shared memory at once
    correct: true
    explain: The catalog is an ordinary table with no fixed size. The ten is a shared memory array, which is why exceeding it is an error at the moment a consumer tries to claim a state and why raising it needs a restart.
  - text: Six of the origins are corrupt
    why: All sixteen were created without complaint and all sixteen are readable in the catalog. The six that were refused were refused an advance, not a creation.
  - text: The setting is advisory and the server will allocate more if it needs to
    why: The advance of the seventh origin failed with an error naming the id and a hint to increase the setting. Nothing was allocated.
  - text: Only ten origins can ever be created and the rest were rolled back
    why: The catalog count was read twice, before and after the failures, and both readings said sixteen.
```

```quiz
id: og-q9
question: Why can a rolled-back apply not leave a stale position behind on a MySQL replica
options:
  - text: Because the replica's position is a row in an InnoDB table updated in the same transaction as the work
    correct: true
    explain: A row obeys the rules rows obey, so the rollback takes the position with it. The Postgres position lives in shared memory and its own file, outside the transaction system, which is why the same experiment there gave the opposite answer.
  - text: Because MySQL refuses to roll back an applied transaction
    why: Nothing refuses a rollback. The second instance in the lesson rolled one back and the row count stayed at two.
  - text: Because the position is only written when the binary log rotates
    why: That is true of the table holding the executed GTID set, and the lesson said so. The replica's own position tables are updated with the work.
  - text: Because a GTID is assigned before the transaction commits
    why: A number is assigned at commit, which is why the rolled-back transaction did not get one and the executed set was unchanged.
```

```task
id: og-origin
title: An origin, and a bookmark that moves both ways
folder: /home/learner/lab/og-origin
timeout: 300
setup: |
  d=/home/learner/lab/og-origin
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6001 at the logical log level with a database called shop and a table orders with an int id and a numeric amount of two decimal places. Create a replication origin on it called feed_a, read it out of the catalog, see what claiming it changes, move it forwards and then backwards, and then ask a slot on the same cluster to do the same thing. Write four files:

  1. `created.txt` -- one line with the origin's id and its name separated by a space, read out of the catalog
  2. `states.txt` -- two lines, each one whether the origin's progress is null and how many rows the status view holds, separated by a space, the first line taken before anything claimed the origin and the second after a session had claimed it
  3. `moved.txt` -- two lines, the position read back after moving the origin forwards to 0/3000000 and the position read back after moving it backwards to 0/2000000
  4. `slot.txt` -- the one error line from asking a slot to move backwards, with every position replaced by the words a position in angle brackets
hints:
  - 'An origin is made by calling a function, not by a CREATE statement, and the catalog table holding it has exactly two columns.'
  - 'A session claims an origin with one of the five session functions, and the claim outlives the session that made it, so the second reading can be taken from a new connection.'
  - 'Casting the result of an is null test to text gives the words this task wants, and a count has to be cast too before it can be concatenated.'
  - 'A slot is moved with pg_replication_slot_advance, and the positions in its refusal change every run, so replace them with sed before writing the file.'
solution: |
  cd /home/learner/lab/og-origin
  rm -f created.txt states.txt moved.txt slot.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 6001" "unix_socket_directories = '/home/learner/lab/og-origin'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/og-origin
  timeout 90 sh -c 'until psql -w -p 6001 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6001 -d postgres -c "create database shop"
  psql -w -q -p 6001 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -A -t -p 6001 -d shop -c "select pg_replication_origin_create('feed_a')" > /dev/null
  psql -w -A -t -p 6001 -d shop -c "select roident || ' ' || roname from pg_replication_origin" > created.txt
  psql -w -A -t -p 6001 -d shop -c "select (pg_replication_origin_progress('feed_a', false) is null)::text || ' ' || (select count(*) from pg_replication_origin_status)::text" > states.txt
  psql -w -A -t -p 6001 -d shop -c "select pg_replication_origin_session_setup('feed_a')" > /dev/null
  psql -w -A -t -p 6001 -d shop -c "select (pg_replication_origin_progress('feed_a', false) is null)::text || ' ' || (select count(*) from pg_replication_origin_status)::text" >> states.txt
  psql -w -A -t -p 6001 -d shop -c "select pg_replication_origin_advance('feed_a', '0/3000000')" > /dev/null
  psql -w -A -t -p 6001 -d shop -c "select pg_replication_origin_progress('feed_a', false)" > moved.txt
  psql -w -A -t -p 6001 -d shop -c "select pg_replication_origin_advance('feed_a', '0/2000000')" > /dev/null
  psql -w -A -t -p 6001 -d shop -c "select pg_replication_origin_progress('feed_a', false)" >> moved.txt
  psql -w -A -t -p 6001 -d shop -c "select slot_name from pg_create_logical_replication_slot('s_og','test_decoding')" > /dev/null
  psql -w -q -p 6001 -d shop -c "insert into orders values (1, 10.00)"
  psql -w -p 6001 -d shop -c "select pg_replication_slot_advance('s_og', '0/1000000')" 2>&1 | sed -E 's|0/[0-9A-F]{6,}|<a position>|g' | head -1 > slot.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "two columns, and no position in either"
    run: cd /home/learner/lab/og-origin && test -s created.txt && cat created.txt
    expect: |
      1 feed_a
  - name: "what claiming it changed, and what it did not"
    run: cd /home/learner/lab/og-origin && test -s states.txt && cat states.txt
    expect: |
      true 0
      true 1
  - name: "forwards, and then back"
    run: cd /home/learner/lab/og-origin && test -s moved.txt && cat moved.txt
    expect: |
      0/3000000
      0/2000000
  - name: "the one that refuses"
    run: cd /home/learner/lab/og-origin && test -s slot.txt && cat slot.txt
    expect: |
      ERROR:  cannot advance replication slot to <a position>, minimum is <a position>
```

```task
id: og-apply
title: A position in the same commit as the work
folder: /home/learner/lab/og-apply
timeout: 300
setup: |
  d=/home/learner/lab/og-apply
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6002 at the logical log level with two databases, shop and copy, each holding a table orders with an int id and a numeric amount of two decimal places. Write two rows into shop, then apply them into copy the way a consumer would: in one transaction, claim an origin called feed, write both rows, attach the position shop's log had reached before the apply, and commit. Then prove what the recorded position is good for, and measure what a rollback does to it. Write four files:

  1. `recorded.txt` -- one line, whether the origin's position is exactly the position that was attached and how many rows copy holds, separated by a space
  2. `skip.txt` -- one line, whether the recorded position is at or past the position shop's log had reached, which is what a consumer asks on the way in
  3. `dup.txt` -- the two lines the server produced when the first row was inserted into copy a second time
  4. `applied.txt` -- one line, the origin's position and the number of rows in copy, separated by a space, after a second transaction that claimed the origin, attached the position 0/4000000, wrote a third row and then rolled back
hints:
  - 'The position shop has reached is pg_current_wal_lsn, read before the apply and kept in a shell variable.'
  - 'A position is attached to a transaction with pg_replication_origin_xact_setup, which takes the position and a timestamp, and belongs inside the transaction.'
  - 'A boolean concatenated into text renders as the word true or the word false, so cast it and build the line with a double pipe.'
  - 'The last file is the measurement the lesson warns about, so write what the server actually reports rather than what a rollback ought to have done.'
solution: |
  cd /home/learner/lab/og-apply
  rm -f recorded.txt skip.txt dup.txt applied.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 6002" "unix_socket_directories = '/home/learner/lab/og-apply'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/og-apply
  timeout 90 sh -c 'until psql -w -p 6002 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6002 -d postgres -c "create database shop"
  psql -w -q -p 6002 -d postgres -c "create database copy"
  psql -w -q -p 6002 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -q -p 6002 -d copy -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -q -p 6002 -d shop -c "insert into orders values (1, 10.00), (2, 20.00)"
  psql -w -A -t -p 6002 -d copy -c "select pg_replication_origin_create('feed')" > /dev/null
  P=$(psql -w -A -t -p 6002 -d shop -c "select pg_current_wal_lsn()")
  psql -w -q -p 6002 -d copy -c "begin" -c "select pg_replication_origin_session_setup('feed')" -c "insert into orders values (1, 10.00)" -c "insert into orders values (2, 20.00)" -c "select pg_replication_origin_xact_setup('$P', now())" -c "commit" > /dev/null
  psql -w -A -t -p 6002 -d copy -c "select (pg_replication_origin_progress('feed', false) = '$P')::text || ' ' || (select count(*) from orders)::text" > recorded.txt
  psql -w -A -t -p 6002 -d copy -c "select (pg_replication_origin_progress('feed', false) >= '$P')::text" > skip.txt
  psql -w -p 6002 -d copy -c "insert into orders values (1, 10.00)" 2>&1 | head -2 > dup.txt
  psql -w -q -p 6002 -d copy -c "begin" -c "select pg_replication_origin_session_setup('feed')" -c "select pg_replication_origin_xact_setup('0/4000000', now())" -c "insert into orders values (3, 30.00)" -c "rollback" > /dev/null
  psql -w -A -t -p 6002 -d copy -c "select pg_replication_origin_progress('feed', false)::text || ' ' || (select count(*) from orders)::text" > applied.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "one commit, two rows and a position"
    run: cd /home/learner/lab/og-apply && test -s recorded.txt && cat recorded.txt
    expect: |
      true 2
  - name: "what a consumer asks on the way in"
    run: cd /home/learner/lab/og-apply && test -s skip.txt && cat skip.txt
    expect: |
      true
  - name: "and what applying twice costs"
    run: cd /home/learner/lab/og-apply && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "orders_pkey"
      DETAIL:  Key (id)=(1) already exists.
  - name: "a position a rollback did not take with it"
    run: cd /home/learner/lab/og-apply && test -s applied.txt && cat applied.txt
    expect: |
      0/4000000 2
```

```task
id: og-limits
title: As many as you like, and ten at a time
folder: /home/learner/lab/og-limits
timeout: 300
setup: |
  d=/home/learner/lab/og-limits
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6003 at the logical log level with a database called shop, leaving the number of active replication origins at its default. Create twelve origins called f1 to f12, then give each one a position in turn and see where that stops. Then ask the same two things of a role that can do nothing but log in. Write four files:

  1. `counts.txt` -- one line with two numbers separated by a space, how many origins the catalog holds and how many rows the status view holds once the attempts are over
  2. `refused.txt` -- one line per origin whose position could not be written, each the origin's name followed by the word refused
  3. `error.txt` -- the two lines the server produced for the last of those attempts, with the id in the error replaced by the words a number in angle brackets
  4. `denied.txt` -- two lines, the first from a login-only role trying to create an origin and the second from the same role trying to read the status view
hints:
  - 'A shell loop over the twelve names works on one line, and a failing psql can be made to print the name itself with the double pipe operator.'
  - 'The limit is not on the catalog, so count both places after the attempts rather than assuming they agree.'
  - 'The id in the error changes with how many origins were made before it, so replace it with sed.'
  - 'A role that can only log in is created with CREATE ROLE and the LOGIN attribute, and psql connects as it with the user option.'
solution: |
  cd /home/learner/lab/og-limits
  rm -f counts.txt refused.txt error.txt denied.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 6003" "unix_socket_directories = '/home/learner/lab/og-limits'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/og-limits
  timeout 90 sh -c 'until psql -w -p 6003 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6003 -d postgres -c "create database shop"
  for N in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -w -A -t -p 6003 -d shop -c "select pg_replication_origin_create('f$N')" > /dev/null; done
  for N in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -w -A -t -p 6003 -d shop -c "select pg_replication_origin_advance('f$N', '0/1000000')" > /dev/null 2>&1 || echo "f$N refused" >> refused.txt; done
  psql -w -p 6003 -d shop -c "select pg_replication_origin_advance('f12', '0/1000000')" 2>&1 | sed -E 's/ID [0-9]+/ID <a number>/' | head -2 > error.txt
  psql -w -A -t -p 6003 -d shop -c "select (select count(*) from pg_replication_origin)::text || ' ' || (select count(*) from pg_replication_origin_status)::text" > counts.txt
  psql -w -q -p 6003 -d shop -c "create role weak login"
  psql -w -p 6003 -d shop -U weak -c "select pg_replication_origin_create('f13')" 2>&1 | head -1 > denied.txt
  psql -w -p 6003 -d shop -U weak -c "select count(*) from pg_replication_origin_status" 2>&1 | head -1 >> denied.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "the catalog, and the shared memory"
    run: cd /home/learner/lab/og-limits && test -s counts.txt && cat counts.txt
    expect: |
      12 10
  - name: "where the positions stopped"
    run: cd /home/learner/lab/og-limits && test -s refused.txt && cat refused.txt
    expect: |
      f11 refused
      f12 refused
  - name: "the error, and what it suggests"
    run: cd /home/learner/lab/og-limits && test -s error.txt && cat error.txt
    expect: |
      ERROR:  could not find free replication state slot for replication origin with ID <a number>
      HINT:  Increase "max_active_replication_origins" and try again.
  - name: "and who may not"
    run: cd /home/learner/lab/og-limits && test -s denied.txt && cat denied.txt
    expect: |
      ERROR:  permission denied for function pg_replication_origin_create
      ERROR:  permission denied for view pg_replication_origin_status
```
