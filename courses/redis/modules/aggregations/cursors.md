---
id: cursors
title: Cursors
summary: "Read a large aggregation in batches: WITHCURSOR returns the first batch and a cursor id, FT.CURSOR READ fetches the next ones until the id is 0, FT.CURSOR DEL frees a cursor you abandon, MAXIDLE expires one nobody reads, and FT.CURSOR GC collects idle cursors now."
minutes: 25
objectives:
  - Start a cursor with `WITHCURSOR COUNT n` and read its batches with `FT.CURSOR READ`
  - Recognize the end of a cursor, and what happens when you read past it
  - Free a cursor with `FT.CURSOR DEL`, bound its idle time with `MAXIDLE`, and collect idle ones with `FT.CURSOR GC`
  - Write a shell loop that walks every batch
sources:
  - title: "FT.CURSOR READ"
    url: https://redis.io/docs/latest/commands/ft.cursor-read/
  - title: "FT.CURSOR DEL"
    url: https://redis.io/docs/latest/commands/ft.cursor-del/
  - title: "Aggregations: cursors"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/aggregations/
---

## Why cursors

`LIMIT` pages through an aggregation, but every page reruns the whole pipeline and skips the rows before the offset. To export all 500 products, or a million, a **cursor** keeps the pipeline's state on the server and hands out the rows in batches, each read continuing where the last stopped.

```console runnable
$ redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE price NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

## WITHCURSOR

`WITHCURSOR COUNT n` returns the first `n` rows and a cursor id. With `--raw` the id is the last line, easy to keep in a shell variable:

```console runnable
$ redis-cli --raw FT.AGGREGATE products '@category:{office}' LOAD 1 @name WITHCURSOR COUNT 40 > batch1.txt; tail -1 batch1.txt
1510458272
```

The reply is a pair: the usual rows, and the cursor id. A shell loop reads batches until the id is 0, which means the rows ran out and the server has already freed the cursor:

```console runnable
$ c=$(redis-cli --raw FT.AGGREGATE products '@category:{office}' LOAD 1 @name WITHCURSOR COUNT 40 | tail -1); n=1; while [ "$c" != 0 ]; do c=$(redis-cli --raw FT.CURSOR READ products "$c" | tail -1); n=$((n + 1)); done; echo "$n batches"
3 batches
```

87 office products in batches of 40 took three reads: 40, 40 and 7. `FT.CURSOR READ index id [COUNT n]` changes the batch size for one read.

## Reading past the end

Once a read returns 0, the id is gone:

```console runnable
$ c=$(redis-cli --raw FT.AGGREGATE products '@category:{office}' LOAD 1 @name WITHCURSOR COUNT 100 | tail -1); echo "id after one read: $c"
id after one read: 0
```

All 87 rows fit in the first batch, so the cursor was finished and freed at once; there is nothing to read or delete.

## FT.CURSOR DEL and MAXIDLE

A cursor holds memory on the server until it is finished. A client that stops reading early should delete it:

```console runnable
$ c=$(redis-cli --raw FT.AGGREGATE products '*' LOAD 1 @name WITHCURSOR COUNT 10 | tail -1); redis-cli FT.CURSOR DEL products "$c"; redis-cli FT.CURSOR DEL products "$c"
OK
(error) Cursor does not exist
```

A client that crashes cannot delete anything, so every cursor also expires after `MAXIDLE` milliseconds without a read, 300,000 (five minutes) by default and at most that. `MAXIDLE` on `WITHCURSOR` sets a shorter time:

```console runnable
$ c=$(redis-cli --raw FT.AGGREGATE products '*' LOAD 1 @name WITHCURSOR COUNT 10 MAXIDLE 200 | tail -1); sleep 0.5; redis-cli FT.CURSOR READ products "$c"
(error) Cursor not found, id: 1571822082
```

`FT.CURSOR GC index 0` runs the collection of idle cursors immediately instead of waiting; it is meant for tests. `FT.INFO`'s `cursor_stats` counts the cursors open on an index.

## Batches and the pipeline

A cursor runs the pipeline as it reads, so a batch is not an exact page of the final result when the pipeline sorts: with `SORTBY` the engine must see every row before it can return the first, and the first read does that work. Cursors help most with plain `LOAD` exports and with `GROUPBY` over many groups, where the whole result would be too big for one reply.

In a cluster a cursor lives on the node that started it, so the next reads must go there. Client libraries handle this; the cluster module covers it.

```mistakes
- **Reading after the id came back 0.** The cursor is gone; start a new aggregation.
- **Abandoning a cursor without FT.CURSOR DEL.** It holds memory until MAXIDLE.
- **Paging a huge export with LIMIT.** Each page reruns the pipeline; use a cursor.
- **Expecting MAXIDLE above five minutes.** The engine's cursor settings cap it.
```

## Practice

```quiz
id: cu-end
question: FT.CURSOR READ returns rows and the id 0. What does it mean?
options:
  - An error
  - text: These are the last rows and the cursor is freed
    correct: true
  - Read again from the start
  - The cursor paused
explain: Reading 0 again fails.
```

```quiz
id: cu-idle
question: A client crashes holding a cursor. What frees it?
options:
  - Nothing
  - text: The cursor expires after MAXIDLE without a read
    correct: true
  - The next FT.SEARCH
  - FT.DROPINDEX only
explain: Five minutes by default.
```

```task
id: cu-export
title: Export every name
goal: |
  Using the `products` index, export the `name` of every product in `garden` to `~/lab/garden.txt`, one name per line, with a cursor of 25 rows per batch. Only the names go in the file.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/garden.txt
  redis-cli FT.DROPINDEX products >/dev/null 2>&1
  redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE price NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "With `--raw`, each row is `name` then the value, and the cursor id is the last line."
  - "`awk 'p {print} {p = ($0 == \"name\")}'` prints the line after each `name`."
checks:
  - name: garden.txt has every garden product
    run: wc -l < /home/learner/lab/garden.txt | tr -d ' '
    expect: "84"
  - name: the names are distinct product names
    run: grep -c -v -x name /home/learner/lab/garden.txt
    expect: "84"
solution: |
  out=$(redis-cli --raw FT.AGGREGATE products '@category:{garden}' LOAD 1 @name WITHCURSOR COUNT 25); c=$(printf '%s\n' "$out" | tail -1); printf '%s\n' "$out" | awk 'p {print} {p = ($0 == "name")}' > ~/lab/garden.txt; while [ "$c" != 0 ]; do out=$(redis-cli --raw FT.CURSOR READ products "$c"); c=$(printf '%s\n' "$out" | tail -1); printf '%s\n' "$out" | awk 'p {print} {p = ($0 == "name")}' >> ~/lab/garden.txt; done
```
