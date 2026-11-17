---
id: consistent-prefix-reads
title: "Consistent prefix reads"
summary: "An observer sees the answer to a question before they see the question -- 'about ten seconds' arrives on their screen before 'how far away are you?'. Nothing is lost and both messages are real, but causality has been violated: an effect became visible before its cause. This happens when two causally-related writes live on two independently-replicated partitions that lag at different rates, so this is the one lag anomaly that single-leader replication to one follower cannot produce. This lesson reproduces it across two Postgres shards, then shows the prefix guarantee restored the honest way -- by keeping causally-related writes on one ordered stream."
minutes: 34
objectives:
  - "State the consistent-prefix-reads guarantee: if writes happen in an order, anyone who sees them sees them in that order"
  - "Explain why the violation requires two independently-replicated partitions and cannot occur reading one ordered stream"
  - "Reproduce an answer becoming visible before its question across two shards lagging at different rates"
  - "Restore the prefix by co-locating causally-related writes on a single partition, and name the alternative (tracking causal dependencies)"
  - "Connect this anomaly to partitioning: it is the cost of splitting one ordered history into many"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistent Prefix Reads"
    url: https://dataintensive.net/
  - title: "PostgreSQL -- Hot Standby (per-partition replication streams)"
    url: https://www.postgresql.org/docs/18/hot-standby.html
resources:
  - title: "Time, Clocks, and the Ordering of Events in a Distributed System (Lamport, 1978)"
    url: https://dataintensive.net/references.html
    kind: reference
    note: "The happened-before relation that makes 'the answer before its question' a causality violation rather than a mere race."
---

The first two anomalies were about one data item: your own write read back, or one value read twice.
This one is about two *different* items that are causally linked -- a question and its answer, an order
and its shipment, a post and its reply. The order they happened in carries meaning, and when a reader
sees them out of that order the result is not merely stale, it is *nonsensical*:

> **Mr Poons:** How far are you ahead of me now?
> **Mrs Cake:** About ten seconds.

Read in that order it is a normal exchange. But if the answer reaches an observer before the question
does, they see Mrs Cake volunteer "about ten seconds" to no one, and then Mr Poons ask a question she
has apparently already answered. An effect appeared before its cause.

**Consistent prefix reads** is the guarantee that forbids this: *if a sequence of writes happens in a
certain order, then anyone reading those writes sees them in the same order.* The name is the
mechanism -- a reader may be behind, but what they see is always a *prefix* of the true history, never
a later event without the earlier ones it depended on. Stale is allowed; out-of-order is not.

## Why one follower can never do this

Here is the structural fact that makes this anomaly different from the other two. Replicate one
leader to one follower and the follower applies the WAL strictly in order; its visible state is always
a prefix of the leader's history. The question was written before the answer, so it has an earlier
position in that one log, and the follower cannot have applied the answer without having first applied
the question. On a single ordered stream, consistent prefix reads come *for free*.

The violation needs the history to be *split*. The moment the question and the answer live on two
different partitions -- two shards, each with its own leader and its own follower, each replicating on
its own clock -- there is no longer one order to be a prefix of. The shard holding the answer can be
caught up while the shard holding the question lags, and an observer reading both followers sees the
answer and not the question.

```mermaid
flowchart TB
  subgraph Shard A -- the question
    LA[Leader A: 'how far ahead?'] -->|lagging stream| FA[Follower A: empty]
  end
  subgraph Shard B -- the answer
    LB[Leader B: 'about ten seconds'] -->|caught-up stream| FB[Follower B: has the answer]
  end
  O[Observer] -->|reads| FA
  O -->|reads| FB
  FB -->|sees the answer| O
  FA -->|does NOT see the question| O
```

So this is the anomaly that *partitioning* buys you. Sharding splits one ordered history into many
independent ones precisely so they can scale independently -- and independent replication is exactly
what lets their followers drift out of causal order relative to each other.

## Reproduce it across two shards

The practice task builds two independent Postgres shards: `pg_a` with its follower `pg_a_rep` (the
question lives here) and `pg_b` with its follower `pg_b_rep` (the answer lives here), each a complete
leader-follower pair replicating on its own. Both followers start caught up and empty.

Freeze the question's follower, then write the question on shard A and the answer on shard B, in that
causal order:

Set up the primary and its followers (the practice task runs this for you):

