---
id: materialized-and-not-materialized
title: "MATERIALIZED and NOT MATERIALIZED"
summary: "The two keywords that override the planner's folding decision: MATERIALIZED as a fence that stops a filter being pushed into a CTE, NOT MATERIALIZED forcing a multiply-referenced CTE to be folded and letting each use get its own plan, the cases where the keyword is ignored, the Storage line that says where the stored rows went, the optimization a fence hides, and the measurement that decides which one you want."
minutes: 25
objectives:
  - Force a CTE to be computed separately with MATERIALIZED
  - Force a multiply-referenced CTE to be folded with NOT MATERIALIZED
  - Read the CTE, CTE Scan and Storage lines a materialized CTE produces
  - Name the three conditions under which NOT MATERIALIZED is ignored
  - Show a plan improvement that a fence prevents
  - Measure a correlated reference, where folding re-runs the step per outer row
  - Decide between the two from loop counts rather than from habit
sources:
  - title: "PostgreSQL WITH queries"
    url: https://www.postgresql.org/docs/18/queries-with.html
  - title: "PostgreSQL resource consumption settings"
    url: https://www.postgresql.org/docs/18/runtime-config-resource.html
resources:
  - title: "PostgreSQL using EXPLAIN"
    url: https://www.postgresql.org/docs/18/using-explain.html
    kind: guide
---

The previous lesson ended on the rule: a CTE that is non-recursive, side-effect-free and referenced
exactly once is folded into its parent query, and anything else is computed separately. Both halves
of that rule can be overridden by hand, with `MATERIALIZED` and `NOT MATERIALIZED` written between
the CTE's name and its parenthesis.

They are not stylistic. Each changes the plan, sometimes by a factor of two hundred, and neither
changes the answer. This lesson measures both directions, shows the two cases where the keyword is
quietly ignored, and ends with the question to ask before reaching for either.

## Twenty thousand events

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS event CASCADE" \
  -c "CREATE TABLE event (id int PRIMARY KEY, kind text, payload text)" \
  -c "INSERT INTO event SELECT g, 'k' || (g % 200), repeat('x', 20) FROM generate_series(1, 20000) g" \
  -c "CREATE INDEX event_kind_idx ON event (kind)"
$ psql -q -c "VACUUM ANALYZE event"
$ psql -tA -F '|' -c "select count(*), count(distinct kind) from event"
20000|200
```

Two hundred kinds, a hundred rows each, an index on `kind`, and a vacuum so that index-only scans
can actually be index-only.

## MATERIALIZED builds a fence

The query below names the whole table as a step and then filters it. Left alone, the single
reference is folded and the filter lands on the index:

```console runnable
$ psql -tAq -c "explain (costs off) with all_events as (select * from event) select count(*) from all_events where kind = 'k7'"
Aggregate
  ->  Index Only Scan using event_kind_idx on event
        Index Cond: (kind = 'k7'::text)
```

One keyword, and the same statement reads the whole table:

```console runnable
$ psql -tAq -c "explain (costs off) with all_events as materialized (select * from event) select count(*) from all_events where kind = 'k7'"
Aggregate
  CTE all_events
    ->  Seq Scan on event
  ->  CTE Scan on all_events
        Filter: (kind = 'k7'::text)
```

`MATERIALIZED` says: compute this exactly as written, store the result, and read it back. The outer
`WHERE` can no longer move inside — the index is unusable, because by the time the filter runs the
rows are in a tuplestore rather than in a table. With `ANALYZE` the difference is in rows rather
than in node names:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with all_events as (select * from event) select count(*) from all_events where kind = 'k7'"
Aggregate (actual rows=1.00 loops=1)
  ->  Index Only Scan using event_kind_idx on event (actual rows=100.00 loops=1)
        Index Cond: (kind = 'k7'::text)
        Heap Fetches: 0
        Index Searches: 1
```

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with all_events as materialized (select * from event) select count(*) from all_events where kind = 'k7'"
Aggregate (actual rows=1.00 loops=1)
  CTE all_events
    ->  Seq Scan on event (actual rows=20000.00 loops=1)
  ->  CTE Scan on all_events (actual rows=100.00 loops=1)
        Filter: (kind = 'k7'::text)
        Rows Removed by Filter: 19900
        Storage: Memory  Maximum Storage: 1350kB
