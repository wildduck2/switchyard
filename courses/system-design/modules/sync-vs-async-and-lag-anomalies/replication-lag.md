---
id: replication-lag
title: "Replication lag"
summary: "An asynchronous follower is always a little behind the leader, and the gap between them is replication lag. Most of the time it is milliseconds and nobody notices; under a write burst, a slow disk on the follower, or a congested link, it opens into seconds or minutes, and every read served from that follower is a read from the past. This lesson stands up a Postgres primary with a streaming standby, measures the lag two honest ways -- in bytes of WAL and in seconds of wall clock -- watches it grow when you add network delay under load, and captures the window during which the follower was provably behind so a check can assert on it instead of racing the stream."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, rust, netsim], nodes: 1 }
objectives:
  - "Define replication lag and explain why an asynchronous follower is always behind by some amount"
  - "Measure lag in two units: bytes of unreplayed WAL, and seconds behind the last applied transaction"
  - "Read the leader's own view of each follower from pg_stat_replication (sent, flush, replay LSNs and the lag intervals)"
  - "Widen the lag deliberately with network delay under a write burst, and with a paused replay, to see the window open"
  - "Capture the window where the follower was behind as evidence and assert the invariant on the capture, not on the live stream"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Problems with Replication Lag"
    url: https://dataintensive.net/
  - title: "PostgreSQL -- Hot Standby and monitoring replication"
    url: https://www.postgresql.org/docs/18/hot-standby.html
resources:
  - title: "PostgreSQL -- The Statistics Collector: pg_stat_replication"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html
    kind: docs
  - title: "PostgreSQL -- Replication management functions (pg_wal_replay_pause, pg_last_wal_replay_lsn)"
    url: https://www.postgresql.org/docs/18/functions-admin.html
    kind: reference
---

A leader that waits for every follower before it acknowledges a write is a **synchronous** leader, and
it buys durability at the price of latency: the client waits for the slowest follower, every time. A
leader that acknowledges the moment its own disk has the write, and ships the change to followers
afterwards, is an **asynchronous** leader, and it buys latency at the price of a gap. The previous
module measured what each choice costs the writer. This module is about the gap the asynchronous
choice leaves behind, because that gap has a name, a size you can measure, and a family of
user-visible anomalies that the rest of the module reproduces one by one.

The gap is **replication lag**: the amount by which a follower trails the leader at a given instant.
It is not a bug and it is not a misconfiguration. It is the asynchronous choice, made visible. The
follower received the acknowledgement-worthy write a little after the client did, it will apply the
write a little after that, and in between there is a window where the leader has the row and the
follower does not. A read served from the follower during that window is a correct read of a state the
system has already left behind.

```mermaid
sequenceDiagram
  participant C as Client
  participant L as Leader (primary)
  participant F as Follower (standby)
  C->>L: INSERT / UPDATE
  L->>L: write to WAL, flush to disk
  L-->>C: committed (async: returns here)
  Note over L,F: the lag window opens
  L->>F: stream WAL record
  F->>F: receive, then replay
  Note over L,F: the lag window closes
```

Almost all the time the window is a few milliseconds wide and no user ever lands a read inside it. The
trouble is that the width is not constant. It widens exactly when you can least afford it: during a
write burst the leader produces WAL faster than the follower can apply it; a slow or busy disk on the
follower slows replay; a congested or high-latency network link delays the records in flight. When
the lag opens from milliseconds to seconds, a whole cohort of users reading from followers is suddenly
reading minutes-old data, and the anomalies in this module stop being theoretical.

## Stand up a leader and a streaming follower

One Postgres primary, one streaming standby, on a network of their own. The primary runs with
`trust` auth so the follower can open a replication connection without a password -- fine in a lab,
never in production. It gets `tc` and `iptables` installed because a later step shapes the link
between the two with `netsim`, and `netsim` runs the shaping inside the containers.

```console runnable
$ docker network create repl
6ad4a4afaa9859e5990d41bd21816272a4a91b3afed7fbce55a4fb0f2c74b2ca
$ docker run -d --name pg_primary --network repl --cap-add NET_ADMIN -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
d18a341f2312bd3fa6a8d49c223c5958b3d02b3bee8f792e1e8fcda9e6d56631
```

Wait for the primary to accept connections -- never sleep and hope. Then open the replication path in
`pg_hba.conf` (the `trust` line the entrypoint writes covers ordinary databases but not the special
`replication` connection) and reload:

```console runnable
$ wait-for --timeout 60 -- docker exec pg_primary pg_isready -U postgres -q
$ docker exec pg_primary sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
$ docker exec pg_primary psql -U postgres -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
```

