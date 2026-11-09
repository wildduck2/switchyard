---
id: safe-and-unsafe-changes
title: "Safe and unsafe changes"
objective: "Classify the common schema changes by the lock they take, and name the safe form of each unsafe one."
objectives:
  - "Read the lock a schema change takes from `pg_locks`, and recognise `AccessExclusiveLock` as the one that blocks every reader and writer."
  - "Tell a bounded catalogue change from an unbounded scan or rewrite held under the same lock, and set `lock_timeout` so a blocked migration fails fast."
  - "Convert each unsafe change into its safe form: a `NOT VALID` constraint then `VALIDATE`, `CREATE INDEX CONCURRENTLY`, or a new column instead of a type change."
---

## The lab, and reading a lock

A migration that is correct can still take down a busy database, because the question is not only what a change does but what it locks while it does it. Every `ALTER TABLE` takes a lock on the table, and the strength of that lock decides who else can read and write while the change runs. A heavy lock on a table that a thousand requests a second are hitting is an outage, however small the change. So the first thing to learn is how to see the lock a change takes, before you run it anywhere that matters. The lab is one cluster called `su` on port 6395 logging every statement, with a `widgets` table, and a driver `su.py` that runs each change in a transaction and reads the lock back out of `pg_locks`:

```console runnable
$ CPORT=6395 python3 su.py locktool
to see the lock a change takes, run it in a transaction and read pg_locks:
  alter table widgets add column note text
  lock held on widgets: AccessExclusiveLock
the lock is held from the statement until the transaction ends
```

The trick is that a lock is held until the transaction that took it ends, so if you run the change inside a transaction and do not commit, the lock sits there in `pg_locks` for you to read. Here `alter table widgets add column note text` is holding an `AccessExclusiveLock` on `widgets`. That is the name to recognise: it is the strongest table lock PostgreSQL has, and the rest of the lesson is about which changes take it, which take something weaker, and how to turn the first kind into the second.

## ACCESS EXCLUSIVE, the lock that blocks everyone

`AccessExclusiveLock` conflicts with every other lock, including the `AccessShareLock` that a plain `SELECT` takes. While a change holds it, no one can read the table and no one can write it; they all wait. A great many ordinary `ALTER TABLE` forms take it:

```console runnable
$ CPORT=6395 python3 su.py accessx
the changes that take ACCESS EXCLUSIVE, the lock that blocks every reader and writer:
  add a column:          AccessExclusiveLock
  drop a column:         AccessExclusiveLock
  set a column not null: AccessExclusiveLock
  change a column's type: AccessExclusiveLock, ShareLock
all four take the same lock; what differs is whether they also rewrite the table
```

Adding a column, dropping a column, renaming a column, and setting a column `NOT NULL` all take `AccessExclusiveLock`. The lock itself is the same in every case, so from the point of view of who is blocked, they look identical. What separates a change you can run on a live table from one that causes an outage is not the lock's strength but how long it is held, and that comes down to what else the change does while holding it: nothing, a full scan, or a full rewrite. The next three sections take those apart.

## The same lock, but a rewrite

The cheapest `ALTER TABLE` changes only the catalogue: they record the new shape and return, holding the lock for a few milliseconds. The most expensive rewrite every row in the table, holding the lock for as long as that takes, which on a large table is the outage. Two forms of the same statement, adding a column, land on opposite sides of that line:

```console runnable
$ CPORT=6395 python3 su.py rewrite
the same lock, but one rewrites every row and one does not:
  add column with a constant default: table rewritten: f
  add column with a volatile default: table rewritten: t
a constant default is a catalogue change; a volatile one rewrites the whole table
```

Adding a column with a constant default does not rewrite the table: `table rewritten: f`. Since PostgreSQL 11 the default is stored once in the catalogue and handed back for existing rows on read, so the change is instant whatever the table's size. Adding a column with a *volatile* default, one that must produce a different value per row like `clock_timestamp()`, cannot do that trick, because every row needs its own value, so it rewrites the whole table: `table rewritten: t`. The lock is `AccessExclusiveLock` either way; the difference between a safe change and an outage is entirely in the rewrite. The safe form of the volatile case is to add the column with no default, then backfill in batches, which the backfills lesson covers.

## NOT NULL, the slow way and the safe way

Setting a column `NOT NULL` is the classic trap: it takes `AccessExclusiveLock` and, under it, scans the entire table to prove no existing row is null. On a large table that scan is a long outage. PostgreSQL gives a way to do the same thing while barely blocking anyone, by splitting the work:

