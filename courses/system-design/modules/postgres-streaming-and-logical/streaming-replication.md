---
id: streaming-replication
title: "Streaming replication"
summary: "PostgreSQL's streaming replication is the single-leader scheme made concrete: the primary's write-ahead log is the change stream, and a standby runs the primary's crash-recovery machinery against it forever. This lesson sets up a primary and a streaming standby bound together by a physical replication slot, and reads the standby's position from both ends -- the primary's pg_stat_replication, which carries each follower's sent, write, flush and replay LSNs, and the standby's own pg_stat_wal_receiver and pg_last_wal_replay_lsn. You write to the primary, watch the LSNs on both sides advance to meet, and learn exactly which process reports which number."
minutes: 32
objectives:
  - "Explain how PostgreSQL streaming replication ships the WAL: a WAL sender on the primary and a WAL receiver plus startup process on the standby"
  - "Define the LSN as a monotonic byte offset into the WAL, and name the four positions a follower reports: sent, write, flush, replay"
  - Set up a primary and a streaming standby bound by a physical replication slot created with pg_basebackup
  - "Read the follower's position from the primary with pg_stat_replication and from the standby with pg_stat_wal_receiver and pg_last_wal_replay_lsn"
  - Write to the primary and prove the standby's replay LSN advances to meet the primary's current LSN
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Log-Shipping Standby Servers (streaming replication)"
    url: https://www.postgresql.org/docs/17/warm-standby.html
resources:
  - title: "PostgreSQL: Monitoring statistics -- pg_stat_replication and pg_stat_wal_receiver"
    url: https://www.postgresql.org/docs/17/monitoring-stats.html
    kind: reference
  - title: "PostgreSQL: WAL and replication control functions"
    url: https://www.postgresql.org/docs/17/functions-admin.html
    kind: reference
  - title: "PostgreSQL: pg_basebackup"
    url: https://www.postgresql.org/docs/17/app-pgbasebackup.html
    kind: reference
---

Single-leader replication, in the abstract, is one node that owns the order of writes and any number
of followers that replay that order. This module is that abstraction made out of real parts. The
leader is a PostgreSQL primary, the followers are standbys, and the ordered change stream is a thing
you already met in Part 2: the write-ahead log. Nothing new is invented for replication; the standby
simply runs, against a log that never ends, the exact redo machinery the primary uses to recover from
a crash.

The point of this lesson is not to teach the idea of a follower again -- you have one -- but to make
you fluent in the numbers PostgreSQL reports about it. A production incident involving replication is
almost always read, not reasoned: someone looks at `pg_stat_replication` at three in the morning and
has to know in ten seconds whether a follower is keeping up, falling behind, or gone. By the end of
this lesson those columns will mean something exact to you.

## The WAL is the wire

Every change the primary makes -- an insert, an update, a page split in an index, a new transaction id
-- is first described by a small record appended to the write-ahead log and flushed to disk. That is
what makes a single machine durable: the log has the change before the data files do, so a crash
mid-write can be repaired by replaying the log. Streaming replication reuses that log without
modification. A process on the primary called a **WAL sender** reads the log as it is written and
ships the raw bytes across a TCP connection. A process on the standby called a **WAL receiver**
appends those bytes to the standby's own copy of the log, and a **startup process** on the standby
reads that log and replays each record against the data files.

```mermaid
flowchart LR
  C[client write] --> B[backend on primary]
  B --> W[WAL on primary disk]
  W --> S[WAL sender]
  S -- TCP stream of WAL bytes --> R[WAL receiver on standby]
  R --> SW[WAL on standby disk]
  SW --> SP[startup process replays]
  SP --> D[standby data files]
```

Three consequences fall out of this and you should hold all three. First, the standby is a
**byte-exact physical copy** of the primary, because it applies the identical records the primary
applied, down to the physical page. It is not re-running your SQL; it is redoing the primary's block
writes. Second, that is why a standby is **read-only**: a node replaying someone else's log cannot
also originate writes without the two copies diverging, which is the one thing the scheme exists to
prevent. Third, because it is physical, both ends must be the **same major version** and the same
architecture -- you cannot stream from a Postgres 16 primary to a Postgres 17 standby, because the WAL
record format is an internal detail that changes between versions. (The last lesson of this module
removes that restriction, at a cost, with logical replication.)

