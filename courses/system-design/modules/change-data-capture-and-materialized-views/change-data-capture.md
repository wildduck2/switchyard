---
id: change-data-capture
title: "Change data capture"
summary: "Every database already keeps a totally ordered log of every write it ever made -- the WAL, the binlog, the redo log -- so that it can recover after a crash. Change data capture is the realisation that this internal log is also the most authoritative event stream you will ever get, and that extracting it turns a database full of mutable state into a source of immutable change events you can feed to a search index, a cache, a warehouse or another database. This lesson shows why the obvious alternative -- writing to the database and then publishing an event yourself -- drifts the moment anything fails, and then captures a real change stream out of PostgreSQL's WAL and fans it downstream, so the derived systems cannot disagree with the source because they are built from the source's own log."
minutes: 34
objectives:
  - "Explain the dual-write problem: why writing to a database and separately publishing an event drift apart under partial failure"
  - "Define change data capture as extracting the database's own ordered change log and making it the single source of derived state"
  - "Contrast log-based CDC with trigger-based and query-polling capture, and say why the log is authoritative and ordered"
  - "Capture a real INSERT/UPDATE/DELETE stream from PostgreSQL's WAL and fan it to a downstream consumer"
  - "Say why a new consumer needs an initial snapshot plus the tail, and what log compaction keeps"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Change Data Capture and Keeping Systems in Sync (Chapters 11-12)"
    url: https://dataintensive.net/
  - title: "Debezium: Change Data Capture architecture"
    url: https://debezium.io/documentation/reference/stable/architecture.html
resources:
  - title: "Martin Kleppmann: Turning the database inside out"
    url: https://www.confluent.io/blog/turning-the-database-inside-out-with-apache-samza/
    kind: article
  - title: "PostgreSQL: Logical Decoding"
    url: https://www.postgresql.org/docs/17/logicaldecoding.html
    kind: reference
---

You have a database, and it holds the truth: customers, orders, prices. Now someone asks for full-text
search over the products, so you add a search index. Then the product page gets slow, so you add a
cache. Then analytics wants the numbers in a warehouse. You now have four systems that must agree about
the same facts, and only one of them is the system of record. The question that defines this whole
module is: **how do you keep the other three in sync with the first?**

The obvious answer is the one that fails. When the application writes a product, it writes to the
database and then publishes an event, or updates the cache, or pushes a document to the search index --
two writes, to two systems, from one request.

```mermaid
flowchart TB
  App[application] -->|1. write row| DB[(database)]
  App -->|2. update| Cache[(cache)]
  App -->|3. index| Search[(search index)]
  App -->|4. publish| Bus[(message bus)]
```

This is the **dual-write problem**, and it is a distributed-systems trap wearing ordinary clothes. The
two writes are not one atomic act. The process can crash between them, so the row lands and the event
never fires. The network to the cache can time out after the database commit, so now you must decide
whether to fail the whole request (and roll back a committed row you cannot easily un-commit) or swallow
the error and leave the cache stale forever. Two concurrent requests can commit to the database in one
order and reach the cache in the other, so the cache ends up holding the older value. None of these are
rare. Every one of them leaves two systems holding two different truths, with no bell that rings to tell
you they diverged. The search index quietly shows a price nobody charges, and you find out from a
customer.

The root cause is that you are trying to keep N systems consistent by having the application write to
all N, and there is no transaction that spans them. The fix is to stop treating the derived systems as
things you write to, and start treating them as things you **derive** from a single ordered source.

## The log was there all along

Here is the move. Your database already maintains a totally ordered, durable, replayable log of every
change it has ever made -- it has to, because that log is how it recovers after a crash and how it feeds
replicas. PostgreSQL calls it the write-ahead log, MySQL the binlog, Oracle the redo log. That log is
not a side effect; it *is* the sequence of facts the database considers true, in the exact order it
committed them.

**Change data capture** (CDC) is the practice of extracting that log and turning it into an event stream
other systems consume. Instead of the application fanning writes out to four systems, the application
writes only to the database. The database's own commit log becomes the one stream, and the cache, the
search index and the warehouse are each a *consumer* of that stream, applying the changes in the order
they were committed.

```mermaid
flowchart TB
  App[application] -->|writes only here| DB[(database)]
  DB -->|WAL / binlog| CDC[change data capture]
  CDC --> Stream[["one ordered change stream<br/>INSERT / UPDATE / DELETE"]]
  Stream --> Cache[(cache)]
  Stream --> Search[(search index)]
  Stream --> Warehouse[(warehouse)]
```

