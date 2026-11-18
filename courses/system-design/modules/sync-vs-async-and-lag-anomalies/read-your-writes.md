---
id: read-your-writes
title: "Read-your-writes"
summary: "A user updates their profile, the page reloads, and the old value is back. They did not imagine it: the write went to the leader, the reload read from a lagging follower, and the follower had not applied the write yet. This is the broken promise of read-your-writes consistency, the weakest guarantee a logged-in user expects without knowing its name. This lesson reproduces it deterministically on a Postgres primary and standby, then fixes it two ways -- read the writer's own data from the leader for a short window, and the more general technique of remembering the write's LSN and only reading from a follower that has caught up past it."
minutes: 32
objectives:
  - "State the read-your-writes (read-after-write) guarantee and who needs it: a user reading data they themselves just submitted"
  - "Reproduce a user not seeing their own write by routing the write to the leader and the read to a lagging follower"
  - "Fix it by routing a user's reads of their own data to the leader for a window after they write"
  - "Fix it more generally by capturing the write's LSN and reading only from a follower that has replayed past it"
  - "Explain why read-your-writes is per-user and does not require the follower to be globally current"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Reading Your Own Writes"
    url: https://dataintensive.net/
  - title: "PostgreSQL -- Hot Standby (querying a standby, replay position)"
    url: https://www.postgresql.org/docs/18/hot-standby.html
resources:
  - title: "PostgreSQL -- WAL and LSN functions (pg_current_wal_lsn, pg_last_wal_replay_lsn)"
    url: https://www.postgresql.org/docs/18/functions-admin.html
    kind: reference
---

Of all the consistency guarantees, this is the one a user notices in their gut before they could name
it. They change their display name, the page refreshes, and the old name is sitting there. Nothing is
corrupted, nothing is lost, and if they refresh again a second later it is fine -- but for that one
moment the system told them their own action did not happen. That is a trust-destroying bug out of all
proportion to its size, and it comes for free the moment you add a read replica and route reads to it
without thinking.

**Read-your-writes consistency** (also called read-after-write) is the guarantee that fixes it: *if a
user has made a write, then any subsequent read by that same user will see that write.* Notice how
narrow it is. It says nothing about writes made by other users -- a reader may still see other people's
changes late. It only promises that you see *your own* changes. That narrowness is the whole reason it
is cheap enough to provide: you do not have to make the follower globally current, you only have to
make sure *this* reader does not read behind *their* own last write.

## Why the default breaks it

The default, once you have a follower, is to send writes to the leader (only the leader takes writes)
and spread reads across followers to share the load. For writes by other people, served to this
reader, lag is invisible and harmless -- the reader never knew the write happened, so seeing it a
second late is fine. For the reader's *own* write, lag is a direct contradiction of something they
personally just did.

```mermaid
flowchart TB
  U[User] -->|1. UPDATE name| L[Leader]
  L -.->|async, still in flight| F[Follower]
  U -->|2. SELECT name| F
  F -->|returns the OLD name| U
  L -->|has the NEW name| X[(but the read never went here)]
```

The two arrows from the user go to two different nodes. The write landed on the leader; the read
landed on a follower that has not yet applied it. Both nodes are behaving correctly. The bug is in the
*routing*: the reader's own write and the reader's own read were sent to nodes that disagree, with no
one ensuring the read-side node was current enough.

## Reproduce it

Stand up a leader and a standby, the same shape as the previous lesson, and give a user a profile row.
(The setup for the practice task at the end does this for you; the commands here are the narration.)

Set up the primary and its followers (the practice task runs this for you):

```sh runnable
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
wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT pg_is_in_recovery()" 2>/dev/null | grep -qx t' --timeout 90
wait-for 'docker exec pg_primary psql -U postgres -tAc "SELECT count(*) FROM pg_stat_replication" | grep -qx 1' --timeout 90
```

```console runnable
$ docker exec pg_primary psql -U postgres -c "CREATE TABLE profile (user_id int PRIMARY KEY, name text); INSERT INTO profile VALUES (1, 'Ada')"
CREATE TABLE
INSERT 0 1
$ wait-for 'docker exec pg_rep psql -U postgres -tAc "SELECT name FROM profile WHERE user_id=1" | grep -qx Ada' --timeout 30
```

