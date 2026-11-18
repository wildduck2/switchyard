---
id: what-cdc-is
title: What change data capture is
summary: "A service that keeps its state in a database and must also tell the rest of the company what changed has three choices: poll the tables, write to the database and to Kafka from the same code, or read the database's own change log. The first two lose or invent events in ways no retry fixes. This lesson shows why, then reads PostgreSQL's change log directly: the write-ahead log, logical decoding, a replication slot with the test_decoding plugin, REPLICA IDENTITY, and the publications that pgoutput, Debezium's plugin, reads through."
minutes: 35
objectives:
  - Say what polling misses and why a dual write can leave the database and Kafka disagreeing
  - Describe the write-ahead log, logical decoding, output plugins and replication slots
  - Check that PostgreSQL is ready for logical decoding and that a role may replicate
  - Create a logical slot with test_decoding, peek at and consume its changes, and see a rolled-back transaction leave nothing
  - Change a table's REPLICA IDENTITY and see what an update and a delete then carry
  - Create a publication for some tables, and say why FOR ALL TABLES needs a superuser
sources:
  - title: "PostgreSQL 18: logical decoding concepts"
    url: https://www.postgresql.org/docs/18/logicaldecoding-explanation.html
  - title: "PostgreSQL 18: logical decoding examples"
    url: https://www.postgresql.org/docs/18/logicaldecoding-example.html
  - title: "PostgreSQL 18: pg_replication_slots"
    url: https://www.postgresql.org/docs/18/view-pg-replication-slots.html
  - title: "PostgreSQL 18: replication settings"
    url: https://www.postgresql.org/docs/18/runtime-config-replication.html
  - title: "PostgreSQL 18: CREATE PUBLICATION"
    url: https://www.postgresql.org/docs/18/sql-createpublication.html
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
resources:
  - title: "PostgreSQL 18: logical replication"
    url: https://www.postgresql.org/docs/18/logical-replication.html
    kind: docs
    note: The same machinery PostgreSQL uses to copy tables to another PostgreSQL, through publications and subscriptions.
  - title: "PostgreSQL 18: ALTER TABLE, REPLICA IDENTITY"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
    note: The four replica identity settings and what each writes to the log.
---

## The problem

An order service keeps its orders in PostgreSQL. The warehouse, the billing system and the search index all want to know when an order is placed, changed or cancelled, and Kafka is how the company moves such facts. Somehow every committed change in the `orders` table must become a record in a topic: each one, once, in order, and never one that did not happen.

There are three ways to try.

**Poll the table.** Every few seconds, `SELECT * FROM orders WHERE updated_at > :last_seen`, and produce each row. It looks simple and it loses data:

- **Deletes are invisible.** A deleted row is not there to be selected. You need soft deletes, a `deleted` flag that every query in the service must now respect.
- **Intermediate states are lost.** A row updated three times between two polls is seen once, in its last state. If the warehouse needed the "paid" state that lasted two seconds, it never sees it.
- **Clocks and open transactions lie.** A transaction that set `updated_at` at 10:00:00 and committed at 10:00:05 is invisible to a poll at 10:00:03 and older than `:last_seen` at the next one. It is skipped for ever.
- **It loads the database**, a query per table per interval, whether anything changed or not, and it needs an indexed timestamp column the application must keep correct.

**Dual writes.** The service writes the row and then produces the event, in the same request handler:

```
BEGIN; INSERT INTO orders ...; COMMIT;     -- 1
producer.send("orders", event);            -- 2
```

Between 1 and 2 the process can crash, the network can drop, or the broker can refuse the write. Then the database has an order that Kafka never hears of. Swap the two lines and it is worse: Kafka announces an order whose transaction then rolls back. No retry closes the gap, because there is no transaction that spans PostgreSQL and Kafka: [[transactions-and-exactly-once]] showed that a Kafka transaction covers Kafka writes only. Two concurrent requests can even commit in one order and produce in the other, so the topic and the table disagree about which update came last.

