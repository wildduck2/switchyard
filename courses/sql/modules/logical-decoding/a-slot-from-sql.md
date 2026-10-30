---
id: a-slot-from-sql
title: "A slot from SQL"
summary: "Create a logical slot, read changes out of it with a function call, and find out what the one word of difference between a peek and a get costs you."
minutes: 55
objectives:
  - "Create a logical slot and meet the four refusals, including the PG18 allowlist of output plugins"
  - "Tell a peek from a get by what each one does to the slot's confirmed flush position"
  - "Stop a stream early with upto_lsn and upto_nchanges, and say why the count is approximate"
  - "Explain what a consumer must do about a column that reads unchanged-toast-datum"
  - "Compare the arrangement with reading MySQL's binary log and with a cursor row in SQLite"
---

The last lesson created a slot and read it, and spent most of its time on what the server does behind that. This one is about the reading itself. Everything here happens in an ordinary SQL session with ordinary function calls, which is the slowest way to consume a change stream and by far the best way to learn what the stream is.

There is one thing worth saying before any of it. A slot is a position the server remembers on your behalf, and the functions in this lesson move that position. Two of them move it by reading, one moves it without reading, and one of them moves it even when the transaction you called it in rolls back. By the end of the lesson all four of those will have been measured, because the difference between them is the difference between a consumer that loses changes and one that does not.

The lab is one cluster under /home/learner/lab/sq on port 5983, at the logical log level, with max_replication_slots set deliberately low at four so that the limit can be reached on purpose. It has three tables, orders with an id and an amount, audit with an id and a note, and wide, whose third column holds six thousand four hundred characters for one section near the middle. Later there is the course MySQL server on 3306 and a SQLite file under lite.

## The functions, and what they take

There are four functions for reading a logical slot, and the names differ in exactly two places.

```console runnable
$ psql -w -p 5983 -d shop -c "select proname, pg_get_function_arguments(oid) as arguments from pg_proc where proname like 'pg_logical_slot%' order by proname" -x
-[ RECORD 1 ]------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_logical_slot_get_binary_changes
arguments | slot_name name, upto_lsn pg_lsn, upto_nchanges integer, VARIADIC options text[] DEFAULT '{}'::text[], OUT lsn pg_lsn, OUT xid xid, OUT data bytea
-[ RECORD 2 ]------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_logical_slot_get_changes
arguments | slot_name name, upto_lsn pg_lsn, upto_nchanges integer, VARIADIC options text[] DEFAULT '{}'::text[], OUT lsn pg_lsn, OUT xid xid, OUT data text
-[ RECORD 3 ]------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_logical_slot_peek_binary_changes
arguments | slot_name name, upto_lsn pg_lsn, upto_nchanges integer, VARIADIC options text[] DEFAULT '{}'::text[], OUT lsn pg_lsn, OUT xid xid, OUT data bytea
-[ RECORD 4 ]------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_logical_slot_peek_changes
arguments | slot_name name, upto_lsn pg_lsn, upto_nchanges integer, VARIADIC options text[] DEFAULT '{}'::text[], OUT lsn pg_lsn, OUT xid xid, OUT data text
```

Read the two axes. A peek leaves the slot where it was and a get moves it forward, which is the whole of the first distinction and the subject of its own section below. The text form hands you the plugin's output as text and the binary form hands it to you as bytea, which matters only for plugins that produce a binary protocol, pgoutput being the one that does.

The three arguments are the same for all four. The slot name is required. The second and third are both ways of asking the stream to stop early, by position and by count, and null for both means read everything there is. The fourth is variadic, which is why options are passed as a flat list of alternating names and values rather than as a record of any kind, and why a misspelled option name is a runtime error from the plugin rather than a syntax error from the parser.

The functions that manage a slot rather than read it are a separate set.

```console runnable
$ psql -w -p 5983 -d shop -c "select proname, pg_get_function_arguments(oid) as arguments from pg_proc where proname in ('pg_create_logical_replication_slot','pg_copy_logical_replication_slot','pg_replication_slot_advance','pg_drop_replication_slot','pg_logical_emit_message') order by proname, 2" -x
-[ RECORD 1 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_copy_logical_replication_slot
arguments | src_slot_name name, dst_slot_name name, OUT slot_name name, OUT lsn pg_lsn
-[ RECORD 2 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_copy_logical_replication_slot
arguments | src_slot_name name, dst_slot_name name, temporary boolean, OUT slot_name name, OUT lsn pg_lsn
-[ RECORD 3 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_copy_logical_replication_slot
arguments | src_slot_name name, dst_slot_name name, temporary boolean, plugin name, OUT slot_name name, OUT lsn pg_lsn
-[ RECORD 4 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_create_logical_replication_slot
arguments | slot_name name, plugin name, temporary boolean DEFAULT false, twophase boolean DEFAULT false, failover boolean DEFAULT false, OUT slot_name name, OUT lsn pg_lsn
-[ RECORD 5 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_drop_replication_slot
arguments | name
-[ RECORD 6 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_logical_emit_message
arguments | transactional boolean, prefix text, message bytea, flush boolean DEFAULT false
-[ RECORD 7 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_logical_emit_message
arguments | transactional boolean, prefix text, message text, flush boolean DEFAULT false
-[ RECORD 8 ]---------------------------------------------------------------------------------------------------------------------------------------------------------------
proname   | pg_replication_slot_advance
arguments | slot_name name, upto_lsn pg_lsn, OUT slot_name name, OUT end_lsn pg_lsn
```

Four things in that listing are worth marking now. The create function takes a plugin name and three booleans, and the first of those three, temporary, has a section of its own later. The copy function comes in three overloads which differ in how much of the source slot they let you override. The advance function takes a position and returns one, and reads nothing whatever. The emit function comes in a text form and a bytea form and writes something into the log that was never a row, which is the last section before the comparisons.

Then the three settings this lesson depends on.

```console runnable
$ psql -w -p 5983 -d shop -c "select name, setting from pg_settings where name in ('wal_level', 'max_replication_slots', 'output_plugin_libraries') order by name"
          name           |         setting         
-------------------------+-------------------------
 max_replication_slots   | 4
 output_plugin_libraries | pgoutput, test_decoding
 wal_level               | logical
(3 rows)
```

The first two have been seen before. The third is new in PostgreSQL 18 and is the one to notice, because it is an allowlist. An output plugin is a shared library the server loads into a walsender, so before 18 the ability to create a slot was the ability to name any library on the machine and have the server load it. Now the library has to be in that list, and the list ships holding the two plugins that come with the server and nothing else.

## Creating one, and the four refusals

Creating a slot is one function call, and it reports the position the slot starts at.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name, lsn from pg_create_logical_replication_slot('s1', 'test_decoding')"
 slot_name |    lsn    
-----------+-----------
 s1        | 0/1BB6490
(1 row)
```

That position is where the decoder will begin, which is to say that changes committed before this moment are not in the slot and never will be. A slot is not a history of the database. It is a bookmark that starts where you put it.

Now the four ways it is refused, because between them they are most of what goes wrong. First, a plugin the server will not load.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name from pg_create_logical_replication_slot('s9', 'nosuchplugin')"
ERROR:  library "nosuchplugin" may not be used as an output plugin
HINT:  If it is safe for all REPLICATION users to use this library as an output plugin, add it to "output_plugin_libraries" and reload the server configuration.
```

The error names the library and the hint names the setting, which is the allowlist from the section above. Notice what the hint says and does not say. It does not say the library is missing. It says that if it is safe for all replication users to use it, add it to the list and reload. A library that is not on disk at all produces a different error from the loader, but a library that is on disk and not on the list produces this one, and the difference matters when somebody has just installed an extension and cannot work out why its plugin is unavailable.

Second, a name the server will not have.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name from pg_create_logical_replication_slot('Bad Name', 'test_decoding')"
ERROR:  replication slot name "Bad Name" contains invalid character
HINT:  Replication slot names may only contain lower case letters, numbers, and the underscore character.
```

Lower case letters, numbers and the underscore. That is the whole of the character set, and the reason is that a slot name becomes a directory name under pg_replslot, which is visible in a later section. Anything a filesystem might treat specially, including a space and including an upper case letter on a case insensitive filesystem, is refused at the point of creation rather than being allowed to cause trouble later.

Third, a name that is already taken.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name from pg_create_logical_replication_slot('s1', 'test_decoding')"
ERROR:  replication slot "s1" already exists
```

