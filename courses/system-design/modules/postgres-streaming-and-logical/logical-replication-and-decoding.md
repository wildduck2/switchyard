---
id: logical-replication-and-decoding
title: "Logical replication and decoding"
summary: "Physical streaming ships raw WAL bytes, so it copies the whole cluster, requires the same major version on both ends, and lands on a read-only standby. Logical replication decodes that same WAL into a stream of row-level changes -- insert this row, update that one, delete the other -- so you can replicate a single table into an independent, writable database on a different version, or feed the changes to something that is not Postgres at all. This lesson sets up a publisher and a separate subscriber, replicates one table while a second stays behind, and then reads the decoded change stream directly with a logical slot and the test_decoding plugin, so you see the INSERT, UPDATE and DELETE records the WAL was carrying all along. This is the mechanism behind change-data-capture."
minutes: 34
objectives:
  - "Contrast logical replication with physical streaming: decoded row changes vs raw WAL bytes, selective vs whole-cluster, cross-version and writable vs same-version and read-only"
  - "Explain the pieces: wal_level=logical, a PUBLICATION on the source, a SUBSCRIPTION on an independent target, and the logical replication slot that drives it"
  - Replicate a single table from a publisher to a separate writable subscriber and prove an unpublished table does not travel
  - "Read the decoded change stream directly with a logical slot and the test_decoding plugin via pg_logical_slot_get_changes"
  - "Say why REPLICA IDENTITY matters for UPDATE and DELETE, and capture the decoded operations as evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication, logical (row-based) log replication (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Logical Replication"
    url: https://www.postgresql.org/docs/17/logical-replication.html
resources:
  - title: "PostgreSQL: Logical Decoding (slots, output plugins, test_decoding)"
    url: https://www.postgresql.org/docs/17/logicaldecoding.html
    kind: reference
  - title: "PostgreSQL: CREATE PUBLICATION"
    url: https://www.postgresql.org/docs/17/sql-createpublication.html
    kind: reference
  - title: "PostgreSQL: CREATE SUBSCRIPTION"
    url: https://www.postgresql.org/docs/17/sql-createsubscription.html
    kind: reference
---

Physical streaming replication, which the first two lessons built, is wonderfully simple and
completely rigid. It ships the raw write-ahead log, so the standby is a byte-exact copy of the *entire*
cluster -- every database, every table, every index -- it must run the *same major version* as the
primary, and it is *read-only*, because a node redoing someone else's block writes cannot originate its
own. For a hot standby that is exactly what you want. For almost anything else, it is too much and too
little at once: too much, because you wanted one table and got the whole cluster; too little, because
you wanted the data in a newer Postgres, or in a data warehouse, or on a message bus, and physical
replication can only make another identical Postgres.

**Logical replication** is the other shape. Instead of shipping WAL bytes, it *decodes* the WAL into a
stream of logical row changes -- "insert this row into `orders`", "update this row's `item` column",
"delete the row with this key" -- and ships those. The consumer does not redo block writes; it applies
ordinary row operations against its own tables, which means the consumer can be a different major
version, can hold only the tables you chose, can have its own extra tables and indexes, and is a fully
writable database that merely happens to receive some changes from elsewhere.

```mermaid
flowchart TB
  W["WAL on the source<br/>(raw byte records)"] --> DEC[logical decoding]
  DEC --> OP[output plugin<br/>pgoutput or test_decoding]
  OP --> S["change stream<br/>INSERT / UPDATE / DELETE rows"]
  S --> SUB[subscriber applies rows<br/>independent, writable DB]
  S --> CDC[or any consumer:<br/>warehouse, bus, cache]
```

The engine underneath is **logical decoding**: the same WAL that physical replication ships is fed
through a decoder that reconstructs the row-level operations it represents, and an **output plugin**
formats them. PostgreSQL's built-in subscriptions use a plugin called `pgoutput`, whose output is a
compact binary the subscriber understands. For looking at the stream with your own eyes there is
`test_decoding`, which emits human-readable text, and you will use it at the end of this lesson to see
exactly what the WAL was carrying. Change-data-capture tools -- the things that keep a search index or
a cache or an analytics store in sync with your database -- are all built on this one mechanism.

## The pieces

