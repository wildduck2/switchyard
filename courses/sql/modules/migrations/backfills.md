---
id: backfills
title: "Backfills"
objective: "Fill a column across a large table in bounded, resumable batches, without blocking the writes going on around it."
objectives:
  - "Explain why a single-statement backfill blocks concurrent writes and bloats the table, and demonstrate the block with a lock timeout."
  - "Write a batched backfill that walks the key with a cursor, commits between batches, and touches only the rows that still need a value."
  - "Make a backfill resumable from the data itself, and apply the same batching to a computed or joined value."
---

## The lab, and the naive backfill

The expand-and-contract lesson filled a new column with a single `update users set full_name = name` and said that on a large table that one statement is itself a change to be made carefully. This lesson is that care. A backfill is a one-time pass that writes a value into every existing row, and the whole difficulty is doing it on a table the application is reading and writing at the same time, without blocking it. The lab is one cluster called `bf` on port 6403 logging every statement, with a `users` table of a thousand rows whose `name` is set and whose `full_name` is `NULL`, exactly the state the migrate step begins in, and a driver `bf.py`. Here is the backfill done as one statement:

```console runnable
$ CPORT=6403 python3 bf.py naive
the naive backfill: one statement over every row:
  rows needing a value: 1000
  update users set full_name = name where full_name is null
  rows updated in one statement: 1000
  dead row versions this left behind: 1000 (one per updated row)
one transaction locks every row it touches and holds them until it commits
```

The single `update` touches every row that needs it, a thousand of them, in one transaction. Two costs come with that. The first is locks: an `UPDATE` takes a row lock on every row it writes and holds all of them until the transaction commits, so for the whole duration of this statement no other transaction can write any of those thousand rows. The second is dead rows: an `UPDATE` does not change a row in place, it writes a new version and marks the old one dead, so this one statement leaves a thousand dead row versions behind at once. On a thousand rows it finishes in an instant; on a hundred million it is an outage.

## What the naive backfill blocks

The lock is not abstract. While the single big `update` is running, any write the application tries to make to one of those rows waits behind it:

```console runnable
$ CPORT=6403 python3 bf.py blocks
the naive update, still open, has locked every row:
  a concurrent write to one row waits for the lock and gives up:
  update ... where id = 500 -> 55P03 LockNotAvailable
  after the big update rolls back, the same write succeeds
a whole-table backfill blocks the application's writes for its whole duration
```

With the big `update` still open in one transaction, a concurrent `update users set name = name where id = 500`, the kind of write the live application makes all the time, waits for the row lock the backfill holds, and with a `lock_timeout` of 150ms it gives up with `55P03`, a `LockNotAvailable`. Once the backfill's transaction ends, the same write goes straight through. This is the whole problem with a single-statement backfill: for as long as it runs, it is holding the application's rows shut, and the bigger the table the longer that is.

## The batched backfill

The fix is to stop doing the work in one transaction and do it in bounded chunks, each its own transaction:

```console runnable
$ CPORT=6403 python3 bf.py batched
the batched backfill: bounded chunks, one transaction each:
  batch 1: ids 1..200, 200 rows
  batch 2: ids 201..400, 200 rows
  batch 3: ids 401..600, 200 rows
  batch 4: ids 601..800, 200 rows
  batch 5: ids 801..1000, 200 rows
  5 batches, 1000 rows in all
each batch commits on its own, so locks are released between chunks
```

The loop updates two hundred rows at a time, five batches for a thousand rows, and each batch commits before the next begins. The point is the commit: the row locks a batch takes are released the moment it commits, so between batches the application's writes to every other row, and to the rows already done, go through unobstructed. A batch holds at most two hundred rows for the short time it runs, never the whole table for the whole job. The size is a dial: smaller batches hold fewer rows for less time but take more round trips; a few hundred to a few thousand is the usual range.

## Walking the key with a cursor

How the loop picks each batch matters as much as the batching. It walks the primary key with a cursor, remembering the last id it finished and asking for the next rows after it:

```console runnable
$ CPORT=6403 python3 bf.py keyset
the loop walks the key with a cursor, not OFFSET:
  where full_name is null and id > :last order by id limit 200
  cursor after a batch: last id 200
  cursor after a batch: last id 400
  cursor after a batch: last id 600
  cursor after a batch: last id 800
  cursor after a batch: last id 1000
  OFFSET 200 would reread every skipped row each batch; the cursor does not
```

