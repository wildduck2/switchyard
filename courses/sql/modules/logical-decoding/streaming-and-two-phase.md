---
id: streaming-and-two-phase
title: "Streaming and two-phase decoding"
summary: "Hand a consumer a transaction before it commits, and a prepared one at prepare time, and measure what each of those costs the consumer."
minutes: 50
objectives:
  - "Create a slot that decodes a prepared transaction at prepare time, and read what it produces"
  - "Say what a slot without that flag does with the same prepared transaction, and when"
  - "Measure the memory limit a decoding session has, and tell spilling from streaming in the slot's own statistics"
  - "Watch a consumer be handed changes that were then abandoned, and say what that costs whoever writes it"
  - "Compare the arrangement with a binary log whose cache spills on the writing side, and with a recorder that has nothing to undo"
---

Everything so far in this module has had one thing in common, which the first lesson stated as a rule. Nothing is handed over until a commit record arrives, and everything a transaction wrote is held in memory until then and released as one unit. That rule is what makes a logical stream safe to apply without thinking, because a consumer never sees a change that might still be rolled back.

It also has two costs. A transaction that writes a million rows is held in memory until it commits, and a consumer that has to apply a million rows gets them all at once at the end, a long time after the first of them was written. And a transaction that is prepared rather than committed, in the two-phase sense, is not handed over at the prepare, so a consumer cannot take part in the decision to commit it.

Both of those have an answer, and both answers work by breaking the rule on purpose. Streaming hands over a large transaction in blocks as it happens, before anybody knows whether it will commit. Two-phase decoding hands over a prepared transaction at the prepare, before anybody has said whether to commit it. Each is a slot setting or a plugin option away, and each moves a real cost onto the consumer, which is what this lesson measures rather than describes.

The lab is one cluster under /home/learner/lab/st on port 5986 at the logical log level with room for ten prepared transactions, a database called shop with a table orders, and a publication over it. After that there is the course MySQL server, where the same two questions have very different answers, and a SQLite file under lite.

## Two features, and the settings they need

```console runnable
$ psql -w -p 5986 -d shop -c "select name, setting, unit, context from pg_settings where name in ('logical_decoding_work_mem','max_prepared_transactions','max_logical_replication_workers','max_parallel_apply_workers_per_subscription') order by name"
                    name                     | setting | unit |  context   
---------------------------------------------+---------+------+------------
 logical_decoding_work_mem                   | 65536   | kB   | user
 max_logical_replication_workers             | 4       |      | postmaster
 max_parallel_apply_workers_per_subscription | 2       |      | sighup
 max_prepared_transactions                   | 10      |      | postmaster
(4 rows)
```

Four settings, and only the first is about decoding. The memory limit is per decoding session and is a user setting, so a session can lower it for itself, which is how every measurement in the second half of this lesson is taken. Prepared transactions have to be allowed at all before one can be made, which is a restart and is zero by default on a cluster built by hand. The last two belong to the subscriber rather than the publisher and come back at the end.

## The callbacks each one adds

The last lesson read a plugin's callbacks out of the header the server installs and left two groups of them aside. They are what these two features are made of.

```console runnable
$ grep -n "FilterPrepare\|BeginPrepare\|LogicalDecodePrepareCB\|CommitPrepared\|RollbackPrepared" /usr/include/postgresql/18/server/replication/output_plugin.h
110:typedef bool (*LogicalDecodeFilterPrepareCB) (struct LogicalDecodingContext *ctx,
117:typedef void (*LogicalDecodeBeginPrepareCB) (struct LogicalDecodingContext *ctx,
124:typedef void (*LogicalDecodePrepareCB) (struct LogicalDecodingContext *ctx,
131:typedef void (*LogicalDecodeCommitPreparedCB) (struct LogicalDecodingContext *ctx,
138:typedef void (*LogicalDecodeRollbackPreparedCB) (struct LogicalDecodingContext *ctx,
228:	LogicalDecodeFilterPrepareCB filter_prepare_cb;
229:	LogicalDecodeBeginPrepareCB begin_prepare_cb;
230:	LogicalDecodePrepareCB prepare_cb;
231:	LogicalDecodeCommitPreparedCB commit_prepared_cb;
232:	LogicalDecodeRollbackPreparedCB rollback_prepared_cb;
```

Five for two-phase. A filter the plugin uses to decline a particular prepared transaction, a begin and a prepare that bracket what the transaction wrote, and the two ends it can come to, a commit or a rollback, each arriving as its own callback possibly much later.

```console runnable
$ grep -n "LogicalDecodeStream" /usr/include/postgresql/18/server/replication/output_plugin.h
149:typedef void (*LogicalDecodeStreamStartCB) (struct LogicalDecodingContext *ctx,
157:typedef void (*LogicalDecodeStreamStopCB) (struct LogicalDecodingContext *ctx,
164:typedef void (*LogicalDecodeStreamAbortCB) (struct LogicalDecodingContext *ctx,
172:typedef void (*LogicalDecodeStreamPrepareCB) (struct LogicalDecodingContext *ctx,
180:typedef void (*LogicalDecodeStreamCommitCB) (struct LogicalDecodingContext *ctx,
187:typedef void (*LogicalDecodeStreamChangeCB) (struct LogicalDecodingContext *ctx,
196:typedef void (*LogicalDecodeStreamMessageCB) (struct LogicalDecodingContext *ctx,
207:typedef void (*LogicalDecodeStreamTruncateCB) (struct LogicalDecodingContext *ctx,
235:	LogicalDecodeStreamStartCB stream_start_cb;
236:	LogicalDecodeStreamStopCB stream_stop_cb;
237:	LogicalDecodeStreamAbortCB stream_abort_cb;
238:	LogicalDecodeStreamPrepareCB stream_prepare_cb;
239:	LogicalDecodeStreamCommitCB stream_commit_cb;
240:	LogicalDecodeStreamChangeCB stream_change_cb;
241:	LogicalDecodeStreamMessageCB stream_message_cb;
242:	LogicalDecodeStreamTruncateCB stream_truncate_cb;
```

Eight for streaming, and the shape is the same as the ordinary set with a start and a stop around each block. The interesting one is the third.

A plugin that implements none of these is not broken and not told anything. It is simply handed a prepared transaction at its commit, as if it were an ordinary one, and a large transaction in one piece at its commit, which is what every reading in this module has been doing until now. That is the default, and it is the right default.

## A prepared transaction, and a slot that was not told

The creating function's fourth argument is the one that matters here, and leaving it out is the default this module has used all along.

```console runnable
$ psql -w -p 5986 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_one','test_decoding')"
s_one
```

```console runnable
$ psql -w -p 5986 -d shop -c "select slot_name, two_phase, two_phase_at from pg_replication_slots where slot_name = 's_one'"
 slot_name | two_phase | two_phase_at 
-----------+-----------+--------------
 s_one     | f         | 
(1 row)
```

Two columns of the catalog belong to this lesson. The flag is off, and the position where two-phase decoding would start is empty.

Now a transaction that is prepared rather than committed.

```console runnable
$ psql -w -p 5986 -d shop -c "begin" -c "insert into orders values (1, 10.00)" -c "prepare transaction 'tx1'"
BEGIN
INSERT 0 1
PREPARE TRANSACTION
```

The statement ends the transaction without committing it. What it wrote is durable, the locks it took are still held, and the transaction is now a thing in the cluster with a name and no session.

