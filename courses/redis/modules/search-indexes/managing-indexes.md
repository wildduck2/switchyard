---
id: managing-indexes
title: Managing indexes
summary: "Run indexes in production: read FT.INFO, add fields with FT.ALTER, drop an index with or without its documents, swap a rebuilt index in under an alias with FT.ALIASADD, FT.ALIASUPDATE, FT.ALIASDEL and FT.ALIASLIST, and know how expiry, transactions and the garbage collector touch an index. Meet the legacy document commands, FT.ADD, FT.SAFEADD, FT.GET, FT.MGET, FT.DEL and FT.DROP, and why they are dangerous."
minutes: 35
objectives:
  - Read an index's definition, size, progress and failures with `FT.INFO`
  - Add fields to a live index with `FT.ALTER`, with and without a rescan
  - Drop an index with `FT.DROPINDEX`, and with `DD` drop its documents too
  - Rebuild an index behind an alias with `FT.ALIASADD`, `FT.ALIASUPDATE`, `FT.ALIASDEL` and `FT.ALIASLIST`
  - Explain how expiry, MULTI and the garbage collector interact with an index
  - Recognize the legacy `FT.ADD`, `FT.SAFEADD`, `FT.GET`, `FT.MGET`, `FT.DEL` and `FT.DROP`, and what each does to data
sources:
  - title: "FT.INFO"
    url: https://redis.io/docs/latest/commands/ft.info/
  - title: "FT.ALTER"
    url: https://redis.io/docs/latest/commands/ft.alter/
  - title: "FT.DROPINDEX"
    url: https://redis.io/docs/latest/commands/ft.dropindex/
  - title: "FT.ALIASADD"
    url: https://redis.io/docs/latest/commands/ft.aliasadd/
  - title: "Index management best practices"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/best-practices/index-mgmt-best-practices/
  - title: "Indexing internals"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/administration/indexing/
  - title: "Garbage collection"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/administration/gc/
  - title: "Key and field expiration"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/expiration/
  - title: "Transactions and the query engine"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/transactions/
resources:
  - title: "Deprecated features"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/deprecated/
    kind: reference
    note: "The list of removed and deprecated query engine features, with what replaced each."
  - title: "Payloads (deprecated)"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/deprecated/payloads/
    kind: reference
    note: "The per-document binary payload that FT.ADD could attach, kept for old code."
  - title: "Developer notes (deprecated)"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/deprecated/development/
    kind: reference
    note: "Build and debug notes from when the engine shipped as the RediSearch module."
---

## FT.INFO

Start with an index over the products:

```console runnable
$ redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG price NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

`FT.INFO index` returns a long list of name and value pairs: the definition, then sizes, then progress and errors. Piped, `redis-cli` prints one item per line, so `grep -A1` picks a field and its value:

```console runnable
$ redis-cli FT.INFO products | head -12
index_name
products
index_options

index_definition
key_type
HASH
prefixes
product:
default_score
1
indexes_all

$ redis-cli FT.INFO products | grep -A1 -E '^(num_docs|num_terms|num_records|total_index_memory_sz_mb|hash_indexing_failures|indexing|percent_indexed|number_of_uses)$'
num_docs
500
--
num_terms
92
num_records
3552
--
total_index_memory_sz_mb
0.1175994873046875
--
hash_indexing_failures
0
--
indexing
0
percent_indexed
1
number_of_uses
5
```

The fields to watch:

- `num_docs` is how many documents the index holds, and `num_terms` how many distinct words.
- `total_index_memory_sz_mb` is the index's own memory, separate from the hashes.
- `hash_indexing_failures` counts documents that could not be indexed, as the field types lesson showed.
- `indexing` and `percent_indexed` show a background scan.
- `number_of_uses` counts the operations that have used the index, a rough sign of whether anything still queries it.

## FT.ALTER

`FT.ALTER index SCHEMA ADD field type [options]` adds fields to a live index. Existing documents are rescanned in the background so the new field covers them:

```console runnable
$ redis-cli FT.ALTER products SCHEMA ADD brand TAG
OK

$ until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH products '@brand:{Tyrell}' LIMIT 0 0
1) (integer) 62

$ redis-cli FT.ALTER products SKIPINITIALSCAN SCHEMA ADD color TAG
OK

$ redis-cli FT.SEARCH products '@color:{red}' LIMIT 0 0
1) (integer) 0

