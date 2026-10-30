---
id: logical-replication
title: "Logical replication"
summary: "Publish a table on one server, subscribe to it from another, and find out what arrives, what never does, and what happens when the two copies disagree."
minutes: 60
objectives:
  - "Create a publication, read the four catalogs behind it, and say what FOR ALL TABLES actually means"
  - "Explain replica identity, meet the two errors a table without one produces, and set it four ways"
  - "Create a subscription, watch the initial copy, and read the three views that monitor it"
  - "Name what logical replication does not carry, and fix a subscriber that a publisher-side change has broken"
  - "Produce a conflict, read PG18's conflict report, resolve it two ways, and compare the whole thing with MySQL"
---

The five lessons before this one shipped the write-ahead log. A standby built that way is a copy of the whole cluster, byte for byte, on the same major version, and it answers reads and nothing else.

This lesson ships rows instead. A publisher decodes its own log back into inserts, updates and deletes, and a subscriber applies them as if a client had sent them. That difference buys four things streaming cannot give you: one table instead of a whole cluster, two servers on different major versions, a subscriber that accepts writes of its own, and two databases that replicate to each other at the same time.

It costs you four things as well, and the second half of the lesson is about those. The schema does not travel. Sequences do not travel. A table needs something that identifies a row before it can be updated at all. And because the subscriber is a real server that anybody can write to, the two sides can disagree, which is a kind of failure physical replication cannot have.

This lab is two ordinary servers under /home/learner/lab/lr: a publisher on port 5901 and a subscriber on 5902, each with its own socket. Neither is a copy of the other. Later, two MySQL servers on 3307 and 3308 do the same job with a binary log that was already logical, and a pair of SQLite files show what is left of the idea when there is no server at all.

## What has to be true first

Logical decoding needs the log to carry more than recovery needs, and that is one setting on the publisher that needs a restart.

```console runnable
$ psql -p 5901 -Xw -c "select name, setting, context from pg_settings where name in ('wal_level', 'max_wal_senders', 'max_replication_slots') order by name"
         name          | setting |  context   
-----------------------+---------+------------
 max_replication_slots | 10      | postmaster
 max_wal_senders       | 10      | postmaster
 wal_level             | logical | postmaster
(3 rows)
```

A log level of logical writes the extra information a decoder needs, which is mostly the old version of a row for updates and deletes. A sender count above zero and a slot count above zero are the same two settings a physical standby needed, because a subscription is a walsender and a slot like any other. The context column says which of them you can change without stopping the server.

The subscriber has its own four, and they are about processes rather than about the log.

```console runnable
$ psql -p 5902 -Xw -c "select name, setting, context from pg_settings where name in ('max_logical_replication_workers', 'max_sync_workers_per_subscription', 'max_worker_processes', 'wal_retrieve_retry_interval') order by name"
               name                | setting |  context   
-----------------------------------+---------+------------
 max_logical_replication_workers   | 4       | postmaster
 max_sync_workers_per_subscription | 2       | sighup
 max_worker_processes              | 8       | postmaster
 wal_retrieve_retry_interval       | 5000    | sighup
(4 rows)
```

A subscription runs one apply worker, and during the initial copy of a table it also runs a table synchronization worker, up to two per subscription at once. Both come out of the pool that the first number bounds, and that pool comes out of the background worker slots the whole server shares, which is the last number. The retry interval is how long a broken apply worker waits before trying again, and five seconds is the number to remember: everything that goes wrong in this lesson goes wrong every five seconds until somebody fixes it.

Now the two servers. Neither was built from the other.

```console runnable
$ psql -p 5901 -Xw -c "select pg_is_in_recovery() as recovering, (select count(*) from pg_replication_slots) as slots"
 recovering | slots 
------------+-------
 f          |     0
(1 row)
```

```console runnable
$ psql -p 5902 -Xw -c "select pg_is_in_recovery() as recovering, (select count(*) from pg_replication_slots) as slots"
 recovering | slots 
------------+-------
 f          |     0
(1 row)
```

Both are primaries. Neither is in recovery, neither has a slot yet, and they do not have the same identity.

```console runnable
$ [ "$(psql -p 5901 -XtAw -c "select system_identifier from pg_control_system()")" = "$(psql -p 5902 -XtAw -c "select system_identifier from pg_control_system()")" ]; echo "exit $?"
exit 1
```

An exit status of 1 from that comparison is the point: these are two unrelated clusters that were each created by their own initdb. A physical standby could never say that, because a base backup copies the identifier along with everything else.

The publisher already has rows.

```console runnable
$ psql -p 5901 -Xw -c "select count(*) as orders, (select count(*) from audit) as audit from orders"
 orders | audit 
--------+-------
   2000 |     5
(1 row)
```

The subscriber has the same two tables and no rows in either.

```console runnable
$ psql -p 5902 -Xw -c "select count(*) as orders, (select count(*) from audit) as audit from orders"
 orders | audit 
--------+-------
      0 |     0
(1 row)
```

The tables on the subscriber were created by hand, with the same statement, because logical replication will not create them. That is the first thing to internalise and the source of most of the surprises later on: the subscriber's copy of a table is a table the subscriber's administrator made, and nothing keeps the two definitions in step afterwards.

```console runnable
$ psql -p 5902 -Xw -c "\d orders"
                               Table "public.orders"
 Column |     Type      | Collation | Nullable |              Default               
--------+---------------+-----------+----------+------------------------------------
 id     | bigint        |           | not null | nextval('orders_id_seq'::regclass)
 amount | numeric(10,2) |           |          | 1.00
 pad    | text          |           |          | 
Indexes:
    "orders_pkey" PRIMARY KEY, btree (id)
```

## A publication

A publication is a named set of tables on the publisher, plus four flags saying which kinds of change it carries. It is not a process and it does not connect to anything. Creating one is a catalog row and nothing else.

```console runnable
$ psql -p 5901 -Xw -c "create publication pub_orders for table orders"
CREATE PUBLICATION
```

The catalog has ten columns, which is the whole of the feature.

```console runnable
$ psql -p 5901 -Xw -c "select attname from pg_attribute where attrelid = 'pg_publication'::regclass and attnum > 0 order by attnum"
   attname    
--------------
 oid
 pubname
 pubowner
 puballtables
 pubinsert
 pubupdate
 pubdelete
 pubtruncate
 pubviaroot
 pubgencols
(10 rows)
```

The row for the publication just created reads like this.

```console runnable
$ psql -p 5901 -Xw -c "select pubname, puballtables, pubinsert, pubupdate, pubdelete, pubtruncate, pubviaroot, pubgencols from pg_publication"
  pubname   | puballtables | pubinsert | pubupdate | pubdelete | pubtruncate | pubviaroot | pubgencols 
------------+--------------+-----------+-----------+-----------+-------------+------------+------------
 pub_orders | f            | t         | t         | t         | t           | f          | n
(1 row)
```

The four publish flags default to on, so a plain publication carries inserts, updates, deletes and truncates. The all-tables flag is off because this one names a table. The via-root flag is about partitioned tables, and the generated-columns flag is PG18's answer to whether a generated column is sent as a value or left for the subscriber to compute.

Which tables a publication holds is a second catalog, and the readable view over it adds the two things a filter would put there.

```console runnable
$ psql -p 5901 -Xw -c "select pubname, schemaname, tablename, attnames, rowfilter from pg_publication_tables"
  pubname   | schemaname | tablename |    attnames     | rowfilter 
------------+------------+-----------+-----------------+-----------
 pub_orders | public     | orders    | {id,amount,pad} | 
(1 row)
```

The attnames column is the list of columns being published, which is every column because this publication did not name any, and the rowfilter column is empty for the same reason. Both of those are what the next lesson is about.

Underneath the view is the table that actually stores the membership, one row per table per publication.

```console runnable
$ psql -p 5901 -Xw -c "select (select pubname from pg_publication p where p.oid = pr.prpubid) as pubname, pr.prrelid::regclass as table, pr.prattrs, pr.prqual from pg_publication_rel pr"
  pubname   | table  | prattrs | prqual 
------------+--------+---------+--------
 pub_orders | orders |         | 
(1 row)
```

Its publication column is an oid, which is why that query looks the way it does: pg_publication_rel stores the publication by oid and the regclass cast that turns the table oid into a name does not work on a publication oid. The prattrs and prqual columns are the stored form of the column list and the row filter.

A publication can also name everything, which is a different thing from naming every table that exists right now.

```console runnable
$ psql -p 5901 -Xw -c "create publication pub_all for all tables"
CREATE PUBLICATION
```

And a publication can carry one kind of change only.

```console runnable
$ psql -p 5901 -Xw -c "create publication pub_ins for table orders with (publish = 'insert')"
CREATE PUBLICATION
```

Read the three of them together.

```console runnable
$ psql -p 5901 -Xw -c "select pubname, puballtables, pubinsert, pubupdate, pubdelete, pubtruncate from pg_publication order by pubname"
  pubname   | puballtables | pubinsert | pubupdate | pubdelete | pubtruncate 
------------+--------------+-----------+-----------+-----------+-------------
 pub_all    | t            | t         | t         | t         | t
 pub_ins    | f            | t         | f         | f         | f
 pub_orders | f            | t         | t         | t         | t
(3 rows)
```

The insert-only publication has three flags off. A subscriber to it gets new rows and never sees a change to one or a removal of one, which drifts apart by design and is the right shape for a feed of events and the wrong shape for a copy of a table.

```console runnable
$ psql -p 5901 -Xw -c "select pubname, tablename from pg_publication_tables order by pubname, tablename"
  pubname   | tablename 
------------+-----------
 pub_all    | audit
 pub_all    | orders
 pub_ins    | orders
 pub_orders | orders
(4 rows)
```

The all-tables publication lists both tables without ever having been told about either, and it will list the next table somebody creates too. That is the difference between FOR ALL TABLES and naming the tables: the first is a rule the server evaluates, the second is a list of rows in a catalog.

Not everything can be published. A view holds no rows of its own, so there is nothing to decode.

```console runnable
$ psql -p 5901 -Xw -c "create view v_orders as select id from orders"
CREATE VIEW
```

```console runnable
$ psql -p 5901 -Xw -c "create publication pub_v for table v_orders"
ERROR:  cannot add relation "v_orders" to publication
DETAIL:  This operation is not supported for views.
```