```console runnable
$ CPORT=6395 python3 su.py notnull
SET NOT NULL scans the whole table under ACCESS EXCLUSIVE:
  lock: AccessExclusiveLock
the safe form adds a NOT VALID check first, which does not scan:
  qty_nn convalidated: f
  validate constraint lock: ShareUpdateExclusiveLock
  qty_nn convalidated: t
NOT VALID then VALIDATE takes a weaker lock that lets writes continue
```

The naive `set not null` holds `AccessExclusiveLock` for the whole scan. The safe form adds a `CHECK (qty IS NOT NULL) NOT VALID` constraint first: `NOT VALID` tells PostgreSQL not to check existing rows, so it is a fast catalogue change, and `qty_nn convalidated: f` records that the old rows have not been verified. Then `VALIDATE CONSTRAINT` does the scan, but under `ShareUpdateExclusiveLock`, which does not block reads or writes, so the table stays available throughout; afterwards `convalidated: t`. The constraint now enforces not-null, and from PostgreSQL 12 a following `SET NOT NULL` can lean on the validated constraint and skip its own scan entirely. The pattern, add `NOT VALID` then `VALIDATE`, is the single most useful move in this lesson.

## An index, and CONCURRENTLY

Building an index does not take `AccessExclusiveLock`, but it is not free either: a plain `CREATE INDEX` takes a `ShareLock`, which allows other readers but blocks every writer until the index is built. On a table taking writes, that is a write outage for the length of the build.

```console runnable
$ CPORT=6395 python3 su.py index
CREATE INDEX takes a SHARE lock, which blocks writes but not reads:
  lock: ShareLock
CREATE INDEX CONCURRENTLY cannot run in a transaction:
  in a transaction: 25001 ActiveSqlTransaction
  outside one it builds without blocking writes, taking only ShareUpdateExclusiveLock
```

`create index widgets_name_idx` holds a `ShareLock`. The fix is `CREATE INDEX CONCURRENTLY`, which builds the index in the background taking only `ShareUpdateExclusiveLock`, so writes continue the whole time. It costs you two things, both seen here: it cannot run inside a transaction, so attempting it in one is refused with `25001`, an `ActiveSqlTransaction` error, which means it cannot be part of an ordinary wrapped migration and a failure can leave an invalid index to drop by hand. For an index on a live table those costs are almost always worth paying.

## A foreign key, NOT VALID then VALIDATE

Adding a foreign key has the same shape as setting `NOT NULL`: by default it validates every existing row, and it does so under a lock on the referencing table that blocks writes to it. The same split fixes it:

```console runnable
$ CPORT=6395 python3 su.py foreignkey
ADD FOREIGN KEY validates every existing row under a lock that blocks writes:
  lock on orders: AccessShareLock, ShareRowExclusiveLock
the safe form adds it NOT VALID, then validates separately:
  orders_widget_fk convalidated: f
  after validate: t
NOT VALID checks only new rows; VALIDATE checks the old ones without blocking writes
```

Adding the constraint directly takes a `ShareRowExclusiveLock` on `orders`, which blocks writes while it checks the rows. Adding it `NOT VALID` skips the check of existing rows, so it is fast and `convalidated: f`; new rows are still enforced from that moment. Then `VALIDATE CONSTRAINT` checks the old rows under a weaker lock that lets writes continue, and `convalidated: t`. It is the identical pattern to the not-null case, and for the same reason: separate the instant catalogue change from the slow scan, and run the scan under a lock that does not block the application.

## A type change rewrites, and has no shortcut

Some changes have no `NOT VALID` form because there is nothing to defer: the work is a rewrite, and a rewrite cannot be made cheap. Changing a column's type is the main one:

```console runnable
$ CPORT=6395 python3 su.py altertype
changing a column's type rewrites the table under ACCESS EXCLUSIVE:
  alter column qty type bigint: table rewritten: t
there is no NOT VALID form for a type change; the safe path is a new column,
backfilled and swapped in, which the expand-and-contract lesson builds
```

`alter column qty type bigint` rewrites the table, `table rewritten: t`, under `AccessExclusiveLock`, because every value has to be rebuilt in the new type. There is no NOT VALID here and no concurrent form; the statement is as blocking as it looks. The safe path is not a cleverer `ALTER`, it is to stop doing the change in place: add a new column of the new type, backfill it, switch the application over, and drop the old column, each step reversible and non-blocking. That multi-step dance is exactly what the expand-and-contract lesson is about.

## A held lock blocks everyone behind it

