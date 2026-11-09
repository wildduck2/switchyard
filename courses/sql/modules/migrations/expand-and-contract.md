---
id: expand-and-contract
title: "Expand and contract"
objective: "Deploy a breaking change in three releases, with the code and the schema compatible at every step."
objectives:
  - "Explain why renaming a column in place breaks a rolling deploy, where old and new code run against one schema at once."
  - "Deploy a breaking change as expand, migrate, and contract, keeping a schema that both the old and new code can use at every step."
  - "Apply the same expand-migrate-contract shape to a column type change, avoiding the blocking in-place rewrite."
---

## The lab, and why a rename breaks

The previous lesson sorted schema changes by the lock they take; this one is about a change that is instant and locks almost nothing, and is still dangerous: renaming a column that deployed code depends on. The danger is not in the database, it is in the gap between the schema and the code. During a rolling deploy the old version of the application and the new version run at the same time, against one database, and a rename can satisfy only one of them. The lab is one cluster called `xc` on port 6399 logging every statement, with a `users` table whose column `name` the application reads, and a driver `xc.py`. Here is the rename done the naive way:

```console runnable
$ CPORT=6399 python3 xc.py why
renaming a column in place is atomic in SQL but breaks deployed code:
  alter table users rename column name to full_name
  old code  select name:      42703 UndefinedColumn
  new code  select full_name: ok (3 rows)
during a rolling deploy both versions run at once; the rename can please only one
```

The `alter table ... rename column name to full_name` runs instantly and atomically. But the moment it commits, every query the old code still runs against `name` fails with `42703`, an `UndefinedColumn` error, while the new code's queries against `full_name` work. There is no instant at which both are satisfied, so during the deploy window one half of your running application is throwing errors. The rename is not wrong; it is just not deployable on a live system in one step. The rest of the lesson is the step-by-step way that is.

## The three releases

The way to make a breaking change safe is to stop treating it as one change and deploy it as a sequence, where every intermediate schema works with both the code before it and the code after it. For a rename that sequence is three releases:

```console runnable
$ CPORT=6399 python3 xc.py plan
so a breaking change is deployed as three releases, compatible at every step:
  release 1  expand:   add full_name; old code still reads name
  release 2  migrate:  dual-write and backfill; code moves to full_name
  release 3  contract: drop name; only full_name remains
the table starts with just the old column name:
  (1, 'Ada'), (2, 'Linus'), (3, 'Grace')
```

Release one, **expand**, adds the new column without removing the old, so old code still reads `name`. Release two, **migrate**, keeps the two columns in step and fills in the history, then moves the code over to `full_name`. Release three, **contract**, removes `name` once nothing uses it. The table starts with only the old column `name` and three rows, and each release below moves it one compatible step toward having only `full_name`, never passing through a schema that some running code cannot use.

## Release one: expand

The first release only adds. A new nullable column is the safest change there is, from the previous lesson: it takes the lock for a moment, rewrites nothing, and old code does not know it exists.

```console runnable
$ CPORT=6399 python3 xc.py expand
release 1, expand: add the new column, nullable, alongside the old:
  alter table users add column full_name text
  old code still works, select name: ok (3 rows)
  new column present and empty: (1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL)
additive and safe; old code ignores full_name, which is null for now
```

After `add column full_name text`, the old code's `select name` still returns all three rows, because `name` is untouched. The new column is present and `NULL` for every existing row, which is fine, because nothing reads it yet. This release can be deployed and left to sit; it is compatible with the code that is already running and with the code that comes next. Nothing about the application has changed, and nothing is at risk. Expand is always the easy release.

## Release two, step one: dual-write

Now the two columns have to be kept in agreement, so that from this point on every new or updated row has `full_name` set alongside `name`. In a real deployment the application code writes both columns; here a trigger stands in for that, deterministically, so the lesson can show it:

```console runnable
$ CPORT=6399 python3 xc.py dualwrite
release 2, step one: keep full_name in step with name on every write:
  a trigger stands in for the application writing both columns
  insert a new row with only name set:
  (1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL), (4, 'Dennis', 'Dennis')
new rows now arrive with both columns; the old rows are still unfilled
```