Logical replication is four parts. The source needs `wal_level=logical`, which tells the WAL to carry
enough extra information for decoding (physical `replica` level does not). On the source you create a
**PUBLICATION**, a named set of tables whose changes are offered. On the target -- a completely separate
PostgreSQL server -- you create a **SUBSCRIPTION** that connects to the source, names a publication, and
starts applying its changes; creating it also creates a **logical replication slot** on the source that
drives the stream and, as every slot does, pins the WAL the subscriber still needs.

One more piece governs updates and deletes: **REPLICA IDENTITY**. To replay an `UPDATE` or `DELETE`, the
subscriber has to know *which row* to change, and the decoded change identifies it by the table's
replica identity -- by default its primary key. A table with a primary key works out of the box; a table
without one must be given `REPLICA IDENTITY FULL` (which uses the whole row to find the match) or it will
reject updates and deletes. Every table in this lesson has a primary key, so this stays in the
background, but it is the first thing to check when updates mysteriously fail to replicate.

## A publisher and a separate subscriber

Unlike physical replication, the two nodes here are independent servers, each initialised normally.
Start the publisher with `wal_level=logical`:

```console runnable
$ docker network create repl
94ad77a042bef8c9498c182f47fb543b15ea11dc1414a39a1e0e100da49e138a
$ docker run -d --name pub --network repl -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 -c wal_level=logical -c max_wal_senders=10 -c max_replication_slots=10; echo
20f7706402a22ebdc68a3d14196d241ec23ca14b14ae14684325bb26e13610c5
$ wait-for --timeout 60 -- docker exec pub pg_isready -U postgres -q
$ docker exec pub sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
$ docker exec pub psql -U postgres -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
```

Start the subscriber as an ordinary server -- it does not need `wal_level=logical` to *receive*, only to
publish, and it is a normal writable database:

```console runnable
$ docker run -d --name sub --network repl -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17; echo
2ed6489d63ecc8da37c1ab9f960b275ae0ba41c932993c99cbc57c93362916f4
$ wait-for --timeout 60 -- docker exec sub pg_isready -U postgres -q
```

Give the publisher two tables, and publish only one of them. `orders` is offered; `secret` is not:

```console runnable
$ docker exec pub psql -U postgres -c "CREATE TABLE orders (id int PRIMARY KEY, item text); CREATE TABLE secret (id int PRIMARY KEY, note text)"
CREATE TABLE
CREATE TABLE
$ docker exec pub psql -U postgres -c "INSERT INTO orders VALUES (1, 'seed')"
INSERT 0 1
$ docker exec pub psql -U postgres -c "CREATE PUBLICATION pub_orders FOR TABLE orders"
CREATE PUBLICATION
```

Logical replication does not create tables on the subscriber -- it applies row changes to tables that
must already exist, with compatible columns. So create both tables on the subscriber (empty), then
create the subscription. Note the subscriber has a `secret` table too, so you can prove the absence of
replication rather than the absence of a table:

```console runnable
$ docker exec sub psql -U postgres -c "CREATE TABLE orders (id int PRIMARY KEY, item text); CREATE TABLE secret (id int PRIMARY KEY, note text)"
CREATE TABLE
CREATE TABLE
$ docker exec sub psql -U postgres -c "CREATE SUBSCRIPTION sub_orders CONNECTION 'host=pub user=postgres dbname=postgres' PUBLICATION pub_orders"
NOTICE:  created replication slot "sub_orders" on publisher
CREATE SUBSCRIPTION
```

Creating the subscription does two things at once: it opens a logical slot on `pub` and it runs an
**initial copy** of the existing data in the published tables. Wait for the seed row to land on the
subscriber -- do not sleep and hope:

```console runnable
$ wait-for 'docker exec sub psql -U postgres -tAc "SELECT item FROM orders WHERE id = 1" | grep -qx seed' --timeout 60
$ docker exec sub psql -U postgres -tAc "SELECT id, item FROM orders ORDER BY id"
1|seed
```

The subscriber has the seed row it never inserted. And the slot that drives it is visible on the
publisher, this time `slot_type = logical` with the `pgoutput` plugin:

```console runnable
$ docker exec pub psql -U postgres -x -c "SELECT slot_name, slot_type, plugin, active FROM pg_replication_slots"
-[ RECORD 1 ]---------
slot_name | sub_orders
slot_type | logical
plugin    | pgoutput
active    | t
```

## One table travels, the other does not

Now change both tables on the publisher and watch only the published one cross. Insert and update
`orders`, and insert into the unpublished `secret`:

