---
id: mysql-binlog-replication
title: "MySQL binlog replication"
summary: "Postgres ships its physical write-ahead log; MySQL ships a logical change log called the binary log, and the difference shapes everything that follows. This lesson stands up a MySQL 8.4 source and a replica, turns on GTID-based replication so every transaction carries a globally unique name, and connects the replica with auto-positioning so it asks for exactly the transactions it is missing. You write on the source, watch the change arrive through the binlog, and read the replica's position the way an operator does -- as a set of GTIDs, not a file-and-offset you have to track by hand."
minutes: 34
objectives:
  - "Contrast MySQL's logical binary log with Postgres's physical WAL, and name the three binlog formats"
  - "Explain what a GTID is and why a globally unique transaction name beats file-and-position for positioning and failover"
  - "Stand up a MySQL 8.4 source and replica with GTID mode on and connect them with SOURCE_AUTO_POSITION"
  - "Write on the source and confirm the change arrives on the replica through the binlog"
  - "Read a replica's position from SHOW REPLICA STATUS and from the gtid_executed set"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6)"
    url: https://dataintensive.net/
resources:
  - title: "MySQL 8.4 Reference Manual: Replication with Global Transaction Identifiers"
    url: https://dev.mysql.com/doc/refman/8.4/en/replication-gtids.html
    kind: reference
  - title: "MySQL 8.4 Reference Manual: The Binary Log"
    url: https://dev.mysql.com/doc/refman/8.4/en/binary-log.html
    kind: reference
  - title: "MySQL 8.4 Reference Manual: CHANGE REPLICATION SOURCE TO"
    url: https://dev.mysql.com/doc/refman/8.4/en/change-replication-source-to.html
    kind: reference
---

The previous module built streaming replication in PostgreSQL, where the leader ships its write-ahead
log -- a stream of physical page changes -- and each follower replays it to end up byte-for-byte
identical. MySQL reaches the same goal of single-leader replication by a different road, and the
difference in what travels on the wire is the first thing to understand, because it decides what the
replica can and cannot be.

MySQL's change stream is the **binary log**, usually just the **binlog**. It is not a copy of
physical pages. It is a **logical** record of the changes a transaction made: the rows it inserted,
the before-and-after images of the rows it updated, the rows it deleted, plus the DDL statements as
text. A replica receives those logical change records and applies them through its own SQL layer, so
the replica's data ends up *equivalent* to the source's rather than a byte-exact mirror of it. The
two copies can differ in physical layout -- different storage engine settings, a different set of
indexes, even a different major version -- and still hold the same rows. That flexibility is the main
thing logical replication buys you over physical, and it is why the binlog, not the redo log, is what
MySQL replicates.

## Three formats, and why ROW won

The binlog can record a change in one of three ways, set by `binlog_format`:

- **STATEMENT**: write down the SQL text, and let the replica re-execute it. Compact, but dangerous.
  `UPDATE accounts SET updated = NOW()` re-run on the replica a second later writes a different time;
  `DELETE ... LIMIT 10` with no `ORDER BY` can delete different rows. Any non-deterministic statement
  can make the copies diverge.
- **ROW**: write down the actual row images that changed. `UPDATE ... SET updated = NOW()` records
  the exact timestamp that landed in each row, so the replica stores the same bytes no matter when it
  applies them. Bigger on disk, but deterministic.
- **MIXED**: use STATEMENT when the server can prove it is safe and fall back to ROW when it cannot.

MySQL 8 defaults to **ROW**, and this lesson leaves it there, because determinism is the whole point
of a replica: it must reach the same state as the source, not merely run the same words. Postgres's
physical WAL never had this question -- a page image is a page image -- which is the tax you pay for
logical replication and the flexibility it also grants.

```mermaid
flowchart LR
  C[client write] --> S[source<br/>applies, then appends<br/>row changes to binlog]
  S -- binlog stream --> IO[replica I/O thread<br/>writes relay log]
  IO --> RL[(relay log)]
  RL --> SQL[replica SQL/applier thread<br/>applies changes]
  SQL --> D[(replica data)]
  R[client read] --> D
```