Each batch runs `where full_name is null and id > :last order by id limit 200`, and the cursor moves forward through the key, 200, 400, 600, 800, 1000. The tempting alternative, `limit 200 offset 200` and then `offset 400`, gets slower with every batch, because `OFFSET` does not skip rows cheaply: the database still reads and discards all the rows before the offset, so the last batch of a large table rereads almost the whole table to reach its chunk. The cursor reads only the rows it will touch. This is keyset pagination, and it is the difference between a backfill that runs in constant time per batch and one that degrades to quadratic.

## Touching only the rows that need it

Every batch carries the predicate `full_name is null`, and that is not just to find unfinished rows, it is what makes the whole job safe to re-run:

```console runnable
$ CPORT=6403 python3 bf.py onlyneeded
the predicate full_name is null makes the backfill skip finished rows:
  first run updated: 1000 rows
  a new row arrives already filled (dual-write), and an old one is edited:
  second run updated: 0 rows (nothing left to do)
re-running is cheap and safe; it never touches a row that is already done
```

The first pass fills all thousand rows. Then a new row arrives already carrying `full_name`, because the dual-write from the migrate step is in place, and the second pass finds nothing to do and updates zero rows. A backfill scoped to the rows that still need it costs almost nothing to run again, never fights the dual-write over a row that is already correct, and never overwrites a value the application has since set. Combined with the cursor, the predicate is also what lets the job stop and start, which is the next concern.

## Dead rows, and why committing helps

The naive backfill's thousand dead rows all at once was the second cost. Batching bounds that too:

```console runnable
$ CPORT=6403 python3 bf.py deadtuples
each batch leaves dead row versions, but a bounded number, then commits:
  batch 1: 200 rows updated, 200 dead versions, now committed
  batch 2: 200 rows updated, 200 dead versions, now committed
  batch 3: 200 rows updated, 200 dead versions, now committed
  live rows throughout: 1000
committing between batches lets autovacuum reclaim each batch's dead rows;
the naive update makes all 1000 dead at once and the table cannot shrink until it ends
```

Each batch updates two hundred rows and so leaves two hundred dead versions, but then it commits, and once a transaction commits its dead rows become eligible for `VACUUM` to reclaim. So autovacuum, running in the background, can clean up after each batch while the next one works, and the table's dead rows stay bounded to roughly one batch at a time. The single `update` gives autovacuum no such opening: its dead rows are not reclaimable until the whole statement commits, so the table holds all thousand dead versions, and its on-disk size cannot shrink, until the very end. On a huge table that is the difference between steady size and doubling.

## A batch holds its lock only until it commits

The reason the application keeps running during a batched backfill is worth seeing directly in the locks:

```console runnable
$ CPORT=6403 python3 bf.py commitbetween
a batch holds the table lock only until it commits:
  while the batch transaction is open, it holds: RowExclusiveLock
  after it commits, table write locks held by anyone: 0
a single long backfill would hold that lock from the first row to the last
```

While a batch's transaction is open it holds a `RowExclusiveLock` on the table, the ordinary write lock every `UPDATE` takes, and the moment it commits that lock is gone. A batched backfill is therefore a rapid series of short lock-and-release cycles, each one brief enough that the application's own writes slot in between them. The single-statement backfill holds that same lock, plus the row locks underneath it, from the first row it touches to the last. Same lock, completely different duration, and duration is the whole game.

## Making it resumable

A backfill on a large table runs for a long time, and anything that runs for a long time will eventually be interrupted, by a deploy, a failover, or an operator stopping it. A well-built backfill treats that as normal:

```console runnable
$ CPORT=6403 python3 bf.py resumable
the backfill is resumable: it stops and restarts from the data itself:
  the job stopped after 2 batches; rows still to do: 600
  restart finished the remaining 600 rows; rows still to do: 0
no saved progress is needed; where full_name is null is the resume point
```

The job stops after two batches with six hundred rows still to do, and restarting it needs no saved checkpoint: the predicate `full_name is null` finds exactly the six hundred rows that are left, and the cursor walks them to the end. Because every batch is its own committed transaction, an interruption loses at most the one batch that was in flight, and because the work-remaining is a property of the data and not of a counter the job was keeping, the restart cannot drift out of step with reality. A backfill you can kill at any moment and simply start again is one you can run without fear.

## When the value must be computed

A backfill is not always a straight copy of one column into another. Sometimes the new value is computed, or joined from another table, and the batching is exactly the same:

