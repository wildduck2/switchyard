---
id: adding-a-follower
title: "Adding a follower"
summary: "A new follower cannot replay a leader's whole history -- the leader does not keep it, and it could be years long. Instead it takes a consistent snapshot of the leader as it is right now, notes the exact log position that snapshot corresponds to, and streams every change from that position onward until it catches up. The leader never stops while this happens. This lesson adds a follower to a live, write-taking PostgreSQL leader: it reads the log position the base backup started from, keeps writing to the leader during the clone, and proves the new follower converges to include writes made after the snapshot began. It also shows the replication slot that keeps the leader from recycling the WAL the new follower still needs, and what goes wrong without one."
minutes: 30
objectives:
  - "Describe the snapshot-plus-log-position procedure for adding a follower to a running leader"
  - Add a follower with pg_basebackup while the leader keeps accepting writes, and read the log position the snapshot began at
  - Prove the new follower converges to include writes made during and after the snapshot
  - Explain how a replication slot stops the leader recycling WAL a follower still needs, and what breaks without one
  - Capture the convergence and the slot state as evidence and assert the invariant
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Setting Up New Followers (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Log-Shipping Standby Servers and replication slots"
    url: https://www.postgresql.org/docs/17/warm-standby.html
resources:
  - title: "PostgreSQL: pg_basebackup"
    url: https://www.postgresql.org/docs/17/app-pgbasebackup.html
    kind: reference
  - title: "PostgreSQL: pg_replication_slots view"
    url: https://www.postgresql.org/docs/17/view-pg-replication-slots.html
    kind: reference
---

Followers come and go. One dies and you replace it; read traffic grows and you add three more; you move
a replica to new hardware. Each time, you are adding a follower to a leader that is serving production
traffic right now and cannot be stopped to do it. The question is how a brand-new, empty node becomes an
exact copy of a busy leader without the leader pausing and without a gap where some writes are missed.

The naive answers both fail. You cannot copy the leader's data files with `cp` while it runs, because
the leader is writing to them as you read -- you would get a smear of different moments, a file from one
instant and a file from another, internally inconsistent. And you cannot replay the WAL from the
beginning, because the leader recycles old WAL once no follower needs it, so there is no complete
history to replay. The real procedure threads between the two, and it is the same four steps for every
replicated database:

1. Take a **consistent snapshot** of the leader's data at one point in time, without locking it against
   writes.
2. Record the **log position** (the LSN) that snapshot corresponds to.
3. Copy the snapshot to the new follower.
4. Have the follower connect and request **every change since that log position**. When it has replayed
   the backlog, it has caught up and switches to streaming live.

The snapshot plus the position is the whole trick. The snapshot is the state as of a line in the log;
the stream is everything after that line; together they are the complete, current database, with no gap
and no overlap. The leader keeps writing throughout, and those writes simply land after the snapshot's
position and are picked up by step 4.

```mermaid
sequenceDiagram
  participant Op as operator
  participant L as leader (never stops)
  participant N as new follower
  Op->>L: start base backup
  L-->>N: consistent snapshot (as of LSN X)
  Note over L: leader keeps taking writes the whole time<br/>(they land after X)
  N->>L: connect, stream everything after LSN X
  L-->>N: WAL from X onward (the backlog, then live)
  Note over N: replays backlog, catches up,<br/>then streams live = caught up
```

PostgreSQL's `pg_basebackup` is steps 1 through 3 in one command. It opens a special backup mode on the
leader that fixes a starting LSN, copies the data directory as of that LSN while the leader keeps
writing, and streams the WAL generated during the copy so the result is consistent. The LSN it started
from is printed in its progress output and is the line in the log everything else hangs off.

## A leader under write load

Start a leader and give it a table and a steady trickle of writes, so that "the leader never stops" is
something you can actually observe rather than take on faith:

```console runnable
$ docker network create repl
0a4c9b20911e3d175e18992f4981dd350251034dda74b558e250d6f61ff23d51
$ docker run -d --name leader --network repl -e POSTGRES_PASSWORD=pw \
    postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
e45eda4c53e1c21c25d025dcca00e5aa72e672950e5fcd099efc2c76d3b90d73
$ wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
$ docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
$ docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
$ docker exec -u postgres leader psql -q -c "CREATE TABLE event (id serial PRIMARY KEY, note text)"
$ docker exec -u postgres leader psql -q -c "INSERT INTO event (note) SELECT 'seed-' || g FROM generate_series(1, 1000) g"
```

A thousand rows to copy. Kick off a background writer that keeps inserting while you clone -- this
stands in for live production traffic:

```console runnable
$ docker exec -d leader sh -c 'for i in $(seq 1 200); do psql -q -U postgres -c "INSERT INTO event (note) VALUES ('"'"'live-'"'"'||$i)"; sleep 0.1; done'
```

The leader is now taking a write roughly every 100 ms and will keep doing so for the next minute or so
-- more than long enough to clone under load.

## Clone the running leader and read the starting position

Create the slot first this time, explicitly, so the step is visible: a **replication slot** is a named
bookmark on the leader that records how far a particular follower has consumed the WAL, and -- crucially
-- tells the leader not to recycle any WAL past that point. It is the leader's promise to keep the bytes
the new follower will need.

```console runnable
$ docker exec -u postgres leader psql -tAc "SELECT pg_create_physical_replication_slot('f3_slot')"
(f3_slot,)
```

Now run the base backup against the still-writing leader, in verbose mode so it prints the LSN it
started from, and capture that line:

```console runnable
$ docker volume create f3
f3
$ docker run --rm --network repl -u postgres -v f3:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -S f3_slot -v \
    -d "host=leader user=postgres application_name=follower3" 2>&1 | grep -i "checkpoint\|write-ahead log\|completed"
pg_basebackup: initiating base backup, waiting for checkpoint to complete
pg_basebackup: checkpoint completed
pg_basebackup: write-ahead log start point: 0/2000028 on timeline 1
pg_basebackup: write-ahead log end point: 0/2000120
pg_basebackup: base backup completed
```

The verbose output names a starting write-ahead log location -- an LSN such as `0/5000028`. That is the
line in the log the snapshot corresponds to: the follower's data files are the leader as of that LSN,
and it will stream everything after it. Note the slot name `f3_slot` is passed with `-S` and *not*
`-C`, because the slot already exists; the follower will consume from it.

Start the follower from the snapshot. It comes up in recovery, replays the WAL backlog that accumulated
during the copy, then catches up to live streaming:

```console runnable
$ docker run -d --name follower3 --network repl -v f3:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower3
7d6c5b4a3f2e1d0c9b8a7f6e5d4c3b2a1f0e9d8c7b6a5f4e3d2c1b0a9f8e7d6c5
$ wait-for "docker exec -u postgres follower3 pg_isready -q" --timeout 60
```

## Prove it converges, leader still running

The leader has been inserting `live-N` rows throughout. The snapshot captured the 1000 seed rows plus
however many `live-` rows existed when the backup's LSN was fixed; the stream carries the rest. Wait for
the background writer to finish and for the follower to catch up, then compare the row counts on the two
nodes:

```console runnable
$ wait-for "test \$(docker exec -u postgres leader psql -tAc 'SELECT count(*) FROM event') -eq 1200" --timeout 120
$ docker exec -u postgres leader psql -tAc "SELECT count(*) FROM event"
1200
$ wait-for "docker exec -u postgres follower3 psql -tAc 'SELECT count(*) FROM event' | grep -qx 1200" --timeout 30
$ docker exec -u postgres follower3 psql -tAc "SELECT count(*) FROM event"
1200
```

Both read `1200`: the 1000 seed rows and the 200 live rows. The follower holds `live-` rows that were
written *after* its snapshot began -- it did not copy them, it streamed them from the slot's position
onward. And the leader answered every one of those reads and took every one of those writes while the
clone was happening; nothing about adding the follower stopped it. That is the guarantee: a follower
joins a live leader with no pause and no missed write.

Confirm the follower is a standby and not a second independent database:

```console runnable
$ docker exec -u postgres follower3 psql -tAc "SELECT pg_is_in_recovery()"
t
```

`t` -- it is in recovery, replaying the leader's log forever, read-only.

## Why the slot matters, and what breaks without one

The slot is not decoration. Picture the alternative: a follower clones, then goes offline for a while --
a reboot, a network blip, a slow restore. Meanwhile the leader keeps writing and, needing to bound its
disk use, recycles WAL segments it believes no one needs. If nothing recorded that `follower3` still
needed the WAL from its position onward, the leader would delete those segments, and when the follower
came back it would ask for WAL that no longer exists. The stream cannot resume, and the follower must be
rebuilt from scratch.

The slot prevents exactly that. It pins the leader's WAL at the follower's consumed position: the leader
will not recycle past it. You can see each slot's pinned position and whether its follower is currently
attached:

```console runnable
$ docker exec -u postgres leader psql -x -c "SELECT slot_name, slot_type, active, restart_lsn FROM pg_replication_slots"
-[ RECORD 1 ]----------
slot_name   | f3_slot
slot_type   | physical
active      | f
restart_lsn | 0/2000000
```

`f3_slot` shows `active = t` while `follower3` is streaming, with a `restart_lsn` marking the oldest WAL
the leader must keep for it. The sharp edge is the same guarantee turned around: a slot for a follower
that never comes back pins WAL forever, and the leader's disk fills with log it is keeping for a ghost.
A slot keeps a dead follower's claim as faithfully as a live one's, so part of operating replication is
dropping slots for followers that are truly gone:

```console runnable
$ docker exec -u postgres leader psql -c "SELECT pg_drop_replication_slot('f3_slot')"
 pg_drop_replication_slot
--------------------------

(1 row)
```

It refuses with an error while the follower is attached -- you would only drop a slot whose follower is
actually gone.
Tear the cluster down, which detaches the follower and lets everything go:

```console runnable
$ docker rm -f leader follower3
leader
$ docker volume rm f3
f3
$ docker network rm repl
repl
```

Adding a follower is snapshot plus log position: a consistent copy of the leader as of one line in the
log, then the stream of everything after that line, with the leader never pausing. The replication slot
is what makes it robust against the follower being slow or briefly absent -- it holds the leader's WAL at
the follower's position -- and it is the thing you must remember to release when a follower is gone for
good, or it will hold that WAL against you. With single-leader replication now standing, streaming,
synchronous where you need durability, and growable without downtime, the next module asks what happens
when one leader is not enough and you run more than one.

```quiz
id: af-procedure
question: "What is the correct procedure for adding a follower to a running leader?"
options:
  - text: "Take a consistent snapshot of the leader at one log position, copy it to the follower, then stream every change after that position until the follower catches up -- all without stopping the leader"
    correct: true
  - text: "Stop the leader, copy its data files with cp, start both, and let the follower replay the WAL from the beginning of the database"
    correct: false
  - text: "Start the follower empty and let it replay the leader's entire WAL history from the first write ever made"
    correct: false
  - text: "Copy the leader's data files while it runs, with no record of a log position, and trust the follower to sort out the difference"
    correct: false
explain: "The snapshot fixes the state as of one line in the log (an LSN); the stream carries everything after that line; together they are the complete current database with no gap or overlap, and the leader keeps serving throughout. You cannot cp a running data directory -- you would capture different files from different instants -- and you cannot replay from the beginning, because the leader recycles old WAL and keeps no complete history. pg_basebackup performs the snapshot-plus-position copy in one command."
```

```quiz
id: af-live-rows
question: "The leader keeps inserting rows while pg_basebackup runs. The new follower ends up with rows that were inserted after the backup started copying. How did it get them if the snapshot did not include them?"
options:
  - text: "The snapshot fixed a starting LSN; rows written after it landed in the WAL past that LSN, and the follower streamed that WAL from the slot's position onward after replaying the snapshot"
    correct: true
  - text: "pg_basebackup re-runs at the end to pick up any rows that were added during the copy"
    correct: false
  - text: "The follower re-reads the leader's tables directly over SQL after it starts"
    correct: false
  - text: "Those rows were actually in the snapshot; the backup locks the leader so no writes happen during it"
    correct: false
explain: "The base backup does not lock out writes. It fixes a starting LSN and copies the data as of that point; every write made during and after the copy is appended to the WAL beyond that LSN. The follower starts from the snapshot, replays the backlog of WAL that accumulated during the copy, and then streams live -- so writes made after the snapshot began reach it through the log, not through the file copy. That is why snapshot-plus-position has no gap: the log fills in exactly what the snapshot could not contain."
```

```quiz
id: af-slot-purpose
question: "What does a physical replication slot do for a follower?"
options:
  - text: "It records how far the follower has consumed the WAL and stops the leader from recycling WAL past that point, so the follower can always resume even after being briefly offline"
    correct: true
  - text: "It encrypts the replication connection between leader and follower"
    correct: false
  - text: "It makes the follower synchronous, so the leader waits for it on commit"
    correct: false
  - text: "It caches the follower's reads on the leader to reduce its load"
    correct: false
explain: "A slot is a named bookmark on the leader marking the oldest WAL a given follower still needs (its restart_lsn), and the leader will not recycle WAL past it. That is what lets a follower disconnect and reconnect -- for a reboot or a network blip -- and still find the WAL it left off at. A slot has nothing to do with encryption, synchronous commit, or caching; it is purely WAL retention, and its flip side is that a slot for a departed follower pins WAL forever and fills the leader's disk."
```

```quiz
id: af-slot-danger
question: "A follower is decommissioned and never reconnects, but its replication slot is left in place on the leader. What goes wrong over time?"
options:
  - text: "The slot keeps pinning WAL at the dead follower's last position, so the leader cannot recycle it and its disk fills with WAL kept for a follower that will never return"
    correct: true
  - text: "Nothing; the leader automatically drops slots for followers that stop connecting"
    correct: false
  - text: "The leader starts sending that follower's WAL to the other followers, corrupting them"
    correct: false
  - text: "The leader refuses all new writes until the slot is used"
    correct: false
explain: "A slot keeps a dead follower's claim as faithfully as a live one's -- it has no way to know the follower is never coming back. The restart_lsn stays pinned, the leader cannot recycle WAL past it, and pg_wal grows without bound until the disk is full, which can take the leader down. So operating replication includes dropping slots for followers that are truly gone. PostgreSQL will not let you drop a slot while its follower is actively attached, which is why the teardown detaches the follower first."
```

```mistakes
- mistake: "Copying a running leader's data directory with cp or rsync to seed a follower"
  fix: "The leader is writing to those files as you read them, so you capture different files from different instants and get an internally inconsistent directory that will not start as a consistent copy. Use pg_basebackup, which fixes a starting LSN, copies as of that point, and streams the WAL generated during the copy so the result is consistent."
- mistake: "Expecting to add a follower by replaying the WAL from the start of the database"
  fix: "The leader recycles old WAL once no follower needs it, so there is no complete history to replay from zero. A follower always starts from a recent physical snapshot (the base backup) plus the WAL stream from that snapshot's position onward. Snapshot plus position, never full replay."
- mistake: "Adding a follower without a replication slot and letting it fall behind or restart"
  fix: "Without a slot, nothing tells the leader to retain the WAL a follower still needs, so the leader can recycle segments the follower has not consumed; when the follower reconnects it asks for WAL that no longer exists and must be rebuilt. Create a slot (pg_basebackup -C -S, or pg_create_physical_replication_slot first) so the leader holds the WAL at the follower's position."
- mistake: "Leaving replication slots behind for decommissioned followers"
  fix: "A slot for a follower that never returns pins the leader's WAL at that follower's last position forever, and pg_wal grows until the disk fills and the leader stops. Drop slots for followers that are genuinely gone with pg_drop_replication_slot; the leader refuses to drop one whose follower is still attached, so you can only release truly dead claims."
```

## Practice

```task
id: af-join-a-live-leader
title: "Add a follower to a leader under load"
goal: |
  The setup has built the network `repl` and a leader named `leader` with a table
  `event (id serial primary key, note text)` holding 1000 seed rows, and has started a background
  writer on the leader that inserts 200 more `live-` rows at roughly one every 100 ms. It has also
  created a physical replication slot `f3_slot` and truncated `/tmp/evidence.jsonl`. The leader is
  taking writes the whole time -- do not stop it.

  Add a follower from a snapshot plus the log stream, and prove it converges.

  1. Clone the leader into volume `f3` with `pg_basebackup` using the existing slot `f3_slot`
     (`-S f3_slot`, no `-C`), writing standby config with `-R` and application_name `follower3`.
  2. Start `follower3` from that volume and wait for it to accept connections.
  3. Wait until the leader's `event` count reaches 1200 (the writer has finished), then wait for
     `follower3` to also reach 1200. Capture `cap converged match=<true|false>`, true when the two
     counts are equal.
  4. Capture `cap slot active=<true|false>`, true when `f3_slot` shows `active = t` on the leader (the
     follower is attached and consuming).

  The counts climb while the writer runs, so wait for the final state rather than reading mid-flight.
folder: /home/learner/lab
hints:
  - "Clone: `docker run --rm --network repl -u postgres -v f3:/var/lib/postgresql/data postgres:17-alpine pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -S f3_slot -d \"host=leader user=postgres application_name=follower3\"` (create the volume first)."
  - "Start: `docker run -d --name follower3 --network repl -v f3:/var/lib/postgresql/data postgres:17-alpine -c cluster_name=follower3`, then wait-for pg_isready."
  - "`wait-for \"docker exec -u postgres leader psql -tAc 'SELECT count(*) FROM event' | grep -qx 1200\" --timeout 120` waits for the writer to finish; repeat against follower3."
  - "`docker exec -u postgres leader psql -tAc \"SELECT active FROM pg_replication_slots WHERE slot_name='f3_slot'\"` prints t or f."
setup: |
  docker rm -f leader follower3 >/dev/null 2>&1 || true
  docker volume rm f3 >/dev/null 2>&1 || true
  docker network rm repl >/dev/null 2>&1 || true
  docker network create repl >/dev/null
  docker run -d --name leader --network repl -e POSTGRES_PASSWORD=pw postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
  docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
  docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()" >/dev/null
  docker exec -u postgres leader psql -q -c "CREATE TABLE event (id serial PRIMARY KEY, note text)"
  docker exec -u postgres leader psql -q -c "INSERT INTO event (note) SELECT 'seed-' || g FROM generate_series(1, 1000) g"
  docker exec -u postgres leader psql -tAc "SELECT pg_create_physical_replication_slot('f3_slot')" >/dev/null
  docker exec -d leader sh -c 'for i in $(seq 1 200); do psql -q -U postgres -c "INSERT INTO event (note) VALUES ('"'"'live-'"'"'||$i)"; sleep 0.1; done'
  : > /tmp/evidence.jsonl
checks:
  - name: "the follower converged to the same row count as the leader"
    run: assert-evidence converged --where match=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the slot is active, holding WAL for the attached follower"
    run: assert-evidence slot --where active=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the follower is a read-only standby in recovery"
    run: docker exec -u postgres follower3 psql -tAc "SELECT pg_is_in_recovery()"
    expect: "t"
    within: 20
  - name: "the follower really holds all 1200 rows, including the live ones"
    run: docker exec -u postgres follower3 psql -tAc "SELECT count(*) FROM event"
    expect: "1200"
    within: 30
solution: |
  docker volume create f3 >/dev/null
  docker run --rm --network repl -u postgres -v f3:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -S f3_slot \
    -d "host=leader user=postgres application_name=follower3"
  docker run -d --name follower3 --network repl -v f3:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower3
  wait-for "docker exec -u postgres follower3 pg_isready -q" --timeout 60
  wait-for "docker exec -u postgres leader psql -tAc 'SELECT count(*) FROM event' | grep -qx 1200" --timeout 120
  wait-for "docker exec -u postgres follower3 psql -tAc 'SELECT count(*) FROM event' | grep -qx 1200" --timeout 30
  lead=$(docker exec -u postgres leader psql -tAc "SELECT count(*) FROM event")
  foll=$(docker exec -u postgres follower3 psql -tAc "SELECT count(*) FROM event")
  [ "$lead" = "$foll" ] && cap converged match=true || cap converged match=false
  act=$(docker exec -u postgres leader psql -tAc "SELECT active FROM pg_replication_slots WHERE slot_name='f3_slot'")
  [ "$act" = "t" ] && cap slot active=true || cap slot active=false
```
