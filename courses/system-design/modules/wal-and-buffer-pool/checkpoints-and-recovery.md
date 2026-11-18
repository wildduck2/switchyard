---
id: checkpoints-and-recovery
title: "Checkpoints and recovery"
summary: "The write-ahead log guarantees durability but it grows without bound and recovery must replay all of it from the beginning -- unless something marks a point past which the data files are known to be caught up. That something is a checkpoint: it flushes every dirty page to disk and writes a record saying so, which becomes the place recovery starts. This lesson runs PostgreSQL, triggers a checkpoint and reads from pg_controldata how it moved the recovery start point forward, then pulls the power on the server with a hard kill, restarts it, and watches crash recovery replay the log to restore a committed row whose page never reached disk -- reading the recovery out of the server's own log."
minutes: 32
objectives:
  - Explain why an unbounded WAL and from-the-beginning replay force a checkpoint mechanism
  - "Trigger a checkpoint and read from pg_controldata what it did: flush dirty pages and move the redo start point forward"
  - Crash the server with a hard kill and watch automatic recovery replay the WAL on restart
  - Confirm a committed row whose data page never reached disk is restored by redo
  - Capture the redo start before and after a checkpoint, and the post-crash survival, and assert the invariants
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval (Chapter 4)"
    url: https://dataintensive.net/
  - title: "Database Internals (Petrov) -- Checkpoints, recovery and ARIES"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL: WAL Configuration and checkpoints"
    url: https://www.postgresql.org/docs/17/wal-configuration.html
    kind: reference
  - title: "PostgreSQL: pg_controldata"
    url: https://www.postgresql.org/docs/17/app-pgcontroldata.html
    kind: reference
---

The previous two lessons leave a loose end. The WAL makes every committed change durable, and the
buffer pool lets data pages lag behind by holding them dirty in memory. Put those together and two
problems appear. First, the WAL grows forever -- every change appends to it, and nothing you have seen
so far ever lets the engine delete an old segment. Second, crash recovery, as described, has to replay
the log from the very beginning, because the engine has no idea how far behind the data files are; a
change from a year ago might still be sitting only in the log if its page was never written. Replaying
a year of log to restart a database is not recovery, it is a second outage.

Both problems have the same fix, and it is the **checkpoint**. A checkpoint is a moment at which the
engine writes every dirty page in the buffer pool out to the data files, and then records in the WAL:
*as of this log position, the data files are caught up to here.* That record does two things at once.
It lets the engine discard WAL older than the checkpoint, because any change before it is already in
the data files and will never need to be replayed -- that is how the log stops growing forever. And it
gives crash recovery a place to start: not the beginning of the log, but the last checkpoint, because
everything before it is known to be on disk already. The checkpoint bounds both the size of the log and
the time to recover from it.

```mermaid A checkpoint bounds where recovery has to start
flowchart LR
  B["log begin"] --> C1["checkpoint<br/>(pages flushed,<br/>redo point recorded)"]
  C1 --> C2["later checkpoint<br/>(new redo point)"]
  C2 --> E["crash / end of log"]
  C2 -. "recovery replays only<br/>from here forward" .-> E
  B -. "everything before the last<br/>checkpoint is already on disk,<br/>and can be discarded" .-> C2
```

The trade-off in a checkpoint is the one you would expect. Checkpoint rarely and recovery is slow,
because the log between checkpoints is long and there is a lot to replay; checkpoint often and you pay
a steady stream of page writes even when nothing is under memory pressure, and you lose the batching
that made deferred page writes cheap in the first place. PostgreSQL splits the difference: it
checkpoints on a timer (`checkpoint_timeout`, five minutes by default) or when the WAL since the last
checkpoint grows past a size (`max_wal_size`), whichever comes first, and it spreads the page writes of
a checkpoint out over most of the interval (`checkpoint_completion_target`) so the flush is a trickle
rather than a spike.

## Trigger a checkpoint and read what it did

