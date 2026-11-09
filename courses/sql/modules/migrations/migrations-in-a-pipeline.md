---
id: migrations-in-a-pipeline
title: "Migrations in a pipeline"
objective: "Run a migration as an automated deploy step: ordered before the code, applied once across concurrent deploys, idempotent, forward-only, and compatible with the running app."
objectives:
  - "Order the migrate step and the code rollout so neither meets a schema it cannot use, and gate the app's boot on its required migration."
  - "Make the migrate step safe under automation: one migrator at a time behind an advisory lock, idempotent against the ledger, and halting the deploy on failure."
  - "Keep long data work off the deploy's critical path, and deliver a breaking change as a sequence of independent, forward-only deploys."
---

## The lab, and where a migration runs

The last four lessons wrote migrations and ran them at a `psql` prompt or from a small Python driver, by hand. In production nobody runs them by hand: a migration is a step in the deployment pipeline, run by the same automation that ships the code, and this lesson is about what that step has to guarantee. The lab is one cluster called `pl` on port 6407 logging every statement, with a driver `pl.py` that plays the part of the pipeline: a `migrate` step that applies the pending migrations recorded against a `schema_migrations` ledger, and the checks a deploy does around it. Here is the migrate step in its simplest form:

```console runnable
$ CPORT=6407 python3 pl.py where
a migration is a pipeline step: the deploy runs migrate before the new code:
  migrate step applied: 001 002 003
  ledger now: 001 002 003
then the new code rolls out against a schema that already has its changes
```

The pipeline's `migrate` step applies the migrations the ledger has not yet recorded, `001`, `002`, `003`, and writes each into the ledger, so afterwards the ledger holds all three. Only then does the new code roll out, against a schema that already has the changes it expects. The whole lesson is the set of rules that make this step safe to run automatically, over and over, from more than one machine, without a human watching.

## The migration runs before the code that needs it

The first rule is ordering. The new code expects the schema the migration produces, so the migration has to run first:

```console runnable
$ CPORT=6407 python3 pl.py order
the migration must run before the code that depends on it:
  new code deployed first, reading a column its migration has not added:
    select full_email -> 42703 UndefinedColumn
  after migrate applies 003, the same read works:
    select full_email -> ok (0 rows)
expand runs before the code that reads the column; contract runs after it is gone
```

When the pipeline deploys the new code but the migration that adds `full_email` has not run, the new code's `select full_email` fails with `42703`, an `UndefinedColumn`: the column is not there yet. Run `migrate` first and the same read works. This is why the migrate step comes before the code rollout in the pipeline, and it is the pipeline reason behind expand-and-contract's ordering: the expand migration must run before the code that reads the new column, and the contract migration must run after the last code that read the old one is gone. Code and schema move in a fixed order, never together.

## One migrator at a time

A pipeline can run twice at once, two deploys triggered close together, or two machines in a deploy fleet, and if both ran the migrations you could apply the same change twice. A migrator guards against that with an advisory lock:

```console runnable
$ CPORT=6407 python3 pl.py onemigrator
only one migrator runs at a time, held off by an advisory lock:
  deploy A takes the migrator lock: True
  deploy B tries the same lock:     False
  after A releases, B takes it:     True
two concurrent deploys can never both apply the same migration
```

The migrator takes a session-level advisory lock on one well-known key before it does anything. The first deploy, A, gets the lock, `pg_try_advisory_lock` returning `True`; a second deploy, B, trying the same key gets `False` and backs off rather than running in parallel. When A releases the lock, B can take it. An advisory lock is just a named flag in the database that the application agrees to check; it enforces nothing on its own, but a migrator that always takes it before running turns "two deploys at once" from a race into an orderly queue, so the migrations apply exactly once.

## The step is idempotent

Because a deploy can be retried, the migrate step has to be safe to run again. It is, because it is driven by the ledger:

```console runnable
$ CPORT=6407 python3 pl.py idempotent
the migrate step is idempotent, so re-running a deploy is safe:
  first run applied:  001 002 003
  second run applied: (nothing)
  ledger: 001 002 003
the ledger, not the pipeline, decides what is left to do
```

