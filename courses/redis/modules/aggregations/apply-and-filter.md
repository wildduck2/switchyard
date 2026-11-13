---
id: apply-and-filter
title: APPLY and FILTER
summary: "Compute new fields in an aggregation with APPLY: arithmetic, string functions, number functions, date and time functions, and geodistance. Drop rows with FILTER, before grouping as a WHERE or after it as a HAVING, and pass values into both with PARAMS."
minutes: 35
objectives:
  - Compute a field with `APPLY expression AS name`, using arithmetic and functions
  - Use the string, number, time and geo functions of the expression language
  - Bucket values into bands with `floor` and group by the band
  - Drop rows with `FILTER`, before or after a `GROUPBY`
  - Pass values into expressions with `PARAMS`
sources:
  - title: "Aggregations: APPLY expressions"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/aggregations/
  - title: "FT.AGGREGATE"
    url: https://redis.io/docs/latest/commands/ft.aggregate/
---

## Setup

```console runnable
$ redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE brand TAG SORTABLE color TAG price NUMERIC SORTABLE rating NUMERIC SORTABLE stock NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

## APPLY

`APPLY expression AS name` adds a field to every row, computed from the fields already there. Expressions use `+ - * / % ^`, parentheses, and functions:

```console runnable
$ redis-cli FT.AGGREGATE products '*' APPLY '@price * @stock' AS value GROUPBY 1 @category REDUCE SUM 1 @value AS value SORTBY 2 @value DESC LIMIT 0 2
1) (integer) 6
2) 1) "category"
   2) "garden"
   3) "value"
   4) "17499201.8"
3) 1) "category"
   2) "bikes"
   3) "value"
   4) "16127208.25"
```

That is the stock value per category: price times units for each product, then summed per group. The `GROUPBY` keeps only its own fields and the reducers' results, so `value` had to be reduced to survive it.

## Bands

`floor` turns a price into the start of its 100-wide band, and grouping by the band gives a histogram:

```console runnable
$ redis-cli FT.AGGREGATE products '*' APPLY 'floor(@price / 100) * 100' AS band GROUPBY 1 @band REDUCE COUNT 0 AS n SORTBY 2 @band ASC LIMIT 0 4
1) (integer) 25
2) 1) "band"
   2) "0"
   3) "n"
   4) "18"
3) 1) "band"
   2) "100"
   3) "n"
   4) "20"
4) 1) "band"
   2) "200"
   3) "n"
   4) "22"
5) 1) "band"
   2) "300"
   3) "n"
   4) "9"
```

## Functions

The expression language has functions for strings, numbers, times and places. A field that is not `SORTABLE` must be loaded first, as in the last lesson:

```console runnable
$ redis-cli FT.AGGREGATE products '@category:{office}' LOAD 2 @name @color APPLY 'upper(@color)' AS c APPLY 'format("%s, %s", @name, @c)' AS label APPLY 'strlen(@name)' AS len APPLY 'substr(@name, 0, 5)' AS first5 APPLY 'contains(@name, "lamp")' AS lamp LIMIT 0 1
1) (integer) 87
2)  1) "name"
    2) "Initech adjustable monitor arm"
    3) "color"
    4) "orange"
    5) "c"
    6) "ORANGE"
    7) "label"
    8) "Initech adjustable monitor arm, ORANGE"
    9) "len"
   10) "30"
   11) "first5"
   12) "Inite"
   13) "lamp"
   14) "0"
