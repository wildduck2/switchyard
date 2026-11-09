---
id: multixacts
title: "Multixacts"
objective: "Read a multixact out of a row with pg_get_multixact_members, and say what one costs the cluster."
objectives:
  - "Say what makes the server allocate a multixact instead of writing a transaction id."
  - "Read the members and their lock modes out of a multixact id."
  - "Find a multixact's members in pg_multixact by hand, from the two files."
  - "Name the two horizons and the settings that keep the multixact counter from wrapping around."
---

A row version has one `xmax` and it is four bytes wide, which is a problem the moment two transactions want to lock the same row at the same time. The [[locking]] module's `SELECT ... FOR SHARE` is the plain case: two sessions both hold a share lock on one row, both of them have transaction ids, and there is one field to record them in. The server's answer is to put a different kind of number there and set a bit saying which kind it is, and that number is a MultiXactId: an entry in a second counter whose job is to name a set of transactions and the lock mode each of them holds.

That is the whole idea, and everything else in this lesson follows from it. A multixact is allocated from a counter of its own which is 32 bits wide and can wrap around, so it has its own freezing machinery and its own age settings beside the ones the [[mvcc-and-vacuum]] module's wraparound work uses. Its contents live in two directories of fixed size files under the data directory, one mapping a multixact id to a position and one holding the members themselves, both readable by hand. And because the thing that takes a key share lock on a row is a foreign key check, multixacts are not an exotic case: an ordinary schema from the [[constraints]] module with children pointing at parents and updates landing on the parents generates them in the normal course of business, which is why multixact wraparound is a real operational problem rather than a curiosity.

The lab is a cluster of our own with autovacuum off, because we are going to read pages and two counters that a vacuum rewrites.

```console runnable
$ cd /home/learner/lab && rm -rf mx && mkdir -p mx && cd /home/learner/lab/mx && W=/home/learner/lab/mx && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5516" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5; do pg_isready -h $W -p 5516 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5516 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('autovacuum') as autovacuum"
5516|off
```

One table of two rows, and the multixact counter standing at 1 with no member slots used.

```console runnable
$ $Q -q -c "create extension pageinspect" -c "create table t (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into t values (1, 'one'), (2, 'two')" && $Q -tAc "select next_multixact_id as the_next_multixact, next_multi_offset as the_next_member_slot from pg_control_checkpoint()"
1|0
```

## The interface

Two functions, and that is all there is.

```console runnable
$ $Q -tAc "select proname, pg_get_function_arguments(oid) as arguments, pg_get_function_result(oid) as result from pg_proc where proname like '%multixact%' or proname like '%mxid%' order by proname"
mxid_age|xid|integer
pg_get_multixact_members|multixid xid, OUT xid xid, OUT mode text|SETOF record
```

One takes a multixact id and returns its members as a set of a transaction id and a mode, and the other reports how old a multixact is in the same way `age()` reports the age of a transaction id. There is nothing that lists the multixacts in existence, because they are not a catalogue: the only way to find one is to read it out of a row that refers to it.

The settings around them are six.

```console runnable
$ $Q -tAc "select name, setting, unit from pg_settings where name like '%multixact%' order by name"
autovacuum_multixact_freeze_max_age|400000000|
multixact_member_buffers|32|8kB
multixact_offset_buffers|16|8kB
vacuum_multixact_failsafe_age|1600000000|
vacuum_multixact_freeze_min_age|5000000|
vacuum_multixact_freeze_table_age|150000000|
```

Four of those are the freezing rules, which the last section comes back to, and two size the caches that hold the two files in shared memory, exactly as the commit log and the parent map of the previous lessons are cached.

## One locker needs no multixact

Start with a single share lock, taken and read inside one transaction.

```console runnable
$ $Q -tA -c "begin" -c "select id from t where id = 1 for share" -c "select lp, t_xmin, t_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 16 as key_share_lock, t_infomask & 64 as exclusive_lock, t_infomask & 128 as lock_only from heap_page_items(get_raw_page('t', 0)) order by lp" -c "commit"
BEGIN
1
1|754|755|0|16|64|128
2|754|0|0|0|0|0
COMMIT
```

The locked row's `xmax` is 755, which is the locking transaction's own id, and three bits are set. The key share bit and the exclusive bit together are what a share lock looks like, and the third bit is the one that matters most here: `HEAP_XMAX_LOCK_ONLY` says that the transaction in `xmax` locked this row rather than deleting it, so a reader knows the row is still live no matter what the commit log says about that transaction.

So a single locker is written exactly like a deleter, with a bit to tell them apart, and the multixact counter has not moved.

```console runnable
$ $Q -q -c "checkpoint" && $Q -tAc "select next_multixact_id as the_next_multixact, next_multi_offset as the_next_member_slot, (select count(*) from pg_ls_dir('pg_multixact')) as directories_in_pg_multixact from pg_control_checkpoint()"
1|0|2
```

The counter is still 1 and the directory is there with its two subdirectories, because `pg_multixact` is created by initdb whether or not anything uses it.

## Two lockers and one field

Now hold the lock open in another session, so that a second one can be added.

```console runnable
$ (psql -w -X -h $W -p 5516 -d postgres -c "begin" -c "select id from t where id = 1 for share" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "1" ] && break; sleep 1; done; $Q -tAc "select lp, t_xmin, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 128 as lock_only from heap_page_items(get_raw_page('t', 0)) where lp = 1"
1|754|756|0|128
```

That is the same shape as before, with the other session's id in `xmax`. The second locker is where it changes.

```console runnable
$ (psql -w -X -h $W -p 5516 -d postgres -c "begin" -c "select id from t where id = 1 for share" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "2" ] && break; sleep 1; done; $Q -tAc "select lp, t_xmin, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 128 as lock_only from heap_page_items(get_raw_page('t', 0)) where lp = 1"
1|754|1|4096|128
```

The `xmax` is 1 and the multi bit is set. One field, two lockers, and the number in the field is no longer a transaction id at all: it is multixact 1, and the bit is the only thing that says so.

```console runnable
$ $Q -tAc "select t_xmax as the_multixact, m.xid as the_member, m.mode as the_mode from heap_page_items(get_raw_page('t', 0)), pg_get_multixact_members(t_xmax::text::xid) as m where lp = 1"
1|756|sh
1|757|sh
```

Two members, both holding a share lock, which is the set the row could not record any other way. The mode strings are short forms of the lock modes the [[locking]] module names, so `sh` here is a share lock on each.

## The number that is not a transaction id

This is worth stopping on, because the same four bytes now mean two completely different things depending on one bit, and both readings are available.

```console runnable
$ $Q -tAc "select pg_xact_status('1'::xid8) as what_the_commit_log_says_about_transaction_1, (select t_infomask & 4096 > 0 from heap_page_items(get_raw_page('t', 0)) where lp = 1) as but_the_bit_says_it_is_a_multixact"
committed|t
```

The commit log has an opinion about transaction 1, which is the bootstrap transaction that wrote the catalogues and is committed forever. The row's `xmax` is also 1 and has nothing to do with it. A tool that reads `xmax` without checking the multi bit will tell you that this row was deleted by the bootstrap transaction, which is the kind of mistake worth being able to recognise.