With the trigger in place, inserting a row with only `name` set fills `full_name` automatically, so the new row `(4, 'Dennis', 'Dennis')` has both while the three original rows still have `full_name` as `NULL`. The point of dual-writing first, before touching the old data, is that it stops the problem from growing: once writes keep the columns in step, the only rows with a missing `full_name` are the ones that already existed, a fixed set, which the next step can fill at leisure without racing against new writes.

## Release two, step two: backfill

With new writes handled, the old rows can be filled in. This is a one-time copy from `name` into `full_name` for every row the dual-write did not catch:

```console runnable
$ CPORT=6399 python3 xc.py backfill
release 2, step two: backfill full_name for the rows that predate the dual-write:
  before: (1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL)
  update users set full_name = name where full_name is null
  rows backfilled: 3
  after:  (1, 'Ada', 'Ada'), (2, 'Linus', 'Linus'), (3, 'Grace', 'Grace')
the backfills lesson does this in batches; here it is one statement
```

The three original rows had `full_name` as `NULL`; `update users set full_name = name where full_name is null` fills them, `rows backfilled: 3`, and afterwards every row has both columns equal. On a large table this `UPDATE` is itself a change that must be done carefully, in batches, which is the whole of the next lesson; here it is a single statement. The `where full_name is null` matters: it touches only the rows that need it, so the backfill is safe to run more than once and does not fight the dual-write over rows that are already correct.

## Release two, step three: read the new column

Now both columns exist, agree on every row, and stay in step on every write. Only now is it safe to deploy the code that actually reads `full_name`:

```console runnable
$ CPORT=6399 python3 xc.py readnew
release 2, step three: every row now has both columns, equal:
  (1, 'Ada', 'Ada'), (2, 'Linus', 'Linus'), (3, 'Grace', 'Grace')
  rows where full_name differs from name: 0
now code can be deployed that reads full_name, while name is still there as a safety net
```

Every row has `name` and `full_name` equal, and `rows where full_name differs from name: 0` proves the two columns are fully in sync. The new code that reads `full_name` can be deployed, and `name` is still there as a safety net: if the new release has to be rolled back, the old code reading `name` still works, because `name` was never removed or allowed to drift. This is the heart of the method: the risky switch happens while a tested fallback is still in place.

## Release three: contract

Only when every deployed instance reads and writes `full_name`, and no code touches `name` any more, does the last release remove it:

```console runnable
$ CPORT=6399 python3 xc.py contract
release 3, contract: once no code reads or writes name, remove it:
  drop trigger, drop column name
  new code  select full_name: ok (3 rows)
  old code  select name:      42703 UndefinedColumn
the breaking change is complete; name is gone and nothing depended on it
```

The trigger and the old column go together: `drop trigger`, `drop function`, `drop column name`. Afterwards the new code's `select full_name` works and the old code's `select name` would fail with `42703`, but there is no old code left to run it, which is the precondition for this release. Dropping the column is the one irreversible step, and it comes last, alone, after everything that depended on the old column is gone, exactly the "defer the destructive step" discipline from the forward-only lesson, now spread across whole releases.

## The invariant: compatible at every step

Step back from the individual releases and the property that makes the whole thing work is one invariant: at no point does the running code meet a schema it cannot use. The releases overlap, so that any two adjacent code versions both work against the schema between them.

```console runnable
$ CPORT=6399 python3 xc.py compat
the invariant: at the overlap, both code versions work against one schema:
  after expand and migrate, before contract:
    old code  select name:      ok (3 rows)
    new code  select full_name: ok (3 rows)
each release overlaps the next, so a rolling deploy never meets a schema it cannot use
```

At the overlap, after expand and migrate but before contract, the old code's `select name` and the new code's `select full_name` both succeed against the same schema. That is what a rolling deploy needs, because during it both versions are live at once. The naive rename failed precisely because it had no such overlap: it jumped from a schema only the old code could use to one only the new code could use, with no compatible schema in between. Expand-and-contract is the technique of always keeping that in-between schema.

## The same dance for a type change

Renaming is the clearest case, but the pattern is general: any change that would break code in place becomes an expand, a migrate, and a contract. Widening a column's type is the next most common one, and it avoids the blocking rewrite the previous lesson showed:

```console runnable
$ CPORT=6399 python3 xc.py typecase
the same dance widens a column's type without a blocking rewrite:
  add a new column of the target type, backfill it, later swap and drop:
    order 1: amount 10  amount_big 10
    order 2: amount 20  amount_big 20
    order 3: amount 2147483647  amount_big 2147483647
  contract renames amount_big to amount after dropping the old int column
a type change in place rewrites under a heavy lock; this spreads the work out
```

Instead of `alter column amount type bigint`, which rewrites the whole table under `AccessExclusiveLock`, you add `amount_big bigint`, backfill it, and later, in the contract release, drop `amount` and rename `amount_big` to `amount`. Here the backfill has copied every value, including `2147483647`, the largest a 32-bit `int` holds, into the wider column. The work is the same amount of writing, but it is spread out and done online, under light locks, instead of in one statement that holds the table shut. The shape, expand then migrate then contract, is identical to the rename.

## The rule

The whole lesson is one idea: a breaking change is not a change, it is a sequence of compatible changes.

```console runnable
$ CPORT=6399 python3 xc.py rule
a breaking change becomes a sequence of compatible changes:
  expand adds, migrate fills and switches, contract removes
  never change in place what deployed code depends on
  the contract step waits until nothing uses the old column
the end state, only the new column, reached with no incompatible moment:
  (1, 'Ada'), (2, 'Linus'), (3, 'Grace')
```

Expand adds the new thing; migrate fills it and moves the code onto it; contract removes the old thing once nothing uses it. The rule that falls out is to never change in place what deployed code depends on, and to let the contract step wait until the old column is truly unused, however many releases that takes. The end state is the clean schema you wanted, with only the new column, reached without a single moment where some running instance of the application was looking at a schema it could not use. The next lesson, on backfills, is the migrate step's hardest part done properly: filling a large column without blocking the writes going on around it.

```quiz
id: q-xc-why-rename-breaks
question: "Renaming a column with `ALTER TABLE ... RENAME` is instant and barely locks anything. Why is it still unsafe on a live system?"
options:
  - text: "During a rolling deploy old and new code run at once against one schema; the rename leaves one half querying a column that no longer exists, failing with `42703`."
    correct: true
    explain: "The danger is the gap between schema and code, not the lock. A rename has no schema that both code versions can use, so one half breaks during the deploy."
  - text: "Renaming a column rewrites the whole table under `AccessExclusiveLock`."
    why: "A rename is a catalogue change that rewrites nothing. The problem is code compatibility during the deploy, not a rewrite."
  - text: "The new name might collide with a reserved word and fail to parse."
    why: "Reserved-word collisions are a separate, avoidable issue. The real danger is that old code still references the old name during the deploy."
  - text: "Renames cannot be wrapped in a transaction, so they cannot be rolled back."
    why: "A rename runs in a transaction fine. The issue is the rolling-deploy window where both code versions are live."
```

```quiz
id: q-xc-three-releases
question: "What is the defining property of the expand-migrate-contract sequence?"
options:
  - text: "Every intermediate schema works with both the code before it and the code after it, so a rolling deploy never meets a schema it cannot use."
    correct: true
    explain: "The sequence is built so adjacent code versions overlap on a compatible schema. That overlap is what the naive rename lacked."
  - text: "Each release is faster than the single change it replaces."
    why: "It is more total work spread over three releases, not faster. The point is compatibility at every step, not speed."
  - text: "It makes the change reversible by keeping a down migration for each release."
    why: "Expand-and-contract is about forward compatibility across a deploy, not about down migrations. The contract step is deliberately irreversible."
  - text: "It runs all three releases inside one transaction for atomicity."
    why: "The releases are deployed separately, over time, precisely so code can catch up between them. One transaction would defeat the purpose."
```

```quiz
id: q-xc-expand
question: "Why is the expand release, adding the new nullable column, always the safe one?"
options:
  - text: "A new nullable column takes the lock for a moment, rewrites nothing, and old code does not know it exists, so it is compatible with the running code and the next release."
    correct: true
    explain: "Adding a nullable column is the safest change there is, and old code ignores it. Expand can be deployed and left to sit with no risk."
  - text: "Because the new column is populated immediately, so there is nothing left to do."
    why: "The new column starts `NULL` for existing rows; populating it is the later migrate step. Expand is safe because it only adds, not because it fills."
  - text: "Because adding a column automatically copies the old column's values into it."
    why: "No such copy happens; the new column is `NULL` until backfilled. Expand is safe because it is purely additive."
  - text: "Because it drops the old column at the same time, in one atomic step."
    why: "Expand drops nothing; the old column stays through the whole sequence until contract. That overlap is what keeps code compatible."
```