Now play the user. They rename themselves on the leader, then the page reloads and reads from the
follower -- but we freeze the follower first with the pause lever so the lag window is guaranteed open
at the instant of the read:

```console runnable
$ docker exec pg_rep     psql -U postgres -c "SELECT pg_wal_replay_pause()"
 pg_wal_replay_pause
---------------------

(1 row)
$ docker exec pg_primary psql -U postgres -c "UPDATE profile SET name = 'Ada Lovelace' WHERE user_id = 1"
UPDATE 1
$ docker exec pg_rep     psql -U postgres -tAc "SELECT name FROM profile WHERE user_id = 1"
Ada
```

The follower returns `Ada`. The user renamed themselves and the very next read told them they did not.
The leader, of course, has the new name:

```console runnable
$ docker exec pg_primary psql -U postgres -tAc "SELECT name FROM profile WHERE user_id = 1"
Ada Lovelace
```

That is the anomaly, reproduced on demand. It is not subtle once you can hold the window open, and it
is exactly what a user hits when the follower is a few seconds behind under load and they are quick
with the reload.

## Fix one: read your own data from the leader

The simplest fix follows straight from the definition. The guarantee is only about the reader's *own*
data, so route a user's reads of data they might have just written *to the leader*, and everyone
else's reads to the followers. In practice: for a short window after a user writes (say, a minute),
or for the specific rows they own (their own profile, their own orders), read from the leader; for
everything else, read from a follower.

```console runnable
$ docker exec pg_primary psql -U postgres -tAc "SELECT name FROM profile WHERE user_id = 1"
Ada Lovelace
```

The read goes to the leader, which always has the user's latest write, so read-your-writes holds by
construction. The cost is that the leader now serves some reads, which is the load you added the
follower to shed -- so you scope it as tightly as you can: only this user, only their own rows, only
for a window after a write.

## Fix two: remember the LSN, read a follower that has caught up

The leader-read fix throws reads back at the leader. The more scalable fix keeps reads on the
followers but makes the routing *lag-aware*. When the user writes, capture the LSN that write
committed at. On the read, only accept a follower whose replayed position is at or past that LSN; if
no follower is caught up yet, wait briefly or fall back to the leader.

First, resume replay (in real life you never pause it; here we undo the forced window). Capture the
write position and wait for the follower to reach it, then read:

```console runnable
$ docker exec pg_rep psql -U postgres -c "SELECT pg_wal_replay_resume()"
 pg_wal_replay_resume
----------------------

(1 row)
$ WLSN=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()")
$ wait-for "docker exec pg_rep psql -U postgres -tAc \"SELECT pg_last_wal_replay_lsn() >= '$WLSN'::pg_lsn\" | grep -qx t" --timeout 30
$ docker exec pg_rep psql -U postgres -tAc "SELECT name FROM profile WHERE user_id = 1"
Ada Lovelace
```

Now the follower returns `Ada Lovelace`, because you only read it once it had provably replayed past
the user's write. This is the technique that scales: reads stay on the followers, and the only thing
the application carries is one LSN (a small opaque token) per user, checked against the follower's
replay position before trusting it. A load balancer that tracks each follower's replay LSN can route
the read to any follower already past the token, and only stall the rare reader whose write is newer
than every follower.

```mermaid
stateDiagram-v2
  [*] --> Wrote: user writes on leader
  Wrote --> HaveToken: capture commit LSN as token
  HaveToken --> CheckFollower: read request arrives
  CheckFollower --> ServeFollower: follower.replay_lsn >= token
  CheckFollower --> Wait: follower behind token
  Wait --> CheckFollower: poll / try another follower
  Wait --> ServeLeader: window exceeded, fall back to leader
  ServeFollower --> [*]
  ServeLeader --> [*]
```

## Capture the anomaly, then prove the fix

The practice task does both halves. It opens the window with the pause lever, has the user write, reads
the follower while it is behind and captures that stale read as evidence -- that is the reproduced
anomaly. Then it applies the LSN fix: resume replay, wait for the follower to reach the write's LSN,
read again, and capture that read. The checks assert the first read was stale and the second honoured
read-your-writes, both from the captured evidence rather than from a live race.