There is a middle form as well, which is every table in a schema.

```console runnable
$ psql -p 5901 -Xw -c "create publication pub_s for tables in schema public"
CREATE PUBLICATION
```

```console runnable
$ psql -p 5901 -Xw -c "select pubname, tablename from pg_publication_tables where pubname = 'pub_s' order by tablename"
 pubname | tablename 
---------+-----------
 pub_s   | audit
 pub_s   | orders
(2 rows)
```

That one is also a rule rather than a list, and it has its own catalog of schemas. Like FOR ALL TABLES it picks up tables created later.

## What a row has to have

An insert can be sent as a row. An update and a delete cannot: they have to say which row on the other side they are about, and the only thing they can say it with is column values. That is what replica identity is, and it is a per-table property with four possible values.

```console runnable
$ psql -p 5901 -Xw -c "select relname, relreplident from pg_class where relname in ('orders', 'audit') order by relname"
 relname | relreplident 
---------+--------------
 audit   | d
 orders  | d
(2 rows)
```

Both tables read d, which means default, which means the primary key. The orders table has one. The audit table does not, and for a table with no primary key the default is not a fallback: it is nothing at all.

Inserting into it is still fine, because an insert carries the whole row and needs no identity.

```console runnable
$ psql -p 5901 -Xw -c "insert into audit values (6, 'still fine')"
INSERT 0 1
```

Updating it is not.

```console runnable
$ psql -p 5901 -Xw -c "update audit set note = 'changed' where id = 1"
ERROR:  cannot update table "audit" because it does not have a replica identity and publishes updates
HINT:  To enable updating the table, set REPLICA IDENTITY using ALTER TABLE.
```

```console runnable
$ psql -p 5901 -Xw -c "delete from audit where id = 1"
ERROR:  cannot delete from table "audit" because it does not have a replica identity and publishes deletes
HINT:  To enable deleting from the table, set REPLICA IDENTITY using ALTER TABLE.
```

Those two errors are the clearest statement of the rule in the server, and they are worth reading closely. The condition is not that the table is replicated, it is that the table publishes updates. Nothing is subscribed to anything yet. The audit table is in the all-tables publication created a moment ago, that publication has its update and delete flags on, and that is enough to make an update on the publisher fail. A publication nobody uses can stop your application from working.

The blunt fix is to publish the whole row as its own identity.

```console runnable
$ psql -p 5901 -Xw -c "alter table audit replica identity full"
ALTER TABLE
```

```console runnable
$ psql -p 5901 -Xw -c "select relname, relreplident from pg_class where relname = 'audit'"
 relname | relreplident 
---------+--------------
 audit   | f
(1 row)
```

```console runnable
$ psql -p 5901 -Xw -c "update audit set note = 'changed' where id = 1"
UPDATE 1
```

Full means every column of the old row travels with every update and delete, and the subscriber finds the row to change by matching all of them. It always works and it is the most expensive choice twice over: the log gets bigger on the publisher, and the subscriber does a sequential scan per changed row unless it happens to have an index that fits.

The better fix is to name a unique index, which has three requirements.

```console runnable
$ psql -p 5901 -Xw -c "create index audit_id_n on audit (id)"
CREATE INDEX
```

```console runnable
$ psql -p 5901 -Xw -c "alter table audit replica identity using index audit_id_n"
ERROR:  cannot use non-unique index "audit_id_n" as replica identity
```

A plain index will not do, and neither will a unique index on a column that can be null. Both of those are the same requirement said twice: the identity has to identify exactly one row, every time.

```console runnable
$ psql -p 5901 -Xw -c "create unique index audit_id_u on audit (id)" -c "alter table audit alter column id set not null"
CREATE INDEX
ALTER TABLE
```

```console runnable
$ psql -p 5901 -Xw -c "alter table audit replica identity using index audit_id_u"
ALTER TABLE
```

```console runnable
$ psql -p 5901 -Xw -c "select relname, relreplident from pg_class where relname = 'audit'"
 relname | relreplident 
---------+--------------
 audit   | i
(1 row)
```

Now the table reads i, for index. That index may not be dropped while it holds the job, and if it is ever dropped with a cascade the table silently falls back to nothing.

Which is the fourth value, and it is a deliberate choice rather than an accident.

```console runnable
$ psql -p 5901 -Xw -c "alter table audit replica identity nothing"
ALTER TABLE
```

```console runnable
$ psql -p 5901 -Xw -c "update audit set note = 'again' where id = 2"
ERROR:  cannot update table "audit" because it does not have a replica identity and publishes updates
HINT:  To enable updating the table, set REPLICA IDENTITY using ALTER TABLE.
```

Replica identity nothing means this table's updates and deletes are not replicable at all, and the same error comes back. It exists for tables you publish inserts from and never change, and for tables where sending the old row would send something you do not want to send.

Put it back to full, because the next section is going to replicate this table.

```console runnable
$ psql -p 5901 -Xw -c "alter table audit replica identity full"
ALTER TABLE
```

## A subscription

Everything so far was on the publisher and none of it moved a single row. A subscription is the other half, and it lives on the subscriber: a connection string, the name of one or more publications, and a background worker that connects and applies what arrives.

```console runnable
$ psql -p 5902 -Xw -c "create subscription sub_orders connection 'host=/home/learner/lab/lr port=5901 dbname=shop user=learner' publication pub_orders"
NOTICE:  created replication slot "sub_orders" on publisher
CREATE SUBSCRIPTION
```

One statement did five things. It wrote a catalog row, connected to the publisher, created a replication slot there with the subscription's name, started a worker, and began copying the table. The notice is the publisher's slot being created, and the only reason you see it is that creating a subscription is the one DDL statement in Postgres that reaches out over the network.

The copy is not instant, so wait for it.

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select srsubstate from pg_subscription_rel")" = "r" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "select count(*) from orders"
 count 
-------
  2000
(1 row)
```

Two thousand rows arrived without anybody running a COPY. That is the initial synchronization, and it is one of the two things logical replication does that streaming cannot: a subscriber starts with the publisher's current contents even though it was never a copy of it.

The subscription catalog has eighteen columns, which is a longer list than the publication's because almost every decision about how a subscription behaves is stored on this side.

```console runnable
$ psql -p 5902 -Xw -c "select attname from pg_attribute where attrelid = 'pg_subscription'::regclass and attnum > 0 order by attnum"
       attname       
---------------------
 oid
 subdbid
 subskiplsn
 subname
 subowner
 subenabled
 subbinary
 substream
 subtwophasestate
 subdisableonerr
 subpasswordrequired
 subrunasowner
 subfailover
 subconninfo
 subslotname
 subsynccommit
 subpublications
 suborigin
(18 rows)
```

```console runnable
$ psql -p 5902 -Xw -c "select subname, subenabled, subbinary, substream, subtwophasestate, subdisableonerr, subpasswordrequired, subrunasowner, subfailover, subslotname, subsynccommit, suborigin, subpublications from pg_subscription"
  subname   | subenabled | subbinary | substream | subtwophasestate | subdisableonerr | subpasswordrequired | subrunasowner | subfailover | subslotname | subsynccommit | suborigin | subpublications 
------------+------------+-----------+-----------+------------------+-----------------+---------------------+---------------+-------------+-------------+---------------+-----------+-----------------
 sub_orders | t          | f         | p         | d                | f               | t                   | f             | f           | sub_orders  | off           | any       | {pub_orders}
(1 row)
```

Reading the interesting ones in order: it is enabled, it is not using the binary protocol, its streaming mode is p for parallel which is PG16 and later's default, two-phase commit is d for disabled, it does not disable itself on an error, it requires a password for a non-superuser owner, it does not run as the table owner, it is not a failover slot, its slot is named after it, it does not wait for its own commits to be flushed locally, and its origin setting of any means it will accept changes that originally came from somewhere else.

The connection string is stored as text and is readable by anybody who can read the catalog.

```console runnable
$ psql -p 5902 -Xw -c "select subconninfo from pg_subscription"
                         subconninfo                          
--------------------------------------------------------------
 host=/home/learner/lab/lr port=5901 dbname=shop user=learner
(1 row)
```

That is the one piece of a subscription worth thinking about before you create it. A password in a connection string is a password in a catalog, which is why the usual arrangement is a .pgpass file on the subscriber or a certificate, not a password here.

Per table, there is a state.

```console runnable
$ psql -p 5902 -Xw -c "select (select subname from pg_subscription s where s.oid = sr.srsubid) as subname, sr.srrelid::regclass as table, sr.srsubstate, sr.srsublsn is not null as has_a_position from pg_subscription_rel sr"
  subname   | table  | srsubstate | has_a_position 
------------+--------+------------+----------------
 sub_orders | orders | r          | t
(1 row)
```

The state letter is the initial copy's progress: i for initialize, d for copying, f for finished copying, s for synchronized, and r for ready. Only r means the apply worker is handling that table normally. The position is where the copy ended and streaming took over, which the worker needs so it applies nothing twice.

The workers themselves are a view.

```console runnable
$ psql -p 5902 -Xw -c "select subname, relid::regclass as table, leader_pid is null as is_the_leader, worker_type, received_lsn is not null as receiving, latest_end_lsn is not null as reporting from pg_stat_subscription"
  subname   | table | is_the_leader | worker_type | receiving | reporting 
------------+-------+---------------+-------------+-----------+-----------
 sub_orders |       | t             | apply       | t         | t
(1 row)
```

One apply worker, no relation of its own because it is handling the whole subscription, no leader because it is the leader, and two positions that say it is receiving and reporting. During the initial copy this view had a second row with worker_type of table synchronization and a relid.

Errors and conflicts are counted separately, and on a healthy subscription they are all zero.

```console runnable
$ psql -p 5902 -Xw -c "select subname, apply_error_count, sync_error_count, confl_insert_exists, confl_update_missing, confl_delete_missing, stats_reset is null as never_reset from pg_stat_subscription_stats"
  subname   | apply_error_count | sync_error_count | confl_insert_exists | confl_update_missing | confl_delete_missing | never_reset 
------------+-------------------+------------------+---------------------+----------------------+----------------------+-------------
 sub_orders |                 0 |                0 |                   0 |                    0 |                    0 | t
