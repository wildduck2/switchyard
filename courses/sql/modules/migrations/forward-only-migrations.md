---
id: forward-only-migrations
title: "Forward-only migrations"
objective: "Argue for and against down migrations, and write the forward fix for a change you cannot undo."
objectives:
  - "Write a down migration as the hand-written inverse of its up, and name the two ways a down fails: it restores shape but not data, or it cannot be written at all."
  - "Correct a bad migration in production by rolling forward with a new migration, and keep the `schema_migrations` ledger append-only."
  - "Reserve down migrations for development, and shape every change so its reversible part and its irreversible part are separate, with the destructive step last."
---

## The lab, and a down migration

The previous lesson applied migrations forward: each file ran once, and the ledger grew. This lesson asks the other question, the one every migration tool has an opinion on: can you go back? A tool that supports going back wants each migration to ship as a pair, an **up** that makes the change and a **down** that undoes it. The up is the migration proper; the down is a second SQL file you write by hand to reverse it. The lab is one cluster called `fm` on port 6391 logging every statement, with a `widgets` table for the migrations to change and a `schema_migrations` ledger like the one from the last lesson. Here is migration `001` as a pair:

```console runnable
$ CPORT=6391 python3 fm.py pair
a migration that can be reversed ships as a pair, an up and a down:
  001_up.sql:
    create table widgets (
        id   bigint generated always as identity primary key,
        name text not null
    );
  001_down.sql:
    drop table widgets;
the down is hand-written to undo exactly what the up did
```

Two files for one migration. `001_up.sql` creates `widgets`; `001_down.sql` drops it. The down is not generated for you and it is not inferred from the up: you write it, and you write it to undo exactly what the up did, no more and no less. For this migration that is easy, because creating a table has an obvious inverse. The rest of the lesson is about the migrations where it is not easy, and what to do instead.

## Up, then down: the mirror

A down migration, when it is honest, is the mirror image of its up, applied the same way: in one transaction, so the schema change and the ledger row move together. The up runs the change and inserts the version; the down reverses the change and deletes the version, so that afterwards the ledger says the migration is not applied, which is true again.

```console runnable
$ CPORT=6391 python3 fm.py updown
apply 001 up: the change and its ledger row, one transaction
  widgets exists: t
  ledger: 001
apply 001 down: reverse the change and remove the row, one transaction
  widgets exists: f
  ledger: (empty)
a down is the mirror of its up: it undoes the DDL and deletes the row
```

The up created `widgets` and recorded `001`; `widgets exists: t` and the ledger holds `001`. The down dropped `widgets` and removed the row; `widgets exists: f` and the ledger is empty. The database is back exactly where it started, and the ledger agrees. This is the picture the word "reversible" paints, and for a migration that only adds structure it is the whole truth. Hold on to it, because the next three sections take it apart.

## The down that loses the data

The trouble starts the moment a migration touches rows and not only structure. A down can restore the shape of the schema, because the shape is in the migration's own SQL. It cannot restore the data that was in that shape, because the data was never in the migration. Watch a column that carried values get dropped and re-added:

```console runnable
$ CPORT=6391 python3 fm.py dataloss
002 up adds a column and backfills it from the rows that are there:
  widgets: (1, 'bolt', 10), (2, 'nut', 5)
002 down drops the column:
  price column present: f
re-apply 002 up: the column is back, the values are not:
  widgets: (1, 'bolt', NULL), (2, 'nut', NULL)
a down restores the shape, never the data that was in it
```

`002` added a `price` column and backfilled it, so the rows read `(1, 'bolt', 10)` and `(2, 'nut', 5)`. The down dropped the column, which took its values with it. Re-applying the up brought the column back, but the rows now read `(1, 'bolt', NULL)` and `(2, 'nut', NULL)`: the structure returned, the numbers did not. A down migration restores the shape, never the data that was in it. If `price` had been computed from something expensive, the "reversal" just threw that work away, and the word reversible has quietly started to lie.

## The down that cannot be written

Dropping a column at least leaves you a down you can write, even if it restores an empty column. Some migrations leave you no down at all, because the change destroys the information the inverse would need. A migration that transforms a value in place is the clearest case:

```console runnable
$ CPORT=6391 python3 fm.py noinverse
003 up collapses a code in place, keeping only the prefix:
  before: A-100, B-200
  after:  A, B
the down would need to restore '-100' and '-200', which are gone
no expression inverts this update: 003 cannot have a down
```

`003` collapsed each `sku` to the part before the dash, turning `A-100` into `A` and `B-200` into `B`. To write the down you would have to turn `A` back into `A-100` and `B` into `B-200`, and there is no expression that does it, because `-100` and `-200` are gone from the database entirely. The down for `003` is not hard to write, it is impossible to write: the migration is not reversible in principle, not just in practice. A tool that promises every migration has a down cannot keep that promise here, and pretending otherwise is how you lose data during a "rollback."

## A bad migration in production rolls forward

So suppose a migration reaches production and it is wrong. The instinct from local development is to run its down and undo it. In production that instinct is a trap: the down was written at the same time as the broken up, by the same person who got the up wrong, and it has almost certainly never run against real data. Reaching for it in an incident is reaching for untested code at the worst possible moment. The practice that holds up is to leave the bad migration in place and write a new one that corrects it, forward:

```console runnable
$ CPORT=6391 python3 fm.py forwardfix
005 up adds a CHECK the existing rows pass but a valid insert fails:
  insert rejected: 23514 CheckViolation
in production you do not run 005 down; you roll forward with 006:
  006 up drops the bad check, insert accepted now
  ledger: 001, 004, 005, 006
the fix for a bad migration in production is another migration, forward
```

`005` added a `CHECK` constraint that the existing rows happened to pass, so it deployed cleanly, but it rejects a legitimate new insert with `23514`, a `CheckViolation`. The fix is not `005`'s down. It is `006`, a new migration that drops the bad constraint, after which the insert is accepted. The ledger reads `001, 004, 005, 006`: it moved forward through the mistake, not backward over it. The fix for a bad migration in production is another migration.

## The ledger only grows

Rolling forward has a consequence for the ledger that is worth saying on its own, because it is the operational difference between the two philosophies. In a forward-only workflow the `schema_migrations` table is append-only: a row goes in when a migration runs and is never taken out. You do not delete `005` to pretend it never happened; it did happen, and the history records it, with `006` recording the correction.

```console runnable
$ CPORT=6391 python3 fm.py ledgergrows
the production ledger is append-only; it only ever grows:
  after the bad 005 and its forward fix 006: 001, 004, 005, 006
005 is still recorded, though 006 undid its effect
you never delete a row to go back: the history stays complete
```

After the bad `005` and its fix `006`, the ledger is `001, 004, 005, 006`, monotonic and complete. `005` is still there, though `006` undid its effect, because the ledger is a log of what ran, not a description of the current schema. A down migration, by deleting its row, erases that history; forward-only keeps it. When you are staring at a production database at two in the morning, a ledger that only ever grew is one you can trust to tell you what actually happened.

## Down belongs to development

None of this means down migrations are useless. It means they belong where the database is disposable, which is your laptop. While you are still writing a migration, a down is exactly the tool you want: apply it, look at the result, decide the design is wrong, undo it, edit the file, apply it again, all in seconds and all against data you do not care about.

```console runnable
$ CPORT=6391 python3 fm.py devloop
in development, down lets you iterate before a migration ships:
  apply 007 up (color text not null default 'red'): ledger 001, 007
  wrong design, 007 down: ledger 001
  edit 007 to (color text), re-apply: ledger 001, 007
down is a development convenience, run on a database you can throw away
```

The loop is `007` up, then `007` down when the `not null default 'red'` turns out wrong, then `007` up again after editing it to a plain nullable `color`. The ledger follows along, `001, 007` then `001` then `001, 007`, because here deleting a ledger row is fine: there is no history worth keeping for a migration that has not shipped. A down is a development convenience, run on a database you can throw away. The error is carrying that convenience into production, where the database is the one thing you cannot throw away.

## Reversible by design