There is a second danger beyond the length of the lock, and it is worse: a statement waiting for a lock queues behind the holder, and everything that arrives after it queues behind the waiter. So a migration that blocks for thirty seconds does not delay thirty seconds of work, it delays every query that arrives during those thirty seconds, which on a busy table is a stampede. The defence is to never let a migration wait long for its lock:

```console runnable
$ CPORT=6395 python3 su.py lockwait
a migration behind a held ACCESS EXCLUSIVE lock waits, then blocks everyone behind it:
  migration with lock_timeout: 55P03 LockNotAvailable
lock_timeout makes the migration give up fast instead of piling writes up behind it
```

With another transaction holding `AccessExclusiveLock` on `widgets`, the migration sets `lock_timeout` to 150 milliseconds and tries its own `ALTER`; it gives up with `55P03`, a `LockNotAvailable` error, rather than joining the queue. Setting a short `lock_timeout` before a migration is how you keep a change that cannot get its lock from blocking every reader and writer that piles up behind it; the migration fails, you retry it later, and the application never notices. Running schema changes without a `lock_timeout` is how a one-second migration becomes a ten-minute incident.

## DROP COLUMN is fast

It is worth ending the heavy-lock tour with a reassuring one, because the lock name misleads. `DROP COLUMN` takes `AccessExclusiveLock`, which sounds frightening, but it does not rewrite the table:

```console runnable
$ CPORT=6395 python3 su.py safedrop
DROP COLUMN takes ACCESS EXCLUSIVE but does not rewrite the table:
  lock: AccessExclusiveLock
  table rewritten: f
the column is marked dropped in the catalogue; the space is reclaimed later by VACUUM
```

The lock is `AccessExclusiveLock` and yet `table rewritten: f`. Dropping a column only marks it dead in the catalogue; the old values stay on disk, invisible, and the space is reclaimed gradually by `VACUUM` later. So the drop itself is instant, held for a moment. The lesson is that the lock's name tells you who is blocked, not for how long: `AccessExclusiveLock` held for a millisecond is harmless, and the thing to fear is not the lock but the scan or rewrite that some changes do while holding it.

## The classification

The whole lesson is a table you can keep in your head: for each common change, the lock it takes, whether it scans or rewrites, and the safe form if it has one.

```console runnable
$ CPORT=6395 python3 su.py classify
the common changes, by the lock they take and the safe form of the unsafe ones:
  add column, constant default   AccessExclusive, no rewrite   already safe
  add column, volatile default   AccessExclusive, rewrites     split the default off
  set not null                   AccessExclusive, scans        check NOT VALID, then validate
  add foreign key                blocks writes, scans          add NOT VALID, then validate
  create index                   ShareLock, blocks writes      create index CONCURRENTLY
  change column type             AccessExclusive, rewrites     new column, backfill, swap
  drop column                    AccessExclusive, no rewrite   already safe
```

Read it as two columns that matter: does the change block writers or everyone, and does it do bounded or unbounded work under that lock. The already-safe changes, a constant-default column and a dropped column, are catalogue-only. The unsafe ones each have a safe form that trades one blocking statement for two cheaper ones: a `NOT VALID` constraint and a separate `VALIDATE`, a `CONCURRENTLY` index, or a whole expand-and-contract for a type change. Knowing which row you are on, before you run the migration, is the difference between a deploy and an outage.

```quiz
id: q-su-read-lock
question: "How does `su.py` make the lock a change takes visible in `pg_locks`?"
options:
  - text: "It runs the change inside a transaction and does not commit, so the lock is still held when it queries `pg_locks` for the current backend."
    correct: true
    explain: "A lock is held until its transaction ends. Running the DDL in an open transaction keeps the lock visible to read back."
  - text: "It reads a column on the table definition that records the lock the last change used."
    why: "No such column exists. Locks are runtime state in `pg_locks`, held only while a transaction holds them."
  - text: "It commits the change, then queries `pg_locks`, which reports the lock the committed statement took."
    why: "After commit the lock is released and gone from `pg_locks`. You must read it while the transaction is still open."
  - text: "It sets a configuration parameter that logs every lock to the output."
    why: "The driver reads `pg_locks` directly; it does not rely on lock logging. The lock is visible because the transaction is held open."
```