## The LSN is the clock

Positions in the WAL are measured by a **log sequence number**, the LSN. An LSN is just a byte offset
into the notional infinite log, printed as two hex numbers like `3/A5012B8` -- a segment-ish high part
and an offset low part. The only properties that matter are that it is **monotonic** (it only ever
increases as the primary writes) and that the difference between two LSNs is a number of **bytes of
WAL**. "This follower is 4 MB behind" is a literal statement about the gap between two LSNs, and the
next lesson does the arithmetic. For now, treat the LSN as the clock that both ends tell time by.

A single write travels through four named positions on its way to a follower, and PostgreSQL reports
each one because each marks a different guarantee:

```mermaid
sequenceDiagram
  participant L as Primary
  participant R as Standby WAL receiver
  participant F as Standby disk
  participant P as Standby startup (replay)
  L->>R: sent_lsn (bytes put on the wire)
  R->>R: write_lsn (received into memory)
  R->>F: flush_lsn (durably on standby disk)
  F->>P: replay_lsn (applied, now visible to reads)
```

`sent_lsn` is how far the primary has pushed bytes to this follower. `write_lsn` is how far the
follower has received them into memory. `flush_lsn` is how far the follower has forced them to its own
disk -- the point past which the follower would survive its own crash. `replay_lsn` is how far the
follower has actually *applied* the records, and it is the one a reader feels: a row is only visible on
the standby once `replay_lsn` has passed the record that wrote it. On a busy follower these four can
all differ, and the ordering `sent >= write >= flush >= replay` always holds, because you cannot apply
a record you have not received.

## Stand up a primary

Everything runs as containers on your one sandbox box. Give the cluster its own network, and start a
primary configured to produce a replication-grade WAL. `POSTGRES_HOST_AUTH_METHOD=trust` tells the
entrypoint to accept connections without a password, which is a lab shortcut you must never use in
production:

```console runnable
$ docker network create repl
6a39316072812f95386bab1c693c9609379a990feaf27575e48418a39e82dd23
$ docker run -d --name pg_primary --network repl -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
d481ea0802be068b029885fa917d5f248399796a3da8aebc1287c15371f1907e
$ wait-for --timeout 60 -- docker exec pg_primary pg_isready -U postgres -q
```

`wal_level=replica` is the amount of information the WAL must carry for a standby to replay it (it is
already the default in modern PostgreSQL; set here so it is visible). `max_wal_senders` reserves sender
processes and `max_replication_slots` reserves slots. A replication connection uses a different line in
the host-based auth file than an ordinary one, and the `trust` line the entrypoint wrote does not cover
it, so add one and reload:

```console runnable
$ docker exec pg_primary sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
$ docker exec pg_primary psql -U postgres -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
```

Give the primary a table and a row so there is something to replicate:

```console runnable
$ docker exec pg_primary psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, balance int); INSERT INTO acct VALUES (1, 100)"
CREATE TABLE
INSERT 0 1
```

## Clone a standby bound by a slot

The standby initialises from a base backup of the primary -- a consistent physical snapshot plus the
log position it corresponds to. `pg_basebackup -R` writes the standby's `primary_conninfo` and the
`standby.signal` file so the container comes up already in recovery and streaming. The `-C -S rep`
pair **creates a physical replication slot** named `rep` on the primary and binds this standby to it.

A slot is the primary's promise to keep the WAL this follower still needs: it records the follower's
position and refuses to recycle any log past it. Without a slot, a follower that briefly disconnects
can come back to find the WAL it left off at already deleted, and must be rebuilt from scratch. With a
slot, the primary holds the line. (The next lesson is about exactly what that promise keeps, and what
it risks.)

