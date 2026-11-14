---
id: creating-an-index
title: Creating an index
summary: "Build a secondary index over the lab's 500 product hashes with FT.CREATE: choose the keys with PREFIX and FILTER, declare the fields in SCHEMA, wait for the background scan, and see the index follow every later write without any code of yours."
minutes: 35
objectives:
  - Explain what the query engine adds to Redis, and why an index follows writes on its own
  - Create an index over hashes with `FT.CREATE ... ON HASH PREFIX ... SCHEMA`
  - Wait for the background scan with `FT.INFO`'s `percent_indexed`, and know why a search during it sees partial data
  - Narrow the documents with several prefixes and a `FILTER` expression
  - Set a default `LANGUAGE` and `SCORE`, and plan one index per family of queries
sources:
  - title: "Redis Query Engine"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/
  - title: "FT.CREATE"
    url: https://redis.io/docs/latest/commands/ft.create/
  - title: "Schema definition"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/indexing/schema-definition/
  - title: "Indexing"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/indexing/
  - title: "Query engine overview"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/administration/overview/
  - title: "Search tutorial: data modeling"
    url: https://redis.io/docs/latest/develop/get-started/search-tutorial/data-modeling/
resources:
  - title: "Search tutorial"
    url: https://redis.io/docs/latest/develop/get-started/search-tutorial/
    kind: guide
    note: "The docs' walk from a first index to aggregations, in the order this part of the course takes."
  - title: "Search tutorial: indexing"
    url: https://redis.io/docs/latest/develop/get-started/search-tutorial/indexing/
    kind: guide
    note: "The same FT.CREATE steps on a bicycle shop dataset."
  - title: "Indexing: interactive demo"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/indexing/interactive-demo/
    kind: guide
    note: "A browser playground for FT.CREATE, for trying a schema without a server."
  - title: "Query engine administration"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/administration/
    kind: reference
    note: "How the engine stores its indexes, and the design notes behind them."
  - title: "Query engine design"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/administration/design/
    kind: reference
    note: "The inverted index, the document table and the numeric trees, for readers who want the internals."
---

## What an index adds

Every lookup so far named a key: `HGET product:1 price` works because you know `product:1`. "Office products under 100" names no key. Without an index the only way to answer it is to `SCAN` all the keys, read each one, and test it in the client, which reads the whole dataset for every question.

The **query engine**, built into Redis since 8.0, keeps secondary indexes over hashes and JSON documents. You declare which keys an index covers and which fields it reads. From then on Redis updates the index inside every write to those keys, so a query reads the index and never scans. Your code keeps writing with `HSET` and `JSON.SET`; nothing in it changes.

The lab has 500 product hashes:

```console runnable
$ redis-cli HGETALL product:1
 1) "name"
 2) "Tyrell quiet ergonomic chair"
 3) "category"
 4) "office"
 5) "brand"
 6) "Tyrell"
 7) "color"
 8) "red"
 9) "price"
10) "891.33"
11) "rating"
12) "4.0"
13) "stock"
14) "3"
15) "description"
16) "A quiet red ergonomic chair from Tyrell, made for everyday use."

$ redis-cli FT._LIST
(empty array)
```

`FT._LIST` lists the indexes, and there are none yet.

## FT.CREATE

`FT.CREATE index ON HASH PREFIX count prefix... SCHEMA field type [options] ...` creates an index:

```console runnable
$ redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT WEIGHT 2 description TEXT category TAG brand TAG color TAG price NUMERIC SORTABLE rating NUMERIC stock NUMERIC
OK
```

Read it in three parts:

- `ON HASH` says the documents are hashes. `ON JSON` indexes JSON documents, which a later lesson in this module covers.
- `PREFIX 1 product:` covers every key that starts with `product:`, one prefix. Keys created later with that prefix join the index too.
- `SCHEMA` lists the fields to index, each with a type. `TEXT` is full text, split into words; `WEIGHT 2` makes a match in `name` count twice as much as one in `description`. `TAG` is an exact value, like a category. `NUMERIC` holds numbers for ranges, and `SORTABLE` keeps a copy for fast sorting. The next lesson covers every type.

Fields you do not list are not indexed but stay in the hash, and a search can still return them.

## The background scan

