---
id: explain-and-profile
title: Explain and profile
summary: "Find out what a query does before and after it runs: FT.EXPLAIN and FT.EXPLAINCLI print the parsed query tree, and FT.PROFILE runs a query and reports where its time went, iterator by iterator. Then apply the docs' best practices for fast queries and for moving search from development to production."
minutes: 30
objectives:
  - Print a query's parse tree with `FT.EXPLAIN` and `FT.EXPLAINCLI`
  - Run a query under `FT.PROFILE` and read its iterators, counts and times
  - Tell a selective query from one that walks a large part of the index
  - Apply the best practices for scalable queries and for production indexes
sources:
  - title: "FT.EXPLAIN"
    url: https://redis.io/docs/latest/commands/ft.explain/
  - title: "FT.EXPLAINCLI"
    url: https://redis.io/docs/latest/commands/ft.explaincli/
  - title: "FT.PROFILE"
    url: https://redis.io/docs/latest/commands/ft.profile/
  - title: "Best practices for scalable queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/best-practices/scalable-query-best-practices/
  - title: "Development to production"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/best-practices/dev-to-prod-best-practices/
resources:
  - title: "Query engine best practices"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/best-practices/
    kind: docs
    note: "The index of the docs' best-practice guides for indexes, queries and production."
---

## Setup

```console runnable
$ redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

## FT.EXPLAIN and FT.EXPLAINCLI

`FT.EXPLAIN index query` parses the query without running it and returns the tree as one string. `FT.EXPLAINCLI` returns the same tree as an array of lines, which reads better in `redis-cli`:

```console runnable
$ redis-cli FT.EXPLAINCLI articles '@topic:{cooking} (pasta | chicken) @year:[2024 +inf]' DIALECT 2
 1) INTERSECT {
 2)   TAG:@topic {
 3)     cooking
 4)   }
 5)   UNION {
 6)     UNION {
 7)       pasta
 8)       +pasta(expanded)
 9)     }
10)     UNION {
11)       chicken
12)       +chicken(expanded)
13)     }
14)   }
15)   NUMERIC {2024.000000 <= @year <= inf}
16) }
17) 
```

`INTERSECT` is AND, `UNION` is OR, and `NOT` would be negation. Each word expands to itself and its stem. Explain a query whenever its results surprise you: the tree shows which words were stemmed, which were dropped as stop words, and how far `-` and a field scope reach.

## FT.PROFILE

`FT.PROFILE index SEARCH|AGGREGATE [LIMITED] QUERY query ...` runs the query and returns its results followed by a profile. The profile is long, so this pipes it through `--raw` and shows the part after the results:

```console runnable
$ redis-cli --raw FT.PROFILE articles SEARCH QUERY '@topic:{cooking} pasta @year:[2024 +inf]' NOCONTENT LIMIT 0 0 | sed -n '/^Shards$/,$p' | head -48
Shards
Total profile time
0.360084
Parsing time
0.156875
Workers queue time
0.087084
Pipeline creation time
0.012958
Total GIL time
0.020001
Warning
None
Iterators profile
Type
INTERSECT
Time
0.065039
Number of reading operations
20
Child iterators
Type
TEXT
Term
pasta
Time
0.011794
Number of reading operations
46
Estimated number of matches
47
Type
TAG
Term
cooking
Time
0.004454
Number of reading operations
46
Estimated number of matches
250
Type
NUMERIC
Term
2018 - 2026
Time
0.038503
Number of reading operations
```

Read it from the top:

- **Total profile time** is the whole query in milliseconds, and **Parsing time** and **Pipeline creation time** the parts before any document is read. **Workers queue time** and **Total GIL time** matter when the engine runs queries on worker threads.
- **Iterators profile** is the tree from `FT.EXPLAINCLI`, now with numbers. Each iterator reports its **Time**, its **Number of reading operations** (the documents it read from its index) and its **Estimated number of matches**. An `INTERSECT` reads its children in turn and keeps only documents all of them have; here the 47 pasta articles drove it, and the numeric range over all 2,000 was only consulted.
- **Result processors profile** lists the steps after matching, such as scoring, sorting and loading fields, with the results each processed.

`LIMITED` shortens long lists of child iterators, for a query that expands to many words.

## Selective and unselective queries

A fast query lets a small iterator drive. Compare a rare word with a common one:

```console runnable
$ redis-cli --raw FT.PROFILE articles SEARCH QUERY 'piano' NOCONTENT LIMIT 0 0 | grep -A1 -E '^(Total profile time|Number of reading operations)$' | head -5
Total profile time
0.16375
--
Number of reading operations
40