(1 row)
```

Back on the publisher, the subscription looks like a slot and a walsender, because that is what it is.

```console runnable
$ psql -p 5901 -Xw -c "select slot_name, plugin, slot_type, database, temporary, active, two_phase, failover, synced from pg_replication_slots"
 slot_name  |  plugin  | slot_type | database | temporary | active | two_phase | failover | synced 
------------+----------+-----------+----------+-----------+--------+-----------+----------+--------
 sub_orders | pgoutput | logical   | shop     | f         | t      | f         | f        | f
(1 row)
```

The slot type is logical rather than physical, the plugin is pgoutput which is the one built into the server, and the slot belongs to a database, which a physical slot never does. That database column is the whole of why a subscription replicates one database and not a cluster: logical decoding reads a database's catalog to turn log records into rows, and one slot can only be attached to one of them.

```console runnable
$ psql -p 5901 -Xw -c "select application_name, state, sync_state, (sent_lsn = replay_lsn) as caught_up from pg_stat_replication"
 application_name |   state   | sync_state | caught_up 
------------------+-----------+------------+-----------
 sub_orders       | streaming | async      | t
(1 row)
```

A walsender like any other, with the subscription's name as its application name, in the streaming state, asynchronous, caught up.

The subscriber's log said what happened, in three lines.

```console runnable
$ sed -n '/apply worker/,$p' s1/pg.log
LOG:  logical replication apply worker for subscription "sub_orders" has started
LOG:  logical replication table synchronization worker for subscription "sub_orders", table "orders" has started
LOG:  logical replication table synchronization worker for subscription "sub_orders", table "orders" has finished
```

The apply worker started, then a table synchronization worker started for the one table and finished with it. On a subscription to fifty tables that third line arrives fifty times, two at a time.

The publisher's log is more interesting than it looks.

```console runnable
$ grep -E "logical decoding|starting logical" p1/pg.log | sed -E 's|0/[0-9A-F]+|<a position>|; s/pg_[0-9]+_sync_[0-9]+_[0-9]+/<the slot the copy used>/'
LOG:  logical decoding found consistent point at <a position>
LOG:  starting logical decoding for slot "sub_orders"
LOG:  logical decoding found consistent point at <a position>
LOG:  logical decoding found consistent point at <a position>
LOG:  starting logical decoding for slot "<the slot the copy used>"
LOG:  logical decoding found consistent point at <a position>
```

Logical decoding found a consistent point twice and started twice, and one of the slots has a name nobody chose: the table synchronization worker makes its own temporary slot, copies the table through it, and drops it when it is finished. That is how the initial copy and the stream get a single consistent handover, and it is why a subscription to many large tables makes many slots on the publisher and can run into the slot limit from [[configuration]].

Now a write.

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (pad) values ('one more')"
INSERT 0 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select count(*) from orders")" = "2001" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "select id, amount, pad from orders order by id desc limit 1"
  id  | amount |   pad    
------+--------+----------
 2001 |   1.00 | one more
(1 row)
```

An update and a delete, which are the ones that needed the identity.

```console runnable
$ psql -p 5901 -Xw -c "update orders set amount = 9.99 where id = 1"
UPDATE 1
```

```console runnable
$ psql -p 5901 -Xw -c "delete from orders where id = 2"
DELETE 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select count(*) from orders")" = "2000" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "select (select amount from orders where id = 1) as id_one, (select count(*) from orders where id = 2) as id_two"
 id_one | id_two 
--------+--------
   9.99 |      0
(1 row)
```

The amount changed and the row is gone, both applied by matching the primary key the publisher sent.

And the table nobody subscribed to has not moved.

```console runnable
$ psql -p 5901 -Xw -c "select count(*) as audit_here from audit"
 audit_here 
------------
          6
(1 row)
```

```console runnable
$ psql -p 5902 -Xw -c "select count(*) as audit_there from audit"
 audit_there 
-------------
           0
(1 row)
```

The audit table has rows on the publisher and none on the subscriber, because the subscription names one publication and that publication names one table. This is the other thing streaming cannot do: a copy of part of a database.

## What does not travel

A subscription carries rows. It does not carry the statements that made the rows possible, which means every change to the publisher's schema is a change somebody has to make on the subscriber too, in the right order, by hand or by whatever tool you use for migrations.

The two failures that come from forgetting are worth producing on purpose, because both of them stop replication dead and both of them say exactly what is wrong in one log line.

Start with a new table.

```console runnable
$ psql -p 5901 -Xw -c "create table shipments (id bigint primary key, note text)"
CREATE TABLE
```

```console runnable
$ psql -p 5901 -Xw -c "select pubname, tablename from pg_publication_tables where tablename = 'shipments'"
 pubname | tablename 
---------+-----------
 pub_all | shipments
 pub_s   | shipments
(2 rows)
```

It is already in the all-tables publication, which nobody is subscribed to, so nothing is watching it.

```console runnable
$ psql -p 5901 -Xw -c "insert into shipments values (1, 'sent')"
INSERT 0 1
```

```console runnable
$ psql -p 5902 -Xw -c "select count(*) as orders, (select count(*) from pg_subscription_rel) as tables_in_the_subscription from orders"
 orders | tables_in_the_subscription 
--------+----------------------------
   2000 |                          1
(1 row)
```

Two thousand and one rows in orders and one table in the subscription. The new table's row went nowhere, because a publication with no subscriber is a rule the decoder never evaluates.

Now add the table to the publication that does have a subscriber.

```console runnable
$ psql -p 5901 -Xw -c "alter publication pub_orders add table shipments"
ALTER PUBLICATION
```

```console runnable
$ psql -p 5901 -Xw -c "insert into shipments values (2, 'second')"
INSERT 0 1
```

```console runnable
$ timeout 40 sh -c 'until grep -q "does not exist" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 "target relation" s1/pg.log
ERROR:  logical replication target relation "public.shipments" does not exist
```

That is the first failure. The publisher decoded an insert for a table the subscriber has never heard of, the apply worker looked for public.shipments by name, and there was nothing there. Notice what the statement that broke it was: an ALTER PUBLICATION on the publisher, run by somebody who was thinking about the publisher. The subscriber was fine a second before.

The whole subscription is stopped, not just that table.

```console runnable
$ psql -p 5902 -Xw -c "select subname, apply_error_count > 0 as has_an_error, sync_error_count > 0 as has_a_sync_error from pg_stat_subscription_stats"
  subname   | has_an_error | has_a_sync_error 
------------+--------------+------------------
 sub_orders | t            | f
(1 row)
```

One apply error and no sync errors. There is no such thing as a partially working subscription: the apply worker is a single stream of transactions in commit order, and a transaction it cannot apply is a transaction it will keep trying to apply, five seconds apart, for ever.

The fix is the table.

```console runnable
$ psql -p 5902 -Xw -c "create table shipments (id bigint primary key, note text)"
CREATE TABLE
```

```console runnable
$ psql -p 5901 -Xw -c "insert into shipments values (3, 'third')"
INSERT 0 1
```

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (pad) values ('after the fix')"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select count(*) from orders")" = "2001" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The orders row arrived, which proves the apply worker is working again. So what happened to the two shipments rows?

```console runnable
$ psql -p 5902 -Xw -c "select count(*) as shipments_here, (select count(*) from pg_subscription_rel) as tables_in_the_subscription from shipments"
 shipments_here | tables_in_the_subscription 
----------------+----------------------------
              0 |                          1
(1 row)
```

Nothing happened to them. The table exists now, the apply worker no longer errors, and the rows are still not there. This is the subtlest fact in the lesson: the apply worker needs the local table to exist before it will even look at a change, and then it needs the table to be in its own list of synchronized tables before it will apply one. The table is not in that list, so every change for it is read and dropped.

Putting it in the list is one statement.

```console runnable
$ psql -p 5902 -Xw -c "alter subscription sub_orders refresh publication"
ALTER SUBSCRIPTION
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select count(*) from pg_subscription_rel where srsubstate::text = chr(114)")" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "select srrelid::regclass as table, srsubstate from pg_subscription_rel order by 1"
   table   | srsubstate 
-----------+------------
 orders    | r
 shipments | r
(2 rows)
```

```console runnable
$ psql -p 5902 -Xw -c "select id, note from shipments order by id"
 id |  note  
----+--------
  1 | sent
  2 | second
  3 | third
(3 rows)
```

A refresh compares the publication's current table list with the subscription's, adds what is new, starts a synchronization worker for it, and copies the table. All three rows are there, including the two that arrived while the subscriber had nowhere to put them, because the copy takes the table as it is now and not the changes it missed.

A refresh is not automatic and nothing will do it for you. Adding a table to a publication and not refreshing the subscription is a table that replicates nothing, with no error anywhere.

The second failure is a column.

```console runnable
$ psql -p 5901 -Xw -c "alter table orders add column note text"
ALTER TABLE
```

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (pad, note) values ('with a note', 'hello')"
INSERT 0 1
```

```console runnable
$ timeout 40 sh -c 'until grep -q "missing replicated column" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 "missing replicated column" s1/pg.log
ERROR:  logical replication target relation "public.orders" is missing replicated column: "note"
```

The wording is precise and worth remembering: the target relation is missing a replicated column. The publisher's insert carried four values because the publication publishes all columns and the table now has four. The subscriber's table has three.

The fix is the same shape as before.

```console runnable
$ psql -p 5902 -Xw -c "alter table orders add column note text"
ALTER TABLE
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select count(*) from orders where note is not null")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "select id, pad, note from orders where note is not null"
  id  |     pad     | note  
------+-------------+-------
 2003 | with a note | hello
(1 row)
```

The apply worker retried, found the column, and applied the row that had been stuck. Which gives the rule for schema changes under logical replication: add columns on the subscriber first and drop them on the publisher first. A column that exists on the subscriber and not the publisher is harmless, because the subscriber just leaves it at its default. A column that exists on the publisher and not the subscriber stops everything.

The last thing that does not travel is the one that surprises people after a failover rather than during setup.

```console runnable
$ psql -p 5901 -XtAw -c "select last_value from orders_id_seq"
2003
```

```console runnable
$ psql -p 5902 -XtAw -c "select last_value from orders_id_seq"
1
```

The publisher's sequence is at 2003 and the subscriber's has never moved. Sequence values arrive as data, in the id column of the rows being copied, and the subscriber's own sequence is untouched by that. If the subscriber is ever promoted to take writes of its own, its first insert gets id 1 and collides with two thousand rows that already exist. Nothing in logical replication will warn you about that, and the only cure is to set the sequences by hand at the moment you switch over, which is the part of a logical-replication upgrade that gets forgotten.

## When the two sides disagree

A physical standby cannot disagree with its primary, because it will not accept a write. A subscriber will accept writes from anybody, which means the row the apply worker is about to insert may already be there, or the row it is about to update may already be gone.

Postgres 18 calls these conflicts and reports them by name. Three of them matter, and the first one is an error that stops everything.

```console runnable
$ psql -p 5902 -Xw -c "insert into orders (id, pad) values (5000, 'written on the subscriber')"
INSERT 0 1
```

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (id, pad) values (5000, 'written on the publisher')"
INSERT 0 1
```