```task
id: ryw-break-then-fix
title: "Break read-your-writes, then enforce it by LSN"
goal: |
  The setup has built a Postgres primary `pg_primary` with a streaming standby `pg_rep`, a table
  `profile`, and one row `(user_id=1, name='Ada')`, with the follower already caught up.

  Play the user, break the guarantee, then enforce it.

  1. Pause WAL replay on the follower so the lag window stays open.
  2. On the leader, rename the user: set `name = 'Ada Lovelace'` where `user_id = 1`.
  3. Read `name` from the follower while it is paused. It is still `'Ada'`. Capture it as event
     `reload` with field `name=<what you read>` and field `stage=before`.
  4. Capture the leader's current LSN right after the write as your token (`pg_current_wal_lsn()`).
  5. Resume replay. Wait until the follower's `pg_last_wal_replay_lsn()` is at or past your token,
     then read `name` from the follower again. Now it is `'Ada Lovelace'`. Capture it as event
     `reload` with field `name=<what you read>` and field `stage=after`.

  Capture the two reads with `cap`; the checks assert on the captured evidence.
hints:
  - "A pg_lsn compares with >=: `SELECT pg_last_wal_replay_lsn() >= '<token>'::pg_lsn` returns t once the follower has caught up."
  - "Read a scalar with `-tAc`, store it, then `cap reload name=\"$VAR\" stage=before` -- quote the name because it contains a space."
  - "`cap` writes one JSON line per call; call it twice, once per stage."
  - "`assert-evidence reload --where stage=before` filters to the first capture; add a second assert on name."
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
  docker exec pg_primary psql -U postgres -c "CREATE TABLE profile (user_id int PRIMARY KEY, name text); INSERT INTO profile VALUES (1, 'Ada')" >/dev/null
  wait-for --timeout 30 -- sh -c 'docker exec pg_rep psql -U postgres -tAc "SELECT name FROM profile WHERE user_id=1" | grep -qx Ada'
checks:
  - name: "Before the fix, the user's reload showed the stale name from the follower"
    run: assert-evidence reload --where stage=before >/dev/null && assert-evidence reload --where name=Ada >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "After waiting for the follower to reach the write LSN, the reload showed the new name"
    run: assert-evidence reload --where stage=after >/dev/null && assert-evidence reload --where name="Ada Lovelace" >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The follower really did catch up to the leader"
    run: sh -c 'docker exec pg_rep psql -U postgres -tAc "SELECT name FROM profile WHERE user_id = 1"'
    expect: "Ada Lovelace"
    within: 20
solution: |
  docker exec pg_rep psql -U postgres -c "SELECT pg_wal_replay_pause()"
  docker exec pg_primary psql -U postgres -c "UPDATE profile SET name = 'Ada Lovelace' WHERE user_id = 1"
  BEFORE=$(docker exec pg_rep psql -U postgres -tAc "SELECT name FROM profile WHERE user_id = 1")
  cap reload name="$BEFORE" stage=before
  WLSN=$(docker exec pg_primary psql -U postgres -tAc "SELECT pg_current_wal_lsn()")
  docker exec pg_rep psql -U postgres -c "SELECT pg_wal_replay_resume()"
  wait-for --timeout 30 -- sh -c "docker exec pg_rep psql -U postgres -tAc \"SELECT pg_last_wal_replay_lsn() >= '$WLSN'::pg_lsn\" | grep -qx t"
  AFTER=$(docker exec pg_rep psql -U postgres -tAc "SELECT name FROM profile WHERE user_id = 1")
  cap reload name="$AFTER" stage=after
