---
id: field-types
title: Field types
summary: "Choose the right type for each field: TEXT for words, TAG for exact values, NUMERIC for ranges, GEO for points, GEOSHAPE for areas, VECTOR for embeddings. Then tune them with WEIGHT, NOSTEM, SEPARATOR, CASESENSITIVE, SORTABLE, NOINDEX, INDEXMISSING and INDEXEMPTY, list a tag field's values with FT.TAGVALS, and see what happens to a value of the wrong type."
minutes: 40
objectives:
  - Pick between `TEXT`, `TAG` and `NUMERIC` from the queries a field must answer
  - Index points with `GEO` and areas with `GEOSHAPE`, and query them
  - Declare a `VECTOR` field for embeddings
  - Tune fields with `WEIGHT`, `NOSTEM`, `SEPARATOR`, `CASESENSITIVE`, `SORTABLE`, `NOINDEX`, `INDEXMISSING` and `INDEXEMPTY`
  - List tag values with `FT.TAGVALS`, and find documents that failed to index
sources:
  - title: "Field and type options"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/indexing/field-and-type-options/
  - title: "Tags"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/tags/
  - title: "Geospatial indexing"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/indexing/geoindex/
  - title: "FT.TAGVALS"
    url: https://redis.io/docs/latest/commands/ft.tagvals/
---

## TEXT, TAG or NUMERIC

The type decides which questions a field can answer:

| Type | Stores | Answers |
|---|---|---|
| `TEXT` | words, lower-cased and stemmed | "descriptions that mention ergonomic chairs" |
| `TAG` | whole values, split on a separator | "category is office", "color is red or blue" |
| `NUMERIC` | numbers | "price between 10 and 100", sorting by price |

The same field behaves differently under each. Index `brand` as both TEXT and TAG to see it (one hash field may appear twice with `AS`, which names the second copy):

```console runnable
$ redis-cli FT.CREATE brands ON HASH PREFIX 1 product: SCHEMA brand AS brand_text TEXT brand AS brand_tag TAG
OK

$ until [ "$(redis-cli FT.INFO brands | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH brands '@brand_text:tyrel*' LIMIT 0 0
1) (integer) 62

$ redis-cli FT.SEARCH brands '@brand_tag:{tyrel*}' LIMIT 0 0
1) (integer) 62

$ redis-cli FT.SEARCH brands '@brand_tag:{TYRELL}' LIMIT 0 0
1) (integer) 62
```

Both find the brand, and a TAG is case-insensitive by default. The difference shows with values of several words, like a name: TEXT matches any word in it, and TAG only the whole value. Use TAG for codes, categories, statuses and IDs, and TEXT for prose people search by word.

## TEXT options

- `WEIGHT n` multiplies the field's contribution to the score; the default is 1.
- `NOSTEM` keeps words as written. By default "chairs" is indexed as its stem "chair", which suits prose and not names.
- `PHONETIC dm:en` also matches words that sound alike, by Double Metaphone in English.
- `WITHSUFFIXTRIE` speeds up `*suffix` and `*infix*` queries at the cost of memory.

## TAG options

A TAG field splits its value on a separator, a comma by default, and each part is one tag. `SEPARATOR` changes the character, and `CASESENSITIVE` keeps case:

```console runnable
$ redis-cli HSET store:1 name Baixa loc '-9.1393,38.7101' tags 'Open,Late'
(integer) 3

$ redis-cli HSET store:2 name Porto loc '-8.6110,41.1496' tags open
(integer) 3

$ redis-cli HSET store:3 name Faro loc '-7.9304,37.0194'
(integer) 2

$ redis-cli FT.CREATE stores ON HASH PREFIX 1 store: SCHEMA name TEXT SORTABLE loc GEO tags TAG CASESENSITIVE INDEXMISSING
OK

$ until [ "$(redis-cli FT.INFO stores | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH stores '@tags:{Open}' RETURN 1 name
1) (integer) 1
2) "store:1"
3) 1) "name"
   2) "Baixa"

$ redis-cli FT.TAGVALS stores tags
1) "Late"
2) "Open"
3) "open"
```

`Open` and `open` are two tags now. `FT.TAGVALS index field` lists every distinct value a TAG field holds, which is handy for building filter menus. It returns the whole set at once, so keep it for fields with few values.

## INDEXMISSING and INDEXEMPTY