```console runnable
$ CPORT=6403 python3 bf.py computed
a backfill is not always a straight copy; it can compute or join:
  id 1: name u1 -> full_name Dr u1
  id 2: name u2 -> full_name Prof u2
  id 3: name u3 -> full_name Ms u3
  id 4: name u4 -> full_name u4
the join runs inside each batch, so the same batching rules still hold
```

Here `full_name` is built by joining each user to a `titles` table and prefixing the title when there is one, so `u1` becomes `Dr u1` while `u4`, with no title, is just `u4`. The join runs inside each batch's `update`, over that batch's few hundred rows, so a computed or joined backfill obeys the same rules as a copying one: bounded batches, a cursor, a predicate that finds the unfinished rows, and a commit between each. Nothing about a more complex value changes the shape of the job.

## The rule

A backfill is a background job, not a single migration statement, and everything in the lesson follows from that one reframing:

```console runnable
$ CPORT=6403 python3 bf.py rule
a backfill is a background job, not a single migration statement:
  bounded batches, each its own transaction
  commit between them so locks release and autovacuum keeps up
  touch only the rows that need it, so it is cheap to re-run
  resume from the data, so a failure just restarts
the end state: 1000 rows filled, none left null
  rows still null: 0
```

Bounded batches so no transaction holds too many rows; a commit between them so the locks release and autovacuum keeps up; the predicate `full_name is null` so the job is cheap to re-run and safe beside the dual-write; a cursor so each batch costs the same as the first; and resumability from the data so an interruption is harmless. The end state is the same thousand filled rows the naive `update` would have produced, reached without ever holding the table shut. This is the migrate step of expand-and-contract done at scale; the next lesson puts a migration, backfill and all, inside the deployment pipeline that runs it.

```quiz
id: q-bf-naive-cost
question: "A single `update users set full_name = name` over a large table carries two costs beyond the time it takes. What are they?"
options:
  - text: "It holds a row lock on every updated row until it commits, blocking concurrent writes to those rows, and it leaves one dead row version per row all at once."
    correct: true
    explain: "Both costs scale with the table: the whole set of rows is locked for the whole statement, and every updated row bloats the table with a dead version until the transaction ends."
  - text: "It rewrites the table's file under `AccessExclusiveLock` and rebuilds every index from scratch."
    why: "An `UPDATE` takes a `RowExclusiveLock`, not `AccessExclusiveLock`, and does not rewrite the whole file; the costs are the held row locks and the dead versions."
  - text: "It drops the column's default and disables autovacuum for the duration."
    why: "It does neither. The real costs are that it locks every row it touches until commit and creates a dead version for each."
  - text: "It runs outside a transaction, so a failure leaves half the rows updated and unrecoverable."
    why: "The single statement is atomic: it all commits or all rolls back. The costs are the breadth of the locks and the dead rows, not partial application."
```

```quiz
id: q-bf-block-demo
question: "With the big single `update` still open in its transaction, a concurrent `update users set name = name where id = 500` with `lock_timeout` set to 150ms fails with `55P03`. What does that prove?"
options:
  - text: "The backfill holds a row lock on row 500 (and every other row), so an ordinary application write to that row cannot proceed while the backfill runs."
    correct: true
    explain: "`55P03` is `LockNotAvailable`: the writer waited for the lock the backfill holds and gave up at the timeout. A whole-table backfill blocks the application's writes for its whole duration."
  - text: "Row 500 does not exist, so the write had nothing to lock."
    why: "Row 500 exists; the write fails because the backfill holds its lock, not because it is missing. `55P03` is a lock timeout, not a missing row."
  - text: "`lock_timeout` aborted the backfill, freeing the row for the writer."
    why: "`lock_timeout` applies to the statement that is waiting, the writer, not to the backfill. The backfill keeps its locks; the writer is the one that gives up."
  - text: "The two statements deadlocked, and the server chose the writer as the victim."
    why: "A deadlock raises `40P01`, and there is no cycle here: the writer simply waits on the backfill. `55P03` is a one-way lock-wait timeout."
```