One row with id 5000 written locally on the subscriber, and one row with the same id written on the publisher a moment later. Both statements succeeded; neither server knows anything is wrong.

```console runnable
$ timeout 40 sh -c 'until grep -q "conflict=insert_exists" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 "conflict=insert_exists" s1/pg.log
ERROR:  conflict detected on relation "public.orders": conflict=insert_exists
```

```console runnable
$ grep -m1 "already exists in unique index" s1/pg.log | sed -E 's/transaction [0-9]+/transaction <an id>/'
DETAIL:  Key already exists in unique index "orders_pkey", modified in transaction <an id>.
```

```console runnable
$ grep -m1 "processing remote data" s1/pg.log | sed -E 's|0/[0-9A-F]+|<a position>|; s/transaction [0-9]+/transaction <an id>/g; s/origin "pg_[0-9]+"/origin "<the subscription>"/'
CONTEXT:  processing remote data for replication origin "<the subscription>" during message type "INSERT" in transaction <an id>, finished at <a position>
```

Three lines. The error names the relation and the conflict type, which is insert_exists: a row with that key is already here. The detail names the index that refused it and the local transaction that put the row there, which is the piece of information you actually need, because it tells you the row was written on this server rather than received from somewhere. And the context line is the one to learn, because every apply error has it: it says which replication origin was being applied, what kind of message it was, which table it was for, and the position in the publisher's log at which that transaction finished. That last number is the one the skip mechanism takes.

The subscription is stopped and counting.

```console runnable
$ psql -p 5902 -Xw -c "select apply_error_count > 0 as errors, confl_insert_exists > 0 as insert_conflicts, (select count(*) from pg_stat_subscription) as workers from pg_stat_subscription_stats"
 errors | insert_conflicts | workers 
--------+------------------+---------
 t      | t                |       1
(1 row)
```

Both the error counter and the insert_exists conflict counter are above zero and the worker is still there. It is still there because it keeps restarting.

```console runnable
$ P1=$(grep -c "conflict=insert_exists" s1/pg.log)
```

```console runnable
$ sleep 7; [ "$(grep -c "conflict=insert_exists" s1/pg.log)" -gt "$P1" ]; echo "exit $?"
exit 0
```

An exit status of 0 from that comparison means the same conflict was logged again during those seven seconds. Nothing is draining, nothing is being skipped, and nothing will time out. A conflicted subscription is a subscription that is permanently seven seconds behind whatever you do next, and on a busy publisher it is also a replication slot that is holding the log and filling a disk, which is the lesson from [[configuration]] arriving from a different direction.

The first way out is to make the conflict untrue.

```console runnable
$ psql -p 5902 -Xw -c "delete from orders where id = 5000"
DELETE 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select pad from orders where id = 5000")" = "written on the publisher" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "select id, pad from orders where id = 5000"
  id  |           pad            
------+--------------------------
 5000 | written on the publisher
(1 row)
```

Deleting the local row let the publisher's row land, and the subscriber now holds the publisher's version. That is the right fix almost every time: the publisher is the authority, the local row was a mistake, so remove the local row and let replication proceed. The apply worker needed no help and no restart.

The second way out is to tell the subscription to give up on that one transaction, which you reach for when the local row is the one you want to keep.

```console runnable
$ cp s1/pg.log before.log
```

```console runnable
$ psql -p 5902 -Xw -c "insert into orders (id, pad) values (5001, 'in the way')"
INSERT 0 1
```

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (id, pad) values (5001, 'blocked')"
INSERT 0 1
```

```console runnable
$ timeout 40 sh -c 'until [ "$(grep -c conflict=insert_exists s1/pg.log)" -gt "$(grep -c conflict=insert_exists before.log)" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -oE "finished at 0/[0-9A-F]+" s1/pg.log | tail -1 | sed -E 's|0/[0-9A-F]+|<a position>|'
finished at <a position>
```

The position from the context line is the argument. Reading it out of the log is the normal way to get it, and it is worth saying plainly that there is no other way: the skip takes the exact finish position of the exact transaction, and a position that does not match one makes the setting do nothing at all.

```console runnable
$ P2=$(grep -oE "finished at 0/[0-9A-F]+" s1/pg.log | tail -1 | sed "s/finished at //")
```

```console runnable
$ psql -p 5902 -Xw -c "alter subscription sub_orders skip (lsn = '$P2')"
ALTER SUBSCRIPTION
```

```console runnable
$ timeout 60 sh -c 'until grep -q "completed skipping" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "skipping transaction" s1/pg.log | sed -E 's|0/[0-9A-F]+|<a position>|'
LOG:  logical replication starts skipping transaction at LSN <a position>
LOG:  logical replication completed skipping transaction at LSN <a position>
```

Two log lines, starting and completing, with the position in both.

```console runnable
$ psql -p 5902 -Xw -c "select id, pad from orders where id = 5001"
  id  |    pad     
------+------------
 5001 | in the way
(1 row)
```

```console runnable
$ psql -p 5902 -Xw -c "select subskiplsn from pg_subscription"
 subskiplsn 
------------
 0/0
(1 row)
```

The local row survived, the publisher's row is gone for ever, and the skip position has reset itself to zero so the next transaction is applied normally. That is the trade: a skip is a transaction you have decided to lose, and if that transaction contained changes to five tables you have lost all five. Nothing records that it happened except those two log lines.

There is a third way, which is to stop the retrying from happening at all.

```console runnable
$ psql -p 5902 -Xw -c "alter subscription sub_orders set (disable_on_error = true)"
ALTER SUBSCRIPTION
```

```console runnable
$ psql -p 5902 -Xw -c "insert into orders (id, pad) values (5003, 'in the way again')"
INSERT 0 1
```

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (id, pad) values (5003, 'blocked again')"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until grep -q "has been disabled" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 "has been disabled" s1/pg.log
LOG:  subscription "sub_orders" has been disabled because of an error
```

```console runnable
$ psql -p 5902 -Xw -c "select subname, subenabled, subdisableonerr from pg_subscription"
  subname   | subenabled | subdisableonerr 
------------+------------+-----------------
 sub_orders | f          | t
(1 row)
```

The subscription disabled itself. No retry loop, no slot quietly filling the disk, and one log line that a monitoring system can match on. The cost is that replication is now off until somebody turns it back on, which is the right trade for most installations and the wrong one for a subscription that feeds something nobody watches.

Turning it back on is the fix plus one statement.

```console runnable
$ psql -p 5902 -Xw -c "delete from orders where id = 5003"
DELETE 1
```

```console runnable
$ psql -p 5902 -Xw -c "alter subscription sub_orders enable"
ALTER SUBSCRIPTION
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XtAw -c "select pad from orders where id = 5003")" = "blocked again" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "alter subscription sub_orders set (disable_on_error = false)"
ALTER SUBSCRIPTION
```

The other two conflicts are not errors, and that is the part worth knowing about them.

```console runnable
$ psql -p 5902 -Xw -c "delete from orders where id = 10"
DELETE 1
```

```console runnable
$ psql -p 5901 -Xw -c "update orders set amount = 7.77 where id = 10"
UPDATE 1
```

```console runnable
$ timeout 40 sh -c 'until grep -q "conflict=update_missing" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 -A 1 "conflict=update_missing" s1/pg.log
LOG:  conflict detected on relation "public.orders": conflict=update_missing
DETAIL:  Could not find the row to be updated.
```

The row to update was not there, the server said so, and then it carried on. An update that finds nothing is a no-op in SQL and the apply worker treats it as one: it reports the conflict, counts it, and applies the next change. The same is true when a delete finds nothing.

```console runnable
$ psql -p 5901 -Xw -c "delete from orders where id = 10"
DELETE 1
```

```console runnable
$ timeout 40 sh -c 'until grep -q "conflict=delete_missing" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 -A 1 "conflict=delete_missing" s1/pg.log
LOG:  conflict detected on relation "public.orders": conflict=delete_missing
DETAIL:  Could not find the row to be deleted.
```

Which means these two conflicts are the ones you will never notice without looking.

```console runnable
$ sleep 3; psql -p 5902 -Xw -c "select confl_insert_exists > 0 as insert_exists, confl_update_missing > 0 as update_missing, confl_delete_missing > 0 as delete_missing, (select count(*) from pg_stat_subscription) as workers from pg_stat_subscription_stats"
 insert_exists | update_missing | delete_missing | workers 
---------------+----------------+----------------+---------
 t             | t              | t              |       1
(1 row)
```

The counters are the only record that anything happened, and the gap they describe is permanent: the subscriber is missing a row the publisher has, no error was raised, and the next update to that row will be reported as missing again. Before Postgres 18 there was not even a log line. If you take one monitoring query out of this lesson, make it the one that watches those counters.

## The same job in MySQL

MySQL has one kind of replication and it is this one. There is no physical mode, no byte-for-byte copy of the data directory being shipped over a connection; the binary log holds row changes and a replica applies them, which is what logical replication means. So everything in this lesson has a MySQL equivalent, and the differences are not about the mechanism but about what is missing from it.

Two servers again, a source on 3307 and a replica on 3308, each with its own data directory, its own socket and its own binary log.