The multixact counter has moved, but you have to ask for a checkpoint to see it.

```console runnable
$ $Q -q -c "checkpoint" && $Q -tAc "select next_multixact_id as the_next_multixact, next_multi_offset as the_next_member_slot from pg_control_checkpoint()"
2|3
```

The counter is 2 now, because multixact 1 was handed out, and the next free member slot is 3. The reason the earlier reading said 1 is that these numbers come from the control file, which is written at a checkpoint rather than continuously, so the control file is always a checkpoint behind.

## The locks, and a session that waits

The lock table has no idea any of this happened. A row lock in this server is not a lock in the lock manager: it is the bytes in the row, which is what makes it possible to hold a million of them.

```console runnable
$ $Q -tAc "select locktype, transactionid, mode, granted from pg_locks where locktype in ('transactionid', 'tuple') order by transactionid::text::bigint"
transactionid|756|ExclusiveLock|t
transactionid|757|ExclusiveLock|t
```

What the lock manager does hold is one exclusive lock per transaction on its own id, exactly as the earlier lessons of this module found, and that is what a session which needs to wait for a row lock waits on. Here is one, asking for the row with `FOR UPDATE` while two share locks are held.

```console runnable
$ (psql -w -X -h $W -p 5516 -d postgres -c "begin" -c "select id from t where id = 1 for update" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where not granted")" = "1" ] && break; sleep 1; done; $Q -tAc "select locktype, transactionid, mode, granted from pg_locks where locktype in ('transactionid', 'tuple') order by granted, locktype, transactionid::text::bigint"
transactionid|756|ShareLock|f
transactionid|756|ExclusiveLock|t
transactionid|757|ExclusiveLock|t
tuple||AccessExclusiveLock|t
```

Four rows, and they describe the whole mechanism. The waiter has taken an `AccessExclusiveLock` on the tuple itself, which is the queue token that stops a second waiter from jumping ahead of it. Then it asks for a `ShareLock` on transaction 756, one of the members of the multixact, and does not get it. That is how waiting for a multixact works: the waiter walks the member list and waits on each member in turn until they are all gone.

```console runnable
$ $Q -tAc "select wait_event_type, wait_event, state from pg_stat_activity where wait_event_type = 'Lock'"
Lock|transactionid|active
```

The activity view calls it a lock wait on a transaction id, which is the same thing from the other side. Ending the waiter leaves the two lockers where they were.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as the_waiter_ended from pg_stat_activity where wait_event_type = 'Lock'" ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where not granted")" = "0" ] && break; sleep 1; done; $Q -tAc "select count(*) as transactionid_locks_left from pg_locks where locktype = 'transactionid'"
1
2
```

## The horizon

A multixact id in a row is a reference the cluster has to keep working, so there are two horizons recording the oldest one anybody still refers to.

```console runnable
$ $Q -tAc "select relminmxid as the_tables_oldest_multixact, mxid_age(relminmxid) as its_age, (select datminmxid from pg_database where datname = 'postgres') as the_databases_oldest from pg_class where oid = 't'::regclass"
1|1|1
```

The table's own oldest is in `relminmxid` and the database's in `datminmxid`, and the age function turns either into a distance from the current counter. These are the multixact equivalents of `relfrozenxid` and `datfrozenxid`, they are watched by the same autovacuum, and the settings in the last section are expressed in terms of them.

## The two files, read by hand

The members themselves are in two directories under the data directory, and both are fixed size files of 8 kB pages exactly like the commit log.

```console runnable
$ stat -c '%n is %s bytes' pgd/pg_multixact/offsets/0000 pgd/pg_multixact/members/0000
pgd/pg_multixact/offsets/0000 is 8192 bytes
pgd/pg_multixact/members/0000 is 8192 bytes
```

The arithmetic has two shapes because the two files hold different things.

```console runnable
$ $Q -tAc "select 8192 / 4 as offsets_a_page, 8192 / 4 * 32 as offsets_a_segment, 4 + 4 * 4 as bytes_a_group_of_four, 8192 / 20 as groups_a_page, 8192 / 20 * 4 as members_a_page"
2048|65536|20|409|1636
```

The offsets file is a plain array of four byte entries, one per multixact id, so 2048 of them fit on a page and a segment of 32 pages holds 65536. The members file is not an array of entries at all: members are stored in groups of four, with four single byte flags first and then four four byte transaction ids, which is 20 bytes a group and 409 groups a page and 1636 members a page.

Here is the offsets file after a checkpoint.

```console runnable
$ $Q -q -c "checkpoint" && od -An -tu4 -j 0 -N 16 pgd/pg_multixact/offsets/0000
          0          1          3          0
```

Three numbers to read. Entry 0 is 0 and is never used, because 0 is not a valid multixact id. Entry 1 is 1, which says that multixact 1's members start at member slot 1. Entry 2 is 3, which is where the next multixact's members would start, and the difference between the two is how many members multixact 1 has.

```console runnable
$ $Q -tAc "select 1 * 4 as the_byte_of_multixact_1, 2 * 4 as the_byte_of_multixact_2, 1 as where_its_members_start, 3 - 1 as how_many_members_it_has"
4|8|1|2
```

So the whole lookup is two reads of the offsets file and then a read of the members file, which is why there are two caches and two settings.

```console runnable
$ od -An -tu1 -j 0 -N 4 pgd/pg_multixact/members/0000 ; od -An -tu4 -j 4 -N 12 pgd/pg_multixact/members/0000
   0   1   1   0
          0        756        757
```

The first reading is the flags, one byte per member slot, and the second is the transaction ids. Slot 0 is unused in both. Slots 1 and 2 hold flag byte 1 and transaction ids 756 and 757, and flag byte 1 is the lock mode.

```console runnable
$ $Q -tAc "select v as status_value, n as what_it_means from (values (0, 'for key share'), (1, 'for share'), (2, 'for no key update'), (3, 'for update'), (4, 'no key update'), (5, 'update')) as s(v, n) order by v"
0|for key share
1|for share
2|for no key update
3|for update
4|no key update
5|update
```

Mode 1 is a share lock, which is what the function told us in words, and reading it out of the file by hand is the same answer arrived at the hard way. The modes are ordered by strength, which is how the server decides whether a new locker can be added to an existing multixact or has to wait.

## A multixact outlives its members

The lockers were two ordinary transactions and they are gone now, so the obvious question is what happens to the number in the row.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "0" ] && break; sleep 1; done; $Q -tAc "select lp, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, (select count(*) from pg_get_multixact_members(t_xmax::text::xid)) as members_still_listed from heap_page_items(get_raw_page('t', 0)) where lp = 1"
2
1|1|4096|2
```

Nothing happens to it. The row still says multixact 1, the multi bit is still set, and the member list still names two transactions that no longer exist. What makes the row visible is the same two step reasoning as ever: the multi bit says the `xmax` is a set of lockers rather than a deleter, and a lock by a transaction that has finished is no lock at all.

```console runnable
$ $Q -tAc "select count(*) as rows_i_can_see, (select count(*) from t where id = 1) as the_locked_row_is_still_there from t"
2|1
```