```quiz
id: q-xc-dualwrite-first
question: "In the migrate release, why set up dual-writing before backfilling the old rows?"
options:
  - text: "Once writes keep both columns in step, the rows missing `full_name` are a fixed set of pre-existing rows, so the backfill can fill them without racing new writes."
    correct: true
    explain: "Dual-write stops the gap from growing; then the backfill has a bounded, unchanging set of rows to fix. Backfilling first would leave new rows unfilled."
  - text: "Because backfilling cannot run while the new column is nullable."
    why: "Backfilling a nullable column is fine. The ordering is about bounding the set of rows to fix, not about nullability."
  - text: "Because the trigger deletes rows that have no `full_name`, so it must run first."
    why: "The dual-write trigger fills `full_name`, it does not delete anything. It runs first to stop new rows from arriving unfilled."
  - text: "Because dual-writing backfills all existing rows as a side effect."
    why: "Dual-writing only affects rows written after it is in place; existing rows still need the explicit backfill. That is why both steps exist."
```

```quiz
id: q-xc-backfill-where-null
question: "The backfill runs `update users set full_name = name where full_name is null`. Why the `where full_name is null`?"
options:
  - text: "It touches only the rows that still need filling, so the backfill is safe to re-run and does not overwrite rows the dual-write already set correctly."
    correct: true
    explain: "Scoping to the null rows makes the backfill idempotent and avoids fighting the dual-write over rows that are already correct."
  - text: "Without it the `UPDATE` would fail, because `full_name` is `NOT NULL`."
    why: "`full_name` is nullable at this stage. The clause is about which rows to touch, not about avoiding a constraint error."
  - text: "It forces the update to run in a single transaction."
    why: "The clause filters rows; it has nothing to do with transaction boundaries. Its purpose is to touch only the rows that need it."
  - text: "It makes the backfill run faster by using the primary key index."
    why: "`full_name is null` is not a primary-key lookup. The clause is about correctness and idempotence, limiting the update to rows that need it."
```

```quiz
id: q-xc-read-switch
question: "Why is `name` kept in the table even after the code has switched to reading `full_name`?"
options:
  - text: "It is a safety net: if the new release must be rolled back, the old code reading `name` still works, because `name` was never removed or allowed to drift."
    correct: true
    explain: "The risky read-switch happens while a tested fallback is still in place. Keeping `name` means a rollback is safe until contract removes it."
  - text: "Because `full_name` is only a view over `name` and cannot exist without it."
    why: "`full_name` is a real, independent column holding its own copy of the data. `name` is kept as a rollback safety net, not as a backing store."
  - text: "Because dropping a column is impossible once a trigger references it."
    why: "The trigger can be dropped first, as the contract step does. `name` is kept deliberately for rollback safety, not because it cannot be dropped."
  - text: "Because the primary key depends on `name`."
    why: "The primary key is `id`, not `name`. `name` stays only as a fallback while the new read path is being proven."
```

```quiz
id: q-xc-contract-last
question: "The contract release drops `name`. What must be true before it is deployed?"
options:
  - text: "Every deployed instance reads and writes `full_name` and nothing touches `name`, so removing it, the one irreversible step, breaks no running code."
    correct: true
    explain: "Contract is the destructive step and comes last, only once the old column is truly unused. That precondition is what makes the drop safe."
  - text: "The backfill must not have run yet, so no data is lost."
    why: "The backfill must have run, so `full_name` holds all the data before `name` is dropped. The precondition is that no code uses `name`, not that the backfill is pending."
  - text: "A down migration for the contract must be written and tested first."
    why: "The contract is deliberately irreversible; dropping a column has no honest down. Its safety comes from nothing depending on the column, not from a down."
  - text: "The new column must still be `NULL` for old rows."
    why: "The opposite: `full_name` must be fully populated before `name` is dropped, or data is lost. Old rows are filled by the backfill first."
```