Slot names are unique across the cluster, not within a database, even though a logical slot belongs to one database. This is the error an application gets when it is restarted and tries to create the slot it already has, and the right response to it is usually to carry on, because the slot being there is the thing you wanted.

Fourth, and the one that stops a production system, the limit. Three more slots take this cluster to its configured maximum of four.

```console runnable
$ psql -w -q -p 5983 -d shop -c "select pg_create_logical_replication_slot('a2', 'test_decoding')" > /dev/null
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "select pg_create_logical_replication_slot('a3', 'test_decoding')" > /dev/null
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "select pg_create_logical_replication_slot('a4', 'test_decoding')" > /dev/null
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as slots, (select setting from pg_settings where name = 'max_replication_slots') as the_limit from pg_replication_slots"
 slots | the_limit 
-------+-----------
     4 | 4
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name from pg_create_logical_replication_slot('a5', 'test_decoding')"
ERROR:  all replication slots are in use
HINT:  Free one or increase "max_replication_slots".
```

All replication slots are in use, and free one or increase the setting. The number being counted is every slot of every kind in the cluster, physical and logical together, so a cluster with three standbys streaming from slots and a max_replication_slots of four has room for exactly one logical slot and no warning that it is the last one. The setting needs a restart, which is why this refusal tends to arrive at the worst possible time. Dropping the three extras puts the cluster back where it was.

```console runnable
$ psql -w -q -p 5983 -d shop -c "select pg_drop_replication_slot('a2')" > /dev/null
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "select pg_drop_replication_slot('a3')" > /dev/null
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "select pg_drop_replication_slot('a4')" > /dev/null
```

What the catalog says about the slot that remains is worth one reading, because two of its columns are the subject of the next section.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name, plugin, slot_type, database, temporary, active from pg_replication_slots" -x
-[ RECORD 1 ]------------
slot_name | s1
plugin    | test_decoding
slot_type | logical
database  | shop
temporary | f
active    | f
```

The type is logical and the plugin is the one named at creation. The database is shop, which is why this slot can only be read from shop, proved in the last lesson. Temporary is false and active is false, and both of those have their own section below.

```console runnable
$ psql -w -p 5983 -d shop -c "select restart_lsn = confirmed_flush_lsn as the_same, wal_status from pg_replication_slots where slot_name = 's1'"
 the_same | wal_status 
----------+------------
 f        | reserved
(1 row)
```

Those two positions are not the same and the difference is the point of the next section. The restart position is the oldest log record the decoder might still need. The confirmed flush position is how far the consumer has said it is finished. The status word reserved means the server is keeping the log from the restart position onwards, which is the promise a slot exists to make.

## One word of difference

Three statements against one keyed row, which between them produce every kind of row change there is.

```console runnable
$ psql -w -q -p 5983 -d shop -c "insert into orders values (1, 10.00)"
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "update orders set amount = 11.00 where id = 1"
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "delete from orders where id = 1"
```

Before reading any of it, record where the slot is now, so that the effect of each kind of read can be measured rather than described.

```console runnable
$ P1=$(psql -w -A -t -p 5983 -d shop -c "select confirmed_flush_lsn from pg_replication_slots where slot_name = 's1'")
```

Then peek at the stream. The include-xids option is set to zero throughout this lesson, because the default prints a transaction number on the BEGIN and COMMIT lines and those numbers are different every time the lab is built, which makes the output impossible to compare against anything.

```console runnable
$ psql -w -p 5983 -d shop -c "select data from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
                              data                               
-----------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[bigint]:1 amount[numeric]:10.00
 COMMIT
 BEGIN
 table public.orders: UPDATE: id[bigint]:1 amount[numeric]:11.00
 COMMIT
 BEGIN
 table public.orders: DELETE: id[bigint]:1
 COMMIT
(9 rows)
```

Nine rows for three statements. Each transaction is wrapped in its own BEGIN and COMMIT because each statement ran on its own, and the three middle lines are the three kinds of change. The insert carries every column with its type. The update carries the new row. The delete carries the key and nothing else, which is the replica identity doing its work and is the subject of a whole lesson in [[replication]].

Now peek again.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_the_second_time from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 rows_the_second_time 
----------------------
                    9
(1 row)
```

The same nine rows. A peek is a read with no side effect on the slot, which the position proves.

```console runnable
$ psql -w -p 5983 -d shop -c "select confirmed_flush_lsn = '$P1' as where_it_was_before_the_peeks from pg_replication_slots where slot_name = 's1'"
 where_it_was_before_the_peeks 
-------------------------------
 t
(1 row)
```

Exactly where it was. Two peeks have happened and the slot has not moved an inch. Now the other function.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_from_the_get from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0')"
 rows_from_the_get 
-------------------
                 9
(1 row)
```

The same nine rows, counted this time. And immediately again.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_from_the_next_get from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0')"
 rows_from_the_next_get 
------------------------
                      0
(1 row)
```

Nothing. The changes are gone, not from the log, which still holds them, but from this slot's idea of what is outstanding.

```console runnable
$ psql -w -p 5983 -d shop -c "select confirmed_flush_lsn = '$P1' as unmoved, confirmed_flush_lsn > '$P1' as moved_forward from pg_replication_slots where slot_name = 's1'"
 unmoved | moved_forward 
---------+---------------
 f       | t
(1 row)
```

The confirmed flush position moved forward, and that is the entire difference between the two function names. A peek shows you the stream. A get shows you the stream and then promises the server that you have dealt with it, and the server's response to that promise is to stop offering those changes and to let the log behind them be recycled.

Which means the choice between the two words is a choice about where the risk sits. A get hands you rows and forgets them in the same breath, so if your process dies between receiving the rows and writing them somewhere durable, nobody has them. A peek lets you write first and then come back, which is safe and costs a second call, and is also why the function that does the second half of that job without re-reading anything exists and gets its own section below.

## Where the stream stops

Three more rows, this time three separate inserts so that there are three transactions to cut between.

```console runnable
$ psql -w -q -p 5983 -d shop -c "insert into orders values (2, 20.00)"
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "insert into orders values (3, 30.00)"
```

```console runnable
$ psql -w -q -p 5983 -d shop -c "insert into orders values (4, 40.00)"
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_waiting from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 rows_waiting 
--------------
            9
(1 row)
```

Nine rows waiting again. The third argument is a count of rows, and asking for one row behaves like this.

```console runnable
$ psql -w -p 5983 -d shop -c "select data from pg_logical_slot_peek_changes('s1', null, 1, 'include-xids', '0')"
                              data                               
-----------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[bigint]:2 amount[numeric]:20.00
 COMMIT
(3 rows)
```

Three rows for a request of one, and that is not a bug. The count is checked between output rows, and when it is reached the decoder finishes the transaction it is in the middle of, because handing a consumer half a transaction would be handing it changes that might still be rolled back. So the count is a floor rather than a ceiling, and the stream always ends at a commit.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_for_two from pg_logical_slot_peek_changes('s1', null, 2, 'include-xids', '0')"
 rows_for_two 
--------------
            3
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_for_five from pg_logical_slot_peek_changes('s1', null, 5, 'include-xids', '0')"
 rows_for_five 
---------------
             6
(1 row)
```

A request of two gives three rows, the same single transaction. A request of five gives six, which is two whole transactions, because the fifth row falls inside the second one. If you want a hard limit on how much a call returns, this argument is not it. What it is good for is keeping one call from decoding a gigantic backlog in a single gulp, where the only thing you need is a rough bound.

The second argument is a position rather than a count, and it is exact. Take the position of the first transaction's commit.

```console runnable
$ L1=$(psql -w -A -t -p 5983 -d shop -c "select lsn from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0') where data = 'COMMIT' order by lsn limit 1")
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_up_to_that_commit from pg_logical_slot_peek_changes('s1', '$L1', null, 'include-xids', '0')"
 rows_up_to_that_commit 