```

A hundred rows read against twenty thousand, and 1350 kilobytes of memory spent storing rows that
are then thrown away. The two statements return the same number:

```console runnable
$ psql -tA -F '|' -c "with all_events as (select * from event) select count(*) from all_events where kind = 'k7'"
100
$ psql -tA -F '|' -c "with all_events as materialized (select * from event) select count(*) from all_events where kind = 'k7'"
100
```

That is the shape to recognise: a CTE that selects everything, a filter on the outside, and a
keyword that forbids them meeting. Before Postgres 12 this was not a keyword — it was simply what a
CTE did, and the fix was to move the condition inside by hand.

## Where the stored rows go

`Storage: Memory` means the tuplestore fitted in `work_mem`. Lower `work_mem` and the same CTE
spills:

```console runnable
$ psql -tAq -c "set work_mem = '64kB'; explain (analyze, timing off, summary off, costs off, buffers off) with all_events as materialized (select * from event) select count(*) from all_events where kind = 'k7'"
Aggregate (actual rows=1.00 loops=1)
  CTE all_events
    ->  Seq Scan on event (actual rows=20000.00 loops=1)
  ->  CTE Scan on all_events (actual rows=100.00 loops=1)
        Filter: (kind = 'k7'::text)
        Rows Removed by Filter: 19900
        Storage: Disk  Maximum Storage: 768kB
```

`Storage: Disk`, and a smaller number, because the on-disk representation is packed more tightly
than the in-memory one. The `SET` lasts for the session, which here is the one `psql` call. On a
real workload `Storage: Disk` on a materialized CTE is a signal: either the step is holding more
rows than it needs to, or `work_mem` is too small for the query.

## NOT MATERIALIZED folds anyway

The other direction. A CTE referenced twice is stored by default, computed once with one plan that
has to serve both readers:

```console runnable
$ psql -tAq -c "explain (costs off) with k as (select * from event where kind = 'k7') select (select count(*) from k) as n, (select max(id) from k) as top"
Result
  CTE k
    ->  Bitmap Heap Scan on event
          Recheck Cond: (kind = 'k7'::text)
          ->  Bitmap Index Scan on event_kind_idx
                Index Cond: (kind = 'k7'::text)
  InitPlan 2
    ->  Aggregate
          ->  CTE Scan on k
  InitPlan 3
    ->  Aggregate
          ->  CTE Scan on k k_1
```

`NOT MATERIALIZED` computes it twice instead, and each copy is planned for what that reader
actually needs:

```console runnable
$ psql -tAq -c "explain (costs off) with k as not materialized (select * from event where kind = 'k7') select (select count(*) from k) as n, (select max(id) from k) as top"
Result
  InitPlan 1
    ->  Aggregate
          ->  Index Only Scan using event_kind_idx on event
                Index Cond: (kind = 'k7'::text)
  InitPlan 3
    ->  Result
          InitPlan 2
            ->  Limit
                  ->  Index Scan Backward using event_pkey on event event_1
                        Filter: (kind = 'k7'::text)
```

No `CTE` node, and two quite different plans. The count became an index-only scan, which never
touches the table. The maximum became a backward scan of the primary key with a `Limit` on top —
the standard trick for `max` of an indexed column, which stops at the first row it finds. Neither
of those was available while both readers had to share one stored result.

This is the trade the documentation describes: duplicate computation, against each use needing only
a small part of the whole. Here the duplicate work is cheaper than the shared work, because the
shared result was never what either reader wanted.

## When the keyword is ignored

`NOT MATERIALIZED` is a request, and folding has to be safe before it can be granted. On a plain
CTE the request is honoured — the whole thing collapses to a single `Result` node:

```console runnable
$ psql -tAq -c "explain (costs off) with r as not materialized (select 1 as x) select x = x as same from r"
Result
```

Add a volatile function and the same request is silently dropped:

```console runnable
$ psql -tAq -c "explain (costs off) with r as not materialized (select random() as x) select x = x as same from r"
CTE Scan on r
  CTE r
    ->  Result
```

Folding a volatile expression could change how many times it is evaluated, so the fence stays.
There are three such cases, and in all of them `NOT MATERIALIZED` has no effect: a CTE containing a
volatile function, a `WITH RECURSIVE` query, and a data-modifying CTE. All three are accepted
without complaint — including on a recursive query, where both keywords parse and neither changes
the result:

```console runnable
$ psql -c "with recursive t as not materialized (select 1 as n union all select n + 1 from t where n < 3) select * from t"
 n 