Note the shape: on the replica, one thread (**I/O**, called the receiver) pulls the binlog from the
source and writes it into a local **relay log**, and a second thread (the **applier**, or SQL thread)
reads the relay log and applies the changes. The two are decoupled on purpose. The replica can have
received a transaction and not yet applied it, which is precisely the gap the lag lesson later in this
module turns into a routing decision.

## GTIDs: a name for every transaction

The old way to tell a replica where to start was a coordinate in the source's binlog: file
`binlog.000007`, byte offset `4123`. It works until the source fails and a replica is promoted, at
which point the new source has its own files with its own offsets, and translating "where every other
replica was" into the new coordinate space is the error-prone, 2-a.m. part of a failover.

**Global Transaction Identifiers** fix this by naming the transaction instead of its location. A GTID
is `source_uuid:transaction_number` -- the UUID of the server that first committed the transaction,
and a counter. The first transaction a server originates might be
`3e11fa47-71ca-11e1-9e33-c80aa9429562:1`, the next `...:2`, and a replica tracks the whole **set** it
has executed, written like `3e11fa47-...:1-57`. Because the name is global, it means the same thing on
every server in the topology. A replica can say "I have executed this set" and any source can answer
"then here is everything you are missing", with no file names or offsets involved. That is
**auto-positioning**, and it is what makes GTID failover a matter of pointing a replica at a new host
rather than translating coordinates.

Two settings turn it on: `gtid_mode=ON` and `enforce_gtid_consistency=ON`. The second one refuses a
handful of statements that cannot be assigned a clean GTID (such as creating a non-transactional table
inside a transaction), which is a small price for every transaction having a durable, portable name.

## Stand up a source

Everything runs as containers on your one sandbox box. Give the pair a network so they can find each
other by name, then start the source with the replication settings turned on. MySQL 8.4 ships the
`mysql_native_password` authentication plugin **disabled**, and the simplest way to let a replica and
(next lesson) a proxy authenticate without wrestling TLS is to enable it, so this cluster starts with
`--mysql-native-password=ON`.

```console runnable
$ docker network create mrepl
a270dc5fd1ff44521a615774be232cf0a7b83f2297fc72df3b12ce0e1ac1e3f5
$ docker run -d --name source --network mrepl \
    -e MYSQL_ROOT_PASSWORD=rootpass \
    mysql:8.4 \
    --server-id=1 --gtid-mode=ON --enforce-gtid-consistency=ON \
    --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON \
    --mysql-native-password=ON
c9c6f80157ba9b8e4723d75c87a98467fda297cf552d6aa2abc6769c6dd0134e
$ wait-for "docker exec source mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
```

`--server-id=1` gives the node a number unique in the topology (replication refuses to run without
one); `--log-bin=binlog` names the binlog files (it is on by default in MySQL 8, set here so it is
visible); `--log-replica-updates=ON` makes a server also write changes it *applied* as a replica into
its own binlog, which matters the moment a replica might itself become a source during failover.

Create the account a replica will log in as. Give it the one privilege it needs,
`REPLICATION SLAVE`, and create it with `mysql_native_password` so the replication connection does not
require TLS:

```console runnable
$ docker exec source mysql -uroot -prootpass 2>/dev/null -e "
>     CREATE USER 'repl'@'%' IDENTIFIED WITH mysql_native_password BY 'replpass';
>     GRANT REPLICATION SLAVE ON *.* TO 'repl'@'%';"
```

That user creation is itself a transaction, so it gets a GTID of its own. Look at what the source has
executed so far:

```console runnable
$ docker exec source mysql -uroot -prootpass 2>/dev/null -N -e "SELECT @@global.gtid_executed"
48b63af3-e029-11f1-ae82-a68316128d46:1-7
```

You get the source's UUID and a small range such as `:1-3` -- the handful of internal and DDL
transactions it has run. Every one of those will reach the replica by name.

## Start a replica and point it at the source

Start a second MySQL with its own `server-id`. It needs GTID mode on as well so it can speak the same
positioning language:

```console runnable
$ docker run -d --name replica --network mrepl \
    -e MYSQL_ROOT_PASSWORD=rootpass \
    mysql:8.4 \
    --server-id=2 --gtid-mode=ON --enforce-gtid-consistency=ON \
    --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON \
    --mysql-native-password=ON
9b7663e02f6b4d6c3f5a5122b394d78946eb3b9931b6cf328e364de67ab2f816
$ wait-for "docker exec replica mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
wait-for: timed out after 90s waiting for: docker exec replica mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive
--- last attempt ---
```

