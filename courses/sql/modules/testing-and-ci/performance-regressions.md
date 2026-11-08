---
id: performance-regressions
title: "Performance regressions"
objective: "Catch a plan that got worse by asserting on `EXPLAIN` output in a test, and say what makes that test flaky."
objectives:
  - "Catch a regression by asserting on the plan's structure -- the node type and the index used -- read from `EXPLAIN (FORMAT JSON)` or `EXPLAIN (COSTS OFF)`."
  - "Keep the test off every number that moves: the cost estimate, the `rows=` estimate, the actual time and the buffer counts."
  - "Make the plan deterministic by seeding production-like data, running `ANALYZE`, and pinning the planner settings the plan depends on."
---

## The lab, and what a regression is

A correctness test fails when the answer is wrong. A performance regression is different: the answer is still right, but the query got slow, and it got slow because the planner stopped using an index it used to use. The lab is one cluster in `/home/learner/pr` on port 6470, a database `app`, and a table `events` with five thousand rows, a unique index `events_key_idx` on `key`, and a second index `events_cat_idx` on a low-cardinality column `cat`. A driver `pr.py` reads the port from `CPORT` and runs the `EXPLAIN` for each section. The keyed lookup `where key = 42` uses the index, and the whole lesson is about writing a test that notices the day it stops.

```console runnable
$ CPORT=6470 python3 pr.py baseline
########## baseline
the lab: a table events with 5000 rows and a unique index events_key_idx on key
  rows in events: 5000
  explain (costs off) select * from events where key = 42:
    Index Scan using events_key_idx on events
      Index Cond: (key = 42)
the keyed lookup uses the index; a performance regression is when it stops and scans the whole table
```

A regression like this is invisible to a correctness test, because the rows that come back are identical whether the planner used the index or read the whole table. To catch it you have to assert on the *plan*, not the result.

## EXPLAIN shows the plan

`EXPLAIN` asks the planner which plan it would use for a statement and prints it, without running the statement. The output is a tree: the top line is the node that produces the final rows, and each node names what it does. The two you will see most are an `Index Scan`, which walks an index to the rows it wants, and a `Seq Scan`, which reads every row in the table and keeps the ones that match.

```console runnable
$ CPORT=6470 python3 pr.py explain
########## explain
EXPLAIN prints the plan the planner chose, without running the query:
  a keyed lookup -> explain (costs off) select * from events where key = 42:
    Index Scan using events_key_idx on events
      Index Cond: (key = 42)
  a full scan    -> explain (costs off) select * from events:
    Seq Scan on events
the top line is the plan's shape: an Index Scan that uses the index, or a Seq Scan that reads every row
```

The keyed lookup is an `Index Scan using events_key_idx`; the unfiltered query is a `Seq Scan`, because there is no way to answer "every row" except to read every row. The top node's name is the plan's shape, and the shape is the thing a regression changes.

## A regression is a plan that changed shape

Put the two side by side on one table. Build a copy, give it the index, and the keyed lookup is an `Index Scan`. Drop the index and run the identical query, and it becomes a `Seq Scan` with a `Filter` -- the planner has no index to use, so it reads the whole table and discards the rows that do not match.

```console runnable
$ CPORT=6470 python3 pr.py regression
########## regression
a regression is a plan that changed shape; here the same lookup loses its index:
  with the index, select * from ev where key = 42:
    Index Scan using ev_key_idx on ev
      Index Cond: (key = 42)
  after the index is dropped, the same query:
    Seq Scan on ev
      Filter: (key = 42)
same query, same rows; the plan went from Index Scan to Seq Scan because the index is gone -- that is the regression a test should catch
```

Same query, same rows, same database; the only thing that changed is that the index is gone, and the plan's shape changed with it. That is exactly the event a regression test exists to catch: an index dropped in a migration, a `WHERE` clause that stopped being sargable, a column wrapped in a function. The result is unchanged, so only a plan assertion will see it.

## Asserting on the plan from JSON

The text plan is for people. For a test, add `FORMAT JSON` and `EXPLAIN` returns the same tree as a structure you can walk: each node is an object with a `Node Type`, and an `Index Scan` also carries an `Index Name` and a `Relation Name`. A test reads those fields by name instead of matching the human text, which can wrap or change wording between versions.

```console runnable
$ CPORT=6470 python3 pr.py json
########## json
text is for people; explain (format json) returns a structure a test can walk:
  plan['Node Type'] : Index Scan
  plan['Index Name']: events_key_idx
  plan['Relation Name']: events
a test asserts Node Type == 'Index Scan' and Index Name == 'events_key_idx', reading named fields instead of grepping the human text
```

