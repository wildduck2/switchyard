---
id: when-not-to-use-sql
title: When not to use SQL
summary: "Four jobs a relational database does badly, measured on this machine: a file in a column, a queue in a table, one row that every writer wants, and a substring search. Then the map of what the other stores are for, and the price of running one."
minutes: 35
objectives:
  - Measure what storing a file in a column costs in table size and in a dump
  - Show the dead rows a queue leaves behind, and what VACUUM does with them
  - Catch one session waiting on another's row, and name the wait
  - Show that a leading-wildcard LIKE cannot use a btree index, and what can
  - Match a workload to a key-value store, a log, a search engine or an object store
  - Weigh the cost of adding a second store against keeping the work in PostgreSQL
sources:
  - title: "PostgreSQL TOAST"
    url: https://www.postgresql.org/docs/18/storage-toast.html
  - title: "PostgreSQL routine vacuuming"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html
  - title: "PostgreSQL explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
  - title: "Appropriate uses for SQLite"
    url: https://sqlite.org/whentouse.html
resources:
  - title: "pgstattuple"
    url: https://www.postgresql.org/docs/18/pgstattuple.html
    kind: tool
    note: "The module this lesson counts dead rows with. Expensive on a large table, because it reads every page, and the only way to know bloat exactly."
  - title: "SELECT ... FOR UPDATE SKIP LOCKED"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-FOR-UPDATE-SHARE
    kind: reference
    note: "What makes a queue in a table workable: each consumer takes rows nobody else has locked, instead of waiting."
  - title: "Just use Postgres for everything"
    url: https://www.amazingcto.com/postgres-for-everything/
    kind: article
    note: "The opposite argument to this lesson's title, made well. Read it against the section on the cost of a second store and decide where your own line is."
---

## The question, posed properly

"Should I use SQL?" is not answerable, because a relational database is not one thing you take or leave. The answerable question is: for this particular job, is the engine's way of working an advantage or a tax? Every strength the last lessons showed has a bill attached. Rows are typed and constrained, which costs a round trip and a parse. Writes are durable and transactional, which costs a flush to the log. Readers never block writers, which costs a dead version of every updated row. The planner picks a strategy, which costs statistics and the occasional surprise.

When the job wants those properties, the bill is a bargain. When the job wants something else, you pay it anyway. This lesson measures four cases where you pay for nothing on this machine, and then names what the alternatives actually do. Work in a directory of its own:

```console runnable
$ mkdir -p ~/lab/getting-started/when-not-to-use-sql

$ cd ~/lab/getting-started/when-not-to-use-sql
```

## A file in a column

PostgreSQL will happily take a megabyte in a text or `bytea` column. Values that do not fit in a page are moved to an out-of-line table and compressed if they shrink, a mechanism called TOAST, and from SQL you cannot tell:

```console runnable
$ psql -q -c "CREATE TABLE texts (id int PRIMARY KEY, body text NOT NULL)" -c "INSERT INTO texts VALUES (1, repeat('x', 1000000)), (2, (SELECT string_agg(md5(g::text), '') FROM generate_series(1, 31250) g))"

$ psql -c "SELECT id, octet_length(body) AS characters, pg_column_size(body) AS stored FROM texts ORDER BY id"
 id | characters | stored  
----+------------+---------
  1 |    1000000 |   11452
  2 |    1000000 | 1000000
(2 rows)
```

Both values are a million characters. The first is a million copies of one letter and compresses to eleven kilobytes; the second is random hexadecimal and compresses to nothing at all, so it is stored whole. Your files are the second kind: a JPEG, a video or a zip is already compressed, and the database stores it byte for byte.

Here is what that does to a table:

```console runnable
$ psql -q -c "CREATE TABLE files (id int PRIMARY KEY, name text NOT NULL, body bytea NOT NULL)" -c "INSERT INTO files SELECT 1, 'photo.jpg', decode(string_agg(md5(g::text), ''), 'hex') FROM generate_series(1, 62500) g"

$ psql -c "SELECT pg_size_pretty(pg_relation_size('files')) AS heap, pg_size_pretty(pg_total_relation_size('files')) AS total, reltoastrelid <> 0 AS has_a_toast_table FROM pg_class WHERE relname = 'files'"
    heap    |  total  | has_a_toast_table 
------------+---------+-------------------
 8192 bytes | 1088 kB | t
(1 row)
```

