---
id: search-options
title: FT.SEARCH options
summary: "Shape what FT.SEARCH returns: page with LIMIT, choose fields with RETURN and AS or none with NOCONTENT, sort with SORTBY, restrict the search to fields or keys with INFIELDS and INKEYS, mark matches with HIGHLIGHT, cut long text to fragments with SUMMARIZE, and bound a slow query with TIMEOUT."
minutes: 35
objectives:
  - Page through results with `LIMIT`, and know the total it reports
  - Return chosen fields with `RETURN` and `AS`, or keys only with `NOCONTENT`
  - Sort with `SORTBY`, and read sort keys with `WITHSORTKEYS`
  - Restrict a search with `INFIELDS` and `INKEYS`
  - Mark matched words with `HIGHLIGHT` and extract fragments with `SUMMARIZE`
  - Bound a query's time with `TIMEOUT`
sources:
  - title: "FT.SEARCH"
    url: https://redis.io/docs/latest/commands/ft.search/
  - title: "Highlighting"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/highlight/
  - title: "Sorting"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/sorting/
---

## Setup

The same `articles` index as the last lesson:

```console runnable
$ redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

## LIMIT

`LIMIT offset count` returns `count` results starting at `offset`; the default is `LIMIT 0 10`. The first element of the reply is always the **total** number of matches, whatever the limit, so one query gives both a page and the number of pages:

```console runnable
$ redis-cli FT.SEARCH articles 'pasta' LIMIT 0 2 NOCONTENT
1) (integer) 47
2) "doc:1553"
3) "doc:1785"

$ redis-cli FT.SEARCH articles 'pasta' LIMIT 2 2 NOCONTENT
1) (integer) 47
2) "doc:457"
3) "doc:825"
```

A deep offset still finds and ranks everything before it, so page 1,000 costs more than page 1. The engine also caps `offset + count` at a setting, `MAXSEARCHRESULTS`, 1,000,000 by default. For walking a whole result set, the aggregations module's cursors are the better tool.

## RETURN, AS and NOCONTENT

`RETURN count field...` returns only those fields; `AS` renames one in the reply. `NOCONTENT` returns keys only, the cheapest reply when you will read the documents some other way:

```console runnable
$ redis-cli FT.SEARCH articles 'pasta' LIMIT 0 1 RETURN 6 title AS headline year AS published
1) (integer) 47
2) "doc:1553"
3) 1) "headline"
   2) "How to bake fresh pasta on a budget"
   3) "published"
   4) "2023"
```

`RETURN 0` is another way to say `NOCONTENT`. The count is the number of words that follow, so `title AS headline` counts as three, and this query's count is 6.

## SORTBY

Results are ranked by score unless `SORTBY field [ASC|DESC]` orders them by a field. The field should be `SORTABLE`, which keeps its value beside the document; any indexed field works, but at a cost:

```console runnable
$ redis-cli FT.SEARCH articles 'pasta' SORTBY year DESC LIMIT 0 3 RETURN 1 year
1) (integer) 47
2) "doc:265"
3) 1) "year"
   2) "2026"
4) "doc:1153"
5) 1) "year"
   2) "2026"
6) "doc:401"
7) 1) "year"
   2) "2026"

$ redis-cli FT.SEARCH articles 'pasta' SORTBY year ASC LIMIT 0 1 NOCONTENT WITHSORTKEYS
1) (integer) 47
2) "doc:473"
3) "#2018"
```

`WITHSORTKEYS` adds each result's sort value, `#` marking a number, which a client can use to fetch the next page by value. Only one `SORTBY` field is allowed; sort by several in an aggregation.

## INFIELDS and INKEYS

`INFIELDS count field...` searches only those TEXT fields, the same as scoping every word with `@field:`. `INKEYS count key...` searches only those keys, which is useful to rank a known set of documents:

```console runnable
$ redis-cli FT.SEARCH articles 'mistakes' LIMIT 0 0
1) (integer) 2000

$ redis-cli FT.SEARCH articles 'mistakes' INFIELDS 1 title LIMIT 0 0
1) (integer) 0

$ redis-cli FT.SEARCH articles 'pasta' INKEYS 3 doc:9 doc:10 doc:57 NOCONTENT
1) (integer) 1
2) "doc:9"
```

Every article's body says "the common mistakes", but no title does.

## HIGHLIGHT

`HIGHLIGHT` wraps each matched word in tags, `<b>` and `</b>` by default, in the returned fields. `FIELDS` limits it to some fields and `TAGS open close` chooses the markers:

```console runnable
$ redis-cli FT.SEARCH articles 'fresh pasta' LIMIT 0 1 RETURN 1 title HIGHLIGHT FIELDS 1 title TAGS '[' ']'
1) (integer) 47
2) "doc:1553"
3) 1) "title"
   2) "How to bake [fresh] [pasta] on a budget"
```

Highlighting reads the original text, so the field must be returned, and it marks stems too: a search for `pastas` would mark `pasta`. It skips a field renamed with `AS`, so return highlighted fields under their own names.

## SUMMARIZE