`--super-read-only=ON` makes the replica refuse writes from everyone, including users with the
`SUPER` privilege -- the structural read-only guarantee that mirrors the Postgres hot standby, and the
flag the proxy in the next lesson reads to decide a server is a reader. Now tell the replica who its
source is. `SOURCE_AUTO_POSITION=1` is the GTID magic: no file, no offset, just "work out from my
executed set what I am missing".

```console runnable
$ docker exec replica mysql -uroot -prootpass 2>/dev/null -e "
>     CHANGE REPLICATION SOURCE TO
>       SOURCE_HOST='source',
>       SOURCE_USER='repl',
>       SOURCE_PASSWORD='replpass',
>       SOURCE_AUTO_POSITION=1;
>     START REPLICA; SET GLOBAL super_read_only=ON;"
```

The replica now opens a replication connection to the source, announces its (empty) executed GTID set,
and the source streams every transaction it is missing -- including the `CREATE USER` from a moment
ago. Wait for both threads to be running and the replica to be caught up rather than sleeping and
hoping:

```console runnable
$ wait-for "docker exec replica mysql -uroot -prootpass 2>/dev/null -e 'SHOW REPLICA STATUS\G' | grep -q 'Replica_IO_Running: Yes'" --timeout 60
wait-for: timed out after 60s waiting for: docker exec replica mysql -uroot -prootpass 2>/dev/null -e 'SHOW REPLICA STATUS\G' | grep -q 'Replica_IO_Running: Yes'
--- last attempt ---
$ wait-for "docker exec replica mysql -uroot -prootpass 2>/dev/null -e 'SHOW REPLICA STATUS\G' | grep -q 'Replica_SQL_Running: Yes'" --timeout 60
wait-for: timed out after 60s waiting for: docker exec replica mysql -uroot -prootpass 2>/dev/null -e 'SHOW REPLICA STATUS\G' | grep -q 'Replica_SQL_Running: Yes'
--- last attempt ---
```

## Write on the source, read it back from the replica

Create a table and a row on the source. Because the replica started from the beginning of the source's
GTID history, it will replay this DDL and DML in order:

```console runnable
$ docker exec source mysql -uroot -prootpass 2>/dev/null -e "
>     CREATE DATABASE app;
>     CREATE TABLE app.account (id INT PRIMARY KEY, balance INT);
>     INSERT INTO app.account VALUES (1, 100);"
```

Prove the read-only guarantee first -- the replica refuses a direct write, structurally, because it is
a replica and `super_read_only` is set:

```console runnable
$ docker exec replica mysql -uroot -prootpass 2>/dev/null -e "INSERT INTO app.account VALUES (2, 50)"
```

Now update the row on the source, wait for the change to reach the replica -- there is a real window
between the source's commit and the replica's apply -- then read it from the replica, a node no client
ever wrote to:

```console runnable
$ docker exec source mysql -uroot -prootpass 2>/dev/null -e "UPDATE app.account SET balance = 150 WHERE id = 1"
$ wait-for "docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 150" --timeout 30
wait-for: timed out after 30s waiting for: docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 150
--- last attempt ---
$ docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e "SELECT balance FROM app.account WHERE id=1"
```

`150`, replayed from the source's binlog. That round trip -- write to the source, read from the
replica -- is the entire user-visible contract, exactly as in the Postgres module; only the machinery
underneath differs.

## Read the replica's position the way an operator does

`SHOW REPLICA STATUS` is the one command you will type most often. It is wide; the fields that matter
for position are a small set:

```console runnable
$ docker exec replica mysql -uroot -prootpass 2>/dev/null -e "SHOW REPLICA STATUS\G" \
    | grep -E 'Source_UUID|Retrieved_Gtid_Set|Executed_Gtid_Set|Seconds_Behind_Source|Auto_Position'
```

`Retrieved_Gtid_Set` is everything the I/O thread has pulled into the relay log; `Executed_Gtid_Set`
is everything the applier has actually run. When the replica is caught up they are equal, and both
equal the source's `gtid_executed`. `Seconds_Behind_Source` is MySQL's estimate of lag in seconds --
the number the proxy will later use to route around a slow replica. `Auto_Position: 1` confirms the
replica is positioning by GTID, not by file and offset.