------------------------
                      3
(1 row)
```

Three rows, the first transaction and nothing else. A transaction whose commit is at or before the given position is included and the rest are not, which makes this the argument to use when a consumer has been told by something else in the system how far it is allowed to go. The two can be combined, in which case the stream stops at whichever comes first.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as still_waiting from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 still_waiting 
---------------
             9
(1 row)
```

And all nine are still there, because every call in this section was a peek.

## What the options change

The default for include-xids is on, which is worth seeing stated rather than asserted.

```console runnable
$ psql -w -p 5983 -d shop -c "select data like 'BEGIN %' as the_default_carries_a_number from pg_logical_slot_peek_changes('s1', null, null) where data like 'BEGIN%' limit 1"
 the_default_carries_a_number 
------------------------------
 t
(1 row)
```

That is a BEGIN line with something after it, and what follows is the transaction number. Turning the option off leaves the bare keywords.

```console runnable
$ psql -w -p 5983 -d shop -c "select data from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0') limit 3"
                              data                               
-----------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[bigint]:2 amount[numeric]:20.00
 COMMIT
(3 rows)
```

Two more options are worth knowing. The first puts the commit time on the COMMIT line, which is the only place a consumer can get it from.

```console runnable
$ psql -w -p 5983 -d shop -c "select data like 'COMMIT (at %' as the_commit_carries_a_time from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0', 'include-timestamp', '1') where data like 'COMMIT%' limit 1"
 the_commit_carries_a_time 
---------------------------
 t
(1 row)
```

The time itself is different on every run, so what is printed here is the shape of the line rather than its content. A consumer that cares when a transaction committed, and a lot of them do, has to ask for this and parse it out of a text line, which is one of several reasons that a real consumer uses pgoutput and a binary protocol instead of this plugin.

The last two readings are about size and type.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows, pg_size_pretty(sum(length(data))) as text_size from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 rows | text_size 
------+-----------
    9 | 222 bytes
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows, pg_typeof(data) as column_type from pg_logical_slot_peek_binary_changes('s1', null, null, 'include-xids', '0') group by 2"
 rows | column_type 
------+-------------
    9 | bytea
(1 row)
```

Two hundred and twenty two bytes of text for nine changes to one small table. The text is generous, because it names the schema and the table and every column and every type on every row, and that cost is the price of being able to read it. The binary functions return the same nine rows with the data column typed as bytea rather than text, and what is in those bytes is entirely up to the plugin. For a plugin that produces text, as this one does, the binary form buys nothing. For pgoutput it is the replication protocol itself, which is what the next two lessons are about.

## A column that did not change

Drain the slot, and then look at the one table in this lab that was built for this section.

```console runnable
$ psql -w -q -p 5983 -d shop -c "select count(*) from pg_logical_slot_get_changes('s1', null, null)" > /dev/null
```

```console runnable
$ psql -w -p 5983 -d shop -c "select pg_column_size(big) as stored_size, length(big) as characters from wide where id = 1"
 stored_size | characters 
-------------+------------
        6400 |       6400
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select reltoastrelid <> 0 as has_a_toast_table from pg_class where relname = 'wide'"
 has_a_toast_table 
-------------------
 t
(1 row)
```

Six thousand four hundred characters, stored at six thousand four hundred bytes, and the table has a TOAST table. A value that does not fit comfortably in a page is compressed and, if that is not enough, moved out of the row into a side table, which is the subject of a section in [[physical-storage]]. This value is hexadecimal text, which compresses badly enough that the compression does not save it, so it lives out of line. That is the whole setup, and the reason for it is the next output.

Update the small column and leave the big one completely alone.

```console runnable
$ psql -w -q -p 5983 -d shop -c "update wide set small = 'changed' where id = 1"
```

```console runnable
$ psql -w -p 5983 -d shop -c "select substring(data from 1 for 95) as data from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0') where data like 'table%'"
                                             data                                              
-----------------------------------------------------------------------------------------------
 table public.wide: UPDATE: id[bigint]:1 small[text]:'changed' big[text]:unchanged-toast-datum
(1 row)
```

That is the most important line in this lesson. The row change carries the new value of the column that changed, and for the column that did not change it carries the word unchanged-toast-datum instead of six thousand four hundred characters. The server does this because the old value was never rewritten. An update writes a new row version, and for an out of line value that has not changed, the new version points at the same TOAST entry the old one did, so there is nothing in the log to decode and the plugin says so.

The consequence lands on whoever is writing the consumer. If you are applying these changes to a copy of the table then it is harmless, because the column you are not given is the column you must not change. If you are building anything else, a feed or a search index or a message on a queue, then a change arriving with a hole in it is a problem you have to solve, and the only ways to solve it are to go and read the current row from the database yourself or to stop using out of line columns in the tables you are publishing. There is no option that fills it in for you, because the value is genuinely not in the log.

Update the big column itself and the whole thing travels.

```console runnable
$ psql -w -q -p 5983 -d shop -c "update wide set big = big || 'tail' where id = 1"
```

```console runnable
$ psql -w -p 5983 -d shop -c "select length(data) as data_length from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0') where data like 'table%'"
 data_length 
-------------
        6478
(1 row)
```

Six thousand four hundred and seventy eight characters for one row change, nearly thirty times the size of the nine changes earlier in the lesson. Which is the other half of the same fact. A wide column costs nothing on an update that does not touch it and costs its entire length on an update that does.

## A get that was rolled back

This section is short and it is the one to remember. Write one row.

```console runnable
$ psql -w -q -p 5983 -d shop -c "insert into audit values (1, 'one')"
```

Then read the slot with the consuming function, inside an explicit transaction, and roll that transaction back.

```console runnable
$ psql -w -p 5983 -d shop -c "begin" -c "select count(*) as rows_read from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0')" -c "rollback"
BEGIN
 rows_read 
-----------
         3
(1 row)

ROLLBACK
```

Three rows were read, and the transaction that read them was abandoned. Now ask what is left in the slot.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as left_in_the_slot from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 left_in_the_slot 
------------------
                0
(1 row)
```

Nothing. The rollback did not give the changes back.

The reason is that a slot lives in shared memory and on disk outside any transaction, as it has to, because it is the record of what a consumer has received and that record has to survive a crash. So the position it holds is not part of your transaction and is not rolled back with it, and a get whose transaction fails has still consumed.

Which makes a particular shape of consumer silently lossy. If the plan is to read changes with a get, insert them into a table in the same transaction, and commit, then every failure of that transaction after the read loses exactly the changes it read, with nothing anywhere recording that it happened. The fix is to use a peek, write what you read, commit that, and only then move the slot forward, which is what the next section is for.

## Moving a slot without reading it

Write one row so that there is something outstanding.

```console runnable
$ psql -w -q -p 5983 -d shop -c "insert into audit values (2, 'two')"
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as waiting from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 waiting 
---------
       3
(1 row)
```

Three rows waiting. Now move the slot to the end of the log without reading anything at all.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name, end_lsn = pg_current_wal_lsn() as at_the_end from pg_replication_slot_advance('s1', pg_current_wal_lsn())"
 slot_name | at_the_end 
-----------+------------
 s1        | t
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as waiting_after_the_advance from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 waiting_after_the_advance 
---------------------------
                         0
(1 row)
```

The function returns the slot name and the position it ended at, and the changes are gone. Nothing decoded them and nothing saw them. That is the function to pair with a peek, because it is the second half of a safe consumer, and it is also the function to use when a consumer has been down for a week and the right answer is to give up on the backlog rather than process it.

It is one way only.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name from pg_replication_slot_advance('s1', '0/1000000')" 2>&1 | sed -E 's/minimum is [0-9A-F]+\/[0-9A-F]+/minimum is <the slot position>/'
ERROR:  cannot advance replication slot to 0/1000000, minimum is <the slot position>
```

Cannot advance to that position, and the minimum is where the slot already is. A slot moves forward and never back, which is worth saying plainly because people reach for this function hoping to replay something and it will not do that. Once a change has been confirmed, by a get or by an advance, no function in the server will offer it again. If you need to go back, you need a slot that was created before the thing you want to read, which is the next section.

