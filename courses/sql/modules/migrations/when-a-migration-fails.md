---
id: when-a-migration-fails
title: "When a migration fails"
objective: "Design migrations for failure: lean on transactional DDL, isolate and recover the statements it cannot cover, and make every migration idempotent and forward-fixable."
objectives:
  - "Explain what a failed migration leaves behind on a database with transactional DDL and on one without, and show both."
  - "Handle the statements PostgreSQL cannot wrap: run CONCURRENTLY alone, detect its invalid index on failure, and rebuild forward."
  - "Write migrations that survive a partial failure: idempotent DDL, one change each, a lock timeout, and the ledger insert in the same transaction."
---

## The lab, and the safety net PostgreSQL gives

A migration can fail: a constraint the data violates, a lock it cannot get, a process killed mid-run. What a failure leaves behind depends entirely on one property of the database, whether its schema changes are transactional, and PostgreSQL's are. The lab is one cluster called `mf` on port 6411 logging every statement, with a driver `mf.py` and a `schema_migrations` ledger, and it begins with the safety net the earlier lessons relied on without dwelling on it:

```console runnable
$ CPORT=6411 python3 mf.py rollback
transactional DDL rolls a failed migration back whole:
  migration failed on statement 2: 23514 CheckViolation
  column note was added by statement 1; after rollback it exists: False
  ledger: (empty)
nothing is half-applied; the whole migration is undone
```

The migration adds a column and then adds a check constraint that the existing row `-5` violates, so the second statement fails with `23514`, a `CheckViolation`. Because the whole migration ran in one transaction, the failure rolls back the first statement too: the `note` column that statement one added is gone, and the ledger is empty. There is no half-applied state. This is transactional DDL, and it is why a failed PostgreSQL migration is usually something you can simply fix and re-run: the database guarantees the migration is all-or-nothing.

## Not every database gives you that

The safety net is not universal. Many databases, MySQL among them, auto-commit each DDL statement, so there is no transaction to roll back:

```console runnable
$ CPORT=6411 python3 mf.py notransactional
without transactional DDL, each statement commits on its own:
  (this is what a database like MySQL does; shown here in autocommit)
  migration failed on statement 2: 23514 CheckViolation
  statement 1 already committed; column note exists: True
the half-applied change is left behind and must be cleaned up by hand
```

Run the same two statements where each commits on its own, as a database without transactional DDL does, and the picture is different: statement one's `note` column is committed and stays, and then statement two fails. The migration is half-applied, and nothing undoes the part that succeeded. On such a database a failed migration leaves the schema in a state that is neither the old one nor the new one, and someone has to clean it up by hand before the migration can be retried. Knowing which kind of database you are on is the first thing a migration author needs, because it decides what a failure costs.

## The statements even PostgreSQL cannot wrap

PostgreSQL's transactional DDL has one important gap: a few statements cannot run inside a transaction at all, and so cannot share the safety net:

```console runnable
$ CPORT=6411 python3 mf.py concurrently
some statements cannot share the transaction safety net at all:
  create index concurrently inside a transaction -> 25001 ActiveSqlTransaction
  run on its own, in autocommit, it succeeds
CONCURRENTLY must live in its own migration, outside any transaction
```

`CREATE INDEX CONCURRENTLY`, the lock-friendly index build from the safe-and-unsafe lesson, raises `25001`, an `ActiveSqlTransaction`, the moment it is run inside a transaction block, and succeeds only when run on its own in autocommit. It is non-transactional by nature, because it commits internally in several steps so that it can let writes continue. The consequence for migrations is that a `CONCURRENTLY` build must live in its own migration, outside any transaction, and therefore outside the all-or-nothing guarantee the other migrations enjoy. Which raises the question of what happens when such a build fails.

## A failed CONCURRENTLY build leaves a mess

Because a `CONCURRENTLY` build is not wrapped in a transaction, a failure partway through does not clean up after itself:

```console runnable
$ CPORT=6411 python3 mf.py cicinvalid
when a CONCURRENTLY build fails, it leaves an invalid index behind:
  create unique index concurrently -> 23505 UniqueViolation
  index items_sku_ux still exists, indisvalid = False
a failed CONCURRENTLY build does not clean up after itself
```