```quiz
id: q-bf-commit-between
question: "In the batched backfill, why does each batch commit before the next one begins?"
options:
  - text: "Committing releases that batch's row locks at once, so the application's writes to those rows and every other row can proceed between batches."
    correct: true
    explain: "The commit is the point of batching: locks are held only for the short life of one batch, and released in between, so the backfill never holds the table shut."
  - text: "Committing is required because `UPDATE` cannot run inside a transaction block."
    why: "`UPDATE` runs inside transactions fine. The commit matters because it releases the locks, not because the statement forbids a transaction."
  - text: "Each batch must commit so the next batch can see the rows the previous one changed."
    why: "A single connection sees its own uncommitted changes anyway. The reason to commit is to release locks for other sessions between batches."
  - text: "Without a commit, the batches would run in parallel and corrupt each other."
    why: "The batches run sequentially on one connection regardless. Committing is about releasing locks promptly, not about parallelism or corruption."
```

```quiz
id: q-bf-keyset
question: "Each batch selects its rows with `where full_name is null and id > :last order by id limit 200`, tracking the last id. Why this cursor rather than `limit 200 offset 200`, `offset 400`, and so on?"
options:
  - text: "`OFFSET` still reads and discards every row before the offset, so late batches reread most of the table; the cursor reads only the rows it will touch."
    correct: true
    explain: "Keyset pagination keeps each batch's cost constant by seeking past finished rows on the index; `OFFSET` degrades to rereading the whole prefix, which is quadratic over the job."
  - text: "`OFFSET` is not allowed in an `UPDATE` subquery, so the cursor is the only option."
    why: "`OFFSET` is allowed; the cursor is preferred because `OFFSET` rereads the skipped rows every batch, not because it is forbidden."
  - text: "The cursor locks fewer rows per batch than `OFFSET` would."
    why: "Both approaches update the same 200 rows per batch and lock the same number. The difference is how many rows each batch must read to find its chunk."
  - text: "`OFFSET` skips rows at random, so some rows would never be filled."
    why: "`OFFSET` with `order by` is deterministic, not random. Its problem is performance, rereading the prefix each time, not correctness of which rows it reaches."
```

```quiz
id: q-bf-predicate
question: "Every batch carries the predicate `full_name is null`. Running the whole backfill a second time updates zero rows. What property does that give the job?"
options:
  - text: "It is idempotent and safe to re-run: it only ever touches rows that still need a value, so it never overwrites a correct value or fights the dual-write."
    correct: true
    explain: "The predicate scopes the work to the unfinished rows, so a re-run is cheap, a row the application has since set is left alone, and the backfill coexists with the dual-write."
  - text: "It guarantees the backfill runs in a single transaction."
    why: "The predicate is about which rows are touched, not about transaction boundaries; the backfill still runs in many batched transactions."
  - text: "It makes the second run faster only because the table cache is warm."
    why: "The second run updates zero rows because the predicate matches nothing, not because of caching. It does real-zero work, not merely faster work."
  - text: "It prevents new rows from being inserted while the backfill runs."
    why: "The predicate does not block inserts; new rows arrive freely, already filled by the dual-write, and the backfill simply skips them."
```

```quiz
id: q-bf-dead-rows
question: "Why does a batched backfill keep the table's dead row versions bounded, while the single `update` does not?"
options:
  - text: "A batch's dead rows become reclaimable by `VACUUM` as soon as it commits, so autovacuum cleans up between batches; the single statement's dead rows are not reclaimable until it ends."
    correct: true
    explain: "Reclaimability follows commit: batching gives autovacuum repeated openings to reclaim each batch, so dead rows stay near one batch's worth; the single statement holds them all to the end."
  - text: "A batched backfill updates each row in place, creating no dead versions at all."
    why: "Every `UPDATE` creates a dead version, batched or not. The difference is that batching lets autovacuum reclaim them promptly, keeping the total bounded."
  - text: "Batches use `UPDATE` while the single statement uses `DELETE` plus `INSERT`, which bloats more."
    why: "Both are `UPDATE`, which internally is already a new version plus a dead one. The difference is timing of reclaim, not the kind of statement."
  - text: "Autovacuum is disabled during an open transaction, so only the single statement bloats."
    why: "Autovacuum is not disabled by an open transaction; it simply cannot reclaim rows a still-open transaction made dead. Committing each batch is what frees them."
```