Both rows are there and the locked one is readable, which is the only thing that matters to a query. The cost of leaving the number in place is that the cluster cannot forget multixact 1 while any row still refers to it, which is what the horizon in the earlier section is for.

```console runnable
$ $Q -q -c "checkpoint" && $Q -tAc "select name, blks_zeroed, blks_read, blks_written, blks_hit > 0 as something_read_it from pg_stat_slru where name like 'multixact%' order by name"
multixact_member|2|0|1|t
multixact_offset|1|2|3|t
```

The statistics view has a row for each of the two caches, so a workload that creates multixacts faster than they fit in 16 and 32 pages of cache shows up there as reads rather than hits.

## Freezing takes them away

A vacuum that freezes is what removes a multixact from a row, and it is the same operation that freezes a transaction id.

```console runnable
$ $Q -q -c "vacuum (freeze) t" && $Q -tAc "select lp, t_xmin, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 768 as xmin_frozen from heap_page_items(get_raw_page('t', 0)) order by lp"
1|754|0|0|768
2|754|0|0|768
```

The `xmax` is 0 and the frozen bits are set on `xmin`. The row is now a row nobody has ever locked, which is true in the only sense that matters, since every locker had finished.

```console runnable
$ $Q -tAc "select relminmxid as the_tables_oldest_multixact, mxid_age(relminmxid) as its_age, (select count(*) from pg_get_multixact_members('1'::xid)) as members_multixact_1_still_lists from pg_class where oid = 't'::regclass"
2|0|2
```

The table's oldest multixact has moved to 2, which is the counter's current value, so its age is 0 and the cluster is free to throw away everything older. The multixact itself is still readable because nothing has truncated the files yet, and that is what the freeze settings are about: the files are truncated when every table's horizon has moved past them.

## Where they come from in practice

Nobody writes `FOR SHARE` by hand often enough to care. What generates multixacts in a real schema is the foreign key check, which takes a key share lock on the parent row so that the parent cannot be deleted or have its key changed while the child exists.

```console runnable
$ $Q -q -c "create table p (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "create table c (id int primary key, p_id int references p(id))" -c "insert into p values (1, 'parent')" && (psql -w -X -h $W -p 5516 -d postgres -c "begin" -c "insert into c values (1, 1)" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "1" ] && break; sleep 1; done; $Q -tAc "select lp, t_xmin, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 16 as key_share_lock, t_infomask & 128 as lock_only from heap_page_items(get_raw_page('p', 0))"
1|760|761|0|16|128
```

The child insert is still open and the parent row carries that session's id as `xmax` with the key share bit and the lock only bit: one locker, no multixact. Now update the parent, which is allowed because a key share lock only protects the key.

```console runnable
$ $Q -q -c "update p set note = 'changed' where id = 1" && $Q -tAc "select lp, t_xmin, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 128 as lock_only, t_infomask2 & 16384 as hot_updated from heap_page_items(get_raw_page('p', 0)) order by lp"
1|760|2|4096|0|16384
2|762|761|0|128|0
```

Two versions on the page. The old one's `xmax` is 2 and the multi bit is set, so our update had to allocate a multixact to hold the key share locker and itself, and the new version carries the locker's id as its own `xmax` so the lock follows the row to the version a later reader will find.

```console runnable
$ $Q -tAc "select t_xmax as the_multixact, m.xid as the_member, m.mode as the_mode from heap_page_items(get_raw_page('p', 0)), pg_get_multixact_members(t_xmax::text::xid) as m where t_infomask & 4096 > 0"
2|761|keysh
2|762|nokeyupd
```

The members are the foreign key's key share lock and our update's no key update lock, which is the pair that appears in production by the million: a table with children, a transaction inserting a child, and anything at all updating the parent.

```console runnable
$ $Q -tAc "select count(*) as rows_in_the_parent, (select note from p where id = 1) as what_it_says, (select count(*) from c) as rows_in_the_child from p"
1|changed|0
```

The update is visible and the child row is not, because that transaction is still open. Ending it changes nothing about the parent.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "0" ] && break; sleep 1; done; $Q -tAc "select count(*) as rows_in_the_child_after_that from c"
1
0
```

## Mixed modes

Two lockers at different strengths end up in one multixact with one mode each, which is the reason the mode is stored per member rather than per multixact.

```console runnable
$ (psql -w -X -h $W -p 5516 -d postgres -c "begin" -c "select id from t where id = 2 for key share" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "1" ] && break; sleep 1; done; (psql -w -X -h $W -p 5516 -d postgres -c "begin" -c "select id from t where id = 2 for share" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "2" ] && break; sleep 1; done; $Q -tAc "select t_xmax as the_multixact, m.xid as the_member, m.mode as the_mode from heap_page_items(get_raw_page('t', 0)), pg_get_multixact_members(t_xmax::text::xid) as m where lp = 2"
3|763|keysh
3|764|sh
```

Key share from one session and share from another, in multixact 3. The counter is at 4 now with seven member slots used, which is two plus two plus two plus the slot nobody uses.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" ; $Q -q -c "checkpoint" && $Q -tAc "select next_multixact_id as the_next_multixact, next_multi_offset as the_next_member_slot from pg_control_checkpoint()"
2
4|7
```

## Wraparound, with a counter of its own

Everything so far costs almost nothing. The reason multixacts have a reputation is the counter, which is 32 bits like the transaction counter and wraps around like it, with four settings to stop that happening.

```console runnable
$ $Q -tAc "select name, setting, case when name like 'autovacuum%' then 'autovacuum must run by here' when name like '%failsafe%' then 'everything else is dropped to catch up' when name like '%min_age%' then 'old enough to replace with a plain xid' else 'scan the whole table rather than skipping pages' end as what_it_is_for from pg_settings where name in ('autovacuum_multixact_freeze_max_age', 'vacuum_multixact_failsafe_age', 'vacuum_multixact_freeze_min_age', 'vacuum_multixact_freeze_table_age') order by name"
autovacuum_multixact_freeze_max_age|400000000|autovacuum must run by here
vacuum_multixact_failsafe_age|1600000000|everything else is dropped to catch up
vacuum_multixact_freeze_min_age|5000000|old enough to replace with a plain xid
vacuum_multixact_freeze_table_age|150000000|scan the whole table rather than skipping pages
```

They are the same four names as the transaction versions with multixact in the middle, and they do the same jobs: a minimum age at which a freeze may replace a multixact with a plain transaction id, a table age at which a vacuum stops skipping pages, an age at which autovacuum must run whatever else it is doing, and a failsafe age at which it drops everything else to catch up.

```console runnable
$ $Q -tAc "select datname, datminmxid, mxid_age(datminmxid) as its_age, age(datfrozenxid) as the_transaction_age from pg_database order by datname"
postgres|1|3|21
template0|1|3|21
template1|1|3|21
```

Every database reports both horizons, so the oldest multixact in the cluster is one query, and that number against 400000000 is how close the cluster is to the point where autovacuum stops asking politely.