Start the database and give it a table with some committed rows, so there is something on disk and in
the log:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
6f1cdcf7dac2ebf6a78eaa64b70b62dd9b28120d93e42d4fa3affa36f0d80bd2
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE recov (id int PRIMARY KEY, note text)"
$ docker exec -u postgres pg psql -q -c "INSERT INTO recov SELECT g, 'row ' || g FROM generate_series(1, 100) g"
```

`pg_controldata` reads the control file -- the small fixed file that records the cluster's recovery
state -- and prints, among much else, the position recovery would start from. The line that matters is
**Latest checkpoint's REDO location**: the LSN of the earliest log record that recovery must replay.
Read it before we force a checkpoint:

```console runnable
$ docker exec -u postgres pg pg_controldata /var/lib/postgresql/data | grep "REDO location"
Latest checkpoint's REDO location:    0/1505EB8
```

Now make some changes so there is dirty data, then force a checkpoint:

```console runnable
$ docker exec -u postgres pg psql -q -c "UPDATE recov SET note = note || ' edited' WHERE id <= 50"
$ docker exec -u postgres pg psql -q -c "CHECKPOINT"
```

The `CHECKPOINT` flushed every dirty page to the data files and wrote a checkpoint record to the WAL.
Read the control file again and the redo location has moved forward:

```console runnable
$ docker exec -u postgres pg pg_controldata /var/lib/postgresql/data | grep "REDO location"
Latest checkpoint's REDO location:    0/153B0D0
```

The REDO location is a larger LSN than before. That is the checkpoint's whole effect in one number:
recovery now starts later in the log than it would have a moment ago, because everything up to the new
redo point is guaranteed to be in the data files. The WAL before it can be recycled, and a crash now
would replay less. `pg_controldata` also prints the cluster state, which reads `in production` while
the server is running and will tell a different story after a crash:

```console runnable
$ docker exec -u postgres pg pg_controldata /var/lib/postgresql/data | grep "cluster state"
Database cluster state:               in production
```

## Pull the power and watch recovery

Now the real test. We will commit a change and then crash the server *before any checkpoint writes its
page to disk*, so the only durable record of the change is its WAL record. Then we restart and watch
recovery put it back.

Insert a sentinel row and commit it. With `synchronous_commit` on, the commit's WAL record is fsynced
before the insert returns -- so this row is durable in the log -- but its data page is now dirty in the
pool and, because we will not checkpoint, will never reach the data file before the crash:

```console runnable
$ docker exec -u postgres pg psql -q -c "INSERT INTO recov VALUES (999, 'survives the crash')"
```

Crash the server. `docker kill` sends `SIGKILL`, which cannot be caught or handled, so PostgreSQL dies
instantly with no chance to flush anything or shut down cleanly -- the software equivalent of pulling
the power cord. Everything dirty in the buffer pool, including our sentinel's page, is gone:

```console runnable
$ docker kill pg
pg
```

Bring it back. On start, PostgreSQL reads the control file, sees the cluster was not shut down
cleanly, and enters automatic crash recovery before it accepts any connections:

```console runnable
$ docker start pg
pg
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
```

The server's own log is where recovery narrates itself. Read it:

```console runnable
$ docker logs pg 2>&1 | grep -iE "not properly shut down|redo (starts|done)|recovery"
2026-11-14 11:24:40.206 UTC [29] LOG:  database system was not properly shut down; automatic recovery in progress
2026-11-14 11:24:40.210 UTC [29] LOG:  redo starts at 0/153B0D0
2026-11-14 11:24:40.210 UTC [29] LOG:  redo done at 0/153D5E0 system usage: CPU: user: 0.00 s, system: 0.00 s, elapsed: 0.00 s
2026-11-14 11:24:40.212 UTC [27] LOG:  checkpoint starting: end-of-recovery immediate wait
```

You will see `database system was not properly shut down; automatic recovery in progress`, then
`redo starts at <LSN>` -- that LSN is the redo location from the last checkpoint, exactly the number
`pg_controldata` showed -- and finally `redo done`. Between those two lines the engine walked the WAL
forward from the checkpoint, replaying every record whose page was behind, which is how our sentinel's
page gets rebuilt from its log record.

And the proof that it worked -- the row whose page never reached disk is there:

```console runnable
$ docker exec -u postgres pg psql -tAc "SELECT note FROM recov WHERE id = 999"
survives the crash
```

`survives the crash`. The data page holding row 999 was never written to the data file; the hard kill
threw away the dirty buffer that held it. The row exists today only because its change was in the WAL
before the commit returned, and recovery replayed that record from the last checkpoint forward. This is
the entire durability contract of the module closing: log first and flushed, page lazy, checkpoint to
bound the log, redo from the checkpoint to restore whatever the pages lost.

```mermaid Crash recovery replays the WAL from the last checkpoint
sequenceDiagram
  participant S as Server (restart)
  participant Ctl as Control file
  participant W as WAL
  participant D as Data files
  S->>Ctl: read state -> "not properly shut down"
  S->>Ctl: read last checkpoint's REDO location
  S->>W: redo starts at REDO location
  loop each record from the checkpoint forward
    W-->>S: next record
    alt page is behind this record's LSN
      S->>D: replay the change onto the page
    else page already at or past it
      S->>S: skip (idempotent)
    end
  end
  Note over S,D: redo done -- data files now reflect every committed change,<br/>including rows whose dirty pages the crash lost
  S->>S: open for connections