```quiz
id: q-bf-lock-duration
question: "While a batch's transaction is open it holds a `RowExclusiveLock` on the table, and after it commits that lock is gone. What does this say about the two approaches?"
options:
  - text: "Both the batch and the single statement take the same lock; what differs is duration, and a batched backfill is short lock-and-release cycles the application's writes slot between."
    correct: true
    explain: "The lock mode is identical; the batched job holds it briefly and repeatedly, while the single statement holds it from the first row to the last. Duration, not lock strength, is the whole difference."
  - text: "The batch takes a weaker lock than the single statement, which is why it does not block writers."
    why: "Both take `RowExclusiveLock`. The batch does not block the application because it releases that lock quickly, not because the lock is weaker."
  - text: "`RowExclusiveLock` blocks all reads, so even batching cannot run alongside the application."
    why: "`RowExclusiveLock` does not block ordinary reads or other row-level writers to different rows. Batching works precisely because the lock is held only briefly."
  - text: "After commit the lock persists until autovacuum runs, so the table stays locked anyway."
    why: "The lock is released at commit, not at vacuum. That prompt release is exactly what lets the application proceed between batches."
```

```quiz
id: q-bf-resumable
question: "A backfill stops after two batches with six hundred rows left, and restarting it needs no saved checkpoint. Why can it resume correctly from nothing but the data?"
options:
  - text: "The work remaining is defined by `full_name is null`, so a restart finds exactly the rows still to do, and each committed batch means at most the in-flight batch is ever lost."
    correct: true
    explain: "Because progress lives in the data, not in a counter, the restart cannot drift out of step; the predicate names the leftover rows and the cursor walks them to the end."
  - text: "The backfill writes its cursor position to a progress table after every row."
    why: "No progress table is needed; the resume point is the `full_name is null` predicate itself. That is the point, state in the data, not in a saved counter."
  - text: "PostgreSQL automatically resumes an interrupted `UPDATE` from where it stopped."
    why: "An interrupted transaction rolls back; the database resumes nothing. The job is resumable because the remaining work is derivable from the data each time."
  - text: "The job can resume only if it was interrupted exactly on a batch boundary."
    why: "An interruption mid-batch just rolls that batch back, leaving those rows still null; the predicate then picks them up. Resumption does not depend on stopping on a boundary."
```

```quiz
id: q-bf-computed
question: "The backfill can set `full_name` by joining each user to a `titles` table and prefixing the title, so `u1` becomes `Dr u1`. How does a computed or joined value change the job?"
options:
  - text: "Not at all: the join runs inside each batch's `update` over that batch's rows, so bounded batches, a cursor, the predicate, and a commit between still apply."
    correct: true
    explain: "Backfilling is defined by how the work is paced, not by how the value is produced; a more complex value is just a more complex `update` inside the same batching loop."
  - text: "A joined value forces the whole backfill into one statement, because a join cannot be batched."
    why: "A join batches exactly like a copy; each batch's `update` joins only its few hundred rows. Nothing about the join requires a single statement."
  - text: "A computed value must be materialized into a temporary table first, bypassing the batch loop."
    why: "No materialization is required; the computation runs per batch inside the `update`. The batching rules are unchanged."
  - text: "Joining another table means the backfill can no longer use the `full_name is null` predicate."
    why: "The predicate still applies and still scopes the work to unfinished rows; the join only changes what value those rows receive."
```

A backfill writes a value into every existing row of a table, and the only hard part is doing it while the application reads and writes the same table. The naive way, a single `update users set full_name = name`, carries two costs that scale with the table: it takes a row lock on every row it touches and holds all of them until it commits, so for its whole duration no other transaction can write those rows, and it leaves one dead row version per row all at once, which `VACUUM` cannot reclaim until the statement ends. On a thousand rows it is instant; on a hundred million it is an outage, and you can see the block directly, a concurrent `update ... where id = 500` with a 150ms `lock_timeout` giving up with `55P03`, a `LockNotAvailable`, for as long as the backfill runs.

The fix is to do the work in bounded chunks, each its own transaction. The loop updates a few hundred rows at a time and commits between batches, and the commit is the whole point: a batch holds its `RowExclusiveLock` only until it commits, so between batches the application's writes slot in, and the single statement's one long lock becomes a rapid series of short lock-and-release cycles. Committing also bounds the bloat, because a batch's dead rows become reclaimable the moment it commits, so autovacuum cleans up after each batch while the next one works. Each batch walks the primary key with a cursor, `where full_name is null and id > :last order by id limit 200`, not `OFFSET`, because `OFFSET` rereads and discards every row before the offset and so degrades to rereading most of the table by the last batch, while the cursor reads only the rows it will touch.