```quiz
id: q-su-access-exclusive
question: "A change holds an `AccessExclusiveLock` on a busy table. Who can use the table while it is held?"
options:
  - text: "No one: `AccessExclusiveLock` conflicts with every other lock, including the `AccessShareLock` a plain `SELECT` takes, so readers and writers all wait."
    correct: true
    explain: "It is the strongest table lock and conflicts with all others. While held, every query on the table blocks."
  - text: "Readers can continue; only writers are blocked."
    why: "That describes `ShareLock`. `AccessExclusiveLock` blocks reads too, because it conflicts with the read lock as well."
  - text: "Everyone, since `AccessExclusiveLock` is advisory and does not actually block queries."
    why: "It is a real, blocking lock, the strongest one. Nothing else can touch the table while it is held."
  - text: "Only other DDL is blocked; normal queries proceed."
    why: "Normal `SELECT` and `INSERT` take locks that conflict with `AccessExclusiveLock`, so they block too, not just DDL."
```

```quiz
id: q-su-rewrite
question: "`add column a int default 7` is instant, but `add column b timestamptz default clock_timestamp()` rewrites the whole table. Why the difference?"
options:
  - text: "A constant default is stored once in the catalogue and returned for old rows on read; a volatile default needs a different value per row, so every row must be written."
    correct: true
    explain: "Since PostgreSQL 11 a constant default is a catalogue change. A volatile default cannot be stored once, so it forces a full rewrite."
  - text: "`timestamptz` columns are always stored out of line, which requires a rewrite that `int` columns do not."
    why: "The type is not the reason. A constant `timestamptz` default would also be instant; it is the volatility that forces per-row values."
  - text: "The second statement takes a stronger lock, and stronger locks always rewrite."
    why: "Both take `AccessExclusiveLock`. The lock is identical; the rewrite is caused by the volatile default needing per-row values."
  - text: "The first adds a nullable column and the second a not-null one."
    why: "Neither is declared not-null here. The difference is constant versus volatile default, not nullability."
```

```quiz
id: q-su-not-null-safe
question: "What is the safe way to add a `NOT NULL` to a column on a large, live table?"
options:
  - text: "Add a `CHECK (col IS NOT NULL) NOT VALID` constraint, which is instant, then `VALIDATE CONSTRAINT`, which scans under a lock that allows reads and writes."
    correct: true
    explain: "The `NOT VALID` constraint is a fast catalogue change; the separate `VALIDATE` does the scan without blocking the application."
  - text: "Run `ALTER COLUMN SET NOT NULL` directly; it is always instant."
    why: "Run directly it scans the whole table under `AccessExclusiveLock`, blocking everyone for the length of the scan. That is the unsafe form."
  - text: "Set the column's default to a non-null value, which implies `NOT NULL`."
    why: "A default does not make a column `NOT NULL`, and existing nulls would remain. The safe path is `NOT VALID` then `VALIDATE`."
  - text: "Drop and re-create the column as `NOT NULL`."
    why: "That destroys the column's data and still rewrites. The safe path adds a `NOT VALID` check and validates it separately."
```

```quiz
id: q-su-concurrently
question: "What does `CREATE INDEX CONCURRENTLY` buy you, and what does it cost?"
options:
  - text: "It builds the index without blocking writes, taking only `ShareUpdateExclusiveLock`, but it cannot run inside a transaction and a failure can leave an invalid index."
    correct: true
    explain: "The gain is that writers continue; the costs are that it is non-transactional (`25001` inside a transaction) and can fail leaving an invalid index to drop."
  - text: "It builds the index faster by using more memory, with no behavioural cost."
    why: "It is usually slower, not faster; its benefit is not blocking writers. Its cost is being non-transactional and able to leave an invalid index."
  - text: "It builds the index inside the current transaction so it rolls back cleanly on error."
    why: "The opposite: it cannot run in a transaction at all, raising `25001`, and a failure leaves an invalid index precisely because there is no rollback."
  - text: "It takes `AccessExclusiveLock` but releases it faster than a plain `CREATE INDEX`."
    why: "It takes a weaker lock, `ShareUpdateExclusiveLock`, not `AccessExclusiveLock`, which is why writers are not blocked."
```

```quiz
id: q-su-foreign-key
question: "Adding a foreign key `NOT VALID` and then running `VALIDATE CONSTRAINT` achieves what?"
options:
  - text: "The `NOT VALID` add is instant and enforces the key on new rows at once; the separate `VALIDATE` checks the existing rows under a lock that does not block writes."
    correct: true
    explain: "It is the same split as the not-null case: a fast catalogue change that enforces new rows, then a slow check of old rows without a write-blocking lock."
  - text: "It permanently skips checking the existing rows, so old violations are tolerated."
    why: "`VALIDATE` does check the existing rows; `NOT VALID` only defers that check, it does not waive it."
  - text: "It makes the foreign key optional, enforced only when convenient."
    why: "The key is fully enforced after validation. The split is about locking, not about making the constraint optional."
  - text: "It avoids taking any lock on the referenced table."
    why: "Some locking is still involved; the point is that `VALIDATE` uses a weaker lock that lets writes continue, not that locking disappears."
```

