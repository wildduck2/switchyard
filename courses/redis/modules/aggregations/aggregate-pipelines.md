---
id: aggregate-pipelines
title: Aggregate pipelines
summary: "Turn matching documents into reports with FT.AGGREGATE: a query picks the rows, then a pipeline of steps groups them with GROUPBY, computes per group with REDUCE functions (COUNT, SUM, AVG, MIN, MAX, COUNT_DISTINCT, QUANTILE, STDDEV, TOLIST, FIRST_VALUE, RANDOM_SAMPLE), sorts with SORTBY and pages with LIMIT, loading fields with LOAD where needed."
minutes: 40
objectives:
  - Explain how FT.AGGREGATE differs from FT.SEARCH, and read its reply
  - Group rows with `GROUPBY` on one or several fields, or on none for a total
  - Compute per group with every `REDUCE` function, and name results with `AS`
  - Sort by several fields with `SORTBY`, keep the top rows with `MAX`, and page with `LIMIT`
  - Bring fields into the pipeline with `LOAD`, and know which fields are there without it
sources:
  - title: "FT.AGGREGATE"
    url: https://redis.io/docs/latest/commands/ft.aggregate/
  - title: "Aggregations"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/aggregations/
  - title: "Aggregation syntax"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/aggregations-syntax/
  - title: "Aggregation queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/aggregation/
resources:
  - title: "Search tutorial: aggregation"
    url: https://redis.io/docs/latest/develop/get-started/search-tutorial/aggregation/
    kind: guide
    note: "The same pipeline steps on the tutorial's bicycle shop."
---

## Search returns documents; aggregate returns rows

`FT.SEARCH` answers "which documents match". `FT.AGGREGATE` answers "what do the matching documents add up to": how many products per category, the average price per brand, the total stock value. It runs the query, turns each match into a **row**, and passes the rows through a pipeline of steps written after the query, in order.

An index with the fields to group and compute on, all `SORTABLE`, which matters below:

```console runnable
$ redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE brand TAG SORTABLE color TAG price NUMERIC SORTABLE rating NUMERIC SORTABLE stock NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

## GROUPBY and COUNT

`GROUPBY count @field...` makes one row per distinct value, and each `REDUCE function nargs args... AS name` computes a value for the group:

```console runnable
$ redis-cli FT.AGGREGATE products '*' GROUPBY 1 @category REDUCE COUNT 0 AS n SORTBY 2 @n DESC
1) (integer) 6
2) 1) "category"
   2) "outdoor"
   3) "n"
   4) "88"
3) 1) "category"
   2) "office"
   3) "n"
   4) "87"
4) 1) "category"
   2) "garden"
   3) "n"
   4) "84"
5) 1) "category"
   2) "kitchen"
   3) "n"
   4) "84"
6) 1) "category"
   2) "bikes"
   3) "n"
   4) "81"
7) 1) "category"
   2) "audio"
   3) "n"
   4) "76"
```

The first element is the number of rows, six categories, and each row lists its fields and values. Fields in an aggregation are written with `@`. `COUNT` takes no arguments, hence `0`. `SORTBY 2 @n DESC` sorts by the count; its number counts the words after it, `@n` and `DESC`.

## The REDUCE functions

Several reducers can run in one group. `GROUPBY 0` makes a single group of everything, for totals:

```console runnable
$ redis-cli FT.AGGREGATE products '*' GROUPBY 1 @category REDUCE COUNT 0 AS n REDUCE AVG 1 @price AS avg REDUCE MAX 1 @price AS max SORTBY 2 @avg DESC LIMIT 0 2
1) (integer) 6
2) 1) "category"
   2) "garden"
   3) "n"
   4) "84"
   5) "avg"
   6) "1333.26821429"
   7) "max"
   8) "2482.65"
3) 1) "category"
   2) "audio"
   3) "n"
   4) "76"
   5) "avg"
   6) "1300.02592105"
   7) "max"
   8) "2474.52"

$ redis-cli FT.AGGREGATE products '*' GROUPBY 0 REDUCE COUNT 0 AS products REDUCE AVG 1 @rating AS rating REDUCE SUM 1 @stock AS units
1) (integer) 1
2) 1) "products"
   2) "500"
   3) "rating"
   4) "3.0102"
   5) "units"
   6) "73080"