Building a unique index concurrently over data that has duplicates fails, here with `23505` as the build hits the two rows both holding `'A'`, and crucially the index is not removed. It is left in `pg_index` with `indisvalid = False`: a half-built, unusable index that the planner will ignore but that still exists, still takes space, and still has the name you wanted. This is the one place migrations routinely leave debris in PostgreSQL, precisely because it is the one place the transaction safety net does not reach.

## Recovering from the invalid index

The recovery is mechanical once you know to look for it: find the invalid index, drop it, fix what made the build fail, and build again:

```console runnable
$ CPORT=6411 python3 mf.py dropinvalid
recovery: find the invalid index, drop it, fix the cause, rebuild:
  invalid indexes on items: items_sku_ux
  after dropping it, fixing the data and rebuilding, indisvalid = True
the fix is forward: a corrected build, never a half-built index left in place
```

`pg_index` records every index's `indisvalid`, so `where not indisvalid` finds the leftovers from failed concurrent builds. You `DROP INDEX` the invalid one, fix the cause, here by removing the duplicate value, and rebuild, and this time `indisvalid` is true. The important discipline is the same forward-only rule from the rest of the module: you do not try to repair a half-built index in place, you drop it and build a correct one. A good migration runner checks for invalid indexes after a failed concurrent build and reports them, so they are never left to be discovered weeks later.

## Idempotent DDL, so a retry just finishes

Whether or not the database rolls back, the best protection against a partial failure is to write each migration so that re-running it is harmless:

```console runnable
$ CPORT=6411 python3 mf.py idempotent
idempotent DDL converges when a partly-applied migration is retried:
  a previous run already added column note
  retry with idempotent statements:
    add column if not exists note:   has note = True
    add column if not exists status: has status = True
if not exists and if exists let a retry finish instead of erroring on done work
```

A migration that died last time after adding the `note` column is retried, and because the statements are written `add column if not exists`, the already-done `note` is a no-op rather than a `42701` duplicate-column error, and the migration goes on to add the `status` column it never reached. `IF NOT EXISTS` on creates and `IF EXISTS` on drops make a migration converge on the intended state from wherever a previous run left off. On PostgreSQL this turns a rolled-back migration into a clean re-run; on a database without transactional DDL it is what makes a half-applied migration recoverable at all.

## One change per migration

The smaller a migration, the less a failure can leave in a bad state, and the non-transactional steps have to be separated out anyway:

```console runnable
$ CPORT=6411 python3 mf.py onechange
keep one logical change per migration, and isolate the non-transactional step:
  a migration bundling a normal change with a CONCURRENTLY build cannot be wrapped:
    bundled migration -> 25001 ActiveSqlTransaction
  so it is split: a transactional migration for the column, its own for the index:
    column present: True, index valid: True
a smaller migration has a smaller blast radius when it fails
```

A migration that bundles an ordinary column add with a `CONCURRENTLY` index build cannot be wrapped in a transaction, so the whole thing fails with `25001`: the transactional statement drags the non-transactional one, or the other way round, and neither can be made to work together. Split into two migrations, a transactional one for the column and its own for the index, both succeed. Keeping one logical change per migration follows from this: it is forced for the non-transactional statements, and it is good practice everywhere, because a migration that does one thing has the smallest possible blast radius when it fails.

## A migration that cannot get its lock

Not every failure is a bad statement; a migration can fail simply because it cannot acquire the lock it needs in time:

```console runnable
$ CPORT=6411 python3 mf.py timeout
a migration that cannot get its lock aborts, and rolls back whole:
  migration gave up waiting: 55P03 LockNotAvailable
  column note added: False
  ledger: (empty)
the timeout aborts the statement; the transaction leaves nothing behind
```

With another session holding the table, the migration's `alter table` waits, and with `lock_timeout` set to 150ms it gives up with `55P03`, a `LockNotAvailable`, the pattern from the safe-and-unsafe lesson. Because the migration ran in a transaction, the timeout aborts the whole thing: the `note` column is not added and the ledger stays empty. A `lock_timeout` on a migration is not just about politeness to the application, it is about failing cleanly, so a migration that cannot get its lock backs out entirely rather than half-running or blocking forever.

## A migration killed in flight

The last failure is the abrupt one: the migration process is killed, or the connection drops, in the middle. Transactional DDL covers this too:

```console runnable
$ CPORT=6411 python3 mf.py crash
a migration killed mid-transaction leaves nothing, by atomicity:
  the migration created widgets and recorded 009, then the process was killed
  after the kill, table widgets exists: False
  ledger has 009: False
the DDL and its ledger row commit together or not at all, so they never disagree
```

The migration creates a table and records its version in the ledger, and then the process is killed before it commits. Afterwards neither change survives: the `widgets` table does not exist, and the ledger does not hold `009`. Because the schema change and its ledger row are in the same transaction, they commit together or not at all, so the ledger can never claim a migration that did not land, nor miss one that did. This is why putting the ledger insert in the same transaction as the migration, back in the first lesson, mattered: it is what makes a killed migration safe.

## The rule

A migration that can fail is a migration you design for failure, and the whole lesson is five habits:

```console runnable
$ CPORT=6411 python3 mf.py rule
when a migration can fail, five habits keep the damage small:
  know what your database rolls back; PostgreSQL rolls back DDL, many do not
  wrap what you can in a transaction, so a failure undoes the whole migration
  isolate what you cannot wrap, like CONCURRENTLY, in its own migration
  write idempotent DDL, so a retry finishes instead of erroring on done work
  keep one change per migration, and fix forward with a new migration
the goal: every failure leaves a state you can retry into, never one to repair by hand
```

Know what your database rolls back, because PostgreSQL rolls back DDL and many databases do not; wrap what you can in a transaction, so a failure undoes the whole migration; isolate what you cannot wrap, like `CONCURRENTLY`, in its own migration, and check it for invalid leftovers; write idempotent DDL with `IF NOT EXISTS` and `IF EXISTS`, so a retry finishes instead of erroring; and keep one change per migration, fixing forward with a new migration rather than editing a failed one. The aim through all of them is a single property: that every way a migration can fail leaves a state you can retry into, never one you have to repair by hand. That property is what makes schema change safe to automate, and it closes the module.

```quiz
id: q-mf-transactional
question: "A migration adds a column, then adds a check constraint the data violates, failing with `23514`. On PostgreSQL the `note` column is gone afterward and the ledger is empty. Why?"
options:
  - text: "PostgreSQL's DDL is transactional, so the whole migration ran in one transaction and the failure rolled back statement one along with statement two."
    correct: true
    explain: "Transactional DDL makes a migration all-or-nothing: because the second statement failed, the first is undone too, leaving no half-applied state."
  - text: "The column add was automatically retried and cleaned up by autovacuum."
    why: "Nothing retries or vacuums the column away; it is gone because the transaction rolled back as a unit when statement two failed."
  - text: "`ALTER TABLE` never actually adds a column until the next statement succeeds."
    why: "Statement one did add the column within the transaction; the rollback is what removes it, because the transaction as a whole failed."
  - text: "The check constraint deleted the column as part of its failure."
    why: "A failed constraint does not delete columns. The column disappears because the enclosing transaction rolled back, not as a side effect of the constraint."
```

```quiz
id: q-mf-nontransactional
question: "The same two-statement migration run where each statement auto-commits (as a database like MySQL does) fails on statement two but leaves the `note` column behind. What does this mean for such a database?"
options:
  - text: "A failed migration can leave the schema half-applied, in neither the old nor new state, and it must be cleaned up by hand before it can be retried."
    correct: true
    explain: "Without transactional DDL there is no transaction to roll back, so statement one's committed change persists and someone has to undo it manually."
  - text: "The migration will finish on its own once the data is fixed."
    why: "Nothing resumes the migration automatically; the half-applied change sits there, and a retry would hit statement one's already-done change unless it is cleaned up or made idempotent."
  - text: "The database automatically rolls back committed DDL after a later failure."
    why: "That is exactly what a non-transactional database does not do: each statement committed independently, so the earlier one stays applied."
  - text: "It means statement two actually succeeded despite the error."
    why: "Statement two failed; the point is that statement one had already committed, leaving the migration half-applied."
```