If down is good in development and forward-only is right in production, the way to get the best of both is to write migrations that are cheap to reverse, so the development loop stays fast and the production risk stays low. The rule of thumb is simple: additive changes are reversible and honest, because nothing is dropped and the down only removes what the up added.

```console runnable
$ CPORT=6391 python3 fm.py reversible
an additive change has an honest down: nothing is dropped
  seed: (1, 'bolt'), (2, 'nut')
  008 up adds a nullable column: (1, 'bolt', NULL), (2, 'nut', NULL)
  008 down removes only what 008 added: (1, 'bolt'), (2, 'nut')
additive up, exact-inverse down, the rows untouched: reversible by design
```

`008` added a nullable `note` column to a seeded table; its down dropped the column. The seed rows `(1, 'bolt')` and `(2, 'nut')` are identical before the up and after the down, because an additive change never touched them. An additive up with an exact-inverse down leaves the data untouched: this is the one kind of migration whose "reversible" is not a lie. The more of your changes you can shape this way, the less the awkward cases in the earlier sections ever come up.

## Defer the destructive step

Real changes are not all additive, though; sometimes a column really does have to go. The discipline is to separate the destructive step from everything else and run it last, in its own migration, so that up to that point everything is reversible and only the final step is not:

```console runnable
$ CPORT=6391 python3 fm.py deferdrop
keep the destructive step in its own migration, and last:
  009 adds and fills the new column (reversible): (1, 'A'), (2, 'B')
  010 drops the old column (not reversible): old_code present f
reversing up to 009 is safe; only 010 is lossy
so 010 ships after 009 is proven, never in the same step
```

`009` added `new_code` and filled it from `old_code`, an additive step you can reverse. `010` dropped `old_code`, the lossy step that you cannot. Keeping them in separate migrations means you can reverse all the way back to `009` safely, and only `010` carries the risk. So `010` ships on its own, after `009` has been in production long enough to prove the new column is right, never bundled with it. This is the shape the next two lessons build on, where the destructive step is deferred not by minutes but by a whole release.

## The rule

The whole lesson reduces to one sentence with two halves. Forward-only in production: a bad migration is corrected by a new migration, and the ledger only grows. Down in development: iterate freely against a database you can lose. And connecting them, design every change so its reversible part and its irreversible part are separate, with the irreversible part last and alone.

```console runnable
$ CPORT=6391 python3 fm.py rule
forward-only in production, down in development:
  production ledger, monotonic, never a delete: 001, 004, 005, 006
  the only down that ran was in dev, on a throwaway database
design every change so the irreversible half is last and alone
```

The production ledger is `001, 004, 005, 006`, monotonic, with no row ever deleted; the only down that ran did so in development, on a throwaway database. That is the practice the rest of this module assumes: you do not reverse production by replaying a down, you roll it forward, and you arrange your migrations so that rolling forward is always possible and almost always cheap.

```quiz
id: q-fm-what-is-down
question: "In a tool that supports reversible migrations, where does a migration's down come from?"
options:
  - text: "You write it by hand, as a second SQL file that undoes exactly what the up did; it is not generated or inferred from the up."
    correct: true
    explain: "The down is hand-authored. The tool runs it, but it is your job to make it the correct inverse of the up."
  - text: "The database generates it automatically by recording the inverse of every statement the up ran."
    why: "PostgreSQL keeps no such inverse log for DDL. The down is a file you write, not something the engine derives."
  - text: "It is the up file run in reverse line order."
    why: "Running an up's lines backwards is not an inverse; dropping a table you never created, for instance, is not the reverse of creating one. The down is written deliberately."
  - text: "There is no separate down; the tool reverses a migration by deleting its ledger row."
    why: "Deleting the ledger row records that the migration is undone, but something still has to reverse the schema change, and that is the down SQL."
```

