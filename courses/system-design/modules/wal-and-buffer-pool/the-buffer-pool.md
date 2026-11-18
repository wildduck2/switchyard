---
id: the-buffer-pool
title: "The buffer pool"
summary: "A query reasons about rows, but a storage engine moves pages, and disk pages are far too slow to read on every access. The buffer pool is the fixed-size slab of memory that holds recently used pages so that most reads never touch the disk at all. This lesson runs PostgreSQL and measures a cold read turning into a warm one: the first scan of a table pulls its pages off disk, the second serves every one of them from the pool and reads nothing. Then it shows the two things the pool costs you -- a miss must fetch a page, and evicting a dirty page must write it back first -- and why that write-back is the reason a read can trigger a write."
minutes: 34
objectives:
  - "Explain the buffer pool as a fixed-size page cache between the query and the disk, and define a hit and a miss"
  - Measure a cold scan reading pages from disk and a warm scan served entirely from the pool
  - Describe eviction and why a full pool must choose a victim frame to reuse
  - Show that evicting a dirty victim forces a page write, so a read miss can cause a write
  - Capture the per-scan disk-read counts as evidence and assert the hit/miss invariant
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval (Chapter 4)"
    url: https://dataintensive.net/
  - title: "Database Internals (Petrov) -- Buffer management and page eviction"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL: pg_buffercache"
    url: https://www.postgresql.org/docs/17/pgbuffercache.html
    kind: reference
  - title: "PostgreSQL: Resource Consumption (shared_buffers)"
    url: https://www.postgresql.org/docs/17/runtime-config-resource.html
    kind: reference
---

The query engine thinks in rows and the disk thinks in pages, and between them sits the fact that a
page read from disk is somewhere between a hundred thousand and ten million times slower than a read
from memory. If the engine went to disk for every page a query touched, a simple index lookup that
walks four pages down a B-tree would be four disk seeks, and a scan of a million-row table would be a
storm of them. No database does this. Every one of them keeps a slab of memory whose single job is to
hold pages that have recently been read or written, so that the next access to the same page finds it
already in memory. PostgreSQL calls this slab `shared_buffers`; the generic name is the **buffer
pool**.

The buffer pool is a cache, and it has the two defining properties of a cache. It is **fixed size** --
you give it a fraction of RAM and it never grows past that, no matter how large the database is -- and
it is a *working-set* cache, meaning it holds the pages you are actually using rather than the whole
database. A 20 GB database served from a 4 GB pool works fine as long as the hot pages, the ones real
queries keep touching, fit in those 4 GB. The art of sizing a buffer pool is making the hot set fit.

When the engine needs a page it asks the pool. If the page is already there, that is a **hit**: the
request is satisfied from memory, no disk involved. If it is not, that is a **miss**: the engine must
find a free frame in the pool, read the page from disk into it, and then use it. The ratio of hits to
total accesses -- the **hit rate** -- is the single number that most determines how a disk-backed
database performs. A pool with a 99.9% hit rate touches the disk on one access in a thousand; drop it
to 95% and you have multiplied your disk traffic fiftyfold.

```mermaid A page request is a hit or a miss against the pool
flowchart TB
  Q[Query needs page P] --> C{Is P in the buffer pool?}
  C -->|hit| M[Read P from memory, return at once]
  C -->|miss| F{Is there a free frame?}
  F -->|yes| R[Read P from disk into the frame]
  F -->|no| E[Choose a victim page to evict]
  E --> D{Is the victim dirty?}
  D -->|clean| R
  D -->|dirty| W[Write the victim back to disk first] --> R
  R --> U[Use P]
```

## Cold to warm, measured

We will watch a scan go from cold to warm. The trick is that right after you create and populate a
table, its pages are already in the pool, so every read is a hit -- there is no cold state to observe.
To create one, we restart the server, which empties the buffer pool (it is memory; a restart clears
it) while leaving the table safely on disk. The first scan afterwards must read the pages back in.

Start PostgreSQL, wait for it, and build a table big enough that its pages are worth counting:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
33d459c46d24951ed4a01490262d9cbdba566ff025fc58f80153f10480004b36
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE EXTENSION IF NOT EXISTS pg_buffercache"
$ docker exec -u postgres pg psql -q -c \
    "CREATE TABLE big AS SELECT g AS id, repeat('x', 200) AS payload FROM generate_series(1, 50000) g"