```console runnable
$ /usr/sbin/mysqld --no-defaults --initialize-insecure --datadir=$M/d1 --log-error=$M/d1-init.err --innodb-buffer-pool-size=64M > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/sbin/mysqld --no-defaults --initialize-insecure --datadir=$M/d2 --log-error=$M/d2-init.err --innodb-buffer-pool-size=64M > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/sbin/mysqld --no-defaults --datadir=$M/d1 --socket=$M/d1.sock --port=3307 --pid-file=$M/d1.pid --log-error=$M/d1.err --server-id=1 --log-bin=$M/d1-bin --gtid-mode=ON --enforce-gtid-consistency=ON --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ /usr/sbin/mysqld --no-defaults --datadir=$M/d2 --socket=$M/d2.sock --port=3308 --pid-file=$M/d2.pid --log-error=$M/d2.err --server-id=2 --log-bin=$M/d2-bin --relay-log=$M/d2-relay --gtid-mode=ON --enforce-gtid-consistency=ON --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 90 sh -c 'until ss -ltn | grep -q ":3307"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until ss -ltn | grep -q ":3308"; do sleep 1; done'; echo "exit $?"
exit 0
```

The three settings that make row changes legible are all defaults on a modern server, and the fourth is the server identity that replication is built on.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "select @@binlog_format as format, @@binlog_row_image as row_image, @@gtid_mode as gtid, @@server_id as id"
+--------+-----------+------+------+
| format | row_image | gtid | id   |
+--------+-----------+------+------+
| ROW    | FULL      | ON   |    1 |
+--------+-----------+------+------+
```

The format is ROW, which is what sends the rows themselves rather than the statement that produced them. The row image is FULL, which is the setting the next section is about and is MySQL's answer to a replica identity. The transaction identifiers are on, which is how a replica asks for what it has not seen yet rather than for a position in a file. And the server id is 1, because every server in a replication topology needs a different one and nothing works without it.

Now the data, created on the source only.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "create database shop; create table shop.orders (id bigint primary key, amount decimal(10,2), pad varchar(60)); insert into shop.orders values (1, 1.00, 'first'), (2, 2.00, 'second'); create table shop.audit (id bigint, note varchar(40)); insert into shop.audit values (1, 'made'), (2, 'made')"
```

And the replica, which has nothing. No database, no table, nobody told it anything.

```console runnable
$ mysql -S $M/d2.sock -u root -NB -e "show databases"
information_schema
mysql
performance_schema
sys
```

Four system databases and no shop. Keep that in mind, because this is the first real difference from Postgres and it works the other way round from what you would expect.

A replication account, with the right that lets it read the log.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "create user repl@'%' identified by 'labpass'; grant replication slave on *.* to repl@'%'"
```

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "select user, host, plugin from mysql.user where user = 'repl'"
+------+------+-----------------------+
| user | host | plugin                |
+------+------+-----------------------+
| repl | %    | caching_sha2_password |
+------+------+-----------------------+
```

The plugin column is the one to notice, and it is the reason the next three blocks go the way they do.

The replica is pointed at the source with one statement. The position argument is the interesting one, since asking for transactions by identifier rather than by file and offset is what lets a replica be pointed somewhere else later without anybody working out where it had got to.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "change replication source to source_host='127.0.0.1', source_port=3307, source_user='repl', source_password='labpass', source_auto_position=1"
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "start replica"
```

That looked fine. It is not fine.

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select last_error_number from performance_schema.replication_connection_status")" != "0" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Last_IO_Errno|Last_IO_Error:" | sed -E 's|attempt [0-9]+/[0-9]+|attempt <n> of <n>|'
           Replica_IO_Running: Connecting
                Last_IO_Errno: 2061
                Last_IO_Error: Error connecting to source 'repl@127.0.0.1:3307'. This was attempt <n> of <n>, with a delay of 60 seconds between attempts. Message: Authentication plugin 'caching_sha2_password' reported error: Authentication requires secure connection.
```

The receiver is not running, the error number is 2061, and the message says that the authentication plugin reported that authentication requires a secure connection. The account was created with the default plugin, which is caching_sha2_password, and that plugin will not send a password over a connection with no TLS unless it can fetch the server's public key first. The attempt number in the message counts up because a replica that cannot connect keeps trying, which is the behaviour from the first lesson in this module.

There are three ways out and only one of them is a one-liner. You can give the source a certificate and require TLS, which is what a real deployment does. You can create the account with the older authentication plugin, which is the advice in a great many upgrade guides written before MySQL 8.4 stopped loading that plugin by default. Or you can tell the replica to ask for the public key, which is the option the earlier lessons in this module passed without comment.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "stop replica"
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "change replication source to get_source_public_key = 1"
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "start replica"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select count(*) from shop.orders" 2>/dev/null)" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:|Last_IO_Errno"
           Replica_IO_Running: Yes
          Replica_SQL_Running: Yes
                Last_IO_Errno: 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select (select count(*) from shop.orders) as orders, (select count(*) from shop.audit) as audit"
+--------+-------+
| orders | audit |
+--------+-------+
|      2 |     2 |
+--------+-------+
```

Both tables are there with all their rows, and nothing on this server created either of them.

That is the difference. A Postgres subscription copies the current contents of each published table and then starts applying changes. MySQL does not copy anything: it asks for every transaction the source has ever recorded and applies them in order, so the replica built the database, built the tables and inserted the rows by replaying the log. Which is wonderful when the log goes back to the beginning, and is the whole of the problem when it does not, because a source whose binary logs have expired has no way to bring a new replica up to date at all. That is what the base backup is for in a real MySQL deployment, and it is why every MySQL replica is built from a dump or a clone and not from an empty server.

The other side of applying the log rather than copying rows is that data definition travels too.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "alter table shop.orders add column note varchar(40)"
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select count(*) from shop.orders where note is null" 2>/dev/null)" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "show columns from shop.orders"
+--------+---------------+------+-----+---------+-------+
| Field  | Type          | Null | Key | Default | Extra |
+--------+---------------+------+-----+---------+-------+
| id     | bigint        | NO   | PRI | NULL    |       |
| amount | decimal(10,2) | YES  |     | NULL    |       |
| pad    | varchar(60)   | YES  |     | NULL    |       |
| note   | varchar(40)   | YES  |     | NULL    |       |
+--------+---------------+------+-----+---------+-------+
```

The column arrived. In Postgres that statement would have reached the subscriber as nothing at all, and the next insert would have failed on a column the subscriber had never heard of. In MySQL the statement itself is in the log, so the replica runs it, which makes a schema change a thing you do once on the source rather than twice in the right order. It also makes a schema change a thing that can break a replica in a way no monitoring query will warn you about beforehand, since whatever the statement does on the source it will try to do here.

## How a row is found

The row images in the log are worth reading directly, because they are the same question the replica identity answered on the Postgres side.

```console runnable
$ mysqlbinlog --verbose --base64-output=decode-rows $M/d1-bin.000001 | grep "^###" | head -10
### INSERT INTO `shop`.`orders`
### SET
###   @1=1
###   @2=1.00
###   @3='first'
### INSERT INTO `shop`.`orders`
### SET
###   @1=2
###   @2=2.00
###   @3='second'
```

An insert carries the new row and nothing else: the column numbers in order with their values, which is all anybody needs to put a row in a table.

A delete is the interesting one. The audit table has no primary key and no unique index, so there is nothing to name the row by.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "delete from shop.audit where id = 1"
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select count(*) from shop.audit")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysqlbinlog --verbose --base64-output=decode-rows $M/d1-bin.000001 | grep -A 4 "^### DELETE" | grep "^###"
### DELETE FROM `shop`.`audit`
### WHERE
###   @1=1
###   @2='made'
```

The WHERE half lists every column of the row that was deleted. That is what FULL means in the row image setting, and it is how MySQL deletes a row it cannot identify: it sends the whole old row and the replica finds the first row that matches all of it. Set the row image to MINIMAL and an insert still carries everything, while an update and a delete carry only the primary key, which is smaller and faster and does not work on a table that has no primary key.

So the requirement is the same as Postgres and the failure is different. A Postgres publisher refuses the update outright, in an error, at the moment you run it. A MySQL source accepts it, writes the whole old row into the log, and the replica scans the table for a row that matches, which on a table of any size is a sequential scan per changed row. Nobody is told. The replication is simply slow, in a way that is hard to explain until you know to look at the row images, and this is the single most common reason a MySQL replica falls hours behind.

## Writing to a replica

A Postgres subscriber is an ordinary server and so is a MySQL replica, with one difference that catches everybody.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select @@read_only as read_only, @@super_read_only as super_read_only"
+-----------+-----------------+
| read_only | super_read_only |
+-----------+-----------------+
|         0 |               0 |
+-----------+-----------------+
```

Neither flag is set. A replica is writable by default, and nothing about pointing it at a source changes that.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "insert into shop.orders values (50, 50.00, 'written on the replica', null)"
```

That worked. The replica now has a row the source does not, with a key the source is about to use.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "insert into shop.orders values (50, 50.00, 'written on the source', null)"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select service_state from performance_schema.replication_applier_status")" = "OFF" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:|Last_SQL_Errno"
           Replica_IO_Running: Yes
          Replica_SQL_Running: No
               Last_SQL_Errno: 1062
```

```console runnable
$ mysql -S $M/d2.sock -u root -NB -e "select last_error_message from performance_schema.replication_applier_status_by_worker where last_error_number <> 0" | tr ';' '\n' | sed -E 's|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|<the source>|g; s|end_log_pos [0-9]+|end_log_pos <an offset>|g'
Worker 1 failed executing transaction '<the source>:10' at source log d1-bin.000001, end_log_pos <an offset>
 Could not execute Write_rows event on table shop.orders
 Duplicate entry '50' for key 'orders.PRIMARY', Error_code: 1062
 handler error HA_ERR_FOUND_DUPP_KEY
 the event's source log d1-bin.000001, end_log_pos <an offset>
```

The applier has stopped. The receiver is still running, because the connection is fine and the log keeps arriving; what has stopped is the thread that applies it. The error number is 1062, the message names the duplicate entry and the index it violated, and it tells you exactly where in the source's log the transaction it could not apply begins.

This is the same conflict as the Postgres one, with the same cause and two differences. Postgres retries every five seconds for ever and says so in the log each time; MySQL stops the applier and waits for somebody. And Postgres reports the conflict in a statistics view that a monitoring query can poll, while MySQL puts it in a status statement and a performance schema table that nothing polls unless you tell it to.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select id, pad from shop.orders where id = 50"
+----+------------------------+
| id | pad                    |
+----+------------------------+
| 50 | written on the replica |
+----+------------------------+
```

The row that is in the way is the one this server wrote.

The repair is the same shape as the Postgres one, which is to make the conflicting row not be in the way and then let the applier through.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "delete from shop.orders where id = 50"
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "start replica sql_thread"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select pad from shop.orders where id = 50")" = "written on the source" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select id, pad from shop.orders where id = 50"
+----+-----------------------+
| id | pad                   |
+----+-----------------------+
| 50 | written on the source |
+----+-----------------------+
```

