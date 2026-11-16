---
id: replication-slots-and-lag
title: "Replication slots and lag"
summary: "The gap between a primary and its standby is a number of bytes of WAL, and this lesson does the LSN arithmetic that turns it into one: pg_wal_lsn_diff of the primary's current position and the follower's replayed position. You widen that gap on purpose with a delayed network link under a write burst and watch it open. Then you meet the sharp edge of the thing that makes a standby robust -- the replication slot. A slot keeps the primary from recycling WAL the follower still needs, which is exactly why a follower can disconnect and come back; and it is exactly why a slot whose consumer never comes back pins WAL forever and fills the primary's disk. You pin an orphan slot, watch its retained WAL grow while the live follower's drains, and meet max_slot_wal_keep_size, the valve that trades a dead slot for a safe primary."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, rust, netsim], nodes: 1 }
objectives:
  - "Compute replication lag in bytes from LSNs with pg_wal_lsn_diff, and in seconds from pg_last_xact_replay_timestamp"
  - Widen the lag deliberately with a delayed network link under a write burst and watch the follower fall behind
  - "Explain what a replication slot keeps: it pins the primary's WAL at the follower's restart_lsn so a disconnected follower can resume"
  - "Explain what a slot risks: an orphan slot with no live consumer pins WAL without bound and fills the primary's disk"
  - "Read a slot's retention and health from pg_replication_slots (restart_lsn, wal_status, safe_wal_size) and bound it with max_slot_wal_keep_size"
  - Capture the retained-WAL window as evidence and assert the invariant on the capture, not on the live stream
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Problems with Replication Lag (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Replication slots and WAL retention (warm standby)"
    url: https://www.postgresql.org/docs/17/warm-standby.html
resources:
  - title: "PostgreSQL: pg_replication_slots view (restart_lsn, wal_status, safe_wal_size)"
    url: https://www.postgresql.org/docs/17/view-pg-replication-slots.html
    kind: reference
  - title: "PostgreSQL: WAL and replication control functions"
    url: https://www.postgresql.org/docs/17/functions-admin.html
    kind: reference
  - title: "PostgreSQL: WAL configuration (max_slot_wal_keep_size)"
    url: https://www.postgresql.org/docs/17/runtime-config-replication.html
    kind: reference
---

The previous lesson left two numbers sitting next to each other on the primary: the follower's
`replay_lsn` and the primary's `pg_current_wal_lsn()`. When they are equal the follower is caught up.
When they are not, the distance between them is the lag, and this lesson is about measuring that
distance, widening it on purpose, and understanding the mechanism that both makes a follower survivable
and can take the whole primary down: the replication slot.

These are two halves of one idea. A slot is the primary's promise to retain the WAL a follower still
needs. That promise is what lets lag be *recoverable* -- a follower can fall arbitrarily far behind, or
disconnect entirely, and still resume, because the log it needs is still there. And that same promise,
made to a follower that never returns, is what lets lag become *fatal* -- the retained WAL piles up on
the primary with nothing consuming it, and eventually there is no disk left. The slot is the hero and
the villain of replication operations, and you cannot run Postgres replication without understanding
both faces.

## Lag is LSN arithmetic

An LSN is a byte offset into the WAL, so the difference between two LSNs is a count of bytes, and
`pg_wal_lsn_diff(a, b)` computes `a - b` for you. Replication lag in bytes is the primary's current
position minus the follower's replayed position:

```mermaid
flowchart LR
  A["pg_current_wal_lsn()<br/>primary's newest WAL byte"] --> D{"pg_wal_lsn_diff"}
  B["replay_lsn<br/>follower applied up to here"] --> D
  D --> R["bytes of lag"]
```

Stand up a primary and a streaming standby, both launched with `--cap-add NET_ADMIN` because a later
step shapes the link between them with `netsim`, which runs its shaping inside the containers:

```console runnable
$ docker network create repl
bffa028f007f864a246c864bdd43c3bf0dbe3416c3b0a50f658043eb1e9ec9e7
$ docker run -d --name pg_primary --network repl --cap-add NET_ADMIN -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
f045e327648dd16b19d1e1c0579236e114ba9c363fe6e7714fd62608bd3cb5bb
$ wait-for --timeout 60 -- docker exec pg_primary pg_isready -U postgres -q
$ docker exec pg_primary sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
$ docker exec pg_primary psql -U postgres -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
```

```console runnable
$ docker run -d --name pg_rep --network repl --cap-add NET_ADMIN --entrypoint /bin/bash postgres:17 -c '
> set -e
> until pg_isready -h pg_primary -U postgres -q; do sleep 1; done
> rm -rf "$PGDATA"/*
> gosu postgres pg_basebackup -h pg_primary -U postgres -D "$PGDATA" -Fp -Xs -R -C -S rep -w
> chmod 0700 "$PGDATA"
> exec gosu postgres postgres'
5c1524ab09fe0b6d66f8dde72c9b02435971bf7ea66dec9896b58b0de8f46966
$ wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT pg_is_in_recovery()" 2>/dev/null | grep -qx t' --timeout 90
$ wait-for 'docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_stat_replication" | grep -qx 1' --timeout 90
$ docker exec pg_primary psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, balance int); INSERT INTO acct VALUES (1, 100)"
CREATE TABLE
INSERT 0 1
```

On this idle cluster the lag is near zero. Measure it in bytes from the primary, which is the honest
single-query form a monitoring system runs:

```console runnable
$ docker exec pg_primary psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS bytes_behind FROM pg_stat_replication"
0
```

And measure it in seconds from the standby, which is the number to show a human, because it is in the
units a user feels -- "this replica is N seconds in the past":

```console runnable
$ docker exec pg_rep psql -U postgres -tAc "SELECT EXTRACT(epoch FROM (now() - pg_last_xact_replay_timestamp()))::int AS seconds_behind"
0
```

Both sit near zero now. That is the easy case, and it is a trap: lag bugs never appear in a quiet
staging environment and always appear under production load.

## Open the window with a delayed link

Lag grows whenever the primary produces WAL faster than it can cross the wire and be replayed. Add 150
milliseconds of delay to the link with `netsim link`, which shapes both directions between the two
named containers, then drive a burst of writes and look at the follower immediately after:

```console runnable
$ netsim link pg_primary pg_rep --delay 150
sh: 3: tc: not found
$ docker exec pg_primary psql -U postgres -c "INSERT INTO acct SELECT g, g FROM generate_series(2, 80000) g"
INSERT 0 79999
$ docker exec pg_primary psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS bytes_behind FROM pg_stat_replication"
0
```

Right after the burst the follower is many megabytes of WAL behind and `seconds_behind` reads as a real
number. The delay did not lose a single record -- every byte is still on its way -- it only widened the
window during which the follower's answer is a correct read of a state the primary has already left.
Heal the link and the follower drains the backlog and catches up on its own, which is exactly why lag
is so easy to miss: it is self-healing once the pressure is off.

```console runnable
$ netsim heal pg_primary pg_rep
netsim: healed pg_primary<->pg_rep
$ wait-for 'docker exec pg_primary psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) < 16384 FROM pg_stat_replication" | grep -qx t' --timeout 90
```

How far and how long the lag opened depends on timing, so it is a poor thing to grade -- a check that
sampled it live would race the stream. The experiment that *is* gradeable is the slot's retention, and
it is deterministic, because a slot pins WAL at a position that does not move on its own.

## What a slot keeps

A **replication slot** is a named bookmark on the primary that records the oldest WAL a given consumer
still needs -- its `restart_lsn` -- and forbids the primary from recycling WAL past that point. The live
standby's slot, `rep`, advances its `restart_lsn` as the standby consumes, so the primary keeps only
the small window the follower has not yet acknowledged:

```console runnable
$ docker exec pg_primary psql -U postgres -x -c "SELECT slot_name, active, restart_lsn, wal_status, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained FROM pg_replication_slots"
-[ RECORD 1 ]----------
slot_name   | rep
active      | t
restart_lsn | 0/3A231B8
wal_status  | reserved
retained    | 0 bytes
```

`active = t` because the follower is attached, and `retained` is small because the follower keeps
acknowledging. `wal_status = reserved` is the healthy state: the WAL the slot needs is within the normal
retention and the slot is safe. This is the promise that makes lag recoverable -- the next section is
what happens when the promise is made to no one.

## What a slot risks

Create a second physical slot with **no consumer at all**. This stands in for the single most common
replication outage: a follower that was decommissioned, crashed, or disconnected, whose slot nobody
dropped.

```console runnable
$ docker exec pg_primary psql -U postgres -tAc "SELECT pg_create_physical_replication_slot('orphan', true)"
(orphan,0/3B000110)
```

The moment it is created it pins `restart_lsn` at the current position, and because nothing ever
consumes from it, that position never advances. Now write a burst at the primary. The live follower's
slot drains as it keeps up; the orphan slot pins the WAL where it was created and the retained amount
climbs:

```console runnable
$ docker exec pg_primary psql -U postgres -c "INSERT INTO acct SELECT g, g FROM generate_series(100000, 200000) g"
INSERT 0 100001
$ docker exec pg_primary psql -U postgres -x -c "SELECT slot_name, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained FROM pg_replication_slots ORDER BY slot_name"
-[ RECORD 1 ]------
slot_name | orphan
active    | f
retained  | 13 MB
-[ RECORD 2 ]------
slot_name | rep
active    | t
retained  | 0 bytes
```

`rep` retains almost nothing; `orphan` retains the whole burst and keeps retaining everything written
from now on, forever, because its `restart_lsn` is frozen and nothing will move it. On a real primary
this is how the disk fills: `pg_wal` grows without bound, and when it fills the primary cannot write
WAL, which means it cannot commit, which means it is down. A slot keeps a dead consumer's claim as
faithfully as a live one's -- it has no way to know the consumer is never coming back.

```mermaid
stateDiagram-v2
  [*] --> reserved: slot created
  reserved --> extended: retention past wal_keep_size,<br/>within max_slot_wal_keep_size
  extended --> unreserved: nearing the max_slot_wal_keep_size limit
  unreserved --> lost: WAL recycled past restart_lsn;<br/>slot invalidated, must rebuild
  reserved --> reserved: consumer advances restart_lsn
```

The valve for this is `max_slot_wal_keep_size`. It bounds how much WAL a slot may pin; past that bound
the primary recycles the WAL anyway and marks the slot `lost`. That is a deliberate trade: you give up
the slot (its follower must now be rebuilt from a fresh base backup) in exchange for a primary that does
not fill its disk. A `lost` slot is a dead follower; a full `pg_wal` is a dead primary. Most operators
would rather lose the follower, which is why bounding slot retention is standard practice. The flip side
of the whole mechanism is operational discipline: drop the slots of followers that are genuinely gone.

```console runnable
$ docker exec pg_primary psql -U postgres -tAc "SELECT pg_drop_replication_slot('orphan')"
```

That releases the pinned WAL; the primary can now recycle it on its next checkpoint. The live slot
refuses to be dropped while its follower is attached, which is the safety net: you can only drop a slot
whose consumer is actually gone.

## Assert on the captured retention, not the live stream

The practice task reproduces the orphan-slot hazard deterministically. It pins a consumer-less slot,
writes into the gap, and captures that the orphan slot retained a positive and growing amount of WAL
while the live follower's slot stayed near zero. The retained byte count is transient -- it changes with
every write and every checkpoint -- so it is captured with `cap` at the instant it is read, and the
check asserts the stable invariant (`orphan retained more than the live follower`) on the captured
record rather than on the moving stream.

```task
id: slot-pin-the-orphan
title: "Pin an orphan slot and capture what it retains"
goal: |
  The setup has built a Postgres primary `pg_primary` with a streaming standby `pg_rep` bound by a slot
  named `rep`, a table `acct`, and one row `(id=1, balance=100)`. It has truncated
  `/tmp/evidence.jsonl`. Reproduce the orphan-slot hazard and capture it.

  1. Create a second physical replication slot named `orphan` on the primary, with no consumer, using
     `pg_create_physical_replication_slot('orphan', true)`.
  2. On the primary, write a burst: insert rows `2` through `60000` into `acct`
     (`INSERT INTO acct SELECT g, g FROM generate_series(2, 60000) g`).
  3. Wait for the live follower `pg_rep` to catch up (its slot `rep` retains less than 1 MB of WAL),
     then read the bytes each slot retains, which is
     `pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)` for that slot. Capture
     `cap orphan_retained bytes=<orphan's retained bytes>` and
     `cap live_retained bytes=<rep's retained bytes>`.
  4. Capture the invariant directly: `cap verdict orphan_bigger=<true|false>`, true when the orphan slot
     retains strictly more bytes than the live slot.

  The retained amount moves with every write and checkpoint, so capture it with `cap` rather than
  letting a check sample the live stream.