```

Tear the cluster down before the next lesson:

```console runnable
$ docker rm -f pg_primary pg_rep
pg_primary
pg_rep
$ docker network rm repl
repl
```

Read-your-writes is the first and most human of the lag anomalies, and it sets the pattern for the
other two. The system did not lose anything; it told a reader a true fact about a stale moment that
contradicted something the reader knew to be newer. The fix is never to eliminate lag -- you cannot --
but to make the *routing* aware of it: send the reader somewhere current enough for what this
particular reader needs to see. The next lesson widens the frame from one read to two, where the
contradiction is not against your own write but against your own previous read.

```quiz
id: ryw-definition
question: "What exactly does read-your-writes (read-after-write) consistency promise?"
options:
  - text: "If a user has made a write, that same user's later reads will reflect it; it says nothing about how promptly the user sees other users' writes"
    correct: true
  - text: "Every user sees every write as soon as it is committed on the leader"
    correct: false
  - text: "All followers are kept byte-for-byte identical to the leader at all times"
    correct: false
  - text: "A read always returns the value with the highest timestamp across the whole cluster"
    correct: false
explain: "The guarantee is deliberately per-user and per-their-own-data. That narrowness is what makes it affordable: you do not have to make any follower globally current, you only have to ensure this reader is not shown a state older than their own last write. Other people's writes can still arrive late at this reader without violating read-your-writes -- that is a different (stronger) guarantee. Confusing read-your-writes with 'everyone sees everything immediately' leads people to think it requires synchronous replication, which it does not."
```

```quiz
id: ryw-cause
question: "A user updates their profile on the leader and the immediate reload shows the old value. Nothing is corrupted. What happened?"
options:
  - text: "The write went to the leader and the reload was routed to a follower that had not yet replayed the write; the two nodes are both correct and the routing failed to account for lag"
    correct: true
  - text: "The UPDATE silently failed on the leader, so there was never a new value to read"
    correct: false
  - text: "The follower is corrupted and must be rebuilt from a fresh base backup"
    correct: false
  - text: "Two users wrote at once and one overwrote the other"
    correct: false
explain: "This is pure routing-versus-lag. The leader took the write; the reload read a follower still inside the lag window for that write, so it honestly returned the pre-write state. There is no corruption and no lost write -- a reload a moment later succeeds. The defect is that the reader's own write and the reader's own read were sent to nodes that disagreed, with nothing ensuring the read node was current enough for this reader."
```

```quiz
id: ryw-leader-read
question: "One fix routes a user's reads of their own data to the leader for a window after they write. What is the main cost, and why is the window scoped tightly?"
options:
  - text: "The leader serves some read load -- the very load the follower was added to shed -- so you limit it to this user, their own rows, and a short post-write window to keep most reads on followers"
    correct: true
  - text: "It makes writes slower because the leader must now replicate synchronously"
    correct: false
  - text: "It permanently disables the follower, so it no longer helps with anything"
    correct: false
  - text: "It can lose the user's write if the leader fails before the read"
    correct: false
explain: "Reading from the leader guarantees read-your-writes trivially, because the leader always has the user's latest write. The price is that those reads no longer offload to the follower, which is the whole point of having one. So you scope it: only the writer, only the rows they could have just written, only for a window after a write (after which the followers are certainly caught up). It changes nothing about write latency and it does not touch the follower's existence -- it just sends a small, well-chosen slice of reads to the leader."
```

```quiz
id: ryw-lsn-token
question: "The scalable fix captures the write's LSN as a token and only reads from a follower whose replay position is at or past it. Why does this keep reads on followers while still honouring read-your-writes?"
options:
  - text: "The token names the exact point the reader must not read behind; any follower already past that LSN provably contains the reader's write, so reads can go to any such follower and only stall when no follower has caught up yet"
    correct: true
  - text: "The token forces all followers to replay faster, eliminating lag entirely"
    correct: false
  - text: "The token is a lock that blocks other users from writing until the reader has read"
    correct: false
  - text: "The token makes the follower read from the leader instead of its own storage"
    correct: false
explain: "The LSN is a small opaque high-water mark: 'you have seen up to here, do not show this reader anything older.' A follower whose pg_last_wal_replay_lsn() is at or past the token has definitely applied the reader's write, so serving the read from it satisfies read-your-writes without touching the leader. Reads stay distributed across whichever followers are current enough; the only reader who stalls (or falls back to the leader) is one whose write is newer than every follower's replay position, which is rare and brief. This is exactly how a lag-aware load balancer routes."
```