The assertion is `Node Type == 'Index Scan'` and, if you want to pin which index, `Index Name == 'events_key_idx'`. That is the whole regression test: run `EXPLAIN (FORMAT JSON)` on the query the application runs, read the top node, and fail if it is not the scan you expect.

## COSTS OFF removes the numbers that move

A plain `EXPLAIN` decorates every node with a cost: `cost=0.29..8.31`, a startup cost and a total cost in arbitrary units the planner uses to compare plans. Those numbers are estimates, and they move -- with the size of the table, with the statistics, with planner settings, with the Postgres version. A test that greps for a cost number is a test that breaks on an upgrade or a bigger table. `EXPLAIN (COSTS OFF)` prints the same tree with the costs removed, which is the form meant for comparing plans.

```console runnable
$ CPORT=6470 python3 pr.py costsoff
########## costsoff
plain EXPLAIN adds a cost estimate to every node; COSTS OFF removes it:
  the costed plan's top node carries a Total Cost field: True
  the costed plan's top node carries a Plan Rows estimate: True
  explain (costs off) select * from events where key = 42:
    Index Scan using events_key_idx on events
      Index Cond: (key = 42)
the cost is a planner estimate in arbitrary units that moves with table size, statistics and settings; COSTS OFF is the form made for comparing plans, so a test greps no number
```

The costed plan does carry a `Total Cost` and a `Plan Rows` field -- the `True`s confirm it -- but the `COSTS OFF` text has neither, only the structure. Assert on the structure and the cost estimates can drift all they like without touching your test.

## The row count is an estimate

The `rows=` on a node is the other number people read as if it were a fact. It is not a count; it is the planner's *estimate* of how many rows the node will produce, computed from the statistics `ANALYZE` gathered. For a unique lookup the estimate is one and happens to be right; for a low-cardinality filter like `cat = 3` it is a guess at the real five hundred, and it drifts every time the statistics are resampled.

```console runnable
$ CPORT=6470 python3 pr.py rowest
########## rowest
the rows= in a plan is an estimate from statistics, not the real count:
  rows actually matching cat = 3: 500
  the plan's top Node Type: Bitmap Heap Scan
  the plan carries a Plan Rows field (an estimate of that count): True
Plan Rows is the planner's guess at the count, not the count; it drifts as the statistics are resampled, so a test asserts on the Node Type, never on rows=
```

The query really matches five hundred rows, and the plan carries a `Plan Rows` estimate of that number -- but the estimate is not the count, and it moves. Assert on the `Node Type`, which says how the rows are fetched, and never on `rows=`, which only says how many the planner guessed.

## EXPLAIN ANALYZE, and the numbers that move most

`EXPLAIN` alone never runs the query. `EXPLAIN (ANALYZE)` does run it and reports what actually happened: the real row counts, and the real time each node took. The actual time is the single most tempting and most treacherous thing to assert on, because it varies every run and varies most on the loaded CI machine where it matters -- a test that asserts "under five milliseconds" fails on a busy runner with a perfect plan. Recent Postgres also prints a `Buffers` line by default, and the buffer counts swing with how much of the table is already cached.

```console runnable
$ CPORT=6470 python3 pr.py analyze
########## analyze
EXPLAIN ANALYZE runs the query and reports the run-dependent numbers:
  the plan carries an 'Actual Total Time' (varies every run): True
  the text form adds a Buffers line (varies with cache warmth): True
  the reproducible form, (analyze, costs off, timing off, summary off, buffers off):
    Index Scan using events_key_idx on events (actual rows=1.00 loops=1)
      Index Cond: (key = 42)
      Index Searches: 1
the actual time and the buffer counts are the flakiest things in a plan; a test that asserts on them fails on a loaded machine with the right plan, so strip them and assert on the shape
```

The `True`s show the default output carries an `Actual Total Time` and a `Buffers` line, both run-dependent. The reproducible form turns them all off -- `(ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)` -- and what is left is the structure plus the real row counts, which are stable. Run the query if you want to confirm the row estimates were close; assert on the shape, not on the clock.

## The plan depends on the data volume

The planner does not always pick the index, and it is right not to. On a tiny table, reading every row is cheaper than descending an index and jumping to the heap, so the planner chooses a `Seq Scan` even though the index exists and the query could use it. The same query on the full table chooses the `Index Scan`. The plan is a function of how much data there is.

```console runnable
$ CPORT=6470 python3 pr.py datavolume
########## datavolume
the planner's choice depends on how much data there is:
  tiny has 5 rows -> select * from tiny where key = 3:
    Seq Scan on tiny
      Filter: (key = 3)
  events has 5000 rows -> select * from events where key = 42:
    Index Scan using events_key_idx on events
      Index Cond: (key = 42)
on the tiny table a Seq Scan is cheaper than the index, so the planner picks it; a plan test seeded with a handful of rows asserts the wrong plan, so seed production-like volume
```

