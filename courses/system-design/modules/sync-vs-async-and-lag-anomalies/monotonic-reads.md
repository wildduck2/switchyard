---
id: monotonic-reads
title: "Monotonic reads"
summary: "A user refreshes a page, sees a new comment, refreshes again, and the comment is gone. They have not lost their mind and nothing was deleted: the first read hit a follower that was caught up and the second read hit a follower that was further behind, so the second read is of an earlier moment than the first. Time appeared to run backwards. This is a monotonic-reads violation, and it needs two followers at different lag to happen. This lesson reproduces it with a primary and two standbys frozen at different points, then fixes it by making each user's reads monotonic -- always from a follower at least as current as the last one they read."
minutes: 32
objectives:
  - "State the monotonic-reads guarantee: a user's successive reads never move backwards in time"
  - "Explain why the violation needs at least two followers at different lag, and so cannot happen reading a single follower"
  - "Reproduce time going backwards by routing two reads to a fresh and a stale follower in turn"
  - "Fix it by pinning a user to one follower, and more generally by refusing a follower behind the last LSN that user was shown"
  - "Place monotonic reads between eventual consistency and read-your-writes in strength"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Monotonic Reads"
    url: https://dataintensive.net/
  - title: "PostgreSQL -- Hot Standby (multiple standbys, replay position)"
    url: https://www.postgresql.org/docs/18/hot-standby.html
resources:
  - title: "PostgreSQL -- WAL and LSN functions (pg_last_wal_replay_lsn)"
    url: https://www.postgresql.org/docs/18/functions-admin.html
    kind: reference
---

Read-your-writes was about a read contradicting your own *write*. Monotonic reads is about a read
contradicting your own *earlier read*. You load a page and see a value; you reload and see an older
value. From where you sit, time ran backwards -- a comment appeared and then un-appeared, a counter
went up and then down, a status flipped from "shipped" back to "processing." Nothing was deleted and
no write was lost; you simply read two different moments of the system's history, the second one
earlier than the first.

**Monotonic reads** is the guarantee that this never happens to a single user: *if a user reads some
data and then reads it again, the second read will never return a state older than the first.* It does
not promise the reads are current -- both may be stale -- only that they never go *backwards*. It is
strictly weaker than read-your-writes (it says nothing about your writes) and strictly stronger than
plain eventual consistency (which permits backwards reads). It sits in the middle, and it is often
exactly the guarantee a feed or a timeline needs: stale is tolerable, flickering is not.

## Why it takes two followers

Here is the key structural fact. Read the same follower twice and you can *never* see time go
backwards, because a single follower applies the WAL in order and its replayed position only ever
moves forward. The anomaly needs *two* followers at *different* lag: the first read lands on the
fresher one, the second read lands on the one further behind.

```mermaid
flowchart TB
  L[Leader: counter = 2] -->|streams WAL| A[Follower A: replayed, counter = 2]
  L -->|streams WAL, further behind| B[Follower B: lagging, counter = 1]
  U[User] -->|1st read, routed to A| A
  U -->|2nd read, routed to B| B
  A -->|returns 2| U
  B -->|returns 1 -- time went backwards| U
```

So monotonic reads is, at bottom, a *routing* property: keep a user's reads from ever moving to a
follower that is behind one they have already read. The simplest way to guarantee that is to not move
them at all.

## Reproduce it

This lesson needs a leader and *two* followers, frozen at different points. The practice task's setup
builds a primary `pg_primary` and two standbys `pg_fast` and `pg_slow`, both caught up to a starting
`counter = 1`. The narration below freezes `pg_slow` in the past, advances the leader, lets `pg_fast`
catch up, and then reads the two in the order that hurts.

Freeze the slow follower, then bump the counter on the leader so the followers now disagree:

Set up the primary and its followers (the practice task runs this for you):

```sh runnable
: > /tmp/evidence.jsonl
docker rm -f pg_primary pg_fast pg_slow >/dev/null 2>&1
docker network rm repl >/dev/null 2>&1
docker network create repl >/dev/null
docker run -d --name pg_primary --network repl \
  -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
  postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
wait-for --timeout 60 -- docker exec pg_primary pg_isready -U postgres -q
docker exec pg_primary sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
docker exec pg_primary psql -U postgres -c "SELECT pg_reload_conf()" >/dev/null
for n in fast slow; do
  docker run -d --name pg_$n --network repl --entrypoint /bin/bash postgres:17 -c "
    set -e
    until pg_isready -h pg_primary -U postgres -q; do sleep 1; done
    rm -rf \"\$PGDATA\"/*
    gosu postgres pg_basebackup -h pg_primary -U postgres -D \"\$PGDATA\" -Fp -Xs -R -C -S rep_$n -w
    chmod 0700 \"\$PGDATA\"
    exec gosu postgres postgres" >/dev/null
done
wait-for 'docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_stat_replication" | grep -qx 2' --timeout 120
docker exec pg_primary psql -U postgres -c "CREATE TABLE feed (id int PRIMARY KEY, counter int); INSERT INTO feed VALUES (1, 1)" >/dev/null
WLSN=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()")
for n in fast slow; do
  wait-for "docker exec pg_$n psql -U postgres -tAc \"SELECT pg_last_wal_replay_lsn() >= '$WLSN'::pg_lsn\" | grep -qx t" --timeout 30
done
```