The predicate `full_name is null` does more than find unfinished rows: it makes the job idempotent, so a re-run touches only what is left, never overwrites a value the application has since set, and never fights the dual-write. Together with the cursor it also makes the backfill resumable from the data itself, with no saved checkpoint, because the work remaining is a property of the table and not of a counter the job was keeping, so an interruption loses at most the one in-flight batch and a restart finds exactly the rows still null. None of this changes when the value is computed or joined from another table rather than copied; the join simply runs inside each batch's `update`. A backfill is a background job, not a single migration statement: bounded batches, a commit between them, a predicate that scopes the work, a cursor so every batch costs the same, and resumability from the data, so it reaches the same end state the naive `update` would, without ever holding the table shut.

## Practical tasks

```task
id: bf-t1
title: "The naive backfill and what it blocks"
folder: /home/learner/lab/bf-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/bf-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6404
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/bf-t1'
  fsync = off
  cluster_name = 'bfl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/bf.py $W/bf.py
  echo "setup done"
goal: |
  A cluster is running on port 6404 logging every statement, and `bf.py` is already written and reads the port from `CPORT`. It keeps a `users` table of a thousand rows whose `full_name` is `NULL`, resetting it each run. Show the naive single-statement backfill and the batched one, and prove the block the naive one causes.
  naive.txt: the whole backfill as one `update`, a thousand rows in one transaction, one dead version per row.
  blocks.txt: the naive update, still open, making a concurrent write to one row give up with `55P03` under a short `lock_timeout`.
  batched.txt: the same work in five bounded batches of two hundred, each committing on its own.
  retrybatch.txt: a batch that cannot get its locks failing fast with `55P03` and succeeding when the row frees up.
hints:
  - 'Set CPORT to 6404 so bf.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are naive for naive.txt, blocks for blocks.txt, batched for batched.txt, retrybatch for retrybatch.txt.'
  - 'A single update locks every row it touches until it commits, so a concurrent write to any of them waits.'
  - '55P03 is LockNotAvailable: the waiting statement gave up at its lock_timeout, the holder kept its locks.'
  - 'Batching releases the locks between chunks by committing each batch on its own.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/bf-t1
  W=/home/learner/lab/bf-t1
  export CPORT=6404
  echo "=== the naive backfill: one statement over every row" > $W/naive.txt
  python3 bf.py naive >> $W/naive.txt
  echo "=== what the naive backfill blocks" > $W/blocks.txt
  python3 bf.py blocks >> $W/blocks.txt
  echo "=== the batched backfill in bounded chunks" > $W/batched.txt
  python3 bf.py batched >> $W/batched.txt
  echo "=== a stuck batch fails fast and is retried" > $W/retrybatch.txt
  python3 bf.py retrybatch >> $W/retrybatch.txt
  cd $W
  for F in naive.txt blocks.txt batched.txt retrybatch.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' naive.txt blocks.txt batched.txt retrybatch.txt
  ls -1 naive.txt blocks.txt batched.txt retrybatch.txt
checks:
  - name: "the naive backfill: one statement over every row"
    run: cd /home/learner/lab/bf-t1 && test -s naive.txt && cat naive.txt
    expect: |
      === the naive backfill: one statement over every row
      the naive backfill: one statement over every row:
        rows needing a value: 1000
        update users set full_name = name where full_name is null
        rows updated in one statement: 1000
        dead row versions this left behind: 1000 (one per updated row)
      one transaction locks every row it touches and holds them until it commits
  - name: "what the naive backfill blocks"
    run: cd /home/learner/lab/bf-t1 && test -s blocks.txt && cat blocks.txt
    expect: |
      === what the naive backfill blocks
      the naive update, still open, has locked every row:
        a concurrent write to one row waits for the lock and gives up:
        update ... where id = 500 -> 55P03 LockNotAvailable
        after the big update rolls back, the same write succeeds
      a whole-table backfill blocks the application's writes for its whole duration
  - name: "the batched backfill in bounded chunks"
    run: cd /home/learner/lab/bf-t1 && test -s batched.txt && cat batched.txt
    expect: |
      === the batched backfill in bounded chunks
      the batched backfill: bounded chunks, one transaction each:
        batch 1: ids 1..200, 200 rows
        batch 2: ids 201..400, 200 rows
        batch 3: ids 401..600, 200 rows
        batch 4: ids 601..800, 200 rows
        batch 5: ids 801..1000, 200 rows
        5 batches, 1000 rows in all
      each batch commits on its own, so locks are released between chunks
  - name: "a stuck batch fails fast and is retried"
    run: cd /home/learner/lab/bf-t1 && test -s retrybatch.txt && cat retrybatch.txt
    expect: |
      === a stuck batch fails fast and is retried
      a batch that cannot get its locks fails fast and is retried, not queued:
        batch over ids 201..400 -> 55P03 LockNotAvailable
        the row frees up and the retried batch fills all 200 rows
      lock_timeout keeps one stuck batch from blocking the writes piling up behind it
```