```quiz
id: q-xc-type-change
question: "How does expand-and-contract widen a column's type, say `int` to `bigint`, without the blocking rewrite?"
options:
  - text: "Add a new `bigint` column, backfill it online under light locks, then in contract drop the old column and rename the new one into its place."
    correct: true
    explain: "The same expand-migrate-contract shape spreads the writing out online, instead of `ALTER COLUMN TYPE` rewriting the whole table under `AccessExclusiveLock`."
  - text: "Run `ALTER COLUMN TYPE bigint`, which PostgreSQL optimises to a metadata-only change for integer widening."
    why: "`int` to `bigint` is a real rewrite under `AccessExclusiveLock`; it is not metadata-only. Expand-and-contract avoids that by using a new column."
  - text: "Change the type inside a transaction so the rewrite does not take a lock."
    why: "A transaction does not remove the lock or the rewrite. The point of the new-column approach is to avoid the in-place rewrite entirely."
  - text: "Cast the column on every read instead of changing its stored type."
    why: "Casting on read does not change the stored type and adds cost to every query. Expand-and-contract actually migrates to a wider column."
```

```quiz
id: q-xc-rule
question: "What is the one-sentence rule of this lesson?"
options:
  - text: "A breaking change is not a change but a sequence of compatible changes: expand adds, migrate fills and switches, contract removes once nothing uses the old thing."
    correct: true
    explain: "Never change in place what deployed code depends on; stage it so every step has a schema both code versions can use, with the removal last."
  - text: "Always wrap schema changes and code changes in the same deploy so they are atomic."
    why: "Coupling them is exactly what causes the incompatible window. The rule is to decouple them into compatible releases."
  - text: "Make every migration reversible with a down so any release can be rolled back."
    why: "This lesson is about forward compatibility across a rolling deploy, not down migrations; the contract step is intentionally irreversible."
  - text: "Prefer in-place changes and schedule them during a maintenance window."
    why: "Expand-and-contract exists so you do not need a maintenance window; it keeps the system available by never passing through an incompatible schema."
```

Some changes break deployed code the moment they commit, and renaming a column is the clearest one: `alter table users rename column name to full_name` runs instantly and locks almost nothing, but during a rolling deploy the old code and the new code run at once against one database, and a rename satisfies only one of them. The old code's `select name` fails with `42703`, an `UndefinedColumn` error, while the new code's `select full_name` works, and there is no instant at which both are satisfied. The danger is not in the database and not in the lock; it is in the gap between the schema and the code. The fix is to stop treating a breaking change as one change.

Expand-and-contract deploys a breaking change as three releases, each leaving a schema that works with both the code before it and the code after it. Expand adds the new column, nullable, alongside the old: additive, safe, and invisible to old code. Migrate keeps the two columns in step on every write, dual-writing with the application code, then backfills the old rows with `update users set full_name = name where full_name is null`, and only then deploys the code that reads `full_name`, while `name` stays as a rollback safety net. Contract removes `name` last, once no deployed instance reads or writes it, because dropping the column is the one irreversible step and it comes alone, after everything that depended on the old column is gone. The invariant that makes it work is that at no point does the running code meet a schema it cannot use, and the overlap in the middle is where a rolling deploy lives.

The pattern is general: any change that would break code in place becomes an expand, a migrate, and a contract. Widening a column's type is the next most common case, and it also dodges the blocking rewrite: instead of `alter column amount type bigint`, which rewrites the whole table under `AccessExclusiveLock`, you add a new `bigint` column, backfill it online under light locks, and later drop the old column and rename the new one into its place. The work is the same amount of writing spread out and done online instead of in one statement that holds the table shut. The rule is to never change in place what deployed code depends on, and to let the contract step wait until the old column is truly unused, however many releases that takes. The end state is the clean schema you wanted, reached without a single moment where some running instance was looking at a schema it could not use.

## Practical tasks