```console runnable
$ $Q -tAc "select 2 ^ 32 as ids_the_counter_has, 2 ^ 32 as member_slots_it_has, (select setting::bigint from pg_settings where name = 'autovacuum_multixact_freeze_max_age') as where_autovacuum_steps_in"
4294967296|4294967296|400000000
```

The second number is the one that catches people, because there are two ways to run out. The id counter has four billion values and so does the member slot counter, and a workload with thousands of lockers on the same rows exhausts member slots long before it exhausts ids. Both are watched by the same settings and both are fixed by the same freezing, which is why a cluster with a very old `relminmxid` on one big table needs a vacuum of that table and nothing more exotic.

## MySQL

Row locks there are not in the row. The engine keeps them in a lock table in memory, which means there is no field to overflow and no second counter to wrap, and also nothing to read in the row.

```console runnable
$ mysql learner -e "drop table if exists mx_m" > /dev/null 2>&1 ; mysql learner -e "create table mx_m (id int primary key, note varchar(20)) engine = innodb" > /dev/null 2>&1 ; mysql learner -e "insert into mx_m values (1, 'one'), (2, 'two')" > /dev/null 2>&1 ; mysql learner -N -e "select concat('the engine is ', @@default_storage_engine, ' and performance_schema is ', if(@@performance_schema, 'on', 'off'))"
the engine is InnoDB and performance_schema is off
```

The tables that could tell you who holds a lock are in the performance schema, and this server has it off.

```console runnable
$ mysql learner -N -e "select concat('tables that could list the lockers of a row ', count(*)) from information_schema.tables where table_name in ('data_locks', 'data_lock_waits', 'innodb_locks', 'innodb_lock_waits')" ; mysql learner -N -e "select concat('rows in data_locks ', count(*)) from performance_schema.data_locks" 2>&1 | head -1
tables that could list the lockers of a row 3
rows in data_locks 0
```

Three tables exist for the purpose and the one that matters reports nothing, which is the practical shape of it: on a server with the performance schema off, the lockers of a row are not observable at all. What is observable is the transaction list.

```console runnable
$ (mysql learner -e "start transaction; select id from mx_m where id = 1 for share; select sleep(10); commit" > /dev/null 2>&1 &) ; (mysql learner -e "start transaction; select id from mx_m where id = 1 for share; select sleep(10); commit" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(mysql learner -N -e "select ifnull(sum(trx_rows_locked), 0) from information_schema.innodb_trx")" = "2" ] && break; sleep 1; done ; mysql learner -N -e "select concat('open transactions ', count(*), ' holding row locks ', sum(trx_rows_locked), ' and table locks ', sum(trx_tables_locked)) from information_schema.innodb_trx"
open transactions 2 holding row locks 2 and table locks 2
```

Two transactions holding one row lock each, with the counts coming from the transaction rather than from the row. A third session asking for the same row with `FOR UPDATE` joins the same list as a waiter.

```console runnable
$ (mysql learner -e "start transaction; select id from mx_m where id = 1 for update; select sleep(2); commit" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx where trx_state = 'LOCK WAIT'")" = "1" ] && break; sleep 1; done ; mysql learner -N -e "select concat('transactions now ', count(*), ' of which waiting ', sum(trx_state = 'LOCK WAIT'), ' while the row itself holds ', (select n_cols from information_schema.innodb_tables where name = 'learner/mx_m'), ' columns of which two are mine') from information_schema.innodb_trx"
transactions now 3 of which waiting 1 while the row itself holds 5 columns of which two are mine
```

Three transactions, one of them waiting, and the row itself unchanged throughout at five columns of which two are ours, the other three being the hidden row id and transaction id and rollback pointer the [[physical-storage]] module found. There is no list of lockers anywhere in the row, which is the whole difference: the lockers are in memory and disappear with the transaction that held them.

```console runnable
$ for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" = "0" ] && break; sleep 1; done ; mysql learner -N -e "select concat('open transactions at the end ', count(*)) from information_schema.innodb_trx"
open transactions at the end 0
```

```console runnable
$ mysql learner -e "drop table mx_m" ; mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'"
tables of mine left 0
```

## SQLite

One file and one writer, so there are no row locks to record.

```console runnable
$ rm -f mx.db && stdbuf -oL sqlite3 mx.db "create table r (id int primary key, note text)" "insert into r values (1, 'one')" "select 'the rows are ' || count(*) from r" "pragma locking_mode" "pragma journal_mode"
the rows are 1
normal
delete
```

The locking mode is the file level one and the journal mode is the default.

```console runnable
$ stdbuf -oL sqlite3 mx.db "begin immediate" "update r set note = 'mine' where id = 1" ".shell stdbuf -oL sqlite3 mx.db \"update r set note = 'theirs' where id = 1\" 2>&1 | head -1" "rollback" "select 'and it still says ' || note from r where id = 1" ; echo "exit $?"
Error: stepping, database is locked (5)
and it still says one
exit 0
```

A writer inside a transaction holds the file, and the second writer is refused rather than queued, which is the behaviour the [[transactions]] module met. There is no row level sharing to represent, so there is nothing like a multixact and nothing in a row to put it in.

```console runnable
$ stdbuf -oL sqlite3 mx.db "pragma integrity_check" "select count(*) as rows_at_the_end from r" && rm -f mx.db
ok
1
```

## The three engines

```console runnable
$ $Q -tAc "select e as engine, w as where_the_lockers_of_a_row_live, i as what_the_row_itself_holds from (values ('postgres', 'in the row, as a multixact id when there is more than one', 'one xmax, with a bit saying which kind of number it is'), ('mysql', 'in a lock table in memory, readable only with performance schema on', 'one transaction id, the last writer'), ('sqlite', 'nowhere, because the unit of locking is the file', 'nothing, there are no ids in a row')) as t(e, w, i)"
postgres|in the row, as a multixact id when there is more than one|one xmax, with a bit saying which kind of number it is
mysql|in a lock table in memory, readable only with performance schema on|one transaction id, the last writer
sqlite|nowhere, because the unit of locking is the file|nothing, there are no ids in a row
```

## Clearing up

The cluster stops, the folder goes, and the nine processes of the course cluster are the only thing left running.

```console runnable
$ cd /home/learner/lab/mx && pg_ctl -D pgd -m fast stop > /dev/null 2>&1 ; cd /home/learner/lab && rm -rf mx && ls -1 /home/learner/lab | wc -l && pgrep -c postgres
1
9
[exit 0]
```

```quiz
id: q-mx-when
question: "What makes the server allocate a multixact?"
options:
  - text: "A second transaction locking a row that one transaction already has locked"
    correct: true
    explain: "One locker goes in xmax as a plain transaction id. The second one has nowhere to go, so the pair becomes a multixact."
  - text: "Any SELECT with FOR SHARE on it"
    why: "A single share lock wrote the locker's own transaction id into xmax and left the multixact counter at 1."
  - text: "Every row lock, because xmax cannot hold a locker and a deleter"
    why: "The lock only bit is what tells a locker from a deleter, and one locker needs no multixact."
  - text: "A transaction with more than one savepoint"
    why: "That is the previous lesson's subtransactions, which are a different structure entirely."
```