The five-row table takes a `Seq Scan`; the five-thousand-row table takes an `Index Scan` -- the same query, the same index available, a different plan because the volume is different. A plan test seeded with a handful of rows therefore asserts the plan for a handful of rows, which is not the plan in production. Seed enough data that the plan under test is the plan you actually ship.

## Settings change the plan

Data volume is not the only input to the planner. The session's planner settings are too. Turn off `enable_indexscan`, `enable_bitmapscan` and `enable_indexonlyscan` and the keyed lookup that was an `Index Scan` becomes a `Seq Scan` -- same query, same rows, same statistics, a different plan because a setting changed. Parallel-query settings, `work_mem` and others move plans the same way.

```console runnable
$ CPORT=6470 python3 pr.py settings
########## settings
planner settings change the plan out from under the test:
  default settings -> select * from events where key = 42:
    Index Scan using events_key_idx on events
      Index Cond: (key = 42)
  with enable_indexscan, enable_bitmapscan, enable_indexonlyscan set off:
    Seq Scan on events
      Filter: (key = 42)
same query, same rows, same statistics; the plan is a function of the session's settings, so a plan test pins the settings it depends on and runs ANALYZE so the statistics are current
```

This is the last source of flakiness and the easiest to forget: a plan is a function of the statistics and the settings in force when `EXPLAIN` runs. A regression test pins the settings it depends on and runs `ANALYZE` first so the statistics are current, so the only variable left is the one it means to watch -- the query's plan.

## The rule

Catch a performance regression by asserting on the plan's *structure*: the `Node Type`, and that the expected index is used. Read it from `EXPLAIN (FORMAT JSON)`, or compare `EXPLAIN (COSTS OFF)` text; never assert on a cost, a `rows=` estimate, an actual time or a buffer count, because every one of those moves on its own. Make the test honest about the planner's inputs: seed enough data that the plan under test is the production plan, run `ANALYZE` so the statistics are current, and pin the planner settings the plan depends on.

```console runnable
$ CPORT=6470 python3 pr.py rule
########## rule
to catch a performance regression in a test:
  assert on the plan's structure -- the Node Type, and that the expected index is used
  read it from explain (format json), or compare explain (costs off) text
  never assert on a cost, a rows= estimate, an actual time or a buffer count: those move
  seed enough data that the plan under test is the plan in production
  run ANALYZE so the statistics are current, and pin the planner settings the plan depends on
the test then fails exactly when the plan changed shape, which is the regression, and not when the machine was slow or the estimates drifted
```

A test built that way fails on exactly one event -- the plan changed shape -- which is the regression, and stays green when the machine was merely slow or the estimates merely drifted. That is the whole module's shape in one test: decide what you are really asserting, assert on that and nothing noisier, and the test tells you the truth when it fails.

```quiz
id: q-pr-what
question: "What is a performance regression, as this lesson defines it?"
options:
  - text: "The query still returns the right rows, but the planner stopped using an index and now scans the whole table."
    correct: true
    explain: "The answer is unchanged, so a correctness test stays green; what changed is the plan, which is why you have to assert on the plan to catch it."
  - text: "The query started returning the wrong rows after a schema change."
    why: "Wrong rows are a correctness failure that an ordinary assertion catches; a performance regression leaves the rows correct and changes only the plan."
  - text: "The database ran out of connections under load."
    why: "That is a capacity problem, not a plan that got worse; a regression here is about the planner's choice for one query."
  - text: "A constraint began rejecting writes it used to allow."
    why: "That is a behaviour change in a constraint, caught by a negative test; a performance regression changes the plan, not what is accepted."
```

```quiz
id: q-pr-explain
question: "What does plain `EXPLAIN` do?"
options:
  - text: "It asks the planner which plan it would use and prints that plan, without running the statement."
    correct: true
    explain: "`EXPLAIN` shows the chosen plan as a tree; it does not execute the query, so it has no actual times -- only `EXPLAIN (ANALYZE)` runs it."
  - text: "It runs the query and reports how long each step took."
    why: "That is `EXPLAIN (ANALYZE)`; plain `EXPLAIN` only shows the plan the planner would choose and never executes the query."
  - text: "It rewrites the query into a faster form."
    why: "`EXPLAIN` does not change the query; it reports the plan for the query as written."
  - text: "It lists the indexes on the tables the query touches."
    why: "It shows which indexes the plan uses, but it is not an index listing; `\\d` or the catalogs do that."
```