```task
id: xc-t1
title: "The rename that breaks, and the three releases"
folder: /home/learner/lab/xc-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/xc-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6400
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/xc-t1'
  fsync = off
  cluster_name = 'xcl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/xc.py $W/xc.py
  echo "setup done"
goal: |
  A cluster is running on port 6400 logging every statement, and `xc.py` is already written and reads the port from `CPORT`. It keeps a `users` table whose column `name` the application reads, resetting it each run. Show why renaming a column breaks a live system, and the first two steps of deploying the change safely.
  why.txt: the rename done in place, instant in SQL but breaking the old code's `select name` with `42703` while the new code reads `full_name`.
  plan.txt: the breaking change laid out as three releases, expand then migrate then contract, with the table starting at just the old column.
  expand.txt: release one, add `full_name` nullable alongside `name`, so old code still works and the new column is empty.
  dualwrite.txt: release two step one, a trigger standing in for the application writing both columns, so a new row arrives with both set.
hints:
  - 'Set CPORT to 6400 so xc.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are why for why.txt, plan for plan.txt, expand for expand.txt, dualwrite for dualwrite.txt.'
  - 'A rename satisfies only one code version; during a rolling deploy both run at once against one schema.'
  - 'Expand only adds a nullable column, which is the safest change and invisible to old code.'
  - 'Dual-writing first bounds the rows that still need filling to the ones that already existed.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/xc-t1
  W=/home/learner/lab/xc-t1
  export CPORT=6400
  echo "=== renaming a column in place breaks deployed code" > $W/why.txt
  python3 xc.py why >> $W/why.txt
  echo "=== a breaking change as three compatible releases" > $W/plan.txt
  python3 xc.py plan >> $W/plan.txt
  echo "=== release one, expand: add the new column nullable" > $W/expand.txt
  python3 xc.py expand >> $W/expand.txt
  echo "=== release two, step one: dual-write both columns" > $W/dualwrite.txt
  python3 xc.py dualwrite >> $W/dualwrite.txt
  cd $W
  for F in why.txt plan.txt expand.txt dualwrite.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' why.txt plan.txt expand.txt dualwrite.txt
  ls -1 why.txt plan.txt expand.txt dualwrite.txt
checks:
  - name: "renaming a column in place breaks deployed code"
    run: cd /home/learner/lab/xc-t1 && test -s why.txt && cat why.txt
    expect: |
      === renaming a column in place breaks deployed code
      renaming a column in place is atomic in SQL but breaks deployed code:
        alter table users rename column name to full_name
        old code  select name:      42703 UndefinedColumn
        new code  select full_name: ok (3 rows)
      during a rolling deploy both versions run at once; the rename can please only one
  - name: "a breaking change as three compatible releases"
    run: cd /home/learner/lab/xc-t1 && test -s plan.txt && cat plan.txt
    expect: |
      === a breaking change as three compatible releases
      so a breaking change is deployed as three releases, compatible at every step:
        release 1  expand:   add full_name; old code still reads name
        release 2  migrate:  dual-write and backfill; code moves to full_name
        release 3  contract: drop name; only full_name remains
      the table starts with just the old column name:
        (1, 'Ada'), (2, 'Linus'), (3, 'Grace')
  - name: "release one, expand: add the new column nullable"
    run: cd /home/learner/lab/xc-t1 && test -s expand.txt && cat expand.txt
    expect: |
      === release one, expand: add the new column nullable
      release 1, expand: add the new column, nullable, alongside the old:
        alter table users add column full_name text
        old code still works, select name: ok (3 rows)
        new column present and empty: (1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL)
      additive and safe; old code ignores full_name, which is null for now
  - name: "release two, step one: dual-write both columns"
    run: cd /home/learner/lab/xc-t1 && test -s dualwrite.txt && cat dualwrite.txt
    expect: |
      === release two, step one: dual-write both columns
      release 2, step one: keep full_name in step with name on every write:
        a trigger stands in for the application writing both columns
        insert a new row with only name set:
        (1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL), (4, 'Dennis', 'Dennis')
      new rows now arrive with both columns; the old rows are still unfilled
```