```quiz
id: q-mf-concurrently-wrap
question: "`CREATE INDEX CONCURRENTLY` raises `25001` inside a transaction and only works run alone in autocommit. What does that force on a migration?"
options:
  - text: "A CONCURRENTLY build must live in its own migration, outside any transaction, and so outside the all-or-nothing guarantee the other migrations get."
    correct: true
    explain: "It commits internally in steps so writers can continue, which is incompatible with running inside one transaction; it has to be isolated into its own migration."
  - text: "It must be wrapped in a sub-transaction or savepoint instead."
    why: "Savepoints are still inside a transaction; `CONCURRENTLY` cannot run in a transaction block at all, so it must be its own autocommit migration."
  - text: "The migration should drop `CONCURRENTLY` and use a plain `CREATE INDEX`."
    why: "A plain build blocks writers, which is what `CONCURRENTLY` exists to avoid. The right move is to isolate the concurrent build, not abandon it."
  - text: "It can only run during a maintenance window with the app stopped."
    why: "`CONCURRENTLY` is designed to run against a live application; the constraint is that it cannot be in a transaction, not that the app must be down."
```

```quiz
id: q-mf-invalid-index
question: "A `CREATE UNIQUE INDEX CONCURRENTLY` over data with duplicates fails with `23505`. What does PostgreSQL leave behind, and why is this the one place migrations leave debris?"
options:
  - text: "An index with `indisvalid = false`: a half-built, unusable index that still exists, because the non-transactional build has no transaction to clean it up."
    correct: true
    explain: "The concurrent build is outside the transaction safety net, so a failure cannot be rolled back; the invalid index remains and must be dropped explicitly."
  - text: "Nothing; the failed build removes its own partial index automatically."
    why: "That is exactly what it does not do. A failed concurrent build leaves an invalid index precisely because it is not transactional."
  - text: "A valid index that simply excludes the duplicate rows."
    why: "A unique build cannot exclude the duplicates; it fails and leaves an invalid index, not a valid partial one."
  - text: "A lock on the table that must be cleared before retrying."
    why: "It leaves an invalid index, not a lingering lock. The recovery is to drop the invalid index, not to clear a lock."
```

```quiz
id: q-mf-recover-index
question: "How do you recover from a failed concurrent index build?"
options:
  - text: "Find indexes with `indisvalid = false`, drop the invalid one, fix what made the build fail, and build again, forward."
    correct: true
    explain: "`pg_index.indisvalid` surfaces the leftovers; the forward-only fix is to drop and rebuild, never to repair the half-built index in place."
  - text: "Run `REINDEX` on the invalid index to finish building it."
    why: "A good runner drops the invalid index and builds a fresh one after fixing the cause; reusing the half-built index is not the recommended recovery, and the underlying duplicate data would still fail."
  - text: "Mark the index valid with an update to `pg_index`."
    why: "Flipping `indisvalid` by hand would declare an incomplete index usable and corrupt query results. You drop it and rebuild."
  - text: "Leave it; an invalid index is harmless and will be ignored."
    why: "The planner ignores it, but it still exists, takes space, and holds the name you need. Recovery means dropping it and rebuilding."
```

```quiz
id: q-mf-idempotent
question: "A migration that died after adding `note` is retried with `add column if not exists note` and `add column if not exists status`, and it converges. What does idempotent DDL buy you?"
options:
  - text: "A retry finishes from wherever the last run stopped instead of erroring on already-done work, which is what makes a partial failure recoverable."
    correct: true
    explain: "`IF NOT EXISTS` and `IF EXISTS` make each statement a no-op when already applied, so re-running the migration drives the schema to the intended state."
  - text: "It guarantees the migration runs in a single transaction."
    why: "Idempotence is about safe re-runs, not transaction scope; the two are independent. A non-transactional database benefits from idempotent DDL too."
  - text: "It prevents the migration from ever failing in the first place."
    why: "It does not prevent failures; it makes recovering from one a clean re-run rather than a manual cleanup."
  - text: "It removes the need for a `schema_migrations` ledger."
    why: "The ledger still tracks which migrations ran; idempotent DDL only makes an individual migration safe to re-execute if needed."
```

```quiz
id: q-mf-one-change
question: "A migration bundling an ordinary column add with a `CONCURRENTLY` index build fails with `25001`, and splitting it into two migrations fixes it. What general practice does this support?"
options:
  - text: "One logical change per migration: it is forced for non-transactional statements, and everywhere else it keeps a failure's blast radius small."
    correct: true
    explain: "The concurrent build cannot share a transaction with other DDL, so it must be its own migration; keeping every migration to one change is the same discipline generalized."
  - text: "Always bundle related changes so they share one transaction and commit together."
    why: "Bundling a concurrent build with other DDL is exactly what failed here. Smaller, single-change migrations are safer and sometimes required."
  - text: "Put every migration's statements in autocommit to avoid `25001`."
    why: "Running ordinary DDL in autocommit throws away the transactional safety net. The fix is to isolate the concurrent build, not to drop transactions for everything."
  - text: "The error means the column add is invalid and should be removed."
    why: "The column add is fine; `25001` is about the concurrent build not being allowed in a transaction. The fix is to split, not to drop the column change."
```