```console runnable
$ docker exec pg_slow psql -U postgres -c "SELECT pg_wal_replay_pause()"
 pg_wal_replay_pause
---------------------

(1 row)
$ docker exec pg_primary psql -U postgres -c "UPDATE feed SET counter = 2 WHERE id = 1"
UPDATE 1
$ WLSN=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()")
$ wait-for "docker exec pg_fast psql -U postgres -tAc \"SELECT pg_last_wal_replay_lsn() >= '$WLSN'::pg_lsn\" | grep -qx t" --timeout 30
```

Now the user's first read is routed to the fresh follower and sees the new value; their second read is
routed to the stale follower and sees the old one:

```console runnable
$ docker exec pg_fast psql -U postgres -tAc "SELECT counter FROM feed WHERE id = 1"
2
$ docker exec pg_slow psql -U postgres -tAc "SELECT counter FROM feed WHERE id = 1"
1
```

`2`, then `1`. The counter went up and then down for a user who did nothing but refresh. Both
followers are correct -- `pg_slow` simply has not applied the bump yet -- and the system lost nothing.
The defect is that the user's reads were allowed to walk from a current node to a lagging one.

## Fix one: pin the user to one follower

The cheapest fix makes the routing property true by never letting it be false: send each user's reads
to the *same* follower every time, usually by hashing the user's id to a follower. One follower's
replay position only moves forward, so a user pinned to it can never read backwards. The classic
implementation is a sticky session, or a consistent hash from user id to replica.

```console runnable
$ docker exec pg_fast psql -U postgres -tAc "SELECT counter FROM feed WHERE id = 1"
2
$ docker exec pg_fast psql -U postgres -tAc "SELECT counter FROM feed WHERE id = 1"
2
```

Both reads go to `pg_fast`, both return `2`, and the sequence never decreases. The cost is uneven
load -- a hot user pins load to one follower -- and a wrinkle on failover: if the pinned follower dies
and the user is repinned to another that is further behind, they can still go backwards once, which is
why the general fix tracks position rather than identity.

## Fix two: refuse a follower behind the last LSN you showed

The general fix is the same high-water-mark idea from read-your-writes, applied to reads instead of
writes. Remember the LSN of the latest data you have *shown* this user. On the next read, only accept a
follower whose replayed position is at or past that LSN; a follower behind it would move the user
backwards, so you reject it and pick another (or wait).

```console runnable
$ SEEN=$(docker exec pg_fast psql -U postgres -tAc "SELECT pg_last_wal_replay_lsn()")
$ docker exec pg_slow psql -U postgres -tAc "SELECT pg_last_wal_replay_lsn() >= '$SEEN'::pg_lsn"
f
```

That returns `f`: `pg_slow` is behind the high-water mark, so the routing layer refuses to serve the
user's next read from it and falls back to a follower that is caught up (or the leader). The user's
reads are monotonic across *any* follower, which survives the failover case that pinning does not.
This is read-your-writes and monotonic reads unified: carry one LSN per user -- the newest thing they
have been shown -- and never route them behind it.

```mermaid
stateDiagram-v2
  [*] --> Served: read served, remember follower's replay LSN as high-water mark
  Served --> NextRead: user reads again
  NextRead --> Accept: candidate.replay_lsn >= high-water mark
  NextRead --> Reject: candidate.replay_lsn < high-water mark
  Reject --> NextRead: try another follower / the leader
  Accept --> Served: raise high-water mark, serve
```

## Capture the backwards read, then prove it monotonic

The task reproduces the violation -- two reads, the second smaller than the first -- and captures both,
then re-reads under the high-water-mark rule and captures that the stale follower is correctly refused
and the second read does not decrease. The checks assert on the captured sequence.