```

The full set of reducers:

| Reducer | Arguments | Gives |
|---|---|---|
| `COUNT` | 0 | rows in the group |
| `COUNT_DISTINCT` | 1: field | distinct values, exact |
| `COUNT_DISTINCTISH` | 1: field | distinct values, estimated with a HyperLogLog, cheaper on big groups |
| `SUM`, `AVG`, `MIN`, `MAX` | 1: field | as named |
| `STDDEV` | 1: field | standard deviation |
| `QUANTILE` | 2: field, quantile | the value at that quantile, 0.5 for the median |
| `TOLIST` | 1: field | every distinct value, as a list |
| `FIRST_VALUE` | 1, 3 or 4: field [BY field [ASC/DESC]] | the field's value from the first row, optionally of an order |
| `RANDOM_SAMPLE` | 2: field, size | up to that many values, picked at random |

```console runnable
$ redis-cli FT.AGGREGATE products '@category:{audio}' GROUPBY 1 @category REDUCE COUNT_DISTINCT 1 @brand AS brands REDUCE QUANTILE 2 @price 0.5 AS median REDUCE STDDEV 1 @price AS sd REDUCE FIRST_VALUE 4 @name BY @price DESC AS priciest
1) (integer) 1
2)  1) "category"
    2) "audio"
    3) "brands"
    4) "8"
    5) "median"
    6) "1263.43"
    7) "sd"
    8) "653.28705724"
    9) "priciest"
   10) "Tyrell durable wireless headphones"

$ redis-cli FT.AGGREGATE products '@category:{audio}' GROUPBY 1 @category REDUCE TOLIST 1 @brand AS brands
1) (integer) 1
2) 1) "category"
   2) "audio"
   3) "brands"
   4) 1) "acme"
      2) "stark"
      3) "tyrell"
      4) "northwind"
      5) "umbrella"
      6) "globex"
      7) "initech"
      8) "wayne"
```

The brands came back in lower case. A sortable TAG or TEXT value is stored normalized, lower-cased, and an aggregation reads that copy; `UNF` on the field keeps the original. `FIRST_VALUE ... BY @price DESC` gave the name of the most expensive audio product, a "top item per group" in one step.

## Grouping by several fields

`GROUPBY` with several fields makes one row per combination:

```console runnable
$ redis-cli FT.AGGREGATE products '*' GROUPBY 2 @category @brand REDUCE COUNT 0 AS n SORTBY 2 @n DESC LIMIT 0 3
1) (integer) 48
2) 1) "category"
   2) "bikes"
   3) "brand"
   4) "globex"
   5) "n"
   6) "18"
3) 1) "category"
   2) "bikes"
   3) "brand"
   4) "umbrella"
   5) "n"
   6) "15"
4) 1) "category"
   2) "outdoor"
   3) "brand"
   4) "wayne"
   5) "n"
   6) "15"
```

Six categories times eight brands gave 48 rows, and `LIMIT 0 3` kept the top three.

## SORTBY, MAX and LIMIT

`SORTBY` takes several fields, each optionally with `ASC` or `DESC`. `MAX n` keeps only the first `n` rows of the sort, which lets the engine keep a small heap instead of sorting everything. `LIMIT offset count` pages, as in `FT.SEARCH`:

```console runnable
$ redis-cli FT.AGGREGATE products '*' SORTBY 4 @category ASC @price DESC MAX 3
1) (integer) 500
2) 1) "category"
   2) "audio"
   3) "price"
   4) "2474.52"
3) 1) "category"
   2) "audio"
   3) "price"
   4) "2472.19"
4) 1) "category"
   2) "audio"
   3) "price"
   4) "2413.34"
```

Steps run in the order written, and each sees only what the step before produced. A `SORTBY` before `GROUPBY` sorts documents; one after sorts groups. A field a step dropped is gone for the steps after it.

## LOAD

Rows start with only the fields the engine has in memory: the `SORTABLE` fields. Any other field must be read from the document with `LOAD count @field...`, which costs a read per row:

```console runnable
$ redis-cli FT.AGGREGATE products '@category:{office}' LOAD 2 @name @color SORTBY 2 @price DESC LIMIT 0 2
1) (integer) 87
2) 1) "name"
   2) "Northwind premium ergonomic chair"
   3) "color"
   4) "green"
   5) "price"
   6) "2498.47"
3) 1) "name"
   2) "Globex professional monitor arm"
   3) "color"
   4) "white"
   5) "price"
   6) "2420"

$ redis-cli FT.AGGREGATE products '*' GROUPBY 1 @color REDUCE COUNT 0 AS n LIMIT 0 1
1) (integer) 7
2) 1) "color"
   2) "silver"
   3) "n"
   4) "68"