```task
id: bf-t2
title: "Walking the key, and touching only what needs it"
folder: /home/learner/lab/bf-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/bf-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6405
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/bf-t2'
  fsync = off
  cluster_name = 'bfl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/bf.py $W/bf.py
  echo "setup done"
goal: |
  A cluster is running on port 6405 logging every statement, and `bf.py` reads the port from `CPORT`. Show how the batch loop picks its rows and why that makes the job cheap to re-run and resumable.
  keyset.txt: the cursor walking the key, `id > :last`, not `OFFSET`, with the cursor advancing 200 at a time.
  onlyneeded.txt: the `full_name is null` predicate making a second run update zero rows and skip a dual-written row.
  resumable.txt: the job stopping after two batches and restarting from the data, finishing the remaining rows.
  computed.txt: a value joined from a `titles` table, computed inside each batch, obeying the same rules.
hints:
  - 'Set CPORT to 6405 so bf.py reaches this task cluster.'
  - 'The subcommands are keyset for keyset.txt, onlyneeded for onlyneeded.txt, resumable for resumable.txt, computed for computed.txt.'
  - 'OFFSET rereads every row before the offset; the cursor seeks past finished rows on the index.'
  - 'The full_name is null predicate scopes the work, so a re-run touches nothing already done.'
  - 'The resume point is the predicate itself, not a saved counter, so a restart finds exactly what is left.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/bf-t2
  W=/home/learner/lab/bf-t2
  export CPORT=6405
  echo "=== walking the key with a cursor, not OFFSET" > $W/keyset.txt
  python3 bf.py keyset >> $W/keyset.txt
  echo "=== touching only the rows that need it" > $W/onlyneeded.txt
  python3 bf.py onlyneeded >> $W/onlyneeded.txt
  echo "=== resuming from the data itself" > $W/resumable.txt
  python3 bf.py resumable >> $W/resumable.txt
  echo "=== a computed or joined value, still batched" > $W/computed.txt
  python3 bf.py computed >> $W/computed.txt
  cd $W
  for F in keyset.txt onlyneeded.txt resumable.txt computed.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' keyset.txt onlyneeded.txt resumable.txt computed.txt
  ls -1 keyset.txt onlyneeded.txt resumable.txt computed.txt
checks:
  - name: "walking the key with a cursor, not OFFSET"
    run: cd /home/learner/lab/bf-t2 && test -s keyset.txt && cat keyset.txt
    expect: |
      === walking the key with a cursor, not OFFSET
      the loop walks the key with a cursor, not OFFSET:
        where full_name is null and id > :last order by id limit 200
        cursor after a batch: last id 200
        cursor after a batch: last id 400
        cursor after a batch: last id 600
        cursor after a batch: last id 800
        cursor after a batch: last id 1000
        OFFSET 200 would reread every skipped row each batch; the cursor does not
  - name: "touching only the rows that need it"
    run: cd /home/learner/lab/bf-t2 && test -s onlyneeded.txt && cat onlyneeded.txt
    expect: |
      === touching only the rows that need it
      the predicate full_name is null makes the backfill skip finished rows:
        first run updated: 1000 rows
        a new row arrives already filled (dual-write), and an old one is edited:
        second run updated: 0 rows (nothing left to do)
      re-running is cheap and safe; it never touches a row that is already done
  - name: "resuming from the data itself"
    run: cd /home/learner/lab/bf-t2 && test -s resumable.txt && cat resumable.txt
    expect: |
      === resuming from the data itself
      the backfill is resumable: it stops and restarts from the data itself:
        the job stopped after 2 batches; rows still to do: 600
        restart finished the remaining 600 rows; rows still to do: 0
      no saved progress is needed; where full_name is null is the resume point
  - name: "a computed or joined value, still batched"
    run: cd /home/learner/lab/bf-t2 && test -s computed.txt && cat computed.txt
    expect: |
      === a computed or joined value, still batched
      a backfill is not always a straight copy; it can compute or join:
        id 1: name u1 -> full_name Dr u1
        id 2: name u2 -> full_name Prof u2
        id 3: name u3 -> full_name Ms u3
        id 4: name u4 -> full_name u4
      the join runs inside each batch, so the same batching rules still hold
```

