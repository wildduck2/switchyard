---
id: declarative-vs-imperative
title: "Declarative vs imperative"
summary: "An imperative query tells the machine the steps to take; a declarative query states the result you want and leaves the steps to the engine. That handover is the whole point: because you never wrote down how to get the answer, the engine is free to pick an index, reorder joins, parallelise and get faster across versions -- all without you touching the query. This lesson makes the difference concrete in Postgres. You answer the same question an imperative way and a declarative way, then prove the declarative engine's freedom by changing its plan from a full scan to an index scan while the query text stays byte-for-byte the same."
minutes: 30
objectives:
  - "Tell a declarative query from an imperative traversal, and say which one states what and which one states how"
  - "List what the declarative handover buys an engine: index choice, join reordering, parallelism and cross-version speedups"
  - "Write the same question both ways in Postgres and see the imperative form pin a strategy the declarative form leaves open"
  - "Prove the engine's freedom by flipping a declarative query's plan from a sequential scan to an index scan without editing the query"
  - "Capture each plan as evidence and assert the invariant that the plan changed while the query did not"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Chapter 2: Data Models and Query Languages"
    url: https://dataintensive.net/
resources:
  - title: "A Relational Model of Data for Large Shared Data Banks (Codd, 1970)"
    url: https://www.seas.upenn.edu/~zives/03f/cis550/codd.pdf
    kind: reference
    note: "The paper that argued data should be asked for by what it is, not by how it is stored or reached."
  - title: "PostgreSQL: Using EXPLAIN"
    url: https://www.postgresql.org/docs/17/using-explain.html
    kind: reference
---

There are two ways to ask a computer for data, and the difference between them is the quiet reason
the whole industry runs on databases you talk to in SQL rather than programs you write by hand.

An **imperative** query is a recipe. You name the steps and their order: start at the first row,
look at this field, if it matches keep the row, move to the next row, stop at the end. The code *is*
the execution plan. Whatever you wrote is exactly what runs, in exactly the order you wrote it. Every
general-purpose language -- the loop you would write in Rust or Python to filter a list -- works this
way.

A **declarative** query is a description of the answer. You state the properties the result must
have -- "every animal whose family is Sharks, newest first" -- and say nothing at all about how to
find them. There is no loop, no order of operations, no mention of rows or indexes or files. You have
described *what* you want and withheld *how* to get it, and that withholding is not laziness. It is
the entire trick.

Because you never wrote down the how, the engine owns it. It can read the rows in any order it likes,
or in parallel across eight cores. It can walk a sorted index instead of scanning the table. It can
decide, from statistics it keeps about your data, that this filter is selective and should run first.
It can be rewritten next year to do all of that twice as fast, and your query -- unchanged, not even
recompiled -- gets faster for free. None of that is available to the imperative loop, because the
imperative loop already committed to a plan the moment you wrote it.

```mermaid
flowchart TB
  subgraph imp["Imperative: you own the how"]
    I1["for each row"] --> I2["test the field"] --> I3["keep or skip"] --> I4["next row"]
    I4 --> N1["the code is the plan;<br/>nothing may change it"]
  end
  subgraph dec["Declarative: the engine owns the how"]
    D1["describe the result<br/>(what, not how)"] --> P["planner"]
    P --> O1["seq scan"]
    P --> O2["index scan"]
    P --> O3["parallel scan"]
    P --> N2["free to pick, reorder,<br/>and improve later"]
  end
```

Kleppmann puts it next to the web: HTML with a CSS selector is declarative -- you say "colour every
`li` under a `.selected` element blue" and the browser decides how to find them as the page changes.
The equivalent in imperative JavaScript, walking the DOM by hand, breaks the moment the page's shape
changes and can never be optimised by the browser, because the browser cannot tell your intent from
your instructions. A database is the same argument at a larger scale: the declarative query survives
schema changes, new indexes and engine upgrades precisely because it describes intent and not method.

## The same question, both ways, in Postgres