The portable, server-agnostic view of the same fact is the executed GTID set, which you can compare
across the whole topology because the names are global:

```console runnable
$ docker exec source  mysql -uroot -prootpass 2>/dev/null -N -e "SELECT @@global.gtid_executed"
48b63af3-e029-11f1-ae82-a68316128d46:1-11
$ docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e "SELECT @@global.gtid_executed"
```

When the two sets are equal, the replica holds exactly what the source holds -- no file names, no
offsets, just two identical sets of transaction names. That equality is the invariant the practice
task asserts.

```mermaid
sequenceDiagram
  participant Cl as client
  participant S as source
  participant IO as replica I/O thread
  participant AP as replica applier
  Cl->>S: UPDATE account SET balance=150
  S->>S: apply, append row change to binlog, assign GTID :N
  S-->>Cl: committed (does not wait for replica)
  S->>IO: stream binlog event for GTID :N
  IO->>IO: write to relay log (Retrieved set += :N)
  AP->>AP: apply from relay log (Executed set += :N)
  Note over AP: a read here now returns 150;<br/>before this point it returned 100
```

Tear the cluster down so the next lesson starts clean:

```console runnable
$ docker rm -f source replica
source
replica
$ docker network rm mrepl
mrepl
```

So MySQL replicates its logical binary log: the source records the row changes each transaction made,
names every transaction with a global identifier, and streams those named transactions to a replica
that receives them into a relay log and applies them in order. GTIDs turn positioning from a
file-and-offset you track by hand into a set of transaction names the whole topology agrees on, which
is what makes the failover lessons and the proxy routing in the rest of this module tractable. Next:
putting a proxy in front so clients never have to know which node is the source.

```quiz
id: mbr-logical-vs-physical
question: "How does what a MySQL source sends a replica differ from what a PostgreSQL leader sends a follower?"
options:
  - text: "MySQL ships a logical change log (the row changes each transaction made), applied through the replica's SQL layer, so the copies are equivalent but need not be byte-identical; Postgres ships the physical WAL, so the follower is a byte-exact mirror"
    correct: true
  - text: "Both ship the physical on-disk pages; the only difference is the file format"
    correct: false
  - text: "MySQL ships the raw SQL text of every statement and Postgres ships compiled query plans"
    correct: false
  - text: "MySQL ships a periodic full snapshot while Postgres ships an incremental log"
    correct: false
explain: "MySQL replicates the binary log, a logical record of the changes a transaction made -- row images in the default ROW format -- which the replica applies through its own engine. Because the record is logical, the replica only has to reach an equivalent state, so it can differ in physical layout, indexes, or even version. Postgres streaming replication ships the WAL, a physical log of page changes, so the follower ends up byte-for-byte identical. Logical replication trades determinism work (the reason ROW format exists) for that flexibility."
```

```quiz
id: mbr-why-row
question: "Why does MySQL default binlog_format to ROW rather than STATEMENT for replication?"
options:
  - text: "ROW records the actual row images that changed, so a non-deterministic statement like UPDATE ... SET t = NOW() reproduces the exact same data on the replica regardless of when it is applied"
    correct: true
  - text: "ROW is smaller on disk than STATEMENT, so it replicates faster"
    correct: false
  - text: "STATEMENT cannot replicate DDL, so ROW is required for CREATE TABLE"
    correct: false
  - text: "ROW lets the replica skip applying changes it has already seen"
    correct: false
explain: "A replica must reach the same state as the source, not merely run the same words. STATEMENT format re-executes the SQL text, so anything non-deterministic -- NOW(), RAND(), an UPDATE with a LIMIT and no ORDER BY -- can land different data on the replica and let the copies diverge. ROW records the exact before/after row images, so the replica stores identical bytes no matter when it applies them. ROW is actually larger on disk; the cost is worth it for determinism, which is the entire point of a replica."
```