The first run applies `001`, `002`, `003`; the second run, over the same ledger, finds every version already recorded and applies nothing. The migrate step does not keep its own idea of what has run; it asks the ledger every time and does only what is missing. That is what lets the pipeline re-run a failed deploy, or run the same deploy on five environments, with the same command and no special cases: the ledger, not the pipeline, decides what is left to do.

## The app checks the ledger before it serves

Ordering the migrate step before the rollout is not quite enough, because a deploy can be partial, so the application itself checks that its required migration is present before it starts serving traffic:

```console runnable
$ CPORT=6407 python3 pl.py bootgate
the app checks the ledger on boot and will not serve without its migration:
  app requires migration: 003
  ledger: 001 002
  boot: refused (needs 003)
  after migrate applies 003, ledger: 001 002 003
  boot: ok
so new code never serves against a schema missing the change it needs
```

The app knows the migration version it depends on, `003` here, and on boot it looks for that version in the ledger. With the ledger only up to `002`, the boot check refuses; once `migrate` has applied `003`, the same check passes and the app serves. This is the belt to the migrate step's braces: even if something let the new code start against a stale schema, the boot gate stops it before it can serve a single request against a column that is not there.

## The migration must suit the running code

During a rolling deploy the old code and the new code run at once, so the migration the pipeline applies has to work for both. That is exactly the expand-and-contract constraint, now stated as a pipeline rule:

```console runnable
$ CPORT=6407 python3 pl.py compatible
a pipeline migration must suit the code already running:
  expand-and-contract keeps both columns during the deploy:
    old code  select email:      ok (1 rows)
    new code  select full_email: ok (1 rows)
  an in-place rename would leave the running old code reading a gone column:
    old code  select email:      42703 UndefinedColumn
which is why pipeline migrations are additive and the destructive step waits
```

With the additive expand-and-contract migration, both the old column `email` and the new `full_email` are present, so the old code's read and the new code's read both succeed against the one schema the pipeline produced. An in-place rename would not: the moment it applies, the still-running old code's `select email` fails with `42703`. This is why pipeline migrations are additive and the destructive step waits for a later deploy. A migration that is correct in isolation can still break the deploy if it is not compatible with the code already out there.

## A failing migration halts the deploy

If the migrate step fails, the pipeline must stop, and the new code must not roll out onto a schema that did not get its change:

```console runnable
$ CPORT=6407 python3 pl.py halt
a failing migration halts the deploy; the new code is not rolled out:
  migrate step failed on 004: 42P01 UndefinedTable
  ledger unchanged: 001 002 003
  the pipeline stops; the new code is never deployed
the fix is forward: a corrected 004 in the next deploy, not an edit to this one
```

Migration `004` here is broken, it touches a table that does not exist, and it fails with `42P01`. Because each migration runs in its own transaction, the failure rolls back cleanly and the ledger is left untouched, still at `003`, with no half-applied `004`. The pipeline treats the non-zero exit as a stop: the new code is never deployed, so the system keeps running the old code against the old, intact schema. The fix is the forward-only rule from earlier in the module: a corrected `004` in the next deploy, never an edit to the migration that already ran elsewhere.

## Long data work does not run in the deploy step

A deploy step has to be quick, because the pipeline, and often a human, waits on it. A backfill over a huge table does not belong there:

```console runnable
$ CPORT=6407 python3 pl.py splitlong
a long backfill does not run inside the deploy step:
  the deploy runs only the fast DDL, which returns at once:
    add column full_email: instant, applied in migration 003
  the backfill of 1000 rows runs as a separate job the deploy does not wait on:
    backfill job filled 1000 rows, on its own schedule
the pipeline stays fast because the slow work is off its critical path
```

The deploy runs only the fast DDL, adding the `full_email` column, which returns at once. The backfill that fills a thousand rows, or a billion, runs as a separate job on its own schedule, the batched, resumable job from the previous lesson, and the deploy does not wait for it. Keeping the slow work off the deploy's critical path is what lets the pipeline stay fast and lets the backfill take as long as it needs; the deploy ships the schema change and the code, and the data catches up behind them.

## The whole change as a sequence of deploys

Putting it together, a single breaking change is not one deploy but several, each a normal pipeline run that leaves a working system:

```console runnable
$ CPORT=6407 python3 pl.py sequence
the zero-downtime change is several pipeline runs, each leaving a working system:
  deploy 1: expand migration adds full_email; code dual-writes both
    ledger: 001 002 003
  deploy 2: a backfill job fills the old rows, separate from the deploy
    every row now has full_email
  deploy 3: code reads full_email, with email still present as a fallback
    both columns exist, so a rollback to the old code is safe
  deploy 4: contract migration drops email, once nothing reads it
    final columns: id, status, full_email
each deploy is independent and forward-only
```

Deploy one applies the expand migration and ships the code that dual-writes; deploy two is the backfill job; deploy three ships the code that reads the new column, with the old one still present as a fallback; deploy four applies the contract migration that drops the old column. Each deploy is independent and forward-only, and the system is fully working between every pair of them, so the change can pause at any step, or roll back to the previous deploy, without anyone scrambling. The expand-and-contract dance from two lessons ago is, operationally, just these four ordinary deploys.

## The rule

A migration is code, and the pipeline runs it under a handful of rules that this lesson has built up:

```console runnable
$ CPORT=6407 python3 pl.py rule
migrations are code, run by the pipeline, under a handful of rules:
  run them in the pipeline, before the code that depends on them
  one migrator at a time, behind an advisory lock
  idempotent and forward-only, so a re-run or a failure is safe
  compatible with the code already running, which is why they stay additive
  long data work split into a separate job, off the deploy's critical path
  ledger after a clean deploy: 001 002 003
```

Run the migration in the pipeline, before the code that depends on it; let one migrator run at a time behind an advisory lock; keep the step idempotent and forward-only so a re-run or a failure is safe; make every migration compatible with the code already running, which is why they stay additive; and split long data work into a separate job off the deploy's critical path. Follow these and a schema change becomes an ordinary, boring part of shipping software, applied automatically and safely many times a day. The last lesson of the module is the one case these rules do not fully cover: what to do when a migration fails partway, in a database that, unlike this one, cannot roll back every kind of statement.

```quiz
id: q-pl-migrate-step
question: "In the pipeline, what does the `migrate` step do, and what decides which migrations it applies?"
options:
  - text: "It applies the migrations the `schema_migrations` ledger has not yet recorded, then records each; the ledger decides what is pending."
    correct: true
    explain: "The step asks the ledger what has run and applies only the missing versions, so the same command does the right thing on every environment."
  - text: "It applies every migration file every time, relying on `IF NOT EXISTS` to skip the ones already done."
    why: "The step consults the ledger and applies only unrecorded versions; it does not re-run every migration and lean on each statement being a no-op."
  - text: "It applies whichever migrations changed in the latest commit, by comparing file timestamps."
    why: "Pending work is decided by the ledger, not by file timestamps or which commit touched them. The ledger is the authority on what has run."
  - text: "It rolls the schema back to a known baseline and replays all migrations from scratch."
    why: "The step applies only the pending migrations forward; it never rebuilds the schema from a baseline on each deploy."
```

```quiz
id: q-pl-order
question: "The pipeline deploys the new code before the migration that adds `full_email` has run, and the new code's `select full_email` fails with `42703`. What rule does this establish?"
options:
  - text: "The migration must run before the code that depends on it, so the expand migration precedes the code that reads the new column."
    correct: true
    explain: "Code and schema move in a fixed order: the schema change lands first, then the code that uses it. `42703` is the column not existing yet."
  - text: "The new code and its migration must be deployed together in one atomic step."
    why: "They are deliberately separated and ordered, migration first, precisely because a rolling deploy cannot apply both at the same instant everywhere."
  - text: "`full_email` must be added with a default so the query never fails."
    why: "The failure is that the column does not exist yet, not that it lacks a default. The fix is to run the migration before the code, not to add a default."
  - text: "The migrate step should run after the code rollout, so the code is in place first."
    why: "That is the opposite of what the failure shows: running code before its migration is exactly what produced the `42703`. The migration goes first."
```