```

Tear it down:

```console runnable
$ docker rm -f pg
pg
```

## A note on undo, and why Postgres barely needs it

The classic recovery algorithm, ARIES, has two phases: **redo**, which replays the log forward to bring
every page up to the latest logged change including changes from transactions that never committed, and
then **undo**, which rolls back those uncommitted changes. Redo makes the pages match the log; undo
removes the work of transactions that were in flight at the crash. Most engines that update rows in
place, like MySQL's InnoDB, do both.

PostgreSQL's recovery is almost entirely redo, and the reason is a design choice from an earlier part
of this course: its multi-version storage never overwrites a row, it writes a new version and leaves
the old one visible to transactions that should still see it. A transaction that was uncommitted at the
crash simply leaves row versions that no committed transaction will ever consider visible, and `VACUUM`
reclaims them later as ordinary dead tuples. So Postgres redoes the log to rebuild the pages and does
not need a separate undo pass to erase uncommitted work -- the visibility rules already hide it. The
mechanism differs by engine; the contract does not. After recovery, every committed change is present
and no uncommitted change is visible, which is exactly what durability and atomicity across a crash are
supposed to mean.

## Grade the invariant

The LSNs and the log wording vary by version and run, so we assert relationships, not values. A
checkpoint moves the redo start forward; a committed row whose page never reached disk is present after
a crash and restart; and the server's log records that recovery ran. Capture each and assert the
verdict.

```task
id: cr-checkpoint-and-crash
title: "Checkpoint the log, then crash and recover"
goal: |
  The setup has started PostgreSQL in a container named `pg` and created a table `recov (id int
  primary key, note text)` with 100 committed rows. `/tmp/evidence.jsonl` is truncated.

  Prove a checkpoint moves the recovery start forward, and that crash recovery restores a committed
  row whose page never reached disk.

  1. Read `Latest checkpoint's REDO location` from `pg_controldata /var/lib/postgresql/data` and
     capture it as `cap redo phase=before lsn=<value>`.
  2. Run `CHECKPOINT`, read the REDO location again, and capture `cap redo phase=after lsn=<value>`.
  3. Capture `cap verdict redo_advanced=<true|false>`, true when the after-LSN is greater than the
     before-LSN (use `pg_wal_lsn_diff` to compare them).
  4. Insert a committed sentinel row `INSERT INTO recov VALUES (999, 'survives the crash')`. Do NOT
     run a checkpoint after it.
  5. Crash the server with `docker kill pg`, restart it with `docker start pg`, and wait for it to
     accept connections again.
  6. Capture `cap verdict row_survived=<true|false>`, true when `SELECT count(*) FROM recov WHERE
     id=999` is 1 after recovery.
  7. Capture `cap verdict recovered_from_log=<true|false>`, true when `docker logs pg` contains a
     line matching `not properly shut down` or `redo`.

  Every assertion is a relationship or a presence, never a specific LSN or an exact log string.