Faro has no `tags` field at all. A field marked `INDEXMISSING` lets a query find documents without it, using the `ismissing()` function (query dialect 2, set with `DIALECT 2`):

```console runnable
$ redis-cli FT.SEARCH stores 'ismissing(@tags)' RETURN 1 name DIALECT 2
1) (integer) 1
2) "store:3"
3) 1) "name"
   2) "Faro"
```

`INDEXEMPTY` does the same for a field that exists with an empty value, matched by `@tags:{""}` in dialect 2. Without these options a missing or empty field simply leaves the document out of that field's matches, with no way to ask for it.

## GEO and GEOSHAPE

A `GEO` field holds a point written as `longitude,latitude`, the order [[geospatial]] uses. A query asks for points within a radius:

```console runnable
$ redis-cli FT.SEARCH stores '@loc:[-9.14 38.71 50 km]' RETURN 1 name
1) (integer) 1
2) "store:1"
3) 1) "name"
   2) "Baixa"
```

A `GEOSHAPE` field holds a polygon or point in WKT, the well-known text format. `SPHERICAL` uses longitude and latitude on the globe, and `FLAT` plain x and y coordinates, for floor plans and other flat maps. A query asks which shapes contain, are within, intersect or are disjoint from another shape:

```console runnable
$ redis-cli HSET zone:1 name 'Lisbon centre' area 'POLYGON((-9.15 38.70, -9.13 38.70, -9.13 38.72, -9.15 38.72, -9.15 38.70))'
(integer) 2

$ redis-cli HSET zone:2 name 'Porto centre' area 'POLYGON((-8.62 41.14, -8.60 41.14, -8.60 41.16, -8.62 41.16, -8.62 41.14))'
(integer) 2

$ redis-cli FT.CREATE zones ON HASH PREFIX 1 zone: SCHEMA name TEXT area GEOSHAPE SPHERICAL
OK

$ until [ "$(redis-cli FT.INFO zones | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH zones '@area:[CONTAINS $p]' PARAMS 2 p 'POINT(-9.14 38.71)' RETURN 1 name DIALECT 2
1) (integer) 1
2) "zone:1"
3) 1) "name"
   2) "Lisbon centre"
```

The point sits inside the Lisbon polygon only. `PARAMS` passes the shape as a parameter `$p`, which keeps the WKT out of the query string.

## VECTOR

A `VECTOR` field holds an embedding, a list of numbers that places a text or image in a space where similar things lie close together. The lab's 2,000 `doc:` hashes each carry a 384-number embedding in the `embedding` field, stored as raw 32-bit floats. The field declares an algorithm and then a count of the attributes that follow:

```console runnable
$ redis-cli FT.CREATE docs ON HASH PREFIX 1 doc: SCHEMA title TEXT topic TAG embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ until [ "$(redis-cli FT.INFO docs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.INFO docs | grep -A1 -E '^(num_docs|vector_index_sz_mb)$'
num_docs
2000
--
vector_index_sz_mb
3.591503143310547
```

`HNSW` builds an approximate nearest-neighbour graph; `FLAT` compares against every vector, exactly. `TYPE`, `DIM` and `DISTANCE_METRIC` must match the embeddings you store. The vector search module covers the algorithms, their tuning and the queries.

## SORTABLE and NOINDEX

`SORTABLE` keeps a copy of the value next to the document, so sorting by it does not read the hash. `NOINDEX` leaves a field out of the index while keeping it sortable, for a field you sort by but never search in:

```console runnable
$ redis-cli FT.CREATE byname ON HASH PREFIX 1 product: SCHEMA name TEXT NOINDEX SORTABLE price NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO byname | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH byname '@name:chair' LIMIT 0 0
1) (integer) 0

$ redis-cli FT.SEARCH byname '*' SORTBY price DESC LIMIT 0 1 RETURN 2 name price
1) (integer) 500
2) "product:221"
3) 1) "price"
   2) "2498.47"
   3) "name"
   4) "Northwind premium ergonomic chair"
```

`name` found nothing because it is not indexed, but every product could still be sorted, and `*` matches all documents. A sortable TEXT or TAG value is normalized (lower-cased) for sorting; `UNF` keeps it as written.

## A value of the wrong type

A NUMERIC field that receives text cannot index it. The write still succeeds, because the hash itself is fine, and the document is left out of the index. `FT.INFO` counts the failures and names the last one:

```console runnable
$ redis-cli HSET qty:1 n 5
(integer) 1

$ redis-cli HSET qty:2 n lots
(integer) 1

$ redis-cli FT.CREATE qtys ON HASH PREFIX 1 qty: SCHEMA n NUMERIC
OK

$ until [ "$(redis-cli FT.INFO qtys | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.INFO qtys | grep -A1 -E '^(num_docs|hash_indexing_failures|last indexing error|last indexing error key)$' | head -10
num_docs
1
--
hash_indexing_failures
1
--
last indexing error
SEARCH_NUMERIC_VALUE_INVALID Invalid numeric value: 'lots'
last indexing error key
qty:2
```

A rising `hash_indexing_failures` means documents are silently missing from searches; check it after loading data.

```mistakes
- **Indexing a code or category as TEXT.** It gets split and stemmed; use TAG for exact values.
- **Writing a GEO point as latitude,longitude.** It is longitude first.
- **Expecting TAG to keep case.** It folds case unless the field is CASESENSITIVE.
- **Calling FT.TAGVALS on a field with millions of values.** It returns them all at once.
- **Ignoring hash_indexing_failures.** A document of the wrong type is skipped without an error on the write.
```

## Practice

```quiz
id: ft-status
question: Which type suits an order status such as paid, shipped or refunded?
options:
  - TEXT
  - text: TAG
    correct: true
  - NUMERIC
  - VECTOR
explain: Exact values filtered by equality are tags.
```

```quiz
id: ft-noindex
question: What does NOINDEX SORTABLE on a field give you?
options:
  - A field you can search but not sort
  - text: A field you can sort by but not search
    correct: true
  - A field left out entirely
  - A case-sensitive field
explain: NOINDEX keeps it out of the index; SORTABLE keeps a copy for sorting.
```

```quiz
id: ft-failure
question: HSET writes price=abc to a document whose price is a NUMERIC field. What happens?
options:
  - HSET fails
  - text: HSET succeeds, the document is left out of the index, and hash_indexing_failures rises
    correct: true
  - The price is indexed as 0
  - The index is dropped
explain: The data is valid for a hash; only the index rejects it.
```

```task
id: ft-colors
title: List the colors
goal: |
  Create an index named `colors` over the `product:` hashes with `color` as a TAG field. Wait for its scan, then write the distinct colors, as `FT.TAGVALS` prints them, to `~/lab/colors.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli FT.CREATE colors ON HASH PREFIX 1 product: SCHEMA color TAG`"
  - "`redis-cli FT.TAGVALS colors color > ~/lab/colors.txt`"
checks:
  - name: colors.txt lists seven colors
    run: wc -l < /home/learner/lab/colors.txt | tr -d ' '
    expect: "7"
  - name: red is one of them
    run: grep -x -c red /home/learner/lab/colors.txt
    expect: "1"
solution: |
  redis-cli FT.CREATE colors ON HASH PREFIX 1 product: SCHEMA color TAG
  until [ "$(redis-cli FT.INFO colors | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
  redis-cli FT.TAGVALS colors color > ~/lab/colors.txt
```

```task
id: ft-depots
title: Depots near a point
goal: |
  The `depot:` hashes have a `loc` field holding `longitude,latitude`. Create an index named `depots` with `loc` as GEO and `name` as TEXT, so that `FT.SEARCH depots '@loc:[2.35 48.85 20 km]'` finds the Paris depots.
setup: |
  redis-cli HSET depot:1 name 'Paris Nord' loc '2.3553,48.8809' >/dev/null
  redis-cli HSET depot:2 name 'Paris Sud' loc '2.3275,48.8186' >/dev/null
  redis-cli HSET depot:3 name 'Lyon' loc '4.8357,45.7640' >/dev/null
hints:
  - "`redis-cli FT.CREATE depots ON HASH PREFIX 1 depot: SCHEMA name TEXT loc GEO`"
checks:
  - name: two depots lie within 20 km of the point
    run: i=0; until [ "$(redis-cli FT.INFO depots 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.SEARCH depots '@loc:[2.35 48.85 20 km]' LIMIT 0 0
    expect: "2"
solution: |
  redis-cli FT.CREATE depots ON HASH PREFIX 1 depot: SCHEMA name TEXT loc GEO
```