```sh runnable
: > /tmp/evidence.jsonl
docker rm -f pg_a pg_a_rep pg_b pg_b_rep >/dev/null 2>&1
docker network rm repl >/dev/null 2>&1
docker network create repl >/dev/null
for s in a b; do
  docker run -d --name pg_$s --network repl \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
    postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
done
for s in a b; do
  wait-for --timeout 60 -- docker exec pg_$s pg_isready -U postgres -q
  docker exec pg_$s sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
  docker exec pg_$s psql -U postgres -c "SELECT pg_reload_conf()" >/dev/null
done
for s in a b; do
  docker run -d --name pg_${s}_rep --network repl --entrypoint /bin/bash postgres:17 -c "
    set -e
    until pg_isready -h pg_$s -U postgres -q; do sleep 1; done
    rm -rf \"\$PGDATA\"/*
    gosu postgres pg_basebackup -h pg_$s -U postgres -D \"\$PGDATA\" -Fp -Xs -R -C -S rep_$s -w
    chmod 0700 \"\$PGDATA\"
    exec gosu postgres postgres" >/dev/null
done
for s in a b; do
  wait-for "docker exec pg_$s psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_replication\" | grep -qx 1" --timeout 120
  docker exec pg_$s psql -U postgres -c "CREATE TABLE qa (kind text, body text)" >/dev/null
done
for s in a b; do
  wait-for "docker exec pg_${s}_rep psql -U postgres -tAc \"SELECT to_regclass('qa') IS NOT NULL\" | grep -qx t" --timeout 30
done
```

```console runnable
$ docker exec pg_a_rep psql -U postgres -c "SELECT pg_wal_replay_pause()"
 pg_wal_replay_pause
---------------------

(1 row)
$ docker exec pg_a psql -U postgres -c "INSERT INTO qa (kind, body) VALUES ('q', 'how far ahead?')"
INSERT 0 1
$ docker exec pg_b psql -U postgres -c "INSERT INTO qa (kind, body) VALUES ('a', 'about ten seconds')"
INSERT 0 1
```

Wait for the answer's follower to catch up (it is not paused), then have the observer read both
followers. The answer is there; the question is not:

```console runnable
$ wait-for "docker exec pg_b_rep psql -U postgres -tAc \"SELECT count(*) FROM qa WHERE kind='a'\" | grep -qx 1" --timeout 30
$ docker exec pg_b_rep psql -U postgres -tAc "SELECT body FROM qa WHERE kind = 'a'"
about ten seconds
$ docker exec pg_a_rep psql -U postgres -tAc "SELECT count(*) FROM qa WHERE kind = 'q'"
0
```

The observer reads `about ten seconds` from shard B's follower and a count of `0` from shard A's
follower: the answer with no question. Causality is inverted, and no node is misbehaving -- shard A's
follower is simply further behind than shard B's. Resume the paused follower and the question appears,
too late to help the observer who already read:

```console runnable
$ docker exec pg_a_rep psql -U postgres -c "SELECT pg_wal_replay_resume()"
 pg_wal_replay_resume
----------------------

(1 row)
$ wait-for "docker exec pg_a_rep psql -U postgres -tAc \"SELECT count(*) FROM qa WHERE kind='q'\" | grep -qx 1" --timeout 30
```

## Restore the prefix: one stream for causally-related writes

You cannot fix this by making the two shards replicate in lockstep -- that would throw away the
independence that is the entire point of sharding. The honest fix is to stop splitting the things that
must stay ordered: **keep causally-related writes on the same partition.** Put the question and its
answer on one shard, and they share one ordered WAL again, so any follower's view of them is a prefix
-- the answer cannot be visible without the question.

Co-locate the conversation on shard A and watch its single follower. Whatever point its replay has
reached, the answer (written second, later in the log) is never present without the question (written
first, earlier in the log):

```console runnable
$ docker exec pg_a psql -U postgres -c "INSERT INTO qa (kind, body) VALUES ('q','where are you?'); INSERT INTO qa (kind, body) VALUES ('a','almost there')"
INSERT 0 1
INSERT 0 1
$ docker exec pg_a_rep psql -U postgres -tAc "SELECT count(*) FILTER (WHERE kind='q') AS q, count(*) FILTER (WHERE kind='a') AS a FROM qa"
2|1
```