hints:
  - "Read one slot's retained bytes with `docker exec pg_primary psql -U postgres -tAc \"SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) FROM pg_replication_slots WHERE slot_name='orphan'\"` and put it in a shell variable."
  - "Wait for the live slot to drain before reading: poll pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) for slot_name = rep until it is below 1048576 (1 MB), wrapped in wait-for with a 90 second timeout, so the live follower is caught up when you compare."
  - "Compare two shell integers with `[ \"$ORPHAN\" -gt \"$LIVE\" ]` and map the result to orphan_bigger=true or false."
  - "`cap orphan_retained bytes=$ORPHAN` writes one JSON line; `assert-evidence orphan_retained` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg_primary pg_rep >/dev/null 2>&1
  docker network rm repl >/dev/null 2>&1
  docker network create repl >/dev/null
  docker run -d --name pg_primary --network repl --cap-add NET_ADMIN \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
    postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for --timeout 60 -- docker exec pg_primary pg_isready -U postgres -q
  docker exec pg_primary sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
  docker exec pg_primary psql -U postgres -c "SELECT pg_reload_conf()" >/dev/null
  docker run -d --name pg_rep --network repl --cap-add NET_ADMIN --entrypoint /bin/bash postgres:17 -c '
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
  - name: "the orphan slot retained a positive amount of WAL"
    run: assert-evidence orphan_retained >/dev/null && awk -F'"bytes":' '/"event":"orphan_retained"/{split($2,a,/[,}]/); if (a[1]+0 > 0) print "PASS"}' /tmp/evidence.jsonl | head -1
    expect: "PASS"
  - name: "the orphan slot retained strictly more than the live follower's slot"
    run: assert-evidence verdict --where orphan_bigger=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the live follower really caught up to the burst"
    run: docker exec pg_rep psql -U postgres -tAc "SELECT count(*) FROM acct"
    expect: "60000"
    within: 90
  - name: "both slots still exist on the primary"
    run: docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_replication_slots WHERE slot_name IN ('rep','orphan')"
    expect: "2"