The table itself is one page, eight kilobytes: the row holds the id, the name and a pointer. The megabyte is in the TOAST table, which `pg_total_relation_size` counts and `pg_relation_size` does not. Nothing is broken. The bill arrives elsewhere:

```console runnable
$ pg_dump -t files learner | wc -c
2001332

$ psql -q -c "CREATE TABLE links (id int PRIMARY KEY, name text NOT NULL, url text NOT NULL, bytes bigint NOT NULL)" -c "INSERT INTO links VALUES (1, 'photo.jpg', 'https://objects.example.com/photo.jpg', 1000000)"

$ pg_dump -t links learner | wc -c
1405
```

A plain dump writes `bytea` as hexadecimal, so one megabyte of photograph becomes two megabytes of text, and every backup, every replica and every restore carries it. The same row as a URL and a byte count is fourteen hundred bytes. Multiply by a million photographs and the choice stops being a matter of taste: object storage is one long flat namespace with a cost per gigabyte and a CDN in front of it, while your database is the component you most want to keep small, fast to restore and cheap to replicate.

The rule that falls out of this is not "never store a file". It is: keep the bytes where bytes are cheap, keep the *facts about* the bytes — who uploaded it, what it is of, which post it belongs to, who may see it — in the database, where facts are checked. [[physical-storage]] goes into how TOAST works, and [[backup-and-restore]] into what a dump of a terabyte of photographs does to your recovery time.

## A queue in a table

A table is a tempting queue: insert a job, select the oldest, delete it when it is done. Watch what the deletes leave behind. The `pgstattuple` module counts rows on disk rather than rows you can see, and autovacuum is turned off for this one table so that nothing tidies up while we look:

```console runnable
$ psql -q -c "CREATE EXTENSION IF NOT EXISTS pgstattuple" -c "CREATE TABLE q (id bigserial PRIMARY KEY, payload text NOT NULL) WITH (autovacuum_enabled = off)" -c "INSERT INTO q (payload) SELECT 'job ' || g FROM generate_series(1, 1000) g" -c "DELETE FROM q"

$ psql -c "SELECT tuple_count, dead_tuple_count, dead_tuple_percent, pg_size_pretty(pg_total_relation_size('q')) AS size FROM pgstattuple('q')"
 tuple_count | dead_tuple_count | dead_tuple_percent |  size  
-------------+------------------+--------------------+--------
           0 |             1000 |              81.16 | 120 kB
(1 row)
```

The table is empty and it is a hundred and twenty kilobytes. A thousand jobs went through it and a thousand dead rows are still on disk, because `DELETE` only marks a row as gone: a transaction that started before the delete must still be able to see it. The space comes back when the rows are vacuumed:

```console runnable
$ psql -q -c "VACUUM q"

$ psql -c "SELECT tuple_count, dead_tuple_count, pg_size_pretty(pg_total_relation_size('q')) AS size FROM pgstattuple('q')"
 tuple_count | dead_tuple_count | size  
-------------+------------------+-------
           0 |                0 | 64 kB
(1 row)
```

With autovacuum left on, as every real table has it, that cleanup happens by itself — eventually, and after a threshold proportional to the table's size. A queue is the worst case for that arithmetic: every row is written once, read a few times and deleted within seconds, so the table's churn is a hundred percent and its useful contents are nearly empty. You end up with a small table that holds a thousand dead rows for every live one, indexes full of pointers to them, and a vacuum that runs constantly. It works, and people run it in production with `SELECT ... FOR UPDATE SKIP LOCKED` so that consumers take different rows instead of queueing behind each other. What a broker gives you that this does not is the rest of the job: fan-out to several consumers, retries with backoff, dead-letter handling, ordering guarantees per key, consumer groups, and a backlog that does not share its disk with your customer table.

[[mvcc-and-vacuum]] is the module on dead rows, and [[locking]] on `SKIP LOCKED`.

## One row that everybody wants

Readers never block writers in PostgreSQL, and writers never block readers. Two writers that want the same row, though, must take turns. Set up a counter and have two sessions increment it, the first holding its transaction open:

```console runnable
$ printf 'BEGIN;\nUPDATE counter SET n = n + 1 WHERE id = 1;\nSELECT pg_sleep(6);\nCOMMIT;\n' > hold.sql

$ psql -q -c "CREATE TABLE counter (id int PRIMARY KEY, n bigint NOT NULL)" -c "INSERT INTO counter VALUES (1, 0)"

$ sh -c 'psql -q -f hold.sql >/dev/null & sleep 1; psql -q -f hold.sql >/dev/null & sleep 2; psql -c "SELECT wait_event_type, wait_event, state, left(replace(query, chr(10), chr(32)), 42) AS query FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0"; psql -c "SELECT count(*) AS ungranted FROM pg_locks WHERE NOT granted"; wait'
 wait_event_type |  wait_event   | state  |                   query                    
-----------------+---------------+--------+--------------------------------------------
 Lock            | transactionid | active | UPDATE counter SET n = n + 1 WHERE id = 1;
(1 row)

 ungranted 
-----------
         1
(1 row)
```

The second session is `active`, not idle: it is executing its `UPDATE` and waiting, and `pg_stat_activity` says what for — a **`Lock`** on a **`transactionid`**, which is how PostgreSQL makes one writer wait for another's transaction to end. `pg_blocking_pids` names the session in its way, and `pg_locks` has the ungranted request. When the first commits, the second's update applies on top of it, and nothing is lost.

That is correct behaviour, and it is also a hard ceiling. Updates to one row are serial: however many cores and clients you have, that row changes one transaction at a time, and each turn costs a lock, a new row version and a log flush. A counter per user or per post is fine, because the contention is spread over millions of rows. A single global counter taking ten thousand increments a second is not a database problem to solve with a bigger server; it is the wrong shape. The fixes are all the same idea — stop making everyone meet at one row. Keep the counter in memory in a store built for it, where an increment is one atomic operation with no transaction at all. Or shard it: a hundred rows summed on read. Or append events and aggregate them in the background, which is what a log is for.

```quiz
id: not-sql-hot-row
question: A page view counter on one row is taking ten thousand updates a second and the latency is climbing. Which of these actually addresses it?
options:
  - text: Spread the counter over many rows, or keep it in a store built for atomic increments
    correct: true
  - Add an index on the counter table
  - Give the server more CPU cores
  - Raise the isolation level so the updates do not conflict
explain: "Updates to a single row are serialized by a row lock, so neither cores nor indexes help, and a stricter isolation level makes conflicts worse, not better. The shape of the data has to change: many rows summed on read, or an increment in a store designed for it."
```

## A search a btree cannot do

Text search looks like something an index should handle, and sometimes it is not:

```console runnable
$ psql -q -c "CREATE TABLE notes (id int PRIMARY KEY, body text NOT NULL)" -c "INSERT INTO notes SELECT g, 'note number ' || g || ' about ' || md5(g::text) FROM generate_series(1, 5000) g" -c "CREATE INDEX notes_body_idx ON notes (body)" -c "ANALYZE notes"

$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM notes WHERE body LIKE '%c4ca%'"
             QUERY PLAN             
------------------------------------
 Seq Scan on notes
   Filter: (body ~~ '%c4ca%'::text)
(2 rows)
```

There is a btree index on `body` and the plan ignores it. A btree is sorted by the whole value, so it can find everything that *starts* with something, and a pattern that starts with a wildcard gives it nothing to start from: the only way to answer is to look at all five thousand rows. `EXPLAIN (COSTS OFF)` prints the plan without the estimates, which is all we need here and is the subject of [[explain-and-the-planner]].

PostgreSQL has an answer, and it is not a different database:

```console runnable
$ psql -q -c "CREATE EXTENSION IF NOT EXISTS pg_trgm" -c "CREATE INDEX notes_trgm_idx ON notes USING gin (body gin_trgm_ops)" -c "ANALYZE notes"

$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM notes WHERE body LIKE '%c4ca%'"
                  QUERY PLAN                  
----------------------------------------------
 Bitmap Heap Scan on notes
   Recheck Cond: (body ~~ '%c4ca%'::text)
   ->  Bitmap Index Scan on notes_trgm_idx
         Index Cond: (body ~~ '%c4ca%'::text)
(4 rows)
```

A trigram index stores every three-character sequence in every value, so a substring is something it can look up. The plan now reads the index, builds a bitmap of candidate rows and rechecks the pattern on each. The same goes for proper full-text search: `tsvector`, `to_tsquery` and a GIN index over them give you stemming, stop words, phrase queries and ranking, which is [[text-search]].