$ redis-cli --raw FT.PROFILE articles SEARCH QUERY 'mistakes' NOCONTENT LIMIT 0 0 | grep -A1 -E '^(Total profile time|Number of reading operations)$' | head -5
Total profile time
0.817667
--
Number of reading operations
2000
```

`mistakes` is in every article, so its iterator read 2,000 documents and the query took longer, though it returned nothing to the client. A query's cost follows how many documents its iterators touch, not how many it returns. Narrow by a selective tag or range first, and avoid leading wildcards and wide fuzzy terms on hot paths.

## Best practices

From the docs' [scalable query](https://redis.io/docs/latest/develop/ai/search-and-query/best-practices/scalable-query-best-practices/) and [development to production](https://redis.io/docs/latest/develop/ai/search-and-query/best-practices/dev-to-prod-best-practices/) guides, in short:

- Index only the fields you query, and mark only the fields you sort by `SORTABLE`.
- Prefer `TAG` to `TEXT` for exact values, and filter by tags and ranges before full text.
- Return only the fields you need, with `RETURN` or `NOCONTENT`, and keep `LIMIT` small.
- Use `DIALECT 2` and `PARAMS` everywhere.
- Set `ON_TIMEOUT fail` so slow queries surface as errors, not partial answers.
- Profile the real queries with `FT.PROFILE` on realistic data before launch, and watch `FT.INFO` after.
- Query through aliases so indexes can be rebuilt without a deploy.
- In a cluster, the engine fans queries out to every shard; the course's cluster module covers what that costs.

```mistakes
- **Guessing why a query matched.** FT.EXPLAIN shows the tree it actually ran.
- **Judging cost by the number of results.** Cost follows the documents iterators touch.
- **Profiling on a toy dataset.** Iterator sizes depend on the data; profile with realistic volume.
- **Leading with a wildcard or a wide fuzzy term.** It expands over the dictionary on every call.
```

## Practice

```quiz
id: ep-explain
question: What does FT.EXPLAIN do?
options:
  - Runs the query and times it
  - text: Parses the query and prints its tree without running it
    correct: true
  - Shows the index schema
  - Explains each result's score
explain: FT.PROFILE runs it; EXPLAINSCORE explains scores.
```

```quiz
id: ep-counter
question: In FT.PROFILE, what does an iterator's Number of reading operations report?
options:
  - How many results the client received
  - text: How many documents that iterator read from its index
    correct: true
  - How many times the query ran
  - Its memory
explain: Large numbers on a query that returns little point at the cost.
```

```quiz
id: ep-cost
question: Two queries both return 0 results with LIMIT 0 0. Why can one be much slower?
options:
  - Network latency
  - text: Its iterators touch many more documents
    correct: true
  - It has more RETURN fields
  - LIMIT is ignored
explain: Cost follows the work done, not the reply size.
```

```task
id: ep-tree
title: Save a query tree
goal: |
  Using the `articles` index, write the parse tree of `@topic:{travel} -budget` in dialect 2, as `FT.EXPLAIN` prints it with `--raw`, to `~/lab/tree.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX articles >/dev/null 2>&1
  redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE >/dev/null
hints:
  - "`redis-cli --raw FT.EXPLAIN articles '@topic:{travel} -budget' DIALECT 2 > ~/lab/tree.txt`"
checks:
  - name: the tree has the tag and the negation
    run: grep -c -e 'TAG:@topic' -e 'NOT' /home/learner/lab/tree.txt
    expect: "2"
solution: |
  redis-cli --raw FT.EXPLAIN articles '@topic:{travel} -budget' DIALECT 2 > ~/lab/tree.txt
```

```task
id: ep-profile
title: Profile a query
goal: |
  Using the `articles` index, profile the search `piano` with `FT.PROFILE` and write its whole output, with `--raw`, to `~/lab/profile.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX articles >/dev/null 2>&1
  redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli --raw FT.PROFILE articles SEARCH QUERY piano > ~/lab/profile.txt`"
checks:
  - name: the file holds a profile
    run: grep -x -c 'Total profile time' /home/learner/lab/profile.txt
    expect: "1"
  - name: it profiled the piano query
    run: grep -c piano /home/learner/lab/profile.txt | awk '$1 > 0 {print "yes"}'
    expect: "yes"
solution: |
  redis-cli --raw FT.PROFILE articles SEARCH QUERY piano > ~/lab/profile.txt
```