**Read the database's change log.** Every database already writes down each change before it applies it, so that it can recover from a crash. If something reads that log and turns each committed change into a record, the events are exactly the committed changes: deletes included, every intermediate state included, in commit order, and nothing from a transaction that rolled back. The application does nothing extra. That is **change data capture (CDC)**, and it is what the rest of this module builds.

| Approach | Deletes | Every state | Rolled-back work | Order | Load on the database |
| --- | --- | --- | --- | --- | --- |
| polling | lost unless soft-deleted | last state per poll only | never seen | by timestamp, with gaps | a query per poll |
| dual writes | if the code sends them | yes | can be announced | can differ from the commit order | none extra |
| log-based CDC | yes | yes | never seen | commit order | reading the log |

## The write-ahead log and logical decoding

PostgreSQL's change log is the **write-ahead log (WAL)**: files under the data directory's `pg_wal/` folder where every change is written, and flushed, before the data files are touched. A position in it is a **log sequence number (LSN)**, written as two hexadecimal numbers such as `0/1A2B3C8`. The WAL is physical: it says which bytes changed on which page, which is what crash recovery and physical standbys need, and not something another program can read as "row 7 of `orders` changed its status to paid".

**Logical decoding** turns it into that: it extracts the committed changes to a database's tables in a format another program can read without knowing PostgreSQL's internals ([concepts](https://www.postgresql.org/docs/18/logicaldecoding-explanation.html)). Three pieces:

- **`wal_level = logical`** makes PostgreSQL write the extra information decoding needs (the default, `replica`, is not enough). It is a server setting that needs a restart.
- An **output plugin** turns decoded changes into some format. PostgreSQL ships two: `test_decoding`, an example plugin that prints each change as a line of text, good for learning and debugging, and `pgoutput`, the binary protocol of PostgreSQL's own logical replication, which Debezium uses. "Output plugins transform the data from the write-ahead log's internal representation into the format the consumer of a replication slot desires."
- A **replication slot** is a named, durable position in the change stream for one consumer: "a slot represents a stream of changes that can be replayed to a client in the order they were made on the origin server", and "each slot streams a sequence of changes from a single database". It survives restarts: "Slots persist independently of the connection using them and are crash-safe."

The slot is also the danger. "Replication slots persist across crashes and know nothing about the state of their consumer(s). They will prevent removal of required resources even when there is no connection using them." A slot whose consumer has gone away keeps every WAL file from its position on, and the disk fills. This module's third lesson watches that happen.

## This lab's PostgreSQL

The `kafka-cdc` add-on runs PostgreSQL 18 on `localhost:5432`, with a database `shop` that belongs to you, the `learner` role. Every lesson starts with `shop` empty and no slots. `psql -d shop` connects through the local socket without a password; over TCP (`-h localhost`) the password is `learner`.

```console runnable
$ psql -d shop -Atc "select name, setting from pg_settings where name in ('wal_level', 'max_replication_slots', 'max_wal_senders', 'max_slot_wal_keep_size', 'idle_replication_slot_timeout') order by name"
idle_replication_slot_timeout|0
max_replication_slots|4
max_slot_wal_keep_size|-1
max_wal_senders|4
wal_level|logical

$ psql -d shop -c '\du learner'
      List of roles
 Role name | Attributes  
-----------+-------------
 learner   | Replication
```

- **`-d shop`** picks the database; **`-c`** runs one command and exits; **`-A`** (unaligned) and **`-t`** (tuples only) print bare rows with `|` between columns, handy for scripts and checks.
- **`wal_level`** is `logical`, as decoding needs.
- **`max_replication_slots`** and **`max_wal_senders`**, 4 each here (10 by default): how many slots may exist, and how many processes may stream WAL at once. Each Debezium connector holds one of each.
- **`max_slot_wal_keep_size`**, `-1`: the most WAL a slot may hold back, unlimited by default. "If max_slot_wal_keep_size is -1 (the default), replication slots may retain an unlimited amount of WAL files" ([settings](https://www.postgresql.org/docs/18/runtime-config-replication.html)). Production sets a limit, and a slot that passes it is invalidated instead of filling the disk.
- **`idle_replication_slot_timeout`**, `0`: new in PostgreSQL 18, invalidates a slot that has been inactive for longer than this. `0` turns it off.
- **`\du learner`** lists the role's attributes. **Replication** is the `REPLICATION` attribute, which lets a role open replication connections and create slots. `LOGIN` is not shown because it is the normal case; a role without it would say "Cannot login". Debezium's docs ask for exactly this, a dedicated role with `REPLICATION` and `LOGIN`, rather than a superuser.

## A slot, by hand

A table to watch, and a slot that uses `test_decoding`:

```console runnable
$ psql -d shop -c 'create table customers (id int primary key, name text, email text)'
CREATE TABLE

$ psql -d shop -c "select * from pg_create_logical_replication_slot('peek', 'test_decoding')"
 slot_name |    lsn     
-----------+------------
 peek      | 0/257246D8
(1 row)
```

`pg_create_logical_replication_slot(name, plugin)` creates the slot and returns the LSN it starts from: changes committed after that point will be decoded, nothing before. Your LSN will differ; it depends on how much WAL the server has written. Now some work, including a transaction that rolls back:

```console runnable
$ psql -d shop -c "insert into customers values (1, 'Ada', 'ada@example.com'), (2, 'Grace', 'grace@example.com')"
INSERT 0 2

$ psql -d shop -c "update customers set email = 'ada@example.org' where id = 1"
UPDATE 1

$ psql -d shop -c 'delete from customers where id = 2'
DELETE 1

$ psql -d shop -c "begin; insert into customers values (3, 'Linus', 'linus@example.com'); rollback"
BEGIN
INSERT 0 1
ROLLBACK
```

`INSERT 0 2` is psql's command tag: the 0 is a leftover (an OID, always 0 now), the 2 is rows inserted. The last command sends three statements in one `-c`; psql prints the tag of the last one.

Read what the slot has, without consuming it:

```console runnable
$ psql -d shop -Atc "select xid, data from pg_logical_slot_peek_changes('peek', null, null)"
1050|BEGIN 1050
1050|table public.customers: INSERT: id[integer]:1 name[text]:'Ada' email[text]:'ada@example.com'
1050|table public.customers: INSERT: id[integer]:2 name[text]:'Grace' email[text]:'grace@example.com'
1050|COMMIT 1050
1051|BEGIN 1051
1051|table public.customers: UPDATE: id[integer]:1 name[text]:'Ada' email[text]:'ada@example.org'
1051|COMMIT 1051
1052|BEGIN 1052
1052|table public.customers: DELETE: id[integer]:2
1052|COMMIT 1052
```

`pg_logical_slot_peek_changes(slot, upto_lsn, upto_nchanges)` decodes from the slot's position; the two `null`s mean "no limit". Each row has an `lsn` (not selected here), the transaction id `xid`, and the plugin's text in `data`:

- **`BEGIN 1050` ... `COMMIT 1050`**: one transaction. Changes come grouped by transaction and in commit order, and only once the transaction has committed. The ids are whatever the server hands out next, so yours will differ.
- **`table public.customers: INSERT:`** then each column as `name[type]:value`. The two inserts were one statement, one transaction.
- **`UPDATE:`** carries the new row only. The old values are not in the log, because the table's replica identity is the default (below).
- **`DELETE:`** carries only `id`, the primary key: enough to say which row went, nothing about what it held.
- **The rolled-back insert of Linus is not there at all.** It took transaction id 1053, which is why the ids jump from 1052 to 1054 below, and its WAL records exist, but decoding only ever emits committed transactions. That is the property dual writes cannot give.

The `CREATE TABLE` before the slot is not there either, and its change to the table would not be after it: "Logical decoding does not support DDL changes", as Debezium's docs put it. Only row changes are decoded. A DDL statement made after the slot still shows up as an empty `BEGIN`/`COMMIT` pair, as the next section shows.

`peek` leaves the slot where it was; `get` moves it:

```console runnable
$ psql -d shop -Atc "select count(*) from pg_logical_slot_get_changes('peek', null, null)"
10

$ psql -d shop -Atc "select count(*) from pg_logical_slot_get_changes('peek', null, null)"
0
```

The first call returns the ten rows above (three `BEGIN`s, three `COMMIT`s, two inserts, an update and a delete) and confirms them; the second has nothing left. "A logical slot will emit each change just once in normal operation." The slot's confirmed position moved past those changes:

```console runnable
$ psql -d shop -c 'select slot_name, plugin, slot_type, active, restart_lsn, confirmed_flush_lsn, wal_status from pg_replication_slots'
 slot_name |    plugin     | slot_type | active | restart_lsn | confirmed_flush_lsn | wal_status 
-----------+---------------+-----------+--------+-------------+---------------------+------------
 peek      | test_decoding | logical   | f      | 0/257246A0  | 0/25724990          | reserved
(1 row)
```

The LSNs will differ on your machine. Here `confirmed_flush_lsn` (`0/25724990`) is past the LSN the slot was created at (`0/257246D8`), while `restart_lsn` (`0/257246A0`) is still just before it. `restart_lsn` moves forward in steps as PostgreSQL finds safe points to restart decoding from, not with every confirmation. The columns of [`pg_replication_slots`](https://www.postgresql.org/docs/18/view-pg-replication-slots.html) you will read most:

- **`plugin`**, **`slot_type`**: the output plugin, and `logical` (a physical slot, for a standby, has no plugin).
- **`active`**: whether a process is streaming from the slot right now. `f` here: the SQL functions read it and let go. A running Debezium connector shows `t`, and `active_pid` names its process.
- **`restart_lsn`**: the oldest WAL the slot's consumer may still need. WAL from here on is kept at checkpoints.
- **`confirmed_flush_lsn`**: how far the consumer has confirmed. Changes before it will not be sent again.
- **`wal_status`**: `reserved` while the WAL the slot needs is within `max_wal_size`; `extended` once it is more than that but still kept; `unreserved` when some of it will be removed at the next checkpoint (typically because `max_slot_wal_keep_size` is set); `lost` when the slot can no longer be used.

Two more columns matter when something goes wrong: `inactive_since`, the time the slot stopped being read (null while a process streams from it), and `invalidation_reason`, null for a healthy slot and otherwise a reason such as `wal_removed` or PostgreSQL 18's `idle_timeout`.

## REPLICA IDENTITY

The update above said nothing about the old row, and the delete said only the key. What a change carries about the old row is the table's **replica identity**:

| Setting | An update or delete carries |
| --- | --- |
| `DEFAULT` | the old primary key, on an update only if it changed, on a delete always; nothing for a table without one |
| `USING INDEX name` | the old values of that unique index's columns |
| `FULL` | the whole old row |
| `NOTHING` | nothing about the old row |

`FULL` costs more WAL, the whole old row on every update, and gives consumers a complete before image:

```console runnable
$ psql -d shop -c 'alter table customers replica identity full'
ALTER TABLE

$ psql -d shop -c "update customers set name = 'Ada L.' where id = 1"
UPDATE 1

$ psql -d shop -Atc "select data from pg_logical_slot_get_changes('peek', null, null)"
BEGIN 1054
COMMIT 1054
BEGIN 1055
table public.customers: UPDATE: old-key: id[integer]:1 name[text]:'Ada' email[text]:'ada@example.org' new-tuple: id[integer]:1 name[text]:'Ada L.' email[text]:'ada@example.org'
COMMIT 1055
```

Transaction 1054 is the `ALTER TABLE`: a DDL statement is a transaction too, and `test_decoding` prints its `BEGIN` and `COMMIT` with nothing between, because the change itself is not decoded. Transaction 1055 is the update, and now it has an **`old-key:`** part with every column before the change and a **`new-tuple:`** part with every column after. The next lesson shows the same difference in Debezium's events, in their `before` field.

A slot you no longer read must go, or it holds WAL for ever:

```console runnable
$ psql -d shop -c "select pg_drop_replication_slot('peek')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

The function returns nothing (`void`), so psql prints one empty row.

## Publications, for pgoutput

`test_decoding` decodes every table. `pgoutput` decodes only the tables of the **publications** its consumer names. A publication is a named set of tables and of the kinds of change to send:

```console runnable
$ psql -d shop -c 'create table orders (id int primary key, item text)' -c 'create table notes (id int primary key, body text)'
CREATE TABLE
CREATE TABLE

$ psql -d shop -c 'create publication shop_pub for table customers, orders'
CREATE PUBLICATION

$ psql -d shop -c 'select pubname, schemaname, tablename from pg_publication_tables order by tablename'
 pubname  | schemaname | tablename 
----------+------------+-----------
 shop_pub | public     | customers
 shop_pub | public     | orders
(2 rows)

$ psql -d shop -Atc 'select pubname, pubinsert, pubupdate, pubdelete, pubtruncate from pg_publication'
shop_pub|t|t|t|t
```

- **`-c` twice** runs two commands in turn, each printing its own tag.
- **`for table customers, orders`**: only those two; `notes` is left out. "To add a table to a publication, the invoking user must have ownership rights on the table", and creating one needs `CREATE` on the database; you own both ([CREATE PUBLICATION](https://www.postgresql.org/docs/18/sql-createpublication.html)).
- **`pg_publication_tables`** lists the tables of each publication; **`pg_publication`** the publications and which actions each publishes. The default is all four, "`'insert, update, delete, truncate'`", and `WITH (publish = 'insert')` narrows it.
- A table in a publication that publishes updates and deletes must have a replica identity, or PostgreSQL refuses its updates and deletes. A primary key gives it one; a table without one needs `REPLICA IDENTITY FULL` or `USING INDEX`.

A publication of every table is refused to you:

```console runnable
$ psql -d shop -c 'create publication everything for all tables'
ERROR:  must be superuser to create FOR ALL TABLES publication
```

PostgreSQL 18 gives this one line and no `DETAIL`. "The FOR ALL TABLES and FOR TABLES IN SCHEMA clauses require the invoking user to be a superuser." Remember this one: Debezium's default is to create exactly such a publication, so with a non-superuser role like yours it must be told to create a filtered one instead. The next lesson does.

Unlike the `test_decoding` slot, this publication is harmless to leave: it holds nothing. It is only a filter that `pgoutput` reads.

```mistakes
- **Reading the WAL as if it were a queue you can leave.** A slot keeps WAL until its consumer confirms it; an abandoned slot fills the disk. Drop slots you no longer read.
- **Expecting DDL in the change stream.** CREATE, ALTER and DROP are not decoded; only row changes are.
- **Expecting full old rows by default.** With REPLICA IDENTITY DEFAULT an update carries no old values and a delete only the key.
- **Using peek when you meant get, or the other way round.** peek leaves the changes in the slot; get consumes them.
- **Polling with updated_at and calling it CDC.** It misses deletes, intermediate states and transactions that commit late.
```

## Practice

```quiz
id: wc-dual-write
question: A handler commits an order to PostgreSQL, then produces an OrderPlaced event, and crashes between the two. What is the result?
options:
  - Kafka's transaction rolls back the database write
  - text: The order exists in the database and no event was ever produced
    correct: true
  - The producer retries after the restart and the event is sent
  - The database rolls back because the event failed
explain: There is no transaction that spans PostgreSQL and Kafka, so nothing undoes the commit or replays the send.
```

```quiz
id: wc-polling
question: Which changes does polling with WHERE updated_at > :last_seen miss? Choose all that apply.
options:
  - text: Deleted rows
    correct: true
  - text: A state a row held only between two polls
    correct: true
  - text: A transaction that set updated_at before the last poll and committed after it
    correct: true
  - A row inserted long before the first poll
explain: A full first poll does see old rows; deletes, short-lived states and late commits are the gaps.
```

```quiz
id: wc-rollback
question: A transaction inserts a row and rolls back. What does a logical decoding slot emit for it?
options:
  - The insert, followed by a ROLLBACK marker
  - The insert, flagged as aborted
  - text: Nothing
    correct: true
  - A BEGIN and an empty COMMIT
explain: Only committed transactions are decoded.
```

```quiz
id: wc-slot-risk
question: A CDC consumer is switched off and forgotten, but its replication slot stays. What happens?
options:
  - The slot is dropped after an hour by default
  - text: The slot keeps every WAL file from its position on, so pg_wal grows until the disk fills, unless max_slot_wal_keep_size or idle_replication_slot_timeout invalidates it
    correct: true
  - PostgreSQL refuses new writes until the consumer returns
  - Nothing; slots hold no resources without a connection
explain: Slots know nothing about their consumers and keep what they might need. Both settings are off by default.
```

```quiz
id: wc-replica-identity
question: With REPLICA IDENTITY DEFAULT on a table with a primary key, what does a decoded DELETE carry?
options:
  - The whole deleted row
  - text: The primary key of the deleted row
    correct: true
  - Nothing at all
  - The row and the transaction that last changed it
explain: FULL would carry the whole row; NOTHING would carry nothing.
```

```quiz
id: wc-all-tables
question: Why can the learner role not run CREATE PUBLICATION everything FOR ALL TABLES?
options:
  - Publications need wal_level = replica
  - text: FOR ALL TABLES and FOR TABLES IN SCHEMA require a superuser
    correct: true
  - The learner lacks the REPLICATION attribute
  - Only one publication may exist per database
explain: A publication of named tables needs only CREATE on the database and ownership of the tables.
```

```task
id: wc-audit-slot
title: Watch a table through a slot
goal: |
  In the `shop` database, create a logical replication slot named `audit` with the `test_decoding` plugin. Then create a table `products` (`id int primary key`, `name text`, `price_cents int`), insert three products with ids 1, 2 and 3, and change the price of product 2. Leave the changes in the slot: do not consume them.
setup: |
  @include shared/cdc.sh
  drop_slot audit
  sql 'drop table if exists products'
hints:
  - "`select * from pg_create_logical_replication_slot('audit', 'test_decoding')` creates the slot. Create it first: it only sees what is committed after it."
  - "To look without consuming, use `pg_logical_slot_peek_changes`, not `pg_logical_slot_get_changes`."
checks:
  - name: The slot audit exists and uses test_decoding
    run: psql -d shop -Atc "select plugin from pg_replication_slots where slot_name = 'audit'"
    expect: test_decoding
  - name: The slot holds three inserts into products
    run: |
      psql -d shop -Atc "select count(*) from pg_logical_slot_peek_changes('audit', null, null) where data like 'table public.products: INSERT:%'"
    expect: "3"
  - name: The slot holds one update of product 2
    run: |
      psql -d shop -Atc "select count(*) from pg_logical_slot_peek_changes('audit', null, null) where data like 'table public.products: UPDATE: id[integer]:2 %'"
    expect: "1"
solution: |
  psql -d shop -c "select * from pg_create_logical_replication_slot('audit', 'test_decoding')"
  psql -d shop -c 'create table products (id int primary key, name text, price_cents int)'
  psql -d shop -c "insert into products values (1, 'kettle', 2500), (2, 'teapot', 1800), (3, 'mug', 600)"
  psql -d shop -c 'update products set price_cents = 1500 where id = 2'
```

```task
id: wc-publication
title: Publish two tables of three
goal: |
  The tables `customers`, `orders` and `audit_log` exist in `shop`. Create a publication named `sales` that publishes `customers` and `orders`, and not `audit_log`.
setup: |
  @include shared/cdc.sh
  sql 'drop publication if exists sales'
  sql 'create table if not exists customers (id int primary key, name text)'
  sql 'create table if not exists orders (id int primary key, item text)'
  sql 'create table if not exists audit_log (id int primary key, line text)'
hints:
  - "`create publication NAME for table A, B`"
  - "`pg_publication_tables` shows what a publication holds."
checks:
  - name: sales publishes exactly customers and orders
    run: psql -d shop -Atc "select tablename from pg_publication_tables where pubname = 'sales' order by tablename"
    expect: |
      customers
      orders
solution: |
  psql -d shop -c 'create publication sales for table customers, orders'
```