```quiz
id: q-su-lock-timeout
question: "Why set a short `lock_timeout` before running a migration on a busy table?"
options:
  - text: "A migration waiting for a lock queues everything that arrives behind it; `lock_timeout` makes it give up with `55P03` instead of blocking the pile-up."
    correct: true
    explain: "The waiter blocks later queries behind it, turning a short migration into a stampede. `lock_timeout` lets it fail fast and be retried."
  - text: "It makes the migration acquire its lock faster."
    why: "`lock_timeout` does not speed up acquisition; it bounds how long the migration waits before giving up, protecting the queue behind it."
  - text: "It prevents the migration from taking `AccessExclusiveLock` at all."
    why: "It does not change which lock the migration wants, only how long it waits for it before failing with `55P03`."
  - text: "It rolls back any migration that takes longer than the timeout to run."
    why: "`lock_timeout` bounds waiting for a lock, not the runtime of a statement that already holds its lock. That is `statement_timeout`."
```

```quiz
id: q-su-drop-column
question: "`DROP COLUMN` takes `AccessExclusiveLock`. Why is it nonetheless safe to run on a large live table?"
options:
  - text: "It does not rewrite the table; it only marks the column dead in the catalogue, so the lock is held for a moment and the space is reclaimed later by `VACUUM`."
    correct: true
    explain: "The lock name says who is blocked, not for how long. A drop is a catalogue change held briefly, not a rewrite."
  - text: "`DROP COLUMN` actually takes a weaker lock than the output suggests."
    why: "It really does take `AccessExclusiveLock`; it is safe because it does no scan or rewrite, holding the lock only briefly."
  - text: "It rewrites the table but does so in the background without a lock."
    why: "It does not rewrite at all. The old data stays on disk until `VACUUM`, and the catalogue change is instant."
  - text: "Because dropping is reversible, the lock has no effect."
    why: "Dropping a column is not cheaply reversible, and the lock is real. It is safe because it does no unbounded work under the lock."
```

```quiz
id: q-su-classify
question: "What two things about a change decide whether it is safe to run on a live table?"
options:
  - text: "Whether its lock blocks writers or everyone, and whether it does bounded catalogue work or an unbounded scan or rewrite under that lock."
    correct: true
    explain: "Those are the two axes of the classification: who is blocked, and for how long. A heavy lock held briefly is fine; a long scan under any blocking lock is not."
  - text: "Whether the change is an `ALTER` or a `CREATE`, and how many columns it touches."
    why: "The statement keyword and column count do not decide safety. The lock strength and the amount of work under it do."
  - text: "Whether the table is large, and whether it has a primary key."
    why: "Table size matters only through the work a change does; a primary key is not the deciding factor. The axes are lock strength and bounded-versus-unbounded work."
  - text: "Whether the change is reversible, and whether it has a down migration."
    why: "Reversibility is the previous lesson's concern. Safety on a live table is about the lock and the work done under it."
```

Every `ALTER TABLE` takes a lock, and you can see which one by running the change in a transaction you do not commit and reading `pg_locks` for the current backend. The name to fear is `AccessExclusiveLock`: it conflicts with every other lock, including the read lock a plain `SELECT` takes, so while it is held no one reads or writes the table. Most ordinary alterations, adding, dropping, renaming a column, setting `NOT NULL`, take it. But the lock's name tells you only who is blocked, not for how long, and that second question is the one that decides safety. A heavy lock held for a millisecond is harmless; the danger is an unbounded scan or rewrite done while holding it.

So the classification has two axes: does the change block writers or everyone, and does it do bounded catalogue work or unbounded work under that lock. Adding a column with a constant default and dropping a column are catalogue-only and instant, even under `AccessExclusiveLock`. Adding a column with a volatile default, or changing a column's type, rewrites every row and holds the lock for the whole rewrite. Setting `NOT NULL` or adding a foreign key scans every row. `CREATE INDEX` takes a `ShareLock` that blocks writers for the length of the build. Each of these unbounded cases is the one that turns a one-line migration into an outage.