```quiz
id: q-pl-advisory-lock
question: "The migrator takes a session advisory lock before running: deploy A's `pg_try_advisory_lock` returns `True`, and a concurrent deploy B's returns `False`. Why does the migrator do this?"
options:
  - text: "So only one deploy applies migrations at a time; B backs off instead of racing A, and the migrations apply exactly once."
    correct: true
    explain: "Two deploys can fire at once; the lock turns that race into a queue, so the same migration is never applied twice in parallel."
  - text: "Because migrations cannot run inside a transaction without an advisory lock."
    why: "Migrations run in transactions without any advisory lock. The lock is about serialising concurrent deploys, not about enabling transactions."
  - text: "The lock prevents the application from reading the tables while migrations run."
    why: "An advisory lock blocks nothing on its own; it is a flag the migrators agree to check. It coordinates migrators, not application reads."
  - text: "`True` and `False` report whether the migration succeeded or failed."
    why: "They report whether the lock was acquired, not migration success. A deploy that gets `False` simply did not win the lock and steps aside."
```

```quiz
id: q-pl-idempotent
question: "Running the migrate step a second time applies nothing. Why is that exactly the property a pipeline needs?"
options:
  - text: "A deploy can be retried or run across many environments with one command; because the step reads the ledger each time, a re-run just does the missing work, which may be none."
    correct: true
    explain: "Idempotence from the ledger lets the pipeline re-run a failed deploy and run the same deploy everywhere, with no special cases."
  - text: "Applying nothing the second time proves the first run was rolled back."
    why: "The first run's migrations are recorded and kept; the second applies nothing because they are already done, not because they were undone."
  - text: "It means the migrations are stored in the pipeline's memory between runs."
    why: "The step keeps no memory of its own; it asks the ledger every time. That is what makes it safe to re-run from a clean process."
  - text: "It guarantees the migrations ran inside a single transaction."
    why: "Idempotence is about re-runs matching the ledger, not about transaction scope. Each migration still runs in its own transaction."
```

```quiz
id: q-pl-bootgate
question: "Beyond ordering the migrate step before the rollout, the app checks the ledger for its required migration on boot and refuses to serve if it is missing. Why add this second check?"
options:
  - text: "A deploy can be partial; the boot gate stops new code from serving a request against a schema that is missing the change it needs."
    correct: true
    explain: "It is the belt to the migrate step's braces: even if code starts against a stale schema, it will not serve until its migration is recorded."
  - text: "The boot check applies the missing migration itself, so the app is self-healing."
    why: "The boot check only reads the ledger and refuses; it does not apply migrations. Applying them is the migrate step's job, run before rollout."
  - text: "It replaces the need to run the migrate step at all."
    why: "The gate does not apply anything; without the migrate step the required version would never appear and the app would never serve. They are complementary."
  - text: "It lets the app serve old requests while the migration runs."
    why: "The gate refuses to serve until the migration is present; it does not enable serving during the migration. It is a safety stop, not a bridge."
```

```quiz
id: q-pl-compatible
question: "A migration that is correct on its own can still break a deploy. The additive expand-and-contract migration leaves both `email` and `full_email` readable, but an in-place rename makes the running old code's `select email` fail with `42703`. What rule follows?"
options:
  - text: "A pipeline migration must be compatible with the code already running, so migrations stay additive and the destructive step waits for a later deploy."
    correct: true
    explain: "During a rolling deploy both code versions run at once, so the schema must serve both; additive changes do, an in-place rename does not."
  - text: "In-place renames are fine as long as the migrate step holds an advisory lock."
    why: "The advisory lock serialises migrators; it does nothing for the running old code, which still loses the column the instant the rename commits."
  - text: "The rename is safe if the app's boot gate requires the new version."
    why: "The boot gate governs new code starting; it cannot help the old code that is already serving when the rename drops its column."
  - text: "Compatibility is only a concern once the table has data in it."
    why: "The break is structural, the column name the old code reads is gone, regardless of data. Additivity is required whether the table is empty or not."
```

```quiz
id: q-pl-halt
question: "Migration `004` fails with `42P01`, the ledger stays at `003`, and the new code is not rolled out. What is the correct recovery?"
options:
  - text: "The pipeline halts, leaving the old code on the intact old schema; a corrected `004` ships in the next deploy, forward-only."
    correct: true
    explain: "Transactional DDL rolled `004` back cleanly, so the system keeps running; the fix is a new forward migration, never an edit to an already-run one."
  - text: "Edit migration `004` in place to fix the SQL and let the pipeline re-run it."
    why: "A migration that has run on any environment is history; editing it in place diverges environments. The forward-only fix is a new migration."
  - text: "Manually insert `004` into the ledger so the pipeline moves past it."
    why: "That would record a change that never applied, corrupting the ledger. The migration must actually run correctly, as a corrected forward migration."
  - text: "Roll the whole database back to before `001` and replay from scratch."
    why: "Nothing needs rebuilding: `004` rolled back and the ledger is intact at `003`. Recovery is a forward fix, not a full replay."
```