```quiz
id: q-pr-shape
question: "What should a regression test assert on?"
options:
  - text: "The plan's structure -- the top node's type, and that the expected index is used."
    correct: true
    explain: "The node type is what a regression changes and what stays stable across machines; asserting on it catches the plan change and nothing else."
  - text: "That the query ran in under a fixed number of milliseconds."
    why: "The actual time varies every run and is worst on the loaded CI machine; a time assertion fails with a perfect plan, so it is the flakiest choice."
  - text: "That the total cost is below a fixed number."
    why: "The cost is an estimate in arbitrary units that moves with table size, statistics and version; a cost threshold breaks without any real regression."
  - text: "That the query returned the expected rows."
    why: "That is a correctness assertion; it stays green through a performance regression because the rows do not change."
```

```quiz
id: q-pr-json
question: "Why read the plan from `EXPLAIN (FORMAT JSON)` instead of the text output?"
options:
  - text: "JSON gives each node as an object with named fields like `Node Type` and `Index Name`, so the test reads a field instead of matching human text."
    correct: true
    explain: "The text layout can wrap or change wording between versions; the JSON field names are stable, so an assertion on `Node Type` is robust."
  - text: "JSON output is faster to produce than text."
    why: "Format does not change how the plan is computed; the reason is that JSON is structured and parseable, not quicker."
  - text: "JSON includes the actual run times that text omits."
    why: "Both forms carry whatever `ANALYZE` measured; the difference is structure versus free text, not which numbers are present."
  - text: "Text output cannot show which index was used."
    why: "The text form does name the index; JSON is preferred because the field is addressable by name, not because the text lacks it."
```

```quiz
id: q-pr-cost
question: "Why must a test not assert on the `cost=` numbers in a plan?"
options:
  - text: "They are planner estimates in arbitrary units that move with table size, statistics, settings and version."
    correct: true
    explain: "`COSTS OFF` exists precisely to remove them for plan comparison; asserting on a cost makes the test break on an upgrade or a bigger table with no real regression."
  - text: "They are always zero unless `ANALYZE` is run."
    why: "Costs are present in a plain `EXPLAIN` without `ANALYZE`; they are estimates, not zeros, and the problem is that they move."
  - text: "They are measured in milliseconds and so are machine-specific."
    why: "Costs are in arbitrary planner units, not milliseconds; actual milliseconds come from `ANALYZE`. Either way the point is that they are not stable."
  - text: "They are only shown for sequential scans."
    why: "Every node carries a cost; the reason to avoid asserting on them is that they are moving estimates, not that they are selective."
```

```quiz
id: q-pr-rows
question: "What is the `rows=` value on a plan node?"
options:
  - text: "The planner's estimate of how many rows the node will produce, computed from statistics -- not the real count."
    correct: true
    explain: "It is a guess from the statistics and drifts as they are resampled; assert on the node type, which is structural, not on an estimate that moves."
  - text: "The exact number of rows the query returned when it last ran."
    why: "Plain `EXPLAIN` never runs the query, so `rows=` cannot be an observed count; it is an estimate. Actual counts appear only under `ANALYZE`."
  - text: "The number of rows in the whole table."
    why: "It is an estimate for this node's output after its condition, not the table's size, and it is still only an estimate."
  - text: "A hard limit the executor will stop at."
    why: "It constrains nothing at run time; it is the planner's estimate used to compare plans, and the executor ignores it."
```

```quiz
id: q-pr-analyze
question: "Why is the actual time from `EXPLAIN (ANALYZE)` the most dangerous thing to assert on?"
options:
  - text: "It varies every run and varies most on the loaded CI machine, so a time threshold fails with a correct plan."
    correct: true
    explain: "The measured time depends on cache, load and hardware; the reproducible form turns timing (and buffers and summary) off and leaves the structure to assert on."
  - text: "It is always larger than the estimated cost, so the two disagree."
    why: "Cost and time are in different units and are not meant to match; the hazard is that the time is noisy, not that it differs from the cost."
  - text: "`ANALYZE` changes the data, so the next run differs."
    why: "`EXPLAIN (ANALYZE)` on a SELECT runs the query without changing the rows; the time is noisy because of the machine, not because the data moved."
  - text: "It is only available in JSON format."
    why: "Actual time appears in both text and JSON; the problem is that its value is run-dependent, not where it is printed."
```