The source's row is here and the replica's is gone, which is what you decided when you deleted it. There is no skip in that sequence and there should not be: skipping the transaction would have left the replica permanently holding a different row from the source under the same key, with nothing to say so.

The protection is one setting, and it is not the obvious one.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "set global super_read_only = 1"
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "insert into shop.orders values (51, 51.00, 'written on the replica', null)"
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --super-read-only option so it cannot execute this statement
```

Read only would have been enough to stop an ordinary account and not enough to stop this one, since read_only exempts accounts with the SUPER privilege and administrators tend to have it. The super one exempts nobody.

Nobody except the applier.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "insert into shop.orders values (51, 51.00, 'written on the source', null)"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select count(*) from shop.orders where id = 51")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select id, pad from shop.orders where id = 51"
+----+-----------------------+
| id | pad                   |
+----+-----------------------+
| 51 | written on the source |
+----+-----------------------+
```

The write arrived through replication while the same write by hand was refused, which is the behaviour a Postgres standby has for free and a MySQL replica has only if you ask for it. Set it on every replica that is not deliberately being written to, and set it in the configuration file rather than at runtime so it survives a restart.

## And in SQLite

SQLite has no replication of any kind, so there is nothing to compare the mechanism against. What it does have is the idea, and the idea is small enough to build by hand in a dozen statements, which is the best way to see what the two servers above were actually doing for you.

A table, and a second table to record what happens to it.

```console runnable
$ sqlite3 lite/c.db "create table orders (id integer primary key, amount real, pad text)"
```

```console runnable
$ sqlite3 lite/c.db "create table changes (seq integer primary key, op text, id integer, amount real, pad text)"
```

The change log has a sequence number, a letter for the operation and room for the row. That is a publication in miniature: a decision about which table is published and what gets written down about each change to it.

Three triggers, one for each operation, which is the only part of this that SQLite does for you.

```console runnable
$ sqlite3 lite/c.db "create trigger orders_ai after insert on orders begin insert into changes (op, id, amount, pad) values ('I', new.id, new.amount, new.pad); end"
```

```console runnable
$ sqlite3 lite/c.db "create trigger orders_au after update on orders begin insert into changes (op, id, amount, pad) values ('U', new.id, new.amount, new.pad); end"
```

```console runnable
$ sqlite3 lite/c.db "create trigger orders_ad after delete on orders begin insert into changes (op, id, amount, pad) values ('D', old.id, null, null); end"
```

Notice what each one records. The insert and the update trigger write the new row, because what the other copy needs is the row as it now is. The delete trigger writes the old row's id, because what the other copy needs is which row went away. That split between new and old is the same one in the MySQL row images and the same one a Postgres replica identity exists to make possible.

Now three changes to the table, the same three the lesson has been making all along.

```console runnable
$ sqlite3 lite/c.db "insert into orders values (1, 1.0, 'first'), (2, 2.0, 'second')"
```

```console runnable
$ sqlite3 lite/c.db "update orders set amount = 9.99 where id = 1"
```

```console runnable
$ sqlite3 lite/c.db "delete from orders where id = 2"
```

```console runnable
$ sqlite3 -header -column lite/c.db "select seq, op, id, amount, pad from changes order by seq"
seq  op  id  amount  pad   
---  --  --  ------  ------
1    I   1   1.0     first 
2    I   2   2.0     second
3    U   1   9.99    first 
4    D   2                 
```

Four rows in the log for three statements, because the first insert was two rows. The delete recorded the id and nothing else, and the update recorded the row as it is now rather than what changed about it, which is a decision, not a limitation: a log that records the whole new row is one a replica can apply in any order, and a log that records only the changed column is smaller and has to be applied in exactly the order it was written.

The other copy, which starts empty with the same schema and nothing else.

```console runnable
$ sqlite3 lite/d.db "create table orders (id integer primary key, amount real, pad text)"
```

The change log becomes statements. This is the part a real system does inside itself and nothing here hides.

```console runnable
$ sqlite3 lite/c.db ".mode list" "select case op when 'I' then 'insert into orders values (' || id || ', ' || amount || ', ' || quote(pad) || ');' when 'U' then 'update orders set amount = ' || amount || ', pad = ' || quote(pad) || ' where id = ' || id || ';' when 'D' then 'delete from orders where id = ' || id || ';' end from changes order by seq" > lite/ship.sql
```

```console runnable
$ cat lite/ship.sql
insert into orders values (1, 1.0, 'first');
insert into orders values (2, 2.0, 'second');
update orders set amount = 9.99, pad = 'first' where id = 1;
delete from orders where id = 2;
```

```console runnable
$ sqlite3 lite/d.db < lite/ship.sql
```

```console runnable
$ sqlite3 -header -column lite/d.db "select id, amount, pad from orders order by id"
id  amount  pad  
--  ------  -----
1   9.99    first
```

```console runnable
$ sqlite3 -header -column lite/c.db "select id, amount, pad from orders order by id"
id  amount  pad  
--  ------  -----
1   9.99    first
```

Two files that disagreed and now hold the same row, and no byte of the first file was copied into the second. That is the whole claim of logical replication, demonstrated with triggers and a text file.

The last thing to write down is how far it got.

```console runnable
$ sqlite3 lite/c.db "select max(seq) as shipped_up_to from changes"
4
```

Which is the slot. Everything the two Postgres servers did with a position in the log, this does with one integer, and the consequences are the same: lose track of it and you either ship a change twice or miss one, and the only way to recover is to compare the two copies row by row.

And the requirement the whole lesson turns on, in the plainest form it has.

```console runnable
$ sqlite3 lite/c.db "create table nokey (a integer, b text); insert into nokey values (1, 'x'), (1, 'x')"
```

```console runnable
$ sqlite3 -header -column lite/c.db "select rowid, a, b from nokey"
rowid  a  b
-----  -  -
1      1  x
2      1  x
```

Two rows that are identical in every column, told apart only by the rowid SQLite keeps whether you asked for one or not. Write an update against that table and the trigger can record it, because the rowid is there to record; drop the rowid, which a WITHOUT ROWID table does, and there is nothing to name the row by at all. Which is the same sentence as the Postgres error from the start of this lesson, and the same sentence as the MySQL sequential scan in the middle of it. A change log needs a way to say which row, and a table with no key has not got one.

## What to remember

Logical replication ships rows, not bytes. A publisher decodes its own write-ahead log back into inserts, updates and deletes, and a subscriber applies them like a client would, which is why the two servers can be different major versions and why the subscriber can hold one table instead of a cluster.

It needs wal_level set to logical on the publisher, which is a restart, and it needs slots and senders exactly as a physical standby does, because a subscription is a walsender and a slot like any other.

A publication is a catalog row, a list of tables and four flags. It connects to nothing, it starts no process, and it can stop your application all the same, because a table that publishes updates must have a replica identity whether or not anybody has subscribed.

FOR ALL TABLES and FOR TABLES IN SCHEMA are rules the server evaluates, so they pick up tables created later. A publication that names its tables is a list of rows, and a table added to it is a table nobody is replicating until the subscription is refreshed.

Replica identity is how an update says which row. The default is the primary key, nothing is the default for a table that has not got one, full sends every column of the old row and makes the subscriber scan for it, and an index has to be unique, not null and not partial.

Creating a subscription does five things in one statement, one of which is a network connection to another server. It copies the current contents of every published table through a temporary synchronization slot of its own, and per-table progress is the state letter in pg_subscription_rel, where only r means the apply worker is handling it normally.

The schema does not travel. A table the subscriber has not got stops the whole subscription with a target relation does not exist error, and a column the subscriber has not got stops it with a missing replicated column error. Add columns on the subscriber first and drop them on the publisher first.

Sequences do not travel either. The subscriber's sequence has never moved, so a subscriber promoted to take writes hands out id 1 against rows that already exist. Set the sequences by hand at the switchover.

A conflict is what happens because the subscriber accepts writes. PG18 names them, and insert_exists is an error that retries the same transaction every five seconds for ever while the publisher's slot holds the log. Delete the local row, or skip the transaction by its exact finish position, or set disable_on_error and let the subscription stop instead.

update_missing and delete_missing are not errors. They are reported, counted, and then replication carries on with a gap that will never close, which makes the conflict counters in pg_stat_subscription_stats the one thing worth monitoring here.

MySQL has only this kind of replication and it has no initial copy. A replica asks for every transaction the source has ever recorded, so it builds the databases and tables itself by replaying the log, and data definition travels because the statements themselves are in the log.

A MySQL row image is the replica identity. FULL sends the whole old row for an update or a delete, so a keyless table replicates correctly and slowly, one sequential scan per changed row, with nothing anywhere to say that is what is happening.

A MySQL replica is writable until you set super_read_only, which refuses writes from administrators too and exempts the applier. Set it on every replica that is not deliberately being written to.

In SQLite the whole idea fits in three triggers and a table of changes, and building it by hand shows what the servers were doing for you. A change log needs a key to name the row by and a number to say how far it got, which are the replica identity and the slot with everything else removed.

```quiz
id: lr-q1
question: An application starts failing with an error saying a table cannot be updated because it does not have a replica identity and publishes updates. Nobody has created a subscription anywhere. What is going on?
options:
  - text: The table is in a publication whose update flag is on, and that alone is enough
    correct: true
    explain: The condition the server checks is that the table publishes updates, not that anything is subscribed. A publication is a catalog row, and a FOR ALL TABLES publication created for a migration that never happened will do this to every table with no primary key.
  - text: A subscription must exist somewhere for that error to be possible
    why: Nothing in the check looks for a subscriber. The publication's flags and the table's identity are both local facts on the publisher.
  - text: The table must be in a FOR ALL TABLES publication specifically
    why: Any publication that publishes updates does it. FOR ALL TABLES only makes it more likely, because it covers tables nobody thought about.
  - text: Setting wal_level to logical caused it
    why: The log level decides whether decoding is possible at all. The refusal comes from the publication's flags, and lowering the level would break the subscription rather than the update.
```