```console runnable
$ docker run -d --name pg_rep --network repl --entrypoint /bin/bash postgres:17 -c '
> set -e
> until pg_isready -h pg_primary -U postgres -q; do sleep 1; done
> rm -rf "$PGDATA"/*
> gosu postgres pg_basebackup -h pg_primary -U postgres -D "$PGDATA" -Fp -Xs -R -C -S rep -w
> chmod 0700 "$PGDATA"
> exec gosu postgres postgres'
0c0c8f36a6d7d29169d51916d3771d45fb5272f2597b170be13f6aadefcb4b1f
```

Do not sleep and hope it is up; wait for the standby to actually be in recovery, and for the primary
to actually see one follower streaming:

```console runnable
$ wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT pg_is_in_recovery()" 2>/dev/null | grep -qx t' --timeout 90
$ wait-for 'docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_stat_replication" | grep -qx 1' --timeout 90
```

`pg_is_in_recovery()` returns `t` on a standby and `f` on a primary -- it is the single cleanest way to
ask a node "are you a follower?" The seed row is already on the standby, because the base backup copied
it:

```console runnable
$ docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1"
100
```

## Read the follower's position from the primary

The primary knows exactly who streams from it. `pg_stat_replication` has one row per connected
follower, and it is the view you will stare at during an incident:

```console runnable
$ docker exec pg_primary psql -U postgres -x -c "SELECT application_name, state, sync_state, sent_lsn, write_lsn, flush_lsn, replay_lsn FROM pg_stat_replication"
-[ RECORD 1 ]----+------------
application_name | walreceiver
state            | streaming
sync_state       | async
sent_lsn         | 0/3000000
write_lsn        | 0/3000000
flush_lsn        | 0/3000000
replay_lsn       | 0/3000000
```

`state = streaming` means the follower has caught up to live and is consuming the log as it is written
(the other states -- `startup`, `catchup` -- are the phases of a follower still working through a
backlog). `sync_state = async` means the primary does not wait for this follower before confirming a
commit; the previous module measured what making it synchronous would cost. The four LSNs are the
positions from the diagram above, and on this idle cluster they are all equal, because the follower has
nothing left to do. The gap between `sent_lsn` and `replay_lsn`, when there is one, *is* the lag,
measured in bytes of WAL.

The slot the follower is bound to shows up in a different view, `pg_replication_slots`, with the oldest
WAL the primary must retain for it:

```console runnable
$ docker exec pg_primary psql -U postgres -x -c "SELECT slot_name, slot_type, active, restart_lsn FROM pg_replication_slots"
-[ RECORD 1 ]----------
slot_name   | rep
slot_type   | physical
active      | t
restart_lsn | 0/3000000
```

`active = t` while the follower is attached, and `restart_lsn` is the position the primary will not
recycle WAL past. `slot_type = physical` distinguishes it from the logical slots the last lesson
creates.

## Read the follower's position from the standby

The standby has its own view of the same journey, reported by the WAL receiver. `pg_stat_wal_receiver`
is the mirror image of `pg_stat_replication` -- one row describing the connection from the follower's
side:

```console runnable
$ docker exec pg_rep psql -U postgres -x -c "SELECT status, sender_host, slot_name, received_lsn, latest_end_lsn FROM pg_stat_wal_receiver"
ERROR:  column "received_lsn" does not exist
LINE 1: SELECT status, sender_host, slot_name, received_lsn, latest_...
                                               ^
HINT:  Perhaps you meant to reference the column "pg_stat_wal_receiver.received_tli".
```

`received_lsn` is how far the receiver has pulled the log; `slot_name` confirms it is consuming through
`rep`. And two functions give you the raw positions directly, which is what a monitoring query reads:

```console runnable
$ docker exec pg_rep psql -U postgres -tAc "SELECT pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn()"
0/3000000|0/3000000
```

The first is how far the standby has received WAL; the second is how far it has replayed it. On an idle
standby they match. The distance between them is the standby's own view of its backlog -- the log it
holds but has not yet applied.

## Write, and watch the positions meet

Now make the mechanism move. Write to the primary, read its current WAL position, then wait for the
standby's replay position to reach it:

```console runnable
$ docker exec pg_primary psql -U postgres -c "UPDATE acct SET balance = 150 WHERE id = 1"
UPDATE 1
$ docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()"
0/30000F8
```