## A copy of a slot

A slot can be copied, and the copy starts where the original is.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name, lsn = (select confirmed_flush_lsn from pg_replication_slots where slot_name = 's1') as starts_where_s1_is from pg_copy_logical_replication_slot('s1', 's1copy')"
 slot_name | starts_where_s1_is 
-----------+--------------------
 s1copy    | t
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name, plugin, temporary from pg_replication_slots order by slot_name"
 slot_name |    plugin     | temporary 
-----------+---------------+-----------
 s1        | test_decoding | f
 s1copy    | test_decoding | f
(2 rows)
```

Two slots now, both logical, both on test_decoding, neither temporary. From this moment they are completely independent cursors over the same log. Write one row and both of them see it.

```console runnable
$ psql -w -q -p 5983 -d shop -c "insert into audit values (3, 'three')"
```

```console runnable
$ psql -w -p 5983 -d shop -c "select (select count(*) from pg_logical_slot_peek_changes('s1', null, null)) as s1, (select count(*) from pg_logical_slot_peek_changes('s1copy', null, null)) as s1copy"
 s1 | s1copy 
----+--------
  3 |      3
(1 row)
```

Consume it from one of them.

```console runnable
$ psql -w -q -p 5983 -d shop -c "select count(*) from pg_logical_slot_get_changes('s1', null, null)" > /dev/null
```

```console runnable
$ psql -w -p 5983 -d shop -c "select (select count(*) from pg_logical_slot_peek_changes('s1', null, null)) as s1, (select count(*) from pg_logical_slot_peek_changes('s1copy', null, null)) as s1copy"
 s1 | s1copy 
----+--------
  0 |      3
(1 row)
```

One slot is empty and the other still holds the same three changes, which is the point. A copy is how you give a second consumer the same starting position without asking the first one to wait, and it is also the nearest thing the server has to a mark you can go back to, because a copy taken now and left alone is a position you can still read from after the original has moved on. What it costs is what every slot costs, which is that the server cannot recycle the log either of them still needs, so a forgotten copy holds the log exactly as firmly as a forgotten original.

```console runnable
$ psql -w -q -p 5983 -d shop -c "select pg_drop_replication_slot('s1copy')" > /dev/null
```

## A slot that lives as long as a session

The third argument to the create function is temporary, and what it means is exactly what it says. Create one and read the catalog in the same session.

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name from pg_create_logical_replication_slot('temp1', 'test_decoding', true)" -c "select slot_name, temporary, active, active_pid = pg_backend_pid() as held_by_this_session from pg_replication_slots where slot_name = 'temp1'"
 slot_name 
-----------
 temp1
(1 row)

 slot_name | temporary | active | held_by_this_session 
-----------+-----------+--------+----------------------
 temp1     | t         | t      | t
(1 row)
```

Temporary is true, and so is active, and the process holding it is this one. That second part is the part people do not expect. A temporary slot is acquired by the session that created it and stays acquired for as long as that session lives, which has two consequences, one in the next output and one in the one after.

Here is the first. A new session, a moment later.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as slots_named_temp1 from pg_replication_slots where slot_name = 'temp1'"
 slots_named_temp1 
-------------------
                 0
(1 row)
```

Gone. The session ended, so the slot ended with it. A temporary slot is the right thing for anything that wants a change stream for the length of a connection and wants the server to clean up if the connection drops, and it is the wrong thing for anything that wants to come back tomorrow and carry on.

The second consequence needs two sessions at once. Start one in the background that creates a temporary slot and then does nothing for eight seconds.

```console runnable
$ printf '%s\n' "select pg_create_logical_replication_slot('temp2', 'test_decoding', true);" "select pg_sleep(8);" > /home/learner/lab/sq/hold.sql
```

```console runnable
$ psql -w -q -p 5983 -d shop -f /home/learner/lab/sq/hold.sql > /home/learner/lab/sq/hold.out 2>&1 < /dev/null &
```

```console runnable
$ sleep 3
```

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name, temporary, active, active_pid is not null as has_a_pid from pg_replication_slots order by slot_name"
 slot_name | temporary | active | has_a_pid 
-----------+-----------+--------+-----------
 s1        | f         | f      | f
 temp2     | t         | t      | t
(2 rows)
```

From outside, the temporary slot is visible, it is marked active, and it has a process id. And it cannot be touched.

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) from pg_logical_slot_peek_changes('temp2', null, null)" 2>&1 | sed -E 's/PID [0-9]+/PID <a number>/'
ERROR:  replication slot "temp2" is active for PID <a number>
```

```console runnable
$ psql -w -p 5983 -d shop -c "select pg_drop_replication_slot('temp2')" 2>&1 | sed -E 's/PID [0-9]+/PID <a number>/'
ERROR:  replication slot "temp2" is active for PID <a number>
```

Active for a process id, twice, once for a read and once for a drop. A slot may have one consumer at a time and that is enforced in shared memory rather than by any kind of lock you can see in pg_locks. This is the error an application gets when two copies of it are started by mistake, and it is also the error you get when an earlier consumer has not actually exited yet, which is worth knowing because the natural reaction to a consumer that seems stuck is to start another one.

A temporary slot is on disk while it exists, in the same place as any other.

```console runnable
$ ls /home/learner/lab/sq/p1/pg_replslot
s1
temp2
```

Two directories, one per slot, named after the slot, which is why the character set for slot names is what it is. Wait for the background session to finish and both the catalog row and the directory are gone.

```console runnable
$ wait
```

```console runnable
$ psql -w -p 5983 -d shop -c "select slot_name, temporary from pg_replication_slots order by slot_name"
 slot_name | temporary 
-----------+-----------
 s1        | f
(1 row)
```

```console runnable
$ ls /home/learner/lab/sq/p1/pg_replslot
s1
```

Which is the cleanest statement of the difference. A permanent slot survives a disconnection, a restart and a crash, and holds the log until somebody drops it. A temporary slot survives nothing, and that is the feature.

## Who is allowed to

Reading a slot is not an ordinary select, and the server says so. Make a role with nothing but the ability to log in.

```console runnable
$ psql -w -q -p 5983 -d shop -c "create role reader login"
```

```console runnable
$ psql -w -p 5983 -d shop -c "set role reader" -c "select count(*) from pg_logical_slot_peek_changes('s1', null, null)"
SET
ERROR:  permission denied to use replication slots
DETAIL:  Only roles with the REPLICATION attribute may use replication slots.
```

```console runnable
$ psql -w -p 5983 -d shop -c "set role reader" -c "select slot_name from pg_create_logical_replication_slot('mine', 'test_decoding')"
SET
ERROR:  permission denied to use replication slots
DETAIL:  Only roles with the REPLICATION attribute may use replication slots.
```

Permission denied to use replication slots, with a detail line naming the attribute. Both the read and the create are refused, and notice what the refusal is not about. It is not about who owns the slot, and it is not about privileges on the tables whose rows are in it. Which is the thing to think about before granting the attribute, because a role that can read a logical slot can read every change to every table in the database, whatever the grants on those tables say. The attribute is discussed with the rest of the role attributes in [[roles-and-security]].

```console runnable
$ psql -w -q -p 5983 -d shop -c "drop role reader"
```

## A message that is not a row

The last function writes something into the log that no table was involved in.

```console runnable
$ psql -w -p 5983 -d shop -c "select pg_logical_emit_message(true, 'myapp', 'a transactional message') is not null as written"
 written 
---------
 t
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select data from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0')"
                                      data                                       
---------------------------------------------------------------------------------
 BEGIN
 COMMIT
 BEGIN
 COMMIT
 BEGIN
 message: transactional: 1 prefix: myapp, sz: 23 content:a transactional message
 COMMIT