```

PostgreSQL exposes per-table I/O counters in `pg_statio_user_tables`: `heap_blks_read` is pages this
table has had to read from disk (misses), and `heap_blks_hit` is pages served from the pool (hits).
Reset the statistics so we start from a clean slate, then empty the pool by restarting the server:

```console runnable
$ docker exec -u postgres pg psql -q -c "SELECT pg_stat_reset()"
 pg_stat_reset
---------------

(1 row)
$ docker restart pg
pg
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
```

Now the cold scan. The pool is empty, so reading the table must pull every one of its pages off disk:

```console runnable
$ docker exec -u postgres pg psql -q -c "SELECT count(*) FROM big"
 count
-------
 50000
(1 row)
$ docker exec -u postgres pg psql -tAc \
    "SELECT heap_blks_read, heap_blks_hit FROM pg_statio_user_tables WHERE relname = 'big'"
1472|0
```

`heap_blks_read` is in the hundreds -- that is the table's pages, each one a disk read. Now run the
exact same scan again. Every page it needs is now sitting in the pool from the first scan:

```console runnable
$ docker exec -u postgres pg psql -q -c "SELECT count(*) FROM big"
 count
-------
 50000
(1 row)
$ docker exec -u postgres pg psql -tAc \
    "SELECT heap_blks_read, heap_blks_hit FROM pg_statio_user_tables WHERE relname = 'big'"
1472|1472
```

`heap_blks_read` has not moved -- the second scan read **nothing** from disk -- while `heap_blks_hit`
jumped by the full page count. Same query, same rows, same result; the first paid a disk read per page
and the second paid none. That delta is the buffer pool doing its entire job: the first scan warmed it,
and every scan after is served from memory until something evicts those pages.

`EXPLAIN` shows the same split per query, labelled directly, which is how you read it in practice:

```console runnable
$ docker exec -u postgres pg psql -c "EXPLAIN (ANALYZE, BUFFERS, COSTS off) SELECT count(*) FROM big"
                             QUERY PLAN
---------------------------------------------------------------------
 Aggregate (actual time=13.230..13.231 rows=1 loops=1)
   Buffers: shared hit=1472
   ->  Seq Scan on big (actual time=0.008..9.267 rows=50000 loops=1)
         Buffers: shared hit=1472
 Planning:
   Buffers: shared hit=30
 Planning Time: 0.325 ms
 Execution Time: 13.292 ms
(8 rows)
```

The plan's `Buffers:` line reads `shared hit=N` when the pages were already in the pool and
`shared read=N` when they had to be fetched. On a warm table it is all `hit`; immediately after a
restart it is all `read`. This one line is the first thing to look at when a query is mysteriously slow
on a cold cache and fast once it has run once.

## What the pool costs: eviction and dirty pages

The pool is fixed size, so once it is full, every miss that needs a frame must first free one by
**evicting** a page that is currently in it. Which page to evict is the job of the replacement policy;
the classic choice is least-recently-used, and PostgreSQL uses a clock-sweep approximation of it that
is cheaper to maintain than a true LRU list. The goal is the same: throw out the page least likely to
be needed soon, so the pages you are actually using stay resident.

Eviction is where the cost hides, and it is the detail people miss. If the victim page is **clean** --
unchanged since it was read in -- it can simply be dropped, because an identical copy is already on
disk. But if the victim is **dirty** -- changed in memory and not yet written back -- it cannot be
dropped, because dropping it would lose the change. It must be **written to disk first**, and only then
can its frame be reused. That is the quietly surprising consequence: *a read miss can force a disk
write*, because the frame the incoming page needs was occupied by a dirty page that had to be flushed
to make room.

Create some dirt and look at it. An `UPDATE` changes rows in place, marking their pages dirty in the
pool:

```console runnable
$ docker exec -u postgres pg psql -q -c "UPDATE big SET payload = repeat('y', 200) WHERE id <= 5000"
$ docker exec -u postgres pg psql -tAc \
    "SELECT count(*) FROM pg_buffercache WHERE relfilenode = pg_relation_filenode('big'::regclass) AND isdirty"