```quiz
id: q-pr-volume
question: "Why can a plan test seeded with only a handful of rows assert the wrong plan?"
options:
  - text: "On a tiny table a sequential scan is cheaper than the index, so the planner picks `Seq Scan` even though the index exists."
    correct: true
    explain: "The plan is a function of data volume; seed production-like volume so the plan under test is the plan you actually ship, not the plan for five rows."
  - text: "A handful of rows cannot be indexed at all."
    why: "A small table can have indexes; the planner simply chooses not to use them because scanning a few rows is cheaper. The index still exists."
  - text: "The test will error because there are not enough rows to run `EXPLAIN`."
    why: "`EXPLAIN` works on any size table, empty included; the issue is that the chosen plan differs at small volume, not that it fails."
  - text: "Small tables always use an index, so the assertion is too strict."
    why: "It is the reverse: at small volume the planner tends to prefer a sequential scan, so an `Index Scan` assertion fails on the undersized fixture."
```

```quiz
id: q-pr-settings
question: "Besides data volume, what else can change the plan out from under a test, and how do you guard against it?"
options:
  - text: "The session's planner settings and the current statistics; pin the settings the plan depends on and run `ANALYZE` first."
    correct: true
    explain: "Turning off `enable_indexscan` alone flips an `Index Scan` to a `Seq Scan`; the plan is a function of settings and statistics, so a stable test fixes both."
  - text: "Nothing else; once the data is seeded the plan is fixed."
    why: "Settings such as `enable_indexscan` and `work_mem`, and the freshness of the statistics, all move the plan even with the data unchanged."
  - text: "The client library used to connect; use a different driver."
    why: "The driver does not affect which plan the planner chooses; planner settings and statistics do."
  - text: "The time of day; run the test at a fixed hour."
    why: "The planner has no notion of wall-clock time in choosing a plan; what matters is settings and statistics, which you pin and refresh."
```

A performance regression leaves the rows correct and changes the plan, so a correctness test never sees it. You catch it by asserting on the plan's structure -- the top node's type, and that the expected index is used -- read from `EXPLAIN (FORMAT JSON)` by field name, or compared as `EXPLAIN (COSTS OFF)` text. That assertion fails on exactly one event, the plan changing shape, which is the regression.

Every number in a plan moves on its own, and a test that touches one is flaky. The `cost=` figures are estimates in arbitrary units that shift with table size, statistics, settings and version; `rows=` is the planner's guess at a count, not the count; and the actual time and `Buffers` from `EXPLAIN (ANALYZE)` swing with load and cache, worst on the busy CI machine where it matters. Assert on the shape, which is stable, and on nothing that carries a number.

The plan is a function of the planner's inputs, so make those inputs deterministic. Seed enough data that the plan under test is the production plan, because a tiny table takes a `Seq Scan` the full table would not. Run `ANALYZE` so the statistics are current, and pin the planner settings the plan depends on, because a single `enable_indexscan = off` flips the plan with the data unchanged. With the inputs fixed, the only variable left is the one the test means to watch.

## Practical tasks