```quiz
id: q-mf-timeout
question: "A migration's `alter table` waits on a lock held by another session and, with `lock_timeout` at 150ms, fails with `55P03`. The `note` column is not added and the ledger is empty. What does this show?"
options:
  - text: "A lock timeout makes a migration fail cleanly: because it ran in a transaction, giving up on the lock rolls the whole migration back, leaving nothing partial."
    correct: true
    explain: "`lock_timeout` is not only courtesy to the application; it ensures a migration that cannot get its lock backs out entirely instead of half-running or blocking forever."
  - text: "The timeout corrupted the migration, so it must be manually repaired."
    why: "Nothing is corrupted; the transaction rolled back cleanly, leaving the schema and ledger untouched. The migration can simply be retried."
  - text: "`55P03` means the migration committed but the index is invalid."
    why: "`55P03` is `LockNotAvailable`: the migration never acquired its lock and rolled back. No change was committed."
  - text: "The column was added but the ledger entry was lost."
    why: "Neither happened: the whole transaction rolled back, so the column was not added and the ledger was not written."
```

```quiz
id: q-mf-crash
question: "A migration creates a table and records its version, then the process is killed before commit. Afterward the table does not exist and the ledger does not hold the version. Why can they never disagree?"
options:
  - text: "The schema change and its ledger insert are in the same transaction, so they commit together or not at all; a kill rolls back both."
    correct: true
    explain: "Putting the ledger row in the migration's transaction is what makes a killed migration safe: the ledger can never claim a change that did not land or miss one that did."
  - text: "PostgreSQL replays the killed migration automatically on the next connection."
    why: "Nothing replays it; the transaction simply rolled back on disconnect. Safety comes from atomicity, not from automatic replay."
  - text: "The ledger is updated only after a separate confirmation step that the kill skipped."
    why: "The ledger insert is part of the same transaction, not a later step. Its atomicity with the DDL is exactly what prevents disagreement."
  - text: "The table was created but hidden because the ledger has no record of it."
    why: "The table genuinely does not exist; the create rolled back with the transaction. Visibility is not the mechanism, atomic commit is."
```

What a failed migration leaves behind depends on one property of the database: whether its schema changes are transactional. PostgreSQL's are. A migration that adds a column and then adds a check constraint the data violates fails with `23514`, and because the whole migration ran in one transaction the first statement rolls back with the second, so the column is gone and the ledger is empty, with no half-applied state. Many databases, MySQL among them, auto-commit each DDL statement, so the same migration leaves the column committed and the constraint failed, a half-applied schema someone has to repair by hand before it can be retried. Knowing which kind of database you are on is the first thing a migration author needs, because it decides what a failure costs.

PostgreSQL's safety net has one gap: a few statements cannot run in a transaction at all. `CREATE INDEX CONCURRENTLY` raises `25001` inside a transaction block and succeeds only alone in autocommit, because it commits internally so writers can continue, so it must live in its own migration outside the all-or-nothing guarantee. That is the one place migrations routinely leave debris: a concurrent build that fails, for instance a unique build over duplicate data failing with `23505`, does not clean up after itself but leaves an index with `indisvalid = false`, half-built and unusable but still present. The recovery is mechanical: query `pg_index` for `not indisvalid`, drop the leftover, fix the cause, and rebuild forward, never repairing a half-built index in place. A good migration runner checks for invalid indexes after a failed concurrent build so they are not discovered weeks later.

The habits that make failure survivable are the same whether or not the database rolls back. Write idempotent DDL, `add column if not exists` and `drop ... if exists`, so a retry finishes from wherever the last run stopped instead of erroring on done work. Keep one logical change per migration: it is forced for the non-transactional statements, which cannot share a transaction with other DDL, and it keeps every failure's blast radius small. Set a `lock_timeout` so a migration that cannot get its lock fails with `55P03` and, being transactional, rolls back whole rather than half-running or blocking forever. And put the ledger insert in the same transaction as the migration, so a migration killed mid-flight leaves neither the change nor its ledger row, and the two can never disagree. Through all of them the aim is one property: that every way a migration can fail leaves a state you can retry into, never one you have to repair by hand.