Compare the two pictures. In the first, four arrows leave the application and there is no order and no
atomicity across them. In the second, there is exactly one write path, and everything downstream reads
the same ordered log. A consumer can fall behind and catch up; it cannot miss a change, because the
change is a durable record in a log it is replaying, not a fire-and-forget message that depended on the
application still being alive one line later. The derived systems can still lag -- they are eventually
consistent with the database -- but they cannot *disagree* about what happened or in what order, because
they are all folding the same sequence of facts.

## Three ways to capture, one that is authoritative

There is more than one way to get changes out of a database, and the differences matter.

**Query polling** asks the database, every few seconds, for rows where `updated_at` is newer than last
time. It is trivial to build and it is wrong in subtle ways: it misses deletes entirely (a deleted row
has no `updated_at` to find), it misses intermediate states (two updates between polls collapse into
one), it depends on every writer setting the timestamp honestly, and it hammers the table with repeated
scans. It is the duct tape of CDC.

**Triggers** fire a stored procedure on every insert, update and delete, writing a row into an
audit/outbox table that a consumer then reads. This catches deletes and every intermediate state, but
the trigger runs inside your write transaction, so it adds latency to every write and competes for the
same locks, and the capture logic now lives in the database as procedural code you must maintain.

**Log-based CDC** reads the WAL or binlog directly, which is what the earlier logical-decoding lesson
did with a replication slot. It sees every committed change, in commit order, with deletes and every
intermediate value, and it imposes almost no load on the writers because the log is being written
anyway -- the capture is a reader, not a second writer. This is why every serious CDC tool (Debezium and
the like) is log-based. The log is authoritative because it is the same record the database trusts for
its own recovery; nothing committed is missing from it, and nothing is in it that did not commit.

## Capturing a real change stream

Build a database, give it a logical replication slot (the mechanism from the earlier Postgres module),
and treat that slot as the tap on the WAL. The default sandbox has Docker; no network shaping is needed
here.

```console runnable
$ docker network create cdc
316510e233f5fa561b0d7e464a35daa3aca978568a55be565c288d1f7aa81158
$ docker run -d --name db --network cdc \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
    postgres:17 -c wal_level=logical -c max_replication_slots=10 -c max_wal_senders=10
edee8932b715426193ccf423552b6ce8cb34935ee52cb36a1a0f56c940a6e338
$ wait-for --timeout 60 -- docker exec db pg_isready -U postgres -q
```

Create a `products` table and open a logical slot with the readable `test_decoding` plugin. A logical
slot captures every change committed after it exists, so the slot has to be created *before* the writes
you want to see:

```console runnable
$ docker exec db psql -U postgres -c \
    "CREATE TABLE products (id int PRIMARY KEY, name text, price int)"
CREATE TABLE
$ docker exec db psql -U postgres -tAc \
    "SELECT pg_create_logical_replication_slot('cdc', 'test_decoding')"
(cdc,0/15333E0)
```

Now behave like an ordinary application: insert a product, change its price, add another, remove it.
Nothing here knows or cares that it is being captured -- that is the whole point. The application writes
to one place.

```console runnable
$ docker exec db psql -U postgres -c "INSERT INTO products VALUES (1, 'widget', 500)"
INSERT 0 1
$ docker exec db psql -U postgres -c "UPDATE products SET price = 450 WHERE id = 1"
UPDATE 1
$ docker exec db psql -U postgres -c "INSERT INTO products VALUES (2, 'gadget', 900)"
INSERT 0 1
$ docker exec db psql -U postgres -c "DELETE FROM products WHERE id = 2"
DELETE 1
```

Drain the slot. Each committed change comes back as one decoded record, in commit order, and `get`
consumes them so the slot advances past what you have read:

```console runnable
$ docker exec db psql -U postgres -tAc \
    "SELECT data FROM pg_logical_slot_get_changes('cdc', NULL, NULL)" \
    > /home/learner/lab/changes.log
$ cat /home/learner/lab/changes.log
BEGIN 740
table public.products: INSERT: id[integer]:1 name[text]:'widget' price[integer]:500
COMMIT 740
BEGIN 741
table public.products: UPDATE: id[integer]:1 name[text]:'widget' price[integer]:450
COMMIT 741
BEGIN 742
table public.products: INSERT: id[integer]:2 name[text]:'gadget' price[integer]:900
COMMIT 742
BEGIN 743
table public.products: DELETE: id[integer]:2
COMMIT 743
```