```task
id: pr-t1
title: "Catch a regression by its plan shape"
folder: /home/learner/lab/pr-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pr-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6471
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/pr-t1'
  fsync = off
  cluster_name = 'prl-1'
  max_parallel_workers_per_gather = 0
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6471 -U learner app
  psql -h 127.0.0.1 -p 6471 -U learner -w -d app -q -c "create table events(id int primary key, key int not null, cat int not null, body text not null); insert into events select g, g, g%10, 'b'||g from generate_series(1,5000) g; create unique index events_key_idx on events(key); create index events_cat_idx on events(cat); create table tiny(id int primary key, key int not null, body text not null); insert into tiny select g, g, 'b'||g from generate_series(1,5) g; create unique index tiny_key_idx on tiny(key); analyze events; analyze tiny"
  cp /var/tmp/pr.py $W/pr.py
  echo "setup done"
goal: |
  A cluster is running on port 6471 with a database `app` holding a table `events` of 5000 rows with a unique index on `key` and an index on `cat`, plus a 5-row `tiny`, logging every statement, and `pr.py` is already written and reads the port from `CPORT`. Show that a keyed lookup uses the index, what EXPLAIN prints, how dropping the index changes the plan's shape, and how a test reads that shape from JSON.
  baseline.txt: the lab, and a keyed lookup that uses the index.
  explain.txt: EXPLAIN printing an Index Scan for the lookup and a Seq Scan for the full table.
  regression.txt: the same lookup becoming a Seq Scan once its index is dropped.
  json.txt: the plan's Node Type and Index Name read from EXPLAIN (FORMAT JSON).
hints:
  - 'Set CPORT to 6471 so pr.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are baseline for baseline.txt, explain for explain.txt, regression for regression.txt, json for json.txt.'
  - 'A performance regression leaves the rows correct and changes the plan, so you assert on the plan.'
  - 'EXPLAIN shows the chosen plan without running the query; the top node is the plan''s shape.'
  - 'EXPLAIN (FORMAT JSON) gives each node named fields a test can read, like Node Type and Index Name.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pr-t1
  W=/home/learner/lab/pr-t1
  export CPORT=6471
  echo "=== the lab, and what a regression is" > $W/baseline.txt
  python3 pr.py baseline >> $W/baseline.txt
  echo "=== EXPLAIN shows the plan" > $W/explain.txt
  python3 pr.py explain >> $W/explain.txt
  echo "=== a regression is a plan that changed shape" > $W/regression.txt
  python3 pr.py regression >> $W/regression.txt
  echo "=== asserting on the plan from JSON" > $W/json.txt
  python3 pr.py json >> $W/json.txt
  cd $W
  for F in baseline.txt explain.txt regression.txt json.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' baseline.txt explain.txt regression.txt json.txt
  ls -1 baseline.txt explain.txt regression.txt json.txt
checks:
  - name: "the lab, and what a regression is"
    run: cd /home/learner/lab/pr-t1 && test -s baseline.txt && cat baseline.txt
    expect: |
      === the lab, and what a regression is
      ########## baseline
      the lab: a table events with 5000 rows and a unique index events_key_idx on key
        rows in events: 5000
        explain (costs off) select * from events where key = 42:
          Index Scan using events_key_idx on events
            Index Cond: (key = 42)
      the keyed lookup uses the index; a performance regression is when it stops and scans the whole table
  - name: "EXPLAIN shows the plan"
    run: cd /home/learner/lab/pr-t1 && test -s explain.txt && cat explain.txt
    expect: |
      === EXPLAIN shows the plan
      ########## explain
      EXPLAIN prints the plan the planner chose, without running the query:
        a keyed lookup -> explain (costs off) select * from events where key = 42:
          Index Scan using events_key_idx on events
            Index Cond: (key = 42)
        a full scan    -> explain (costs off) select * from events:
          Seq Scan on events
      the top line is the plan's shape: an Index Scan that uses the index, or a Seq Scan that reads every row
  - name: "a regression is a plan that changed shape"
    run: cd /home/learner/lab/pr-t1 && test -s regression.txt && cat regression.txt
    expect: |
      === a regression is a plan that changed shape
      ########## regression
      a regression is a plan that changed shape; here the same lookup loses its index:
        with the index, select * from ev where key = 42:
          Index Scan using ev_key_idx on ev
            Index Cond: (key = 42)
        after the index is dropped, the same query:
          Seq Scan on ev
            Filter: (key = 42)
      same query, same rows; the plan went from Index Scan to Seq Scan because the index is gone -- that is the regression a test should catch
  - name: "asserting on the plan from JSON"
    run: cd /home/learner/lab/pr-t1 && test -s json.txt && cat json.txt
    expect: |
      === asserting on the plan from JSON
      ########## json
      text is for people; explain (format json) returns a structure a test can walk:
        plan['Node Type'] : Index Scan
        plan['Index Name']: events_key_idx
        plan['Relation Name']: events
      a test asserts Node Type == 'Index Scan' and Index Name == 'events_key_idx', reading named fields instead of grepping the human text
```