```quiz
id: q-mx-not-a-xid
question: "A row's xmax reads 1. What does that tell you?"
options:
  - text: "Nothing until you read the multi bit, because the same four bytes are either a transaction id or a multixact id"
    correct: true
    explain: "Here xmax was 1 with the multi bit set, meaning multixact 1, while transaction 1 is the bootstrap transaction and committed forever."
  - text: "The bootstrap transaction deleted the row"
    why: "That is exactly the mistake the bit exists to prevent."
  - text: "The row is frozen"
    why: "A frozen row has an xmax of 0 and the frozen bits set on xmin."
  - text: "The first transaction in this cluster locked it"
    why: "The first id a real transaction can get is 3, and this number is not a transaction id at all."
```

```quiz
id: q-mx-members
question: "What does pg_get_multixact_members return?"
options:
  - text: "One row per member, with the transaction id and the lock mode that member holds"
    correct: true
    explain: "Both of our share lockers came back with mode sh, and the foreign key pair came back as keysh and nokeyupd."
  - text: "One row per member, with the transaction id and whether it committed"
    why: "Whether a member committed is the commit log's business, read separately."
  - text: "A single row with the set of ids as an array"
    why: "It is a set returning function with one row per member, which is how each member can carry its own mode."
  - text: "The members of every multixact in the cluster"
    why: "It takes one multixact id. There is no way to list them all, because they are not a catalogue."
```

```quiz
id: q-mx-offsets
question: "How many members does a multixact have, read from the offsets file by hand?"
options:
  - text: "The difference between its own entry and the next one, since each entry is where that multixact's members start"
    correct: true
    explain: "Entry 1 held 1 and entry 2 held 3, so multixact 1 has two members starting at slot 1."
  - text: "The value of its own entry, which is a count"
    why: "The entry is a position in the members file, not a count. Multixact 1's entry was 1 and it has two members."
  - text: "It is in the members file, one count per group"
    why: "The members file holds flags and ids. The count comes from two offsets entries."
  - text: "There is no way to tell without the function"
    why: "The reading by hand gave the same answer as the function, which is the point of doing it once."
```

```quiz
id: q-mx-group
question: "How are members laid out in the members file?"
options:
  - text: "In groups of four, with four single byte flags first and then four four byte transaction ids"
    correct: true
    explain: "That is 20 bytes a group, 409 groups a page and 1636 members a page, and the od readings showed the flags and the ids separately."
  - text: "As five byte entries of a flag byte and an id"
    why: "That would be 1638 a page. The real layout groups the flags together, which is why the arithmetic uses 20 bytes for four members."
  - text: "As four byte ids with the mode in the offsets file"
    why: "The offsets file holds one number per multixact and nothing about modes."
  - text: "As text, one member per line"
    why: "Every SLRU file in this server is fixed width binary."
```

```quiz
id: q-mx-outlives
question: "The two lockers end. What happens to the multixact in the row?"
options:
  - text: "It stays there, with its members still listed, until a vacuum freezes the row"
    correct: true
    explain: "The row still read multixact 1 with two members, and the cluster may not forget that multixact while the row refers to it."
  - text: "The server clears xmax when the last locker finishes"
    why: "Nothing goes back to rewrite the row. That is a vacuum's job, as it is for every other hint and id in a tuple header."
  - text: "The row becomes invisible, because its lockers are gone"
    why: "A lock by a finished transaction is no lock at all, and the row stayed readable."
  - text: "The multixact is deleted and the id reused"
    why: "The counter only goes forward, which is why it can wrap around and needs freezing."
```

```quiz
id: q-mx-fk
question: "Which ordinary workload generates multixacts without anybody writing FOR SHARE?"
options:
  - text: "Inserting children while their parent rows are updated, because the foreign key check takes a key share lock on the parent"
    correct: true
    explain: "The update had to allocate a multixact holding the check's keysh and its own nokeyupd, which is the pair that appears in production by the million."
  - text: "Long running read only transactions"
    why: "A reader takes no row locks at all and never appears in an xmax."
  - text: "Heavy use of savepoints"
    why: "Those consume transaction ids and the parent map, not multixacts."
  - text: "Bulk inserts into a table with no constraints"
    why: "An insert writes xmin and leaves xmax at 0. Nothing is locking anything."
```

```quiz
id: q-mx-wraparound
question: "Why does the multixact counter need freezing settings of its own?"
options:
  - text: "Because it is a separate 32 bit counter that wraps around, and the member slots are a second 32 bit space that can run out first"
    correct: true
    explain: "The four settings are the same four names as the transaction versions with multixact in the middle, watched against relminmxid and datminmxid."
  - text: "Because multixacts are stored in the commit log, which fills up"
    why: "They have two directories of their own, and the commit log holds two bits per transaction id and nothing else."
  - text: "Because a multixact holds locks that have to be released eventually"
    why: "The locks are released when their transactions end. What remains is the reference in the row."
  - text: "They do not. The transaction settings cover both"
    why: "There are six multixact settings in this server, four of which are the freezing rules."
```

```quiz
id: q-mx-engines
question: "Where do the other two engines keep the lockers of a row?"
options:
  - text: "MySQL in a lock table in memory, readable only with the performance schema on, and SQLite nowhere because the unit of locking is the file"
    correct: true
    explain: "The row in InnoDB carries one transaction id and the three hidden columns, and the three tables that could list lockers reported nothing with the performance schema off."
  - text: "Both of them in the row, as this server does"
    why: "Neither has a field for a set of lockers, which is why neither has a second counter to wrap around."
  - text: "MySQL in the undo log and SQLite in the write ahead log"
    why: "Those hold old versions of rows and changed pages, not lock holders."
  - text: "MySQL in the binary log and SQLite in the journal"
    why: "Those are the durability and replication structures of the two engines."
```

## What to remember

A row has one `xmax`, so the second transaction to lock a row makes the server allocate a multixact: a number naming a set of transactions and the lock mode each one holds.

The multi bit in the info mask is the only thing that says whether `xmax` is a transaction id or a multixact id, and a tool that ignores it will read multixact 1 as the bootstrap transaction.

The lock only bit says the transaction in `xmax` locked the row rather than deleting it, which is how one locker is written without a multixact at all.

`pg_get_multixact_members` is the whole interface, one row per member with its mode, and `mxid_age` is the distance from the current counter. There is no way to list the multixacts that exist.

The members live in two directories: an array of four byte offsets, one per multixact, and a members file of groups of four flags and four ids, 1636 members a page. The member count of a multixact is the difference between two offsets entries.

A multixact stays in the row after its members have finished, and only a vacuum that freezes removes it, moving `relminmxid` as it goes.

Foreign key checks take key share locks on parent rows, so children being inserted while parents are updated generate multixacts in any ordinary schema.

The counter is 32 bits and so is the member slot space, and both are kept from wrapping by four settings that mirror the transaction freezing ones, watched against `relminmxid` and `datminmxid`.

MySQL keeps row locks in memory with nothing in the row, and SQLite has no row locks at all, so neither has anything like this structure.

## Practical tasks