```task
id: mono-backwards-then-fix
title: "Make time go backwards, then forbid it"
goal: |
  The setup has built a Postgres primary `pg_primary` and two streaming standbys `pg_fast` and
  `pg_slow`, a table `feed`, and one row `(id=1, counter=1)`, with both followers caught up.

  Reproduce a read going backwards, then enforce monotonic reads.

  1. Pause WAL replay on `pg_slow` so it stays in the past.
  2. On the leader, set `counter = 2` where `id = 1`. Record the leader's LSN as your high-water
     mark (`pg_current_wal_lsn()`). Wait until `pg_fast` has replayed at or past it.
  3. The user's first read goes to `pg_fast`: read `counter`, it is `2`. Capture it as event `naive`
     with fields `seq=1` and `v=<value>`.
  4. The user's second read goes to `pg_slow`: read `counter`, it is `1`. Capture it as event
     `naive` with fields `seq=2` and `v=<value>`. That is the backwards read.
  5. Now enforce the rule. Check whether `pg_slow` has replayed at or past your high-water mark
     (`SELECT pg_last_wal_replay_lsn() >= '<mark>'::pg_lsn` on `pg_slow`) -- it has not, so it is
     `f`. Serve the user's next read from a follower that *is* caught up (`pg_fast`): read `counter`,
     it is `2`. Capture it as event `monotonic` with fields `seq=2`, `v=<value>` and
     `rejected_slow=<the f/t answer>`.
  6. Resume replay on `pg_slow`.
hints:
  - "Store each read in a shell variable with `-tAc`, then `cap naive seq=1 v=$VAR`."
  - "A pg_lsn comparison `SELECT a >= '<lsn>'::pg_lsn` returns t or f; capture that answer as `rejected_slow`."
  - "The backwards read is seq=2 v=1 under event naive; the fixed read is seq=2 v=2 under event monotonic."
  - "`assert-evidence naive --where v=1` finds the backwards read only if you captured it."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg_primary pg_fast pg_slow >/dev/null 2>&1
  docker network rm repl >/dev/null 2>&1
  docker network create repl >/dev/null
  docker run -d --name pg_primary --network repl \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
    postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for --timeout 60 -- docker exec pg_primary pg_isready -U postgres -q
  docker exec pg_primary sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
  docker exec pg_primary psql -U postgres -c "SELECT pg_reload_conf()" >/dev/null
  for n in fast slow; do
    docker run -d --name pg_$n --network repl --entrypoint /bin/bash postgres:17 -c "
      set -e
      until pg_isready -h pg_primary -U postgres -q; do sleep 1; done
      rm -rf \"\$PGDATA\"/*
      gosu postgres pg_basebackup -h pg_primary -U postgres -D \"\$PGDATA\" -Fp -Xs -R -C -S rep_$n -w
      chmod 0700 \"\$PGDATA\"
      exec gosu postgres postgres" >/dev/null
  done
  wait-for --timeout 120 -- sh -c 'docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_stat_replication" | grep -qx 2'
  docker exec pg_primary psql -U postgres -c "CREATE TABLE feed (id int PRIMARY KEY, counter int); INSERT INTO feed VALUES (1, 1)" >/dev/null
  WLSN=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()")
  for n in fast slow; do
    wait-for --timeout 30 -- sh -c "docker exec pg_$n psql -U postgres -tAc \"SELECT pg_last_wal_replay_lsn() >= '$WLSN'::pg_lsn\" | grep -qx t"
  done
checks:
  - name: "The naive sequence went backwards: first read 2, second read 1"
    run: assert-evidence naive --where v=2 >/dev/null && assert-evidence naive --where v=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The stale follower was correctly refused by the high-water-mark rule"
    run: assert-evidence monotonic --where rejected_slow=f >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Under the rule the second read did not go backwards -- it stayed at 2"
    run: assert-evidence monotonic --where v=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec pg_slow psql -U postgres -c "SELECT pg_wal_replay_pause()"
  docker exec pg_primary psql -U postgres -c "UPDATE feed SET counter = 2 WHERE id = 1"
  MARK=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()")
  wait-for --timeout 30 -- sh -c "docker exec pg_fast psql -U postgres -tAc \"SELECT pg_last_wal_replay_lsn() >= '$MARK'::pg_lsn\" | grep -qx t"
  R1=$(docker exec pg_fast psql -U postgres -tAc "SELECT counter FROM feed WHERE id = 1")
  cap naive seq=1 v=$R1
  R2=$(docker exec pg_slow psql -U postgres -tAc "SELECT counter FROM feed WHERE id = 1")
  cap naive seq=2 v=$R2
  SLOWOK=$(docker exec pg_slow psql -U postgres -tAc "SELECT pg_last_wal_replay_lsn() >= '$MARK'::pg_lsn")
  R2B=$(docker exec pg_fast psql -U postgres -tAc "SELECT counter FROM feed WHERE id = 1")
  cap monotonic seq=2 v=$R2B rejected_slow=$SLOWOK
  docker exec pg_slow psql -U postgres -c "SELECT pg_wal_replay_resume()"
```