## Practical tasks

```task
id: mf-t1
title: "What a failure leaves behind"
folder: /home/learner/lab/mf-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mf-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6412
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mf-t1'
  fsync = off
  cluster_name = 'mfl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/mf.py $W/mf.py
  echo "setup done"
goal: |
  A cluster is running on port 6412 logging every statement, and `mf.py` is already written and reads the port from `CPORT`. It keeps a `schema_migrations` ledger and the tables each change needs, resetting them each run. Show what a failed migration leaves behind, with and without transactional DDL, and the atomicity that protects a killed one.
  rollback.txt: a two-statement migration whose second statement fails with `23514`, rolled back whole so the first statement's column is gone and the ledger is empty.
  notransactional.txt: the same migration with each statement auto-committing, leaving the first change applied and the schema half-migrated.
  wrapvsnot.txt: the two side by side, the wrapped one leaving nothing and the unwrapped one leaving the column.
  crash.txt: a migration killed before commit, leaving neither its table nor its ledger row.
hints:
  - 'Set CPORT to 6412 so mf.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are rollback for rollback.txt, notransactional for notransactional.txt, wrapvsnot for wrapvsnot.txt, crash for crash.txt.'
  - 'Transactional DDL rolls a failed migration back whole; without it each statement commits on its own.'
  - '23514 is a CheckViolation: the constraint failed against existing data.'
  - 'The migration''s DDL and its ledger insert share one transaction, so a kill leaves neither.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mf-t1
  W=/home/learner/lab/mf-t1
  export CPORT=6412
  echo "=== transactional DDL rolls a failure back whole" > $W/rollback.txt
  python3 mf.py rollback >> $W/rollback.txt
  echo "=== without it, a failure leaves half-applied state" > $W/notransactional.txt
  python3 mf.py notransactional >> $W/notransactional.txt
  echo "=== wrapped and unwrapped, side by side" > $W/wrapvsnot.txt
  python3 mf.py wrapvsnot >> $W/wrapvsnot.txt
  echo "=== a killed migration leaves nothing" > $W/crash.txt
  python3 mf.py crash >> $W/crash.txt
  cd $W
  for F in rollback.txt notransactional.txt wrapvsnot.txt crash.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' rollback.txt notransactional.txt wrapvsnot.txt crash.txt
  ls -1 rollback.txt notransactional.txt wrapvsnot.txt crash.txt
checks:
  - name: "transactional DDL rolls a failure back whole"
    run: cd /home/learner/lab/mf-t1 && test -s rollback.txt && cat rollback.txt
    expect: |
      === transactional DDL rolls a failure back whole
      transactional DDL rolls a failed migration back whole:
        migration failed on statement 2: 23514 CheckViolation
        column note was added by statement 1; after rollback it exists: False
        ledger: (empty)
      nothing is half-applied; the whole migration is undone
  - name: "without it, a failure leaves half-applied state"
    run: cd /home/learner/lab/mf-t1 && test -s notransactional.txt && cat notransactional.txt
    expect: |
      === without it, a failure leaves half-applied state
      without transactional DDL, each statement commits on its own:
        (this is what a database like MySQL does; shown here in autocommit)
        migration failed on statement 2: 23514 CheckViolation
        statement 1 already committed; column note exists: True
      the half-applied change is left behind and must be cleaned up by hand
  - name: "wrapped and unwrapped, side by side"
    run: cd /home/learner/lab/mf-t1 && test -s wrapvsnot.txt && cat wrapvsnot.txt
    expect: |
      === wrapped and unwrapped, side by side
      the same failing migration, wrapped and unwrapped:
        wrapped:   failed 23514, column note exists after: False
        unwrapped: failed 23514, column note exists after: True
      transactional DDL is the difference between a clean retry and a hand cleanup
  - name: "a killed migration leaves nothing"
    run: cd /home/learner/lab/mf-t1 && test -s crash.txt && cat crash.txt
    expect: |
      === a killed migration leaves nothing
      a migration killed mid-transaction leaves nothing, by atomicity:
        the migration created widgets and recorded 009, then the process was killed
        after the kill, table widgets exists: False
        ledger has 009: False
      the DDL and its ledger row commit together or not at all, so they never disagree
```