```task
id: bf-t3
title: "Dead rows, locks, and the rule"
folder: /home/learner/lab/bf-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/bf-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6406
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/bf-t3'
  fsync = off
  cluster_name = 'bfl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/bf.py $W/bf.py
  echo "setup done"
goal: |
  A cluster is running on port 6406 logging every statement, and `bf.py` reads the port from `CPORT`. Show why committing between batches bounds the bloat and the lock, and the rule the whole lesson reduces to.
  deadtuples.txt: each batch leaving a bounded number of dead versions, committed and reclaimable, with the live count steady.
  commitbetween.txt: a batch holding `RowExclusiveLock` only until it commits, then nothing.
  wholejob.txt: the whole backfill batched to completion, the same end state a naive update reaches.
  rule.txt: the rule, a backfill as a background job of bounded, committed, re-runnable, resumable batches.
hints:
  - 'Set CPORT to 6406 so bf.py reaches this task cluster.'
  - 'The subcommands are deadtuples for deadtuples.txt, commitbetween for commitbetween.txt, wholejob for wholejob.txt, rule for rule.txt.'
  - 'A batch''s dead rows become reclaimable the moment it commits, so autovacuum keeps up between batches.'
  - 'Both the batch and the single statement take RowExclusiveLock; the batch just releases it quickly.'
  - 'The rule is bounded batches, a commit between, a predicate that scopes the work, a cursor, and resumability from the data.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/bf-t3
  W=/home/learner/lab/bf-t3
  export CPORT=6406
  echo "=== dead rows, and why committing helps" > $W/deadtuples.txt
  python3 bf.py deadtuples >> $W/deadtuples.txt
  echo "=== a batch holds its lock only until it commits" > $W/commitbetween.txt
  python3 bf.py commitbetween >> $W/commitbetween.txt
  echo "=== the whole job batched to the same end state" > $W/wholejob.txt
  python3 bf.py wholejob >> $W/wholejob.txt
  echo "=== the rule: a backfill is a background job" > $W/rule.txt
  python3 bf.py rule >> $W/rule.txt
  cd $W
  for F in deadtuples.txt commitbetween.txt wholejob.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' deadtuples.txt commitbetween.txt wholejob.txt rule.txt
  ls -1 deadtuples.txt commitbetween.txt wholejob.txt rule.txt
checks:
  - name: "dead rows, and why committing helps"
    run: cd /home/learner/lab/bf-t3 && test -s deadtuples.txt && cat deadtuples.txt
    expect: |
      === dead rows, and why committing helps
      each batch leaves dead row versions, but a bounded number, then commits:
        batch 1: 200 rows updated, 200 dead versions, now committed
        batch 2: 200 rows updated, 200 dead versions, now committed
        batch 3: 200 rows updated, 200 dead versions, now committed
        live rows throughout: 1000
      committing between batches lets autovacuum reclaim each batch's dead rows;
      the naive update makes all 1000 dead at once and the table cannot shrink until it ends
  - name: "a batch holds its lock only until it commits"
    run: cd /home/learner/lab/bf-t3 && test -s commitbetween.txt && cat commitbetween.txt
    expect: |
      === a batch holds its lock only until it commits
      a batch holds the table lock only until it commits:
        while the batch transaction is open, it holds: RowExclusiveLock
        after it commits, table write locks held by that batch: 0
      a single long backfill would hold that lock from the first row to the last
  - name: "the whole job batched to the same end state"
    run: cd /home/learner/lab/bf-t3 && test -s wholejob.txt && cat wholejob.txt
    expect: |
      === the whole job batched to the same end state
      the whole backfill, naive against batched, same result:
        rows to fill: 1000
        batched: 5 batches of up to 200, rows left null: 0
        a naive single update reaches the same end state but locks every row at once
  - name: "the rule: a backfill is a background job"
    run: cd /home/learner/lab/bf-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule: a backfill is a background job
      a backfill is a background job, not a single migration statement:
        bounded batches, each its own transaction
        commit between them so locks release and autovacuum keeps up
        touch only the rows that need it, so it is cheap to re-run
        resume from the data, so a failure just restarts
      the end state: 1000 rows filled, none left null
        rows still null: 0
```