Tear it down before the next lesson:

```console runnable
$ docker rm -f pg_primary pg_fast pg_slow
pg_primary
pg_fast
pg_slow
$ docker network rm repl
repl
```

Monotonic reads is the guarantee against flicker, and its mechanism is a straight generalisation of
the one from read-your-writes: a per-user high-water mark, and a refusal to route behind it. The one
new idea is *why* it needs two followers -- a single ordered stream can never show you an earlier state
than it already showed you. That observation is the hinge of the next lesson, where the problem is not
one data item read twice, but two *different* data items -- a question and its answer -- read from two
independent streams that lag at different rates, so the answer can arrive before the question.

```quiz
id: mono-definition
question: "What does monotonic reads guarantee, and how does it rank against read-your-writes and eventual consistency?"
options:
  - text: "A user's successive reads never move backwards in time (though both may be stale); it is stronger than eventual consistency and weaker than read-your-writes"
    correct: true
  - text: "A user's reads are always the current value on the leader; it is the strongest guarantee of the three"
    correct: false
  - text: "A user always sees their own writes; it is just another name for read-your-writes"
    correct: false
  - text: "All users see writes in the same order; it is weaker than eventual consistency"
    correct: false
explain: "Monotonic reads forbids going backwards, nothing more: both of a user's reads may be behind the leader, as long as the second is not older than the first. That is weaker than read-your-writes, which additionally requires you to see your own writes, and stronger than eventual consistency, which permits backwards reads entirely. It is the sweet spot for feeds and timelines: being a little stale is fine, flickering between states is not."
```

```quiz
id: mono-two-followers
question: "Why can a monotonic-reads violation not happen if a user reads the same single follower twice?"
options:
  - text: "A single follower applies the WAL in order and its replayed position only moves forward, so a later read of it can never reflect an earlier state than an earlier read"
    correct: true
  - text: "A single follower is always perfectly in sync with the leader, so there is no staleness to go backwards from"
    correct: false
  - text: "Postgres locks the row across the two reads, preventing any change"
    correct: false
  - text: "It can happen on a single follower too, whenever the leader rolls back a transaction"
    correct: false
explain: "The violation is fundamentally about routing to two followers at different lag. One follower's state is a monotonically advancing prefix of the leader's history: it never un-applies WAL, so whatever it showed you once it will still show (or something newer) next time. Route the two reads to two followers, though, and the second can be the one further behind -- that is the only way time appears to reverse. This is exactly why 'pin the user to one follower' is a complete fix for monotonic reads."
```

```quiz
id: mono-pin-vs-lsn
question: "Pinning a user to one follower fixes monotonic reads cheaply. What case does the LSN high-water-mark fix handle that pinning does not?"
options:
  - text: "Failover: if the pinned follower dies and the user is repinned to one further behind, pinning lets them go backwards once, whereas refusing any follower behind the last LSN shown never does"
    correct: true
  - text: "Pinning cannot handle more than one user at a time, while the LSN fix can"
    correct: false
  - text: "The LSN fix eliminates replication lag, which pinning leaves in place"
    correct: false
  - text: "Pinning requires synchronous replication and the LSN fix does not"
    correct: false
explain: "Pinning works because one follower only moves forward -- but that assumption breaks the moment the user is moved to a different follower, which happens on failover or rebalancing. If the new follower is further behind than the old one was, the user's next read goes backwards exactly once. Tracking the LSN of the newest data the user has been shown and refusing any follower behind it survives that: it is a property of position, not of identity, so it holds across whichever follower serves the next read. Both also share the uneven-load drawback that the leader-read and sticky approaches have, but only the LSN version is robust to repinning."
```

```quiz
id: mono-mechanism
question: "A user's first read was served from a follower at replay LSN X. What rule makes their subsequent reads monotonic across any follower?"
options:
  - text: "Remember X as a per-user high-water mark and serve the next read only from a follower whose replay LSN is at or past X, falling back to another follower or the leader otherwise"
    correct: true
  - text: "Serve the next read only from a follower whose replay LSN is strictly less than X, to balance load"
    correct: false
  - text: "Serve the next read from whichever follower has the lowest current load, ignoring LSN"
    correct: false
  - text: "Block all writes on the leader until every follower has replayed past X"
    correct: false
explain: "The high-water mark X is the newest point this user has been shown. A follower at or past X has certainly applied everything the user already saw, so reading from it cannot move them backwards; a follower behind X might, so it is refused. Picking the follower with the lowest LSN would guarantee the violation, and ignoring LSN entirely is the broken default. Blocking writes would fix it by brute force but throws away the entire benefit of asynchronous replication -- the point is to make reads lag-aware, not to remove the lag."
```