```quiz
id: q-fm-shape-not-data
question: "A migration added a `price` column and backfilled it. Its down drops the column; later the up runs again. What is in `price`?"
options:
  - text: "Nothing: the column is back but every value is `NULL`, because dropping the column destroyed the data and the migration's SQL never held it."
    correct: true
    explain: "A down restores the shape of the schema, which is in the migration's SQL, but not the data, which was never there to restore."
  - text: "The original backfilled values, because PostgreSQL retains dropped column data until the next `VACUUM FULL`."
    why: "Dropped-column data is not recoverable through DDL. Re-adding the column gives you a new, empty column."
  - text: "An error, because a column cannot be re-added once it has been dropped."
    why: "A dropped column can be re-added freely; the point is that it comes back empty, not that it cannot come back."
  - text: "The values, because the down's `DROP COLUMN` only hides the column rather than removing it."
    why: "`DROP COLUMN` removes the data. There is no hidden copy to reveal."
```

```quiz
id: q-fm-no-down
question: "A migration ran `update widgets set sku = split_part(sku, '-', 1)`, turning `A-100` into `A`. Why can it have no down?"
options:
  - text: "The suffix `-100` is gone from the database, and no expression can reconstruct it, so there is no SQL that inverts the change."
    correct: true
    explain: "The migration destroyed the information the inverse would need. Reversibility is impossible in principle here, not merely awkward."
  - text: "Because `update` statements can never be reversed, only `create` and `alter` can."
    why: "Many updates are reversible; this one is not because it discards information. The statement type is not the reason."
  - text: "Because the down would need a transaction, and data-changing statements cannot run in one."
    why: "`UPDATE` runs in a transaction fine. The obstacle is the lost data, not transactionality."
  - text: "It can have a down; you restore the values from the `applied_at` timestamp in `schema_migrations`."
    why: "The ledger records when a migration ran, not the rows it changed. It cannot restore the old `sku` values."
```

```quiz
id: q-fm-forward-fix
question: "A migration reached production and its new `CHECK` constraint is rejecting valid inserts. What is the right fix?"
options:
  - text: "Write a new migration that drops the bad constraint and deploy it forward; leave the broken migration recorded in the ledger."
    correct: true
    explain: "The fix for a bad migration in production is another migration. Rolling forward uses tested, deliberate SQL rather than a down written alongside the mistake."
  - text: "Run the broken migration's down to undo it, then re-deploy a corrected version under the same number."
    why: "The down was written with the broken up and has likely never run on real data; reaching for it mid-incident is reaching for untested code. Roll forward instead."
  - text: "Delete the migration's row from `schema_migrations` so the runner re-applies a fixed copy."
    why: "Editing an applied migration and deleting its row leaves other databases on the old version; the ledger stops meaning the same thing everywhere. Add a new migration."
  - text: "Disable constraint checking on the table until the next release."
    why: "Turning off checking hides the problem and risks bad data. A forward migration that drops the specific constraint is the correct, scoped fix."
```

```quiz
id: q-fm-append-only
question: "In a forward-only workflow, what is true of the `schema_migrations` ledger?"
options:
  - text: "It is append-only: a row goes in when a migration runs and is never deleted, so the history stays complete even for a migration a later one corrected."
    correct: true
    explain: "Forward-only never deletes a ledger row. The table is a log of what ran, not a description of the current schema."
  - text: "It holds exactly the migrations whose effects are present in the current schema, so a corrected migration's row is removed."
    why: "The ledger records what ran, not what is currently in effect. A migration corrected by a later one keeps its row."
  - text: "It is truncated and rebuilt on every deploy from the files on disk."
    why: "The ledger is durable state that distinguishes applied from pending migrations; rebuilding it from disk would lose that distinction."
  - text: "It stores only the single most recent migration, since earlier ones are implied."
    why: "Every applied version is recorded, because the runner needs the full set to know what is still pending."
```

```quiz
id: q-fm-down-in-dev
question: "Where is a down migration genuinely the right tool?"
options:
  - text: "In development, against a database you can throw away, while you are still iterating on a migration before it ships."
    correct: true
    explain: "Down is a development convenience: apply, inspect, undo, edit, re-apply, all against disposable data. The danger is only in carrying it into production."
  - text: "In production, as the first response to any migration that causes an incident."
    why: "In production the down is untested code written beside the mistake; the right response is a forward fix. Down belongs where the data is disposable."
  - text: "Nowhere; down migrations are always a mistake and should never be written."
    why: "Down is useful in development. The lesson restricts where it is safe, it does not forbid it outright."
  - text: "In a backup job, to roll the database back to a previous day."
    why: "Point-in-time restore is a backup concern, not what a migration's down is for. Down reverses one migration, in development."
```