```console runnable
$ psql -w -p 5986 -d shop -c "select gid, owner, database from pg_prepared_xacts"
 gid |  owner  | database 
-----+---------+----------
 tx1 | learner | shop
(1 row)
```

```console runnable
$ psql -w -p 5986 -d shop -c "select count(*) from orders where id = 1"
 count 
-------
     0
(1 row)
```

No session can see the row, including the one that wrote it, because the transaction has not committed. That is the ordinary two-phase arrangement and it is what a transaction manager coordinating two databases needs.

```console runnable
$ psql -w -p 5986 -d shop -c "select count(*) from pg_logical_slot_peek_changes('s_one', null, null)"
 count 
-------
     0
(1 row)
```

And the slot has nothing. The changes are in the log, the decoder can read them, and it will not hand them over because the rule says a transaction is released at its commit and this one has not had one.

```console runnable
$ psql -w -p 5986 -d shop -c "commit prepared 'tx1'"
COMMIT PREPARED
```

```console runnable
$ psql -w -p 5986 -d shop -c "select data from pg_logical_slot_get_changes('s_one', null, null, 'include-xids', 'off')"
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:1 amount[numeric]:10.00
 COMMIT
(3 rows)
```

There is the whole transaction, as an ordinary one, in commit order, at the moment of the commit prepared. A consumer of this slot cannot tell that it was ever prepared. The prepare is invisible, the delay between the prepare and the commit is invisible, and from the consumer's side a two-phase transaction is a transaction that took a while to commit.

## The same transaction, and a slot that was

```console runnable
$ psql -w -p 5986 -d shop -c "select * from pg_create_logical_replication_slot('s_two','test_decoding', false, true)" | sed -E 's|0/[0-9A-F]{6,}|<a position>|g'
 slot_name |    lsn    
-----------+-----------
 s_two     | <a position>
(1 row)
```

```console runnable
$ psql -w -p 5986 -d shop -c "select slot_name, two_phase, two_phase_at is not null as recorded from pg_replication_slots where slot_name = 's_two'"
 slot_name | two_phase | recorded 
-----------+-----------+----------
 s_two     | t         | t
(1 row)
```

The flag is on, and the position is recorded, which is the position from which this slot will decode prepares. A slot created before a transaction was prepared will see that prepare; one created after it will not, which is what the position is for.

```console runnable
$ psql -w -p 5986 -d shop -c "begin" -c "insert into orders values (2, 20.00)" -c "prepare transaction 'tx2'"
BEGIN
INSERT 0 1
PREPARE TRANSACTION
```

```console runnable
$ psql -w -p 5986 -d shop -c "select data from pg_logical_slot_peek_changes('s_two', null, null, 'include-xids', 'off')"
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:2 amount[numeric]:20.00
 PREPARE TRANSACTION 'tx2'
(3 rows)
```

Three lines at prepare time, and the third is a statement nobody has yet decided to honour. Everything the transaction wrote is there, named and typed exactly as an ordinary transaction's changes would be, and the line that would have said COMMIT says PREPARE TRANSACTION and carries the name the prepare gave it.

```console runnable
$ psql -w -p 5986 -d shop -c "select count(*) from orders where id = 2"
 count 
-------
     0
(1 row)
```

The row is still invisible to every session on the cluster, and a consumer of this slot has it. That sentence is the whole feature and the whole danger. A consumer that writes those changes into another database has published a transaction that may never commit.

```console runnable
$ psql -w -p 5986 -d shop -c "commit prepared 'tx2'"
COMMIT PREPARED
```

```console runnable
$ psql -w -p 5986 -d shop -c "select data from pg_logical_slot_get_changes('s_two', null, null, 'include-xids', 'off')"
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:2 amount[numeric]:20.00
 PREPARE TRANSACTION 'tx2'
 COMMIT PREPARED 'tx2'
(4 rows)
```

The commit prepared arrives later as a line of its own, naming the same transaction, and the consumer's job is to find what it did at the prepare and commit that. Which is why a consumer of a two-phase stream prepares a transaction of its own with the same name, so that the name is the only thing it has to remember.

The other slot read the same records at the same time.

```console runnable
$ psql -w -p 5986 -d shop -c "select data from pg_logical_slot_get_changes('s_one', null, null, 'include-xids', 'off')"
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:2 amount[numeric]:20.00
 COMMIT
(3 rows)
```

Three lines, an ordinary transaction, nothing about a prepare. Same log, same decoder, same records, two slots, and the difference is one boolean given when each was created.

## A prepare that was rolled back

The other end a prepared transaction can come to is the one the feature exists for.

```console runnable
$ psql -w -p 5986 -d shop -c "begin" -c "insert into orders values (3, 30.00)" -c "prepare transaction 'tx3'"
BEGIN
INSERT 0 1
PREPARE TRANSACTION
```

```console runnable
$ psql -w -p 5986 -d shop -c "rollback prepared 'tx3'"
ROLLBACK PREPARED
```

```console runnable
$ psql -w -p 5986 -d shop -c "select data from pg_logical_slot_get_changes('s_two', null, null, 'include-xids', 'off')"
           data            
---------------------------
 BEGIN
 PREPARE TRANSACTION 'tx3'
 ROLLBACK PREPARED 'tx3'
(3 rows)
```

The rollback arrives as its own line naming the transaction, which is what a consumer needs in order to roll back what it prepared. And the insert is missing, which is worth stopping on. The changes of a transaction that has already been rolled back are discarded by the decoder, and this reading happened after the rollback, so by the time the decoder reached that transaction it already knew the outcome. A consumer reading live would have had the insert at the prepare and then been told to roll it back. Reading late, this consumer is told to roll back a prepare it was never given, which is harmless and is exactly what a consumer that has been down has to be able to cope with.

```console runnable
$ psql -w -p 5986 -d shop -c "select count(*) from pg_logical_slot_get_changes('s_one', null, null)"
 count 
-------
     0
(1 row)
```

And the slot without the flag has nothing at all, because a transaction that was prepared and rolled back never committed, and nothing that never committed is handed over. Which is the trade in one line. The ordinary slot hears about a transaction only when it is certain, and hears nothing about one that was abandoned. The two-phase slot hears about it earlier, in exchange for having to be told how it ended and for being able to hold a prepared transaction of its own open in the meantime.

## The same thing in pgoutput's tags

The other plugin that ships says the same things with one-letter tags, and the last lesson established how to read them.

```console runnable
$ psql -w -p 5986 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_pg','pgoutput', false, true)"
s_pg
```

```console runnable
$ psql -w -p 5986 -d shop -c "begin" -c "insert into orders values (4, 40.00)" -c "prepare transaction 'tx4'"
BEGIN
INSERT 0 1
PREPARE TRANSACTION
```

```console runnable
$ psql -w -p 5986 -d shop -c "select chr(get_byte(data, 0)) as tag, length(data) from pg_logical_slot_peek_binary_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p', 'two_phase', 'on')"
 tag | length 
-----+--------
 b   |     33
 R   |     50
 I   |     24
 P   |     34
(4 rows)
```

Four messages for the prepared transaction. The lower case b is a begin that belongs to a prepare rather than to a commit, the relation and the insert are the same messages an ordinary transaction would carry, and the capital P is the prepare.

```console runnable
$ psql -w -p 5986 -d shop -c "commit prepared 'tx4'"
COMMIT PREPARED
```