```quiz
id: q-pl-splitlong
question: "Why does a backfill over a large table run as a separate job rather than inside the pipeline's deploy step?"
options:
  - text: "The deploy step must stay fast; the deploy runs only the quick DDL, and the slow, batched, resumable backfill runs off the critical path on its own schedule."
    correct: true
    explain: "A deploy the pipeline and a human wait on cannot block for a long backfill; the fast schema change ships and the data catches up behind it."
  - text: "A backfill cannot run in the same database as the deploy's migrations."
    why: "It runs in the same database; it is just kept off the deploy's critical path. The reason is time, not a database boundary."
  - text: "The deploy step cannot run `UPDATE` statements, only DDL."
    why: "The deploy could run an `UPDATE`; the point is that a long one would stall the pipeline, so the backfill is a separate, batched job."
  - text: "Separating it lets the backfill skip the batching and run as one statement."
    why: "Running it separately does not remove the need to batch; the backfill is still the batched, resumable job. Separation is about not blocking the deploy."
```

```quiz
id: q-pl-sequence
question: "A single breaking change is delivered as four deploys: expand migration plus dual-write code, backfill job, read-new code, contract migration. What property do these four runs share?"
options:
  - text: "Each is an independent, forward-only deploy, and the system is fully working between every pair, so the change can pause or roll back to the previous deploy."
    correct: true
    explain: "The expand-and-contract dance is operationally just four ordinary deploys, each leaving a usable system; none needs the others to be undone."
  - text: "The four must run in one pipeline invocation to be atomic."
    why: "They are deliberately separate deploys over time, so the code can catch up between them. One atomic run would reintroduce the incompatible window."
  - text: "Each deploy must be reversible with a down migration before the next can run."
    why: "The deploys are forward-only; the contract step is intentionally irreversible. Safety comes from each leaving a working system, not from down migrations."
  - text: "The backfill deploy must complete before the expand migration deploy."
    why: "The expand migration (adding the column) must come first; the backfill fills that column afterward. Their order is fixed, expand before backfill."
```

In production nobody runs a migration by hand; it is a step in the deployment pipeline, run by the same automation that ships the code, and the lesson is the set of guarantees that step has to make. The migrate step applies the migrations the `schema_migrations` ledger has not recorded and writes each one into the ledger, so the ledger, not the pipeline, decides what is pending. Two rules fix the order around it. The migration runs before the code that depends on it, because new code reading a column its migration has not added fails with `42703`; this is the pipeline reason behind expand-and-contract, the expand migration before the code that reads the column and the contract migration after the last reader is gone. And the app checks the ledger for its required version on boot and refuses to serve if it is missing, a second line of defence so new code never serves against a stale schema even if something let it start.

Automation means the step runs unattended, possibly twice at once, so it has to be safe under that. The migrator takes a session advisory lock on one well-known key before it runs: the first deploy gets it and a concurrent second deploy gets `False` and backs off, turning a race into a queue so the migrations apply exactly once. The step is idempotent because it is driven by the ledger: a re-run finds every version already recorded and applies nothing, which is what lets the pipeline retry a failed deploy or run the same deploy across many environments with one command. When a migration fails, transactional DDL rolls it back cleanly, the ledger is left untouched, and the pipeline halts with the old code still running on the intact old schema; the fix is forward-only, a corrected migration in the next deploy, never an edit to one that already ran elsewhere.

Two more rules make the whole thing practical. Every migration must be compatible with the code already running, because during a rolling deploy both versions are live, which is why pipeline migrations are additive and the destructive step waits; an in-place rename breaks the running old code the instant it commits. And long data work does not run in the deploy step: the deploy runs only the fast DDL and returns at once, while the batched, resumable backfill runs as a separate job off the critical path, so the pipeline stays fast and the data catches up behind it. Put together, a single breaking change is not one deploy but several, each an ordinary forward-only pipeline run that leaves a fully working system: expand migration and dual-write code, then the backfill job, then the read-new code with the old column still a fallback, then the contract migration. Follow these rules and a schema change becomes a boring, automated part of shipping software, applied safely many times a day.