```quiz
id: q-fm-additive-honest
question: "Why is an additive change, such as adding a nullable column, called reversible by design?"
options:
  - text: "Nothing is dropped, so the down removes only what the up added and the existing rows are untouched; the down is an exact, honest inverse."
    correct: true
    explain: "Additive changes do not destroy data, so their down restores the database exactly. That is the one kind of migration whose reversibility is not a lie."
  - text: "Because nullable columns are stored outside the table and can be detached instantly."
    why: "Storage details are not the point. Reversibility holds because the up removed no data, so the down loses none."
  - text: "Because PostgreSQL automatically writes the down for additive changes."
    why: "You still write the down. Additive changes are reversible because the inverse is honest, not because it is generated."
  - text: "Because additive changes never need a ledger row."
    why: "Every applied migration gets a ledger row, additive or not. Reversibility comes from not dropping data."
```

```quiz
id: q-fm-defer-destructive
question: "A change needs a new column filled from an old one, and then the old column dropped. Why split this across two migrations?"
options:
  - text: "So everything up to the drop is reversible and only the final, lossy step is not; the drop then ships on its own, after the new column is proven."
    correct: true
    explain: "Separating the destructive step isolates the irreversible risk and lets you reverse safely up to it, and defer it until the additive change is trusted."
  - text: "Because a single migration cannot both add and drop a column."
    why: "One migration can do both. Splitting them is a deliberate choice to isolate the irreversible part, not a technical limit."
  - text: "To make each migration run faster by doing less work per transaction."
    why: "Performance is not the reason. The reason is to keep the reversible and irreversible parts separate so the risky step is last and alone."
  - text: "Because the ledger can only record one kind of change per row."
    why: "A ledger row records a version, not a kind of change. The split is about reversibility and deploy order."
```

```quiz
id: q-fm-why-not-prod-down
question: "What is the core argument against running a migration's down in production?"
options:
  - text: "The down was written alongside the up by the same author who got the up wrong, and has almost certainly never run against real data, so it is untested code used at the worst moment."
    correct: true
    explain: "A production incident is the wrong time to trust a down that no one has exercised on real data. A forward fix is deliberate, reviewed, and tested like any other migration."
  - text: "Downs are slower than ups and would extend the incident."
    why: "Speed is not the issue. The issue is that the down is untested on production data and may itself lose or corrupt data."
  - text: "PostgreSQL forbids running a down migration on a primary database."
    why: "There is no such prohibition; a down is just SQL. The argument is about risk and testing, not a database rule."
  - text: "Running a down deletes the whole `schema_migrations` table."
    why: "A down deletes its own ledger row, not the table. The real objection is that the down is untrusted code in an incident."
```

A down migration is a hand-written SQL file that undoes its up, applied the same way the up is: in one transaction, reversing the schema change and deleting the migration's row from `schema_migrations`. For a change that only adds structure the down is an exact inverse and the word reversible is true. For a change that touches data it is not: a down restores the shape of the schema, which lives in the migration's SQL, but never the data that was in that shape, which was never there to restore. Dropping a column and re-adding it gives you the column back with every value `NULL`; an in-place transform like `split_part(sku, '-', 1)` has no down at all, because the information the inverse would need is gone from the database entirely.

So in production you do not reverse a bad migration by running its down. The down was written beside the broken up, by the author who got the up wrong, and has almost certainly never run against real data, which makes an incident the worst possible moment to trust it. You roll forward instead: leave the bad migration recorded and write a new one that corrects it, the way `006` drops the constraint `005` should never have added. The `schema_migrations` ledger stays append-only, a complete log of what ran rather than a description of the current schema, so `005` keeps its row even though `006` undid its effect. A ledger that only ever grew is one you can read back and trust.