---
 1
 2
 3
(3 rows)
```

No warning, no error, and no difference. A keyword that silently does nothing is worth knowing
about before you put one in a comment claiming it fixed something.

## The fence hides more than a filter

Pushing a condition down is the obvious loss. It is not the only one. Postgres 18 can remove a join
that it can prove adds nothing — here, a join from the CTE back to the same table on its primary
key:

```console runnable
$ psql -tAq -c "explain (costs off) with a as (select id, kind from event where kind in ('k1','k2')) select count(*) from a join event e on e.id = a.id"
Aggregate
  ->  Bitmap Heap Scan on event
        Recheck Cond: (kind = ANY ('{k1,k2}'::text[]))
        ->  Bitmap Index Scan on event_kind_idx
              Index Cond: (kind = ANY ('{k1,k2}'::text[]))
```

The join is gone entirely: every `a.id` is an `event.id` by construction, so joining back can
neither add nor remove a row. Put a fence in front of it and the join comes back:

```console runnable
$ psql -tAq -c "explain (costs off) with a as materialized (select id, kind from event where kind in ('k1','k2')) select count(*) from a join event e on e.id = a.id"
Aggregate
  CTE a
    ->  Bitmap Heap Scan on event
          Recheck Cond: (kind = ANY ('{k1,k2}'::text[]))
          ->  Bitmap Index Scan on event_kind_idx
                Index Cond: (kind = ANY ('{k1,k2}'::text[]))
  ->  Nested Loop
        ->  CTE Scan on a
        ->  Index Only Scan using event_pkey on event e
              Index Cond: (id = a.id)
```

Two hundred index lookups that the folded version did not need to make. A fence does not only stop
filters moving inwards; it hides the CTE's contents from every rewrite the planner knows.

## The case for the fence

So when is `MATERIALIZED` the right answer? When the single reference is in a position that is
evaluated repeatedly. A CTE referenced once inside a correlated subquery is folded, and folding puts
the whole step inside the loop:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with s as (select kind, count(*) as n from event group by kind) select e.id, (select n from s where s.kind = e.kind) from event e where e.id <= 5"
Index Scan using event_pkey on event e (actual rows=5.00 loops=1)
  Index Cond: (id <= 5)
  Index Searches: 1
  SubPlan 1
    ->  Subquery Scan on s (actual rows=1.00 loops=5)
          ->  GroupAggregate (actual rows=1.00 loops=5)
                ->  Index Only Scan using event_kind_idx on event (actual rows=100.00 loops=5)
                      Index Cond: (kind = e.kind)
                      Heap Fetches: 0
                      Index Searches: 5
```

`loops=5` on the `GroupAggregate`: the grouped query ran once per outer row. With the fence it runs
once, and the five readers scan the stored two hundred rows instead:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with s as materialized (select kind, count(*) as n from event group by kind) select e.id, (select n from s where s.kind = e.kind) from event e where e.id <= 5"
Index Scan using event_pkey on event e (actual rows=5.00 loops=1)
  Index Cond: (id <= 5)
  Index Searches: 1
  CTE s
    ->  HashAggregate (actual rows=200.00 loops=1)
          Group Key: event.kind
          Batches: 1  Memory Usage: 32kB
          ->  Seq Scan on event (actual rows=20000.00 loops=1)
  SubPlan 2
    ->  CTE Scan on s (actual rows=1.00 loops=5)
          Filter: (kind = e.kind)
          Rows Removed by Filter: 199
          Storage: Memory  Maximum Storage: 24kB
```

And now count the rows rather than the keywords. Folded, for five outer rows: five index-only scans
of a hundred rows each, five hundred rows in total. Fenced: one sequential scan of twenty thousand,
plus five scans of two hundred stored rows. The fence is twenty times more work at this size. Drop
the `WHERE` so that every row drives a loop, and the same two plans say the opposite:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with s as (select kind, count(*) as n from event group by kind) select e.id, (select n from s where s.kind = e.kind) from event e"
Seq Scan on event e (actual rows=20000.00 loops=1)
  SubPlan 1
    ->  Subquery Scan on s (actual rows=1.00 loops=20000)
          ->  GroupAggregate (actual rows=1.00 loops=20000)
                ->  Index Only Scan using event_kind_idx on event (actual rows=100.00 loops=20000)
                      Index Cond: (kind = e.kind)
                      Heap Fetches: 0
                      Index Searches: 20000
```

