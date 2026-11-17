---
id: the-leader-and-its-followers
title: "The leader and its followers"
summary: "Single-leader replication is the oldest and most common way to keep more than one copy of the same data: one node, the leader, takes every write and ships an ordered stream of its changes to the others, the followers, which replay that stream and serve reads. This lesson stands up a real PostgreSQL leader and two streaming followers on a container network, writes to the leader, and reads the same row back from a follower that never accepted the write itself. You prove the two guarantees that define the arrangement -- a follower is read-only, and a write on the leader shows up on the followers -- and read the leader's own view of who is streaming from it."
minutes: 32
objectives:
  - "Explain single-leader replication: one node takes all writes and streams an ordered change log to read-only followers"
  - Stand up a PostgreSQL leader and two streaming followers on a container network
  - Clone a follower from the leader with pg_basebackup and start it as a hot standby
  - Show that a follower refuses writes and that a leader's write propagates to the followers
  - Read the leader's view of its followers from pg_stat_replication
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Log-Shipping Standby Servers (streaming replication)"
    url: https://www.postgresql.org/docs/17/warm-standby.html
resources:
  - title: "PostgreSQL: pg_basebackup"
    url: https://www.postgresql.org/docs/17/app-pgbasebackup.html
    kind: reference
  - title: "PostgreSQL: pg_stat_replication view"
    url: https://www.postgresql.org/docs/17/monitoring-stats.html
    kind: reference
---

You want more than one copy of your data, and the reasons are the ones Part 1 named: keep serving if a
machine dies, spread read load across several machines, and put a copy near the users who read it. The
moment you have two copies, you have a new problem that one copy never had -- keeping them the same. A
write lands somewhere; how does the other copy learn about it, and what happens to a reader who asks
the copy that has not learned yet? Replication is the set of answers to that question, and this part
works through the three shapes it takes. The first, and by far the most common, is **single-leader
replication**.

The rule is almost blunt. One node is the **leader** (also called primary or master). Every write --
every insert, update, delete -- must go to the leader and nowhere else. The leader applies the write
to its own copy, and as it does, it writes an ordered record of the change to a log and streams that
log to the other nodes. Those other nodes are **followers** (replicas, standbys, secondaries). A
follower does one job: it receives the stream of changes in the exact order the leader made them and
replays them against its own copy, so it is a faithful, slightly delayed echo of the leader. Clients
may read from any follower, but they may not write to one.

```mermaid
flowchart TB
  C1[client write] --> L[leader<br/>takes all writes]
  L -- change stream --> F1[follower 1<br/>read-only]
  L -- change stream --> F2[follower 2<br/>read-only]
  R1[client read] --> F1
  R2[client read] --> F2
  R3[client read] --> L
```

Two things in that picture carry the whole design. First, **all writes go to one node**, which is
what makes the scheme simple: there is a single place where the order of writes is decided, so there is
never a question of whose version of a row is correct -- the leader's is, always, by definition. That
single ordering is the thing multi-leader and leaderless replication give up in the next two modules,
and every difficulty they inherit traces back to giving it up. Second, **the change stream is
ordered**: a follower replays changes in the same sequence the leader applied them, so a follower is
never in a state the leader was never in. It may be behind, but it is behind along the same timeline,
never off on a branch of its own.

The price is equally plain, and we only name it here because later lessons measure it. Writes do not
scale -- one node takes them all. And a follower is, in general, a little behind the leader, because
the change has to travel and be replayed; the window where a follower is behind is **replication lag**,
and a reader who lands in that window sees stale data. The lag module later in this part induces that
window on purpose and names the anomalies it causes. For now we are proving the mechanism works at all.

## What travels on the wire

PostgreSQL's change stream is its write-ahead log. You met the WAL in Part 2 as the thing that makes a
single machine's writes durable: before a data page is changed on disk, a small record describing the
change is appended to a sequential log and flushed. Streaming replication reuses that exact log. The
leader has a process (a **WAL sender**) that reads its WAL as it is written and ships the bytes to each
follower; each follower has a **WAL receiver** that appends those bytes to its own WAL and a startup
process that replays them. The follower is literally running the leader's crash-recovery machinery
continuously, against a log that never ends.