hints:
  - "Extract the LSN from pg_controldata with awk: `... | grep 'REDO location' | awk '{print $NF}'` gives the bare LSN like 0/1A000028."
  - "Compare two LSNs in SQL: `docker exec -u postgres pg psql -tAc \"SELECT pg_wal_lsn_diff('$AFTER','$BEFORE')\"` is positive when after is larger."
  - "docker kill sends SIGKILL (a hard crash); after docker start, poll with `wait-for \"docker exec -u postgres pg pg_isready -q\" --timeout 60` before querying."
  - "`docker logs pg 2>&1 | grep -iqE 'not properly shut down|redo' && echo true || echo false` turns the log into a verdict."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE recov (id int PRIMARY KEY, note text)"
  docker exec -u postgres pg psql -q -c "INSERT INTO recov SELECT g, 'row ' || g FROM generate_series(1, 100) g"
  : > /tmp/evidence.jsonl
checks:
  - name: "the redo location before the checkpoint was captured"
    run: assert-evidence redo --where phase=before >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the checkpoint moved the redo start forward"
    run: assert-evidence verdict --where redo_advanced=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the committed row survived the crash"
    run: assert-evidence verdict --where row_survived=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the server log shows recovery ran"
    run: assert-evidence verdict --where recovered_from_log=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the row is actually present after recovery"
    run: docker exec -u postgres pg psql -tAc "SELECT note FROM recov WHERE id = 999"
    expect: "survives the crash"
    within: 20
solution: |
  redo_lsn() { docker exec -u postgres pg pg_controldata /var/lib/postgresql/data | grep "REDO location" | awk '{print $NF}'; }
  BEFORE=$(redo_lsn)
  cap redo phase=before lsn="$BEFORE"
  docker exec -u postgres pg psql -q -c "CHECKPOINT"
  AFTER=$(redo_lsn)
  cap redo phase=after lsn="$AFTER"
  DIFF=$(docker exec -u postgres pg psql -tAc "SELECT pg_wal_lsn_diff('$AFTER', '$BEFORE')")
  adv=$(awk -v d="$DIFF" 'BEGIN{print (d>0)?"true":"false"}')
  cap verdict redo_advanced="$adv"
  docker exec -u postgres pg psql -q -c "INSERT INTO recov VALUES (999, 'survives the crash')"
  docker kill pg
  docker start pg
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  CNT=$(docker exec -u postgres pg psql -tAc "SELECT count(*) FROM recov WHERE id = 999")
  surv=$(awk -v c="$CNT" 'BEGIN{print (c==1)?"true":"false"}')
  cap verdict row_survived="$surv"
  if docker logs pg 2>&1 | grep -iqE "not properly shut down|redo"; then rec=true; else rec=false; fi
  cap verdict recovered_from_log="$rec"
```

```quiz
id: cr-why-checkpoint
question: "Without checkpoints, what two problems does a write-ahead log have?"
options:
  - text: "The log grows without bound because nothing lets old segments be discarded, and crash recovery must replay from the very beginning because nothing records how far the data files have caught up"
    correct: true
  - text: "The log cannot be fsynced, and commits are therefore not durable"
    correct: false
  - text: "The log records are not idempotent, so replay corrupts the data"
    correct: false
  - text: "The buffer pool cannot evict pages, so it fills up and the server stalls"
    correct: false
explain: "A checkpoint solves both at once. By flushing all dirty pages and recording that the data files are caught up to a given log position, it makes every WAL record before that point unnecessary -- so old segments can be recycled and the log stops growing -- and it gives recovery a place to start other than the beginning, because everything before the checkpoint is already on disk. The checkpoint bounds both the log's size and the time to recover from it."
```

```quiz
id: cr-redo-location
question: "You read `Latest checkpoint's REDO location` from pg_controldata, run CHECKPOINT, and read it again. It is a larger LSN. What does that mean?"
options:
  - text: "The checkpoint flushed the dirty pages and recorded a new, later point that recovery would start from, so a crash now replays less of the log and older WAL can be recycled"
    correct: true
  - text: "The database grew, so the log file is bigger on disk"
    correct: false
  - text: "The checkpoint failed, because a successful one leaves the redo location unchanged"
    correct: false
  - text: "The LSN is random and the increase is meaningless"
    correct: false