```console runnable
$ docker exec pub psql -U postgres -c "INSERT INTO orders VALUES (2, 'widget')"
INSERT 0 1
$ docker exec pub psql -U postgres -c "UPDATE orders SET item = 'gadget' WHERE id = 2"
UPDATE 1
$ docker exec pub psql -U postgres -c "INSERT INTO secret VALUES (1, 'classified')"
INSERT 0 1
```

Wait for the `orders` change to arrive on the subscriber, then read both tables there:

```console runnable
$ wait-for 'docker exec sub psql -U postgres -tAc "SELECT item FROM orders WHERE id = 2" | grep -qx gadget' --timeout 30
$ docker exec sub psql -U postgres -tAc "SELECT id, item FROM orders ORDER BY id"
1|seed
2|gadget
$ docker exec sub psql -U postgres -tAc "SELECT count(*) FROM secret"
0
```

`orders` on the subscriber has `(2, gadget)` -- the insert and the later update both replayed, in order.
`secret` on the subscriber is still empty, because it was never in the publication. That selectivity is
the headline difference from physical replication: you replicate the tables you chose and nothing else,
into a database that can hold whatever else it likes. And because the subscriber is a normal writable
server, it can carry its own rows in `secret` or any other table without the replication caring.

## Read the decoded stream with your own eyes

The subscription uses the binary `pgoutput` plugin, which is efficient but not readable. To *see* the
decoded change stream -- the whole point of this lesson -- create a logical slot with the
`test_decoding` plugin, which emits plain text. A logical slot captures every change committed after it
is created, so make the slot first, then change some data:

```console runnable
$ docker exec pub psql -U postgres -tAc "SELECT pg_create_logical_replication_slot('peek', 'test_decoding')"
(peek,0/153F8C0)
$ docker exec pub psql -U postgres -c "INSERT INTO orders VALUES (3, 'sprocket')"
INSERT 0 1
$ docker exec pub psql -U postgres -c "UPDATE orders SET item = 'cog' WHERE id = 3"
UPDATE 1
$ docker exec pub psql -U postgres -c "DELETE FROM orders WHERE id = 3"
DELETE 1
```

Now drain the slot and look at what the WAL was carrying. `pg_logical_slot_get_changes` returns one row
per decoded record, and `get` (as opposed to `peek`) consumes them so they are not returned again:

```console runnable
$ docker exec pub psql -U postgres -c "SELECT lsn, xid, data FROM pg_logical_slot_get_changes('peek', NULL, NULL)"
    lsn    | xid |                               data
-----------+-----+------------------------------------------------------------------
 0/153F8C0 | 745 | BEGIN 745
 0/153F8C0 | 745 | table public.orders: INSERT: id[integer]:3 item[text]:'sprocket'
 0/153F978 | 745 | COMMIT 745
 0/153F978 | 746 | BEGIN 746
 0/153F978 | 746 | table public.orders: UPDATE: id[integer]:3 item[text]:'cog'
 0/153F9F8 | 746 | COMMIT 746
 0/153F9F8 | 747 | BEGIN 747
 0/153F9F8 | 747 | table public.orders: DELETE: id[integer]:3
 0/153FA68 | 747 | COMMIT 747
(9 rows)
```

The `data` column reads like a transcript: a `BEGIN`, then `table public.orders: INSERT: id[integer]:3
item[text]:'sprocket'`, then an `UPDATE` showing the new column values, then a `DELETE` identifying the
row by its key, then a `COMMIT`, with the same shape repeated for each transaction. That is the stream
`pgoutput` serialises for the subscriber, and that a change-data-capture tool turns into events for a
search index or a message bus. Two details worth noticing: the decoder sees changes to *every* table,
including `secret` if you had changed it after making the slot -- it is the *publication* that filters
what a subscription applies, not the decoder -- and the `DELETE` could name the row only because `orders`
has a primary key to serve as its replica identity.

```mermaid
sequenceDiagram
  participant App as client on publisher
  participant WAL as WAL
  participant Slot as logical slot (test_decoding)
  participant You as pg_logical_slot_get_changes
  App->>WAL: INSERT / UPDATE / DELETE (committed)
  WAL->>Slot: records retained from slot creation onward
  You->>Slot: get changes
  Slot-->>You: BEGIN / table ...: INSERT ... / ... / COMMIT
  Note over Slot: get drains the slot;<br/>peek would leave it in place
```