(7 rows)
```

The message comes out of the stream inside its own BEGIN and COMMIT, with the transactional flag, the prefix, the size in bytes and the content. The two empty transactions ahead of it are the create role and drop role from the section above, which is the thing the last lesson established about data definition, arriving here as a reminder that a slot reports every transaction that commits in its database whether or not any of them touched a table.

The prefix is the point of the whole feature. It is how a consumer tells its own messages from somebody else's, and the convention is to use something nobody else would, because every consumer of this slot sees every message regardless of prefix and is expected to ignore the ones that are not its.

The first argument is the interesting one. A transactional message is written as part of the transaction that emitted it, so it arrives in order with the rows around it and it does not arrive at all if the transaction rolls back, which makes it the way to put a marker in a change stream that means something to the application. A non transactional message is written immediately and arrives whether anything commits or not, and it comes with a trap.

```console runnable
$ psql -w -p 5983 -d shop -c "select pg_logical_emit_message(false, 'myapp', 'not flushed') is not null as written"
 written 
---------
 t
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select count(*) as rows_in_the_slot from pg_logical_slot_peek_changes('s1', null, null, 'include-xids', '0')"
 rows_in_the_slot 
------------------
                0
(1 row)
```

The message was written and the slot has nothing in it. Which is not a bug and is the fourth argument. A non transactional message is written to the WAL buffer and nothing has flushed it, and decoding never reads past the flush position, so the message is in the log and out of reach. Emit another one with the flush argument set and both arrive.

```console runnable
$ psql -w -p 5983 -d shop -c "select pg_logical_emit_message(false, 'myapp', 'flushed', true) is not null as written"
 written 
---------
 t
(1 row)
```

```console runnable
$ psql -w -p 5983 -d shop -c "select data from pg_logical_slot_get_changes('s1', null, null, 'include-xids', '0')"
                                data                                 
---------------------------------------------------------------------
 message: transactional: 0 prefix: myapp, sz: 11 content:not flushed
 message: transactional: 0 prefix: myapp, sz: 7 content:flushed
(2 rows)
```

Two messages, both with the transactional flag at zero, and neither of them inside a BEGIN and COMMIT, because neither of them belongs to a transaction. The first one, the message that was invisible a moment ago, came out as soon as something else flushed the log past it. Which is the shape of the bug this causes in real life. A non transactional message emitted without the flush argument from an otherwise idle application appears to vanish, and then turns up minutes later when somebody writes a row, and nothing in between reports anything wrong.

## The same job in MySQL

MySQL has the stream and has nothing like the slot, and this section is about what that trade feels like from the consumer's side. The settings first, on the course server.

```console runnable
$ mysql -NB -e "select @@log_bin as log_bin, @@binlog_format as format, @@binlog_row_image as row_image"
1	ROW	FULL
```

The binary log is on, it holds row changes, and the row image is full. Nothing had to be enabled and nothing had to be created, which was the point of the comparison in the last lesson. Take note of where the log is now, so that what follows can be read from there.

```console runnable
$ F1=$(mysql -NB -e "show binary log status" | cut -f1)
```

```console runnable
$ P2=$(mysql -NB -e "show binary log status" | cut -f2)
```

Then three row changes, as two statements.

```console runnable
$ mysql slotlab -e "insert into audit values (1, 'one'), (2, 'two')"
```

```console runnable
$ mysql slotlab -e "update audit set note = 'ONE' where id = 1"
```

And read the log from the position recorded before them.

```console runnable
$ mysql -NB -e "show binlog events in '$F1' from $P2" | awk '{print $3}'
Anonymous_Gtid
Query
Table_map
Write_rows
Xid
Anonymous_Gtid
Query
Table_map
Update_rows
Xid
```

Ten events for two statements, and the shape repeats. Each transaction opens with an identifier, carries a query event for the BEGIN, a table map event that says which table the rows belong to, one event holding the rows themselves, and closes with an Xid event which is the commit. Only the event types are printed here because the other columns are byte offsets and server identifiers that differ from run to run, but the structure is the whole point. A consumer of this log is reading events of known types, and the work Postgres does at read time was done by MySQL at write time.

Now the difference that matters. Read it again, twice.

```console runnable
$ mysql -NB -e "show binlog events in '$F1' from $P2" | awk '{print $3}' | md5sum
6164f0d89db701a1599aec8c023b2885  -
```

```console runnable
$ mysql -NB -e "show binlog events in '$F1' from $P2" | awk '{print $3}' | md5sum
6164f0d89db701a1599aec8c023b2885  -
```

The same bytes both times, and you could do it a thousand times more. There is nothing on the server that remembers you read it, because there is nothing on the server that is tracking a reader at all. The limit clause works the same way and takes the same events from the same place every time.

```console runnable
$ mysql -NB -e "show binlog events in '$F1' from $P2 limit 4" | awk '{print $3}'
Anonymous_Gtid
Query
Table_map
Write_rows
```

Which means the position is yours to keep. On a real MySQL replica it is kept on the replica, in a table the applier updates as it goes, and the source is told about it only so that it can report lag. The source's own view of who is connected is empty here because nothing is.

```console runnable
$ mysql -NB -e "select count(*) as rows_on_this_server from performance_schema.replication_connection_configuration"
0
```

So the arrangement inverts. In Postgres the consumer's position lives on the server, which is what makes the server able to protect the log the consumer needs and able to refuse a second consumer, and is also what makes a forgotten consumer fill a disk. In MySQL the consumer's position lives with the consumer, which costs nothing on the server and protects nothing either, so the failure mode is the opposite one.

```console runnable
$ mysql -NB -e "show binlog events in 'nosuchfile.000001' from 4" 2>&1
ERROR 1220 (HY000) at line 1: Error when executing command SHOW BINLOG EVENTS: Could not find target log
```

That error is what the opposite failure looks like. A consumer that comes back after the file it was reading has been purged gets told the log could not be found, and the only repair is to rebuild it from a dump, because nothing was holding that file for it. A Postgres consumer in the same situation finds its slot invalidated, which is the subject of the last lesson of this module, and the difference between the two is which side of the connection was asked to make a promise.

## And in SQLite

There is no log to read here and no server to remember anything, so the exercise is to build the position by hand and see what it is made of. The schema is a table, a change log fed by triggers, and one row holding how far a consumer has got.

```console runnable
$ printf '%s\n' "create table orders (id integer primary key, amount real);" "create table changelog (seq integer primary key autoincrement, op text, id integer);" "create table cursor_pos (name text primary key, last_seen integer);" "insert into cursor_pos values ('consumer', 0);" "create trigger o_i after insert on orders begin insert into changelog (op, id) values ('I', new.id); end;" "create trigger o_u after update on orders begin insert into changelog (op, id) values ('U', new.id); end;" > /home/learner/lab/sq/lite/schema.sql
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db < /home/learner/lab/sq/lite/schema.sql
```

The triggers are the decoder, as they were in the last lesson, and they are discussed properly in [[triggers]]. The cursor_pos table is the slot, with everything else stripped away. Write some rows.

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db "insert into orders values (1, 10.0), (2, 20.0); update orders set amount = 11.0 where id = 1;"
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db "select seq, op, id from changelog order by seq"
1|I|1
2|I|2
3|U|1
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db "select last_seen from cursor_pos where name = 'consumer'"
0
```

Three changes logged, and a consumer that has seen none of them. Now consume them the way a consumer should, in one transaction that both reads the changes and records that it read them.

```console runnable
$ printf '%s\n' "begin;" "select seq, op, id from changelog where seq > (select last_seen from cursor_pos where name = 'consumer') order by seq;" "update cursor_pos set last_seen = (select max(seq) from changelog) where name = 'consumer';" "commit;" > /home/learner/lab/sq/lite/consume.sql
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db < /home/learner/lab/sq/lite/consume.sql
1|I|1
2|I|2
3|U|1
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db "select last_seen from cursor_pos where name = 'consumer'"
3
```