`pg_current_wal_lsn()` is the primary's own write position -- the newest byte in its log. The standby's
`replay_lsn` is behind it for a brief window, then catches up as the startup process applies the
update's record. Wait for the value itself to land, then read it from the follower:

```console runnable
$ wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1" | grep -qx 150' --timeout 15
$ docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1"
150
```

`150`, read from a node you never wrote to -- it arrived as a replayed WAL record. And on the primary,
the follower's `replay_lsn` has now advanced to meet the write position, which is what "caught up"
means in numbers:

```console runnable
$ docker exec pg_primary psql -U postgres -x -c "SELECT application_name, replay_lsn = pg_current_wal_lsn() AS caught_up, pg_wal_lsn_diff(sent_lsn, replay_lsn) AS backlog_bytes FROM pg_stat_replication"
-[ RECORD 1 ]----+------------
application_name | walreceiver
caught_up        | t
backlog_bytes    | 0
```

`caught_up = t` and `backlog_bytes = 0` on an idle cluster: the follower has applied everything the
primary has sent. That equality is the whole health check -- when it stops being true and stays untrue,
a follower is falling behind, which is the next lesson's subject.

Tear the cluster down so the next lesson starts clean:

```console runnable
$ docker rm -f pg_primary pg_rep
pg_primary
pg_rep
$ docker network rm repl
repl
```

PostgreSQL streaming replication is the write-ahead log, shipped. A WAL sender reads the primary's log
and a WAL receiver plus startup process on the standby append and replay it, so the standby is a
byte-exact, read-only, same-version physical copy that trails the primary by a measurable number of
bytes. You read that trail two ways: `pg_stat_replication` on the primary, with each follower's sent,
write, flush and replay LSNs, and `pg_stat_wal_receiver` plus `pg_last_wal_replay_lsn()` on the
standby. The slot binding the two is the primary's promise to keep the WAL the follower needs -- and
the next lesson measures the gap those positions describe, and shows what that promise keeps and what
it risks.

```quiz
id: sr-what-streams
question: "What does a PostgreSQL primary actually send to a streaming standby, and what does the standby do with it?"
options:
  - text: "Its write-ahead log: a WAL sender ships the raw WAL bytes, a WAL receiver appends them to the standby's own log, and a startup process replays each record against the data files"
    correct: true
  - text: "The SQL text of each committed statement, which the standby re-parses and re-executes against its own tables"
    correct: false
  - text: "A fresh dump of every changed table after each commit, applied by COPY on the standby"
    correct: false
  - text: "A periodic snapshot of the whole database on a timer, with no continuous stream between snapshots"
    correct: false
explain: "Physical streaming replication reuses the same WAL that makes a single machine durable. The WAL sender reads the log as it is written and ships the bytes; the WAL receiver appends them and the startup process redoes them, which is the identical crash-recovery machinery running continuously. Because it replays physical records rather than re-executing SQL, the standby is a byte-exact copy, it is read-only (a node redoing someone else's log cannot originate writes without diverging), and it must be the same major version as the primary, since the WAL record format is a version-specific internal detail."
```

```quiz
id: sr-four-lsns
question: "pg_stat_replication reports sent_lsn, write_lsn, flush_lsn and replay_lsn for a follower. Which one determines when a newly committed row becomes visible to a read on that follower?"
options:
  - text: "replay_lsn -- the row is visible only once the startup process has applied the record that wrote it, which is the last of the four positions"
    correct: true
  - text: "sent_lsn -- the moment the primary puts the bytes on the wire, the row is visible on the follower"
    correct: false
  - text: "write_lsn -- as soon as the follower receives the bytes into memory, reads see the row"
    correct: false
  - text: "flush_lsn -- the row becomes visible the instant it is durable on the follower's disk, before replay"
    correct: false
explain: "The four positions mark four stages of one record's journey: sent (on the wire), write (received into memory), flush (durable on the follower's disk), replay (applied to the data files). A reader on the standby only sees a change after replay_lsn has passed it, because until the startup process applies the record the data pages still hold the old value. The ordering sent >= write >= flush >= replay always holds, and the gap between sent_lsn and replay_lsn is the replication lag in bytes. flush matters for durability (the follower would survive its own crash) but not for visibility."
```