```quiz
id: lr-q2
question: What is the real difference between a publication created FOR ALL TABLES and one that names every table that currently exists?
options:
  - text: FOR ALL TABLES is a rule the server evaluates, so it covers tables created afterwards, while a named publication is a list of catalog rows that does not change
    correct: true
    explain: pg_publication_tables lists both the same way, which hides the difference until somebody creates a table. The rule picks it up and the list does not.
  - text: A named publication picks up new tables too, once the subscription is refreshed
    why: A refresh compares the publication's list with the subscription's. If the table was never added to the publication, there is nothing to find.
  - text: FOR ALL TABLES writes one pg_publication_rel row per table when it is created
    why: It writes none. The all-tables flag on the publication row is the whole of it, which is why pg_publication_rel is empty for such a publication.
  - text: They behave identically and FOR ALL TABLES is only shorter to type
    why: They behave identically until the table list changes, which is exactly when the difference matters.
```

```quiz
id: lr-q3
question: A subscription is created against a publication holding one table of two thousand rows. What does the subscriber have a few seconds later, and how did it get there?
options:
  - text: All two thousand rows, copied by a table synchronization worker through a temporary slot of its own on the publisher
    correct: true
    explain: The initial synchronization is the thing streaming replication cannot do. The temporary slot is named for the subscription and the relation, and the handover from copy to stream is why the worker records the position where the copy ended.
  - text: No rows, because a subscription only carries changes made after it was created
    why: That is what copy_data set to false does, and it is not the default. The default copies the table as it is now.
  - text: All two thousand rows, because the subscriber ran a pg_dump of the publisher behind the scenes
    why: Nothing runs an external program. The copy goes through an ordinary replication connection and the publisher's own COPY.
  - text: All two thousand rows, because the subscriber was built as a base backup of the publisher first
    why: Neither server in a logical setup is a copy of the other. They have different system identifiers and the tables on the subscriber were created by hand.
```

```quiz
id: lr-q4
question: A column is added to a published table on the publisher and nothing is done on the subscriber. What happens?
options:
  - text: The next change to that table stops the whole subscription with an error saying the target relation is missing a replicated column
    correct: true
    explain: The publisher sends every column the table now has, and the apply worker will not apply a row it cannot place. It retries every five seconds until the column exists, and then applies the row that was stuck.
  - text: The subscriber adds the column itself, because the ALTER TABLE is in the log
    why: Data definition is not replicated by Postgres logical replication. The statement is in the log as a catalog change, and the decoder does not emit it.
  - text: That table stops replicating and the rest of the subscription carries on
    why: There is no such thing as a partially working subscription. The apply worker is one stream of transactions in commit order, so a transaction it cannot apply stops all of them.
  - text: The row arrives with the new column left at its default
    why: That is what happens the other way round, when the subscriber has a column the publisher does not. A column only the publisher has stops everything.
```

```quiz
id: lr-q5
question: A table is added to a publication that already has a subscriber. Replication of the new table never starts and no error appears anywhere. Why?
options:
  - text: The subscription has its own list of synchronized tables, and only ALTER SUBSCRIPTION with REFRESH PUBLICATION adds to it
    correct: true
    explain: The apply worker reads changes for a table that is not in pg_subscription_rel and drops them. A refresh adds the table, starts a synchronization worker and copies it as it is now, which also means the changes missed in the meantime are never replayed.
  - text: The publication's table list is cached until the subscriber reconnects
    why: Disabling and enabling the subscription does not help. The missing piece is a row in pg_subscription_rel on the subscriber, and only a refresh writes one.
  - text: A table can only be added to a publication before anybody subscribes to it
    why: Adding tables later is normal and supported. The step people forget is the refresh on the other side.
  - text: The new table needs its own publication
    why: One publication can hold any number of tables. The subscription still has to be told that the list has changed.
```

```quiz
id: lr-q6
question: A subscriber has been replicating a table with a bigserial primary key for a month, and is about to be promoted to take writes. What needs doing that nothing will warn you about?
options:
  - text: The sequences have to be set by hand, because the subscriber's own sequence has never moved
    correct: true
    explain: Sequence values arrive as data in the id column, not as sequence changes, so the subscriber's sequence is wherever initdb and the CREATE TABLE left it. The first local insert asks for id 1 and collides with every row already there.
  - text: Nothing, since the sequence is part of the table and arrived with it
    why: A sequence is a separate relation with its own state, and that state is not decoded or sent.
  - text: The subscription has to be dropped before the subscriber can accept writes
    why: A subscriber accepts writes from the moment it exists. Dropping the subscription is tidy at a switchover and it does not touch the sequences.
  - text: The replica identity has to be changed to full before the switchover
    why: Replica identity is about what this server can publish, not about what it can accept. It has no bearing on the sequence problem.
```

```quiz
id: lr-q7
question: A row is written on the subscriber, then the publisher writes a row with the same primary key. What does the subscription do, left alone?
options:
  - text: Logs the conflict as insert_exists and retries the same transaction every five seconds for ever, while the publisher's slot keeps holding the log
    correct: true
    explain: The retry interval is wal_retrieve_retry_interval and five seconds is the default. Nothing times out and nothing is skipped, so a conflicted subscription is also a disk filling up on the publisher.
  - text: Skips the transaction after a few attempts and carries on
    why: Nothing in Postgres gives up on a transaction by itself. Skipping is a setting you apply by hand, with the exact finish position of the transaction.
  - text: Disables the subscription and stops
    why: That is what disable_on_error does, and it is off by default.
  - text: Applies the publisher's row over the local one, last write wins
    why: There is no automatic resolution. The local row stays, the publisher's row is refused by the unique index, and the two servers hold different rows under the same key.
```

```quiz
id: lr-q8
question: A row is deleted on the subscriber only, and then updated on the publisher. What does the subscriber report and what state are the two servers left in?
options:
  - text: The conflict is logged as update_missing and counted, replication carries on, and the row is missing on the subscriber for ever
    correct: true
    explain: An update that finds no row is a no-op in SQL and the apply worker treats it as one. Nothing is retried, nothing errors, and the counters in pg_stat_subscription_stats are the only record that the two copies have diverged.
  - text: The apply worker errors and retries until the row is put back
    why: Only the conflicts that violate a constraint are errors. A missing row for an update or a delete is not one.
  - text: The publisher's row is inserted on the subscriber, since the update carried the whole new row
    why: An update is applied as an update. Turning it into an insert is a resolution policy Postgres does not have.
  - text: Nothing is reported at all
    why: Before Postgres 18 that was true of the log. Now there is a log line as well as the counter, and the counter has been there for several releases.
```

```quiz
id: lr-q9
question: What does a fresh MySQL replica do when it is pointed at a source with source_auto_position set to 1, and what is the practical consequence?
options:
  - text: It asks for every transaction the source has ever recorded and replays them, building the databases and tables itself, so a source whose binary logs have expired cannot bring up a new replica at all
    correct: true
    explain: MySQL has no initial copy. Replaying the log from the beginning is why data definition arrives too, and it is why every real MySQL replica is built from a dump or a clone and then told where to start.
  - text: It copies the source's current contents table by table and then starts applying changes
    why: That is a Postgres subscription. MySQL ships only the log, which is also why the schema arrives with it.
  - text: It applies only transactions committed after the replica was configured
    why: Auto-position asks for everything not in the replica's own transaction set, which on an empty replica is everything the source has.
  - text: It refuses to start until the schema has been created by hand on the replica
    why: Creating the schema by hand is the Postgres requirement. In MySQL the CREATE statements are in the log and the replica runs them.
```

```task
id: lr-publish
title: A publication and a subscription
folder: /home/learner/lab/lr-publish
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lr-publish
  rm -f /home/learner/lab/lr-publish/pub.txt /home/learner/lab/lr-publish/copied.txt /home/learner/lab/lr-publish/arrived.txt /home/learner/lab/lr-publish/refused.txt
goal: |
  Build two unrelated servers on ports 5921 and 5922, publish one table from the first, subscribe to it from the second, and record what that got you. Write four files:

  1. `pub.txt` -- one line with the publication's name, its all-tables flag, its insert flag and its update flag, in that order
  2. `copied.txt` -- one line with the number of rows the subscriber holds after the initial copy and the per-table state letter from pg_subscription_rel
  3. `arrived.txt` -- the number of rows on the subscriber after one more row is written on the publisher
  4. `refused.txt` -- what the publisher says when a table with no replica identity is updated while a FOR ALL TABLES publication exists
hints:
  - The publisher needs wal_level set to logical, and that is a restart rather than a reload, so put it in postgresql.conf before the first start.
  - Logical replication does not create tables. The subscriber's copy of the table has to exist before the subscription does, with the same definition.
  - The initial copy is not instant and the state letter goes through several values before r. Poll for the row count and the letter rather than sleeping.
  - A boolean concatenated into text gives you the words true and false, and the state letter is a one-character type that will not concatenate with text at all until it is cast.
solution: |
  cd /home/learner/lab/lr-publish
  rm -f pub.txt copied.txt arrived.txt refused.txt p.log s.log
  for d in s p; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p s
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  initdb -D s -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "unix_socket_directories = '/home/learner/lab/lr-publish'" >> p/postgresql.conf
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/lr-publish'" >> s/postgresql.conf
  pg_ctl -D p -l p.log -o "-p 5921" start
  pg_ctl -D s -l s.log -o "-p 5922" start
  export PGHOST=/home/learner/lab/lr-publish PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5921 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  timeout 90 sh -c 'until psql -w -p 5922 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5921 -c "create table t (id bigint primary key, pad text)" -c "insert into t select g, 'x' from generate_series(1, 500) g" -c "create table k (id bigint not null, note text)" -c "insert into k values (1, 'a')" > /dev/null
  psql -w -q -p 5922 -c "create table t (id bigint primary key, pad text)" > /dev/null
  psql -w -q -p 5921 -c "create publication pub_t for table t" > /dev/null
  psql -w -p 5921 -tA -c "select pubname || ' ' || puballtables::text || ' ' || pubinsert::text || ' ' || pubupdate::text from pg_publication where pubname = 'pub_t'" > pub.txt
  psql -w -q -p 5922 -c "create subscription sub_t connection 'host=/home/learner/lab/lr-publish port=5921 dbname=postgres user=learner' publication pub_t" > /dev/null 2>&1
  timeout 120 sh -c 'until [ "$(psql -w -p 5922 -tAq -c "select count(*) from t")" = "500" ]; do sleep 1; done'
  timeout 120 sh -c 'until [ "$(psql -w -p 5922 -tAq -c "select srsubstate from pg_subscription_rel")" = "r" ]; do sleep 1; done'
  psql -w -p 5922 -tA -c "select (select count(*) from t) || ' ' || (select srsubstate::text from pg_subscription_rel)" > copied.txt
  psql -w -q -p 5921 -c "insert into t values (501, 'later')" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -p 5922 -tAq -c "select count(*) from t")" = "501" ]; do sleep 1; done'
  psql -w -p 5922 -tA -c "select count(*) from t" > arrived.txt
  psql -w -q -p 5921 -c "create publication pub_all for all tables" > /dev/null
  psql -w -p 5921 -c "update k set note = 'b' where id = 1" > refused.txt 2>&1
  psql -w -q -p 5922 -c "drop subscription sub_t" > /dev/null
  pg_ctl -D s -m fast stop
  pg_ctl -D p -m fast stop
checks:
  - name: "the publication, and its flags"
    run: cd /home/learner/lab/lr-publish && test -s pub.txt && cat pub.txt
    expect: |
      pub_t false true true
  - name: "the copy, and the state letter"
    run: cd /home/learner/lab/lr-publish && test -s copied.txt && cat copied.txt
    expect: |
      500 r
  - name: "and the next row"
    run: cd /home/learner/lab/lr-publish && test -s arrived.txt && cat arrived.txt
    expect: |
      501
  - name: "a table with nothing to identify a row by"
    run: cd /home/learner/lab/lr-publish && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot update table "k" because it does not have a replica identity and publishes updates
      HINT:  To enable updating the table, set REPLICA IDENTITY using ALTER TABLE.
```