What a search engine adds on top of that is a different list than people assume: analyzers per language that you can swap without touching your schema, typo tolerance, faceted counts over hundreds of fields, per-field boosting, synonym dictionaries you can edit while serving, and a scoring model you can tune. If your search box needs that, it needs a search engine. If it needs "find the invoices whose notes mention a word", it needs the index above, and a second system would be a second system to keep in sync with no benefit.

## The map

Each row is a job, what a dedicated store gives it, and what PostgreSQL can do instead when the scale does not justify another component:

| The job | What is built for it | What PostgreSQL offers instead |
| --- | --- | --- |
| Cache: read-mostly values with a time to live | A key-value store in memory | An unlogged table, or your application's own memory; neither expires by itself |
| Session store, rate limiter, atomic counter | A key-value store with atomic operations | A table, until contention or round trips bite |
| Queue and job broker | A message broker | A table with `SKIP LOCKED`, plus `LISTEN`/`NOTIFY`, at a modest rate |
| Event log, stream between services | A log, partitioned and replayable | An append-only table, and logical decoding to publish changes |
| Files, images, video | Object storage | `bytea` or large objects, at the cost measured above |
| Search with ranking and facets | A search engine | `tsvector` with GIN, and trigrams for substrings |
| Analytics over billions of rows | A column store | Partitioning, `BRIN` indexes and parallel query, to a point |
| Metrics and time series | A time-series database | Partitioning by time, plus the `timescaledb` extension |
| Deep graph traversal | A graph database | `WITH RECURSIVE`, which joins once per level |
| Documents with no fixed shape | A document store | `jsonb`, indexed with GIN, and [[json-and-documents]] |
| Nearest-neighbour search over embeddings | A vector database | The `pgvector` extension |

Read that table in both directions. From the left it says: these jobs have purpose-built answers, and at scale the purpose-built answer wins. From the right it says: every one of them has a PostgreSQL answer good enough for a long time, which matters because the second store is never free.

## What a second store costs

A new datastore is not a library; it is a component with its own failure modes, and the bill is paid by whoever is on call:

- **Another thing to run**: configuration, upgrades, capacity, monitoring, alerts, a security posture and a patch cadence.
- **Another thing to back up and restore**, and a restore procedure somebody has actually tested.
- **Two copies of the truth.** Writing a row and then an index entry or a cache entry is two writes without a transaction around them. One of them will fail while the other succeeds, and at that moment you own a consistency problem that no retry fixes by itself. Change data capture out of the database is the honest way to do it, which is [[logical-decoding]].
- **Another query language**, another driver, another set of operational folklore for everyone who joins the team.

So the order of operations is: keep the source of truth in one database for as long as you can; when a number says the engine is the wrong shape for part of the job, move that part out and keep the source of truth where it is. The numbers that say so are concrete, and you now know how to measure three of them on this machine: a table whose size is mostly bytes nobody queries, a table whose rows are deleted as fast as they arrive, and a row that everybody waits for.

```quiz
id: not-sql-second-store
question: A product search box needs ranking by relevance, a filter by category, and about twenty searches a second over two hundred thousand products. What is the cheapest thing that works?
options:
  - text: PostgreSQL's full-text search with a GIN index, since the scale and the features are both modest
    correct: true
  - A search engine, because search always needs one
  - A key-value store with the results precomputed
  - A column store, since search is an analytical query
explain: "Ranking and filtering over a couple of hundred thousand rows at twenty queries a second is comfortably inside what `tsvector` and a GIN index do. A search engine earns its operational cost when you need analyzers, typo tolerance, facets over many fields or tuning you can change while serving."
```