```task
id: mf-t2
title: "The statements the net does not cover"
folder: /home/learner/lab/mf-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mf-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6413
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mf-t2'
  fsync = off
  cluster_name = 'mfl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/mf.py $W/mf.py
  echo "setup done"
goal: |
  A cluster is running on port 6413 logging every statement, and `mf.py` reads the port from `CPORT`. Show the statements PostgreSQL cannot wrap, the invalid index a failed concurrent build leaves, and how to recover it.
  concurrently.txt: `CREATE INDEX CONCURRENTLY` refused inside a transaction with `25001`, and succeeding run alone.
  cicinvalid.txt: a failed concurrent unique build leaving an index with `indisvalid` false behind.
  dropinvalid.txt: finding the invalid index, dropping it, fixing the data, and rebuilding to a valid one.
  recoverindex.txt: the whole recovery in one pass, the failed build then the clean rebuild.
hints:
  - 'Set CPORT to 6413 so mf.py reaches this task cluster.'
  - 'The subcommands are concurrently for concurrently.txt, cicinvalid for cicinvalid.txt, dropinvalid for dropinvalid.txt, recoverindex for recoverindex.txt.'
  - '25001 is ActiveSqlTransaction: CONCURRENTLY cannot run inside a transaction block.'
  - 'A failed concurrent build leaves an index with indisvalid false; pg_index surfaces it.'
  - 'Recovery is forward: drop the invalid index, fix the cause, and build again.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mf-t2
  W=/home/learner/lab/mf-t2
  export CPORT=6413
  echo "=== CONCURRENTLY cannot share the transaction net" > $W/concurrently.txt
  python3 mf.py concurrently >> $W/concurrently.txt
  echo "=== a failed build leaves an invalid index" > $W/cicinvalid.txt
  python3 mf.py cicinvalid >> $W/cicinvalid.txt
  echo "=== find it, drop it, fix the cause, rebuild" > $W/dropinvalid.txt
  python3 mf.py dropinvalid >> $W/dropinvalid.txt
  echo "=== the whole recovery in one pass" > $W/recoverindex.txt
  python3 mf.py recoverindex >> $W/recoverindex.txt
  cd $W
  for F in concurrently.txt cicinvalid.txt dropinvalid.txt recoverindex.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' concurrently.txt cicinvalid.txt dropinvalid.txt recoverindex.txt
  ls -1 concurrently.txt cicinvalid.txt dropinvalid.txt recoverindex.txt
checks:
  - name: "CONCURRENTLY cannot share the transaction net"
    run: cd /home/learner/lab/mf-t2 && test -s concurrently.txt && cat concurrently.txt
    expect: |
      === CONCURRENTLY cannot share the transaction net
      some statements cannot share the transaction safety net at all:
        create index concurrently inside a transaction -> 25001 ActiveSqlTransaction
        run on its own, in autocommit, it succeeds
      CONCURRENTLY must live in its own migration, outside any transaction
  - name: "a failed build leaves an invalid index"
    run: cd /home/learner/lab/mf-t2 && test -s cicinvalid.txt && cat cicinvalid.txt
    expect: |
      === a failed build leaves an invalid index
      when a CONCURRENTLY build fails, it leaves an invalid index behind:
        create unique index concurrently -> 23505 UniqueViolation
        index items_sku_ux still exists, indisvalid = False
      a failed CONCURRENTLY build does not clean up after itself
  - name: "find it, drop it, fix the cause, rebuild"
    run: cd /home/learner/lab/mf-t2 && test -s dropinvalid.txt && cat dropinvalid.txt
    expect: |
      === find it, drop it, fix the cause, rebuild
      recovery: find the invalid index, drop it, fix the cause, rebuild:
        invalid indexes on items: items_sku_ux
        after dropping it, fixing the data and rebuilding, indisvalid = True
      the fix is forward: a corrected build, never a half-built index left in place
  - name: "the whole recovery in one pass"
    run: cd /home/learner/lab/mf-t2 && test -s recoverindex.txt && cat recoverindex.txt
    expect: |
      === the whole recovery in one pass
      the failed build: 23505, invalid index left behind:
        items_sku_ux indisvalid = False
        dropped, fixed the data, rebuilt: indisvalid = True
      recovery is drop the invalid index, fix the cause, build forward
```