```console runnable
$ psql -w -p 5986 -d shop -c "select chr(get_byte(data, 0)) as tag, length(data) from pg_logical_slot_get_binary_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p', 'two_phase', 'on')"
 tag | length 
-----+--------
 b   |     33
 R   |     50
 I   |     24
 P   |     34
 K   |     34
(5 rows)
```

One more message, thirty-four bytes, tagged K, which is the commit prepared. A rollback prepared is a different tag again. That is the whole of what a subscriber receives, and it is why two-phase has to be asked for when the subscription is created rather than later, since a subscriber has to be ready for messages it would otherwise never see.

## The memory limit, and what happens when it is reached

The other half of the lesson starts from the first lesson's other rule, which is that everything a transaction wrote is held in memory until its commit. It is held in a structure called the reorder buffer, and that structure has a limit.

```console runnable
$ psql -w -p 5986 -d shop -c "select setting, unit, context from pg_settings where name = 'logical_decoding_work_mem'"
 setting | unit | context 
---------+------+---------
 65536   | kB   | user
(1 row)
```

Sixty-four megabytes per decoding session, and the user context that [[configuration]] explains is what lets a session lower it, which is what makes the rest of this measurable in a lab. Now a transaction big enough to exceed a much smaller limit.

```console runnable
$ psql -w -p 5986 -d shop -q -c "insert into orders select i, i from generate_series(1000, 3000) i"
```

```console runnable
$ psql -w -p 5986 -d shop -tAc "select pg_stat_reset_replication_slot('s_one')"
```

```console runnable
$ psql -w -p 5986 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select count(*) from pg_logical_slot_peek_changes('s_one', null, null)"
SET
 count 
-------
  2006
(1 row)
```

Two thousand and six rows of output, which is what the rule promises. The transaction was handed over whole, at its commit, in one unit, and the reading had no idea anything unusual happened.

Something did.

```console runnable
$ psql -w -p 5986 -d shop -c "select spill_txns, spill_count, stream_txns, stream_count, total_txns from pg_stat_replication_slots where slot_name = 's_one'"
 spill_txns | spill_count | stream_txns | stream_count | total_txns 
------------+-------------+-------------+--------------+------------
          1 |           5 |           0 |            0 |          2
(1 row)
```

```console runnable
$ psql -w -p 5986 -d shop -c "select pg_size_pretty(spill_bytes) from pg_stat_replication_slots where slot_name = 's_one'"
 pg_size_pretty 
----------------
 268 kB
(1 row)
```

The decoder ran out of memory for that transaction and wrote it to disk. One transaction, five spills, a quarter of a megabyte of temporary files under the slot's own directory, written and read back and deleted inside that one function call. The consumer saw nothing and paid nothing. The server did the work.

That is what a large transaction costs by default, and it is the counter to watch, because a slot that is constantly spilling is a publisher doing disk work for every read. The first lesson in this module measured the same three numbers for the same reason.

## The same transaction, streamed

```console runnable
$ psql -w -p 5986 -d shop -tAc "select pg_stat_reset_replication_slot('s_one')"
```

```console runnable
$ psql -w -p 5986 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select split_part(data, ' ', 1) as word, count(*) from pg_logical_slot_peek_changes('s_one', null, null, 'include-xids', 'off', 'stream-changes', 'on') group by 1 order by 1"
SET
    word    | count 
------------+-------
 BEGIN      |     1
 COMMIT     |     1
 closing    |     5
 committing |     1
 opening    |     5
 streaming  |  2001
 table      |     1
(7 rows)
```

The same changes, the same count of row changes, and four new words. The transaction was handed over in five blocks, each with a line opening it and a line closing it, and a line at the end saying it committed. The small transaction ahead of it was not streamed at all, because it never came near the limit.

```console runnable
$ psql -w -p 5986 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select data from pg_logical_slot_peek_changes('s_one', null, null, 'include-xids', 'off', 'stream-changes', 'on') limit 3"
SET
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:4 amount[numeric]:40.00
 COMMIT
(3 rows)
```

```console runnable
$ psql -w -p 5986 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select data from pg_logical_slot_get_changes('s_one', null, null, 'include-xids', 'off', 'stream-changes', 'on') offset 2002"
SET
                   data                   
------------------------------------------
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 streaming change for transaction
 closing a streamed block for transaction
 committing streamed transaction
(13 rows)
```

The last two lines are the shape of the whole feature. Everything before them was handed over before anybody knew the transaction would commit, and the line that says it committed arrives at the end, after the last block.

```console runnable
$ psql -w -p 5986 -d shop -c "select spill_txns, spill_count, stream_txns, stream_count, total_txns from pg_stat_replication_slots where slot_name = 's_one'"
 spill_txns | spill_count | stream_txns | stream_count | total_txns 
------------+-------------+-------------+--------------+------------
          0 |           0 |           3 |           15 |          6
(1 row)
```

Nothing spilled. The five spills became five streamed blocks, and the temporary files the server was writing became bytes sent to the consumer. That is the trade exactly. The work did not disappear; it moved from the publisher's disk to the consumer's hands, which is why streaming is worth asking for when the consumer can do something useful with a partial transaction and worth leaving alone when it cannot.

```console runnable
$ psql -w -p 5986 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select chr(get_byte(data, 0)) as tag, count(*) from pg_logical_slot_get_binary_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p', 'streaming', 'on') group by 1 order by 1"
SET
 tag | count 
-----+-------
 E   |     5
 I   |  2001
 R   |     1
 S   |     5
 c   |     1
(5 rows)
```

pgoutput says the same with tags. S opens a block and E closes it, five of each, and the lower case c is the streamed commit. A subscriber that asked for streaming writes each block into a file or into a parallel apply worker as it arrives, which is where the two values of its own setting come from.

## What streaming costs the consumer

Everything above was read after the fact, out of a log whose outcomes were already decided. A streaming consumer is not in that position, and the difference is the point of the feature and its price. To measure it the limit has to apply to the process doing the decoding for a streaming program, which is a walsender rather than this session, so it goes in the file.

```console runnable
$ printf '%s\n' "logical_decoding_work_mem = '64kB'" >> p1/postgresql.conf
```

```console runnable
$ psql -w -p 5986 -d shop -tAc "select pg_reload_conf()"
t
```

```console runnable
$ timeout 30 sh -c 'until [ "$(grep -c SIGHUP p1/pg.log)" -ge 1 ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5986 -d shop -c "show logical_decoding_work_mem"
 logical_decoding_work_mem 
---------------------------
 64kB
(1 row)
```

```console runnable
$ psql -w -p 5986 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_live','test_decoding')"
s_live
```

```console runnable
$ touch live.txt
```

```console runnable
$ pg_recvlogical -p 5986 -d shop -S s_live --start -f live.txt -o stream-changes=1 -o include-xids=0 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until pgrep -x pg_recvlogical > /dev/null; do sleep 0.2; done'; echo "exit $?"
exit 0
```

The program from the last lesson, with the streaming option turned on, writing to a file, and left running. Now a transaction that writes forty-one thousand rows, waits two seconds, and abandons them.

```console runnable
$ psql -w -q -p 5986 -d shop -c "begin; insert into orders select i, i from generate_series(100000, 140000) i; select pg_sleep(2); rollback;" > /dev/null
```

```console runnable
$ timeout 60 sh -c 'until grep -q aborting live.txt; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ pkill -x pg_recvlogical
```

```console runnable
$ awk '{print $1}' live.txt | sort -u | paste -sd' ' -
aborting closing opening streaming
```

Four kinds of line. Blocks were opened and closed, changes were handed over, and then the last word, which is the one that matters.