However far behind that follower is, you will never see `a` without `q`, because applying the answer's
WAL record requires having applied everything before it, and the question is before it. The guarantee
is restored not by fighting lag but by not splitting the order in the first place.

```mermaid
stateDiagram-v2
  [*] --> Empty: follower behind both writes
  Empty --> HasQuestion: replay applies 'q' (earlier LSN)
  HasQuestion --> HasBoth: replay applies 'a' (later LSN)
  HasBoth --> [*]
  note right of Empty: never a state with 'a' but not 'q' -- one ordered stream has no such prefix
```

The alternative, when you genuinely cannot co-locate, is to carry the causal dependency with the data
and refuse to show an effect until its cause is visible -- the reader checks "has the question's write
been applied here?" before displaying the answer. That is what causal-consistency systems and vector
clocks do, and it is the subject of a later part. Co-location is the cheap answer; dependency tracking
is the general one.

## Capture the inversion, then prove the prefix holds

The task reproduces the cross-shard inversion -- answer visible, question not -- and captures it as a
violation, then co-locates both writes on one shard and samples the single follower repeatedly,
capturing that *no* sample ever shows the answer without the question. The checks assert the violation
happened across shards and never happens on one stream.

```task
id: prefix-invert-then-restore
title: "See the answer before the question, then forbid it"
goal: |
  The setup has built two independent Postgres shards: `pg_a` with follower `pg_a_rep`, and `pg_b`
  with follower `pg_b_rep`. Each shard has a table `qa (kind text, body text)`, empty, with its
  follower caught up.

  Part 1 -- reproduce the inversion across two shards.

  1. Pause WAL replay on `pg_a_rep` (the shard that will hold the question).
  2. Write the question on shard A: `INSERT INTO qa (kind, body) VALUES ('q', 'how far ahead?')`.
  3. Write the answer on shard B: `INSERT INTO qa (kind, body) VALUES ('a', 'about ten seconds')`.
  4. Wait until `pg_b_rep` has the answer (count of `kind='a'` is 1).
  5. As the observer, read from the followers: count `kind='a'` on `pg_b_rep` (it is 1) and count
     `kind='q'` on `pg_a_rep` (it is 0). Let `violated=1` when the answer is present and the question
     is absent, else 0. Capture event `cross_shard` with fields `q=<q count>`, `a=<a count>` and
     `violated=<0 or 1>`.
  6. Resume replay on `pg_a_rep`.

  Part 2 -- restore the prefix on one shard.

  7. Clear both tables (`TRUNCATE qa` on `pg_a` and on `pg_b`) and let the followers catch up to empty.
  8. Pause `pg_a_rep`, then write BOTH messages on shard A in causal order: the `'q'` row first, then
     the `'a'` row. Resume `pg_a_rep`.
  9. Sample `pg_a_rep` eight times: each time read the `q` count and the `a` count, set `violated=1`
     only if the answer is present with no question, and capture event `same_shard` with fields
     `q`, `a` and `violated`.
hints:
  - "A violation is answer-present-without-question: in shell, `[ \"$A\" -ge 1 ] && [ \"$Q\" -eq 0 ] && V=1 || V=0`."
  - "`cap cross_shard q=$Q a=$A violated=$V` writes one JSON line; the checks read it back."
  - "After TRUNCATE, `wait-for` the followers' counts to reach 0 before pausing and rewriting."
  - "Loop eight samples with a POSIX while loop; one `cap same_shard ...` per iteration."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg_a pg_a_rep pg_b pg_b_rep >/dev/null 2>&1
  docker network rm repl >/dev/null 2>&1
  docker network create repl >/dev/null
  for s in a b; do
    docker run -d --name pg_$s --network repl \
      -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres \
      postgres:17 -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  done
  for s in a b; do
    wait-for --timeout 60 -- docker exec pg_$s pg_isready -U postgres -q
    docker exec pg_$s sh -c 'echo "host replication all all trust" >> "$PGDATA/pg_hba.conf"'
    docker exec pg_$s psql -U postgres -c "SELECT pg_reload_conf()" >/dev/null
  done
  for s in a b; do
    docker run -d --name pg_${s}_rep --network repl --entrypoint /bin/bash postgres:17 -c "
      set -e
      until pg_isready -h pg_$s -U postgres -q; do sleep 1; done
      rm -rf \"\$PGDATA\"/*
      gosu postgres pg_basebackup -h pg_$s -U postgres -D \"\$PGDATA\" -Fp -Xs -R -C -S rep_$s -w
      chmod 0700 \"\$PGDATA\"
      exec gosu postgres postgres" >/dev/null
  done
  for s in a b; do
    wait-for --timeout 120 -- sh -c "docker exec pg_$s psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_replication\" | grep -qx 1"
    docker exec pg_$s psql -U postgres -c "CREATE TABLE qa (kind text, body text)" >/dev/null
  done
  for s in a b; do
    wait-for --timeout 30 -- sh -c "docker exec pg_${s}_rep psql -U postgres -tAc \"SELECT to_regclass('qa') IS NOT NULL\" | grep -qx t"
  done
checks:
  - name: "Across two shards, the observer saw the answer with no question (prefix violated)"
    run: assert-evidence cross_shard --where violated=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The cross-shard capture was specifically answer=1, question=0"
    run: assert-evidence cross_shard --where a=1 >/dev/null && assert-evidence cross_shard --where q=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "On one ordered stream, no sample ever showed the answer without the question"
    run: assert-evidence same_shard --min 1 >/dev/null && assert-evidence same_shard --where violated=1 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec pg_a_rep psql -U postgres -c "SELECT pg_wal_replay_pause()"
  docker exec pg_a psql -U postgres -c "INSERT INTO qa (kind, body) VALUES ('q', 'how far ahead?')"
  docker exec pg_b psql -U postgres -c "INSERT INTO qa (kind, body) VALUES ('a', 'about ten seconds')"
  wait-for --timeout 30 -- sh -c "docker exec pg_b_rep psql -U postgres -tAc \"SELECT count(*) FROM qa WHERE kind='a'\" | grep -qx 1"
  A=$(docker exec pg_b_rep psql -U postgres -tAc "SELECT count(*) FROM qa WHERE kind='a'")
  Q=$(docker exec pg_a_rep psql -U postgres -tAc "SELECT count(*) FROM qa WHERE kind='q'")
  if [ "$A" -ge 1 ] && [ "$Q" -eq 0 ]; then V=1; else V=0; fi
  cap cross_shard q=$Q a=$A violated=$V
  docker exec pg_a_rep psql -U postgres -c "SELECT pg_wal_replay_resume()"
  docker exec pg_a psql -U postgres -c "TRUNCATE qa"
  docker exec pg_b psql -U postgres -c "TRUNCATE qa"
  wait-for --timeout 30 -- sh -c "docker exec pg_a_rep psql -U postgres -tAc \"SELECT count(*) FROM qa\" | grep -qx 0"
  docker exec pg_a_rep psql -U postgres -c "SELECT pg_wal_replay_pause()"
  docker exec pg_a psql -U postgres -c "INSERT INTO qa (kind, body) VALUES ('q','where are you?'); INSERT INTO qa (kind, body) VALUES ('a','almost there')"
  docker exec pg_a_rep psql -U postgres -c "SELECT pg_wal_replay_resume()"
  i=0
  while [ "$i" -lt 8 ]; do
    Q=$(docker exec pg_a_rep psql -U postgres -tAc "SELECT count(*) FILTER (WHERE kind='q') FROM qa")
    A=$(docker exec pg_a_rep psql -U postgres -tAc "SELECT count(*) FILTER (WHERE kind='a') FROM qa")
    if [ "$A" -ge 1 ] && [ "$Q" -eq 0 ]; then V=1; else V=0; fi
    cap same_shard q=$Q a=$A violated=$V
    i=$((i + 1))
  done
```

Tear both shards down:

```console runnable
$ docker rm -f pg_a pg_a_rep pg_b pg_b_rep
pg_a
pg_a_rep
pg_b
pg_b_rep
$ docker network rm repl
repl
```

Consistent prefix reads closes the family. The three anomalies form a ladder of what a user can
contradict: their own write (read-your-writes), their own earlier read (monotonic reads), and the
causal order of events themselves (consistent prefix). The first two live inside one replicated data
item and are fixed by a per-user high-water mark; the third is created by splitting one history across
partitions and is fixed by not splitting the parts that must stay ordered. All three share one lesson:
replication lag is not a defect to be eliminated but a property to be routed around, and knowing which
guarantee an application needs is what tells you how much routing to pay for. The next module takes the
leader itself away and asks what breaks when it fails over.

```quiz
id: prefix-definition
question: "What does consistent prefix reads guarantee?"
options:
  - text: "If writes happen in a certain order, every reader sees them in that order -- what a reader sees is always a prefix of the true history, never a later event without the earlier ones it followed"
    correct: true
  - text: "Every reader always sees the most recent write, with no staleness"
    correct: false
  - text: "A user always sees their own writes immediately"
    correct: false
  - text: "Writes are applied on every follower at exactly the same wall-clock instant"
    correct: false
explain: "Consistent prefix reads is about order, not freshness. A reader may be arbitrarily far behind, but whatever they see is a prefix of the real sequence of writes: they can be missing the latest events, but they can never see a later event while missing an earlier one it depended on. That is precisely what rules out seeing an answer before its question. It does not require reads to be current (that is a stronger guarantee) nor synchronized application across followers (that is neither necessary nor sufficient)."
```

```quiz
id: prefix-needs-partitions
question: "Why can a consistent-prefix violation not occur when reading a single follower of a single leader, but can occur with sharding?"
options:
  - text: "One follower applies one ordered WAL, so its state is always a prefix of the leader's history; sharding splits writes across independently-replicated partitions with no single order, so one shard's follower can be caught up while another's lags"
    correct: true
  - text: "A single follower uses synchronous replication, which shards cannot"
    correct: false
  - text: "Sharding corrupts the WAL, which single-leader replication does not"
    correct: false
  - text: "It can occur on a single follower too, whenever two transactions commit in the same millisecond"
    correct: false
explain: "With one leader and one follower there is exactly one log and the follower replays it in order, so applying a later record implies having applied every earlier one -- a prefix, always. The violation needs the history split into independent streams: once the question and the answer live on different shards, each with its own leader and follower replicating on its own clock, there is no single order for a reader's view to be a prefix of, and the shard holding the effect can run ahead of the shard holding the cause. This is why the anomaly is a direct consequence of partitioning."
```

```quiz
id: prefix-fix
question: "Two causally-related writes on two shards produce a prefix violation. What is the cheap, honest fix, and why not just make the shards replicate in lockstep?"
options:
  - text: "Co-locate causally-related writes on the same partition so they share one ordered stream; lockstep replication would destroy the independent scaling that is the whole reason to shard"
    correct: true
  - text: "Switch both shards to synchronous replication, which removes all lag everywhere"
    correct: false
  - text: "Delete the answer until the question has replicated, accepting the data loss"
    correct: false
  - text: "Nothing can be done; prefix violations are inherent to any system with more than one follower"
    correct: false
explain: "Put the question and its answer on one partition and they rejoin a single WAL, where a follower's view is always a prefix -- the answer's record is after the question's, so it cannot be applied without it. That costs nothing but a partitioning decision. Forcing the shards to replicate in lockstep would reintroduce a global order at the price of the independence that lets shards scale separately, which defeats the purpose of sharding. When co-location is impossible, the general (and more expensive) answer is to track the causal dependency and withhold the effect until its cause is visible, which is what causal-consistency mechanisms do."
```

```quiz
id: prefix-ladder
question: "How do the three replication-lag anomalies relate?"
options:
  - text: "They are a ladder of what a reader can contradict: their own write (read-your-writes), their own earlier read (monotonic reads), and the causal order of events across items (consistent prefix); the first two fix with a per-user high-water mark, the third with co-location or dependency tracking"
    correct: true
  - text: "They are three names for the same bug and all have the identical fix"
    correct: false
  - text: "They are ordered by severity and only the last one causes data loss"
    correct: false
  - text: "They are unrelated; each requires a completely different replication technology"
    correct: false
explain: "The three build on each other. Read-your-writes is about a read versus your own write; monotonic reads is about a read versus your own earlier read; both concern a single data item and are solved by remembering an LSN high-water mark and refusing to route a reader behind it. Consistent prefix is different in kind: it concerns the order between two causally-related items, it is created by splitting history across partitions, and none of them involves data loss -- every anomaly is a correct read of a stale or out-of-order moment. The unifying lesson is that lag is routed around, not eliminated, and the guarantee the application needs sets the price."
```