```task
id: p-mx-two-lockers
title: "Two lockers, one field and a multixact"
folder: /home/learner/lab/mx-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mx-t1
  cd /home/learner/lab/mx-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f start.txt one.txt two.txt after.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5520 with autovacuum off and pageinspect and a table of two rows, then write start.txt with the port and the rows and the multixact counter and the next member slot, how many of the two multixact functions exist, and how many settings have multixact in the name.
  2. Write one.txt with one transaction taking a share lock on a row and reading that line pointer with the id in its xmax and the multi bit and the key share and exclusive and lock only bits, then a checkpoint with the counter and the member slot proving neither moved.
  3. Write two.txt with a second session holding a share lock on the same row so that two are held at once, the line pointer with its xmax and the multi bit and the lock only bit, every member of that multixact with its mode, the number of transaction id locks and how many are exclusive, and what the commit log says about transaction 1 beside the bit saying this xmax is a multixact.
  4. Write after.txt with a third session asking for the same row with for update, every transaction id and tuple lock with its mode and whether it is granted, the wait event of the session that is waiting, the waiter ended and then the lockers ended, the line pointer with its xmax and how many members it still lists and the rows you can see, the table and database horizons with the age, and the counter after a checkpoint.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'one locker writes its own transaction id into the xmax, so you need a second session holding a lock at the same time before a multixact exists'
  - 'hold a lock open in a background psql with pg_sleep and poll pg_locks until the number of transactionid rows is what you expect'
  - 'a session waiting for a row lock has no transaction id of its own, so end it by its wait event and the lockers by their backend_xid'
solution: |
  cd /home/learner/lab/mx-t1
  W=/home/learner/lab/mx-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5520" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5520 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5520 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table t (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, next_multixact_id as the_next_multixact, next_multi_offset as the_next_member_slot from pg_control_checkpoint()" > start.txt
  $Q -tAc "select count(*) as the_functions from pg_proc where proname in ('mxid_age', 'pg_get_multixact_members')" >> start.txt
  $Q -tAc "select count(*) as the_settings from pg_settings where name like '%multixact%'" >> start.txt
  $Q -tA -c "begin" -c "select id from t where id = 1 for share" -c "select lp, t_xmin, t_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 16 as key_share, t_infomask & 64 as exclusive, t_infomask & 128 as lock_only from heap_page_items(get_raw_page('t', 0)) where lp = 1" -c "commit" > one.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select next_multixact_id as still_the_next_multixact, next_multi_offset as still_the_next_member_slot from pg_control_checkpoint()" >> one.txt
  (psql -w -X -h $W -p 5520 -d postgres -c "begin" -c "select id from t where id = 1 for share" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "1" ] && break; sleep 1; done
  (psql -w -X -h $W -p 5520 -d postgres -c "begin" -c "select id from t where id = 1 for share" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "2" ] && break; sleep 1; done
  $Q -tAc "select lp, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 128 as lock_only from heap_page_items(get_raw_page('t', 0)) where lp = 1" > two.txt
  $Q -tAc "select t_xmax as the_multixact, m.xid as the_member, m.mode as the_mode from heap_page_items(get_raw_page('t', 0)), pg_get_multixact_members(t_xmax::text::xid) as m where lp = 1" >> two.txt
  $Q -tAc "select count(*) as transactionid_locks, count(*) filter (where mode = 'ExclusiveLock') as exclusive_ones from pg_locks where locktype = 'transactionid'" >> two.txt
  $Q -tAc "select pg_xact_status('1'::xid8) as the_commit_log_on_transaction_1, (select t_infomask & 4096 > 0 from heap_page_items(get_raw_page('t', 0)) where lp = 1) as the_bit_says_multixact" >> two.txt
  (psql -w -X -h $W -p 5520 -d postgres -c "begin" -c "select id from t where id = 1 for update" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where not granted")" = "1" ] && break; sleep 1; done
  $Q -tAc "select locktype, mode, granted from pg_locks where locktype in ('transactionid', 'tuple') order by granted, locktype, mode" > after.txt
  $Q -tAc "select wait_event_type, wait_event from pg_stat_activity where wait_event_type = 'Lock'" >> after.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as the_waiter_ended from pg_stat_activity where wait_event_type = 'Lock'" >> after.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where not granted")" = "0" ] && break; sleep 1; done
  $Q -tAc "select count(pg_terminate_backend(pid)) as the_lockers_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" >> after.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "0" ] && break; sleep 1; done
  $Q -tAc "select lp, t_xmax as the_xmax, (select count(*) from pg_get_multixact_members(t_xmax::text::xid)) as members_still_listed, (select count(*) from t) as rows_i_can_see from heap_page_items(get_raw_page('t', 0)) where lp = 1" >> after.txt
  $Q -tAc "select relminmxid as the_tables_oldest, mxid_age(relminmxid) as its_age, (select datminmxid from pg_database where datname = 'postgres') as the_databases_oldest from pg_class where oid = 't'::regclass" >> after.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select next_multixact_id as the_next_multixact, next_multi_offset as the_next_member_slot from pg_control_checkpoint()" >> after.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "start.txt has the counter and the interface"
    run: cd /home/learner/lab/mx-t1 && test -s start.txt && cat start.txt
    expect: |
      5520|2|1|0
      2
      6
  - name: "one.txt has one locker and no multixact"
    run: cd /home/learner/lab/mx-t1 && test -s one.txt && cat one.txt
    expect: |
      BEGIN
      1
      1|754|755|0|16|64|128
      COMMIT
      1|0
  - name: "two.txt has the multixact and its members"
    run: cd /home/learner/lab/mx-t1 && test -s two.txt && cat two.txt
    expect: |
      1|1|4096|128
      1|756|sh
      1|757|sh
      2|2
      committed|t
  - name: "after.txt has the waiter and the horizons"
    run: cd /home/learner/lab/mx-t1 && test -s after.txt && cat after.txt
    expect: |
      transactionid|ShareLock|f
      transactionid|ExclusiveLock|t
      transactionid|ExclusiveLock|t
      tuple|AccessExclusiveLock|t
      Lock|transactionid
      1
      2
      1|1|2|2
      1|1|1
      2|3
```
```task
id: p-mx-by-hand
title: "The two files of pg_multixact, read by hand"
folder: /home/learner/lab/mx-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mx-t2
  cd /home/learner/lab/mx-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f sizes.txt offsets.txt members.txt freeze.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5521 with autovacuum off and pageinspect and a table of two rows, then write sizes.txt with the port and the arithmetic of the two files as offsets a page and offsets a segment and bytes a group of four and groups a page and members a page, the directories under pg_multixact, and both files with their sizes.
  2. Write offsets.txt with two sessions holding a share lock on one row, the multixact in that row with the multi bit and how many members the function reports, then a checkpoint and the first four entries of the offsets file read with od, and the byte each of the first two entries sits at with where the members start and how many the difference says.
  3. Write members.txt with every member and its mode, the four flag bytes at the start of the members file read with od, the four transaction ids after them, and the six status values with what each one means.
  4. Write freeze.txt with the lockers ended, the line pointer still carrying the multixact and how many members it lists, a checkpoint and the statistics row for each of the two caches as booleans saying whether it zeroed and wrote and hit any pages, then a freezing vacuum with every line pointer and its xmax and the multi bit and the frozen bits, and the table horizon with its age and the members the multixact still lists and the rows at the end.
hints:
  - 'the counter and the member slot come from pg_control_checkpoint, which is written at a checkpoint rather than continuously'
  - 'the entry for a multixact id sits at four times that id in pg_multixact/offsets/0000, read with od -An -tu4'
  - 'members are stored in groups of four with four flag bytes first, so read the flags with od -An -tu1 and the ids with od -An -tu4 -j 4'
  - 'the two caches live in shared memory, so run a checkpoint before expecting either file to hold anything'
solution: |
  cd /home/learner/lab/mx-t2
  W=/home/learner/lab/mx-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5521" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5521 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5521 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table t (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, 8192 / 4 as offsets_a_page, 8192 / 4 * 32 as offsets_a_segment, 4 + 4 * 4 as bytes_a_group_of_four, 8192 / 20 as groups_a_page, 8192 / 20 * 4 as members_a_page" > sizes.txt
  $Q -tAc "select count(*) as directories_in_pg_multixact from pg_ls_dir('pg_multixact')" >> sizes.txt
  stat -c '%n is %s bytes' pgd/pg_multixact/offsets/0000 pgd/pg_multixact/members/0000 >> sizes.txt
  (psql -w -X -h $W -p 5521 -d postgres -c "begin" -c "select id from t where id = 1 for share" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "1" ] && break; sleep 1; done
  (psql -w -X -h $W -p 5521 -d postgres -c "begin" -c "select id from t where id = 1 for share" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "2" ] && break; sleep 1; done
  $Q -tAc "select t_xmax as the_multixact, t_infomask & 4096 as xmax_is_multi, (select count(*) from pg_get_multixact_members(t_xmax::text::xid)) as how_many_members from heap_page_items(get_raw_page('t', 0)) where lp = 1" > offsets.txt
  $Q -q -c "checkpoint"
  od -An -tu4 -j 0 -N 16 pgd/pg_multixact/offsets/0000 >> offsets.txt
  $Q -tAc "select 1 * 4 as the_byte_of_multixact_1, 2 * 4 as the_byte_of_multixact_2, 1 as where_its_members_start, 3 - 1 as how_many_the_difference_says" >> offsets.txt
  $Q -tAc "select m.xid as the_member, m.mode as the_mode from heap_page_items(get_raw_page('t', 0)), pg_get_multixact_members(t_xmax::text::xid) as m where lp = 1" > members.txt
  od -An -tu1 -j 0 -N 4 pgd/pg_multixact/members/0000 >> members.txt
  od -An -tu4 -j 4 -N 12 pgd/pg_multixact/members/0000 >> members.txt
  $Q -tAc "select v as status_value, n as what_it_means from (values (0, 'for key share'), (1, 'for share'), (2, 'for no key update'), (3, 'for update'), (4, 'no key update'), (5, 'update')) as s(v, n) order by v" >> members.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as the_lockers_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" > freeze.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "0" ] && break; sleep 1; done
  $Q -tAc "select lp, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, (select count(*) from pg_get_multixact_members(t_xmax::text::xid)) as members_still_listed from heap_page_items(get_raw_page('t', 0)) where lp = 1" >> freeze.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select name, blks_zeroed > 0 as zeroed_any, blks_written > 0 as wrote_any, blks_hit > 0 as hit_any from pg_stat_slru where name like 'multixact%' order by name" >> freeze.txt
  $Q -q -c "vacuum (freeze) t"
  $Q -tAc "select lp, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 768 as xmin_frozen from heap_page_items(get_raw_page('t', 0)) order by lp" >> freeze.txt
  $Q -tAc "select relminmxid as the_tables_oldest, mxid_age(relminmxid) as its_age, (select count(*) from pg_get_multixact_members('1'::xid)) as multixact_1_still_lists, (select count(*) from t) as rows_at_the_end from pg_class where oid = 't'::regclass" >> freeze.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "sizes.txt has the arithmetic of the two files"
    run: cd /home/learner/lab/mx-t2 && test -s sizes.txt && cat sizes.txt
    expect: |
      5521|2048|65536|20|409|1636
      2
      pgd/pg_multixact/offsets/0000 is 8192 bytes
      pgd/pg_multixact/members/0000 is 8192 bytes
  - name: "offsets.txt has the entries read by hand"
    run: cd /home/learner/lab/mx-t2 && test -s offsets.txt && cat offsets.txt
    expect: |
      1|4096|2
                0          1          3          0
      4|8|1|2
  - name: "members.txt has the flags and the ids"
    run: cd /home/learner/lab/mx-t2 && test -s members.txt && cat members.txt
    expect: |
      755|sh
      756|sh
         0   1   1   0
                0        755        756
      0|for key share
      1|for share
      2|for no key update
      3|for update
      4|no key update
      5|update
  - name: "freeze.txt has the freeze taking the multixact away"
    run: cd /home/learner/lab/mx-t2 && test -s freeze.txt && cat freeze.txt
    expect: |
      2
      1|1|4096|2
      multixact_member|t|t|t
      multixact_offset|t|t|t
      1|0|0|768
      2|0|0|768
      2|0|2|2
```
```task
id: p-mx-foreign-keys
title: "Where multixacts come from, and the other two engines"
folder: /home/learner/lab/mx-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mx-t3
  cd /home/learner/lab/mx-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f keyshare.txt update.txt other.txt compare.txt initdb.log lab.log mx.db
  mysql learner -e "drop table if exists mx_t" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5522 with autovacuum off and pageinspect and a parent table and a child table with a foreign key and one parent row, then write keyshare.txt with the port and the rows in each and the counter, a background session inserting a child row and holding it open, the parent line pointer with the id in its xmax and the multi bit and the key share and lock only bits, and the transaction id locks with their mode.
  2. Write update.txt with an update of the parent while that child insert is still open, both line pointers with the xmax and the multi bit and the lock only bit and whether the update was heap only, every member of the multixact with its mode, the rows in the parent with what it says and the rows in the child, the sessions you ended, and the child rows afterwards with the counter and the member slot after a checkpoint.
  3. Write other.txt with the other server engine and whether its performance schema is on, how many tables could list the lockers of a row and how many rows the one that matters holds, two sessions holding a share lock on one row with the open transactions and the row and table locks they hold, a third asking for the same row with for update with the transactions and how many are waiting and how many columns the row itself holds, and the open transactions and tables of yours at the end.
  4. Write compare.txt with a SQLite table of one row and its locking mode and journal mode, a writing transaction there with the error a second writer gets and the value after a rollback, an integrity check with the rows at the end, and a three row table naming each engine with where the lockers of a row live and what the row itself holds.
hints:
  - 'a foreign key check takes a key share lock on the parent row, so an open insert into the child is all you need to lock a parent'
  - 'the update has to allocate a multixact holding the key share locker and itself, so read the old version of the parent row'
  - 'the other server needs an explicit database, and each of the two lockers needs a background client of its own'
  - 'every sqlite3 call that mixes SQL with a shell dot command should run under stdbuf -oL so the order matches a terminal'
solution: |
  cd /home/learner/lab/mx-t3
  W=/home/learner/lab/mx-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5522" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5522 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5522 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table p (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "create table c (id int primary key, p_id int references p(id))" -c "insert into p values (1, 'parent')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from p) as rows_in_the_parent, (select count(*) from c) as rows_in_the_child, next_multixact_id as the_next_multixact from pg_control_checkpoint()" > keyshare.txt
  (psql -w -X -h $W -p 5522 -d postgres -c "begin" -c "insert into c values (1, 1)" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "1" ] && break; sleep 1; done
  $Q -tAc "select lp, t_xmin, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 16 as key_share, t_infomask & 128 as lock_only from heap_page_items(get_raw_page('p', 0))" >> keyshare.txt
  $Q -tAc "select locktype, mode, granted from pg_locks where locktype = 'transactionid'" >> keyshare.txt
  $Q -q -c "update p set note = 'changed' where id = 1"
  $Q -tAc "select lp, t_xmin, t_xmax as the_xmax, t_infomask & 4096 as xmax_is_multi, t_infomask & 128 as lock_only, t_infomask2 & 16384 as hot_updated from heap_page_items(get_raw_page('p', 0)) order by lp" > update.txt
  $Q -tAc "select t_xmax as the_multixact, m.xid as the_member, m.mode as the_mode from heap_page_items(get_raw_page('p', 0)), pg_get_multixact_members(t_xmax::text::xid) as m where t_infomask & 4096 > 0" >> update.txt
  $Q -tAc "select count(*) as rows_in_the_parent, (select note from p where id = 1) as what_it_says, (select count(*) from c) as rows_in_the_child from p" >> update.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" >> update.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid'")" = "0" ] && break; sleep 1; done
  $Q -q -c "checkpoint"
  $Q -tAc "select (select count(*) from c) as rows_in_the_child_after_that, next_multixact_id as the_next_multixact, next_multi_offset as the_next_member_slot from pg_control_checkpoint()" >> update.txt
  mysql learner -e "drop table if exists mx_t" > /dev/null 2>&1
  mysql learner -e "create table mx_t (id int primary key, note varchar(20)) engine = innodb" > /dev/null 2>&1
  mysql learner -e "insert into mx_t values (1, 'one'), (2, 'two')" > /dev/null 2>&1
  mysql learner -N -e "select concat('the engine is ', @@default_storage_engine, ' and performance_schema is ', if(@@performance_schema, 'on', 'off'))" > other.txt
  mysql learner -N -e "select concat('tables that could list the lockers of a row ', count(*)) from information_schema.tables where table_name in ('data_locks', 'data_lock_waits', 'innodb_locks', 'innodb_lock_waits')" >> other.txt
  mysql learner -N -e "select concat('rows in data_locks ', count(*)) from performance_schema.data_locks" >> other.txt 2>&1
  (mysql learner -e "start transaction; select id from mx_t where id = 1 for share; select sleep(10); commit" > /dev/null 2>&1 &)
  (mysql learner -e "start transaction; select id from mx_t where id = 1 for share; select sleep(10); commit" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(mysql learner -N -e "select ifnull(sum(trx_rows_locked), 0) from information_schema.innodb_trx")" = "2" ] && break; sleep 1; done
  mysql learner -N -e "select concat('open transactions ', count(*), ' holding row locks ', sum(trx_rows_locked), ' and table locks ', sum(trx_tables_locked)) from information_schema.innodb_trx" >> other.txt
  (mysql learner -e "start transaction; select id from mx_t where id = 1 for update; select sleep(2); commit" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx where trx_state = 'LOCK WAIT'")" = "1" ] && break; sleep 1; done
  mysql learner -N -e "select concat('transactions now ', count(*), ' of which waiting ', sum(trx_state = 'LOCK WAIT'), ' while the row itself holds ', (select n_cols from information_schema.innodb_tables where name = 'learner/mx_t'), ' columns of which two are mine') from information_schema.innodb_trx" >> other.txt
  for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" = "0" ] && break; sleep 1; done
  mysql learner -e "drop table mx_t"
  mysql learner -N -e "select concat('open transactions at the end ', count(*), ' and tables of mine left ', (select count(*) from information_schema.tables where table_schema = 'learner')) from information_schema.innodb_trx" >> other.txt
  rm -f mx.db
  stdbuf -oL sqlite3 mx.db "create table r (id int primary key, note text)" "insert into r values (1, 'one')" "select 'the rows are ' || count(*) from r" "pragma locking_mode" "pragma journal_mode" > compare.txt
  stdbuf -oL sqlite3 mx.db "begin immediate" "update r set note = 'mine' where id = 1" ".shell stdbuf -oL sqlite3 mx.db \"update r set note = 'theirs' where id = 1\" 2>&1 | head -1" "rollback" "select 'and it still says ' || note from r where id = 1" >> compare.txt
  stdbuf -oL sqlite3 mx.db "pragma integrity_check" "select 'rows at the end ' || count(*) from r" >> compare.txt
  rm -f mx.db
  $Q -tAc "select e as engine, w as where_the_lockers_live, i as what_the_row_holds from (values ('postgres', 'in the row, as a multixact id when there is more than one', 'one xmax with a bit saying which kind of number it is'), ('mysql', 'in a lock table in memory, readable only with performance schema on', 'one transaction id, the last writer'), ('sqlite', 'nowhere, because the unit of locking is the file', 'nothing, there are no ids in a row')) as t(e, w, i)" >> compare.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "keyshare.txt has the lock a foreign key takes"
    run: cd /home/learner/lab/mx-t3 && test -s keyshare.txt && cat keyshare.txt
    expect: |
      5522|1|0|1
      1|755|756|0|16|128
      transactionid|ExclusiveLock|t
  - name: "update.txt has the multixact an update allocates"
    run: cd /home/learner/lab/mx-t3 && test -s update.txt && cat update.txt
    expect: |
      1|755|1|4096|0|16384
      2|757|756|0|128|0
      1|756|keysh
      1|757|nokeyupd
      1|changed|0
      1
      0|2|3
  - name: "other.txt has the other engine lock table"
    run: cd /home/learner/lab/mx-t3 && test -s other.txt && cat other.txt
    expect: |
      the engine is InnoDB and performance_schema is off
      tables that could list the lockers of a row 3
      rows in data_locks 0
      open transactions 2 holding row locks 2 and table locks 2
      transactions now 3 of which waiting 1 while the row itself holds 5 columns of which two are mine
      open transactions at the end 0 and tables of mine left 0
  - name: "compare.txt has SQLite and the three engines"
    run: cd /home/learner/lab/mx-t3 && test -s compare.txt && cat compare.txt
    expect: |
      the rows are 1
      normal
      delete
      Error: stepping, database is locked (5)
      and it still says one
      ok
      rows at the end 1
      postgres|in the row, as a multixact id when there is more than one|one xmax with a bit saying which kind of number it is
      mysql|in a lock table in memory, readable only with performance schema on|one transaction id, the last writer
      sqlite|nowhere, because the unit of locking is the file|nothing, there are no ids in a row
```