Drop the peek slot so it does not pin WAL (the lesson before showed what an unconsumed slot costs), and
tear the cluster down:

```console runnable
$ docker exec pub psql -U postgres -tAc "SELECT pg_drop_replication_slot('peek')"
$ docker exec sub psql -U postgres -c "DROP SUBSCRIPTION sub_orders"
NOTICE:  dropped replication slot "sub_orders" on publisher
DROP SUBSCRIPTION
$ docker rm -f pub sub
pub
sub
$ docker network rm repl
repl
```

Dropping the subscription first lets the subscriber tell the publisher to release the slot that drove
it; dropping a subscription while the publisher is already gone needs `ALTER SUBSCRIPTION ... DISABLE`
and `SET (slot_name = NONE)` first, which is a sharp edge worth remembering.

Logical replication is the WAL decoded instead of shipped. It costs you the effortless byte-exactness of
physical replication -- you manage publications, replica identities and schema compatibility by hand --
and it buys you everything physical replication cannot do: one table instead of the whole cluster, a
writable and independently-schema'd subscriber, replication across major versions, and a readable change
stream that feeds systems that are not Postgres at all. Physical for a hot standby and failover; logical
for selective copies, upgrades, and change-data-capture. The next module leaves Postgres for MySQL,
whose binlog is the same idea -- a logical change log -- wearing different clothes.

```quiz
id: lr-vs-physical
question: "What is the core difference between logical replication and physical streaming replication in PostgreSQL?"
options:
  - text: "Logical ships decoded row-level changes (insert/update/delete), so it can be selective, cross-version, and land on a writable independent server; physical ships raw WAL bytes, copying the whole cluster byte-for-byte onto a same-version read-only standby"
    correct: true
  - text: "Logical is faster because it compresses the WAL, while physical sends it uncompressed"
    correct: false
  - text: "Logical replicates only indexes while physical replicates only table data"
    correct: false
  - text: "They are the same mechanism; logical is just the name used when there is more than one follower"
    correct: false
explain: "Physical replication reuses the raw WAL, so the standby is a byte-exact copy of the entire cluster, must match the primary's major version, and is read-only. Logical replication feeds the same WAL through a decoder that reconstructs row-level operations and ships those, so the target applies ordinary row changes: it can hold just the tables you published, run a different major version, carry its own additional tables, and accept its own writes. That is why change-data-capture, selective copies, and zero-downtime major-version upgrades are built on logical replication, while hot standby and failover use physical."
```

```quiz
id: lr-pieces
question: "You want changes to one table on server A to appear on a separate server B. Which pieces does PostgreSQL logical replication require?"
options:
  - text: "wal_level=logical on A, a PUBLICATION naming the table on A, the table already created on B, and a SUBSCRIPTION on B that connects to A and names the publication (which also creates a logical slot on A)"
    correct: true
  - text: "Only a SUBSCRIPTION on B; it creates the publication and the tables on A automatically"
    correct: false
  - text: "A base backup of A restored onto B, then wal_level=logical on B"
    correct: false
  - text: "wal_level=replica on both servers and a physical replication slot shared between them"
    correct: false
explain: "The source needs wal_level=logical so the WAL carries enough to decode, a PUBLICATION to declare which tables' changes are offered, and (for updates and deletes) a replica identity such as a primary key on those tables. The target needs the tables to already exist -- logical replication applies row changes, it does not create schema -- and a SUBSCRIPTION that connects to the source and names the publication; creating the subscription opens a logical replication slot on the source and runs an initial data copy. wal_level=logical is needed only to publish, not to subscribe."
```

```quiz
id: lr-selectivity
question: "Server A publishes only its `orders` table. You then insert rows into both `orders` and an unpublished `secret` table on A. What does subscriber B see?"
options:
  - text: "Only the `orders` rows; `secret` stays empty on B because it was never in the publication, even though B also has a `secret` table"
    correct: true
  - text: "Both tables' rows, because a subscription replicates the whole database once connected"
    correct: false
  - text: "Nothing, because a publication must list every table in the database or none replicate"
    correct: false
  - text: "Only `secret`, because unpublished tables are the ones that replicate by default"
    correct: false
explain: "A publication is an explicit allow-list of tables, and a subscription applies only the changes for tables in the publication it named. Changes to `orders` replicate; changes to `secret` do not, because `secret` is not published -- so B's `secret` table stays exactly as B left it. This selectivity is the defining capability of logical replication: you copy the tables you chose into a database that is otherwise independent and can hold whatever else it needs, including its own rows in a table of the same name."
```