The unsafe changes have safe forms, and they share one idea: split the instant catalogue change from the slow check, and run the check under a weaker lock. Setting `NOT NULL` and adding a foreign key become a `NOT VALID` constraint, which is instant and enforces new rows, followed by a separate `VALIDATE CONSTRAINT` that scans the old rows under `ShareUpdateExclusiveLock` without blocking the application. A blocking `CREATE INDEX` becomes `CREATE INDEX CONCURRENTLY`, which does not block writers, at the cost of being non-transactional, raising `25001` inside a transaction, and able to leave an invalid index on failure. A type change has no shortcut and becomes a whole expand-and-contract. And around any migration, set a short `lock_timeout` so that a change which cannot get its lock fails fast with `55P03` rather than making every query that arrives behind it wait, which is how a one-second migration becomes a ten-minute incident.

## Practical tasks

```task
id: su-t1
title: "Reading the lock a change takes"
folder: /home/learner/lab/su-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/su-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6396
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/su-t1'
  fsync = off
  cluster_name = 'sul-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/su.py $W/su.py
  echo "setup done"
goal: |
  A cluster is running on port 6396 logging every statement, and `su.py` is already written and reads the port from `CPORT`. It runs each change in a transaction and reads the lock back out of `pg_locks`, resetting a `widgets` table each run. Show how to read a change's lock and which changes take the heavy one.
  locktool.txt: a change run in an open transaction, its `AccessExclusiveLock` read from `pg_locks`.
  accessx.txt: four ordinary alterations, all taking the same `AccessExclusiveLock`.
  rewrite.txt: a constant default that does not rewrite the table, and a volatile one that does.
  safedrop.txt: a dropped column, `AccessExclusiveLock` but no rewrite.
hints:
  - 'Set CPORT to 6396 so su.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are locktool for locktool.txt, accessx for accessx.txt, rewrite for rewrite.txt, safedrop for safedrop.txt.'
  - 'A lock is held until its transaction ends, so run the change in an open transaction to read it.'
  - 'AccessExclusiveLock conflicts with every other lock, so it blocks readers and writers alike.'
  - 'The lock tells you who is blocked; a rewrite tells you for how long.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/su-t1
  W=/home/learner/lab/su-t1
  export CPORT=6396
  echo "=== read a change's lock from an open transaction" > $W/locktool.txt
  python3 su.py locktool >> $W/locktool.txt
  echo "=== the changes that take ACCESS EXCLUSIVE" > $W/accessx.txt
  python3 su.py accessx >> $W/accessx.txt
  echo "=== the same lock, but one rewrites the table" > $W/rewrite.txt
  python3 su.py rewrite >> $W/rewrite.txt
  echo "=== DROP COLUMN takes the lock but does not rewrite" > $W/safedrop.txt
  python3 su.py safedrop >> $W/safedrop.txt
  cd $W
  for F in locktool.txt accessx.txt rewrite.txt safedrop.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' locktool.txt accessx.txt rewrite.txt safedrop.txt
  ls -1 locktool.txt accessx.txt rewrite.txt safedrop.txt
checks:
  - name: "read a change's lock from an open transaction"
    run: cd /home/learner/lab/su-t1 && test -s locktool.txt && cat locktool.txt
    expect: |
      === read a change's lock from an open transaction
      to see the lock a change takes, run it in a transaction and read pg_locks:
        alter table widgets add column note text
        lock held on widgets: AccessExclusiveLock
      the lock is held from the statement until the transaction ends
  - name: "the changes that take ACCESS EXCLUSIVE"
    run: cd /home/learner/lab/su-t1 && test -s accessx.txt && cat accessx.txt
    expect: |
      === the changes that take ACCESS EXCLUSIVE
      the changes that take ACCESS EXCLUSIVE, the lock that blocks every reader and writer:
        add a column:          AccessExclusiveLock
        drop a column:         AccessExclusiveLock
        rename a column:       AccessExclusiveLock
        set a column not null: AccessExclusiveLock
      all four take the same ACCESS EXCLUSIVE lock; what else each does, a rewrite or a scan or nothing, is the next few sections
  - name: "the same lock, but one rewrites the table"
    run: cd /home/learner/lab/su-t1 && test -s rewrite.txt && cat rewrite.txt
    expect: |
      === the same lock, but one rewrites the table
      the same lock, but one rewrites every row and one does not:
        add column with a constant default: table rewritten: f
        add column with a volatile default: table rewritten: t
      a constant default is a catalogue change; a volatile one rewrites the whole table
  - name: "DROP COLUMN takes the lock but does not rewrite"
    run: cd /home/learner/lab/su-t1 && test -s safedrop.txt && cat safedrop.txt
    expect: |
      === DROP COLUMN takes the lock but does not rewrite
      DROP COLUMN takes ACCESS EXCLUSIVE but does not rewrite the table:
        lock: AccessExclusiveLock
        table rewritten: f
      the column is marked dropped in the catalogue; the space is reclaimed later by VACUUM
```