```console runnable
$ grep -m1 '^opening' live.txt
opening a streamed block for transaction
```

```console runnable
$ grep -m1 '^streaming' live.txt
streaming change for transaction
```

```console runnable
$ grep -m1 '^closing' live.txt
closing a streamed block for transaction
```

```console runnable
$ grep -m1 '^aborting' live.txt
aborting streamed (sub)transaction
```

```console runnable
$ awk '/^streaming/ {n++} END {print (n > 1000) ? "more than a thousand changes were handed over" : "few"}' live.txt
more than a thousand changes were handed over
```

More than a thousand row changes were sent to a consumer and then withdrawn in one line. The identifiers are off, so these lines carry nothing but their shape; with identifiers on, each would name the transaction, which is how a consumer knows which of several open transactions to throw away.

```console runnable
$ psql -w -p 5986 -d shop -c "select count(*) from orders where id >= 100000"
 count 
-------
     0
(1 row)
```

Not one of those rows exists. They were written into the log, decoded, streamed to a program outside the database, and then unwritten, and a consumer that had been inserting them into another database as they arrived has just been told to undo all of it. That is the whole cost of streaming, and it is not a small one. It is why a streaming subscriber writes each block to a file and applies the lot at the commit, unless it was told to use a parallel apply worker, in which case it applies as it goes and has to be able to roll back a transaction of its own.

```console runnable
$ psql -w -p 5986 -d shop -c "select stream_txns, stream_count > 0 as blocks, spill_txns, total_txns from pg_stat_replication_slots where slot_name = 's_live'"
 stream_txns | blocks | spill_txns | total_txns 
-------------+--------+------------+------------
           1 | t      |          0 |          1
(1 row)
```

One streamed transaction, blocks counted, nothing spilled, and the slot's own statistics record it exactly as they recorded the spilling.

## And a part of a transaction

The same line appears for something subtler, and the word in brackets is the clue.

```console runnable
$ psql -w -p 5986 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_part','test_decoding')"
s_part
```

```console runnable
$ touch part.txt
```

```console runnable
$ pg_recvlogical -p 5986 -d shop -S s_part --start -f part.txt -o stream-changes=1 -o include-xids=0 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until pgrep -x pg_recvlogical > /dev/null; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -q -p 5986 -d shop -c "begin; insert into orders select i, i from generate_series(200000, 220000) i; savepoint s; insert into orders select i, i from generate_series(300000, 320000) i; rollback to savepoint s; select pg_sleep(2); commit;" > /dev/null
```

A transaction that writes twenty thousand rows, takes a savepoint, writes twenty thousand more, rolls back to the savepoint, and commits.

```console runnable
$ timeout 60 sh -c 'until grep -q committing part.txt; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ pkill -x pg_recvlogical
```

```console runnable
$ awk '{print $1}' part.txt | sort -u | paste -sd' ' -
aborting closing committing opening streaming
```

```console runnable
$ grep -c '^aborting' part.txt
1
```

```console runnable
$ psql -w -p 5986 -d shop -c "select count(*) filter (where id between 200000 and 220000) as kept, count(*) filter (where id between 300000 and 320000) as rolled_back from orders"
 kept  | rolled_back 
-------+-------------
 20001 |           0
(1 row)
```

```console runnable
$ awk '/^streaming/ {n++} END {print (n > 20000) ? "both halves were handed over" : "only one half"}' part.txt
both halves were handed over
```

Both halves were streamed, because the decoder had no way of knowing that the second half was about to be abandoned, and one abort line covers all of it. The transaction committed, so the consumer was told to commit, and the rows it has to keep are the twenty thousand and one from before the savepoint. The other twenty thousand and one were handed over, counted, and then cancelled by a single line.

A consumer that treats a streamed block as something it may apply and forget cannot do this. A savepoint rolled back inside a streamed transaction is not visible in advance, cannot be filtered out by the publisher, and arrives as an instruction to undo part of what has already been sent. Which is why the honest summary of streaming is that it does not reduce the work; it moves the hard part to the side that asked for it.

## What a subscription asks for

Both features are asked for when a subscription is created, which is the statement [[replication]] built, and the catalog records them as single letters.

```console runnable
$ psql -w -p 5986 -d shop -c "create subscription sub connection 'dbname=nope' publication p with (connect = false, streaming = parallel, two_phase = on)"
WARNING:  subscription was created, but is not connected
HINT:  To initiate replication, you must manually create the replication slot, enable the subscription, and refresh the subscription.
CREATE SUBSCRIPTION
```

```console runnable
$ psql -w -p 5986 -d shop -c "select subname, subenabled, substream, subtwophasestate, subslotname from pg_subscription"
 subname | subenabled | substream | subtwophasestate | subslotname 
---------+------------+-----------+------------------+-------------
 sub     | f          | p         | p                | sub
(1 row)
```

The subscription was created without connecting, which is the only way to look at those two columns without a publisher. Streaming is set to parallel, which is the value that applies each block as it arrives rather than buffering it to a file, and the two-phase state is pending, because a subscription cannot finish enabling two-phase until it has connected and the publisher's slot has been created with the flag. The states are not symmetrical, and that asymmetry is the whole of what the catalog has to say.

```console runnable
$ psql -w -p 5986 -d shop -c "drop subscription sub"
ERROR:  could not connect to publisher when attempting to drop replication slot "sub": connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  database "nope" does not exist
HINT:  Use ALTER SUBSCRIPTION ... DISABLE to disable the subscription, and then use ALTER SUBSCRIPTION ... SET (slot_name = NONE) to disassociate it from the slot.
```

```console runnable
$ psql -w -p 5986 -d shop -q -c "alter subscription sub disable" -c "alter subscription sub set (slot_name = none)"
```

```console runnable
$ psql -w -p 5986 -d shop -c "drop subscription sub"
DROP SUBSCRIPTION
```

Dropping the subscription needed its own repair, because dropping one normally drops the slot on the publisher, and there is no publisher. The hint names the two statements, which is worth knowing before a connection string goes wrong in earnest.

## The same job in MySQL

MySQL answers both questions, and both answers are in a different place. Its log is written at commit, so a transaction's events are buffered on the writing side rather than the reading side, and the buffer has a setting of its own.

```console runnable
$ mysql learner -e "select @@global.binlog_format, @@global.binlog_cache_size, @@global.max_binlog_cache_size"
@@global.binlog_format	@@global.binlog_cache_size	@@global.max_binlog_cache_size
ROW	32768	18446744073709547520
```

Thirty-two kilobytes per session for the transaction cache, with an upper bound that is effectively no bound at all. That is the counterpart of the decoding memory limit, except that it belongs to the session making the change rather than to the consumer reading it, and every session has one whether anybody is reading the log or not.

```console runnable
$ mysql learner -e "drop user if exists labrepl@'localhost'; create user labrepl@'localhost' identified by 'labpass'; grant replication slave on *.* to labrepl@'localhost'; show grants for labrepl@'localhost';"
Grants for labrepl@localhost
GRANT REPLICATION SLAVE ON *.* TO `labrepl`@`localhost`
```

```console runnable
$ mysql learner -e "create table st_row(id int primary key, a varchar(20)); show tables like 'st_row';"
Tables_in_learner (st_row)
st_row
```

Then the one thing MySQL does have that matches the first half of this lesson exactly, which is a prepared transaction in the external sense.