Twenty thousand loops, a hundred index rows each: two million rows read, and twenty thousand index
searches. The fenced version reads the table once and then filters two hundred stored rows twenty
thousand times, which is four million comparisons but no index work at all. Neither is good. The
honest conclusion is the one the loop count points at: when a correlated reference is running your
step thousands of times, the keyword is the wrong lever — a join, or a window function, removes the
loop instead of re-pricing it.

So, in order: get the shape right, then let the planner fold, and reach for `MATERIALIZED` when you
have measured a reason — a step the parent would otherwise re-run, or an expensive computation
whose result every reader needs in full. Reach for `NOT MATERIALIZED` when a stored result is
serving two readers who each want something different out of it. [[explain-and-the-planner]] and
[[query-tuning]] are the tools for the measuring.

## The other two engines

SQLite has both keywords, and has had them since 3.35:

```console runnable
$ sqlite3 ":memory:" "with t as not materialized (select 1 as n) select n from t;"
1
$ sqlite3 ":memory:" "select sqlite_version();"
3.46.1
```

MySQL has neither, and says so:

```console runnable
$ mysql learner -N -B -e "with t as materialized (select 1 as n) select n from t;"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'materialized (select 1 as n) select n from t' at line 1
```

```console runnable
$ mysql learner -N -B -e "with t as (select 1 as n) select n from t;"
1
```

The plain `WITH` works everywhere; only the control over how it is evaluated is a Postgres and
SQLite extension. [[other-engines]] has the rest.

```quiz
id: mat-what-materialized-does
question: "What does MATERIALIZED do to a CTE that would otherwise be folded?"
options:
  - text: "It computes the CTE exactly as written, stores the result, and reads it back — so outer conditions cannot be pushed into it"
    correct: true
  - text: "It stores the result in a temporary table that survives the statement"
  - text: "It caches the result for later statements in the session"
  - text: "It asks the planner to prefer an index for the CTE's own query"
explain: "The storage is a tuplestore that lives for the statement. The plan gains a CTE node where it is computed and a CTE Scan where it is read, and the Storage line says whether the rows fitted in work_mem."
```

```quiz
id: mat-fence-cost
question: "`with all_events as materialized (select * from event) select count(*) from all_events where kind = 'k7'` reads twenty thousand rows where the unfenced version reads a hundred. Why?"
options:
  - text: "The filter can no longer be pushed into the table scan, so the whole table is stored first and filtered afterwards"
    correct: true
  - text: "MATERIALIZED disables the use of indexes anywhere in the statement"
  - text: "The CTE is computed once per output row"
  - text: "The index is invalid until the CTE is dropped"
explain: "Folding is what lets the outer WHERE become an Index Cond. Fenced, the condition runs as a Filter on the CTE Scan, after the rows are already stored."
```

```quiz
id: mat-not-materialized-two-refs
question: "A CTE referenced twice is marked NOT MATERIALIZED. What does the plan show?"
options:
  - text: "No CTE node at all, and each reference planned separately for what it needs"
    correct: true
  - text: "One CTE node and two CTE Scans, as before"
  - text: "An error, since the CTE is used more than once"
  - text: "A Materialize node instead of a CTE node"
explain: "The CTE is computed twice. That is the point: in the lesson's example one copy became an index-only scan for the count and the other a backward index scan with a Limit for the maximum, neither of which was possible while both shared one stored result."
```

```quiz
id: mat-ignored
question: "In which case does NOT MATERIALIZED have no effect?"
options:
  - text: "When the CTE contains a volatile function, is recursive, or modifies data"
    correct: true
  - text: "When the CTE is referenced only once"
  - text: "When the CTE has a column alias list"
  - text: "When work_mem is too small to hold the result"
explain: "All three are accepted without a warning and change nothing, because folding them would be unsafe. A comment claiming the keyword fixed a recursive query is a comment about nothing."
```