```task
id: lr-identity
title: Four ways to identify a row
folder: /home/learner/lab/lr-identity
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lr-identity
  rm -f /home/learner/lab/lr-identity/letters.txt /home/learner/lab/lr-identity/refused.txt /home/learner/lab/lr-identity/nonunique.txt /home/learner/lab/lr-identity/works.txt
goal: |
  One server on port 5925 with a FOR ALL TABLES publication, a table with a primary key and a table without one. Set the replica identity of the keyless table four ways and record what the server says. Write four files:

  1. `letters.txt` -- four lines of one letter each, being relreplident for the table with the primary key, and then for the keyless table after it is set to full, to a unique index, and to nothing
  2. `refused.txt` -- what an update to the keyless table says before any identity is set
  3. `nonunique.txt` -- what the server says when a plain non-unique index is named as the replica identity
  4. `works.txt` -- the result line of the same update once the identity is full
hints:
  - The publication is what makes the refusal happen. No subscriber is needed anywhere, and the publication's update flag is on by default.
  - relreplident lives in pg_class and is one character. The four values are d, f, i and n.
  - An index named as a replica identity has to be unique and its columns have to be declared not null, so declare the column not null when you create the table.
  - psql writes an error to stderr and a result line to stdout, so redirect both when you want the error and neither when you want the count.
solution: |
  cd /home/learner/lab/lr-identity
  rm -f letters.txt refused.txt nonunique.txt works.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "unix_socket_directories = '/home/learner/lab/lr-identity'" >> p/postgresql.conf
  pg_ctl -D p -l p.log -o "-p 5925" start
  export PGHOST=/home/learner/lab/lr-identity PGPORT=5925 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table h (id bigint primary key, note text)" -c "create table k (id bigint not null, note text)" -c "insert into k values (1, 'a')" -c "create publication pub_all for all tables" > /dev/null
  psql -w -c "update k set note = 'b' where id = 1" > refused.txt 2>&1
  psql -w -tAq -c "select relreplident from pg_class where relname = 'h'" > letters.txt
  psql -w -q -c "alter table k replica identity full" > /dev/null
  psql -w -tAq -c "select relreplident from pg_class where relname = 'k'" >> letters.txt
  psql -w -q -c "create index k_id_n on k (id)" > /dev/null
  psql -w -c "alter table k replica identity using index k_id_n" > nonunique.txt 2>&1
  psql -w -q -c "create unique index k_id_u on k (id)" -c "alter table k replica identity using index k_id_u" > /dev/null
  psql -w -tAq -c "select relreplident from pg_class where relname = 'k'" >> letters.txt
  psql -w -q -c "alter table k replica identity nothing" > /dev/null
  psql -w -tAq -c "select relreplident from pg_class where relname = 'k'" >> letters.txt
  psql -w -q -c "alter table k replica identity full" > /dev/null
  psql -w -c "update k set note = 'b' where id = 1" > works.txt 2>&1
  pg_ctl -D p -m fast stop
checks:
  - name: "the four letters, in order"
    run: cd /home/learner/lab/lr-identity && test -s letters.txt && cat letters.txt
    expect: |
      d
      f
      i
      n
  - name: "no identity, no update"
    run: cd /home/learner/lab/lr-identity && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot update table "k" because it does not have a replica identity and publishes updates
      HINT:  To enable updating the table, set REPLICA IDENTITY using ALTER TABLE.
  - name: "a plain index will not do"
    run: cd /home/learner/lab/lr-identity && test -s nonunique.txt && cat nonunique.txt
    expect: |
      ERROR:  cannot use non-unique index "k_id_n" as replica identity
  - name: "and with the whole row as the identity"
    run: cd /home/learner/lab/lr-identity && test -s works.txt && cat works.txt
    expect: |
      UPDATE 1
```

```task
id: lr-conflict
title: A conflict, and the two kinds that are not errors
folder: /home/learner/lab/lr-conflict
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lr-conflict
  rm -f /home/learner/lab/lr-conflict/conflict.txt /home/learner/lab/lr-conflict/detail.txt /home/learner/lab/lr-conflict/repaired.txt /home/learner/lab/lr-conflict/missing.txt
goal: |
  Build a publisher on 5926 and a subscriber on 5927 with one three-row table replicating between them. Write the same key on both sides to produce a conflict, repair it, and then produce the quiet kind. Write four files:

  1. `conflict.txt` -- just the conflict kind, as the subscriber's log names it, for the duplicate key
  2. `detail.txt` -- just the part of the detail line that names the index the row was refused by
  3. `repaired.txt` -- one line with the row count on the publisher and the row count on the subscriber, once the publisher's row has landed
  4. `missing.txt` -- just the conflict kind the subscriber logs when it is asked to update a row it has not got
hints:
  - The conflict kind appears in the log as the word conflict followed by an equals sign and the name. Cut it out of the line with grep and its only-matching option.
  - A conflicted apply worker retries every five seconds for ever, so wait for the log line rather than for the subscription to stop.
  - The repair for a duplicate key is to make the conflict untrue. Delete the local row and the publisher's row lands by itself, with no restart and no skip.
  - An update that finds no row is logged and counted and is not an error, so nothing will stop and the wait has to be for the log line again.
solution: |
  cd /home/learner/lab/lr-conflict
  rm -f conflict.txt detail.txt repaired.txt missing.txt p.log s.log
  for d in s p; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p s
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  initdb -D s -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "unix_socket_directories = '/home/learner/lab/lr-conflict'" >> p/postgresql.conf
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/lr-conflict'" >> s/postgresql.conf
  pg_ctl -D p -l p.log -o "-p 5926" start
  pg_ctl -D s -l s.log -o "-p 5927" start
  export PGHOST=/home/learner/lab/lr-conflict PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5926 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  timeout 90 sh -c 'until psql -w -p 5927 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5926 -c "create table t (id bigint primary key, pad text)" -c "insert into t select g, 'x' from generate_series(1, 3) g" -c "create publication pub_t for table t" > /dev/null
  psql -w -q -p 5927 -c "create table t (id bigint primary key, pad text)" > /dev/null
  psql -w -q -p 5927 -c "create subscription sub_t connection 'host=/home/learner/lab/lr-conflict port=5926 dbname=postgres user=learner' publication pub_t" > /dev/null 2>&1
  timeout 120 sh -c 'until [ "$(psql -w -p 5927 -tAq -c "select count(*) from t")" = "3" ]; do sleep 1; done'
  psql -w -q -p 5927 -c "insert into t values (9, 'written here')" > /dev/null
  psql -w -q -p 5926 -c "insert into t values (9, 'from the publisher')" > /dev/null
  timeout 120 sh -c 'until grep -q "conflict=insert_exists" s.log; do sleep 1; done'
  grep -o "conflict=insert_exists" s.log | head -1 > conflict.txt
  grep -o 'Key already exists in unique index "t_pkey"' s.log | head -1 > detail.txt
  psql -w -q -p 5927 -c "delete from t where id = 9" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -p 5927 -tAq -c "select pad from t where id = 9")" = "from the publisher" ]; do sleep 1; done'
  printf '%s %s\n' "$(psql -w -p 5926 -tAq -c "select count(*) from t")" "$(psql -w -p 5927 -tAq -c "select count(*) from t")" > repaired.txt
  psql -w -q -p 5927 -c "delete from t where id = 1" > /dev/null
  psql -w -q -p 5926 -c "update t set pad = 'changed' where id = 1" > /dev/null
  timeout 120 sh -c 'until grep -q "conflict=update_missing" s.log; do sleep 1; done'
  grep -o "conflict=update_missing" s.log | head -1 > missing.txt
  psql -w -q -p 5927 -c "drop subscription sub_t" > /dev/null
  pg_ctl -D s -m fast stop
  pg_ctl -D p -m fast stop
checks:
  - name: "the conflict the subscriber named"
    run: cd /home/learner/lab/lr-conflict && test -s conflict.txt && cat conflict.txt
    expect: |
      conflict=insert_exists
  - name: "the index that refused the row"
    run: cd /home/learner/lab/lr-conflict && test -s detail.txt && cat detail.txt
    expect: |
      Key already exists in unique index "t_pkey"
  - name: "repaired by deleting the local row"
    run: cd /home/learner/lab/lr-conflict && test -s repaired.txt && cat repaired.txt
    expect: |
      4 4
  - name: "the kind that is not an error"
    run: cd /home/learner/lab/lr-conflict && test -s missing.txt && cat missing.txt
    expect: |
      conflict=update_missing
```