```task
id: pr-t2
title: "The numbers a plan test must not touch"
folder: /home/learner/lab/pr-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pr-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6472
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/pr-t2'
  fsync = off
  cluster_name = 'prl-2'
  max_parallel_workers_per_gather = 0
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6472 -U learner app
  psql -h 127.0.0.1 -p 6472 -U learner -w -d app -q -c "create table events(id int primary key, key int not null, cat int not null, body text not null); insert into events select g, g, g%10, 'b'||g from generate_series(1,5000) g; create unique index events_key_idx on events(key); create index events_cat_idx on events(cat); create table tiny(id int primary key, key int not null, body text not null); insert into tiny select g, g, 'b'||g from generate_series(1,5) g; create unique index tiny_key_idx on tiny(key); analyze events; analyze tiny"
  cp /var/tmp/pr.py $W/pr.py
  echo "setup done"
goal: |
  A cluster is running on port 6472 with a database `app` holding `events` and `tiny` as above, logging every statement, and `pr.py` reads the port from `CPORT`. Show the numbers in a plan that move on their own -- the cost estimate, the rows estimate, the actual time and buffers -- and how data volume changes the plan.
  costsoff.txt: COSTS OFF removing the cost estimates a plan comparison must not depend on.
  rowest.txt: the rows= value shown to be an estimate from statistics, not a count.
  analyze.txt: EXPLAIN ANALYZE's actual time and buffers, and the reproducible form that drops them.
  datavolume.txt: the planner choosing a Seq Scan on a tiny table and an Index Scan on the full one.
hints:
  - 'Set CPORT to 6472 so pr.py reaches this task cluster.'
  - 'The subcommands are costsoff for costsoff.txt, rowest for rowest.txt, analyze for analyze.txt, datavolume for datavolume.txt.'
  - 'The cost= numbers are planner estimates in arbitrary units; COSTS OFF removes them for comparison.'
  - 'The rows= on a node is an estimate from statistics, not the real count; assert on the node type instead.'
  - 'EXPLAIN ANALYZE''s actual time and buffers vary every run; turn timing, summary and buffers off to compare shapes.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pr-t2
  W=/home/learner/lab/pr-t2
  export CPORT=6472
  echo "=== COSTS OFF removes the numbers that move" > $W/costsoff.txt
  python3 pr.py costsoff >> $W/costsoff.txt
  echo "=== the row count is an estimate" > $W/rowest.txt
  python3 pr.py rowest >> $W/rowest.txt
  echo "=== EXPLAIN ANALYZE, and the numbers that move most" > $W/analyze.txt
  python3 pr.py analyze >> $W/analyze.txt
  echo "=== the plan depends on the data volume" > $W/datavolume.txt
  python3 pr.py datavolume >> $W/datavolume.txt
  cd $W
  for F in costsoff.txt rowest.txt analyze.txt datavolume.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' costsoff.txt rowest.txt analyze.txt datavolume.txt
  ls -1 costsoff.txt rowest.txt analyze.txt datavolume.txt
checks:
  - name: "COSTS OFF removes the numbers that move"
    run: cd /home/learner/lab/pr-t2 && test -s costsoff.txt && cat costsoff.txt
    expect: |
      === COSTS OFF removes the numbers that move
      ########## costsoff
      plain EXPLAIN adds a cost estimate to every node; COSTS OFF removes it:
        the costed plan's top node carries a Total Cost field: True
        the costed plan's top node carries a Plan Rows estimate: True
        explain (costs off) select * from events where key = 42:
          Index Scan using events_key_idx on events
            Index Cond: (key = 42)
      the cost is a planner estimate in arbitrary units that moves with table size, statistics and settings; COSTS OFF is the form made for comparing plans, so a test greps no number
  - name: "the row count is an estimate"
    run: cd /home/learner/lab/pr-t2 && test -s rowest.txt && cat rowest.txt
    expect: |
      === the row count is an estimate
      ########## rowest
      the rows= in a plan is an estimate from statistics, not the real count:
        rows actually matching cat = 3: 500
        the plan's top Node Type: Bitmap Heap Scan
        the plan carries a Plan Rows field (an estimate of that count): True
      Plan Rows is the planner's guess at the count, not the count; it drifts as the statistics are resampled, so a test asserts on the Node Type, never on rows=
  - name: "EXPLAIN ANALYZE, and the numbers that move most"
    run: cd /home/learner/lab/pr-t2 && test -s analyze.txt && cat analyze.txt
    expect: |
      === EXPLAIN ANALYZE, and the numbers that move most
      ########## analyze
      EXPLAIN ANALYZE runs the query and reports the run-dependent numbers:
        the plan carries an 'Actual Total Time' (varies every run): True
        the text form adds a Buffers line (varies with cache warmth): True
        the reproducible form, (analyze, costs off, timing off, summary off, buffers off):
          Index Scan using events_key_idx on events (actual rows=1.00 loops=1)
            Index Cond: (key = 42)
            Index Searches: 1
      the actual time and the buffer counts are the flakiest things in a plan; a test that asserts on them fails on a loaded machine with the right plan, so strip them and assert on the shape
  - name: "the plan depends on the data volume"
    run: cd /home/learner/lab/pr-t2 && test -s datavolume.txt && cat datavolume.txt
    expect: |
      === the plan depends on the data volume
      ########## datavolume
      the planner's choice depends on how much data there is:
        tiny has 5 rows -> select * from tiny where key = 3:
          Seq Scan on tiny
            Filter: (key = 3)
        events has 5000 rows -> select * from events where key = 42:
          Index Scan using events_key_idx on events
            Index Cond: (key = 42)
      on the tiny table a Seq Scan is cheaper than the index, so the planner picks it; a plan test seeded with a handful of rows asserts the wrong plan, so seed production-like volume
```