```quiz
id: lr-decoded-stream
question: "You create a logical slot with the test_decoding plugin, then insert, update and delete a row, then call pg_logical_slot_get_changes. What comes back, and what does 'get' (versus 'peek') do?"
options:
  - text: "A readable transcript of the decoded changes -- BEGIN, the INSERT/UPDATE/DELETE with column values, COMMIT -- and 'get' consumes the changes so they are not returned again, advancing the slot; 'peek' would leave them in place"
    correct: true
  - text: "The raw WAL bytes exactly as stored on disk, and 'get' deletes the WAL afterwards"
    correct: false
  - text: "Only the final state of the row, because the slot collapses the three operations into one"
    correct: false
  - text: "Nothing, because test_decoding cannot see changes made after the slot was created"
    correct: false
explain: "A logical slot retains and decodes every change committed after its creation, so making the slot first and then changing data is what lets you see those changes. test_decoding formats each record as plain text -- BEGIN, then lines like 'table public.orders: INSERT: id[integer]:3 item[text]:...', then COMMIT -- which is the human-readable view of what pgoutput serialises for a real subscriber. pg_logical_slot_get_changes consumes the records and advances the slot's position (so a second call returns only newer changes), whereas pg_logical_slot_peek_changes returns them without consuming, leaving the slot where it was."
```

```mistakes
- mistake: "Expecting the subscriber to create the published tables for you"
  fix: "Logical replication applies row-level changes to tables that must already exist on the subscriber with compatible columns; it does not replicate DDL, so it never creates or alters tables. Create the target tables yourself before the subscription (or use a schema tool), and remember that later schema changes on the publisher are not replicated either -- you apply them on both sides."
- mistake: "Publishing a table with no primary key and wondering why UPDATE and DELETE do not replicate"
  fix: "Replaying an update or delete needs to identify which row changed, which the decoded change does via the table's REPLICA IDENTITY -- the primary key by default. A table with no primary key rejects updates and deletes under the default identity. Give it a primary key, or set REPLICA IDENTITY FULL so the whole old row is logged to find the match (at a cost in WAL volume)."
- mistake: "Running logical replication with wal_level=replica"
  fix: "replica level carries enough WAL for physical standby replay but not the extra information logical decoding needs, so creating a logical slot or publication fails to produce a usable stream. The publisher must run wal_level=logical (a restart-level change), which includes everything replica does plus the decoding information. The subscriber does not need it unless it also publishes."
- mistake: "Treating a logical slot as free because it is logical"
  fix: "A logical slot pins WAL at its restart position exactly like a physical one, so a subscription that stops consuming -- a disabled subscription, a dropped subscriber, a stuck apply worker -- holds WAL on the publisher and can fill its disk. Drop the subscription (which releases its slot) when it is gone, drop peek/inspection slots after use, and monitor logical slots with the same pg_replication_slots retention queries as physical ones."
```

## Practice

```task
id: lr-one-table-and-the-stream
title: "Replicate one table, and read the decoded stream"
goal: |
  The setup has built a network `repl`, a publisher `pub` running with wal_level=logical, and a
  separate writable subscriber `sub`. On `pub` there are two tables -- `orders (id int primary key,
  item text)` and `secret (id int primary key, note text)` -- a publication `pub_orders FOR TABLE
  orders`, and a seed row `(1, 'seed')` in `orders`. On `sub` both tables exist (empty) and a
  subscription `sub_orders` is applying the publication; the seed row has already copied across. The
  setup has also created a logical slot `peek` on `pub` using the `test_decoding` plugin, and truncated
  `/tmp/evidence.jsonl`.

  Change data on the publisher, prove what travels and what does not, and read the decoded stream.

  1. On `pub`: insert `(2, 'widget')` into `orders`, then update it to `item = 'gadget'`, then insert
     `(1, 'classified')` into the unpublished `secret`.
  2. Wait for `sub`'s `orders` to show `id=2` with `item = 'gadget'`, then capture
     `cap published item=<sub's item for id 2>`.
  3. Read how many rows `sub`'s `secret` holds and capture `cap unpublished rows=<that count>` (it
     should be 0 -- `secret` was never published).
  4. Drain the `peek` slot with `pg_logical_slot_get_changes('peek', NULL, NULL)`, join the `data`
     column into one string, and capture `cap decoded saw_insert=<true|false>`, true when that text
     contains the word `INSERT`.

  The apply is asynchronous, so wait for the value to arrive rather than sleeping a fixed amount.