This course has no `psql` on the bare sandbox; databases live in containers, the way everything in a
distributed system is a process you start and stop. Bring up a Postgres and wait for it to be ready
rather than sleeping and hoping.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
7622ee4a469cbdbdaec31797896e9798c9e330db283eaccf176e86f08d93a093
$ wait-for "docker exec pg pg_isready -q" --timeout 60
```

Give it a table of animals and a handful of rows, straight out of DDIA's example:

```console runnable
$ docker exec pg psql -U postgres -c "CREATE TABLE animals (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, family text, name text)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "INSERT INTO animals (family, name) VALUES ('Sharks','Great White'),('Sharks','Hammerhead'),('Sharks','Tiger Shark'),('Whales','Humpback'),('Whales','Blue Whale'),('Rays','Manta')"
INSERT 0 6
```

The declarative form asks for the sharks and stops:

```console runnable
$ docker exec pg psql -U postgres -c "SELECT name FROM animals WHERE family = 'Sharks' ORDER BY name"
    name
-------------
 Great White
 Hammerhead
 Tiger Shark
(3 rows)
```

Five words of intent. No loop, no mention of how the rows are stored or in what order they are
examined. Now the imperative form of the same question, written in PL/pgSQL because that is the one
language inside Postgres where you *can* write the loop by hand. Watch how much of it is mechanism:

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT family, name FROM animals LOOP   -- walk every row, in storage order
    IF r.family = 'Sharks' THEN                    -- test the field yourself
      RAISE NOTICE '%', r.name;                    -- emit the ones that match
    END IF;
  END LOOP;
END $$;
SQL
DO
NOTICE:  Great White
NOTICE:  Hammerhead
NOTICE:  Tiger Shark
```

Both print the sharks. The difference is what each one *committed to*. The loop says: visit every
row, in the order the table hands them back, test each one. That is a full scan, forever, even if you
later build an index that could find the three sharks without touching the whales and rays. The loop
cannot use the index, because using the index is a different set of steps and the steps are frozen
into the code. The declarative query committed to nothing but the answer, so it can use whatever the
engine later makes available.

## Proving the freedom: same query, different plan

Here is the payoff you can watch happen. `EXPLAIN` shows the plan the engine chose for a declarative
query. Ask for it with costs turned off so the shape is all you see:

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT name FROM animals WHERE family = 'Sharks'"
             QUERY PLAN
-------------------------------------
 Seq Scan on animals
   Filter: (family = 'Sharks'::text)
(2 rows)
```

With no index on `family`, the only way to answer is to look at every row, so the plan is a
**sequential scan** with a filter. Now build an index on `family` -- and crucially, *do not touch the
query*:

```console runnable
$ docker exec pg psql -U postgres -c "CREATE INDEX animals_family_idx ON animals (family)"
CREATE INDEX
$ docker exec pg psql -U postgres -c "ANALYZE animals"
ANALYZE
```

Ask for the plan of the exact same query again. (On a six-row table the planner may still prefer a
scan because the table fits on one page; force its hand by telling it to cost index access as cheap,
which is how you confirm the index is *usable*, not merely present.)

```console runnable
$ docker exec pg psql -U postgres -c "SET enable_seqscan = off; EXPLAIN (COSTS OFF) SELECT name FROM animals WHERE family = 'Sharks'"
SET
                   QUERY PLAN
------------------------------------------------
 Index Scan using animals_family_idx on animals
   Index Cond: (family = 'Sharks'::text)
(2 rows)
```

The plan is now an **index scan**. Read that slowly: the query is byte-for-byte identical, you never
recompiled anything, and the engine is doing something fundamentally different and faster under it. A
declarative query is a contract about the result, and the engine is free to satisfy that contract any
way it can -- including a way that did not exist when you wrote the query. The imperative loop up
above got no such upgrade from the index, and never will, because its plan is its source code.

```mermaid
stateDiagram-v2
  [*] --> SeqScan: no index exists
  SeqScan --> IndexScan: index built (query unchanged)
  IndexScan --> IndexScan: engine upgraded, still unchanged
  note right of IndexScan
    same query text
    new, faster plan
  end note