```mistakes
- **Reading "dead rows" as corruption.** They are old versions, kept until no transaction can see them, and vacuum reclaims them. A queue table makes them faster than vacuum's thresholds expect.
- **Measuring a table with `pg_relation_size` when it has a blob column.** That leaves out the TOAST table. `pg_total_relation_size` counts everything.
- **Assuming a compressed column means a small dump.** A dump writes `bytea` as hexadecimal: two characters per byte, compression undone.
- **Adding cores or indexes to fix contention on one row.** The row is a queue of one. Change the shape of the data instead.
- **Expecting a btree to answer a leading wildcard.** `LIKE 'abc%'` can use one; `LIKE '%abc%'` cannot. That is what trigram and full-text indexes are for.
- **Adding a second store before measuring the first.** "Postgres cannot do search" is usually "nobody tried the GIN index".
- **Writing to two stores from the application and calling it synchronized.** Two writes with no transaction around them will disagree. Publish changes from the database instead.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: not-sql-blob-bill
title: Put a number on a file in a column
goal: |
  Work in `~/lab/getting-started/when-not-to-use-sql`.

  In your `learner` database, make two tables for the same photograph. `held` stores the bytes themselves: `id` as an integer primary key, `name` text, and `body` as `bytea` holding exactly one million bytes that do not compress. `pointed` stores only the facts: `id`, `name`, a `url` text and a `bytes` bigint.

  Then write the size of a plain dump of each table, in bytes, to `held-dump.txt` and `pointed-dump.txt`.
setup: |
  mkdir -p /home/learner/lab/getting-started/when-not-to-use-sql
  psql -q -c "DROP TABLE IF EXISTS held" -c "DROP TABLE IF EXISTS pointed"
hints:
  - "A million incompressible bytes with no file to read: build a hex string with `string_agg(md5(g::text), '')` over `generate_series(1, 62500)`, and wrap it in `decode(..., 'hex')`."
  - '`pg_dump -t held learner` writes the dump to standard output; `wc -c` counts it.'
  - 'Nothing has to be in the files but the number.'
checks:
  - name: The bytes are there, a million of them, and they did not compress
    run: psql -tAc "SELECT octet_length(body), pg_column_size(body) FROM held"
    expect: 1000000|1000000
  - name: The other table holds facts, not bytes
    run: psql -tAc "SELECT count(*) FROM pointed WHERE bytes = 1000000 AND url <> ''" && psql -tAc "SELECT count(*) FROM information_schema.columns WHERE table_name = 'pointed' AND data_type = 'bytea'"
    expect: |
      1
      0
  - name: The two dump sizes are the ones pg_dump writes now
    run: cd /home/learner/lab/getting-started/when-not-to-use-sql && test "$(cat held-dump.txt)" = "$(pg_dump -t held learner | wc -c)" && test "$(cat pointed-dump.txt)" = "$(pg_dump -t pointed learner | wc -c)" && echo yes
    expect: yes
  - name: The dump of the bytes is more than a thousand times the other
    run: cd /home/learner/lab/getting-started/when-not-to-use-sql && test "$(cat held-dump.txt)" -gt "$(( $(cat pointed-dump.txt) * 1000 ))" && echo yes
    expect: yes
solution: |
  cd ~/lab/getting-started/when-not-to-use-sql
  psql -c "CREATE TABLE held (id int PRIMARY KEY, name text NOT NULL, body bytea NOT NULL)"
  psql -c "INSERT INTO held SELECT 1, 'photo.jpg', decode(string_agg(md5(g::text), ''), 'hex') FROM generate_series(1, 62500) g"
  psql -c "CREATE TABLE pointed (id int PRIMARY KEY, name text NOT NULL, url text NOT NULL, bytes bigint NOT NULL)"
  psql -c "INSERT INTO pointed VALUES (1, 'photo.jpg', 'https://objects.example.com/photo.jpg', 1000000)"
  pg_dump -t held learner | wc -c > held-dump.txt
  pg_dump -t pointed learner | wc -c > pointed-dump.txt
  cat held-dump.txt pointed-dump.txt
```