## Practical tasks

```task
id: pl-t1
title: "The migrate step, ordered and gated"
folder: /home/learner/lab/pl-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pl-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6408
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/pl-t1'
  fsync = off
  cluster_name = 'pll-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/pl.py $W/pl.py
  echo "setup done"
goal: |
  A cluster is running on port 6408 logging every statement, and `pl.py` is already written and reads the port from `CPORT`. It plays the pipeline: a migrate step that applies pending migrations against a `schema_migrations` ledger, resetting its state each run. Show the migrate step, its ordering against the code, and the boot gate.
  where.txt: the migrate step applying the pending migrations and recording them in the ledger, before the code rolls out.
  order.txt: the new code deployed before its migration, reading a column that is not there yet and failing with `42703`, then working once migrate runs.
  bootgate.txt: the app refusing to serve while its required migration is missing from the ledger, then serving once it is applied.
  wholepipe.txt: one deploy end to end, migrate then the boot check then serving.
hints:
  - 'Set CPORT to 6408 so pl.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are where for where.txt, order for order.txt, bootgate for bootgate.txt, wholepipe for wholepipe.txt.'
  - 'The ledger decides what is pending, so the migrate step applies only the versions it has not recorded.'
  - '42703 is UndefinedColumn: the code ran before the migration that adds its column.'
  - 'The boot gate reads the ledger for the required version and refuses to serve until it is present.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pl-t1
  W=/home/learner/lab/pl-t1
  export CPORT=6408
  echo "=== a migration is a pipeline step" > $W/where.txt
  python3 pl.py where >> $W/where.txt
  echo "=== the migration runs before the code that needs it" > $W/order.txt
  python3 pl.py order >> $W/order.txt
  echo "=== the app checks the ledger before it serves" > $W/bootgate.txt
  python3 pl.py bootgate >> $W/bootgate.txt
  echo "=== one deploy end to end" > $W/wholepipe.txt
  python3 pl.py wholepipe >> $W/wholepipe.txt
  cd $W
  for F in where.txt order.txt bootgate.txt wholepipe.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' where.txt order.txt bootgate.txt wholepipe.txt
  ls -1 where.txt order.txt bootgate.txt wholepipe.txt
checks:
  - name: "a migration is a pipeline step"
    run: cd /home/learner/lab/pl-t1 && test -s where.txt && cat where.txt
    expect: |
      === a migration is a pipeline step
      a migration is a pipeline step: the deploy runs migrate before the new code:
        migrate step applied: 001 002 003
        ledger now: 001 002 003
      then the new code rolls out against a schema that already has its changes
  - name: "the migration runs before the code that needs it"
    run: cd /home/learner/lab/pl-t1 && test -s order.txt && cat order.txt
    expect: |
      === the migration runs before the code that needs it
      the migration must run before the code that depends on it:
        new code deployed first, reading a column its migration has not added:
          select full_email -> 42703 UndefinedColumn
        after migrate applies 003, the same read works:
          select full_email -> ok (0 rows)
      expand runs before the code that reads the column; contract runs after it is gone
  - name: "the app checks the ledger before it serves"
    run: cd /home/learner/lab/pl-t1 && test -s bootgate.txt && cat bootgate.txt
    expect: |
      === the app checks the ledger before it serves
      the app checks the ledger on boot and will not serve without its migration:
        app requires migration: 003
        ledger: 001 002
        boot: refused (needs 003)
        after migrate applies 003, ledger: 001 002 003
        boot: ok
      so new code never serves against a schema missing the change it needs
  - name: "one deploy end to end"
    run: cd /home/learner/lab/pl-t1 && test -s wholepipe.txt && cat wholepipe.txt
    expect: |
      === one deploy end to end
      the happy path of one deploy, migrate then boot then serve:
        migrate applied: 001 002 003
        boot checks the ledger for 003: ok
        app serves against a schema that has every change it needs
        ledger: 001 002 003
```