explain: "The REDO location is the earliest log record recovery must replay. A checkpoint writes every dirty page to the data files and then stamps the control file with a new redo point at the current log position, because everything up to there is now guaranteed on disk. A larger REDO location after the checkpoint means recovery would start later -- less to replay -- and the WAL segments before it are free to recycle. That advancing number is the checkpoint's effect made visible."
```

```quiz
id: cr-row-survives
question: "A row was committed, then the server was hard-killed before any checkpoint wrote its page to disk. After restart the row is present. How?"
options:
  - text: "Its change was in the WAL, fsynced before the commit returned; crash recovery replayed that record forward from the last checkpoint and rebuilt the page the crash had lost"
    correct: true
  - text: "The data page was secretly written to disk at commit time after all"
    correct: false
  - text: "The operating system kept the dirty page in its cache across the crash"
    correct: false
  - text: "The row was re-created from a backup taken automatically at the crash"
    correct: false
explain: "This is the payoff of the whole module. synchronous_commit fsyncs the commit's WAL record before COMMIT returns, so the change is durable in the log even though its data page stayed dirty in the buffer pool and the hard kill discarded that page. On restart, recovery starts at the last checkpoint's redo location and replays the log forward; our insert's record is in that range, so redo rebuilds the page from it. Durability came from the log, not from the page ever reaching disk."
```

```quiz
id: cr-redo-undo
question: "ARIES recovery has a redo phase and an undo phase. Why is PostgreSQL's recovery almost entirely redo, with no separate undo pass?"
options:
  - text: "Its multi-version storage never overwrites a row, so an uncommitted transaction's work is just row versions that no committed transaction can see; visibility rules hide them and VACUUM reclaims them, so there is nothing to roll back"
    correct: true
  - text: "PostgreSQL does not support rolling back transactions at all"
    correct: false
  - text: "PostgreSQL replays the log backward, which combines redo and undo into one pass"
    correct: false
  - text: "Undo is unnecessary because PostgreSQL never has uncommitted transactions at a crash"
    correct: false
explain: "Redo and undo do different jobs: redo makes the pages match the log (including uncommitted changes), undo erases the uncommitted work. An in-place engine like InnoDB needs both. PostgreSQL writes a new row version instead of overwriting, so a crashed transaction's changes are simply versions whose creating transaction never committed -- the visibility rules never show them and VACUUM later reclaims them as dead tuples. Redo rebuilds the pages; the lack of in-place overwrite means there is no uncommitted overwrite to undo. The contract -- committed present, uncommitted invisible -- is identical; the mechanism differs."
```

```mistakes
- mistake: "Checkpointing as often as possible to make recovery fast"
  fix: "Frequent checkpoints keep recovery short but force a constant stream of page writes and destroy the write batching that made deferred page writes cheap, so steady-state throughput drops. The tunables exist to balance the two: checkpoint on a timer or a WAL-size threshold, and spread each checkpoint's writes across the interval so the flush is a trickle, not a spike."
- mistake: "Believing a committed change is lost if its data page never reached disk before a crash"
  fix: "The data page reaching disk is not what makes a change durable -- the WAL record being fsynced at commit is. Crash recovery replays the log from the last checkpoint and rebuilds any page the crash lost, so a committed row whose page was still dirty is restored. You watched exactly this: a hard kill after commit, and the row present after restart."
- mistake: "Treating a clean shutdown and a crash as the same for recovery"
  fix: "A clean shutdown flushes all dirty pages and writes a shutdown checkpoint, so startup has nothing to replay and the control file reads shut down. A crash leaves the cluster not properly shut down, so startup runs redo from the last checkpoint before opening. pg_controldata's cluster state and the startup log tell you which happened; a restart that runs recovery is not a bug, it is the system doing its job."
- mistake: "Assuming every engine rolls back uncommitted work with an undo pass"
  fix: "That is true for in-place engines like InnoDB, which must undo the uncommitted changes redo put back onto the pages. PostgreSQL's multi-version storage never overwrites, so uncommitted work is just invisible row versions that VACUUM reclaims, and recovery is essentially redo-only. Reason about the durability and atomicity contract, which is the same everywhere, not about one engine's mechanism."
```