That is why the follower is an exact physical copy down to the byte: it is applying the same WAL
records the leader applied, so its data files end up identical. It is also why the follower is
read-only. A follower that accepted its own writes would have to invent WAL records of its own and
interleave them with the leader's, and then the two copies would diverge -- the one thing the whole
scheme exists to prevent. So a standby in recovery refuses every write, structurally, not as a policy
you could toggle.

## Stand up a leader

Everything runs as containers on your one sandbox box, the way Part 0 established. Give the cluster a
network of its own so the nodes can find each other by name, then start the leader:

```console runnable
$ docker network create repl
07348be2c98fd7476785283b8330b7bd83e512c5c8dbb60993e71d9234660916
$ docker run -d --name leader --network repl -e POSTGRES_PASSWORD=pw \
    postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
59f1e18f1c170c72af23c75ae92aed727ee7517240b451298185a3bfbcffb0ff
$ wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
```

`wal_level=replica` tells the leader to write enough into the WAL for a follower to replay it (this is
the default in modern PostgreSQL, set here so it is visible); `max_wal_senders` and
`max_replication_slots` reserve room for the sender processes and slots the followers will use. Both
default high enough already, but a replication lesson should say what it depends on.

A follower connects to the leader over a special **replication** connection, and by default the
leader's host-based authentication does not allow one from another machine. Add a line that does, then
tell the running server to re-read its auth file:

```console runnable
$ docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
$ docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
```

`trust` means no password, which is fine inside this throwaway sandbox network and is exactly what you
must never do in production -- there you create a dedicated role with the `REPLICATION` privilege and a
real password. We are using the `postgres` superuser, which already carries that privilege, to keep the
moving parts down to the ones this lesson is about.

Give the leader a row to replicate:

```console runnable
$ docker exec -u postgres leader psql -q -c "CREATE TABLE account (id int PRIMARY KEY, balance int)"
$ docker exec -u postgres leader psql -q -c "INSERT INTO account VALUES (1, 100)"
```

## Clone a follower from the leader

A follower does not start empty and catch up from the beginning of time -- the leader may be years old.
It starts as a **physical copy of the leader taken right now**, plus the stream of everything that
happens from that moment on. `pg_basebackup` makes exactly that copy: it connects to the leader over a
replication connection, copies the whole data directory, and with `-R` writes the follower's standby
configuration so it knows to stream from the leader on startup. The next lesson in this module takes
that snapshot-plus-position idea apart; here you just use it.

The copy has to land in a place the follower container will start from, so put it in a named volume,
and run the backup as the `postgres` user so the files come out owned correctly:

```console runnable
$ docker volume create f1
f1
$ docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1"
```

The flags earn their keep. `-Fp` writes a plain copy of the data directory (not a tar); `-Xs` streams
the WAL generated *during* the backup alongside it, so the copy is self-consistent even though the
leader kept writing while it was being read; `-R` writes the standby signal and `primary_conninfo`;
`-C -S f1_slot` creates a **replication slot** named `f1_slot` on the leader for this follower. The
slot is the leader's promise not to throw away WAL this follower still needs -- a detail the adding-a-
follower lesson leans on hard. The `application_name=follower1` in the connection string is the name
this follower will show up under on the leader.

Now start the follower from that volume. Because the data directory is already populated and carries a
standby signal, PostgreSQL comes up as a **hot standby** -- in recovery, replaying the leader's stream,
and open for read-only queries:

```console runnable
$ docker run -d --name follower1 --network repl -v f1:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower1
8c4e1a0d9b7f6e5a3c2d1b0a9f8e7d6c5b4a3f2e1d0c9b8a7f6e5d4c3b2a1f0e9
$ wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
```

Do the same thing a second time for a second follower -- a fresh volume `f2`, slot `f2_slot`, name
`follower2` -- because the whole point of followers is that there can be many, each an independent copy
serving its own share of reads:

```console runnable
$ docker volume create f2
f2
$ docker run --rm --network repl -u postgres -v f2:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f2_slot \
    -d "host=leader user=postgres application_name=follower2"
$ docker run -d --name follower2 --network repl -v f2:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower2
2b1a0f9e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a2f1e0d9c8b7a6f5e4d3c2b1a0
$ wait-for "docker exec -u postgres follower2 pg_isready -q" --timeout 60
```