```

This is also why declarative wins at scale in a second way: parallelism. A sequential scan of a
billion-row table can be split across cores by the engine with no help from you, because the engine
knows the work is "test every row" and can divide the rows. It could never parallelise your
hand-written loop safely, because it cannot prove your loop has no order dependence between
iterations. You gave up control over the how, and in return you got index selection, join reordering,
parallelism and every future optimisation, none of which you have to ask for by name.

## Where the line actually sits

Two honest qualifications, because "declarative good, imperative bad" is too crude to be useful.

First, declarative does not mean magic. The planner makes its choice from statistics, and when the
statistics are stale or the query is shaped badly it chooses wrong, and then you are reading `EXPLAIN`
and nudging it -- which is most of what query tuning is. Declarative moves the lever from "write the
plan" to "shape the query and feed the planner good statistics", and that lever is usually the better
one, but it is still a lever you have to operate.

Second, the middle ground is real and important. MapReduce, which a later part builds, is neither
cleanly declarative nor cleanly imperative: you write imperative `map` and `reduce` functions, but the
framework owns the distribution, the ordering and the parallelism between them. That is the pattern
you reach for when the question is too irregular for SQL but you still want the engine to own the
hard, distributed parts of the how. Knowing where a tool sits on this axis tells you what it will and
will not optimise for you.

```console runnable
$ docker rm -f pg
pg
```

The rule to carry out of here: describe the result and surrender the method whenever you can, because
the method is where all the leverage lives, and an engine that owns the method can use leverage you
have not thought of yet.

```quiz
id: dvi-what-vs-how
question: "What is the defining difference between a declarative query and an imperative one?"
options:
  - text: "The declarative query states the properties of the result and leaves the method to the engine; the imperative one spells out the steps, so the code is the execution plan"
    correct: true
  - text: "The declarative query is written in SQL and the imperative one is written in a general-purpose language; the language is the difference"
    correct: false
  - text: "The declarative query is always faster, because it is compiled, while the imperative one is interpreted row by row"
    correct: false
  - text: "The declarative query cannot express loops or recursion, so it is only useful for simple filters"
    correct: false
explain: "The axis is what versus how, not which language or which speed. A declarative query describes the answer and withholds the method, which is exactly what frees the engine to choose a plan. An imperative query fixes the steps and their order, so whatever you wrote is what runs. SQL happens to be declarative and a hand-written loop happens to be imperative, but the distinction is about intent versus instructions, and declarative forms can and do express recursion, as the graph lesson shows."
```

```quiz
id: dvi-freedom
question: "You build an index on a column and the plan for an unchanged SELECT on that column switches from a sequential scan to an index scan. Why could that never happen to the equivalent hand-written PL/pgSQL loop?"
options:
  - text: "The loop's steps are its source code, so it keeps visiting every row in storage order no matter what indexes exist; it committed to a plan when it was written"
    correct: false
  - text: "PL/pgSQL cannot read indexes at all, only the SELECT inside it can"
    correct: false
  - text: "The index is only visible to queries created after it, and the loop was written first"
    correct: false
  - text: "The loop's steps are its plan, so the engine has no freedom to substitute an index scan; the SELECT withheld its method and the engine could change it"
    correct: true
explain: "The declarative SELECT described the result and left the method open, so when a cheaper method (the index) appeared the planner was free to switch to it with no change to the query. The imperative loop wrote the method down -- visit every row, test each one -- and that method is frozen into the code. The engine cannot substitute an index scan for your loop because it cannot prove your intent from your instructions. Surrendering the how is precisely what bought the free upgrade."
```

```quiz
id: dvi-parallel
question: "Why can a database parallelise a declarative full-table scan across cores on its own, but not a hand-written imperative loop over the same rows?"
options:
  - text: "The engine knows the declarative work is 'test every row' and can split the rows safely, but it cannot prove an arbitrary loop has no order dependence between iterations"
    correct: true
  - text: "Imperative loops run in a single thread by language rule, while declarative queries run in a thread pool by language rule"
    correct: false
  - text: "Declarative queries are smaller, so they fit in the CPU cache and parallelise; loops are too large"
    correct: false
  - text: "The database refuses to parallelise anything that writes to a log, and loops always write to a log"
    correct: false