```task
id: xc-t2
title: "Migrate: backfill, read, and the overlap"
folder: /home/learner/lab/xc-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/xc-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6401
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/xc-t2'
  fsync = off
  cluster_name = 'xcl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/xc.py $W/xc.py
  echo "setup done"
goal: |
  A cluster is running on port 6401 logging every statement, and `xc.py` reads the port from `CPORT`. Finish the migrate release and remove the old column, keeping the system usable at every step.
  backfill.txt: release two step two, the one-time copy that fills `full_name` for the rows that predate the dual-write, scoped to the null rows.
  readnew.txt: release two step three, every row now holding both columns equal, so code can safely be deployed that reads `full_name` while `name` stays as a safety net.
  compat.txt: the invariant, both code versions working against one schema at the overlap, which is what a rolling deploy needs.
  contract.txt: release three, dropping the trigger and the old column once nothing uses `name`, the one irreversible step done last.
hints:
  - 'Set CPORT to 6401 so xc.py reaches this task cluster.'
  - 'The subcommands are backfill for backfill.txt, readnew for readnew.txt, compat for compat.txt, contract for contract.txt.'
  - 'The backfill''s `where full_name is null` touches only the rows that need it, so it is safe to re-run.'
  - 'The read switch is safe because `name` is still there to roll back to, unremoved and not allowed to drift.'
  - 'Contract removes `name` last, only once every instance reads and writes `full_name`.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/xc-t2
  W=/home/learner/lab/xc-t2
  export CPORT=6401
  echo "=== release two, step two: backfill the old rows" > $W/backfill.txt
  python3 xc.py backfill >> $W/backfill.txt
  echo "=== release two, step three: read the new column" > $W/readnew.txt
  python3 xc.py readnew >> $W/readnew.txt
  echo "=== the invariant: compatible at every step" > $W/compat.txt
  python3 xc.py compat >> $W/compat.txt
  echo "=== release three, contract: drop the old column" > $W/contract.txt
  python3 xc.py contract >> $W/contract.txt
  cd $W
  for F in backfill.txt readnew.txt compat.txt contract.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' backfill.txt readnew.txt compat.txt contract.txt
  ls -1 backfill.txt readnew.txt compat.txt contract.txt
checks:
  - name: "release two, step two: backfill the old rows"
    run: cd /home/learner/lab/xc-t2 && test -s backfill.txt && cat backfill.txt
    expect: |
      === release two, step two: backfill the old rows
      release 2, step two: backfill full_name for the rows that predate the dual-write:
        before: (1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL)
        update users set full_name = name where full_name is null
        rows backfilled: 3
        after:  (1, 'Ada', 'Ada'), (2, 'Linus', 'Linus'), (3, 'Grace', 'Grace')
      the backfills lesson does this in batches; here it is one statement
  - name: "release two, step three: read the new column"
    run: cd /home/learner/lab/xc-t2 && test -s readnew.txt && cat readnew.txt
    expect: |
      === release two, step three: read the new column
      release 2, step three: every row now has both columns, equal:
        (1, 'Ada', 'Ada'), (2, 'Linus', 'Linus'), (3, 'Grace', 'Grace')
        rows where full_name differs from name: 0
      now code can be deployed that reads full_name, while name is still there as a safety net
  - name: "the invariant: compatible at every step"
    run: cd /home/learner/lab/xc-t2 && test -s compat.txt && cat compat.txt
    expect: |
      === the invariant: compatible at every step
      the invariant: at the overlap, both code versions work against one schema:
        after expand and migrate, before contract:
          old code  select name:      ok (3 rows)
          new code  select full_name: ok (3 rows)
      each release overlaps the next, so a rolling deploy never meets a schema it cannot use
  - name: "release three, contract: drop the old column"
    run: cd /home/learner/lab/xc-t2 && test -s contract.txt && cat contract.txt
    expect: |
      === release three, contract: drop the old column
      release 3, contract: once no code reads or writes name, remove it:
        drop trigger, drop column name
        new code  select full_name: ok (3 rows)
        old code  select name:      42703 UndefinedColumn
      the breaking change is complete; name is gone and nothing depended on it
```