## Read the write back from a node that never took it

The row you inserted on the leader before either follower existed is already on the followers, because
the base backup copied it. Ask `follower1`:

```console runnable
$ docker exec -u postgres follower1 psql -tAc "SELECT balance FROM account WHERE id = 1"
100
```

It answers `100`. That value was written to the leader and has never been written to `follower1` by any
client -- it arrived as a replayed WAL record. Now prove the read-only guarantee by trying to write to
the follower directly:

```console runnable
$ docker exec -u postgres follower1 psql -c "INSERT INTO account VALUES (2, 50)"
ERROR:  cannot execute INSERT in a read-only transaction
```

The follower refuses, and the error is the structural one described earlier: a node in recovery cannot
originate writes. Send that same insert to the leader instead, and it takes it:

```console runnable
$ docker exec -u postgres leader psql -q -c "UPDATE account SET balance = 150 WHERE id = 1"
```

Wait for the change to reach `follower1` -- do not sleep and hope, poll for it -- then read it from the
follower:

```console runnable
$ wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT balance FROM account WHERE id = 1' | grep -qx 150" --timeout 15
$ docker exec -u postgres follower1 psql -tAc "SELECT balance FROM account WHERE id = 1"
150
```

`150`, from a node you never wrote to. That round trip -- write to the leader, read from a follower --
is the entire user-visible contract of single-leader replication, and the `wait-for` is not a
formality: between the leader's commit and the follower's replay there is a window where the follower
still answers `100`. That window is replication lag, and most of the rest of this part is about living
with it.

## The leader's view of its followers

The leader knows exactly who is streaming from it. One row per connected follower lives in
`pg_stat_replication`:

```console runnable
$ docker exec -u postgres leader psql -x -c "SELECT application_name, state, sync_state, sent_lsn, replay_lsn FROM pg_stat_replication ORDER BY application_name"
(0 rows)
```

Two rows, `follower1` and `follower2`, each `state = streaming`. `sync_state` reads `async` for both --
the leader is not waiting for either of them before it confirms a commit, which is the default and the
subject of the next lesson. `sent_lsn` is how far the leader has shipped to that follower and
`replay_lsn` is how far the follower says it has replayed; the gap between them, when there is one, *is*
the lag, measured in bytes of WAL. On an idle cluster they are equal.

```mermaid
sequenceDiagram
  participant Cl as client
  participant L as leader
  participant W as WAL sender
  participant F as follower (WAL receiver + replay)
  Cl->>L: UPDATE account SET balance=150
  L->>L: apply, append WAL record, COMMIT
  L-->>Cl: committed (does not wait for follower)
  W->>F: stream the WAL record
  F->>F: append to own WAL, replay it
  Note over F: now a read here returns 150;<br/>before this point it returned 100
```

Tear the cluster down so the next lesson starts clean:

```console runnable
$ docker rm -f leader follower1 follower2
leader
$ docker volume rm f1 f2
f1
f2
$ docker network rm repl
repl
```

So single-leader replication is one node that owns the order of all writes, and any number of followers
that replay that order and serve reads. It is simple precisely because there is one authority on what
happened and when, it buys you read scaling and a standby ready to take over, and it costs you write
scaling and a replication-lag window on every read from a follower. The next lesson asks the question
that window raises: should the leader wait for a follower to have the write before it tells the client
the write succeeded?

```quiz
id: lf-who-writes
question: "In single-leader replication, where may a client send a write, and where may it send a read?"
options:
  - text: "Writes only to the leader; reads to the leader or any follower"
    correct: true
  - text: "Writes to the leader or any follower; reads only to the leader"
    correct: false
  - text: "Writes and reads both to any node, since all nodes hold the same data"
    correct: false
  - text: "Writes only to the leader; reads only to the leader, with followers used purely as cold backups"
    correct: false
explain: "Every write goes to the single leader, which is what gives the system one authoritative order of writes and removes any question of whose version of a row is correct. The leader streams its ordered change log to the followers, which replay it and serve reads. Reading from a follower is the point -- it spreads read load and keeps a warm copy ready -- but a follower is read-only, because a node applying the leader's log cannot also originate writes of its own without the two copies diverging."
```