That file is the change stream. It reads as a transcript: a `BEGIN`, a line like
`table public.products: INSERT: id[integer]:1 name[text]:'widget' price[integer]:500`, a `COMMIT`, then
the next transaction's `UPDATE`, and so on, with the final `DELETE` naming the row by its key. Count the
row-level operations and you have the number of facts the application produced, each one durable and
ordered:

```console runnable
$ grep -cE 'INSERT|UPDATE|DELETE' /home/learner/lab/changes.log
4
```

## Fanning it downstream

The captured stream is the input to every derived system. Here is the smallest possible downstream
consumer: fold the change log into current state and prove the result matches the database, without ever
querying the derived state through a second write path. (The next lesson makes this a proper,
incrementally-maintained materialized view; for now it shows that the log alone is enough to reconstruct
the truth.)

```console runnable
$ awk '
>     /INSERT:/ { id=val($0,"id"); price=val($0,"price"); state[id]=price }
>     /UPDATE:/ { id=val($0,"id"); price=val($0,"price"); state[id]=price }
>     /DELETE:/ { id=val($0,"id"); delete state[id] }
>     function val(line,k,  m){ match(line, k"\\[[a-z]+\\]:[^ ]+"); m=substr(line,RSTART,RLENGTH); sub(/^[^:]*:/,"",m); gsub(/'\''/,"",m); return m }
>     END { for (k in state) print k, state[k] | "sort -n" }
>   ' /home/learner/lab/changes.log
1 450
```

The downstream view, built only from the captured log, holds product 1 at price 450 and does not hold
product 2 -- exactly the database's current state. It did not ask the database for that; it replayed the
database's own history of facts and arrived at the same place, because the log is a complete and ordered
record of how the database got where it is.

```mermaid
sequenceDiagram
  participant App as application
  participant DB as PostgreSQL (WAL)
  participant Slot as logical slot (CDC tap)
  participant View as downstream consumer
  App->>DB: INSERT 1 / UPDATE 1 / INSERT 2 / DELETE 2 (committed)
  DB->>Slot: records retained from slot creation
  View->>Slot: get changes (in commit order)
  Slot-->>View: INSERT 1 / UPDATE 1 / INSERT 2 / DELETE 2
  Note over View: fold the log -> {1: 450}; matches DB
```

## Bootstrapping a new consumer, and keeping the log bounded

Two practical facts decide whether CDC works in production.

The first is the **initial snapshot**. The WAL does not stretch back to the beginning of time; the
database recycles old segments once no replica or slot still needs them. So a consumer that starts today
cannot replay the entire history from row zero -- that history is gone. A real CDC tool therefore does a
two-step bootstrap: take a consistent snapshot of the table as it is *now* (a point-in-time read), load
that into the consumer, and then start streaming the change log from exactly the position that snapshot
was taken. Snapshot plus tail. Get the handoff wrong and you either miss changes that happened during
the snapshot or double-apply them; getting it exactly-once is most of what makes CDC tooling non-trivial.

The second is **log compaction**, which matters when the log itself is the thing you keep long-term (the
next lessons lean on this). A full change log grows without bound, but if all you need is the *current*
value for each key, you can compact: keep the latest change per key and discard the superseded ones. A
compacted log is still enough to rebuild current state for every key, and it is bounded by the number of
distinct keys rather than the number of writes. A brand-new consumer can bootstrap from the compacted
log directly -- replaying the surviving records gives it the current state of every key -- which is why
log-compacted topics are the backbone of CDC-fed caches and search indexes. You trade the full history
(you can no longer see every past value) for a log that stays small and still reconstructs the present.

Tear the cluster down:

```console runnable
$ docker exec db psql -U postgres -tAc "SELECT pg_drop_replication_slot('cdc')"
$ docker rm -f db
db
$ docker network rm cdc
cdc
```

Change data capture is one idea with large consequences: the database's recovery log is already the
authoritative, ordered event stream for everything that database knows, and extracting it lets you build
every derived system as a consumer of that one stream instead of a second place the application has to
remember to write to. The dual-write problem disappears, not because you solved the two-writes-are-not-
atomic puzzle, but because you stopped writing twice. What you do with the captured stream -- fold it
into a view and keep that view current -- is the next lesson.