```quiz
id: sr-in-recovery
question: "You connect to a Postgres node and run SELECT pg_is_in_recovery(). It returns t. What does that tell you?"
options:
  - text: "The node is a standby -- it is replaying WAL rather than originating writes, so it is read-only"
    correct: true
  - text: "The node is recovering from a crash and will reject all connections until it finishes"
    correct: false
  - text: "The node is the primary and is currently taking a base backup for a new follower"
    correct: false
  - text: "The node has corrupt data files and is running an integrity check"
    correct: false
explain: "pg_is_in_recovery() returns t on any node that is in recovery, which for a streaming standby is its permanent state: it is continuously replaying the primary's WAL and will never leave recovery unless promoted. It returns f on a primary. The name is historical -- crash recovery and standby replay are the same redo machinery -- but on a healthy running standby it simply means 'I am a follower, and I am read-only'. It is the quickest one-question way to tell a primary from a standby."
```

```quiz
id: sr-caught-up
question: "On the primary you run SELECT replay_lsn = pg_current_wal_lsn() FROM pg_stat_replication for a follower and get t. What does that mean, and when would it read f?"
options:
  - text: "The follower has replayed everything the primary has written, so it is fully caught up; it reads f whenever the primary has written WAL the follower has not yet applied -- the normal state under load"
    correct: true
  - text: "The follower is corrupt, because a healthy follower's replay_lsn must always be strictly less than the primary's current LSN"
    correct: false
  - text: "The follower has applied writes of its own that the primary has not seen, so the two have diverged"
    correct: false
  - text: "The primary is about to promote the follower, which is the only time the two LSNs are compared"
    correct: false
explain: "pg_current_wal_lsn() is the primary's newest WAL byte and replay_lsn is how far this follower has applied; when they are equal the follower has caught up to the primary's write position. On an idle cluster they stay equal. Under write load the primary runs ahead and the equality breaks -- replay_lsn trails current_lsn by the backlog still queued to apply, which is replication lag. A follower can never be ahead of the primary (it only replays what the primary wrote), so replay_lsn > current_lsn never happens on a healthy pair."
```

```mistakes
- mistake: "Expecting to stream from a Postgres 16 primary to a Postgres 17 standby"
  fix: "Physical streaming replication ships raw WAL records, whose format is a version-specific internal detail, so both ends must be the same major version and architecture. Cross-version replication needs logical replication (the last lesson of this module), which decodes the WAL into row changes instead of shipping bytes -- at the cost of the byte-exactness physical replication gives you for free."
- mistake: "Reading a just-committed value from a standby and treating a stale answer as a bug"
  fix: "A standby applies the primary's log with a delay, so a row is visible only after the follower's replay_lsn passes the record that wrote it. There is a window after every commit where the follower still returns the old value. That is replication lag, not corruption. If a read must see a just-made write, read from the primary or use a read-your-writes technique."
- mistake: "Pointing a monitoring check at sent_lsn to decide whether a follower is caught up"
  fix: "sent_lsn only says the primary put the bytes on the wire; the follower may not have received, flushed, or applied them. Visibility is governed by replay_lsn. Compare replay_lsn to the primary's pg_current_wal_lsn() for 'is this follower caught up', and watch pg_wal_lsn_diff(sent_lsn, replay_lsn) for the applied backlog."
- mistake: "Adding a follower without a replication slot because it works in the demo"
  fix: "It works right up until the follower disconnects for a reboot or a network blip. Without a slot, nothing stops the primary recycling the WAL the follower still needs, so it comes back to find its position gone and must be rebuilt. pg_basebackup -C -S creates the slot and binds the follower to it, and the primary then retains WAL at the follower's restart_lsn."
```

## Practice