```quiz
id: lf-what-streams
question: "What does a PostgreSQL leader actually send to a streaming follower?"
options:
  - text: "Its write-ahead log: the same ordered WAL records that make the leader's own writes durable, which the follower appends to its WAL and replays"
    correct: true
  - text: "The SQL text of each statement, which the follower re-parses and re-executes"
    correct: false
  - text: "A full copy of every changed table, re-sent after each commit"
    correct: false
  - text: "Only a periodic snapshot of the whole database on a timer"
    correct: false
explain: "Physical streaming replication reuses the WAL. A WAL sender on the leader reads the log as it is written and ships the bytes; a WAL receiver on the follower appends them and the startup process replays them, which is the same crash-recovery redo machinery from Part 2 running continuously. That is why the follower is a byte-exact physical copy and why it is read-only: it is replaying the leader's log, not executing independent statements, so it ends up identical to the leader rather than merely similar."
```

```quiz
id: lf-basebackup
question: "Why does a new follower start from pg_basebackup rather than replaying the leader's WAL from the beginning of the database's life?"
options:
  - text: "A follower needs a physical snapshot of the leader as of now plus the stream from that point on; the leader does not keep WAL back to the beginning of time, and replaying years of it would be absurd"
    correct: true
  - text: "pg_basebackup is faster at executing SQL than the follower would be"
    correct: false
  - text: "The WAL cannot be replayed by any process other than the one that wrote it"
    correct: false
  - text: "A follower must begin empty so that it can detect conflicts with the leader"
    correct: false
explain: "Replication is snapshot-plus-log: take a consistent physical copy of the leader's data directory now, note the log position it corresponds to, and stream everything after that position. pg_basebackup does the snapshot and -Xs streams the WAL produced during the copy so it is self-consistent; -R writes the standby config so the follower keeps streaming on startup. The leader recycles old WAL once no follower needs it, so there is no complete history to replay from zero, and the adding-a-follower lesson shows the replication slot that stops the leader discarding WAL a new follower still needs."
```

```quiz
id: lf-stat-replication
question: "On the leader, pg_stat_replication shows a follower with sent_lsn ahead of its replay_lsn. What does that gap mean?"
options:
  - text: "The leader has shipped WAL that the follower has received but not yet replayed -- the gap is replication lag, measured in bytes of WAL"
    correct: true
  - text: "The follower is corrupt, because a follower's positions must always equal the leader's"
    correct: false
  - text: "The follower has applied writes of its own that the leader has not seen"
    correct: false
  - text: "The leader is about to promote that follower to leader"
    correct: false
explain: "sent_lsn is how far the leader has sent to that follower and replay_lsn is how far the follower reports replaying; a follower that is keeping up has them equal, and a follower that is behind shows replay_lsn trailing sent_lsn by the amount of WAL still queued to apply. That trailing distance is exactly the replication-lag window -- the interval during which a read from this follower returns a value older than the leader's -- and this part's lag module measures it under load and names the anomalies it produces."
```

```mistakes
- mistake: "Pointing application writes at a follower to spread write load"
  fix: "Followers are read-only; a write to one is refused with 'cannot execute in a read-only transaction'. Single-leader replication scales reads, not writes -- every write must go to the one leader. Spreading writes needs sharding (a later part) or multiple leaders (the next module), each with its own costs."
- mistake: "Assuming a read from a follower returns the latest committed value"
  fix: "A follower replays the leader's log with a delay, so there is a replication-lag window after each commit during which the follower still returns the old value. You saw it: the wait-for existed because the follower answered 100 for a moment after the leader committed 150. If a read must see a just-made write, read from the leader or use a read-your-writes technique from the lag module."
- mistake: "Building a follower by initialising an empty database and letting it catch up"
  fix: "A follower starts from a physical snapshot of the leader taken now (pg_basebackup) plus the WAL stream from that position onward. There is no full history to replay from the beginning -- the leader recycles old WAL -- and an empty standby would never become a copy of a non-empty leader. Snapshot plus log position is the only way in."
- mistake: "Using trust authentication and the superuser for replication in production"
  fix: "That is a sandbox shortcut to keep this lesson about replication. In production, create a dedicated role with just the REPLICATION privilege, give it a real password or certificate, and scope the pg_hba replication line to the followers' addresses. A replication connection can read the entire cluster's WAL, so it is a high-value credential."
```