```quiz
id: cdc-dual-write
question: "An application writes a row to its database and then publishes a 'product updated' event to a message bus, as two separate operations. Why is this unreliable?"
options:
  - text: "The two writes are not atomic, so a crash or network failure between them leaves the database and the bus disagreeing, and concurrent requests can even apply in different orders on each side -- with nothing to signal the divergence"
    correct: true
  - text: "Message buses are slower than databases, so the event always arrives after the row and readers see stale data"
    correct: false
  - text: "It is reliable as long as both the database and the bus are themselves durable"
    correct: false
  - text: "The only risk is duplicate events, which are harmless because consumers are idempotent"
    correct: false
explain: "The failure is that there is no transaction spanning the two systems. The process can die after the commit and before the publish, so the row exists and the event never fires; a timeout on the publish forces an impossible choice between failing a committed request and leaving the bus stale; and two concurrent requests can commit in one order on the database and arrive in the other order on the bus. Each case leaves two systems holding different truths with no alarm, which is exactly what CDC avoids by having the application write only to the database and deriving the event stream from the database's own ordered log."
```

```quiz
id: cdc-what-is-captured
question: "Log-based change data capture extracts changes from the database's write-ahead log (or binlog). Why is that log the authoritative source, compared with polling a table for rows with a recent updated_at?"
options:
  - text: "The log records every committed change in commit order, including deletes and every intermediate value, and nothing committed is missing from it; polling misses deletes, collapses intermediate states between polls, and depends on every writer maintaining a timestamp"
    correct: true
  - text: "The log is stored in memory, so reading it is faster than querying a table"
    correct: false
  - text: "Polling is authoritative but slower; the log is just an optimization that returns the same rows sooner"
    correct: false
  - text: "The log contains the SQL text of each statement, which is easier to parse than table rows"
    correct: false
explain: "The WAL is the same record the database trusts for crash recovery, so by construction it holds exactly the committed changes, in the order they committed, with deletes and every intermediate value present. Query polling reconstructs changes indirectly from a timestamp column: it cannot see a row that was deleted (there is nothing left to find), it collapses two updates between polls into one, and it silently depends on every code path setting updated_at. That is why serious CDC is log-based -- it reads the ground truth instead of inferring it."
```

```quiz
id: cdc-bootstrap
question: "You add a brand-new search index and want to populate it from a CDC stream. The database's WAL only goes back a few days, but the table has years of history. How does a CDC tool give the new consumer a complete picture?"
options:
  - text: "Take a consistent point-in-time snapshot of the table now, load that into the consumer, then stream the change log starting from exactly the position the snapshot was taken -- snapshot plus tail"
    correct: true
  - text: "Reconfigure the database to retain WAL forever, then replay the entire history from the first write"
    correct: false
  - text: "Replay whatever WAL still exists; a few days is always enough because older data rarely changes"
    correct: false
  - text: "Query the table repeatedly until the consumer's row count matches the database"
    correct: false
explain: "The WAL is recycled, so the full history is not available to replay. The bootstrap is therefore two-part: a consistent snapshot captures the current state of every existing row, and streaming then resumes from precisely the log position corresponding to that snapshot. The hard part is the handoff -- starting the stream at the right position so that no change made during the snapshot is missed or applied twice -- which is why getting CDC exactly-once is most of the engineering. Log compaction is the related trick that keeps the long-lived log bounded by keeping only the latest record per key."
```

```mistakes
- mistake: "Keeping derived systems in sync by having the application write to each of them"
  fix: "Two writes from one request are not atomic, so any crash, timeout or reordering leaves systems disagreeing. Have the application write only to the system of record and derive everything else -- cache, search index, warehouse -- as consumers of that database's change stream, so there is one ordered source and no cross-system transaction to get wrong."
- mistake: "Capturing changes by polling for rows with a recent updated_at timestamp"
  fix: "Polling misses deletes entirely, collapses intermediate states that happened between two polls, trusts every writer to set the timestamp, and scans the table repeatedly. Read the write-ahead log or binlog instead (a logical replication slot in Postgres), which carries every committed change in order, including deletes, with almost no load on the writers."
- mistake: "Assuming a new consumer can replay the whole change log from the beginning of time"
  fix: "The WAL/binlog is recycled once no slot or replica needs the old segments, so the deep history is gone. Bootstrap a new consumer with a consistent snapshot of current state plus the change stream from that snapshot's log position, and be careful about the handoff so nothing is missed or doubled. For long-lived logs, compact to the latest record per key so the log stays bounded and still rebuilds the present."
- mistake: "Leaving a CDC replication slot in place after the consumer is gone"
  fix: "A logical slot pins WAL at the position the consumer last read, so a dead or stuck consumer holds WAL on the source and can fill its disk. Drop the slot when the consumer is retired, and monitor slot retention the same way you would a replica's lag."
```