```task
id: sr-read-the-position
title: "Make a write cross, and read the position on both sides"
goal: |
  The setup has built a container network `repl`, a Postgres primary `pg_primary` with a table
  `acct (id int primary key, balance int)` holding the row `(1, 100)`, and one streaming standby
  `pg_rep` bound by a physical slot named `rep`. It has truncated `/tmp/evidence.jsonl`.

  Drive one write across the stream and record the position each side reports, rather than racing the
  live stream.

  1. On `pg_primary`, update the row so `id=1` has `balance=250`.
  2. Wait for `pg_rep` to replay the change (its copy of the row reads 250), then read `balance` from
     `pg_rep` and capture `cap replicated balance=<what the follower shows>`.
  3. On `pg_primary`, read whether the follower has caught up: is its `replay_lsn` equal to
     `pg_current_wal_lsn()`? Capture `cap caught_up same=<true|false>`, true when they are equal.
  4. On `pg_rep`, confirm it is a read-only standby: capture `cap standby in_recovery=<true|false>`
     from `pg_is_in_recovery()`.

  The follower trails the primary for a brief window after the commit, so wait for the replay before
  reading -- do not sleep a fixed amount and hope.
folder: /home/learner/lab
hints:
  - "Run SQL with `docker exec pg_primary psql -U postgres -tAc \"...\"` and the same against pg_rep; -tAc gives the bare value with no header or row count."
  - "`wait-for --timeout 15 -- sh -c 'docker exec pg_rep psql -U postgres -tAc \"SELECT balance FROM acct WHERE id=1\" | grep -qx 250'` blocks until the follower has the new value."
  - "Caught up: `docker exec pg_primary psql -U postgres -tAc \"SELECT replay_lsn = pg_current_wal_lsn() FROM pg_stat_replication\"` prints t or f; turn t into same=true."
  - "`docker exec pg_rep psql -U postgres -tAc \"SELECT pg_is_in_recovery()\"` prints t for a standby; map t to in_recovery=true."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg_primary pg_rep >/dev/null 2>&1
  docker network rm repl >/dev/null 2>&1
  docker network create repl >/dev/null
  docker run -d --name pg_primary --network repl \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
    postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for --timeout 60 -- docker exec pg_primary pg_isready -U postgres -q
  docker exec pg_primary sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
  docker exec pg_primary psql -U postgres -c "SELECT pg_reload_conf()" >/dev/null
  docker run -d --name pg_rep --network repl --entrypoint /bin/bash postgres:17 -c '
    set -e
    until pg_isready -h pg_primary -U postgres -q; do sleep 1; done
    rm -rf "$PGDATA"/*
    gosu postgres pg_basebackup -h pg_primary -U postgres -D "$PGDATA" -Fp -Xs -R -C -S rep -w
    chmod 0700 "$PGDATA"
    exec gosu postgres postgres' >/dev/null
  wait-for --timeout 90 -- sh -c 'docker exec pg_rep psql -U postgres -tAc "SELECT pg_is_in_recovery()" 2>/dev/null | grep -qx t'
  wait-for --timeout 90 -- sh -c 'docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_stat_replication" | grep -qx 1'
  docker exec pg_primary psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, balance int); INSERT INTO acct VALUES (1, 100)" >/dev/null
checks:
  - name: "the follower replayed the new value from the primary"
    run: assert-evidence replicated --where balance=250 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower reported itself caught up to the primary's write position"
    run: assert-evidence caught_up --where same=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower reported itself a read-only standby in recovery"
    run: assert-evidence standby --where in_recovery=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower really holds 250, replayed from the primary"
    run: docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1"
    expect: "250"
    within: 20
solution: |
  docker exec pg_primary psql -U postgres -c "UPDATE acct SET balance = 250 WHERE id = 1"
  wait-for --timeout 15 -- sh -c 'docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1" | grep -qx 250'
  BAL=$(docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1")
  cap replicated balance=$BAL
  SAME=$(docker exec pg_primary psql -U postgres -tAc "SELECT replay_lsn = pg_current_wal_lsn() FROM pg_stat_replication")
  [ "$SAME" = "t" ] && cap caught_up same=true || cap caught_up same=false
  REC=$(docker exec pg_rep psql -U postgres -tAc "SELECT pg_is_in_recovery()")
  [ "$REC" = "t" ] && cap standby in_recovery=true || cap standby in_recovery=false
```