```task
id: not-sql-dead-rows
title: Count what a queue leaves behind
goal: |
  Still in `~/lab/getting-started/when-not-to-use-sql`.

  Make a table called `jobs` with autovacuum turned off for it, two columns of your choosing, and five hundred rows in it. Delete all five hundred, then write the number of dead rows on disk to `dead-before.txt`, vacuum the table, and write the number again to `dead-after.txt`.
setup: |
  mkdir -p /home/learner/lab/getting-started/when-not-to-use-sql
  psql -q -c "DROP TABLE IF EXISTS jobs"
hints:
  - '`WITH (autovacuum_enabled = off)` goes after the column list in `CREATE TABLE`.'
  - 'The count of dead rows comes from `pgstattuple`, which is an extension you may have to create first.'
  - 'Write the bare number to each file, not the whole row that `pgstattuple` returns.'
checks:
  - name: The table has autovacuum turned off, and is empty
    run: psql -tAc "SELECT count(*) FROM jobs" && psql -tAc "SELECT count(*) FROM pg_class WHERE relname = 'jobs' AND array_to_string(reloptions, chr(44)) LIKE '%autovacuum_enabled=off%'"
    expect: |
      0
      1
  - name: Five hundred dead rows were counted before the vacuum
    run: cd /home/learner/lab/getting-started/when-not-to-use-sql && cat dead-before.txt
    expect: "500"
  - name: None were left after it, which is what the table reports now
    run: cd /home/learner/lab/getting-started/when-not-to-use-sql && test "$(cat dead-after.txt)" = "$(psql -tAc "SELECT dead_tuple_count FROM pgstattuple('jobs')")" && cat dead-after.txt
    expect: "0"
solution: |
  cd ~/lab/getting-started/when-not-to-use-sql
  psql -c "CREATE EXTENSION IF NOT EXISTS pgstattuple"
  psql -c "CREATE TABLE jobs (id bigserial PRIMARY KEY, payload text NOT NULL) WITH (autovacuum_enabled = off)"
  psql -c "INSERT INTO jobs (payload) SELECT 'job ' || g FROM generate_series(1, 500) g"
  psql -c "DELETE FROM jobs"
  psql -tAc "SELECT dead_tuple_count FROM pgstattuple('jobs')" > dead-before.txt
  psql -c "VACUUM jobs"
  psql -tAc "SELECT dead_tuple_count FROM pgstattuple('jobs')" > dead-after.txt
  cat dead-before.txt dead-after.txt
```

```task
id: not-sql-index-flip
title: Make the wildcard search use an index
goal: |
  The button below creates `docs`, a table of five thousand rows with a `body` column and an ordinary btree index on it.

  Ask the planner how it would answer `body LIKE '%beef%'`, and write the node type it chose, the first line of the plan, to `plan-before.txt`. Then give the table an index that can answer a substring search, and write the first line of the new plan to `plan-after.txt`.

  Leave both indexes in place.
setup: |
  @include shared/docs-table.sh
hints:
  - '`EXPLAIN (COSTS OFF) SELECT id FROM docs WHERE body LIKE ''%beef%''` prints the plan; its first line after the heading is the node.'
  - 'The index type that indexes every three-character sequence comes from the `pg_trgm` extension, and the operator class is `gin_trgm_ops`.'
  - 'Copy the line as the planner prints it, with its leading space removed, for example `Seq Scan on docs`.'
checks:
  - name: The btree index is still there, and a second index joined it
    run: psql -tAc "SELECT count(*) FROM pg_indexes WHERE tablename = 'docs'"
    expect: "3"
  - name: The plan before the new index was a sequential scan
    run: cd /home/learner/lab/getting-started/when-not-to-use-sql && cat plan-before.txt
    expect: Seq Scan on docs
  - name: The plan now is the one the planner reports, and it is not a sequential scan
    run: cd /home/learner/lab/getting-started/when-not-to-use-sql && test "$(cat plan-after.txt)" = "$(psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM docs WHERE body LIKE '%beef%'" | head -1)" && grep -qv "Seq Scan" plan-after.txt && cat plan-after.txt
    expect: Bitmap Heap Scan on docs
  - name: The new index is one that can answer a substring, and the planner uses it
    run: psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM docs WHERE body LIKE '%beef%'" | grep -c -E "Index Scan on [a-z_]*trgm"
    expect: "1"
solution: |
  cd ~/lab/getting-started/when-not-to-use-sql
  psql -c "EXPLAIN (COSTS OFF) SELECT id FROM docs WHERE body LIKE '%beef%'"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM docs WHERE body LIKE '%beef%'" | head -1 > plan-before.txt
  psql -c "CREATE EXTENSION IF NOT EXISTS pg_trgm"
  psql -c "CREATE INDEX docs_trgm_idx ON docs USING gin (body gin_trgm_ops)"
  psql -c "ANALYZE docs"
  psql -c "EXPLAIN (COSTS OFF) SELECT id FROM docs WHERE body LIKE '%beef%'"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM docs WHERE body LIKE '%beef%'" | head -1 > plan-after.txt
  cat plan-before.txt plan-after.txt
```