```console runnable
$ mysql learner -e "xa start 'x1'; insert into st_row values (1,'one'); xa end 'x1'; xa prepare 'x1';"
```

```console runnable
$ mysql learner -e "xa recover"
formatID	gtrid_length	bqual_length	data
1	2	0	x1
```

```console runnable
$ mysql learner -e "select count(*) from st_row"
count(*)
0
```

The transaction is prepared, the table does not have the row, and a recovery listing names the prepared transaction the way the Postgres catalog named it. So far the two engines are the same. The log is where they part.

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --get-server-public-key -h localhost -u labrepl --verbose "$(mysql learner -NB -e 'show binary log status' | cut -f1)" | grep -E "^XA|^### INSERT INTO .learner|^###   @" | tail -5
### INSERT INTO `learner`.`st_row`
###   @1=1
###   @2='one'
XA END X'7831',X'',1
XA PREPARE X'7831',X'',1
```

The rows are in the binary log already, and the two statements after them say so. The prepare is in the log at the moment of the prepare, which means a replica reading that log applies the insert and prepares its own transaction without anybody having said whether the original will commit. This is not a feature that was asked for or a flag that was set. It is how MySQL writes an external transaction, and it is on for every server with a binary log.

```console runnable
$ mysql learner -e "xa commit 'x1';"
```

```console runnable
$ mysql learner -e "select count(*) from st_row"
count(*)
1
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --get-server-public-key -h localhost -u labrepl "$(mysql learner -NB -e 'show binary log status' | cut -f1)" | grep -E "^XA" | tail -2
XA PREPARE X'7831',X'',1
XA COMMIT X'7831',X'',1
```

The commit arrives later as a statement of its own, exactly like the Postgres line, and a replica matches it to the prepare by the identifier. Which makes the comparison precise. Postgres will not decode a prepare unless the slot was created to, and MySQL has no choice in the matter, because the decision about what the log holds was taken when the log was written.

The second half of the lesson has no counterpart at all, and the reason is worth measuring.

```console runnable
$ P1=$(mysql learner -NB -e "show binary log status" | cut -f2)
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 5000; begin; insert into st_row select i, 'row' from (with recursive s(i) as (select 2 union all select i + 1 from s where i < 2000) select i from s) x; rollback;"
```

```console runnable
$ P2=$(mysql learner -NB -e "show binary log status" | cut -f2)
```

```console runnable
$ awk -v a="$P1" -v b="$P2" 'BEGIN {print (a == b) ? "the log did not grow by one byte" : "the log grew"}'
the log did not grow by one byte
```

Two thousand rows written and abandoned, and the log did not grow. There is nothing to stream because nothing is written until the commit, so no consumer of a MySQL log has ever been handed a change that was later withdrawn, and no consumer of one needs to be able to undo anything. That guarantee is free and it is absolute.

It is paid for on the writing side, which is what the cache counters are for.

```console runnable
$ mysql learner -e "show global status like 'Binlog_cache%'" | cut -f1
Variable_name
Binlog_cache_disk_use
Binlog_cache_use
```

```console runnable
$ P3=$(mysql learner -NB -e "show global status like 'Binlog_cache_use'" | cut -f2)
```

```console runnable
$ P4=$(mysql learner -NB -e "show global status like 'Binlog_cache_disk_use'" | cut -f2)
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 30000; begin; insert into st_row select i, 'row' from (with recursive s(i) as (select 2 union all select i + 1 from s where i < 20000) select i from s) x; commit;"
```

```console runnable
$ P5=$(mysql learner -NB -e "show global status like 'Binlog_cache_use'" | cut -f2)
```

```console runnable
$ P6=$(mysql learner -NB -e "show global status like 'Binlog_cache_disk_use'" | cut -f2)
```

```console runnable
$ awk -v a="$P3" -v b="$P5" 'BEGIN {print (b > a) ? "one more transaction used the cache" : "unchanged"}'
one more transaction used the cache
```

```console runnable
$ awk -v a="$P4" -v b="$P6" 'BEGIN {print (b > a) ? "and it spilled to a file" : "and it stayed in memory"}'
and it spilled to a file
```

```console runnable
$ mysql learner -e "select count(*) from st_row"
count(*)
20000
```

Twenty thousand rows in one transaction exceeded the thirty-two kilobyte cache, so the session wrote a temporary file, which is the counter that just moved. That is the same spilling the Postgres slot did, on the other side of the log, done by the session doing the work rather than by the one reading it, and paid whether or not a replica exists. Postgres pays it once per reader at read time and can be asked to send the blocks instead; MySQL pays it once per writer at write time and cannot be asked for anything, because there is no reader in the arrangement to ask.

## And in SQLite

The recorder from the last two lessons has nothing to stream and nothing to prepare, and the interesting half is what it does with a transaction that fails.

```console runnable
$ cd lite
```

```console runnable
$ sqlite3 app.db ".session open main s1" ".session s1 attach t" "begin" "update t set a = 'X' where id = 1" "rollback" ".session s1 changeset rb.bin" ".session s1 close"
ERROR: Failed to write entire 0-byte output
```

```console runnable
$ ls -l rb.bin | awk '{print $5, $9}'
0 rb.bin
```

```console runnable
$ sqlite3 app.db "select a from t where id = 1"
one
```

The recorder was open and attached, the update happened, the transaction rolled back, and there is nothing to write out at all. The file is empty, the attempt to write it is an error, and the row still holds its old value. The recorder followed the rollback and forgot what it had recorded, which it can do because it is inside the same process and the same transaction as the change.

```console runnable
$ sqlite3 app.db ".session open main s2" ".session s2 attach t" "begin" "update t set a = 'X' where id = 1" "commit" ".session s2 changeset ok.bin" ".session s2 close"
```

```console runnable
$ ls -l ok.bin | awk '{print $5, $9}'
26 ok.bin
```

```console runnable
$ od -c ok.bin
0000000   T 002 001  \0   t  \0 027  \0 001  \0  \0  \0  \0  \0  \0  \0
0000020 001 003 003   o   n   e  \0 003 001   X
0000032
```

```console runnable
$ sqlite3 app.db "select a from t where id = 1"
X
```

The same update committed gives twenty-six bytes holding the old value and the new one, which is the changeset from the last lesson in miniature. So the library never shows anybody a change that did not happen, not because it waits, but because it is on the inside and can be rolled back along with everything else.

Which is the end of the ladder this module has been climbing. SQLite is inside the transaction and cannot show you an uncommitted change. MySQL is outside it but writes nothing until the commit, so it will not. Postgres is outside it and holds everything until the commit by default, and will break that rule in two specific ways if a slot or a plugin option asks, and hands the consequence to whoever asked.

```console runnable
$ cd /home/learner/lab/st
```

```console runnable
$ psql -w -p 5986 -d shop -c "select slot_name, plugin, two_phase, active from pg_replication_slots order by slot_name"
 slot_name |    plugin     | two_phase | active 
-----------+---------------+-----------+--------
 s_live    | test_decoding | f         | f
 s_one     | test_decoding | f         | f
 s_part    | test_decoding | f         | f
 s_pg      | pgoutput      | t         | f
 s_two     | test_decoding | t         | f