```task
id: pl-t2
title: "Safe under automation"
folder: /home/learner/lab/pl-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pl-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6409
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/pl-t2'
  fsync = off
  cluster_name = 'pll-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/pl.py $W/pl.py
  echo "setup done"
goal: |
  A cluster is running on port 6409 logging every statement, and `pl.py` reads the port from `CPORT`. Show what makes the migrate step safe to run unattended and possibly twice at once.
  onemigrator.txt: an advisory lock letting one deploy hold the migrator while a second is refused, then granted after release.
  idempotent.txt: the migrate step re-run applying nothing, the ledger deciding what is left.
  halt.txt: a failing migration rolling back under transactional DDL, leaving the ledger unchanged and halting the deploy.
  racedeploy.txt: two deploys racing, the lock serialising them so the migrations run exactly once.
hints:
  - 'Set CPORT to 6409 so pl.py reaches this task cluster.'
  - 'The subcommands are onemigrator for onemigrator.txt, idempotent for idempotent.txt, halt for halt.txt, racedeploy for racedeploy.txt.'
  - 'pg_try_advisory_lock returns True for the first deploy and False for a concurrent one, which backs off.'
  - 'The migrate step keeps no memory of its own; it asks the ledger every run.'
  - 'A failed migration rolls back cleanly, the ledger stays put, and the fix is a forward migration in the next deploy.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pl-t2
  W=/home/learner/lab/pl-t2
  export CPORT=6409
  echo "=== one migrator at a time" > $W/onemigrator.txt
  python3 pl.py onemigrator >> $W/onemigrator.txt
  echo "=== the step is idempotent" > $W/idempotent.txt
  python3 pl.py idempotent >> $W/idempotent.txt
  echo "=== a failing migration halts the deploy" > $W/halt.txt
  python3 pl.py halt >> $W/halt.txt
  echo "=== two deploys race, the work runs once" > $W/racedeploy.txt
  python3 pl.py racedeploy >> $W/racedeploy.txt
  cd $W
  for F in onemigrator.txt idempotent.txt halt.txt racedeploy.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' onemigrator.txt idempotent.txt halt.txt racedeploy.txt
  ls -1 onemigrator.txt idempotent.txt halt.txt racedeploy.txt
checks:
  - name: "one migrator at a time"
    run: cd /home/learner/lab/pl-t2 && test -s onemigrator.txt && cat onemigrator.txt
    expect: |
      === one migrator at a time
      only one migrator runs at a time, held off by an advisory lock:
        deploy A takes the migrator lock: True
        deploy B tries the same lock:     False
        after A releases, B takes it:     True
      two concurrent deploys can never both apply the same migration
  - name: "the step is idempotent"
    run: cd /home/learner/lab/pl-t2 && test -s idempotent.txt && cat idempotent.txt
    expect: |
      === the step is idempotent
      the migrate step is idempotent, so re-running a deploy is safe:
        first run applied:  001 002 003
        second run applied: (nothing)
        ledger: 001 002 003
      the ledger, not the pipeline, decides what is left to do
  - name: "a failing migration halts the deploy"
    run: cd /home/learner/lab/pl-t2 && test -s halt.txt && cat halt.txt
    expect: |
      === a failing migration halts the deploy
      a failing migration halts the deploy; the new code is not rolled out:
        migrate step failed on 004: 42P01 UndefinedTable
        ledger unchanged: 001 002 003
        the pipeline stops; the new code is never deployed
      the fix is forward: a corrected 004 in the next deploy, not an edit to this one
  - name: "two deploys race, the work runs once"
    run: cd /home/learner/lab/pl-t2 && test -s racedeploy.txt && cat racedeploy.txt
    expect: |
      === two deploys race, the work runs once
      two deploys race; the lock serialises them so the work runs once:
        deploy A holds the migrator lock: True
        deploy A applied: 001 002 003
        deploy B tries the lock meanwhile: False
        after A releases, B runs migrate and applies: (nothing)
        ledger: 001 002 003
      the migrations ran exactly once despite two concurrent deploys
```