`FT.CREATE` returned at once, but 500 products already existed. Redis indexes existing keys in the background, a slice at a time, so the server keeps answering while it works. `FT.INFO` reports the progress; ask it straight away:

```console runnable
$ redis-cli FT.INFO products | grep -A1 -E '^(num_docs|indexing|percent_indexed)$'
num_docs
13
--
indexing
1
percent_indexed
0.0268163392578734
```

This run caught the scan early, with only a handful of the 500 products indexed. `indexing` is 1 while the scan runs and `percent_indexed` climbs from 0 to 1; your numbers will differ, because they depend on how far the scan got. The scan reads the whole keyspace, not just `product:` keys, because only reading a key's name tells it whether the prefix matches. On a large database that takes a while, and **a search during it sees only the part already indexed**. Scripts that create an index and query it should wait for `percent_indexed` to reach 1:

```console runnable
$ until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done; echo indexed
indexed

$ redis-cli FT.INFO products | grep -A1 '^num_docs$'
num_docs
500
```

## A first search

`FT.SEARCH index query` runs a query. The query language has a module of its own, next; three forms are enough here: a word, a tag in braces, and a numeric range in brackets:

```console runnable
$ redis-cli FT.SEARCH products '@category:{office} @price:[0 100]' LIMIT 0 2 RETURN 2 name price
1) (integer) 3
2) "product:291"
3) 1) "name"
   2) "Initech compact standing desk"
   3) "price"
   4) "75.78"
4) "product:365"
5) 1) "name"
   2) "Initech compact standing desk"
   3) "price"
   4) "12.93"
```

The first element is the total number of matches, 3. Then come pairs of key and fields, as many as `LIMIT 0 2` allows. `RETURN 2 name price` asked for two fields instead of the whole hash. `LIMIT 0 0` returns only the count:

```console runnable
$ redis-cli FT.SEARCH products 'chair' LIMIT 0 0
1) (integer) 19
```

## The index follows writes

Change a product with an ordinary `HSET` and the next search sees it. No reindex step exists:

```console runnable
$ redis-cli HSET product:1 category garden
(integer) 0

$ redis-cli FT.SEARCH products '@category:{garden} @name:ergonomic' RETURN 1 name
1) (integer) 1
2) "product:1"
3) 1) "name"
   2) "Tyrell quiet ergonomic chair"

$ redis-cli HSET product:9000 name 'Stark folding garden chair' category garden price 49 rating 4.5 stock 7
(integer) 5

$ redis-cli FT.SEARCH products '@category:{garden} @name:chair' LIMIT 0 0
1) (integer) 2

$ redis-cli DEL product:9000
(integer) 1

$ redis-cli FT.SEARCH products '@category:{garden} @name:chair' LIMIT 0 0
1) (integer) 1
```

The update ran inside the `HSET`, before Redis replied, so a client that writes and then searches always sees its own write.

## Several prefixes, and FILTER

`PREFIX` takes any number of prefixes. `FILTER` adds an expression every document must pass to be indexed. This index holds only office products with stock:

```console runnable
$ redis-cli FT.CREATE instock ON HASH PREFIX 1 product: FILTER '@stock > 0 && @category == "office"' SCHEMA name TEXT stock NUMERIC
OK

$ until [ "$(redis-cli FT.INFO instock | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.INFO instock | grep -A1 '^num_docs$'
num_docs
86
```

The filter is checked again on every write, so a product whose stock drops to 0 leaves the index, and comes back when it is restocked. With no `PREFIX` at all an index covers every hash in the database, which is rarely what you want.

## Language and score

Two more options set defaults for the whole index. `LANGUAGE` chooses the stemmer, which turns words into their roots (Portuguese here instead of the default English), and `SCORE` sets the default document score that ranking multiplies in:

```console runnable
$ redis-cli FT.CREATE produtos ON HASH PREFIX 1 product: LANGUAGE portuguese SCORE 0.5 SCHEMA name TEXT
OK

$ redis-cli FT._LIST
1) produtos
2) products
3) instock
```

`LANGUAGE_FIELD` and `SCORE_FIELD` read them per document from a field instead. Stemming and scoring come with the query language, in the next module.

## Designing indexes