$ redis-cli FT.ALTER products SCHEMA ADD name TAG
(error) SEARCH_QUERY_BAD Duplicate field in schema - name
```

`SKIPINITIALSCAN` skips the rescan, so only documents written from now on carry the new field; `FT.CREATE` takes the same option. `FT.ALTER` only adds: it cannot change a field's type or options, or remove one. Changing a field means building a new index.

## Dropping an index

`FT.DROPINDEX index` deletes the index and leaves the documents. `DD` ("delete documents") deletes every document in the index too:

```console runnable
$ redis-cli FT.CREATE tmp ON HASH PREFIX 1 scratch: SCHEMA a TEXT
OK

$ redis-cli HSET scratch:1 a hello
(integer) 1

$ redis-cli FT.DROPINDEX products
OK

$ redis-cli EXISTS product:1
(integer) 1

$ redis-cli FT.DROPINDEX tmp DD
OK

$ redis-cli EXISTS scratch:1
(integer) 0
```

`DD` is the fast way to clear a set of documents and is just as fast at clearing the wrong one; type it with care.

## Rebuilding behind an alias

Because `FT.ALTER` cannot change a field, a schema change means a new index. Doing that without downtime takes an **alias**: a second name that points at an index. The application queries the alias, and you move the alias once the new index is ready:

```console runnable
$ redis-cli FT.CREATE products_v1 ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG
OK

$ redis-cli FT.ALIASADD shop products_v1
OK

$ until [ "$(redis-cli FT.INFO products_v1 | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH shop '@category:{office}' LIMIT 0 0
1) (integer) 87

$ redis-cli FT.CREATE products_v2 ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG price NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO products_v2 | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.ALIASUPDATE shop products_v2
OK

$ redis-cli FT.SEARCH shop '@category:{office} @price:[0 50]' LIMIT 0 0
1) (integer) 2

$ redis-cli FT.ALIASLIST products_v2
1) "shop"

$ redis-cli FT.DROPINDEX products_v1
OK
```

`FT.ALIASUPDATE` moves an alias, or creates it, in one step, so no query ever finds the alias missing. Both indexes covered the same keys while the new one was built, which costs memory and write time for a while. `FT.ALIASLIST index` (8.10) lists the aliases of an index, and `FT.ALIASDEL alias` removes one:

```console runnable
$ redis-cli FT.ALIASDEL shop
OK

$ redis-cli FT.ALIASLIST products_v2
(empty array)
```

The docs' [index management best practices](https://redis.io/docs/latest/develop/ai/search-and-query/best-practices/index-mgmt-best-practices/) recommend aliases from the start, even for an index you do not plan to change.

## Expiry, transactions and garbage collection

- **Expiry.** A key that expires leaves the index when Redis deletes it, as the example below shows. A hash field that expires with `HEXPIRE` (from [[hashes]]) leaves the index the same way, field by field.
- **Transactions.** Writes inside `MULTI` and `EXEC` update the index as they run, so a search after `EXEC` sees all of them.
- **Garbage collection.** Deleting or changing a document leaves stale entries in the inverted index. A background garbage collector removes them a little at a time, so index memory falls some time after a mass delete, not at once.

```console runnable
$ redis-cli FT.CREATE notes ON HASH PREFIX 1 note: SCHEMA body TEXT
OK

$ redis-cli HSET note:1 body 'remember the milk'
(integer) 1

$ redis-cli PEXPIRE note:1 50
(integer) 1

$ until [ "$(redis-cli EXISTS note:1)" = 0 ]; do sleep 0.05; done; redis-cli FT.SEARCH notes milk
1) (integer) 0
```

## The legacy document commands

Before 2.0 the engine kept its own copy of each document, and documents were written with FT commands instead of `HSET`. Those commands still run in 8.10 for old code, and they behave in ways that surprise:

```console runnable
$ redis-cli FT.ADD notes note:2 1.0 FIELDS body 'buy bread'
OK

$ redis-cli HGETALL note:2
1) "body"
2) "buy bread"

$ redis-cli FT.SAFEADD notes note:3 1.0 FIELDS body 'call home'
OK

$ redis-cli FT.GET notes note:2
1) "body"
2) "buy bread"

$ redis-cli FT.MGET notes note:2 note:3
1) 1) "body"
   2) "buy bread"
2) 1) "body"
   2) "call home"

$ redis-cli FT.DEL notes note:2
(integer) 1

$ redis-cli EXISTS note:2
(integer) 0

$ redis-cli FT.DROP notes
OK