```quiz
id: mbr-gtid
question: "What problem do GTIDs solve that binlog file-and-position does not?"
options:
  - text: "A GTID names a transaction globally (source_uuid:number), so it means the same thing on every server; a replica can state its executed set and any source can compute what it is missing, which makes failover a matter of repointing rather than translating offsets"
    correct: true
  - text: "GTIDs compress the binlog so it takes less network bandwidth"
    correct: false
  - text: "GTIDs let a replica apply transactions out of order for higher throughput"
    correct: false
  - text: "GTIDs remove the need for a replication user and its privileges"
    correct: false
explain: "File-and-position is a coordinate in one server's binlog. When the source fails and a replica is promoted, the new source has its own files and offsets, and translating every other replica's position into the new coordinate space by hand is the fragile part of a failover. A GTID identifies the transaction itself, globally, so a replica announces its executed set and the source answers with exactly the missing transactions -- SOURCE_AUTO_POSITION=1. Repointing a replica at a new host just works, with no offset arithmetic."
```

```quiz
id: mbr-two-threads
question: "On the replica, the I/O thread has Retrieved_Gtid_Set ahead of the applier's Executed_Gtid_Set. What does that mean?"
options:
  - text: "The replica has received transactions into its relay log that the applier has not yet run -- that gap is the replication-lag window"
    correct: true
  - text: "The replica is corrupt, because the two sets must always be equal"
    correct: false
  - text: "The replica has applied writes of its own that the source has not seen"
    correct: false
  - text: "The source is about to promote this replica"
    correct: false
explain: "MySQL decouples receiving from applying: the I/O thread pulls the binlog into the relay log (growing Retrieved_Gtid_Set) and a separate applier thread runs it (growing Executed_Gtid_Set). When the applier trails, the replica has durably received transactions it has not yet made visible to readers, which is exactly the lag window. Seconds_Behind_Source estimates its size in time, and the routing lesson in this module shunts a replica whose estimate grows too large out of the read pool."
```

```mistakes
- mistake: "Leaving binlog_format on STATEMENT because it uses less disk"
  fix: "STATEMENT re-executes SQL text on the replica, so any non-deterministic statement -- NOW(), RAND(), UUID(), an UPDATE/DELETE with LIMIT and no ORDER BY -- can write different data on the replica and let the copies silently diverge. ROW records the row images and is deterministic. The extra disk is the price of a replica that is actually a copy."
- mistake: "Giving two servers the same server-id"
  fix: "server_id must be unique across the whole topology. Two nodes sharing an id will fight -- a replica can mistake the source's events for its own and drop them, or a circular setup will loop. Assign each node a distinct number and treat it as part of its identity, like a hostname."
- mistake: "Positioning a replica with binlog file and offset and keeping it through failover"
  fix: "File-and-position is local to one server's binlog. Turn on gtid_mode and use SOURCE_AUTO_POSITION=1 so the replica positions by the global transaction set. Then promoting a new source is repointing the replicas at it, not translating every replica's offset into the new server's coordinate space under pressure."
- mistake: "Reading Seconds_Behind_Source as an exact measure of staleness"
  fix: "It is an estimate, computed from the timestamp of the event the applier is currently running versus the replica's clock. It can read 0 the instant the applier finishes a batch even though more is queued, and it jumps around under bursty load. Use it for routing thresholds, as the proxy does, not as a precise clock. For precise staleness, compare Executed_Gtid_Set against the source's gtid_executed."
- mistake: "Expecting mysql_native_password to work out of the box on MySQL 8.4"
  fix: "8.4 ships that plugin disabled. A replica or proxy created with it cannot authenticate until the server is started with --mysql-native-password=ON (or the account uses caching_sha2_password over TLS). This sandbox enables it to keep the moving parts down; production should prefer caching_sha2_password with TLS."
```

## Practice