```quiz
id: mat-storage-line
question: "A materialized CTE reports `Storage: Disk  Maximum Storage: 768kB`. What does that tell you?"
options:
  - text: "The stored rows did not fit in work_mem and were spilled to a temporary file"
    correct: true
  - text: "The CTE was written to a permanent table"
  - text: "The planner chose disk storage because it is faster for this size"
  - text: "768kB of the table was read from disk rather than from cache"
explain: "It is the tuplestore spilling. The remedies are to store fewer rows, to raise work_mem for that query, or to remove the fence so that nothing needs storing."
```

```quiz
id: mat-correlated-loops
question: "A folded CTE appears inside a correlated subquery, and its GroupAggregate reports `loops=20000`. What is the best first move?"
options:
  - text: "Change the shape — a join or a window function removes the loop, which is better than choosing where to pay for it"
    correct: true
  - text: "Add MATERIALIZED, which always makes this case faster"
  - text: "Add NOT MATERIALIZED, so each loop gets its own plan"
  - text: "Raise work_mem until the CTE fits in memory"
explain: "MATERIALIZED does cut the loop down to one execution of the step, but the stored rows are then rescanned once per outer row. At twenty thousand loops both plans are bad; the loop itself is the problem."
```

```quiz
id: mat-join-removal
question: "Besides pushing a filter down, what else can a fence prevent?"
options:
  - text: "Any rewrite that needs to see inside the CTE, including removing a provably redundant join"
    correct: true
  - text: "Nothing else, the fence only affects WHERE clauses"
  - text: "The use of the CTE in more than one place"
  - text: "Parallel execution of the whole statement"
explain: "In the lesson, a join from the CTE back to the same table on its primary key was eliminated entirely when folded, and came back as a Nested Loop with two hundred index lookups once the CTE was materialized."
```

```mistakes
- mistake: "Adding MATERIALIZED to make a CTE faster"
  fix: "It makes the step a fence, which usually costs more than it saves — the filter stops moving inwards, and the rows have to be stored. Measure both plans before choosing; the keyword is for a reason you can point at."
- mistake: "Assuming NOT MATERIALIZED always forces folding"
  fix: "It is ignored for a volatile, recursive or data-modifying CTE, with no warning. Check the plan for a CTE node rather than trusting the keyword."
- mistake: "Treating MATERIALIZED as a cache"
  fix: "The tuplestore lives for one statement. Nothing is reused by the next statement, by another session, or by the next run of the same query."
- mistake: "Ignoring the Storage line"
  fix: "Storage: Disk on a CTE Scan means the fence is spilling to a temporary file. That is usually the moment to remove the fence rather than to raise work_mem."
- mistake: "Keeping a pre-12 habit of writing CTEs as fences on purpose"
  fix: "A query written to exploit the old fence still works, but now needs the keyword to keep doing so. Writing MATERIALIZED makes the intent explicit, which is better than relying on a version's behaviour either way."
- mistake: "Reaching for a keyword when a correlated reference is looping thousands of times"
  fix: "Both choices then do a lot of work. Remove the loop: join the aggregate back, or use a window function. The keyword only decides where the cost lands."
- mistake: "Expecting a keyword to change the answer"
  fix: "Neither keyword can. They are decisions about evaluation only, so if two spellings return different rows, the difference is a volatile function in the CTE, not the keyword."
```

## Practice