An index costs memory and makes every write to its keys a little slower, so index what you query, not every field. Plan from the queries: list the questions the application asks, then make an index whose fields answer them. The docs' [data modeling](https://redis.io/docs/latest/develop/get-started/search-tutorial/data-modeling/) page works this through for a shop. Several indexes may cover the same keys, as `products`, `instock` and `produtos` do here.

```mistakes
- **Searching straight after FT.CREATE in a script.** The scan runs in the background; wait for percent_indexed to reach 1.
- **Leaving out PREFIX.** The index then covers every hash in the database.
- **Expecting a field missing from SCHEMA to be searchable.** It can be returned, not queried.
- **Running a reindex job after writes.** Redis updates the index inside each write.
- **Indexing every field "just in case".** Each indexed field costs memory and write time.
```

## Practice

```quiz
id: ci-scan
question: You create an index on a database of 10 million keys and search at once. What can happen?
options:
  - The search waits for the scan
  - text: The search returns only what the background scan has indexed so far
    correct: true
  - FT.CREATE blocks until the scan ends
  - The search fails
explain: Wait for percent_indexed to reach 1.
```

```quiz
id: ci-follow
question: A product's category changes with HSET. What must the application do for the index?
options:
  - Call FT.ADD
  - Drop and recreate the index
  - text: Nothing; Redis updates the index inside the write
    correct: true
  - Call FT.ALTER
explain: Indexes follow writes to the keys they cover.
```

```quiz
id: ci-filter
question: An index has FILTER '@stock > 0'. A product's stock drops to 0. What happens?
options:
  - It stays in the index
  - text: It leaves the index, and returns when stock rises again
    correct: true
  - The write is refused
  - The index is rebuilt
explain: The filter is checked on every write.
```

```task
id: ci-users
title: Index the users
goal: |
  Create an index named `users` over the `user:` hashes, with `name` as TEXT, `country` and `plan` as TAG, and `visits` as NUMERIC. Wait for its scan, then write the number of users on the `team` plan, as `FT.SEARCH users '@plan:{team}' LIMIT 0 0` prints it, to `~/lab/team.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli FT.CREATE users ON HASH PREFIX 1 user: SCHEMA name TEXT country TAG plan TAG visits NUMERIC`"
  - "Wait with `until [ \"$(redis-cli FT.INFO users | grep -A1 '^percent_indexed$' | tail -1)\" = 1 ]; do sleep 0.1; done`."
checks:
  - name: the index covers 200 users
    run: i=0; until [ "$(redis-cli FT.INFO users 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.INFO users | grep -A1 '^num_docs$' | tail -1
    expect: "200"
  - name: plan is a TAG field
    run: redis-cli FT.INFO users | grep -A5 '^plan$' | grep -x -c TAG
    expect: "1"
  - name: team.txt holds the team count
    run: test "$(cat /home/learner/lab/team.txt)" = "$(redis-cli FT.SEARCH users '@plan:{team}' LIMIT 0 0)" && echo match
    expect: match
solution: |
  redis-cli FT.CREATE users ON HASH PREFIX 1 user: SCHEMA name TEXT country TAG plan TAG visits NUMERIC
  until [ "$(redis-cli FT.INFO users | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
  redis-cli FT.SEARCH users '@plan:{team}' LIMIT 0 0 > ~/lab/team.txt
```

```task
id: ci-regulars
title: Only the frequent visitors
goal: |
  Create an index named `regulars` over the `user:` hashes that holds only users with more than 20 `visits`, with `name` as TEXT and `visits` as NUMERIC.
hints:
  - "`FILTER '@visits > 20'` goes before `SCHEMA`."
checks:
  - name: every indexed user has more than 20 visits
    run: i=0; until [ "$(redis-cli FT.INFO regulars 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.SEARCH regulars '@visits:[-inf 20]' LIMIT 0 0
    expect: "0"
  - name: the index is not empty
    run: n=$(redis-cli FT.INFO regulars | grep -A1 '^num_docs$' | tail -1); [ "$n" -gt 0 ] && echo some || echo none
    expect: some
  - name: the index has a filter
    run: redis-cli FT.INFO regulars | grep -A1 '^filter$' | tail -1
    match: '.*@visits.*'
solution: |
  redis-cli FT.CREATE regulars ON HASH PREFIX 1 user: FILTER '@visits > 20' SCHEMA name TEXT visits NUMERIC
```