(5 rows)
```

Five slots on one cluster, two of them with the flag, all of them reading one log.

## What to remember

Streaming and two-phase decoding both work by breaking the rule that nothing is handed over until a commit, and each hands the consequence of breaking it to the consumer that asked.

A slot decodes a prepared transaction at prepare time only if its fourth creation argument was true, and the catalog records the flag and the position from which prepares count.

A two-phase slot produces the transaction's changes and a PREPARE TRANSACTION line at the prepare, and a COMMIT PREPARED or ROLLBACK PREPARED line whenever the outcome is decided, which may be much later.

A slot without the flag hands over a prepared transaction as an ordinary one at the moment of its commit prepared, and hands over nothing at all for one that was rolled back.

The reorder buffer holds a transaction in memory up to `logical_decoding_work_mem`, which is sixty-four megabytes per decoding session and is a user setting, and a transaction that exceeds it spills to files under the slot's directory with nothing visible to the consumer.

Turning streaming on turns those spills into blocks sent to the consumer, which the slot's statistics count separately, so a climbing spill count and a climbing stream count mean the same pressure handled in two different places.

A streaming consumer can be handed thousands of changes and then one line telling it the transaction was abandoned, and the rows it was shown may never have existed, which is the cost of the feature in one sentence.

A savepoint rolled back inside a streamed transaction produces the same abort line for part of a transaction that did commit, so a consumer has to be able to undo part of what it has already applied.

MySQL writes an external prepare into the log at prepare time with no flag and no choice, writes nothing for a transaction that was rolled back, and pays the buffering cost in the writing session's own cache, which spills to a file on a large transaction whether or not any replica exists.

```quiz
id: st-q1
question: What does the fourth argument of pg_create_logical_replication_slot decide
options:
  - text: Whether the slot decodes a prepared transaction at the prepare rather than at its commit
    correct: true
    explain: It sets the slot's two_phase flag, which the catalog reports along with the position from which prepares count. The flag can only be given when the slot is created, which is why two-phase has to be asked for before there is anything to decode.
  - text: Whether the slot is temporary
    why: That is the third argument. A temporary slot disappears with the session that made it, which is a different lesson's subject entirely.
  - text: Whether the slot streams large transactions
    why: Streaming is not a property of the slot at all. It is an option passed to the reading function or to the streaming program, and it can be turned on and off between reads of the same slot.
  - text: Whether the slot may be read by a non-superuser
    why: Who may read a slot is decided by the replication attribute on the role, which the second lesson in this module measured. No creation argument touches it.
```

```quiz
id: st-q2
question: A transaction was prepared and then committed with COMMIT PREPARED. What does a slot without the two-phase flag produce
options:
  - text: The whole transaction as an ordinary one, at the moment of the commit prepared
    correct: true
    explain: The default rule holds, which is that a transaction is released at its commit. The prepare is invisible and so is the delay before it, so from the consumer's side a two-phase transaction is one that took a while to commit.
  - text: Nothing, because the transaction was never committed in the ordinary sense
    why: It was committed, with COMMIT PREPARED, and that is a commit record like any other. The slot produced three lines for it in the lesson.
  - text: The changes at the prepare, and a commit line later
    why: That is what the slot with the flag produced. Without the flag the consumer gets one transaction at one moment and never learns there was a prepare.
  - text: An error, because the slot cannot decode a prepared transaction
    why: Nothing refuses anything here. Both slots in the lesson read the same prepared transaction, and only the shape of what they produced differed.
```

```quiz
id: st-q3
question: A two-phase slot was read after a prepared transaction had been rolled back. The output held a begin, a PREPARE TRANSACTION and a ROLLBACK PREPARED, and no row changes. Why were the changes missing
options:
  - text: The decoder discards the changes of a transaction it already knows was aborted, and the reading happened after the rollback
    correct: true
    explain: A consumer reading live would have been given the insert at the prepare and then told to roll it back. Reading late, it is told to roll back a prepare it never received, which is harmless and is what a consumer that has been down has to cope with.
  - text: A rollback prepared removes the changes from the log
    why: Nothing removes anything from the write-ahead log. The records are still there and would still be read on a crash recovery; the decoder simply declines to hand over changes of a transaction that did not happen.
  - text: The changes were handed over earlier to a different slot
    why: Slots are independent cursors over the same records, as the second lesson in this module proved with a copy. What one slot consumed has no effect on what another is offered.
  - text: test_decoding leaves out the changes of a prepared transaction by default
    why: The same plugin printed the insert at prepare time for the transaction that went on to commit. The difference is the outcome, not the plugin.
```

```quiz
id: st-q4
question: Reading a two-phase pgoutput slot gave four messages for a prepared transaction and a fifth after COMMIT PREPARED. What is the fifth
options:
  - text: The commit prepared, as its own message with its own tag
    correct: true
    explain: The four at prepare time are a begin that belongs to a prepare, the relation, the insert and the prepare itself. The commit prepared arrives later as one more message of thirty-four bytes with a tag of its own, and a rollback prepared would arrive with a different tag again.
  - text: A second copy of the relation message
    why: The relation is sent once per decoding session and referred to by number afterwards, which the previous lesson measured. Nothing re-sends it at the commit.
  - text: A keepalive
    why: Keepalives belong to the replication protocol between a walsender and its client, not to the plugin's output, and a SQL reading of a slot has no connection to keep alive.
  - text: The whole transaction again, now that it is certain
    why: Nothing is sent twice. The subscriber already has the changes from the prepare and only needs to be told what to do with the transaction it prepared.
```

```quiz
id: st-q5
question: A two thousand row transaction was read with the decoding memory limit set to sixty-four kilobytes and no streaming option. What happened
options:
  - text: The decoder wrote the transaction to temporary files under the slot's directory and handed it over whole at its commit
    correct: true
    explain: The reading looked exactly like any other, with the same count of rows and nothing to say anything had happened. The slot's statistics recorded one spilled transaction, five spills and a quarter of a megabyte, which is the only place the work is visible.
  - text: The read failed with an out-of-memory error
    why: The limit is not a ceiling on what can be decoded. It is the point at which the decoder starts writing to disk instead of holding more in memory.
  - text: The transaction was handed over in blocks as it was read
    why: That is streaming, and it has to be asked for. Without the option the rule holds and the transaction is one unit released at its commit.
  - text: The oldest changes were dropped
    why: Nothing is ever dropped. A consumer that was offered part of a transaction and never the rest would have no way of knowing, which is exactly what the arrangement is built to prevent.
```

```quiz
id: st-q6
question: The same transaction was then read with streaming turned on. What changed in the slot's statistics
options:
  - text: The spill counters went to zero and the stream counters took their place
    correct: true
    explain: The five spills became five streamed blocks. The work did not disappear, it moved from the publisher's temporary files to bytes sent to the consumer, which is why the two sets of counters answer the same question about where the pressure is being handled.
  - text: Both sets of counters rose, because streaming spills as well
    why: A streamed block is sent rather than stored, so there is nothing to write to disk. The measurement in the lesson shows zeros on the spill side after the streamed read.
  - text: The total transaction count fell
    why: The same transactions were decoded either way. Only the manner of handing them over differed, and the total counter does not care about that.
  - text: Nothing changed, because the statistics only count what the consumer acknowledges
    why: The counters are the decoder's own and are incremented as it works. The lesson resets them between the two readings precisely so that each reading's own numbers can be read.