```task
id: mf-t3
title: "Designing migrations for failure"
folder: /home/learner/lab/mf-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mf-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6414
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mf-t3'
  fsync = off
  cluster_name = 'mfl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/mf.py $W/mf.py
  echo "setup done"
goal: |
  A cluster is running on port 6414 logging every statement, and `mf.py` reads the port from `CPORT`. Show the habits that make a migration survive a partial failure.
  idempotent.txt: idempotent DDL letting a retry finish a partly-applied migration instead of erroring on done work.
  onechange.txt: a bundled transactional-and-concurrent migration failing with `25001`, split into one change each so both succeed.
  timeout.txt: a migration that cannot get its lock failing with `55P03` under `lock_timeout` and rolling back whole.
  rule.txt: the five habits that keep a failure small, with the goal they serve.
hints:
  - 'Set CPORT to 6414 so mf.py reaches this task cluster.'
  - 'The subcommands are idempotent for idempotent.txt, onechange for onechange.txt, timeout for timeout.txt, rule for rule.txt.'
  - 'IF NOT EXISTS and IF EXISTS let a retry converge instead of erroring on already-done work.'
  - 'A concurrent build cannot share a transaction with other DDL, which forces one change per migration.'
  - '55P03 under lock_timeout aborts the statement; being transactional, the whole migration rolls back.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mf-t3
  W=/home/learner/lab/mf-t3
  export CPORT=6414
  echo "=== idempotent DDL lets a retry finish" > $W/idempotent.txt
  python3 mf.py idempotent >> $W/idempotent.txt
  echo "=== one logical change per migration" > $W/onechange.txt
  python3 mf.py onechange >> $W/onechange.txt
  echo "=== a lock timeout aborts and rolls back whole" > $W/timeout.txt
  python3 mf.py timeout >> $W/timeout.txt
  echo "=== the habits that keep a failure small" > $W/rule.txt
  python3 mf.py rule >> $W/rule.txt
  cd $W
  for F in idempotent.txt onechange.txt timeout.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' idempotent.txt onechange.txt timeout.txt rule.txt
  ls -1 idempotent.txt onechange.txt timeout.txt rule.txt
checks:
  - name: "idempotent DDL lets a retry finish"
    run: cd /home/learner/lab/mf-t3 && test -s idempotent.txt && cat idempotent.txt
    expect: |
      === idempotent DDL lets a retry finish
      idempotent DDL converges when a partly-applied migration is retried:
        a previous run already added column note
        retry with idempotent statements:
          add column if not exists note:   has note = True
          add column if not exists status: has status = True
      if not exists and if exists let a retry finish instead of erroring on done work
  - name: "one logical change per migration"
    run: cd /home/learner/lab/mf-t3 && test -s onechange.txt && cat onechange.txt
    expect: |
      === one logical change per migration
      keep one logical change per migration, and isolate the non-transactional step:
        a migration bundling a normal change with a CONCURRENTLY build cannot be wrapped:
          bundled migration -> 25001 ActiveSqlTransaction
        so it is split: a transactional migration for the column, its own for the index:
          column present: True, index valid: True
      a smaller migration has a smaller blast radius when it fails
  - name: "a lock timeout aborts and rolls back whole"
    run: cd /home/learner/lab/mf-t3 && test -s timeout.txt && cat timeout.txt
    expect: |
      === a lock timeout aborts and rolls back whole
      a migration that cannot get its lock aborts, and rolls back whole:
        migration gave up waiting: 55P03 LockNotAvailable
        column note added: False
        ledger: (empty)
      the timeout aborts the statement; the transaction leaves nothing behind
  - name: "the habits that keep a failure small"
    run: cd /home/learner/lab/mf-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the habits that keep a failure small
      when a migration can fail, five habits keep the damage small:
        know what your database rolls back; PostgreSQL rolls back DDL, many do not
        wrap what you can in a transaction, so a failure undoes the whole migration
        isolate what you cannot wrap, like CONCURRENTLY, in its own migration
        write idempotent DDL, so a retry finishes instead of erroring on done work
        keep one change per migration, and fix forward with a new migration
      the goal: every failure leaves a state you can retry into, never one to repair by hand
```