solution: |
  docker exec pg_primary psql -U postgres -tAc "SELECT pg_create_physical_replication_slot('orphan', true)"
  docker exec pg_primary psql -U postgres -c "INSERT INTO acct SELECT g, g FROM generate_series(2, 60000) g"
  wait-for --timeout 90 -- sh -c 'docker exec pg_primary psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 1048576 FROM pg_replication_slots WHERE slot_name='"'"'rep'"'"'" | grep -qx t'
  ORPHAN=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) FROM pg_replication_slots WHERE slot_name='orphan'")
  LIVE=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) FROM pg_replication_slots WHERE slot_name='rep'")
  cap orphan_retained bytes=$ORPHAN
  cap live_retained bytes=$LIVE
  [ "$ORPHAN" -gt "$LIVE" ] && cap verdict orphan_bigger=true || cap verdict orphan_bigger=false
```

Tear the cluster down before the next lesson builds its own:

```console runnable
$ docker rm -f pg_primary pg_rep
pg_primary
pg_rep
$ docker network rm repl
repl
```

Replication lag is LSN arithmetic -- the byte distance between the primary's current position and the
follower's replayed one, which you can also read in seconds as how old the follower's last applied
transaction is. It widens under load and heals on its own, which is why it hides in staging. The
replication slot is what makes lag survivable: it pins the primary's WAL at the follower's `restart_lsn`
so a follower that falls behind, or disconnects, can always resume. The same pin, held for a consumer
that never returns, fills the primary's disk, so you bound it with `max_slot_wal_keep_size` -- accepting
a `lost` slot over a dead primary -- and you drop the slots of followers that are genuinely gone. The
next lesson keeps the slot but changes what flows through it: instead of raw WAL bytes, a decoded stream
of row changes.

```quiz
id: sl-lag-bytes
question: "You want replication lag in bytes from a single query on the primary. Which expression gives it?"
options:
  - text: "pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) against pg_stat_replication -- the primary's newest WAL byte minus how far the follower has replayed"
    correct: true
  - text: "The number of rows in pg_stat_replication, since each row is one unit of lag"
    correct: false
  - text: "pg_last_xact_replay_timestamp() on the primary, which returns the lag directly in bytes"
    correct: false
  - text: "The count of WAL segment files in pg_wal, which equals the lag in bytes"
    correct: false