```

```quiz
id: st-q7
question: A streaming consumer was running when a transaction wrote forty-one thousand rows and then rolled back. What did it receive
options:
  - text: Blocks of changes as they happened, then one line saying the transaction was aborted, for rows that never existed
    correct: true
    explain: More than a thousand row changes were handed over and withdrawn by a single line, and a count of the table afterwards finds none of them. A consumer that had been applying them as they arrived has to be able to undo all of it, which is the cost of the feature in one measurement.
  - text: Nothing, because the transaction never committed
    why: That is what a consumer without streaming would have received, and it is what the default protects. Streaming is the decision to be told before the outcome is known.
  - text: The changes, and then nothing further
    why: The abort is reported as its own line, and it has to be, because a consumer with no way of hearing about the abort could not know whether to keep what it had.
  - text: An error on the connection
    why: Nothing failed. The stream carried on normally and the consumer was still running when the abort line was written to its file.
```

```quiz
id: st-q8
question: Inside a streamed transaction that did commit, a savepoint was rolled back. What did the consumer see
options:
  - text: Both halves of the transaction, one abort line for the abandoned half, and a commit, so part of what it applied has to be undone
    correct: true
    explain: The decoder had no way of knowing the second half was about to be abandoned, so it streamed it. The rows to keep are the ones written before the savepoint, and the abandoned ones were handed over, counted and cancelled by a single line.
  - text: Only the half that survived, because the publisher filters the rest
    why: The publisher cannot filter what it has already sent, and it sent the second half before the savepoint was rolled back. Both halves are in the consumer's file.
  - text: An abort, and then nothing, because the transaction was treated as abandoned
    why: The transaction committed, and the consumer was told to commit. The abort covers a part of it, which is what the word in brackets in that line is about.
  - text: Two transactions, one committed and one aborted
    why: It was one transaction with one commit. A subtransaction is not handed over as a transaction of its own, which is why the abort line has to be matched to the open streamed transaction it belongs to.
```

```quiz
id: st-q9
question: What does MySQL do with an external prepared transaction and with a transaction that is rolled back
options:
  - text: It writes the rows and the prepare into the log at prepare time with no setting to ask for it, and writes nothing at all for a rolled-back transaction
    correct: true
    explain: A replica therefore applies and prepares a transaction nobody has committed, on every server with a binary log, while a transaction that was abandoned leaves the log the same length it was. The decision about what the log holds was taken when the log was written.
  - text: It writes both at commit, so a replica never sees either
    why: The measurement shows the insert and the prepare in the log while the table still has no row. The prepare is in the log at the moment of the prepare.
  - text: It needs a flag on the replica to receive prepares
    why: There is no such flag. What the log holds is settled by the writer, and a replica reads what is there.
  - text: It streams a large transaction in blocks as it happens
    why: Nothing is written until the commit, which is why no MySQL consumer has ever been handed a change that was later withdrawn. The cost appears instead in the writing session's own cache, which spills to a file.
```

```task
id: st-prepare
title: Two slots, and one prepared transaction
folder: /home/learner/lab/st-prepare
timeout: 300
setup: |
  d=/home/learner/lab/st-prepare
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 5998 at the logical log level with room for prepared transactions, a database called shop and a table orders with an int id and a numeric amount of two decimal places. Create two slots on it with test_decoding, one ordinary and one that was told to decode prepared transactions, then prepare a transaction, read both slots, commit it, and read them again. Write four files:

  1. `flags.txt` -- two lines, each one the slot name and its two-phase flag separated by a space, in name order
  2. `plain.txt` -- one line with two numbers separated by a space, how many rows the ordinary slot returned while the transaction was only prepared and how many it returned after the commit prepared
  3. `twophase.txt` -- the three lines the two-phase slot produced while the transaction was only prepared, with transaction identifiers left out
  4. `rolled.txt` -- the three lines the two-phase slot produced for a second transaction that was prepared and then rolled back
hints:
  - 'A prepared transaction needs room reserved for it before the server starts, and the setting that reserves it cannot be changed by a reload.'
  - 'The two-phase flag is the fourth argument of the creating function, after the name, the plugin and the temporary flag.'
  - 'The ordinary slot has to be read without consuming while the transaction is still prepared, or the second number will have nothing to count.'
  - 'An identifier in the wrappers changes every run, so pass the option that leaves the transaction numbers out.'
solution: |
  cd /home/learner/lab/st-prepare
  rm -f flags.txt plain.txt twophase.txt rolled.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "max_prepared_transactions = 10" "port = 5998" "unix_socket_directories = '/home/learner/lab/st-prepare'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/st-prepare
  timeout 90 sh -c 'until psql -w -p 5998 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5998 -d postgres -c "create database shop"
  psql -w -q -p 5998 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -A -t -p 5998 -d shop -c "select slot_name from pg_create_logical_replication_slot('s_one','test_decoding')" > /dev/null
  psql -w -A -t -p 5998 -d shop -c "select slot_name from pg_create_logical_replication_slot('s_two','test_decoding', false, true)" > /dev/null
  psql -w -q -p 5998 -d shop -c "begin" -c "insert into orders values (1, 10.00)" -c "prepare transaction 'tx1'"
  A=$(psql -w -A -t -p 5998 -d shop -c "select count(*) from pg_logical_slot_peek_changes('s_one', null, null)")
  psql -w -A -t -p 5998 -d shop -c "select data from pg_logical_slot_peek_changes('s_two', null, null, 'include-xids', 'off')" > twophase.txt
  psql -w -q -p 5998 -d shop -c "commit prepared 'tx1'"
  B=$(psql -w -A -t -p 5998 -d shop -c "select count(*) from pg_logical_slot_get_changes('s_one', null, null)")
  printf '%s %s\n' "$A" "$B" > plain.txt
  psql -w -A -t -p 5998 -d shop -c "select count(*) from pg_logical_slot_get_changes('s_two', null, null)" > /dev/null
  psql -w -q -p 5998 -d shop -c "begin" -c "insert into orders values (2, 20.00)" -c "prepare transaction 'tx2'"
  psql -w -q -p 5998 -d shop -c "rollback prepared 'tx2'"
  psql -w -A -t -p 5998 -d shop -c "select data from pg_logical_slot_get_changes('s_two', null, null, 'include-xids', 'off')" > rolled.txt
  psql -w -A -t -p 5998 -d shop -c "select slot_name || ' ' || two_phase::text from pg_replication_slots order by slot_name" > flags.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "one slot was told, the other was not"
    run: cd /home/learner/lab/st-prepare && test -s flags.txt && cat flags.txt
    expect: |
      s_one false
      s_two true
  - name: "nothing, and then the whole transaction"
    run: cd /home/learner/lab/st-prepare && test -s plain.txt && cat plain.txt
    expect: |
      0 3
  - name: "the changes, at the prepare"
    run: cd /home/learner/lab/st-prepare && test -s twophase.txt && cat twophase.txt
    expect: |
      BEGIN
      table public.orders: INSERT: id[integer]:1 amount[numeric]:10.00
      PREPARE TRANSACTION 'tx1'
  - name: "a prepare that was rolled back"
    run: cd /home/learner/lab/st-prepare && test -s rolled.txt && cat rolled.txt
    expect: |
      BEGIN
      PREPARE TRANSACTION 'tx2'
      ROLLBACK PREPARED 'tx2'
```

```task
id: st-stream
title: Spilled to disk, or sent as it went
folder: /home/learner/lab/st-stream
timeout: 300
setup: |
  d=/home/learner/lab/st-stream
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 5999 at the logical log level with a database called shop and a table orders with an int id and a numeric amount of two decimal places. Create a slot on it with test_decoding, write two thousand and one rows in one transaction, then read the slot twice with the decoding memory limit set to sixty-four kilobytes, once plainly and once with streaming asked for, resetting the slot statistics before each reading. Write four files:

  1. `spilled.txt` -- one line with four fields separated by spaces, taken after the plain reading, how many transactions spilled, whether the spill count is above zero, how many transactions were streamed and whether the stream count is above zero
  2. `streamed.txt` -- the same four fields in the same order, taken after the streamed reading
  3. `words.txt` -- one line, the distinct first words of the streamed reading in order, separated by single spaces
  4. `changes.txt` -- one line with two numbers separated by a space, how many row-change lines each of the two readings produced