Down migrations keep their place in development, against a database you can throw away, where applying and undoing a migration in seconds is exactly how you iterate on it before it ships. The way to get the fast local loop and the safe production practice at once is to make changes reversible by design: additive steps, which drop nothing and whose downs are honest, and when a column really must go, the destructive step split into its own migration and run last, after the additive change has been proven, so that everything up to it can be reversed and only the final step carries the risk. That separation is the shape the next lessons, on safe and unsafe changes and on expand and contract, are built from.

## Practical tasks

```task
id: fm-t1
title: "A down migration and what it cannot undo"
folder: /home/learner/lab/fm-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/fm-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6392
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/fm-t1'
  fsync = off
  cluster_name = 'fml-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/fm.py $W/fm.py
  echo "setup done"
goal: |
  A cluster is running on port 6392 logging every statement, and `fm.py` is already written and reads the port from `CPORT`. It changes a `widgets` table and tracks it in a `schema_migrations` ledger, resetting its own state each run. Show what a down migration is and the two ways it fails.
  pair.txt: migration 001 as an up/down pair, the two SQL files it ships as.
  updown.txt: the up applied then the down applied, each in one transaction, leaving the database where it started.
  dataloss.txt: a column dropped by a down and re-added, back in shape but empty of its data.
  noinverse.txt: an in-place transform that leaves no down to write at all.
hints:
  - 'Set CPORT to 6392 so fm.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are pair for pair.txt, updown for updown.txt, dataloss for dataloss.txt, noinverse for noinverse.txt.'
  - 'A down is a hand-written SQL file that undoes exactly what its up did.'
  - 'A down restores the shape of the schema but never the data that was in it.'
  - 'An update that discards information, like keeping only a prefix, has no inverse to write.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/fm-t1
  W=/home/learner/lab/fm-t1
  export CPORT=6392
  echo "=== a reversible migration ships as an up and a down" > $W/pair.txt
  python3 fm.py pair >> $W/pair.txt
  echo "=== the up applied, then the down, back to the start" > $W/updown.txt
  python3 fm.py updown >> $W/updown.txt
  echo "=== a down restores the shape, not the data" > $W/dataloss.txt
  python3 fm.py dataloss >> $W/dataloss.txt
  echo "=== an in-place transform has no down" > $W/noinverse.txt
  python3 fm.py noinverse >> $W/noinverse.txt
  cd $W
  for F in pair.txt updown.txt dataloss.txt noinverse.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' pair.txt updown.txt dataloss.txt noinverse.txt
  ls -1 pair.txt updown.txt dataloss.txt noinverse.txt
checks:
  - name: "a reversible migration ships as an up and a down"
    run: cd /home/learner/lab/fm-t1 && test -s pair.txt && cat pair.txt
    expect: |
      === a reversible migration ships as an up and a down
      a migration that can be reversed ships as a pair, an up and a down:
        001_up.sql:
          create table widgets (
              id   bigint generated always as identity primary key,
              name text not null
          );
        001_down.sql:
          drop table widgets;
      the down is hand-written to undo exactly what the up did
  - name: "the up applied, then the down, back to the start"
    run: cd /home/learner/lab/fm-t1 && test -s updown.txt && cat updown.txt
    expect: |
      === the up applied, then the down, back to the start
      apply 001 up: the change and its ledger row, one transaction
        widgets exists: t
        ledger: 001
      apply 001 down: reverse the change and remove the row, one transaction
        widgets exists: f
        ledger: (empty)
      a down is the mirror of its up: it undoes the DDL and deletes the row
  - name: "a down restores the shape, not the data"
    run: cd /home/learner/lab/fm-t1 && test -s dataloss.txt && cat dataloss.txt
    expect: |
      === a down restores the shape, not the data
      002 up adds a column and backfills it from the rows that are there:
        widgets: (1, 'bolt', 10), (2, 'nut', 5)
      002 down drops the column:
        price column present: f
      re-apply 002 up: the column is back, the values are not:
        widgets: (1, 'bolt', NULL), (2, 'nut', NULL)
      a down restores the shape, never the data that was in it
  - name: "an in-place transform has no down"
    run: cd /home/learner/lab/fm-t1 && test -s noinverse.txt && cat noinverse.txt
    expect: |
      === an in-place transform has no down
      003 up collapses a code in place, keeping only the prefix:
        before: A-100, B-200
        after:  A, B
      the down would need to restore '-100' and '-200', which are gone
      no expression inverts this update: 003 cannot have a down
```