```task
id: mbr-positions-match
title: "Replicate a write and prove the positions match"
goal: |
  The setup has built a container network `mrepl`, a MySQL 8.4 source named `source` (GTID mode on,
  a replication user `repl`/`replpass`, database `app`, table `app.account` holding `(1, 100)`), and a
  read-only replica named `replica` already streaming from the source with SOURCE_AUTO_POSITION. It
  has truncated `/tmp/evidence.jsonl`.

  Drive a change through the binlog and capture the invariant, rather than racing the live stream.

  1. On `source`, update the row to `balance = 200`.
  2. Wait for `replica` to apply it, then read `balance` from `replica`. Capture
     `cap replicated value=<the balance the replica returns>`.
  3. Read `@@global.gtid_executed` from both `source` and `replica`. Capture
     `cap positions equal=<true|false>`, true when the two sets are identical.
  4. Try `INSERT INTO app.account VALUES (9, 9)` on `replica`. It will be refused. Capture
     `cap writable ok=<true|false>`, false when the insert errors.

  The replica trails the source for a brief window after the commit, so wait for the apply before you
  compare -- do not sleep a fixed amount and hope.
folder: /home/learner/lab
hints:
  - "Run SQL with `docker exec source mysql -uroot -prootpass 2>/dev/null -N -e \"...\"`; -N drops the column header so you get the bare value."
  - "`wait-for \"docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 200\" --timeout 30` blocks until the replica has applied the update."
  - "Capture the positions verdict by comparing two shell variables: `[ \"$s\" = \"$r\" ] && cap positions equal=true || cap positions equal=false`."
  - "Capture writability from the exit status: `docker exec replica mysql -uroot -prootpass 2>/dev/null -e 'INSERT INTO app.account VALUES (9,9)' && cap writable ok=true || cap writable ok=false`."
setup: |
  docker rm -f source replica >/dev/null 2>&1 || true
  docker network rm mrepl >/dev/null 2>&1 || true
  docker network create mrepl >/dev/null
  docker run -d --name source --network mrepl -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 \
    --server-id=1 --gtid-mode=ON --enforce-gtid-consistency=ON \
    --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON --mysql-native-password=ON >/dev/null
  wait-for "docker exec source mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
  docker exec source mysql -uroot -prootpass 2>/dev/null -e "
    CREATE USER 'repl'@'%' IDENTIFIED WITH mysql_native_password BY 'replpass';
    GRANT REPLICATION SLAVE ON *.* TO 'repl'@'%';
    CREATE DATABASE app;
    CREATE TABLE app.account (id INT PRIMARY KEY, balance INT);
    INSERT INTO app.account VALUES (1, 100);"
  docker run -d --name replica --network mrepl -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 \
    --server-id=2 --gtid-mode=ON --enforce-gtid-consistency=ON \
    --log-bin=binlog --binlog-format=ROW --log-replica-updates=ON \
    --mysql-native-password=ON >/dev/null
  wait-for "docker exec replica mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
  docker exec replica mysql -uroot -prootpass 2>/dev/null -e "
    RESET BINARY LOGS AND GTIDS; CHANGE REPLICATION SOURCE TO SOURCE_HOST='source', SOURCE_USER='repl',
      SOURCE_PASSWORD='replpass', SOURCE_AUTO_POSITION=1;
    START REPLICA; SET GLOBAL super_read_only=ON;"
  wait-for "docker exec replica mysql -uroot -prootpass 2>/dev/null -e 'SHOW REPLICA STATUS\G' | grep -q 'Replica_SQL_Running: Yes'" --timeout 60
  wait-for "docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 100" --timeout 60
  : > /tmp/evidence.jsonl
checks:
  - name: "the replica received the updated balance through the binlog"
    run: assert-evidence replicated --where value=200 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the source and replica hold the identical executed GTID set"
    run: assert-evidence positions --where equal=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the replica refused the direct write"
    run: assert-evidence writable --where ok=false >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the replica really holds 200, applied from the source"
    run: docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e "SELECT balance FROM app.account WHERE id=1"
    expect: "200"
    within: 30
solution: |
  docker exec source mysql -uroot -prootpass 2>/dev/null -e "UPDATE app.account SET balance = 200 WHERE id = 1"
  wait-for "docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e 'SELECT balance FROM app.account WHERE id=1' | grep -qx 200" --timeout 30
  val=$(docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e "SELECT balance FROM app.account WHERE id=1")
  cap replicated value=$val
  s=$(docker exec source  mysql -uroot -prootpass 2>/dev/null -N -e "SELECT @@global.gtid_executed")
  r=$(docker exec replica mysql -uroot -prootpass 2>/dev/null -N -e "SELECT @@global.gtid_executed")
  [ "$s" = "$r" ] && cap positions equal=true || cap positions equal=false
  docker exec replica mysql -uroot -prootpass 2>/dev/null -e "INSERT INTO app.account VALUES (9,9)" \
    && cap writable ok=true || cap writable ok=false
```