Which is the arrangement the Postgres section above could not have. The read and the position are in the same transaction, in the same file, under the same commit, so the two cannot disagree. Prove it by failing on purpose. One more change, then a transaction that reads it and moves the cursor and then rolls back.

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db "insert into orders values (3, 30.0);"
```

```console runnable
$ printf '%s\n' "begin;" "select count(*) as unread from changelog where seq > (select last_seen from cursor_pos where name = 'consumer');" "update cursor_pos set last_seen = (select max(seq) from changelog) where name = 'consumer';" "rollback;" > /home/learner/lab/sq/lite/rollback.sql
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db < /home/learner/lab/sq/lite/rollback.sql
1
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db "select last_seen from cursor_pos where name = 'consumer'"
3
```

```console runnable
$ sqlite3 /home/learner/lab/sq/lite/app.db "select count(*) as still_waiting from changelog where seq > (select last_seen from cursor_pos where name = 'consumer')"
1
```

The change was read, the cursor was moved, the transaction failed, and the cursor is exactly where it was. The change is still waiting.

That is the opposite of what the same experiment did against a slot earlier in this lesson, and the reason is worth stating in one sentence. Here the position is a row in the same database as the data, so it is transactional. In Postgres the position is in the server's shared memory and its own file on disk, so it is not. Everything that follows from that is a consequence. Postgres can promise to keep the log a consumer has not read, because the server knows where the consumer is. SQLite cannot promise anything, because nothing outside your transaction knows a consumer exists, but your transaction gets exactly once for free, and nothing in this lesson gave you that.

What SQLite does not give you is any of the rest of it. Nobody stops a second consumer sharing that one cursor row and skipping each other's changes. Nobody trims the change log, so it grows until somebody writes the code to delete from it, and deleting from it too early is the same mistake as advancing a slot too early. And losing the cursor row means losing the position, which in Postgres takes dropping a slot and here takes one careless delete.

## What to remember

A slot is a position the server keeps for you, and the four reading functions differ in two ways only, whether they move that position and whether they hand you text or bytes.

A peek shows you the stream and leaves the position alone. A get shows you the stream and moves the position past it, which is a promise the server acts on immediately by letting the log behind it go.

A get inside a transaction that rolls back has still consumed, because the slot is outside your transaction. A consumer that reads and writes in one transaction loses exactly what it read every time that transaction fails, and nothing reports it.

The safe shape is therefore a peek, a durable write of what you read, a commit, and then pg_replication_slot_advance to move the slot. The advance reads nothing and decodes nothing, and it only ever moves forward.

upto_nchanges is approximate, because the stream always finishes the transaction it is in the middle of. upto_lsn is exact, and includes every transaction whose commit is at or before the position given.

An update to a row with an out of line column that did not change carries unchanged-toast-datum in place of that column's value. Applying the change to a copy of the table is fine. Anything else has to go and read the current row, because the value is not in the log.

A temporary slot is held by the session that created it, is refused to anybody else while that session lives, and is gone the moment it ends. That is the feature, not a limitation.

Creating a slot is refused for a plugin that is not in output_plugin_libraries, for a name with anything but lower case letters and digits and underscores in it, for a name that exists, and when max_replication_slots is reached, which counts physical and logical slots together and needs a restart to change.

Reading any slot needs the REPLICATION attribute, and a role that has it can read every change to every table in the database whatever the table grants say.

pg_logical_emit_message puts a marker in the stream that no table was involved in. The transactional form arrives in order with the rows and disappears if the transaction rolls back; the non transactional form arrives whatever happens, but needs its flush argument or it sits invisible in the log until something else flushes it.

MySQL inverts the whole arrangement by keeping the reader's position with the reader. Reading the binary log twice gives the same events twice, the server protects nothing, and a reader that comes back too late is told the file does not exist.

```quiz
id: sq-q1
question: A consumer calls pg_logical_slot_get_changes, inserts the rows it got into a table, and the insert fails with a constraint violation, so the transaction rolls back. What has happened to those changes?
options:
  - text: They are consumed, because the slot's position is not part of the transaction
    correct: true
    explain: The lesson ran exactly that experiment. A get of three rows inside a transaction that rolled back left the slot with nothing in it. The slot lives in shared memory and on disk outside any transaction, because it has to survive a crash.
  - text: They are still in the slot, because the rollback undid the read
    why: The peek after the rollback returned zero rows. Nothing was given back.
  - text: They are still in the slot, but only until the next checkpoint
    why: A checkpoint has nothing to do with it. The confirmed flush position moved when the function ran and the rollback did not move it back.
  - text: Postgres refuses the function inside an explicit transaction block for this reason
    why: It is allowed, which is what makes the trap possible. The transaction ran, the function returned three rows, and the rollback succeeded.
```

```quiz
id: sq-q2
question: What is the safe shape for a consumer that must not lose changes if it crashes?
options:
  - text: Peek, write what you read and commit that, then move the slot forward with pg_replication_slot_advance
    correct: true
    explain: A peek has no effect on the slot's position, so the changes are still there if the process dies. The advance is the second half of the job and reads nothing, so it costs no decoding work.
  - text: Get the changes and write them in the same transaction, so the two succeed or fail together
    why: They do not fail together. The write is transactional and the slot's position is not, so a failed transaction loses what it read.
  - text: Get the changes with upto_nchanges set low enough that a failure loses only a few
    why: It bounds the loss rather than preventing it, and not even reliably, since the count is approximate and always finishes the transaction it is in.
  - text: Peek the changes and then drop and recreate the slot at the new position
    why: A new slot starts where it is created, so everything written between the peek and the recreation is lost, and the gap is invisible.
```

```quiz
id: sq-q3
question: A call with upto_nchanges set to 2 returned three rows, and a call with it set to 5 returned six. Why?
options:
  - text: The count is checked between rows and the stream always finishes the transaction it is in
    correct: true
    explain: Handing a consumer part of a transaction would be handing it changes that might still roll back, so the decoder completes the transaction it is in the middle of. The count is a floor, not a ceiling.
  - text: The BEGIN and COMMIT lines are not counted, so the real counts were 1 and 3
    why: Then a request of 2 would have returned two changes and part of a third transaction. The returned rows were whole transactions of three rows each.
  - text: The count applies per transaction rather than to the call
    why: A request of 5 returned two transactions of three rows. A per transaction limit of five would have returned all three.
  - text: The option is only a hint and the server ignores it when the backlog is small
    why: It was not ignored. A request of 2 returned one transaction out of the three that were waiting.
```

```quiz
id: sq-q4
question: An update changed one small column of a row whose other column holds six thousand characters stored out of line. What does the change stream carry for the column that did not change?
options:
  - text: The words unchanged-toast-datum, because the old value was never rewritten and so is not in the log
    correct: true
    explain: An update writes a new row version that points at the same TOAST entry as the old one, so there is nothing for the decoder to read. The plugin says so in place of the value.
  - text: The full six thousand characters, since the row image is complete
    why: That is what the next update in the lesson produced, the one that changed the big column. The update that left it alone carried the marker instead.
  - text: A null, which the consumer is expected to treat as unchanged
    why: A null would be indistinguishable from a column that was actually set to null. The marker exists precisely so that the two can be told apart.
  - text: Nothing at all, with the column omitted from the line
    why: The column is named on the line. What is in place of its value is the marker.
```

```quiz
id: sq-q5
question: Your feed consumer needs the current value of a wide column on every update to a published table. What are the real options?
options:
  - text: Read the current row from the database yourself, or stop storing that column out of line
    correct: true
    explain: The value is genuinely not in the log, so nothing in the decoder can supply it. Either the consumer goes and gets it, or the table is changed so the value stays in the row.
  - text: Set the table's replica identity to full, which puts the old row in the log
    why: Replica identity controls what identifies the old row for an update or delete. It does not cause an unchanged out of line value to be written again.
  - text: Pass force-binary so the plugin emits the raw datum
    why: The binary functions change the type of the data column, not what the log contains. The value is still not there to be emitted.
  - text: Use pgoutput instead, which carries the whole row
    why: Both plugins read the same records. The marker is a fact about the WAL, not about how a plugin formats what it finds.
```

```quiz
id: sq-q6
question: A monitoring script creates a temporary logical slot, reads it, and the connection drops. A colleague asks how to clean the slot up. What do you tell them?
options:
  - text: There is nothing to clean up, because a temporary slot is dropped when the session that created it ends
    correct: true
    explain: The lesson created one and found it gone from the next session, with its directory under pg_replslot gone too. A temporary slot survives nothing, which is the whole feature.
  - text: Drop it from any session once the connection has gone
    why: There is no row left to drop. The slot and its on disk directory both disappeared with the session.
  - text: It has to be dropped by a superuser because its owning session is gone
    why: Ownership is not the issue. The slot no longer exists at all.
  - text: It will be dropped at the next checkpoint
    why: Nothing waits for a checkpoint. The slot goes when the session goes.