```task
id: mat-the-fence
title: "What a fence costs, in rows"
goal: |
  In `/home/learner/lab/subqueries/mat`, the setup has created `ev (id, kind, payload)` with 5000
  rows, fifty kinds of a hundred rows each, an index on `kind`, and a vacuum so index-only scans
  are available. Every answer is one line.

  1. Write `folded.txt`: the number of plan lines mentioning `CTE` for
     `with a as (select * from ev) select count(*) from a where kind = 'k7'`, read with
     `explain (costs off)`.
  2. Write `fenced.txt`: the same count when the CTE is marked `MATERIALIZED`. There is one line
     where it is computed and one where it is read.
  3. Write `read.txt`: the `rows=` figure the fenced plan reports on its sequential scan of `ev`,
     measured with `explain (analyze, timing off, summary off, costs off, buffers off)`. Report it
     as the `rows=5000.00` form that the plan prints.
  4. Write `answer.txt`: one line, `folded|fenced` — the count each of the two statements returns,
     which must be the same number twice.
folder: /home/learner/lab/subqueries/mat
setup: |
  mkdir -p /home/learner/lab/subqueries/mat
  rm -f /home/learner/lab/subqueries/mat/*.txt
  psql -q -c "DROP TABLE IF EXISTS ev CASCADE" \
    -c "CREATE TABLE ev (id int PRIMARY KEY, kind text, payload text)" \
    -c "INSERT INTO ev SELECT g, 'k' || (g % 50), repeat('x', 20) FROM generate_series(1, 5000) g" \
    -c "CREATE INDEX ev_kind_idx ON ev (kind)"
  psql -q -c "VACUUM ANALYZE ev"
hints:
  - "MATERIALIZED goes between the CTE name and its opening parenthesis."
  - "grep -c counts matching lines; grep -o prints only the matching part."
  - "psql -tAq prints a plan as bare lines, one node per line."
checks:
  - name: "Folded, so no CTE node survives"
    run: cat /home/learner/lab/subqueries/mat/folded.txt
    expect: "0"
  - name: "Fenced, so it is computed in one place and read in another"
    run: cat /home/learner/lab/subqueries/mat/fenced.txt
    expect: "2"
  - name: "The fence reads the whole table"
    run: cat /home/learner/lab/subqueries/mat/read.txt
    expect: "rows=5000.00"
  - name: "The answer is the same either way"
    run: cat /home/learner/lab/subqueries/mat/answer.txt
    expect: "100|100"
solution: |
  cd /home/learner/lab/subqueries/mat
  psql -tAq -c "explain (costs off) with a as (select * from ev) select count(*) from a where kind = 'k7'" | grep -c 'CTE' > folded.txt
  psql -tAq -c "explain (costs off) with a as materialized (select * from ev) select count(*) from a where kind = 'k7'" | grep -c 'CTE' > fenced.txt
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with a as materialized (select * from ev) select count(*) from a where kind = 'k7'" | grep 'Seq Scan' | grep -o 'rows=[0-9.]*' > read.txt
  A=$(psql -tAc "with a as (select * from ev) select count(*) from a where kind = 'k7'")
  B=$(psql -tAc "with a as materialized (select * from ev) select count(*) from a where kind = 'k7'")
  echo "$A|$B" > answer.txt
  cat folded.txt fenced.txt read.txt answer.txt
```

```task
id: mat-forcing-the-fold
title: "Forcing the fold, and the request that is ignored"
goal: |
  In `/home/learner/lab/subqueries/matfold`, the setup has created the same `ev` table. Each
  answer is one line, read from `explain (costs off)`.

  1. Write `shared.txt`: the number of `CTE Scan` lines for a CTE of the `k7` rows that is
     referenced twice — once for a count, once for a maximum id.
  2. Write `forced.txt`: the same count with `NOT MATERIALIZED` on that CTE.
  3. Write `ignored.txt`: the number of `CTE Scan` lines for `with r as not materialized (select
     random() as x) select x from r`, where the request cannot be granted.
  4. Write `plain.txt`: the same count for `with r as not materialized (select 1 as x) select x
     from r`, where it can.
folder: /home/learner/lab/subqueries/matfold
setup: |
  mkdir -p /home/learner/lab/subqueries/matfold
  rm -f /home/learner/lab/subqueries/matfold/*.txt
  psql -q -c "DROP TABLE IF EXISTS ev CASCADE" \
    -c "CREATE TABLE ev (id int PRIMARY KEY, kind text, payload text)" \
    -c "INSERT INTO ev SELECT g, 'k' || (g % 50), repeat('x', 20) FROM generate_series(1, 5000) g" \
    -c "CREATE INDEX ev_kind_idx ON ev (kind)"
  psql -q -c "VACUUM ANALYZE ev"
hints:
  - "Two scalar subqueries in one select list, both reading the CTE, make two references."
  - "A volatile function is one of the three things that make folding unsafe."
  - "A plan with nothing left to do is a single Result node."
checks:
  - name: "Two readers share one stored result"
    run: cat /home/learner/lab/subqueries/matfold/shared.txt
    expect: "2"
  - name: "The fold is forced and the CTE disappears"
    run: cat /home/learner/lab/subqueries/matfold/forced.txt
    expect: "0"
  - name: "Volatile, so the request is dropped"
    run: cat /home/learner/lab/subqueries/matfold/ignored.txt
    expect: "1"
  - name: "Not volatile, so the request is granted"
    run: cat /home/learner/lab/subqueries/matfold/plain.txt
    expect: "0"
solution: |
  cd /home/learner/lab/subqueries/matfold
  psql -tAq -c "explain (costs off) with k as (select * from ev where kind = 'k7') select (select count(*) from k) as n, (select max(id) from k) as top" | grep -c 'CTE Scan' > shared.txt
  psql -tAq -c "explain (costs off) with k as not materialized (select * from ev where kind = 'k7') select (select count(*) from k) as n, (select max(id) from k) as top" | grep -c 'CTE Scan' > forced.txt
  psql -tAq -c "explain (costs off) with r as not materialized (select random() as x) select x from r" | grep -c 'CTE Scan' > ignored.txt
  psql -tAq -c "explain (costs off) with r as not materialized (select 1 as x) select x from r" | grep -c 'CTE Scan' > plain.txt
  cat shared.txt forced.txt ignored.txt plain.txt
```