```task
id: su-t2
title: "The safe form of each unsafe change"
folder: /home/learner/lab/su-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/su-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6397
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/su-t2'
  fsync = off
  cluster_name = 'sul-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/su.py $W/su.py
  echo "setup done"
goal: |
  A cluster is running on port 6397 logging every statement, and `su.py` reads the port from `CPORT`. Show the safe form of each change that would otherwise block the application, each trading one blocking statement for two cheaper ones.
  notnull.txt: `SET NOT NULL` the blocking way, and the `NOT VALID` then `VALIDATE` way.
  index.txt: `CREATE INDEX` blocking writes, and `CONCURRENTLY` refused in a transaction then run outside one.
  foreignkey.txt: a foreign key added `NOT VALID` and validated separately.
  safeforms.txt: the safe not-null and the concurrent index together, each taking a weaker lock.
hints:
  - 'Set CPORT to 6397 so su.py reaches this task cluster.'
  - 'The subcommands are notnull for notnull.txt, index for index.txt, foreignkey for foreignkey.txt, safeforms for safeforms.txt.'
  - 'NOT VALID makes a constraint instant by not checking existing rows; VALIDATE checks them under a weaker lock.'
  - 'CREATE INDEX CONCURRENTLY cannot run in a transaction and is refused with 25001 when tried in one.'
  - 'The safe forms share one idea: split the instant catalogue change from the slow scan.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/su-t2
  W=/home/learner/lab/su-t2
  export CPORT=6397
  echo "=== NOT NULL the slow way and the safe way" > $W/notnull.txt
  python3 su.py notnull >> $W/notnull.txt
  echo "=== CREATE INDEX blocks writes; CONCURRENTLY does not" > $W/index.txt
  python3 su.py index >> $W/index.txt
  echo "=== a foreign key NOT VALID then VALIDATE" > $W/foreignkey.txt
  python3 su.py foreignkey >> $W/foreignkey.txt
  echo "=== the safe forms, each taking a weaker lock" > $W/safeforms.txt
  python3 su.py safeforms >> $W/safeforms.txt
  cd $W
  for F in notnull.txt index.txt foreignkey.txt safeforms.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' notnull.txt index.txt foreignkey.txt safeforms.txt
  ls -1 notnull.txt index.txt foreignkey.txt safeforms.txt
checks:
  - name: "NOT NULL the slow way and the safe way"
    run: cd /home/learner/lab/su-t2 && test -s notnull.txt && cat notnull.txt
    expect: |
      === NOT NULL the slow way and the safe way
      SET NOT NULL scans the whole table under ACCESS EXCLUSIVE:
        lock: AccessExclusiveLock
      the safe form adds a NOT VALID check first, which does not scan:
        qty_nn convalidated: f
        validate constraint lock: ShareUpdateExclusiveLock
        qty_nn convalidated: t
      NOT VALID then VALIDATE takes a weaker lock that lets writes continue
  - name: "CREATE INDEX blocks writes; CONCURRENTLY does not"
    run: cd /home/learner/lab/su-t2 && test -s index.txt && cat index.txt
    expect: |
      === CREATE INDEX blocks writes; CONCURRENTLY does not
      CREATE INDEX takes a SHARE lock, which blocks writes but not reads:
        lock: ShareLock
      CREATE INDEX CONCURRENTLY cannot run in a transaction:
        in a transaction: 25001 ActiveSqlTransaction
        outside one it builds without blocking writes, taking only ShareUpdateExclusiveLock
  - name: "a foreign key NOT VALID then VALIDATE"
    run: cd /home/learner/lab/su-t2 && test -s foreignkey.txt && cat foreignkey.txt
    expect: |
      === a foreign key NOT VALID then VALIDATE
      ADD FOREIGN KEY validates every existing row under a lock that blocks writes:
        lock on orders: AccessShareLock, ShareRowExclusiveLock
      the safe form adds it NOT VALID, then validates separately:
        orders_widget_fk convalidated: f
        after validate: t
      NOT VALID checks only new rows; VALIDATE checks the old ones without blocking writes
  - name: "the safe forms, each taking a weaker lock"
    run: cd /home/learner/lab/su-t2 && test -s safeforms.txt && cat safeforms.txt
    expect: |
      === the safe forms, each taking a weaker lock
      the safe form of each unsafe change, each taking a weaker lock:
        not null via NOT VALID then validate: qty_nn valid t
        index via CONCURRENTLY: built t
      each avoids the ACCESS EXCLUSIVE scan or the SHARE write block of the naive form
```