## Practice

```task
id: cdc-capture-the-stream
title: "Capture a change stream and prove it is complete and ordered"
goal: |
  The setup has built a Docker network `cdc`, a PostgreSQL server `db` running with `wal_level=logical`,
  a table `accounts (id int primary key, owner text, balance int)` seeded with `(1, 'ana', 100)`, and a
  logical replication slot `cdc` using the `test_decoding` plugin, created after the seed row. It has
  also truncated `/tmp/evidence.jsonl`.

  Behave like an application and then capture what the database recorded.

  1. On `db`, run four writes in this order: update account 1's balance to 150; insert `(2, 'ben', 80)`;
     update account 2's balance to 60; delete account 1.
  2. Drain the slot with `pg_logical_slot_get_changes('cdc', NULL, NULL)` into a file, one decoded
     record per line.
  3. Capture `cap captured inserts=<N>` where N is the number of decoded `INSERT` records, and likewise
     `cap captured updates=<N>` and `cap captured deletes=<N>`.
  4. The delete must identify account 1 by its key. Capture `cap captured delete_named_key=<true|false>`,
     true when the decoded `DELETE` line contains `id[integer]:1`.

  The slot only holds changes committed after it was created, and the seed insert happened before it, so
  it will not appear -- that is correct.
folder: /home/learner/lab
hints:
  - "Run writes with `docker exec db psql -U postgres -c \"...\"` and drain with `docker exec db psql -U postgres -tAc \"SELECT data FROM pg_logical_slot_get_changes('cdc', NULL, NULL)\" > changes.log`."
  - "Count a kind with `grep -c 'INSERT:' changes.log`; test_decoding writes the operation as `INSERT:`, `UPDATE:`, `DELETE:` on the data line."
  - "`grep -q 'DELETE:.*id\\[integer\\]:1' changes.log && cap captured delete_named_key=true || cap captured delete_named_key=false`."
  - "`cap captured inserts=$N` writes one JSON line; `assert-evidence captured --where inserts=1` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f db >/dev/null 2>&1
  docker network rm cdc >/dev/null 2>&1
  docker network create cdc >/dev/null
  docker run -d --name db --network cdc \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
    postgres:17 -c wal_level=logical -c max_replication_slots=10 -c max_wal_senders=10 >/dev/null
  wait-for --timeout 60 -- docker exec db pg_isready -U postgres -q
  docker exec db psql -U postgres -c "CREATE TABLE accounts (id int PRIMARY KEY, owner text, balance int)" >/dev/null
  docker exec db psql -U postgres -c "INSERT INTO accounts VALUES (1, 'ana', 100)" >/dev/null
  docker exec db psql -U postgres -tAc "SELECT pg_create_logical_replication_slot('cdc', 'test_decoding')" >/dev/null
checks:
  - name: "exactly one INSERT was captured (account 2; the seed predates the slot)"
    run: assert-evidence captured --where inserts=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "two UPDATE records were captured, in order"
    run: assert-evidence captured --where updates=2 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "one DELETE record was captured"
    run: assert-evidence captured --where deletes=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the DELETE identified the row by its primary key"
    run: assert-evidence captured --where delete_named_key=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  docker exec db psql -U postgres -c "UPDATE accounts SET balance = 150 WHERE id = 1"
  docker exec db psql -U postgres -c "INSERT INTO accounts VALUES (2, 'ben', 80)"
  docker exec db psql -U postgres -c "UPDATE accounts SET balance = 60 WHERE id = 2"
  docker exec db psql -U postgres -c "DELETE FROM accounts WHERE id = 1"
  docker exec db psql -U postgres -tAc "SELECT data FROM pg_logical_slot_get_changes('cdc', NULL, NULL)" > changes.log
  cap captured inserts=$(grep -c 'INSERT:' changes.log)
  cap captured updates=$(grep -c 'UPDATE:' changes.log)
  cap captured deletes=$(grep -c 'DELETE:' changes.log)
  grep -q 'DELETE:.*id\[integer\]:1' changes.log && cap captured delete_named_key=true || cap captured delete_named_key=false
```