```task
id: fm-t2
title: "Forward-only in production"
folder: /home/learner/lab/fm-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/fm-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6393
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/fm-t2'
  fsync = off
  cluster_name = 'fml-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/fm.py $W/fm.py
  echo "setup done"
goal: |
  A cluster is running on port 6393 logging every statement, and `fm.py` reads the port from `CPORT`. Show how a bad migration is handled in production: rolled forward, not reversed, with the ledger kept complete.
  forwardfix.txt: a bad migration corrected by a new migration that drops its mistake, forward.
  ledgergrows.txt: the ledger append-only, the bad version still recorded beside its fix.
  deferdrop.txt: a destructive drop kept in its own migration and run last, after the additive step.
  classify.txt: common changes sorted by whether their down is honest, lossy, or impossible.
hints:
  - 'Set CPORT to 6393 so fm.py reaches this task cluster.'
  - 'The subcommands are forwardfix for forwardfix.txt, ledgergrows for ledgergrows.txt, deferdrop for deferdrop.txt, classify for classify.txt.'
  - 'The fix for a bad migration in production is another migration, not its down.'
  - 'A forward-only ledger is append-only: a corrected migration keeps its row.'
  - 'Separate the lossy drop into its own migration so everything up to it stays reversible.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/fm-t2
  W=/home/learner/lab/fm-t2
  export CPORT=6393
  echo "=== a bad migration is corrected forward, not reversed" > $W/forwardfix.txt
  python3 fm.py forwardfix >> $W/forwardfix.txt
  echo "=== the production ledger is append-only" > $W/ledgergrows.txt
  python3 fm.py ledgergrows >> $W/ledgergrows.txt
  echo "=== the destructive step is separate and last" > $W/deferdrop.txt
  python3 fm.py deferdrop >> $W/deferdrop.txt
  echo "=== changes sorted by whether their down is honest" > $W/classify.txt
  python3 fm.py classify >> $W/classify.txt
  cd $W
  for F in forwardfix.txt ledgergrows.txt deferdrop.txt classify.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' forwardfix.txt ledgergrows.txt deferdrop.txt classify.txt
  ls -1 forwardfix.txt ledgergrows.txt deferdrop.txt classify.txt
checks:
  - name: "a bad migration is corrected forward, not reversed"
    run: cd /home/learner/lab/fm-t2 && test -s forwardfix.txt && cat forwardfix.txt
    expect: |
      === a bad migration is corrected forward, not reversed
      005 up adds a CHECK the existing rows pass but a valid insert fails:
        insert rejected: 23514 CheckViolation
      in production you do not run 005 down; you roll forward with 006:
        006 up drops the bad check, insert accepted now
        ledger: 001, 004, 005, 006
      the fix for a bad migration in production is another migration, forward
  - name: "the production ledger is append-only"
    run: cd /home/learner/lab/fm-t2 && test -s ledgergrows.txt && cat ledgergrows.txt
    expect: |
      === the production ledger is append-only
      the production ledger is append-only; it only ever grows:
        after the bad 005 and its forward fix 006: 001, 004, 005, 006
      005 is still recorded, though 006 undid its effect
      you never delete a row to go back: the history stays complete
  - name: "the destructive step is separate and last"
    run: cd /home/learner/lab/fm-t2 && test -s deferdrop.txt && cat deferdrop.txt
    expect: |
      === the destructive step is separate and last
      keep the destructive step in its own migration, and last:
        009 adds and fills the new column (reversible): (1, 'A'), (2, 'B')
        010 drops the old column (not reversible): old_code present f
      reversing up to 009 is safe; only 010 is lossy
      so 010 ships after 009 is proven, never in the same step
  - name: "changes sorted by whether their down is honest"
    run: cd /home/learner/lab/fm-t2 && test -s classify.txt && cat classify.txt
    expect: |
      === changes sorted by whether their down is honest
      classify a change by whether its down is honest:
        add nullable column   reversible   down drops it, nothing was there
        add table             reversible   down drops it, nothing was there
        drop column           lossy        down re-adds it empty
        truncate in place     impossible   no expression restores it
```