```

- **Strings:** `upper`, `lower`, `strlen`, `substr(s, offset, count)`, `format(fmt, ...)` with `%s`, `startswith(s, prefix)` and `contains(s, sub)` (1 or 0), `split(s, sep)`, and `matched_terms()`, the query words that matched the row.
- **Numbers:** `abs`, `ceil`, `floor`, `sqrt`, `log`, `log2`, `exp`.
- **Missing values:** `exists(@field)` is 1 when the row has the field.

```console runnable
$ redis-cli FT.AGGREGATE products '*' APPLY 'sqrt(@price)' AS root APPLY 'log(@price)' AS ln APPLY 'ceil(@rating)' AS stars LIMIT 0 1
1) (integer) 1
2)  1) "price"
    2) "96.03"
    3) "root"
    4) "9.79948978264"
    5) "ln"
    6) "4.56466064265"
    7) "rating"
    8) "4.4"
    9) "stars"
   10) "5"
```

## Time functions

Times are Unix timestamps in seconds. `timefmt(ts, [fmt])` formats one, `parsetime(s, fmt)` parses one, and `year`, `monthofyear`, `dayofmonth`, `dayofweek`, `dayofyear`, `hour`, `minute`, `day` and `month` take one apart (the last four round down to the start of the hour, minute, day or month):

```console runnable
$ redis-cli FT.AGGREGATE products '*' APPLY '1763000000' AS ts APPLY 'timefmt(@ts)' AS when APPLY 'year(@ts)' AS y APPLY 'monthofyear(@ts)' AS m APPLY 'dayofweek(@ts)' AS dow APPLY 'timefmt(day(@ts), "%Y-%m-%d")' AS date LIMIT 0 1
1) (integer) 1
2)  1) "ts"
    2) "1763000000"
    3) "when"
    4) "2025-11-13T02:13:20Z"
    5) "y"
    6) "2025"
    7) "m"
    8) "10"
    9) "dow"
   10) "4"
   11) "date"
   12) "2025-11-13"
```

`monthofyear` counts from 0, so November is 10, and `dayofweek` from Sunday as 0. Grouping by `day(@ts)` gives a row per day, the usual way to chart events stored with a timestamp field.

## geodistance

`geodistance(a, b)` is the distance in meters between two `longitude,latitude` points, either fields or strings. It makes "distance from the user" a column you can sort by:

```console runnable
$ redis-cli HSET shop:1 name Baixa loc '-9.1393,38.7101'
(integer) 2

$ redis-cli HSET shop:2 name Porto loc '-8.6110,41.1496'
(integer) 2

$ redis-cli FT.CREATE shops ON HASH PREFIX 1 shop: SCHEMA name TEXT SORTABLE loc GEO SORTABLE
OK

$ until [ "$(redis-cli FT.INFO shops | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.AGGREGATE shops '*' APPLY 'geodistance(@loc, "-9.15,38.72")' AS meters APPLY 'floor(@meters / 1000)' AS km SORTBY 2 @meters ASC
1) (integer) 2
2) 1) "loc"
   2) "-9.1393,38.7101"
   3) "meters"
   4) "1440.43"
   5) "km"
   6) "1"
3) 1) "loc"
   2) "-8.6110,41.1496"
   3) "meters"
   4) "274115.55"
   5) "km"
   6) "274"
```

## FILTER

`FILTER expression` drops rows for which the expression is false. Comparisons are `== != < <= > >=`, joined with `&&`, `||` and `!`. Before a `GROUPBY` it filters documents, like SQL's WHERE; after, it filters groups, like HAVING:

```console runnable
$ redis-cli FT.AGGREGATE products '*' FILTER '@stock == 0' GROUPBY 0 REDUCE COUNT 0 AS sold_out
1) (integer) 1
2) 1) "sold_out"
   2) "3"

$ redis-cli FT.AGGREGATE products '*' GROUPBY 1 @category REDUCE COUNT 0 AS n FILTER '@n >= 85'
1) (integer) 5
2) 1) "category"
   2) "outdoor"
   3) "n"
   4) "88"
3) 1) "category"
   2) "office"
   3) "n"
   4) "87"