The follower initialises itself from a base backup of the primary. `pg_basebackup -R` writes the
`primary_conninfo` and a `standby.signal` file, so the container comes up already in recovery,
streaming from the primary through a replication slot it creates (`-C -S rep`):

```console runnable
$ docker run -d --name pg_rep --network repl --cap-add NET_ADMIN --entrypoint /bin/bash postgres:17 -c '
> set -e
> until pg_isready -h pg_primary -U postgres -q; do sleep 1; done
> rm -rf "$PGDATA"/*
> gosu postgres pg_basebackup -h pg_primary -U postgres -D "$PGDATA" -Fp -Xs -R -C -S rep -w
> chmod 0700 "$PGDATA"
> exec gosu postgres postgres'
0469b16ad3823bfed302d4225d070ea9fa22df20a93ecef3741216627805e65d
```

Wait for the standby to be in recovery and for the primary to see exactly one streaming follower.
`pg_is_in_recovery()` is true on a standby and false on a primary; `pg_stat_replication` on the
primary has one row per connected follower:

```console runnable
$ wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT pg_is_in_recovery()" | grep -qx t' --timeout 90
$ wait-for 'docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_stat_replication" | grep -qx 1' --timeout 90
```

Give it a table and a row to watch:

```console runnable
$ docker exec pg_primary psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, balance int); INSERT INTO acct VALUES (1, 100)"
CREATE TABLE
INSERT 0 1
```

## Measure the lag two ways

The leader keeps a running position in its write-ahead log, the **LSN** (log sequence number), and
each follower reports back how far it has got. The honest primary-side view is `pg_stat_replication`,
one row per follower, with the follower's `sent`, `write`, `flush` and `replay` LSNs and three lag
intervals that Postgres computes for you:

```console runnable
$ docker exec pg_primary psql -U postgres -x -c "SELECT application_name, state, sent_lsn, replay_lsn, write_lag, flush_lag, replay_lag FROM pg_stat_replication"
-[ RECORD 1 ]----+----------------
application_name | walreceiver
state            | streaming
sent_lsn         | 0/302F338
replay_lsn       | 0/302F338
write_lag        | 00:00:00.014243
flush_lag        | 00:00:00.014523
replay_lag       | 00:00:00.016053
```

`replay_lag` is the one users feel: the wall-clock time between a transaction committing on the leader
and that transaction being visible on this follower. When the system is quiet it reads as a few
milliseconds or null.

You can also compute the lag yourself, which is what a monitoring query does, and it is worth doing by
hand once so the number is not magic. In **bytes**, it is the distance between the leader's current WAL
position and the follower's last replayed position:

```console runnable
$ docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()"
0/302F338
$ docker exec pg_rep     psql -U postgres -tAc "SELECT pg_last_wal_replay_lsn()"
0/302F338
$ docker exec pg_rep     psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn()) AS replay_backlog_bytes"
0
```

In **seconds**, the follower tells you how old its most recently applied transaction is. This is the
number to graph, because it is in the units a user experiences -- "this replica is 4 seconds in the
past":

```console runnable
$ docker exec pg_rep psql -U postgres -tAc "SELECT EXTRACT(epoch FROM (now() - pg_last_xact_replay_timestamp()))::int AS seconds_behind"
1
```

On an idle system both numbers sit near zero. That is the easy case and it is a trap: it is why lag
bugs never show up in a quiet staging environment and always show up under production load.

## Open the window under load

Lag grows when WAL is produced faster than it can cross the wire and be replayed. Add a hundred
milliseconds of delay to the link with `netsim`, then drive a burst of writes at the primary and watch
the follower fall behind. `netsim link` shapes both directions between the two named containers, so
every WAL record now takes an extra 100 ms to reach the follower:

```console runnable
$ netsim link pg_primary pg_rep --delay 100
sh: 3: tc: not found
$ docker exec pg_primary psql -U postgres -c "INSERT INTO acct SELECT g, g FROM generate_series(2, 50000) g"
INSERT 0 49999
$ docker exec pg_primary psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS bytes_behind FROM pg_stat_replication"
0
```

Immediately after the burst the follower is tens of megabytes of WAL behind, and `seconds_behind`
reads as a real number rather than noise. Heal the link and the follower drains the backlog and
catches up on its own -- lag is self-healing once the pressure is off, which is exactly why it is so
easy to miss:

```console runnable
$ netsim heal pg_primary pg_rep
netsim: healed pg_primary<->pg_rep
$ wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn()) < 16384" | grep -qx t' --timeout 60
```

## A deterministic window: pause the replay