$ redis-cli FT.AGGREGATE products '*' APPLY 'upper(@color)' AS c LIMIT 0 1
(error) SEARCH_PROP_NOT_FOUND Property not loaded nor in pipeline: `color`
```

`GROUPBY` reads a field that is not in the row from the document by itself, so grouping by `color` worked. `APPLY` and `FILTER` do not: they see only what is in the row, so `upper(@color)` failed until `LOAD 1 @color` comes before it. `LOAD *` loads every field, the slowest choice. Making a field you aggregate on `SORTABLE` avoids the reads altogether.

```mistakes
- **APPLYing to a field that is not SORTABLE without LOAD.** It fails with "Property not loaded nor in pipeline".
- **Counting the words wrong after GROUPBY, REDUCE, SORTBY or LOAD.** Each number counts the arguments that follow.
- **Expecting original case from a sortable tag.** Values are normalized; add UNF to keep them.
- **Writing SORTBY before the GROUPBY you meant to sort.** Steps run in order.
- **Using LOAD * on a large result.** It reads every field of every row.
```

## Practice

```quiz
id: ap-total
question: Which pipeline gives the total stock of all products in one row?
options:
  - GROUPBY 1 @stock REDUCE SUM 0
  - text: GROUPBY 0 REDUCE SUM 1 @stock AS units
    correct: true
  - REDUCE SUM 1 @stock
  - LOAD 1 @stock
explain: GROUPBY 0 makes one group of everything.
```

```quiz
id: ap-load
question: Why does APPLY 'upper(@color)' fail when color is a plain TAG?
options:
  - TAG fields cannot be changed
  - text: Only SORTABLE fields are in the rows until LOAD reads others
    correct: true
  - color needs quotes
  - APPLY needs a GROUPBY
explain: LOAD 1 @color first, or make it SORTABLE.
```

```quiz
id: ap-distinctish
question: When is COUNT_DISTINCTISH better than COUNT_DISTINCT?
options:
  - When exact numbers matter
  - text: For large groups, where an estimate is enough and memory matters
    correct: true
  - For numeric fields only
  - Never
explain: It uses a HyperLogLog.
```

```task
id: ap-brands
title: Average rating per brand
goal: |
  Create the `products` index of this lesson if it does not exist, then write the brand with the highest average `rating` and that average, as the first row of `FT.AGGREGATE ... GROUPBY 1 @brand REDUCE AVG 1 @rating AS avg SORTBY 2 @avg DESC LIMIT 0 1` prints it with `--raw`, to `~/lab/brand.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX products >/dev/null 2>&1
  redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE brand TAG SORTABLE color TAG price NUMERIC SORTABLE rating NUMERIC SORTABLE stock NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli --raw FT.AGGREGATE products '*' GROUPBY 1 @brand REDUCE AVG 1 @rating AS avg SORTBY 2 @avg DESC LIMIT 0 1 > ~/lab/brand.txt`"
checks:
  - name: brand.txt matches the aggregation
    run: test "$(cat /home/learner/lab/brand.txt)" = "$(redis-cli --raw FT.AGGREGATE products '*' GROUPBY 1 @brand REDUCE AVG 1 @rating AS avg SORTBY 2 @avg DESC LIMIT 0 1)" && grep -x -c avg /home/learner/lab/brand.txt
    expect: "1"
solution: |
  redis-cli --raw FT.AGGREGATE products '*' GROUPBY 1 @brand REDUCE AVG 1 @rating AS avg SORTBY 2 @avg DESC LIMIT 0 1 > ~/lab/brand.txt
```

```task
id: ap-colors
title: Products per color
goal: |
  Using the `products` index, where `color` is a TAG that is not sortable, write the number of office products per color, most first, as `FT.AGGREGATE` prints it with `--raw`, to `~/lab/colors.txt`. Name the count `n`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX products >/dev/null 2>&1
  redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE brand TAG SORTABLE color TAG price NUMERIC SORTABLE rating NUMERIC SORTABLE stock NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`GROUPBY` reads `color` from the document by itself; `LOAD 1 @color` first does no harm."
  - "`redis-cli --raw FT.AGGREGATE products '@category:{office}' LOAD 1 @color GROUPBY 1 @color REDUCE COUNT 0 AS n SORTBY 2 @n DESC`"
checks:
  - name: seven colors listed
    run: grep -x -c n /home/learner/lab/colors.txt
    expect: "7"
  - name: the counts add up to the office products
    run: awk 'p {s += $1} {p = ($0 == "n")} END {print s}' /home/learner/lab/colors.txt
    expect: "87"
solution: |
  redis-cli --raw FT.AGGREGATE products '@category:{office}' LOAD 1 @color GROUPBY 1 @color REDUCE COUNT 0 AS n SORTBY 2 @n DESC > ~/lab/colors.txt
```