hints:
  - 'The memory limit is a user setting, so a set in the same psql session as the read is enough, and the quiet flag keeps the command tag out of the way.'
  - 'A peek leaves the slot where it was, so the same transaction can be read twice over.'
  - 'The statistics are per slot and are reset by a function that takes the slot name.'
  - 'A plain reading names the table on every row-change line, while a streamed one says it is streaming a change, so the two readings are counted by two different patterns.'
solution: |
  cd /home/learner/lab/st-stream
  rm -f spilled.txt streamed.txt words.txt changes.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5999" "unix_socket_directories = '/home/learner/lab/st-stream'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/st-stream
  timeout 90 sh -c 'until psql -w -p 5999 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5999 -d postgres -c "create database shop"
  psql -w -q -p 5999 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -A -t -p 5999 -d shop -c "select slot_name from pg_create_logical_replication_slot('s_one','test_decoding')" > /dev/null
  psql -w -q -p 5999 -d shop -c "insert into orders select i, i from generate_series(1000, 3000) i"
  psql -w -A -t -p 5999 -d shop -c "select pg_stat_reset_replication_slot('s_one')" > /dev/null
  A=$(psql -w -q -A -t -p 5999 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select count(*) from pg_logical_slot_peek_changes('s_one', null, null, 'include-xids', 'off') where data like 'table%'")
  psql -w -A -t -p 5999 -d shop -c "select spill_txns || ' ' || (spill_count > 0)::text || ' ' || stream_txns || ' ' || (stream_count > 0)::text from pg_stat_replication_slots where slot_name = 's_one'" > spilled.txt
  psql -w -A -t -p 5999 -d shop -c "select pg_stat_reset_replication_slot('s_one')" > /dev/null
  B=$(psql -w -q -A -t -p 5999 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select count(*) from pg_logical_slot_peek_changes('s_one', null, null, 'include-xids', 'off', 'stream-changes', 'on') where data like 'streaming%'")
  psql -w -A -t -p 5999 -d shop -c "select spill_txns || ' ' || (spill_count > 0)::text || ' ' || stream_txns || ' ' || (stream_count > 0)::text from pg_stat_replication_slots where slot_name = 's_one'" > streamed.txt
  printf '%s %s\n' "$A" "$B" > changes.txt
  psql -w -q -A -t -p 5999 -d shop -c "set logical_decoding_work_mem = '64kB'" -c "select distinct split_part(data, ' ', 1) from pg_logical_slot_get_changes('s_one', null, null, 'include-xids', 'off', 'stream-changes', 'on') order by 1" | paste -sd' ' - > words.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "written to disk, and handed over whole"
    run: cd /home/learner/lab/st-stream && test -s spilled.txt && cat spilled.txt
    expect: |
      1 true 0 false
  - name: "sent as it was read, and nothing stored"
    run: cd /home/learner/lab/st-stream && test -s streamed.txt && cat streamed.txt
    expect: |
      0 false 1 true
  - name: "what a streamed reading is made of"
    run: cd /home/learner/lab/st-stream && test -s words.txt && cat words.txt
    expect: |
      closing committing opening streaming
  - name: "the same changes, either way"
    run: cd /home/learner/lab/st-stream && test -s changes.txt && cat changes.txt
    expect: |
      2001 2001
```

```task
id: st-abort
title: Changes that were handed over and withdrawn
folder: /home/learner/lab/st-abort
timeout: 300
setup: |
  d=/home/learner/lab/st-abort
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6000 at the logical log level with a decoding memory limit of sixty-four kilobytes, a database called shop and a table orders with an int id and a numeric amount of two decimal places. Create a slot on it with test_decoding, start a streaming consumer in the background that asks for streaming and writes to a file, then write forty-one thousand rows in one transaction and roll it back. Write four files:

  1. `words.txt` -- one line, the distinct first words of the consumer's file in order, separated by single spaces
  2. `aborted.txt` -- the first line of the consumer's file that says the transaction was abandoned
  3. `rows.txt` -- one number, how many of those rows are in the table afterwards
  4. `handed.txt` -- the one line a count of the streamed changes prints, saying whether more than a thousand of them were handed over
hints:
  - 'The limit has to be in the configuration file before the cluster starts, since a transaction has to exceed it before anything is streamed.'
  - 'The consumer goes into the background with its own output redirected, and the file it writes has to exist before anything waits on it.'
  - 'A transaction that is rolled back immediately may finish before the consumer has been handed anything, so hold it open for a couple of seconds before the rollback.'
  - 'Wait for the word the abort line starts with to appear in the file rather than for a number of lines, and stop the consumer by name once it is there.'
solution: |
  cd /home/learner/lab/st-abort
  rm -f words.txt aborted.txt rows.txt handed.txt live.txt live.err p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "logical_decoding_work_mem = '64kB'" "port = 6000" "unix_socket_directories = '/home/learner/lab/st-abort'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/st-abort
  timeout 90 sh -c 'until psql -w -p 6000 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6000 -d postgres -c "create database shop"
  psql -w -q -p 6000 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -A -t -p 6000 -d shop -c "select slot_name from pg_create_logical_replication_slot('s_live','test_decoding')" > /dev/null
  touch live.txt
  pg_recvlogical -d shop -p 6000 --slot s_live --start -f live.txt -o stream-changes=1 -o include-xids=0 > live.err 2>&1 &
  timeout 60 sh -c 'until pgrep -x pg_recvlogical > /dev/null; do sleep 1; done'
  psql -w -q -p 6000 -d shop -c "begin; insert into orders select i, i from generate_series(100000, 140000) i; select pg_sleep(2); rollback;" > /dev/null
  timeout 120 sh -c 'until grep -q aborting /home/learner/lab/st-abort/live.txt; do sleep 1; done'
  pkill -KILL -x pg_recvlogical
  timeout 60 sh -c 'until [ "$(pgrep -c -x pg_recvlogical)" = "0" ]; do sleep 1; done'
  awk '{print $1}' live.txt | sort -u | paste -sd' ' - > words.txt
  grep -m1 '^aborting' live.txt > aborted.txt
  psql -w -A -t -p 6000 -d shop -c "select count(*) from orders where id >= 100000" > rows.txt
  awk '/^streaming/ {n++} END {print (n > 1000) ? "more than a thousand changes were handed over" : "few"}' live.txt > handed.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "what the consumer was handed"
    run: cd /home/learner/lab/st-abort && test -s words.txt && cat words.txt
    expect: |
      aborting closing opening streaming
  - name: "and what it was then told"
    run: cd /home/learner/lab/st-abort && test -s aborted.txt && cat aborted.txt
    expect: |
      aborting streamed (sub)transaction
  - name: "rows that never existed"
    run: cd /home/learner/lab/st-abort && test -s rows.txt && cat rows.txt
    expect: |
      0
  - name: "how much of it had already gone"
    run: cd /home/learner/lab/st-abort && test -s handed.txt && cat handed.txt
    expect: |
      more than a thousand changes were handed over
```