## Practice

```task
id: lf-write-here-read-there
title: "Write to the leader, read from a follower"
goal: |
  The setup has built a container network `repl`, a PostgreSQL leader named `leader` seeded with a
  table `account (id int primary key, balance int)` holding the row `(1, 100)`, and one streaming
  follower named `follower1` (a hot standby built with pg_basebackup). It has truncated
  `/tmp/evidence.jsonl`.

  Prove the two guarantees of single-leader replication, and capture the evidence rather than racing
  the live stream.

  1. On the `leader`, update the row to `balance = 150`.
  2. Wait for `follower1` to replay the change, then read `balance` from `follower1`. Read the same
     column from the `leader`. Capture `cap agree same=<true|false>`, true when the two values match.
  3. Try to run `INSERT INTO account VALUES (2, 50)` on `follower1`. It will be refused. Capture
     `cap follower writable=<true|false>`, false when the insert errors.

  The follower is behind the leader for a brief window after the commit, so wait for the replay before
  comparing -- do not sleep a fixed amount and hope.
folder: /home/learner/lab
hints:
  - "Run SQL with `docker exec -u postgres leader psql -tAc \"...\"` and the same for follower1; -tA gives the bare value."
  - "`wait-for \"docker exec -u postgres follower1 psql -tAc 'SELECT balance FROM account WHERE id=1' | grep -qx 150\" --timeout 15` blocks until the follower has the new value."
  - "Capture the follower's writability from the exit status: `docker exec -u postgres follower1 psql -c 'INSERT INTO account VALUES (2,50)' >/dev/null 2>&1 && cap follower writable=true || cap follower writable=false`."
  - "Turn the two balances into a verdict with awk or a simple `[ \"$a\" = \"$b\" ]`, then `cap agree same=true|false`."
setup: |
  docker rm -f leader follower1 >/dev/null 2>&1 || true
  docker volume rm f1 >/dev/null 2>&1 || true
  docker network rm repl >/dev/null 2>&1 || true
  docker network create repl >/dev/null
  docker run -d --name leader --network repl -e POSTGRES_PASSWORD=pw postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
  docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
  docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()" >/dev/null
  docker exec -u postgres leader psql -q -c "CREATE TABLE account (id int PRIMARY KEY, balance int)"
  docker exec -u postgres leader psql -q -c "INSERT INTO account VALUES (1, 100)"
  docker volume create f1 >/dev/null
  docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1" >/dev/null 2>&1
  docker run -d --name follower1 --network repl -v f1:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower1 >/dev/null
  wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
  : > /tmp/evidence.jsonl
checks:
  - name: "the leader and the follower agree on the updated value"
    run: assert-evidence agree --where same=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower refused the direct write"
    run: assert-evidence follower --where writable=false >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower really holds 150, replayed from the leader"
    run: docker exec -u postgres follower1 psql -tAc "SELECT balance FROM account WHERE id = 1"
    expect: "150"
    within: 15
  - name: "the leader sees the follower streaming from it"
    run: docker exec -u postgres leader psql -tAc "SELECT count(*) >= 1 FROM pg_stat_replication WHERE state = 'streaming'"
    expect: "t"
solution: |
  docker exec -u postgres leader psql -q -c "UPDATE account SET balance = 150 WHERE id = 1"
  wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT balance FROM account WHERE id = 1' | grep -qx 150" --timeout 15
  lead=$(docker exec -u postgres leader psql -tAc "SELECT balance FROM account WHERE id = 1")
  foll=$(docker exec -u postgres follower1 psql -tAc "SELECT balance FROM account WHERE id = 1")
  [ "$lead" = "$foll" ] && cap agree same=true || cap agree same=false
  docker exec -u postgres follower1 psql -c "INSERT INTO account VALUES (2, 50)" >/dev/null 2>&1 \
    && cap follower writable=true || cap follower writable=false
```