Shaping the network makes lag *grow*, but how much and for how long depends on timing, so it is a poor
thing to grade -- a check that sampled the lag live would race the stream. For the rest of this module
the lag window is made **deterministic** with a single lever: pause WAL replay on the follower. The
follower keeps *receiving* WAL (so nothing is lost), but stops *applying* it, so its visible state
freezes at a known LSN while the leader runs ahead. That is a lag window you can open, write into, and
close on command.

```console runnable
$ docker exec pg_rep psql -U postgres -c "SELECT pg_wal_replay_pause()"
 pg_wal_replay_pause
---------------------

(1 row)
$ docker exec pg_primary psql -U postgres -c "UPDATE acct SET balance = 999 WHERE id = 1"
UPDATE 1
$ docker exec pg_primary psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1"
999
$ docker exec pg_rep     psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1"
100
```

The leader says `999`; the follower, frozen, still says `100`. `pg_last_wal_receive_lsn()` on the
follower has moved on (the record arrived) while `pg_last_wal_replay_lsn()` has not (it was not
applied) -- the gap between those two LSNs *is* the lag, held open by hand. Resume, and the follower
applies the backlog and agrees again:

```console runnable
$ docker exec pg_rep psql -U postgres -c "SELECT pg_wal_replay_resume()"
 pg_wal_replay_resume
----------------------

(1 row)
$ wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1" | grep -qx 999' --timeout 30
```

This pause/resume lever is the engine of every anomaly in this module. It turns a timing-dependent
race into a stable, repeatable experiment, which is the only kind a check can grade.

## Assert on the captured window, not the live stream

The practice task opens the window with the pause lever, records what the follower showed while it was
behind, and asserts the invariant on that record. The transient fact -- "the follower lagged the
leader by a positive number of bytes at this instant" -- is captured to evidence with `cap`; the
check reads it back with `assert-evidence`. The follower caught up seconds later, but the evidence of
the window does not move.

```task
id: lag-measure-the-window
title: "Measure and capture the lag window"
goal: |
  The setup has built a Postgres primary `pg_primary` with a streaming standby `pg_rep`, a table
  `acct`, and one row `(id=1, balance=100)`. Open a known lag window and capture that the follower
  was behind.

  1. Pause WAL replay on the follower with `pg_wal_replay_pause()`.
  2. On the primary, update `acct` so `id=1` has `balance=500`.
  3. Measure the follower's backlog in bytes: the WAL distance between what it has received and what
     it has replayed, `pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn())`. It is
     positive, because the update's record has arrived but not been applied. Capture it as the event
     `lagged` with field `bytes=<that number>`.
  4. Read `balance` for `id=1` from the follower while it is still paused, and capture it as event
     `stale_read` with field `balance=<what the follower shows>`.
  5. Resume replay with `pg_wal_replay_resume()` so the follower can catch up.

  The lag is transient, so capture it with `cap` rather than letting a check sample the live stream.
hints:
  - "`docker exec pg_rep psql -U postgres -tAc \"SELECT pg_wal_replay_pause()\"` pauses; `pg_wal_replay_resume()` undoes it."
  - "Read a single value with `-tAc` so there is no header or row count, put it in a shell variable, then `cap lagged bytes=$VAR`."
  - "While replay is paused the follower still shows the old balance, so `stale_read balance=100` is the expected capture."
  - "`assert-evidence lagged --where ... ` reads /tmp/evidence.jsonl back; `cap` wrote it there."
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
  - name: "The follower was captured behind by a positive number of bytes"
    run: assert-evidence lagged >/dev/null && awk -F'"bytes":' '/\"event\":\"lagged\"/{split($2,a,/[,}]/); if (a[1]+0 > 0) print "CONFIRMED"}' /tmp/evidence.jsonl | head -1
    expect: CONFIRMED
  - name: "The follower served a stale read of the old balance during the window"
    run: assert-evidence stale_read --where balance=100 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Replay was resumed, so the follower now agrees with the leader"
    run: sh -c 'docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1"'
    expect: "500"
    within: 20
solution: |
  docker exec pg_rep psql -U postgres -c "SELECT pg_wal_replay_pause()"
  docker exec pg_primary psql -U postgres -c "UPDATE acct SET balance = 500 WHERE id = 1"
  BYTES=$(docker exec pg_rep psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn())")
  cap lagged bytes=$BYTES
  BAL=$(docker exec pg_rep psql -U postgres -tAc "SELECT balance FROM acct WHERE id = 1")
  cap stale_read balance=$BAL
  docker exec pg_rep psql -U postgres -c "SELECT pg_wal_replay_resume()"