```

When a condition can go in the query instead, `@stock:[0 0]`, put it there: the query uses the index and never makes a row for documents it skips, while `FILTER` reads every row.

## PARAMS

`PARAMS` passes values into the query and into expressions, with dialect 2:

```console runnable
$ redis-cli FT.AGGREGATE products '@price:[$lo $hi]' PARAMS 4 lo 100 hi 200 GROUPBY 0 REDUCE COUNT 0 AS n DIALECT 2
1) (integer) 1
2) 1) "n"
   2) "20"
```

```mistakes
- **Using a field the GROUPBY dropped.** After a GROUPBY only its fields and reducer results remain.
- **Filtering with FILTER what the query could match.** The query uses the index; FILTER reads every row.
- **Reading monthofyear as 1 to 12.** It counts from 0.
- **APPLYing to a field that is not SORTABLE without LOAD.** It is not in the row yet.
```

## Practice

```quiz
id: af-having
question: How do you keep only categories with more than 80 products?
options:
  - Put @n > 80 in the query
  - text: FILTER '@n > 80' after the GROUPBY that computes n
    correct: true
  - FILTER '@n > 80' before the GROUPBY
  - LIMIT 0 80
explain: A FILTER after GROUPBY works like SQL's HAVING.
```

```quiz
id: af-band
question: What does APPLY 'floor(@price / 50) * 50' AS band compute for a price of 137?
options:
  - '137'
  - '150'
  - text: '100'
    correct: true
  - '50'
explain: floor(137 / 50) is 2, times 50 is 100.
```

```task
id: af-value
title: Stock value of a brand
goal: |
  Using the `products` index, write the total stock value, price times stock, of the `acme` brand, as `FT.AGGREGATE` prints it with `--raw`, to `~/lab/value.txt`. Name the total `value`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX products >/dev/null 2>&1
  redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE brand TAG SORTABLE color TAG price NUMERIC SORTABLE rating NUMERIC SORTABLE stock NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli --raw FT.AGGREGATE products '@brand:{acme}' APPLY '@price * @stock' AS v GROUPBY 0 REDUCE SUM 1 @v AS value`"
checks:
  - name: value.txt holds the total
    run: test "$(cat /home/learner/lab/value.txt)" = "$(redis-cli --raw FT.AGGREGATE products '@brand:{acme}' APPLY '@stock * @price' AS x GROUPBY 0 REDUCE SUM 1 @x AS value)" && echo match
    expect: match
solution: |
  redis-cli --raw FT.AGGREGATE products '@brand:{acme}' APPLY '@price * @stock' AS v GROUPBY 0 REDUCE SUM 1 @v AS value > ~/lab/value.txt
```

```task
id: af-low
title: Categories low on stock
goal: |
  Using the `products` index, write each category whose average `stock` is below 145, with that average named `avg`, as `FT.AGGREGATE` prints it with `--raw`, to `~/lab/low.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX products >/dev/null 2>&1
  redis-cli FT.CREATE products ON HASH PREFIX 1 product: SCHEMA name TEXT category TAG SORTABLE brand TAG SORTABLE color TAG price NUMERIC SORTABLE rating NUMERIC SORTABLE stock NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO products | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`GROUPBY 1 @category REDUCE AVG 1 @stock AS avg FILTER '@avg < 145'`"
checks:
  - name: every listed average is below 145
    run: 'awk ''p {if ($1 >= 145) bad = 1; n++} {p = ($0 == "avg")} END {print (n > 0 && !bad) ? "ok" : "bad"}'' /home/learner/lab/low.txt'
    expect: ok
  - name: low.txt matches the aggregation
    run: test "$(sort /home/learner/lab/low.txt)" = "$(redis-cli --raw FT.AGGREGATE products '*' GROUPBY 1 @category REDUCE AVG 1 @stock AS avg FILTER '@avg < 145' | sort)" && echo match
    expect: match
solution: |
  redis-cli --raw FT.AGGREGATE products '*' GROUPBY 1 @category REDUCE AVG 1 @stock AS avg FILTER '@avg < 145' > ~/lab/low.txt
```
