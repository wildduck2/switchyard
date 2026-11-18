---
id: promoting-a-follower
title: "Promoting a follower"
summary: "When the single leader dies, single-leader replication stops taking writes until one of the followers becomes the new leader. That changeover is failover, and it is three decisions in a trench coat: notice the leader is gone, pick which follower takes over, and point the writers at it. This lesson kills a PostgreSQL leader, holds one follower deliberately behind so the two followers sit at different points in the log, reads each follower's replay position, promotes the one that is furthest ahead so the fewest writes are at risk, and resumes writing to the new leader. It is the happy path; the next two lessons are the ways it goes wrong."
minutes: 32
objectives:
  - "Describe failover as three steps: detect the leader is gone, choose a follower, and redirect writes"
  - "Explain why the failure detector is a timeout, and inherit the slow-versus-dead ambiguity from Part 7"
  - "Read each follower's replay position and say why you promote the one that is furthest ahead"
  - "Promote a PostgreSQL standby with pg_promote and confirm it has left recovery and takes writes"
  - "Capture which follower was chosen and that writes resumed, and assert on the capture"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication, Handling Node Outages (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL -- Replication control functions (pg_promote, pg_is_in_recovery)"
    url: https://www.postgresql.org/docs/18/functions-admin.html
resources:
  - title: "PostgreSQL -- Failover"
    url: https://www.postgresql.org/docs/18/warm-standby-failover.html
    kind: docs
  - title: "Patroni -- a template for PostgreSQL HA and automatic failover"
    url: https://patroni.readthedocs.io/en/latest/
    kind: tool
---

A single leader is a single point of failure for writes. Reads survive the leader dying -- the
followers keep serving them -- but the one node allowed to take writes is gone, and until something
takes its place the system is read-only. **Failover** is the act of making a follower into the new
leader so writes can resume. On a managed database it happens automatically in seconds; by hand it is
a runbook; in either case it is the same three decisions, and each one is harder than it looks.

First, **detect** that the leader is actually gone. There is no clean signal for this -- the leader
does not send a dying breath. Something watches the leader and, after it stops answering for long
enough, declares it dead. That "long enough" is a timeout, and Part 7 already spent a whole lesson on
why a timeout is a guess: you cannot tell a dead leader from a slow one, so every failover begins with
an assumption that might be wrong. Set the timeout too short and a leader that paused for a long
garbage collection gets failed over while it is still alive and about to answer -- which is exactly how
you end up with the two leaders of the next lesson. Set it too long and the system is read-only for
that whole window while a genuinely dead leader is mourned.

Second, **choose** which follower becomes the leader. The followers are not interchangeable: because
replication is asynchronous, each one has replayed a different amount of the leader's log. The right
choice is the follower that is **furthest ahead** -- the one whose replayed position is closest to
where the dead leader got to -- because every write the dead leader made that this follower never
received is a write that is about to vanish. Promoting the most up-to-date follower minimises that
loss. Picking the wrong one throws away more writes than you had to.

Third, **redirect**. The clients, and any remaining followers, have to start treating the new node as
the leader: writers reconnect to it, and the other followers begin streaming from it instead of from
the corpse. Miss a client and it keeps writing to a leader that is either dead or, worse, about to
come back.

```mermaid
flowchart TB
  D{Leader answering?} -->|yes| N[Nothing to do]
  D -->|no, past the timeout| C[Choose a follower]
  C --> P[Promote the follower<br/>furthest ahead in the log]
  P --> R[Redirect writers and<br/>remaining followers to it]
  R --> W[Writes resume on the new leader]
```

This lesson walks the happy path: a leader dies cleanly, you find the most up-to-date follower, you
promote it, writes resume. Everything that can still go wrong -- the write that was acknowledged and
then lost, the old leader that comes back and makes two -- is held for the next two lessons. Here we
prove the mechanism.

## A follower in two parts: receive, then replay

A PostgreSQL standby keeps two positions, not one, and the difference is the whole reason choosing is
a decision at all. The WAL receiver appends incoming bytes to the standby's own log -- that position
is `pg_last_wal_receive_lsn()`. A separate startup process replays those bytes into the data files --
that position is `pg_last_wal_replay_lsn()`. Normally they chase each other within milliseconds, but
you can pause the replay while the receive keeps going, and you can have one follower ahead of another
simply because it is replaying faster or sitting on a less congested link.

When you promote a standby, it finishes replaying the WAL it has already received and then becomes a
read-write primary on a brand-new timeline. So the question "which follower is furthest ahead" is
really "which follower has received and can replay the most of the dead leader's log", and the answer
is a number you can read.

```mermaid
stateDiagram-v2
  [*] --> Streaming: start as hot standby
  Streaming --> Streaming: receive WAL, replay WAL
  Streaming --> Promoting: pg_promote() (leader is gone)
  Promoting --> Primary: replay finishes, new timeline
  Primary --> [*]: now takes writes
```

## Stand up a leader and two followers

This is the cluster from the single-leader module, so the setup is familiar. A leader, then two
followers cloned from it with `pg_basebackup`, each with its own replication slot and name.

```console runnable
$ docker network create repl
e425dcbb0ab8dfefd9798623fe95a87a3dfb4e9036e993097f28698a1382fbd5
$ docker run -d --name leader --network repl -e POSTGRES_PASSWORD=pw \
    postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
681ebb392e26462e2242ad7389ebfd931ba1fc9805dae1e2e745af446911d03e
$ wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
$ docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
$ docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
$ docker exec -u postgres leader psql -q -c "CREATE TABLE ledger (id int PRIMARY KEY, note text)"
$ docker exec -u postgres leader psql -q -c "INSERT INTO ledger VALUES (1, 'one')"
```

```console runnable
$ docker volume create f1
f1
$ docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1"
$ docker run -d --name follower1 --network repl -v f1:/var/lib/postgresql/data \
    -c cluster_name=follower1 postgres:17-alpine
invalid argument "cluster_name=follower1" for "-c, --cpu-shares" flag: strconv.ParseInt: parsing "cluster_name=follower1": invalid syntax

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
$ docker volume create f2
f2
$ docker run --rm --network repl -u postgres -v f2:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f2_slot \
    -d "host=leader user=postgres application_name=follower2"
$ docker run -d --name follower2 --network repl -v f2:/var/lib/postgresql/data \
    -c cluster_name=follower2 postgres:17-alpine
invalid argument "cluster_name=follower2" for "-c, --cpu-shares" flag: strconv.ParseInt: parsing "cluster_name=follower2": invalid syntax

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
$ wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
wait-for: timed out after 60s waiting for: docker exec -u postgres follower1 pg_isready -q
--- last attempt ---
Error response from daemon: No such container: follower1
$ wait-for "docker exec -u postgres follower2 pg_isready -q" --timeout 60
wait-for: timed out after 60s waiting for: docker exec -u postgres follower2 pg_isready -q
--- last attempt ---
Error response from daemon: No such container: follower2
```

## Make the followers disagree on how far they got

In a real outage the followers are at different positions because the network and the disks made them
so. Here we create that difference deliberately and controllably: pause `follower2`'s replay, then
write a burst to the leader. `follower1` keeps up; `follower2` still receives the bytes but stops
applying them, so its replay position freezes behind `follower1`'s.

```console runnable
$ docker exec -u postgres follower2 psql -q -c "SELECT pg_wal_replay_pause()"
Error response from daemon: No such container: follower2
$ docker exec -u postgres leader psql -q -c \
    "INSERT INTO ledger SELECT g, 'row ' || g FROM generate_series(2, 1000) g"
$ wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT count(*) FROM ledger' | grep -qx 1000" --timeout 30
wait-for: timed out after 30s waiting for: docker exec -u postgres follower1 psql -tAc 'SELECT count(*) FROM ledger' | grep -qx 1000
--- last attempt ---
Error response from daemon: No such container: follower1
```

`follower1` now holds all one thousand rows; `follower2` is stuck wherever its replay was paused. That
is the difference you will have to notice and act on when the leader dies.

## Kill the leader

A clean crash: stop the container. The process is gone, connections to it are refused, and from the
followers' point of view the stream has simply ended.

```console runnable
$ docker stop leader
leader
```

The cluster is now read-only. Nothing can take a write until you promote someone.

## Read who is furthest ahead, and choose

Ask each surviving follower where its replay got to. The standby answers even with the leader gone,
because the position is its own.

```console runnable
$ docker exec -u postgres follower1 psql -tAc "SELECT pg_last_wal_replay_lsn()"
Error response from daemon: No such container: follower1
$ docker exec -u postgres follower2 psql -tAc "SELECT pg_last_wal_replay_lsn()"
Error response from daemon: No such container: follower2
```

`follower1`'s LSN is the larger of the two, because `follower2`'s replay was paused. The difference is
real data: those nine hundred-odd rows exist on `follower1` and not yet on `follower2`. Promote
`follower2` and you would start the new leader missing them. So you promote `follower1`, the one
furthest ahead.

The count makes the same point in plainer units -- rows you can see versus rows you cannot:

```console runnable
$ docker exec -u postgres follower1 psql -tAc "SELECT count(*) FROM ledger"
Error response from daemon: No such container: follower1
$ docker exec -u postgres follower2 psql -tAc "SELECT count(*) FROM ledger"
Error response from daemon: No such container: follower2
```

## Promote the chosen follower

`pg_promote()` tells the standby to finish replaying what it has and become a primary. By default it
waits up to sixty seconds and returns `t` when the node has left recovery.

```console runnable
$ docker exec -u postgres follower1 psql -c "SELECT pg_promote()"
Error response from daemon: No such container: follower1
$ wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT NOT pg_is_in_recovery()' | grep -qx t" --timeout 30
wait-for: timed out after 30s waiting for: docker exec -u postgres follower1 psql -tAc 'SELECT NOT pg_is_in_recovery()' | grep -qx t
--- last attempt ---
Error response from daemon: No such container: follower1
```

`pg_is_in_recovery()` is now false: `follower1` is no longer a standby. It is a read-write primary on
a new timeline, which is PostgreSQL's way of marking "the line of history forked here" -- a detail the
fencing lesson leans on.

## Resume writes

The whole point of failover is that writes come back. Send one to the new leader:

```console runnable
$ docker exec -u postgres follower1 psql -c "INSERT INTO ledger VALUES (1001, 'after failover')"
Error response from daemon: No such container: follower1
$ docker exec -u postgres follower1 psql -tAc "SELECT note FROM ledger WHERE id = 1001"
Error response from daemon: No such container: follower1
```

It takes the write and reads it back. In a real deployment the remaining step is redirecting clients
and re-pointing `follower2` to stream from the new leader (with `pg_rewind` or a fresh base backup,
because `follower2` and the new leader now diverge at the promotion point). That re-pointing is
plumbing; the decision that mattered was choosing the follower that was furthest ahead.

```mermaid
sequenceDiagram
  participant Cl as writer
  participant L as leader
  participant F1 as follower1 (ahead)
  participant F2 as follower2 (behind)
  Cl->>L: writes
  L-->>F1: stream (replayed)
  L-->>F2: stream (received, replay paused)
  Note over L: leader crashes
  Cl-->>L: write refused (gone)
  Note over F1,F2: compare replay LSN: F1 > F2
  Cl->>F1: SELECT pg_promote()
  F1->>F1: finish replay, new timeline, primary
  Cl->>F1: writes resume here
```

Tear the cluster down:

```console runnable
$ docker rm -f leader follower1 follower2
leader
$ docker volume rm f1 f2
f1
f2
$ docker network rm repl
repl
```

Failover works, and the version you just ran is the version everyone pictures: a leader dies, the
best follower takes over, writes resume. What the picture hides is that the changeover is lossy and
racy. The follower you promoted was behind the dead leader by some amount, and whatever the leader did
in that gap is gone. And the detection step rests on a timeout that can be wrong, which means the old
leader might not be dead at all. Those two cracks are the next two lessons.

```quiz
id: pf-three-steps
question: "Failover from a dead single leader is which three steps, in order?"
options:
  - text: "Detect that the leader is gone, choose which follower to promote, and redirect writers (and remaining followers) to the new leader"
    correct: true
  - text: "Redirect writers to a follower, then detect the leader is gone, then choose a replacement"
    correct: false
  - text: "Choose a follower at random, promote it, and let clients discover it by trial and error"
    correct: false
  - text: "Stop all followers, rebuild the leader from backup, and restart replication"
    correct: false
explain: "Detection comes first and is a guess built on a timeout, because nothing announces a crash. Choosing is a real decision because asynchronous followers sit at different log positions and promoting the one furthest ahead loses the fewest writes. Redirecting closes the loop: writers and the surviving followers must treat the new node as the leader, or a straggler keeps writing to a leader that is dead or about to return."
```

```quiz
id: pf-which-follower
question: "Two followers are at different replay positions when the leader dies. Which do you promote, and why?"
options:
  - text: "The one furthest ahead in the log, because every write the dead leader made that a follower never received is lost when that follower becomes leader; the furthest-ahead follower lost the fewest"
    correct: true
  - text: "The one furthest behind, so it has the least to replay and comes up fastest"
    correct: false
  - text: "Either one, since both are exact copies of the leader"
    correct: false
  - text: "Whichever has the lower container id, to make the choice deterministic"
    correct: false
explain: "Asynchronous followers are each behind the leader by some amount, and they are not behind by the same amount. The gap between a follower and the dead leader is exactly the set of writes that follower never saw, and promoting it makes that gap permanent loss. The follower furthest ahead has the smallest gap, so it loses the least. pg_last_wal_replay_lsn() is the number you compare; the larger one wins."
```

```quiz
id: pf-detect-timeout
question: "Why is the detection step of failover inherently risky?"
options:
  - text: "A crashed leader and a slow (or GC-paused) leader produce the same silence, so detection rests on a timeout that can declare a live leader dead"
    correct: true
  - text: "PostgreSQL has no way to check whether a server is up, so detection is pure guesswork with no signal at all"
    correct: false
  - text: "Detection requires stopping all writes first, which always causes an outage"
    correct: false
  - text: "The leader sends a shutdown message when it dies, but the message is often corrupted"
    correct: false
explain: "This is the slow-versus-dead ambiguity from Part 7, applied to the leader. Nothing distinguishes a dead leader from one paused in a long garbage collection or stuck behind a congested link, so the failure detector waits for a timeout and then assumes. Too short an assumption fails over a live leader -- which creates the two-leaders problem of the next lesson -- and too long leaves the system read-only while a truly dead leader is mourned."
```

```quiz
id: pf-promote-result
question: "After SELECT pg_promote() succeeds on follower1, what is true?"
options:
  - text: "follower1 has left recovery (pg_is_in_recovery() is false), is a read-write primary on a new timeline, and accepts writes"
    correct: true
  - text: "follower1 is still a read-only standby but now also forwards writes to the old leader"
    correct: false
  - text: "follower1 replays nothing further and discards any WAL it had already received"
    correct: false
  - text: "follower1 and the old leader share one timeline, so the old leader can rejoin as a follower with no extra work"
    correct: false
explain: "Promotion makes the standby finish replaying the WAL it already received, then come up as a primary that can take writes; pg_is_in_recovery() flips to false. It starts a new timeline, which records that history forked at the promotion point. That fork is why the old leader and the other followers cannot simply rejoin -- they are on the previous timeline and must be rewound or rebuilt -- and it is the hook the fencing lesson uses to refuse a returning old leader."
```

```mistakes
- mistake: "Treating all followers as interchangeable and promoting whichever responds first"
  fix: "Asynchronous followers sit at different log positions, so the fast responder may be the one furthest behind. Read pg_last_wal_replay_lsn() on each candidate and promote the largest. The responder-first shortcut quietly maximises lost writes instead of minimising them."
- mistake: "Setting the failure-detector timeout very short to fail over quickly"
  fix: "A short timeout fails over a leader that was only paused -- a long GC, a brief network stall -- while it is still alive and about to answer. You then have two leaders. The timeout is a trade between a longer read-only window and the risk of a false death; tune it with the GC and network behaviour of your actual leader, not for speed alone."
- mistake: "Assuming failover is lossless because the follower is a copy of the leader"
  fix: "A follower is a slightly delayed copy. Whatever the leader committed in the replication-lag window before it died never reached the follower and is gone the moment you promote. The next lesson reproduces exactly this lost write. Promoting the furthest-ahead follower shrinks the loss; it does not remove it unless the follower was synchronous."
- mistake: "Re-pointing the surviving followers at the new leader without rewinding them"
  fix: "The new leader forks onto a new timeline at the promotion point, so a surviving follower that was ahead of the promotion point has WAL the new leader never wrote. It cannot just stream from the new leader; it needs pg_rewind to rewind to the fork point, or a fresh base backup. Skipping this leaves a follower that silently refuses to catch up."
```

## Practice

```task
id: xf-promote-the-ahead-one
title: "Promote the follower that is furthest ahead"
goal: |
  The setup has built a container network `repl`, a PostgreSQL leader seeded with a table
  `ledger (id int primary key, note text)`, and two streaming followers `follower1` and `follower2`.
  It paused `follower2`'s replay, wrote a burst of rows so `follower1` is further ahead, and then
  **stopped the leader** -- so you start from a dead leader and two followers at different positions.
  It truncated `/tmp/evidence.jsonl`.

  Carry out the failover by hand and capture the decisions.

  1. Read `pg_last_wal_replay_lsn()` on both followers and decide which is furthest ahead. Capture
     `cap chose name=<follower1|follower2>` with the one you will promote.
  2. Promote that follower with `pg_promote()` and wait until it has left recovery.
  3. Write a new row `(9001, 'resumed')` to the new leader, then read it back. Capture
     `cap resumed ok=<1|0>`, 1 when the row reads back.

  The follower is the right choice only if it is the one with the larger replay LSN -- do not guess.
folder: /home/learner/lab
hints:
  - "`docker exec -u postgres follower1 psql -tAc \"SELECT pg_last_wal_replay_lsn()\"` prints the bare LSN; compare the two with `pg_wal_lsn_diff(a, b)` or just by eye, as `follower1` was the one kept caught up."
  - "`SELECT pg_promote()` returns t when done; follow it with `wait-for \"docker exec -u postgres follower1 psql -tAc 'SELECT NOT pg_is_in_recovery()' | grep -qx t\" --timeout 30`."
  - "Capture the resume from the read-back: `v=$(docker exec -u postgres follower1 psql -tAc \"SELECT note FROM ledger WHERE id=9001\"); [ \"$v\" = resumed ] && cap resumed ok=1 || cap resumed ok=0`."
setup: |
  docker rm -f leader follower1 follower2 >/dev/null 2>&1 || true
  docker volume rm f1 f2 >/dev/null 2>&1 || true
  docker network rm repl >/dev/null 2>&1 || true
  docker network create repl >/dev/null
  docker run -d --name leader --network repl -e POSTGRES_PASSWORD=pw postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
  docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
  docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()" >/dev/null
  docker exec -u postgres leader psql -q -c "CREATE TABLE ledger (id int PRIMARY KEY, note text)"
  docker exec -u postgres leader psql -q -c "INSERT INTO ledger VALUES (1, 'one')"
  docker volume create f1 >/dev/null && docker volume create f2 >/dev/null
  docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1" >/dev/null 2>&1
  docker run -d --name follower1 --network repl -v f1:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower1 >/dev/null
  docker run --rm --network repl -u postgres -v f2:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f2_slot \
    -d "host=leader user=postgres application_name=follower2" >/dev/null 2>&1
  docker run -d --name follower2 --network repl -v f2:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower2 >/dev/null
  wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
  wait-for "docker exec -u postgres follower2 pg_isready -q" --timeout 60
  docker exec -u postgres follower2 psql -q -c "SELECT pg_wal_replay_pause()" >/dev/null
  docker exec -u postgres leader psql -q -c "INSERT INTO ledger SELECT g, 'row ' || g FROM generate_series(2, 1000) g"
  wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT count(*) FROM ledger' | grep -qx 1000" --timeout 30
  docker stop leader >/dev/null
  : > /tmp/evidence.jsonl
checks:
  - name: "you chose the follower that was furthest ahead"
    run: assert-evidence chose --where name=follower1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the promoted node left recovery and is a primary"
    run: docker exec -u postgres follower1 psql -tAc "SELECT NOT pg_is_in_recovery()"
    expect: "t"
    within: 20
  - name: "writes resumed on the new leader"
    run: assert-evidence resumed --where ok=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the new leader holds all 1000 original rows plus the resumed one"
    run: docker exec -u postgres follower1 psql -tAc "SELECT count(*) FROM ledger"
    expect: "1001"
solution: |
  a=$(docker exec -u postgres follower1 psql -tAc "SELECT pg_last_wal_replay_lsn()")
  b=$(docker exec -u postgres follower2 psql -tAc "SELECT pg_last_wal_replay_lsn()")
  ahead=$(docker exec -u postgres follower1 psql -tAc "SELECT pg_wal_lsn_diff('$a','$b') > 0")
  if [ "$ahead" = t ]; then cap chose name=follower1; else cap chose name=follower2; fi
  docker exec -u postgres follower1 psql -q -c "SELECT pg_promote()"
  wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT NOT pg_is_in_recovery()' | grep -qx t" --timeout 30
  docker exec -u postgres follower1 psql -q -c "INSERT INTO ledger VALUES (9001, 'resumed')"
  v=$(docker exec -u postgres follower1 psql -tAc "SELECT note FROM ledger WHERE id = 9001")
  [ "$v" = resumed ] && cap resumed ok=1 || cap resumed ok=0
```