1620
```

That count is the number of `big`'s pages sitting dirty in the pool. Every one of them is a page that,
if chosen as an eviction victim before it is written back, forces a write before its frame can be
reused. In a steady-state database you do not want eviction to be the thing that discovers these dirty
pages, because then your read latency depends on how much writing eviction has to do first. That is why
the **background writer** and the **checkpointer** exist: separate processes that trickle dirty pages
out to disk ahead of time, so that by the time eviction wants a frame, its victim is usually already
clean. The checkpoints lesson is about the checkpointer; the point here is why it has to exist at all.
A checkpoint forces all of them out now, and the dirty count falls to zero:

```console runnable
$ docker exec -u postgres pg psql -q -c "CHECKPOINT"
$ docker exec -u postgres pg psql -tAc \
    "SELECT count(*) FROM pg_buffercache WHERE relfilenode = pg_relation_filenode('big'::regclass) AND isdirty"
0
```

Tear it down:

```console runnable
$ docker rm -f pg
pg
```

```mermaid A dirty victim must be written before its frame is reused
sequenceDiagram
  participant Q as Query (needs a new page, pool full)
  participant P as Buffer pool
  participant D as Disk
  Q->>P: find a frame for the incoming page
  P->>P: clock-sweep picks a victim
  alt victim is clean
    P->>D: read the new page into the frame
  else victim is dirty
    P->>D: write the dirty victim back first
    P->>D: then read the new page into the frame
  end
  D-->>Q: page available
  Note over Q,D: the clean path is one disk read;<br/>the dirty path is a write then a read
```

## Why this shapes everything above it

Nearly every performance property of a disk-backed database traces back to the buffer pool. A query
plan prefers an index to a sequential scan partly because the index touches fewer pages, and fewer
pages means a higher chance they are all resident. A table that is scanned constantly stays warm and
feels like an in-memory table; a table touched once an hour is cold every time and feels like disk,
even on the same hardware. Adding RAM to a database server helps almost entirely by letting the pool
hold more of the hot set. And the reason a freshly restarted or failed-over database is slow for a few
minutes -- the dreaded cold cache -- is that its pool is empty and every query is paying disk reads
until the hot set is pulled back in, which is why serious deployments pre-warm the pool on startup.

The buffer pool also sets up the next lesson. The whole reason the checkpointer and background writer
have to carefully flush dirty pages, and the whole reason recovery has anything to do, is that dirty
pages in this pool represent committed changes that are durable in the WAL but not yet in the data
file. The pool is where the gap between log-durable and page-durable physically lives.

## Grade the invariant

The page counts depend on the row width, the page size and the Postgres version, so we never assert a
count. The invariant is the relationship between two scans of the same cold-then-warm table: the first
scan reads pages from disk, and the second, served from the pool, adds **zero** new disk reads while
adding hits. We capture each scan's disk-read total, compute the deltas, and assert the verdict.

```task
id: bp-cold-then-warm
title: "Cold scan, then warm"
goal: |
  The setup has started PostgreSQL in a container named `pg`, created `pg_buffercache`, built a table
  `big` with 50000 rows, reset statistics, and restarted the server so the buffer pool starts empty.
  `/tmp/evidence.jsonl` is truncated.

  Prove that the first scan reads from disk and the second is served entirely from the pool.

  1. Run `SELECT count(*) FROM big` once (the cold scan). Read `heap_blks_read` and `heap_blks_hit`
     for `big` from `pg_statio_user_tables` and capture `cap scan phase=cold read=<r> hit=<h>`.
  2. Run the same `SELECT count(*) FROM big` again (the warm scan). Read the two counters again and
     capture `cap scan phase=warm read=<r> hit=<h>`.
  3. Capture `cap verdict cold_read_disk=<true|false>`, true when the cold scan's `heap_blks_read` is
     greater than zero.
  4. Capture `cap verdict warm_from_pool=<true|false>`, true when the warm scan added no disk reads
     (the warm `heap_blks_read` equals the cold one) and added hits (the warm `heap_blks_hit` is
     greater than the cold one).

  The counters are cumulative, so the warm read total staying equal to the cold total means the warm
  scan itself read nothing from disk. Assert the relationship, never a specific count.