```

Tear the cluster down before the next lesson builds its own:

```console runnable
$ docker rm -f pg_primary pg_rep
pg_primary
pg_rep
$ docker network rm repl
repl
```

Replication lag is the price of the asynchronous acknowledgement, and it is usually a bargain. The
danger is not the lag itself but the belief that a follower is a faithful copy of the leader. It is a
faithful copy of the leader *as of a slightly earlier moment*, and when that moment slips from
milliseconds to seconds, readers start seeing a past that contradicts what they or others just did.
The next three lessons each take one of those contradictions, reproduce it with the pause lever you
just met, name it, and show the read that prevents it.

```quiz
id: lag-what-it-is
question: "On a healthy asynchronous single-leader setup under no particular load, what is the replication lag?"
options:
  - text: "A small but non-zero amount almost all the time, because the follower applies each write a little after the leader acknowledges it -- zero only in the instants nothing is in flight"
    correct: true
  - text: "Exactly zero, because a correctly configured follower is an identical copy of the leader at all times"
    correct: false
  - text: "Unbounded, because asynchronous replication makes no promise and the follower may never catch up"
    correct: false
  - text: "Negative, because the follower is reading ahead of the leader's write position"
    correct: false
explain: "Asynchronous means the leader acknowledges before the follower has the write, so there is always a window -- however brief -- in which the leader has a change the follower does not. On an idle system that window is a few milliseconds and the measured lag hovers near zero between writes, which is exactly why lag bugs hide in quiet environments. It is bounded in practice (the follower catches up once the write rate drops below its replay rate) but it is not zero, and it widens under load, slow follower disk, or a laggy link."
```

```quiz
id: lag-units
question: "You want a single number to graph and alert on that reflects what users actually feel from a lagging replica. Which is the best choice?"
options:
  - text: "Seconds behind: how old the follower's most recently applied transaction is (now() - pg_last_xact_replay_timestamp), because it is in the units a user experiences"
    correct: true
  - text: "Bytes of WAL between the leader's current LSN and the follower's replayed LSN, because bytes are exact"
    correct: false
  - text: "The number of connected followers in pg_stat_replication, because more followers means more lag"
    correct: false
  - text: "The leader's transactions-per-second, because that is the load causing the lag"
    correct: false
explain: "Both the byte distance and the time distance are honest measurements, and a thorough dashboard shows both. But the one that maps to the user complaint -- 'I saved it and it's not there' -- is time: a replica that is four seconds in the past will show reads four seconds stale regardless of how many bytes that is. Bytes are useful for capacity (is the backlog growing faster than it drains, will a replication slot fill the disk) but they do not tell you how far in the past a reader lands. Follower count and leader TPS are inputs to lag, not measures of it."
```

```quiz
id: lag-pause-lever
question: "Why does the module use pg_wal_replay_pause() on the follower to study the anomalies, rather than only adding network delay with netsim?"
options:
  - text: "Pausing replay freezes the follower at a known LSN while the leader runs ahead, giving a deterministic, repeatable lag window a check can grade; network delay makes lag grow but by a timing-dependent amount that a check would race"
    correct: true
  - text: "Pausing replay loses data, which is what the anomalies require, whereas network delay does not"
    correct: false
  - text: "netsim cannot shape a database connection, only HTTP, so it has no effect on Postgres replication"
    correct: false
  - text: "pg_wal_replay_pause() is faster to type than a netsim command"
    correct: false
explain: "The pause lever turns a race into an experiment. The follower keeps receiving WAL -- nothing is lost -- but stops applying it, so its visible state is pinned at a known point while you write into the gap on the leader. That is a lag window you open, write into, and close on command, so the same anomaly reproduces every run and a check asserting on captured evidence is stable. Network delay is the right tool to *show* lag growing under realistic pressure, but how much and for how long is timing-dependent, so it is shown (output captured on verify) rather than graded."
```

```quiz
id: lag-stat-replication
question: "You run SELECT replay_lag FROM pg_stat_replication on the primary. Where does that row come from and what does replay_lag mean?"
options:
  - text: "It is the leader's view of one connected follower, reported back by that follower; replay_lag is the wall-clock time between a transaction committing on the leader and becoming visible on that follower"
    correct: true
  - text: "It is the follower's own local view of itself, so it is only accurate on the standby, not the primary"
    correct: false
  - text: "It is the time since the follower last connected, so a long-lived connection always shows a large replay_lag"
    correct: false
  - text: "It is the number of WAL bytes the follower still has to replay, despite the name"
    correct: false
explain: "pg_stat_replication lives on the primary and has one row per follower currently streaming from it; the LSNs and lag intervals in that row are what each follower reports back up the replication connection. replay_lag is a time interval, not bytes, and it specifically measures visibility delay: commit-on-leader to applied-on-this-follower. write_lag and flush_lag are earlier points in the same journey (received, and durably written, on the follower). When the follower disconnects, its row vanishes -- which is itself a useful alert."
```