```

```quiz
id: sq-q7
question: Two copies of an application were started by mistake and the second one reports that the slot is active for a process id. What does that tell you?
options:
  - text: A slot has one consumer at a time, and another process is holding this one right now
    correct: true
    explain: The check is in shared memory and applies to reading and to dropping alike. The lesson got the same error for a peek and for a drop while a background session held the slot.
  - text: A lock is held in pg_locks that will time out
    why: There is no lock to wait on and nothing times out. The error comes back immediately from the attempt to acquire the slot.
  - text: The slot is corrupt and must be dropped and recreated
    why: It is in perfectly good order. The error is the ordinary one for a slot that somebody else has.
  - text: The first consumer has finished but has not committed
    why: There is nothing to commit. The slot is released when the consuming process lets it go, not at a commit.
```

```quiz
id: sq-q8
question: An application emits a non transactional message with pg_logical_emit_message and the consumer never sees it, although nothing reports an error. The database is otherwise idle. What is the most likely cause?
options:
  - text: The flush argument was left at its default, so the message is in the log but past the flush position
    correct: true
    explain: The lesson emitted one without the flush argument and the slot had nothing in it. The same message came out later, when a second emit with flush set pushed the log past it.
  - text: Non transactional messages are not decoded at all
    why: Both messages arrived in the end, with their transactional flag printed as zero.
  - text: The consumer is filtering on a prefix that does not match
    why: Every consumer of a slot sees every message whatever the prefix. Filtering is the consumer's own job, not the server's.
  - text: A non transactional message is only delivered if a transaction commits afterwards
    why: It does not belong to a transaction at all, and it came out with no BEGIN or COMMIT around it. What it was waiting for was a flush.
```

```quiz
id: sq-q9
question: What is the structural difference between reading a Postgres slot and reading MySQL's binary log?
options:
  - text: The Postgres server keeps the reader's position, so it can protect the log and refuse a second reader; MySQL keeps nothing and the reader keeps its own position
    correct: true
    explain: The same range of the binary log was read twice and gave identical events, with nothing on the server recording it. A Postgres get moved the slot and the next get returned nothing.
  - text: Both servers keep the reader's position, but MySQL keeps it in the performance schema
    why: The connection configuration table on that server had no rows, because nothing was connected. A replica's position is kept on the replica.
  - text: MySQL reads cannot be repeated either, because the events are consumed as they are read
    why: Two identical readings of the same range proved otherwise, and a limit clause took the same events from the same place every time.
  - text: Postgres protects the log and MySQL does too, through its own retention setting
    why: A retention setting is a policy about age, not a promise to a particular reader. The lesson's missing file error is what a reader that came back too late is told.
```

```task
id: sq-create
title: Creating a slot, and four refusals
folder: /home/learner/lab/sq-create
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sq-create
  rm -f /home/learner/lab/sq-create/slot.txt /home/learner/lab/sq-create/plugin.txt /home/learner/lab/sq-create/name.txt /home/learner/lab/sq-create/full.txt
goal: |
  Build one cluster on port 5991 at the logical log level with room for exactly four replication slots, create a logical slot, and then collect the four refusals the create function produces. Write four files:

  1. `slot.txt` -- one line with three words, the slot's plugin, its type and the database it belongs to
  2. `plugin.txt` -- both lines the server produces when you name an output plugin it will not load
  3. `name.txt` -- both lines the server produces when you ask for a slot whose name has a capital letter and a space in it
  4. `full.txt` -- both lines the server produces when the slot limit has been reached
hints:
  - The log level and the slot limit are both postmaster settings, so write them into postgresql.conf before the first start.
  - The slot limit counts every slot in the cluster. Create slots until the next one is refused rather than guessing how many are already there.
  - Name a plugin that certainly does not exist on this machine. The refusal is about an allowlist, not about the file, and the hint names the setting.
  - Capture both the error line and the hint line by redirecting standard error into the file along with standard output.
solution: |
  cd /home/learner/lab/sq-create
  rm -f slot.txt plugin.txt name.txt full.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5991" "max_replication_slots = 4" "unix_socket_directories = '/home/learner/lab/sq-create'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/sq-create
  timeout 90 sh -c 'until psql -w -p 5991 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5991 -d postgres -c "create database shop"
  psql -w -q -p 5991 -d shop -c "select pg_create_logical_replication_slot('feed', 'test_decoding')" > /dev/null
  psql -w -p 5991 -d shop -tAc "select plugin || ' ' || slot_type || ' ' || database from pg_replication_slots where slot_name = 'feed'" > slot.txt
  psql -w -p 5991 -d shop -c "select pg_create_logical_replication_slot('other', 'no_such_plugin')" > plugin.txt 2>&1
  psql -w -p 5991 -d shop -c "select pg_create_logical_replication_slot('Bad Name', 'test_decoding')" > name.txt 2>&1
  for N in f2 f3 f4; do psql -w -q -p 5991 -d shop -c "select pg_create_logical_replication_slot('$N', 'test_decoding')" > /dev/null 2>&1; done
  psql -w -p 5991 -d shop -c "select pg_create_logical_replication_slot('f5', 'test_decoding')" > full.txt 2>&1
  cat slot.txt plugin.txt name.txt full.txt
checks:
  - name: "the slot, as the catalog reports it"
    run: cd /home/learner/lab/sq-create && test -s slot.txt && cat slot.txt
    expect: |
      test_decoding logical shop
  - name: "a plugin the server will not load"
    run: cd /home/learner/lab/sq-create && test -s plugin.txt && cat plugin.txt
    expect: |
      ERROR:  library "no_such_plugin" may not be used as an output plugin
      HINT:  If it is safe for all REPLICATION users to use this library as an output plugin, add it to "output_plugin_libraries" and reload the server configuration.
  - name: "a name the server will not have"
    run: cd /home/learner/lab/sq-create && test -s name.txt && cat name.txt
    expect: |
      ERROR:  replication slot name "Bad Name" contains invalid character
      HINT:  Replication slot names may only contain lower case letters, numbers, and the underscore character.
  - name: "and the limit"
    run: cd /home/learner/lab/sq-create && test -s full.txt && cat full.txt
    expect: |
      ERROR:  all replication slots are in use
      HINT:  Free one or increase "max_replication_slots".
```

```task
id: sq-read
title: A peek, a get, and a column that did not change
folder: /home/learner/lab/sq-read
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sq-read
  rm -f /home/learner/lab/sq-read/changes.txt /home/learner/lab/sq-read/peek.txt /home/learner/lab/sq-read/get.txt /home/learner/lab/sq-read/toast.txt
goal: |
  Build one cluster on port 5992 at the logical log level with a table of orders and a table whose third column holds several thousand characters of hexadecimal text, create a logical slot with the readable output plugin, and measure what each kind of read does. Write four files:

  1. `changes.txt` -- the three row-change lines that an insert, an update and a delete on one keyed row produce, in order, with the transaction wrappers left out
  2. `peek.txt` -- one line with two words, the number of rows a second peek returns and whether the slot's confirmed flush position is still where it was before the first one
  3. `get.txt` -- one line with two numbers, the rows the first get returns and the rows the next get returns
  4. `toast.txt` -- the one row-change line produced by an update that changes a small column of the wide table and leaves the long one alone, cut to its first ninety five characters
hints:
  - Turn the transaction identifiers off with the include-xids option set to zero, or the BEGIN and COMMIT lines will carry numbers that differ on every run.
  - Record the slot's confirmed flush position into a shell variable before any reading, then compare the column against it afterwards.
  - The long value has to resist compression or it will stay in the row and the update will carry it. Several hundred md5 hashes joined together is enough.
  - The row-change lines are the ones whose text begins with the word table, which makes them easy to filter from the wrappers.