folder: /home/learner/lab
hints:
  - "Read both counters at once: `docker exec -u postgres pg psql -tAF'|' -c \"SELECT heap_blks_read, heap_blks_hit FROM pg_statio_user_tables WHERE relname='big'\"` gives `r|h`."
  - "pg_statio is cumulative, so take a reading after the cold scan and another after the warm scan; the warm reading's read count minus the cold reading's is what the warm scan itself read."
  - "Split `r|h` in the shell with `IFS='|' read r h <<EOF` ... or `cut -d'|' -f1` and `-f2`."
  - "Build each verdict with awk comparing the two readings, then cap it; assert-evidence reads the capture, never a live scan."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE EXTENSION IF NOT EXISTS pg_buffercache"
  docker exec -u postgres pg psql -q -c "CREATE TABLE big AS SELECT g AS id, repeat('x', 200) AS payload FROM generate_series(1, 50000) g"
  docker exec -u postgres pg psql -q -c "SELECT pg_stat_reset()"
  docker restart pg >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  : > /tmp/evidence.jsonl
checks:
  - name: "the cold scan was captured"
    run: assert-evidence scan --where phase=cold >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the warm scan was captured"
    run: assert-evidence scan --where phase=warm >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the cold scan read pages from disk"
    run: assert-evidence verdict --where cold_read_disk=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the warm scan was served entirely from the pool"
    run: assert-evidence verdict --where warm_from_pool=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  read_io() { docker exec -u postgres pg psql -tAF'|' -c "SELECT heap_blks_read, heap_blks_hit FROM pg_statio_user_tables WHERE relname='big'"; }
  docker exec -u postgres pg psql -q -c "SELECT count(*) FROM big"
  COLD=$(read_io); cr=${COLD%%|*}; ch=${COLD##*|}
  cap scan phase=cold read="$cr" hit="$ch"
  docker exec -u postgres pg psql -q -c "SELECT count(*) FROM big"
  WARM=$(read_io); wr=${WARM%%|*}; wh=${WARM##*|}
  cap scan phase=warm read="$wr" hit="$wh"
  coldread=$(awk -v r="$cr" 'BEGIN{print (r>0)?"true":"false"}')
  cap verdict cold_read_disk="$coldread"
  warmpool=$(awk -v wr="$wr" -v cr="$cr" -v wh="$wh" -v ch="$ch" 'BEGIN{print (wr==cr && wh>ch)?"true":"false"}')
  cap verdict warm_from_pool="$warmpool"
```

```quiz
id: bp-hit-miss
question: "What is the difference between a buffer pool hit and a miss, and why does the hit rate dominate performance?"
options:
  - text: "A hit finds the page already in the pool and touches no disk; a miss must read the page from disk into a frame. Because a disk read is orders of magnitude slower than memory, a small drop in hit rate multiplies disk traffic and latency"
    correct: true
  - text: "A hit reads from disk and a miss reads from memory; the hit rate matters because disk is faster"
    correct: false
  - text: "A hit and a miss both read from disk, but a hit reads fewer bytes"
    correct: false
  - text: "A miss is a query error; the hit rate is the fraction of queries that succeed"
    correct: false
explain: "A hit is served entirely from memory; a miss pays a disk read. Since a disk access is roughly 10^5 to 10^7 times slower than a memory access, the fraction of accesses that miss, not the fraction that hit, sets the felt performance. Going from a 99.9% to a 95% hit rate turns one disk access per thousand into fifty, a fiftyfold increase in disk traffic for a four-point change in a percentage -- which is why sizing the pool so the hot set fits is the first lever you reach for."
```

```quiz
id: bp-second-scan
question: "You scan a table immediately after restarting the server, then scan it again. The first scan's `heap_blks_read` is 300 and `heap_blks_hit` is 0; after the second scan `heap_blks_read` is still 300 and `heap_blks_hit` is 300. What happened?"
options:
  - text: "The restart emptied the pool, so the first scan read all 300 pages from disk and warmed the pool; the second scan found all 300 already resident and read nothing from disk, hence the read count held and the hit count rose"
    correct: true
  - text: "The second scan re-read every page from disk, which is why both counters are 300"
    correct: false
  - text: "The counters are per-scan, so the second scan read 300 pages from the pool and 0 from disk"
    correct: false
  - text: "The table was cached on disk by the operating system, so neither scan touched the pool"
    correct: false
explain: "The counters are cumulative, not per-scan. heap_blks_read staying at 300 across the second scan means the second scan added zero disk reads; heap_blks_hit rising from 0 to 300 means it served all 300 pages from the pool. The restart was what made the first scan cold -- it cleared shared_buffers while leaving the table on disk -- so the first scan had to fault every page in, and every scan after it is a pure pool hit until those pages are evicted."
```

```quiz
id: bp-dirty-evict
question: "Why can a read miss sometimes cause a disk write?"
options:
  - text: "The pool is full, so the miss must evict a page to free a frame; if the victim chosen is dirty, it must be written back to disk before its frame can be reused, so the read triggers a write"
    correct: true
  - text: "Reading a page always updates its last-access timestamp on disk, which is a write"
    correct: false
  - text: "A miss logs an error to disk, and that log write is the write you see"
    correct: false
  - text: "Reads and writes are the same operation at the disk level, so one always implies the other"
    correct: false
explain: "A miss in a full pool needs a free frame, so it evicts a resident page. A clean victim can simply be discarded because disk already holds an identical copy, but a dirty victim holds a change that is not yet on disk, so it must be flushed first -- a write -- before the incoming page can take its frame. That is why read latency can quietly depend on how much dirty data eviction stumbles into, and why the background writer and checkpointer exist to clean dirty pages ahead of eviction."
```

```quiz
id: bp-background-writer
question: "Why do databases run a background writer and checkpointer that flush dirty pages ahead of time, instead of letting eviction write them out as needed?"
options:
  - text: "So that when a query's miss needs a frame, its victim is usually already clean and can be dropped at once, keeping the write work off the read path and out of query latency"
    correct: true
  - text: "Because eviction is not allowed to write to disk at all"
    correct: false
  - text: "To keep the pool permanently empty so every read is predictable"
    correct: false
  - text: "Because dirty pages are never written unless a background process does it"
    correct: false
explain: "If eviction were the only thing that flushed dirty pages, a read that happened to pick a dirty victim would stall behind a write, so query latency would depend on the pool's dirty state. The background writer and checkpointer trickle dirty pages to disk in advance, so eviction's victims are usually already clean and droppable. This moves the write work off the latency-sensitive read path, at the cost of some write amplification, and the checkpointer's flushing is also what bounds crash recovery -- the subject of the next lesson."
```

```mistakes
- mistake: "Benchmarking a query once on a cold cache and trusting the number"
  fix: "The first run after a restart or on a rarely touched table pays a disk read for every page and is dominated by misses; subsequent runs are served from the pool and can be orders of magnitude faster. Run a query several times and report the warm number, or explicitly test the cold path if cold start is what you care about. Read the EXPLAIN (ANALYZE, BUFFERS) line to see which case you measured."
- mistake: "Sizing the buffer pool to hold the whole database"
  fix: "The pool only needs to hold the hot set -- the pages real queries keep touching -- not every page that exists. A 20 GB database often runs happily on a few GB of pool if its working set fits. Give too much RAM to the pool and you starve the OS page cache and the rest of the system; the goal is the hot set resident, not the database resident."
- mistake: "Assuming reads never cause writes"
  fix: "In a full pool a read miss evicts a victim, and if that victim is dirty it must be written back before its frame is reused. So a burst of reads against a pool full of dirty pages can generate a burst of writes. The background writer and checkpointer exist precisely to keep victims clean so this stays off the read path."
- mistake: "Treating a failed-over or restarted replica as immediately fast"
  fix: "Its buffer pool is empty, so it serves every query from disk until the hot set is pulled back in, which can be minutes of elevated latency. Pre-warm the pool on startup -- replay a representative read workload, or use an extension that saves and restores the resident page set -- before sending it production traffic."
```