```task
id: fm-t3
title: "Down in development, reversible by design"
folder: /home/learner/lab/fm-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/fm-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6394
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/fm-t3'
  fsync = off
  cluster_name = 'fml-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/fm.py $W/fm.py
  echo "setup done"
goal: |
  A cluster is running on port 6394 logging every statement, and `fm.py` reads the port from `CPORT`. Show where a down migration belongs and how to shape changes so reversing them stays cheap.
  devloop.txt: the development loop that applies, undoes and re-applies a migration while iterating.
  reversible.txt: an additive change whose down removes only what it added, the rows untouched.
  additive.txt: an index added and dropped, the data intact because nothing was dropped from it.
  rule.txt: the production ledger monotonic, the one down having run only in development.
hints:
  - 'Set CPORT to 6394 so fm.py reaches this task cluster.'
  - 'The subcommands are devloop for devloop.txt, reversible for reversible.txt, additive for additive.txt, rule for rule.txt.'
  - 'A down is a development convenience, run on a database you can throw away.'
  - 'An additive change drops nothing, so its down is an exact, honest inverse.'
  - 'Adding and dropping an index changes structure only and leaves the rows alone.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/fm-t3
  W=/home/learner/lab/fm-t3
  export CPORT=6394
  echo "=== down lets you iterate before a migration ships" > $W/devloop.txt
  python3 fm.py devloop >> $W/devloop.txt
  echo "=== an additive change is reversible by design" > $W/reversible.txt
  python3 fm.py reversible >> $W/reversible.txt
  echo "=== structure reversed, the data left intact" > $W/additive.txt
  python3 fm.py additive >> $W/additive.txt
  echo "=== forward-only in production, down in development" > $W/rule.txt
  python3 fm.py rule >> $W/rule.txt
  cd $W
  for F in devloop.txt reversible.txt additive.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' devloop.txt reversible.txt additive.txt rule.txt
  ls -1 devloop.txt reversible.txt additive.txt rule.txt
checks:
  - name: "down lets you iterate before a migration ships"
    run: cd /home/learner/lab/fm-t3 && test -s devloop.txt && cat devloop.txt
    expect: |
      === down lets you iterate before a migration ships
      in development, down lets you iterate before a migration ships:
        apply 007 up (color text not null default 'red'): ledger 001, 007
        wrong design, 007 down: ledger 001
        edit 007 to (color text), re-apply: ledger 001, 007
      down is a development convenience, run on a database you can throw away
  - name: "an additive change is reversible by design"
    run: cd /home/learner/lab/fm-t3 && test -s reversible.txt && cat reversible.txt
    expect: |
      === an additive change is reversible by design
      an additive change has an honest down: nothing is dropped
        seed: (1, 'bolt'), (2, 'nut')
        008 up adds a nullable column: (1, 'bolt', NULL), (2, 'nut', NULL)
        008 down removes only what 008 added: (1, 'bolt'), (2, 'nut')
      additive up, exact-inverse down, the rows untouched: reversible by design
  - name: "structure reversed, the data left intact"
    run: cd /home/learner/lab/fm-t3 && test -s additive.txt && cat additive.txt
    expect: |
      === structure reversed, the data left intact
      an additive migration reversed with its data intact:
        seed: (1, 'bolt'), (2, 'nut')
        up adds an index: rows 2, index present t
        down drops the index: rows 2, index present f
      nothing was dropped from the data, so the down touches structure only
  - name: "forward-only in production, down in development"
    run: cd /home/learner/lab/fm-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === forward-only in production, down in development
      forward-only in production, down in development:
        production ledger, monotonic, never a delete: 001, 004, 005, 006
        the only down that ran was in dev, on a throwaway database
      design every change so the irreversible half is last and alone
```