```task
id: mat-loops-and-storage
title: "Loop counts, and where the rows are kept"
goal: |
  In `/home/learner/lab/subqueries/matloop`, the setup has created the same `ev` table. The query
  to measure puts a grouped CTE inside a correlated subquery, over the five lowest ids, and is run
  both folded and fenced with
  `explain (analyze, timing off, summary off, costs off, buffers off)`.

  1. Write `perrow.txt`: the `loops=` figure reported on the aggregate inside the folded plan,
     in the `loops=5` form the plan prints.
  2. Write `once.txt`: the `loops=` figure reported on the aggregate inside the fenced plan, in
     the same form.
  3. Write `memory.txt`: the number of lines reporting `Storage: Memory` in the fenced plan.
  4. Write `disk.txt`: the number of lines reporting `Storage: Disk` when the same fenced
     statement is run with `work_mem` set to 64kB and the CTE selecting every column of every row.
folder: /home/learner/lab/subqueries/matloop
setup: |
  mkdir -p /home/learner/lab/subqueries/matloop
  rm -f /home/learner/lab/subqueries/matloop/*.txt
  psql -q -c "DROP TABLE IF EXISTS ev CASCADE" \
    -c "CREATE TABLE ev (id int PRIMARY KEY, kind text, payload text)" \
    -c "INSERT INTO ev SELECT g, 'k' || (g % 50), repeat('x', 20) FROM generate_series(1, 5000) g" \
    -c "CREATE INDEX ev_kind_idx ON ev (kind)"
  psql -q -c "VACUUM ANALYZE ev"
hints:
  - "The aggregate line is the one naming GroupAggregate or HashAggregate; grep for Aggregate and take its loops."
  - "A SET and an EXPLAIN can share one -c, separated by a semicolon."
  - "Five outer rows means five loops when the step is folded into the loop."
checks:
  - name: "Folded, the step runs once per outer row"
    run: cat /home/learner/lab/subqueries/matloop/perrow.txt
    expect: "loops=5"
  - name: "Fenced, the step runs once"
    run: cat /home/learner/lab/subqueries/matloop/once.txt
    expect: "loops=1"
  - name: "The stored rows fitted in work_mem"
    run: cat /home/learner/lab/subqueries/matloop/memory.txt
    expect: "1"
  - name: "With 64kB they did not"
    run: cat /home/learner/lab/subqueries/matloop/disk.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/matloop
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with s as (select kind, count(*) as n from ev group by kind) select e.id, (select n from s where s.kind = e.kind) from ev e where e.id <= 5" | grep 'Aggregate' | grep -o 'loops=[0-9]*' > perrow.txt
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with s as materialized (select kind, count(*) as n from ev group by kind) select e.id, (select n from s where s.kind = e.kind) from ev e where e.id <= 5" | grep 'Aggregate' | grep -o 'loops=[0-9]*' > once.txt
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with s as materialized (select kind, count(*) as n from ev group by kind) select e.id, (select n from s where s.kind = e.kind) from ev e where e.id <= 5" | grep -c 'Storage: Memory' > memory.txt
  psql -tAq -c "set work_mem = '64kB'; explain (analyze, timing off, summary off, costs off, buffers off) with a as materialized (select * from ev) select count(*) from a where kind = 'k7'" | grep -c 'Storage: Disk' > disk.txt
  cat perrow.txt once.txt memory.txt disk.txt
```