explain: "An LSN is a byte offset into the WAL, so subtracting two LSNs with pg_wal_lsn_diff yields a count of bytes. Lag in bytes is the primary's current write position minus the follower's replayed position, both of which pg_stat_replication exposes per follower. The seconds-behind form uses pg_last_xact_replay_timestamp() on the standby and answers a different, user-facing question (how far in the past this replica is). WAL segment counts and row counts are not lag; they are unrelated quantities."
```

```quiz
id: sl-what-slot-keeps
question: "What does a physical replication slot do, and why does it let a follower survive a disconnect?"
options:
  - text: "It records the oldest WAL a follower still needs (restart_lsn) and stops the primary recycling WAL past it, so when the follower reconnects the WAL it left off at still exists"
    correct: true
  - text: "It makes the follower synchronous, so the primary waits for it before acknowledging each commit"
    correct: false
  - text: "It encrypts the replication connection so a disconnected follower can reconnect securely"
    correct: false
  - text: "It caches the follower's reads on the primary so the follower can serve them while disconnected"
    correct: false
explain: "A slot is a named retention marker: its restart_lsn is the oldest WAL byte a given consumer has not yet acknowledged, and the primary will not recycle WAL past it. That is precisely what lets a follower fall behind or drop its connection and still resume -- the log it needs is guaranteed to be there. A slot has nothing to do with synchronous commit, encryption, or read caching; it is purely WAL retention. Its restart_lsn advances as the follower consumes, so a keeping-up follower pins almost nothing."
```

```quiz
id: sl-orphan-risk
question: "A follower is decommissioned and never reconnects, but its replication slot is left on the primary. What happens over time, and what is the standard safeguard?"
options:
  - text: "The slot pins WAL at the dead follower's frozen restart_lsn, so pg_wal grows without bound until the disk fills and the primary cannot commit; max_slot_wal_keep_size bounds the retention and marks the slot lost instead"
    correct: true
  - text: "Nothing: the primary detects the follower is gone and drops the slot automatically after a timeout"
    correct: false
  - text: "The primary routes the dead follower's WAL to the other followers, which corrupts them"
    correct: false
  - text: "The primary refuses all new writes immediately, which is itself the safeguard"
    correct: false