```task
id: su-t3
title: "Rewrites, blocking, and the rule"
folder: /home/learner/lab/su-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/su-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6398
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/su-t3'
  fsync = off
  cluster_name = 'sul-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/su.py $W/su.py
  echo "setup done"
goal: |
  A cluster is running on port 6398 logging every statement, and `su.py` reads the port from `CPORT`. Show the changes that cannot be made cheap, how a held lock blocks everyone behind it, and the classification that sums the lesson up.
  readlock.txt: two changes and the different locks they hold, read from `pg_locks`.
  altertype.txt: a type change rewriting the table under `AccessExclusiveLock`, with no NOT VALID form.
  lockwait.txt: a migration behind a held lock giving up with `55P03` under `lock_timeout`.
  classify.txt: the common changes, by the lock they take and the safe form of the unsafe ones.
hints:
  - 'Set CPORT to 6398 so su.py reaches this task cluster.'
  - 'The subcommands are readlock for readlock.txt, altertype for altertype.txt, lockwait for lockwait.txt, classify for classify.txt.'
  - 'A type change rewrites every value and has no NOT VALID form; the safe path is a new column.'
  - 'A statement waiting for a lock queues everything behind it, so lock_timeout makes it fail fast with 55P03.'
  - 'The classification has two axes: who is blocked, and whether the work under the lock is bounded.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/su-t3
  W=/home/learner/lab/su-t3
  export CPORT=6398
  echo "=== two changes and the different locks they hold" > $W/readlock.txt
  python3 su.py readlock >> $W/readlock.txt
  echo "=== a type change rewrites, with no shortcut" > $W/altertype.txt
  python3 su.py altertype >> $W/altertype.txt
  echo "=== a held lock blocks everyone behind it" > $W/lockwait.txt
  python3 su.py lockwait >> $W/lockwait.txt
  echo "=== the changes, by lock and safe form" > $W/classify.txt
  python3 su.py classify >> $W/classify.txt
  cd $W
  for F in readlock.txt altertype.txt lockwait.txt classify.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' readlock.txt altertype.txt lockwait.txt classify.txt
  ls -1 readlock.txt altertype.txt lockwait.txt classify.txt
checks:
  - name: "two changes and the different locks they hold"
    run: cd /home/learner/lab/su-t3 && test -s readlock.txt && cat readlock.txt
    expect: |
      === two changes and the different locks they hold
      a change's lock is visible in pg_locks while its transaction is open:
        add column: AccessExclusiveLock
        create index: ShareLock
      read the mode to know whether a change blocks writers, readers, or everyone
  - name: "a type change rewrites, with no shortcut"
    run: cd /home/learner/lab/su-t3 && test -s altertype.txt && cat altertype.txt
    expect: |
      === a type change rewrites, with no shortcut
      changing a column's type rewrites the table under ACCESS EXCLUSIVE:
        alter column qty type bigint: table rewritten: t
      there is no NOT VALID form for a type change; the safe path is a new column,
      backfilled and swapped in, which the expand-and-contract lesson builds
  - name: "a held lock blocks everyone behind it"
    run: cd /home/learner/lab/su-t3 && test -s lockwait.txt && cat lockwait.txt
    expect: |
      === a held lock blocks everyone behind it
      a migration behind a held ACCESS EXCLUSIVE lock waits, then blocks everyone behind it:
        migration with lock_timeout: 55P03 LockNotAvailable
      lock_timeout makes the migration give up fast instead of piling writes up behind it
  - name: "the changes, by lock and safe form"
    run: cd /home/learner/lab/su-t3 && test -s classify.txt && cat classify.txt
    expect: |
      === the changes, by lock and safe form
      the common changes, by the lock they take and the safe form of the unsafe ones:
        add column, constant default   AccessExclusive, no rewrite   already safe
        add column, volatile default   AccessExclusive, rewrites     split the default off
        set not null                   AccessExclusive, scans        check NOT VALID, then validate
        add foreign key                blocks writes, scans          add NOT VALID, then validate
        create index                   ShareLock, blocks writes      create index CONCURRENTLY
        change column type             AccessExclusive, rewrites     new column, backfill, swap
        drop column                    AccessExclusive, no rewrite   already safe
```