`SUMMARIZE` replaces a long field with fragments around the matches. `FRAGS n` sets how many, `LEN n` how many words each, and `SEPARATOR s` what goes between them. With `HIGHLIGHT` it gives the familiar search-result snippet:

```console runnable
$ redis-cli FT.SEARCH articles 'attempts' LIMIT 0 1 RETURN 1 body SUMMARIZE FIELDS 1 body FRAGS 1 LEN 6 SEPARATOR ' ... ' HIGHLIGHT FIELDS 1 body
1) (integer) 2000
2) "doc:678"
3) 1) "body"
   2) "said it took 5 <b>attempts</b> to get right ... "
```

## TIMEOUT

A query that runs longer than the engine's `TIMEOUT` setting, 500 ms by default, stops. What it returns then depends on `ON_TIMEOUT`: `return` (the default) gives the results found so far, `fail` an error. `TIMEOUT ms` on a query overrides the time for that query:

```console runnable
$ redis-cli FT.SEARCH articles '%%chikn%%' TIMEOUT 100 LIMIT 0 0
1) (integer) 156
```

This one finished well inside 100 ms. A partial result looks like a complete one, so set `ON_TIMEOUT fail` in production unless partial answers are acceptable.

## The rest

A few options belong to other lessons: `SLOP`, `INORDER`, `PARAMS` and `DIALECT` to [query syntax](https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/query_syntax/), and `SCORER`, `WITHSCORES`, `EXPLAINSCORE`, `VERBATIM`, `NOSTOPWORDS`, `LANGUAGE` and `EXPANDER` to scoring and stemming next. `FILTER` and `GEOFILTER` are older ways to write numeric and geo conditions, kept for old code; write them in the query instead.

```mistakes
- **Fetching all results to count them.** The first element of every reply is the total; use LIMIT 0 0.
- **Paging deep with a large offset.** The engine finds everything before the offset each time; use a cursor or a sort key.
- **Sorting by a field that is not SORTABLE.** It works, but reads each document.
- **Treating a timed-out reply as complete.** With ON_TIMEOUT return, it may be partial.
- **Forgetting that RETURN's count includes AS and the new name.** title AS headline is three.
- **Highlighting a field renamed with AS.** HIGHLIGHT skips it; return it under its own name.
```

## Practice

```quiz
id: so-total
question: What is the first element of an FT.SEARCH reply with LIMIT 20 10?
options:
  - The offset
  - The number of results returned
  - text: The total number of matches
    correct: true
  - The first key
explain: It is the total, whatever LIMIT asks for.
```

```quiz
id: so-sort
question: Why mark a field SORTABLE if SORTBY works on any indexed field?
options:
  - SORTBY requires it
  - text: It keeps a copy of the value beside the document, so sorting does not read each one
    correct: true
  - It enables HIGHLIGHT
  - It reduces memory
explain: The copy costs memory and saves reads.
```

```quiz
id: so-summarize
question: Which options produce a snippet with the match marked?
options:
  - RETURN and LIMIT
  - text: SUMMARIZE and HIGHLIGHT
    correct: true
  - SORTBY and WITHSORTKEYS
  - INFIELDS and INKEYS
explain: SUMMARIZE cuts fragments; HIGHLIGHT marks the words.
```

```task
id: so-latest
title: The latest three
goal: |
  Using the `articles` index, write the keys of the three newest articles that mention `budget`, newest first, as `FT.SEARCH ... NOCONTENT` prints them, to `~/lab/latest.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX articles >/dev/null 2>&1
  redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli FT.SEARCH articles budget SORTBY year DESC LIMIT 0 3 NOCONTENT`"
checks:
  - name: latest.txt matches the query
    run: test "$(cat /home/learner/lab/latest.txt)" = "$(redis-cli FT.SEARCH articles budget SORTBY year DESC LIMIT 0 3 NOCONTENT)" && wc -l < /home/learner/lab/latest.txt | tr -d ' '
    expect: "4"
solution: |
  redis-cli FT.SEARCH articles budget SORTBY year DESC LIMIT 0 3 NOCONTENT > ~/lab/latest.txt
```

```task
id: so-snippet
title: A search snippet
goal: |
  Using the `articles` index, write the `title` of `doc:9`, and only that field, with every match of `pasta` wrapped in `*` on both sides, to `~/lab/snippet.txt`. Use `INKEYS` so that only `doc:9` comes back, and `--raw` output.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX articles >/dev/null 2>&1
  redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli --raw FT.SEARCH articles pasta INKEYS 1 doc:9 RETURN 1 title HIGHLIGHT FIELDS 1 title TAGS '*' '*'`"
checks:
  - name: the snippet is highlighted
    run: grep -c 'How to bake fresh \*pasta\* for a weeknight dinner' /home/learner/lab/snippet.txt
    expect: "1"
  - name: only the title is returned
    run: grep -x -c title /home/learner/lab/snippet.txt
    expect: "1"
solution: |
  redis-cli --raw FT.SEARCH articles pasta INKEYS 1 doc:9 RETURN 1 title HIGHLIGHT FIELDS 1 title TAGS '*' '*' > ~/lab/snippet.txt
```