```task
id: pl-t3
title: "Compatible, split, and sequenced"
folder: /home/learner/lab/pl-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pl-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6410
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/pl-t3'
  fsync = off
  cluster_name = 'pll-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/pl.py $W/pl.py
  echo "setup done"
goal: |
  A cluster is running on port 6410 logging every statement, and `pl.py` reads the port from `CPORT`. Show the rules that make a pipeline migration practical: compatibility with the running code, keeping long work off the deploy, and delivering a breaking change as a sequence of deploys.
  compatible.txt: the additive migration keeping both columns readable during the deploy, against an in-place rename breaking the running old code with `42703`.
  splitlong.txt: the deploy running only the fast DDL while the backfill of a thousand rows runs as a separate job.
  sequence.txt: the whole breaking change as four independent, forward-only deploys, each leaving a working system.
  rule.txt: the rules a pipeline migration lives by, with the ledger after a clean deploy.
hints:
  - 'Set CPORT to 6410 so pl.py reaches this task cluster.'
  - 'The subcommands are compatible for compatible.txt, splitlong for splitlong.txt, sequence for sequence.txt, rule for rule.txt.'
  - 'During a rolling deploy both code versions run, so the schema must serve both; additive changes do, a rename does not.'
  - 'The deploy runs only the fast DDL and returns at once; the batched backfill is a separate job off the critical path.'
  - 'A breaking change is four ordinary deploys, each independent and forward-only, the system working between every pair.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pl-t3
  W=/home/learner/lab/pl-t3
  export CPORT=6410
  echo "=== the migration must suit the running code" > $W/compatible.txt
  python3 pl.py compatible >> $W/compatible.txt
  echo "=== long data work stays off the deploy step" > $W/splitlong.txt
  python3 pl.py splitlong >> $W/splitlong.txt
  echo "=== the change as a sequence of deploys" > $W/sequence.txt
  python3 pl.py sequence >> $W/sequence.txt
  echo "=== the rules a pipeline migration lives by" > $W/rule.txt
  python3 pl.py rule >> $W/rule.txt
  cd $W
  for F in compatible.txt splitlong.txt sequence.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' compatible.txt splitlong.txt sequence.txt rule.txt
  ls -1 compatible.txt splitlong.txt sequence.txt rule.txt
checks:
  - name: "the migration must suit the running code"
    run: cd /home/learner/lab/pl-t3 && test -s compatible.txt && cat compatible.txt
    expect: |
      === the migration must suit the running code
      a pipeline migration must suit the code already running:
        expand-and-contract keeps both columns during the deploy:
          old code  select email:      ok (1 rows)
          new code  select full_email: ok (1 rows)
        an in-place rename would leave the running old code reading a gone column:
          old code  select email:      42703 UndefinedColumn
      which is why pipeline migrations are additive and the destructive step waits
  - name: "long data work stays off the deploy step"
    run: cd /home/learner/lab/pl-t3 && test -s splitlong.txt && cat splitlong.txt
    expect: |
      === long data work stays off the deploy step
      a long backfill does not run inside the deploy step:
        the deploy runs only the fast DDL, which returns at once:
          add column full_email: instant, applied in migration 003
        the backfill of 1000 rows runs as a separate job the deploy does not wait on:
          backfill job filled 1000 rows, on its own schedule
      the pipeline stays fast because the slow work is off its critical path
  - name: "the change as a sequence of deploys"
    run: cd /home/learner/lab/pl-t3 && test -s sequence.txt && cat sequence.txt
    expect: |
      === the change as a sequence of deploys
      the zero-downtime change is several pipeline runs, each leaving a working system:
        deploy 1: expand migration adds full_email; code dual-writes both
          ledger: 001 002 003
        deploy 2: a backfill job fills the old rows, separate from the deploy
          every row now has full_email
        deploy 3: code reads full_email, with email still present as a fallback
          both columns exist, so a rollback to the old code is safe
        deploy 4: contract migration drops email, once nothing reads it
          final columns: id, status, full_email
      each deploy is independent and forward-only
  - name: "the rules a pipeline migration lives by"
    run: cd /home/learner/lab/pl-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rules a pipeline migration lives by
      migrations are code, run by the pipeline, under a handful of rules:
        run them in the pipeline, before the code that depends on them
        one migrator at a time, behind an advisory lock
        idempotent and forward-only, so a re-run or a failure is safe
        compatible with the code already running, which is why they stay additive
        long data work split into a separate job, off the deploy's critical path
        ledger after a clean deploy: 001 002 003
```