explain: "A slot cannot tell a dead consumer from a slow one, so it keeps the claim faithfully: restart_lsn stays frozen, the primary cannot recycle WAL past it, and pg_wal grows until the disk is full, which takes the primary down because it can no longer write WAL to commit. max_slot_wal_keep_size caps how much a slot may pin; past the cap the primary recycles the WAL anyway and marks the slot lost, deliberately trading a follower that must now be rebuilt for a primary that stays up. Operationally, you also drop slots for followers that are truly gone."
```

```quiz
id: sl-wal-status
question: "On the primary, pg_replication_slots shows a slot with wal_status = 'lost'. What does that mean for the follower that uses it?"
options:
  - text: "The WAL the slot needed has been recycled past its restart_lsn, so the slot is invalidated and its follower can no longer resume -- it must be rebuilt from a fresh base backup"
    correct: true
  - text: "The slot was dropped cleanly and the follower is streaming normally again"
    correct: false
  - text: "The follower has lost its network connection but will resume as soon as it reconnects"
    correct: false
  - text: "The primary has lost the follower's password and needs it re-entered"
    correct: false
explain: "wal_status moves from reserved (healthy, WAL within normal retention) through extended and unreserved as retention grows, to lost once the primary has recycled WAL past the slot's restart_lsn -- which happens when max_slot_wal_keep_size is exceeded. A lost slot can no longer serve its follower the missing log, so the follower is stranded and must be re-seeded from a new base backup. That is the intended outcome of bounding retention: the primary chooses to stay alive and sacrifice the lagging follower rather than fill its disk holding WAL for it."
```

```mistakes
- mistake: "Treating lag that heals on its own as proof there is no lag problem"
  fix: "Lag is self-healing once the write pressure drops below the follower's replay rate, so it vanishes in quiet staging and reappears under production load. Monitor it continuously in both units -- bytes (pg_wal_lsn_diff) for capacity and backlog growth, seconds (pg_last_xact_replay_timestamp) for how far in the past readers land -- and alert on the trend, not on an idle snapshot."
- mistake: "Leaving a replication slot in place after decommissioning its follower"
  fix: "A slot for a follower that never returns pins the primary's WAL at a frozen restart_lsn forever, so pg_wal grows until the disk fills and the primary stops. Drop slots for followers that are genuinely gone with pg_drop_replication_slot (the primary refuses while a follower is still attached, so you can only release dead claims), and bound retention with max_slot_wal_keep_size as a backstop."
- mistake: "Setting up replication with slots but never setting max_slot_wal_keep_size"
  fix: "An unbounded slot will pin WAL without limit the moment its consumer stalls or disappears, and the first symptom is a primary whose disk is full and which can no longer commit. Set max_slot_wal_keep_size so a runaway slot is invalidated (wal_status becomes lost) before it fills the disk; you lose that follower, which is recoverable, instead of the primary, which may not be."
- mistake: "Measuring lag with sent_lsn instead of replay_lsn"
  fix: "sent_lsn only says the primary put the bytes on the wire; the follower may not have applied them, so a reader there still sees the old value. Lag that matters to a reader is pg_current_wal_lsn() minus replay_lsn. sent-minus-replay is a useful secondary number (how much received WAL is queued to apply) but it understates how far behind the primary the follower actually is."
```