```task
id: pr-t3
title: "Pin the plan, and other shapes"
folder: /home/learner/lab/pr-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pr-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6473
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/pr-t3'
  fsync = off
  cluster_name = 'prl-3'
  max_parallel_workers_per_gather = 0
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6473 -U learner app
  psql -h 127.0.0.1 -p 6473 -U learner -w -d app -q -c "create table events(id int primary key, key int not null, cat int not null, body text not null); insert into events select g, g, g%10, 'b'||g from generate_series(1,5000) g; create unique index events_key_idx on events(key); create index events_cat_idx on events(cat); create table tiny(id int primary key, key int not null, body text not null); insert into tiny select g, g, 'b'||g from generate_series(1,5) g; create unique index tiny_key_idx on tiny(key); analyze events; analyze tiny"
  cp /var/tmp/pr.py $W/pr.py
  echo "setup done"
goal: |
  A cluster is running on port 6473 with a database `app` holding `events` and `tiny` as above, logging every statement, and `pr.py` reads the port from `CPORT`. Show that settings change the plan, two more plan shapes a test can assert on, and the rule.
  settings.txt: a single planner setting flipping an Index Scan to a Seq Scan with the data unchanged.
  indexonly.txt: an Index Only Scan, the shape when the index covers the query.
  bitmap.txt: a Bitmap Heap Scan, the shape when a lookup matches many rows.
  rule.txt: the rule, what to assert on and how to keep the plan deterministic.
hints:
  - 'Set CPORT to 6473 so pr.py reaches this task cluster.'
  - 'The subcommands are settings for settings.txt, indexonly for indexonly.txt, bitmap for bitmap.txt, rule for rule.txt.'
  - 'The plan is a function of the session''s planner settings; enable_indexscan off flips it with the data unchanged.'
  - 'An Index Only Scan answers the query from the index alone; a Bitmap Heap Scan appears when many rows match.'
  - 'Seed production-like data, run ANALYZE, and pin the settings so only the query''s plan can vary.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pr-t3
  W=/home/learner/lab/pr-t3
  export CPORT=6473
  echo "=== settings change the plan" > $W/settings.txt
  python3 pr.py settings >> $W/settings.txt
  echo "=== an index-only scan is another shape" > $W/indexonly.txt
  python3 pr.py indexonly >> $W/indexonly.txt
  echo "=== a bitmap heap scan is another shape" > $W/bitmap.txt
  python3 pr.py bitmap >> $W/bitmap.txt
  echo "=== the rule" > $W/rule.txt
  python3 pr.py rule >> $W/rule.txt
  cd $W
  for F in settings.txt indexonly.txt bitmap.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' settings.txt indexonly.txt bitmap.txt rule.txt
  ls -1 settings.txt indexonly.txt bitmap.txt rule.txt
checks:
  - name: "settings change the plan"
    run: cd /home/learner/lab/pr-t3 && test -s settings.txt && cat settings.txt
    expect: |
      === settings change the plan
      ########## settings
      planner settings change the plan out from under the test:
        default settings -> select * from events where key = 42:
          Index Scan using events_key_idx on events
            Index Cond: (key = 42)
        with enable_indexscan, enable_bitmapscan, enable_indexonlyscan set off:
          Seq Scan on events
            Filter: (key = 42)
      same query, same rows, same statistics; the plan is a function of the session's settings, so a plan test pins the settings it depends on and runs ANALYZE so the statistics are current
  - name: "an index-only scan is another shape"
    run: cd /home/learner/lab/pr-t3 && test -s indexonly.txt && cat indexonly.txt
    expect: |
      === an index-only scan is another shape
      ########## indexonly
      when the index covers the query, the plan never touches the heap:
        explain (costs off) select key from events where key = 42:
          Index Only Scan using events_key_idx on events
            Index Cond: (key = 42)
        Node Type: Index Only Scan
      an Index Only Scan answers the query from the index alone; it is a distinct shape a test can assert on
  - name: "a bitmap heap scan is another shape"
    run: cd /home/learner/lab/pr-t3 && test -s bitmap.txt && cat bitmap.txt
    expect: |
      === a bitmap heap scan is another shape
      ########## bitmap
      a lookup that matches many rows builds a bitmap, then visits the heap:
        explain (costs off) select * from events where cat = 3:
          Bitmap Heap Scan on events
            Recheck Cond: (cat = 3)
            ->  Bitmap Index Scan on events_cat_idx
                  Index Cond: (cat = 3)
        top Node Type  : Bitmap Heap Scan
        child Node Type: Bitmap Index Scan on events_cat_idx
      cat = 3 matches 500 rows, too many for a plain Index Scan to win; the test asserts the shape it expects, a Bitmap Heap Scan here, not an Index Scan
  - name: "the rule"
    run: cd /home/learner/lab/pr-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      to catch a performance regression in a test:
        assert on the plan's structure -- the Node Type, and that the expected index is used
        read it from explain (format json), or compare explain (costs off) text
        never assert on a cost, a rows= estimate, an actual time or a buffer count: those move
        seed enough data that the plan under test is the plan in production
        run ANALYZE so the statistics are current, and pin the planner settings the plan depends on
      the test then fails exactly when the plan changed shape, which is the regression, and not when the machine was slow or the estimates drifted
```