solution: |
  cd /home/learner/lab/sq-read
  rm -f changes.txt peek.txt get.txt toast.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5992" "unix_socket_directories = '/home/learner/lab/sq-read'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/sq-read
  timeout 90 sh -c 'until psql -w -p 5992 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5992 -d postgres -c "create database shop"
  psql -w -q -p 5992 -d shop -c "create table orders (id bigint primary key, amount numeric(10,2))"
  psql -w -q -p 5992 -d shop -c "create table wide (id bigint primary key, small text, big text)"
  psql -w -q -p 5992 -d shop -c "insert into wide select 1, 'short', (select string_agg(md5(g::text), '') from generate_series(1, 200) g)"
  psql -w -q -p 5992 -d shop -c "select pg_create_logical_replication_slot('feed', 'test_decoding')" > /dev/null
  psql -w -q -p 5992 -d shop -c "insert into orders values (1, 10.00)"
  psql -w -q -p 5992 -d shop -c "update orders set amount = 11.00 where id = 1"
  psql -w -q -p 5992 -d shop -c "delete from orders where id = 1"
  B1=$(psql -w -p 5992 -d shop -tAc "select confirmed_flush_lsn from pg_replication_slots where slot_name = 'feed'")
  psql -w -p 5992 -d shop -tAc "select data from pg_logical_slot_peek_changes('feed', null, null, 'include-xids', '0') where data like 'table%'" > changes.txt
  R1=$(psql -w -p 5992 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feed', null, null, 'include-xids', '0')")
  psql -w -p 5992 -d shop -tAc "select '$R1' || ' ' || (confirmed_flush_lsn = '$B1')::text from pg_replication_slots where slot_name = 'feed'" > peek.txt
  G1=$(psql -w -p 5992 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('feed', null, null, 'include-xids', '0')")
  G2=$(psql -w -p 5992 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('feed', null, null, 'include-xids', '0')")
  printf '%s %s\n' "$G1" "$G2" > get.txt
  psql -w -q -p 5992 -d shop -c "update wide set small = 'changed' where id = 1"
  psql -w -p 5992 -d shop -tAc "select substring(data from 1 for 95) from pg_logical_slot_get_changes('feed', null, null, 'include-xids', '0') where data like 'table%'" > toast.txt
  cat changes.txt peek.txt get.txt toast.txt
checks:
  - name: "three kinds of change, in order"
    run: cd /home/learner/lab/sq-read && test -s changes.txt && cat changes.txt
    expect: |
      table public.orders: INSERT: id[bigint]:1 amount[numeric]:10.00
      table public.orders: UPDATE: id[bigint]:1 amount[numeric]:11.00
      table public.orders: DELETE: id[bigint]:1
  - name: "a peek leaves the slot where it was"
    run: cd /home/learner/lab/sq-read && test -s peek.txt && cat peek.txt
    expect: |
      9 true
  - name: "and a get does not"
    run: cd /home/learner/lab/sq-read && test -s get.txt && cat get.txt
    expect: |
      9 0
  - name: "the column that did not change"
    run: cd /home/learner/lab/sq-read && test -s toast.txt && cat toast.txt
    expect: |
      table public.wide: UPDATE: id[bigint]:1 small[text]:'changed' big[text]:unchanged-toast-datum
```

```task
id: sq-cursor
title: The slot as a position
folder: /home/learner/lab/sq-cursor
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sq-cursor
  rm -f /home/learner/lab/sq-cursor/advanced.txt /home/learner/lab/sq-cursor/back.txt /home/learner/lab/sq-cursor/copy.txt /home/learner/lab/sq-cursor/rollback.txt
goal: |
  Build one cluster on port 5993 at the logical log level with a table of orders, create a logical slot with the readable output plugin, and prove four things about the position it holds. Write four files:

  1. `advanced.txt` -- one line with two numbers, the rows waiting in the slot before and after you move it to the end of the log without reading it
  2. `back.txt` -- the one line the server produces when you try to move the slot backwards, with the position it names replaced by the words the slot position
  3. `copy.txt` -- one line with four numbers, the rows waiting in the original and in a copy of it after one new transaction, then the same two counts after the original alone has been consumed
  4. `rollback.txt` -- one line with two numbers, the rows a consuming read returns inside a transaction that then rolls back, and the rows left in the slot afterwards
hints:
  - One of these functions moves a slot forward and decodes nothing at all. It takes a position, and the current end of the log is a perfectly good one.
  - The refusal names the position the slot is already at, which differs on every run, so filter it through sed before the file is written.
  - A copy starts where the original is and is an independent cursor from that moment, so one transaction is enough to show them diverging.
  - A consuming read and a rollback can be put in one psql call with three separate command flags, one for the BEGIN, one for the read and one for the ROLLBACK.
solution: |
  cd /home/learner/lab/sq-cursor
  rm -f advanced.txt back.txt copy.txt rollback.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5993" "unix_socket_directories = '/home/learner/lab/sq-cursor'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/sq-cursor
  timeout 90 sh -c 'until psql -w -p 5993 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5993 -d postgres -c "create database shop"
  psql -w -q -p 5993 -d shop -c "create table orders (id bigint primary key, amount numeric(10,2))"
  psql -w -q -p 5993 -d shop -c "select pg_create_logical_replication_slot('feed', 'test_decoding')" > /dev/null
  psql -w -q -p 5993 -d shop -c "insert into orders values (1, 10.00)"
  A1=$(psql -w -p 5993 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feed', null, null, 'include-xids', '0')")
  psql -w -q -p 5993 -d shop -c "select pg_replication_slot_advance('feed', pg_current_wal_lsn())" > /dev/null
  A2=$(psql -w -p 5993 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feed', null, null, 'include-xids', '0')")
  printf '%s %s\n' "$A1" "$A2" > advanced.txt
  psql -w -p 5993 -d shop -c "select pg_replication_slot_advance('feed', '0/1000000')" 2>&1 | sed -E 's/minimum is [0-9A-F]+\/[0-9A-F]+/minimum is the slot position/' | head -1 > back.txt
  psql -w -q -p 5993 -d shop -c "select pg_copy_logical_replication_slot('feed', 'feedcopy')" > /dev/null
  psql -w -q -p 5993 -d shop -c "insert into orders values (2, 20.00)"
  C1=$(psql -w -p 5993 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feed', null, null, 'include-xids', '0')")
  C2=$(psql -w -p 5993 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feedcopy', null, null, 'include-xids', '0')")
  psql -w -q -p 5993 -d shop -c "select count(*) from pg_logical_slot_get_changes('feed', null, null)" > /dev/null
  C3=$(psql -w -p 5993 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feed', null, null, 'include-xids', '0')")
  C4=$(psql -w -p 5993 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feedcopy', null, null, 'include-xids', '0')")
  printf '%s %s %s %s\n' "$C1" "$C2" "$C3" "$C4" > copy.txt
  psql -w -q -p 5993 -d shop -c "insert into orders values (3, 30.00)"
  R1=$(psql -w -q -p 5993 -d shop -tAc "begin" -c "select count(*) from pg_logical_slot_get_changes('feed', null, null, 'include-xids', '0')" -c "rollback")
  R2=$(psql -w -p 5993 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('feed', null, null, 'include-xids', '0')")
  printf '%s %s\n' "$R1" "$R2" > rollback.txt
  cat advanced.txt back.txt copy.txt rollback.txt
checks:
  - name: "moved forward without being read"
    run: cd /home/learner/lab/sq-cursor && test -s advanced.txt && cat advanced.txt
    expect: |
      3 0
  - name: "and never backwards"
    run: cd /home/learner/lab/sq-cursor && test -s back.txt && cat back.txt
    expect: |
      ERROR:  cannot advance replication slot to 0/1000000, minimum is the slot position
  - name: "a copy is its own cursor"
    run: cd /home/learner/lab/sq-cursor && test -s copy.txt && cat copy.txt
    expect: |
      3 3 0 3
  - name: "a get that was rolled back has still consumed"
    run: cd /home/learner/lab/sq-cursor && test -s rollback.txt && cat rollback.txt
    expect: |
      3 0
```