folder: /home/learner/lab
hints:
  - "Run SQL with `docker exec pub psql -U postgres -c \"...\"` on the publisher and `docker exec sub psql -U postgres -tAc \"...\"` on the subscriber."
  - "`wait-for --timeout 30 -- sh -c 'docker exec sub psql -U postgres -tAc \"SELECT item FROM orders WHERE id=2\" | grep -qx gadget'` blocks until the update has replicated."
  - "Collapse the decoded rows into one string: `docker exec pub psql -U postgres -tAc \"SELECT string_agg(data, ' ') FROM pg_logical_slot_get_changes('peek', NULL, NULL)\"`, then test it with a case statement or grep and map to saw_insert=true/false."
  - "`cap published item=$VAR` writes one JSON line; `assert-evidence published --where item=gadget` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pub sub >/dev/null 2>&1
  docker network rm repl >/dev/null 2>&1
  docker network create repl >/dev/null
  docker run -d --name pub --network repl \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
    postgres:17 -c wal_level=logical -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for --timeout 60 -- docker exec pub pg_isready -U postgres -q
  docker exec pub sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
  docker exec pub psql -U postgres -c "SELECT pg_reload_conf()" >/dev/null
  docker run -d --name sub --network repl \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec sub pg_isready -U postgres -q
  docker exec pub psql -U postgres -c "CREATE TABLE orders (id int PRIMARY KEY, item text); CREATE TABLE secret (id int PRIMARY KEY, note text)" >/dev/null
  docker exec pub psql -U postgres -c "INSERT INTO orders VALUES (1, 'seed')" >/dev/null
  docker exec pub psql -U postgres -c "CREATE PUBLICATION pub_orders FOR TABLE orders" >/dev/null
  docker exec sub psql -U postgres -c "CREATE TABLE orders (id int PRIMARY KEY, item text); CREATE TABLE secret (id int PRIMARY KEY, note text)" >/dev/null
  docker exec sub psql -U postgres -c "CREATE SUBSCRIPTION sub_orders CONNECTION 'host=pub user=postgres dbname=postgres' PUBLICATION pub_orders" >/dev/null
  wait-for --timeout 60 -- sh -c 'docker exec sub psql -U postgres -tAc "SELECT item FROM orders WHERE id = 1" | grep -qx seed'
  docker exec pub psql -U postgres -tAc "SELECT pg_create_logical_replication_slot('peek', 'test_decoding')" >/dev/null
checks:
  - name: "the published table replicated the update to the subscriber"
    run: assert-evidence published --where item=gadget >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the unpublished table did not travel"
    run: assert-evidence unpublished --where rows=0 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the decoded stream carried an INSERT record"
    run: assert-evidence decoded --where saw_insert=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the subscriber really holds the replicated order and an empty secret"
    run: docker exec sub psql -U postgres -tAc "SELECT item FROM orders WHERE id = 2"
    expect: "gadget"
    within: 30
solution: |
  docker exec pub psql -U postgres -c "INSERT INTO orders VALUES (2, 'widget')"
  docker exec pub psql -U postgres -c "UPDATE orders SET item = 'gadget' WHERE id = 2"
  docker exec pub psql -U postgres -c "INSERT INTO secret VALUES (1, 'classified')"
  wait-for --timeout 30 -- sh -c 'docker exec sub psql -U postgres -tAc "SELECT item FROM orders WHERE id = 2" | grep -qx gadget'
  ITEM=$(docker exec sub psql -U postgres -tAc "SELECT item FROM orders WHERE id = 2")
  cap published item=$ITEM
  ROWS=$(docker exec sub psql -U postgres -tAc "SELECT count(*) FROM secret")
  cap unpublished rows=$ROWS
  DATA=$(docker exec pub psql -U postgres -tAc "SELECT string_agg(data, ' ') FROM pg_logical_slot_get_changes('peek', NULL, NULL)")
  case "$DATA" in *INSERT*) cap decoded saw_insert=true ;; *) cap decoded saw_insert=false ;; esac
```