$ redis-cli EXISTS note:3
(integer) 0
```

- `FT.ADD` and `FT.SAFEADD` write a hash, the same as `HSET`. They write it even when the key is outside the index's prefix, and then the index never sees it.
- `FT.GET` and `FT.MGET` read hashes, like `HGETALL`.
- `FT.DEL` deletes the **document**, not only its index entry.
- `FT.DROP` drops the index **and its documents**, unless you add `KEEPDOCS`. It is `FT.DROPINDEX ... DD` with the danger reversed.

Use `HSET`, `HGETALL`, `DEL` and `FT.DROPINDEX`. `FT.SYNADD` is gone and replies "No longer supported, use FT.SYNUPDATE". The [deprecated features](https://redis.io/docs/latest/develop/ai/search-and-query/deprecated/) page lists the rest, including the per-document payloads `FT.ADD` could attach.

```mistakes
- **Expecting FT.ALTER to change a field.** It only adds; rebuild under an alias instead.
- **Dropping with FT.DROP.** It deletes the documents unless KEEPDOCS; use FT.DROPINDEX.
- **Calling FT.DEL to unindex a document.** It deletes the key.
- **Pointing the application at the real index name.** Query an alias, so a rebuild needs no deploy.
- **Expecting index memory to fall the moment documents go.** The garbage collector frees it gradually.
```

## Practice

```quiz
id: mi-alter
question: A field indexed as TEXT must become TAG. What do you do?
options:
  - FT.ALTER index SCHEMA MODIFY field TAG
  - FT.ALTER index SCHEMA ADD field TAG
  - text: Build a new index with the field as TAG, then move an alias to it
    correct: true
  - Drop the field with FT.ALTER
explain: FT.ALTER only adds fields, and a name may appear once.
```

```quiz
id: mi-drop
question: Which command removes an index and keeps every document?
options:
  - FT.DROP index
  - text: FT.DROPINDEX index
    correct: true
  - FT.DROPINDEX index DD
  - FT.DEL index
explain: FT.DROP deletes the documents unless KEEPDOCS.
```

```quiz
id: mi-alias
question: Why query an alias rather than the index name?
options:
  - Aliases are faster
  - text: A rebuilt index can take over the alias in one step, with no change to the application
    correct: true
  - Aliases cache results
  - Only aliases support SORTBY
explain: FT.ALIASUPDATE moves it atomically.
```

```task
id: mi-swap
title: Swap an index under an alias
goal: |
  The alias `catalog` points at the index `cat_v1`, which has no `price` field. Create `cat_v2` over the same `product:` hashes with `name` as TEXT, `category` as TAG and `price` as NUMERIC, wait for its scan, move the alias `catalog` to it, and drop `cat_v1` without deleting any product.
setup: |
  redis-cli FT.DROPINDEX cat_v2 >/dev/null 2>&1
  redis-cli FT.DROPINDEX cat_v1 >/dev/null 2>&1
  redis-cli FT.CREATE cat_v1 ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG >/dev/null
  redis-cli FT.ALIASADD catalog cat_v1 >/dev/null
hints:
  - "`redis-cli FT.CREATE cat_v2 ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG price NUMERIC`"
  - "`redis-cli FT.ALIASUPDATE catalog cat_v2`, then `redis-cli FT.DROPINDEX cat_v1`."
checks:
  - name: the alias answers a price query
    run: i=0; until [ "$(redis-cli FT.INFO cat_v2 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.SEARCH catalog '@price:[0 +inf]' LIMIT 0 0
    expect: "500"
  - name: cat_v1 is gone
    run: redis-cli FT._LIST | grep -x -c cat_v1
    expect: "0"
  - name: the products are still there
    run: redis-cli EXISTS product:1 product:500
    expect: "2"
solution: |
  redis-cli FT.CREATE cat_v2 ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG price NUMERIC
  until [ "$(redis-cli FT.INFO cat_v2 | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
  redis-cli FT.ALIASUPDATE catalog cat_v2
  redis-cli FT.DROPINDEX cat_v1
```

```task
id: mi-clear
title: Clear a batch
goal: |
  An index named `imports` covers the 50 `import:` hashes from a bad import. Delete the index and every one of those hashes with one command, leaving every other key alone.
setup: |
  redis-cli FT.DROPINDEX imports DD >/dev/null 2>&1
  for i in $(seq 1 50); do redis-cli HSET import:$i row $i >/dev/null; done
  redis-cli FT.CREATE imports ON HASH PREFIX 1 import: SCHEMA row NUMERIC >/dev/null
  i=0; until [ "$(redis-cli FT.INFO imports | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`FT.DROPINDEX` takes `DD`."
checks:
  - name: no import keys are left
    run: redis-cli --scan --pattern 'import:*' | wc -l | tr -d ' '
    expect: "0"
  - name: the index is gone
    run: redis-cli FT._LIST | grep -x -c imports
    expect: "0"
  - name: the products are still there
    run: redis-cli EXISTS product:1 product:500
    expect: "2"
solution: |
  redis-cli FT.DROPINDEX imports DD
```