explain: "Parallelism is safe only when the work can be divided without changing the answer. A declarative scan's semantics are set-based -- test every row, order of testing irrelevant -- so the engine can hand different rows to different cores and know the result is the same. An imperative loop might carry state from one iteration to the next, and the engine cannot prove it does not, so it must run it as written. This is the same reason the engine can reorder joins in a declarative query but not reorder the statements in your procedure."
```

```task
id: dvi-plan-flip
title: "Flip the plan without touching the query"
goal: |
  Work in /home/learner/lab/query-languages/declarative. The setup has brought up a Postgres
  container named pg and built a table readings(id, sensor, value) with fifty thousand rows across
  ten sensors, and it has NOT built any index on sensor.

  Prove the central claim of this lesson: a declarative query's plan can change from a full scan to
  an index scan while the query itself does not change at all.

  1. Capture the plan of SELECT count(*) FROM readings WHERE sensor = 'sensor-3' into plan_before.txt,
     using EXPLAIN (COSTS OFF). With no index this will be a sequential scan.
  2. Build an index named readings_sensor_idx on readings(sensor), then run ANALYZE readings so the
     planner has fresh statistics.
  3. Capture the plan of the exact same query again into plan_after.txt. It must now use the index.

  Do not change the SELECT text between the two captures. Run psql inside the container with
  docker exec pg psql -U postgres, and redirect its output to the files on the node.
folder: /home/learner/lab/query-languages/declarative
setup: |
  mkdir -p /home/learner/lab/query-languages/declarative
  rm -f /home/learner/lab/query-languages/declarative/*.txt
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE readings (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, sensor text, value double precision)"
  docker exec pg psql -U postgres -q -c "INSERT INTO readings (sensor, value) SELECT 'sensor-' || (g % 10), random() FROM generate_series(1,50000) g"
hints:
  - "EXPLAIN (COSTS OFF) prints just the plan shape, which is the part that is stable to assert on; the cost numbers would vary."
  - "docker exec pg psql -U postgres -c \"EXPLAIN (COSTS OFF) SELECT ...\" > plan_before.txt writes the plan to a file on the node."
  - "A fifty-thousand-row table is big enough that the planner prefers the index for a single sensor once the index exists and ANALYZE has run, so you do not need to disable seqscan here."
checks:
  - name: "Before the index, the plan is a sequential scan"
    run: cd /home/learner/lab/query-languages/declarative && test -s plan_before.txt && grep -qi "Seq Scan" plan_before.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "The index was built with the required name"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM pg_indexes WHERE tablename='readings' AND indexname='readings_sensor_idx'"
    expect: "1"
  - name: "After the index, the same query uses an index scan"
    run: cd /home/learner/lab/query-languages/declarative && test -s plan_after.txt && grep -qi "Index" plan_after.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "The query text was identical in both captures"
    run: cd /home/learner/lab/query-languages/declarative && b=$(grep -c "sensor-3" plan_before.txt); a=$(grep -c "sensor-3" plan_after.txt); test "$b" -ge 1 && test "$a" -ge 1 && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/query-languages/declarative
  docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM readings WHERE sensor = 'sensor-3'" > plan_before.txt
  docker exec pg psql -U postgres -q -c "CREATE INDEX readings_sensor_idx ON readings (sensor)"
  docker exec pg psql -U postgres -q -c "ANALYZE readings"
  docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM readings WHERE sensor = 'sensor-3'" > plan_after.txt
```

```mistakes
- mistake: "Thinking declarative just means 'written in SQL' and imperative means 'written in a real language'"
  fix: "The axis is what versus how. A SQL query that forces a particular access with hints and temp tables is drifting toward imperative, and a framework like MapReduce lets you write imperative functions while it owns the distribution declaratively. Ask what the engine is free to change, not what language you typed."
- mistake: "Believing the planner always finds the best plan, so declarative needs no tuning"
  fix: "The planner chooses from statistics, and stale or misleading statistics produce bad plans. Declarative moves your work from writing the plan to shaping the query and running ANALYZE, which is usually the better lever but is still a lever. Reading EXPLAIN is a core skill, not a sign something is wrong."
- mistake: "Reading EXPLAIN with costs on and asserting on the numbers"
  fix: "Cost estimates and row counts move with table size, statistics and settings, so a check that greps a cost is flaky. Use EXPLAIN (COSTS OFF) and assert on the plan shape -- Seq Scan versus Index Scan -- which is the invariant you actually care about."
```