```task
id: xc-t3
title: "The whole cycle, and a type change"
folder: /home/learner/lab/xc-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/xc-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6402
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/xc-t3'
  fsync = off
  cluster_name = 'xcl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/xc.py $W/xc.py
  echo "setup done"
goal: |
  A cluster is running on port 6402 logging every statement, and `xc.py` reads the port from `CPORT`. Show the whole cycle end to end, the overlap in the middle, the same pattern for a type change, and the rule it all reduces to.
  fullcycle.txt: the whole cycle one phase at a time, start then expand then dualwrite then backfill then contract, each leaving a usable schema.
  oldandnew.txt: at the overlap, old code inserting by `name` and new code reading the `full_name` the trigger filled, each able to use the row the other wrote.
  typecase.txt: the same dance widening a column's type, a new `bigint` column backfilled including `2147483647`, dropping the blocking rewrite.
  rule.txt: the rule, a breaking change as a sequence of compatible changes, reaching the clean end state with no incompatible moment.
hints:
  - 'Set CPORT to 6402 so xc.py reaches this task cluster.'
  - 'The subcommands are fullcycle for fullcycle.txt, oldandnew for oldandnew.txt, typecase for typecase.txt, rule for rule.txt.'
  - 'The full cycle never passes through a schema some running code cannot use.'
  - 'A type change in place rewrites the whole table under AccessExclusiveLock; the new-column form spreads the work out online.'
  - 'The rule is to never change in place what deployed code depends on, with the removal last and alone.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/xc-t3
  W=/home/learner/lab/xc-t3
  export CPORT=6402
  echo "=== the whole cycle, one phase at a time" > $W/fullcycle.txt
  python3 xc.py fullcycle >> $W/fullcycle.txt
  echo "=== old and new code share the row at the overlap" > $W/oldandnew.txt
  python3 xc.py oldandnew >> $W/oldandnew.txt
  echo "=== the same dance widens a column's type" > $W/typecase.txt
  python3 xc.py typecase >> $W/typecase.txt
  echo "=== the rule: a sequence of compatible changes" > $W/rule.txt
  python3 xc.py rule >> $W/rule.txt
  cd $W
  for F in fullcycle.txt oldandnew.txt typecase.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' fullcycle.txt oldandnew.txt typecase.txt rule.txt
  ls -1 fullcycle.txt oldandnew.txt typecase.txt rule.txt
checks:
  - name: "the whole cycle, one phase at a time"
    run: cd /home/learner/lab/xc-t3 && test -s fullcycle.txt && cat fullcycle.txt
    expect: |
      === the whole cycle, one phase at a time
      the whole cycle, one phase at a time, each leaving a usable schema:
        start:    (1, 'Ada'), (2, 'Linus'), (3, 'Grace')
        expand:   (1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL)
        dualwrite:(1, 'Ada', NULL), (2, 'Linus', NULL), (3, 'Grace', NULL), (4, 'Dennis', 'Dennis')
        backfill: (1, 'Ada', 'Ada'), (2, 'Linus', 'Linus'), (3, 'Grace', 'Grace'), (4, 'Dennis', 'Dennis')
        contract: (1, 'Ada'), (2, 'Linus'), (3, 'Grace'), (4, 'Dennis')
  - name: "old and new code share the row at the overlap"
    run: cd /home/learner/lab/xc-t3 && test -s oldandnew.txt && cat oldandnew.txt
    expect: |
      === old and new code share the row at the overlap
      at the overlap, old and new code share the row they each wrote and read:
        old code inserts by name; the trigger fills full_name:
          new code reads full_name: 'Dennis'
        both columns present, 4 rows, each row readable by either version
  - name: "the same dance widens a column's type"
    run: cd /home/learner/lab/xc-t3 && test -s typecase.txt && cat typecase.txt
    expect: |
      === the same dance widens a column's type
      the same dance widens a column's type without a blocking rewrite:
        add a new column of the target type, backfill it, later swap and drop:
          order 1: amount 10  amount_big 10
          order 2: amount 20  amount_big 20
          order 3: amount 2147483647  amount_big 2147483647
        contract renames amount_big to amount after dropping the old int column
      a type change in place rewrites under a heavy lock; this spreads the work out
  - name: "the rule: a sequence of compatible changes"
    run: cd /home/learner/lab/xc-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule: a sequence of compatible changes
      a breaking change becomes a sequence of compatible changes:
        expand adds, migrate fills and switches, contract removes
        never change in place what deployed code depends on
        the contract step waits until nothing uses the old column
      the end state, only the new column, reached with no incompatible moment:
        (1, 'Ada'), (2, 'Linus'), (3, 'Grace')
```
