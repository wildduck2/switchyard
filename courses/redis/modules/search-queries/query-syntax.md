---
id: query-syntax
title: Query syntax
summary: "Write queries for FT.SEARCH: words and implicit AND, OR with |, negation with -, exact phrases, prefix, infix and fuzzy matches, field scopes, tag sets, numeric ranges and comparisons, geo radii, optional terms and query attributes. Learn what the query dialects change, why dialect 2 is the one to use, and how to escape punctuation or avoid escaping with PARAMS."
minutes: 45
objectives:
  - Combine words with implicit AND, `|`, `-` and parentheses, and match exact phrases
  - Match prefixes, infixes and misspellings with `*` and `%`
  - Scope terms to fields, and filter by tags, numeric ranges and geo radii
  - Use optional terms with `~` and query attributes such as `$weight`
  - Choose a query dialect, and know how dialects 1 and 2 parse the same query differently
  - Escape punctuation in tags, or pass values with `PARAMS`
sources:
  - title: "Query syntax"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/query_syntax/
  - title: "Query dialects"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/dialects/
  - title: "Query data"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/
  - title: "Escaping"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/escaping/
  - title: "Query attributes"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/query_attributes/
  - title: "Full-text queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/full-text/
  - title: "Exact match queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/exact-match/
  - title: "Range queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/range/
  - title: "Geospatial queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/geo-spatial/
  - title: "Combined queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/combined/
resources:
  - title: "Advanced concepts"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/
    kind: docs
    note: "The index of the query engine's deeper topics, from aggregations to vectors."
  - title: "Geo queries in depth"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/geo/
    kind: docs
    note: "GEO and GEOSHAPE query forms with every shape relation."
  - title: "Chinese support"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/chinese/
    kind: docs
    note: "How LANGUAGE chinese segments text with the Friso tokenizer, and how to load a custom dictionary."
  - title: "Query: interactive demo"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/interactive-demo/
    kind: guide
    note: "A browser playground for the query syntax, no server needed."
  - title: "Search tutorial: search"
    url: https://redis.io/docs/latest/develop/get-started/search-tutorial/search/
    kind: guide
    note: "The same query forms worked through on the tutorial's bicycle shop."
---

## The articles index

This module queries the lab's 2,000 `doc:` hashes, short how-to articles with a `title`, a `body`, a `topic` and a `year`. Create the index first and wait for its scan:

```console runnable
$ redis-cli HMGET doc:9 title topic year
1) "How to bake fresh pasta for a weeknight dinner"
2) "cooking"
3) "2025"

$ redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

Most queries below end in `LIMIT 0 0`, which returns only the number of matches, so the effect of each change is easy to see.

## Words: AND, OR, NOT

Words separated by spaces must all appear: the space is AND. `|` is OR, `-` is NOT, and parentheses group:

```console runnable
$ redis-cli FT.SEARCH articles 'chicken' LIMIT 0 0
1) (integer) 60

$ redis-cli FT.SEARCH articles 'roast chicken' LIMIT 0 0
1) (integer) 60

$ redis-cli FT.SEARCH articles 'chicken | pasta' LIMIT 0 0
1) (integer) 107

$ redis-cli FT.SEARCH articles '@topic:{cooking} -pasta' LIMIT 0 0
1) (integer) 203

$ redis-cli FT.SEARCH articles '(pasta | chicken) weeknight' LIMIT 0 0
1) (integer) 27
```

Every chicken article in this dataset roasts its chicken, so adding `roast` changed nothing. A word matches anywhere in any TEXT field unless the query names a field.

## Phrases

Double quotes match the words next to each other and in order. `SLOP n` allows up to `n` other words between them, and `INORDER` keeps the order when slop is used:

```console runnable
$ redis-cli FT.SEARCH articles '"weeknight dinner"' LIMIT 0 0
1) (integer) 67

$ redis-cli FT.SEARCH articles '"dinner weeknight"' LIMIT 0 0
1) (integer) 0

$ redis-cli FT.SEARCH articles 'dinner weeknight' SLOP 0 LIMIT 0 0
1) (integer) 67

$ redis-cli FT.SEARCH articles 'dinner weeknight' SLOP 0 INORDER LIMIT 0 0
1) (integer) 0
```

`SLOP 0` alone requires the words to be adjacent in either order; `INORDER` adds the order back.

## Prefix, infix and fuzzy

`*` at the end matches a prefix, and around a fragment matches it inside words. `%` around a word matches words one letter away (a Levenshtein distance of 1), `%%` two letters, `%%%` three:

```console runnable
$ redis-cli FT.SEARCH articles 'chick*' LIMIT 0 0
1) (integer) 60

$ redis-cli FT.SEARCH articles '*icke*' LIMIT 0 0
1) (integer) 60

$ redis-cli FT.SEARCH articles '%chiken%' LIMIT 0 0
1) (integer) 60

$ redis-cli FT.SEARCH articles '%%chikn%%' LIMIT 0 0
1) (integer) 156
```

Two letters of slack let `chikn` reach other words too, so the count grew. A prefix must be at least two characters by default, and a prefix that matches many words expands to at most 200 of them; both are settings of the engine. Infix and suffix queries scan the whole dictionary of words unless the field has `WITHSUFFIXTRIE`.

## Fields, tags and numbers

`@field:` scopes a term to one TEXT field. A TAG field takes values in braces, with `|` for any of several. A NUMERIC field takes a range in brackets, where `(` excludes an end and `-inf` and `+inf` leave it open:

```console runnable
$ redis-cli FT.SEARCH articles '@title:(chicken | pasta)' LIMIT 0 0
1) (integer) 107

$ redis-cli FT.SEARCH articles '@topic:{cooking | cycling}' LIMIT 0 0
1) (integer) 500

$ redis-cli FT.SEARCH articles '@year:[2020 2022]' LIMIT 0 0
1) (integer) 639

$ redis-cli FT.SEARCH articles '@year:[(2020 2022]' LIMIT 0 0
1) (integer) 417

$ redis-cli FT.SEARCH articles '@year:[2024 +inf]' LIMIT 0 0
1) (integer) 673

$ redis-cli FT.SEARCH articles '@year>=2024' DIALECT 2 LIMIT 0 0
1) (integer) 673

$ redis-cli FT.SEARCH articles '-@topic:{cooking}' LIMIT 0 0
1) (integer) 1750
```

Dialect 2 also accepts comparisons, `==`, `!=`, `>`, `>=`, `<` and `<=`, on NUMERIC fields. A query mixes all of these, and every part must match:

```console runnable
$ redis-cli FT.SEARCH articles '@topic:{cooking} @year:[2025 2026] pasta' LIMIT 0 1 RETURN 2 title year
1) (integer) 13
2) "doc:1889"
3) 1) "title"
   2) "How to season fresh pasta for a crowd"
   3) "year"
   4) "2026"
```

A GEO field takes `[longitude latitude radius unit]`, as the field types lesson of [[search-indexes]] showed: `@loc:[-9.14 38.71 50 km]`.

## Optional terms and attributes

`~` marks a term as optional: it is not required, but documents that have it rank higher. Query attributes, written `=> { $name: value; }` after a group, change how that part behaves; `$weight` multiplies its score:

```console runnable
$ redis-cli FT.SEARCH articles '@topic:{cooking} ~pasta' DIALECT 2 LIMIT 0 2 WITHSCORES RETURN 1 title
1) (integer) 250
2) "doc:1521"
3) "8.49560478103524"
4) 1) "title"
   2) "How to grill fresh pasta for a crowd"
5) "doc:1049"
6) "8.49560478103524"
7) 1) "title"
   2) "How to grill fresh pasta for a crowd"

$ redis-cli FT.SEARCH articles '(pasta) => { $weight: 3.0; } | chicken' DIALECT 2 LIMIT 0 0
1) (integer) 107
```

All 250 cooking articles matched, and the pasta ones came first. Other attributes are `$slop`, `$inorder` and `$phonetic`, which apply those options to one part of a query only.

## Dialects

The query language has been revised several times, and each revision is a **dialect**. The server's default is still dialect 1 for compatibility, and `DIALECT n` on a query, or the engine's `DEFAULT_DIALECT` setting, chooses another. Dialect 2 fixes how far `-` and field scopes reach. `FT.EXPLAINCLI`, covered in this module's last lesson, prints how a query was parsed:

```console runnable
$ redis-cli FT.SEARCH articles 'pasta -fresh dinner' LIMIT 0 0
1) (integer) 34

$ redis-cli FT.SEARCH articles 'pasta -fresh dinner' DIALECT 2 LIMIT 0 0
1) (integer) 0

$ redis-cli FT.EXPLAINCLI articles 'pasta -fresh dinner' DIALECT 2
 1) INTERSECT {
 2)   UNION {
 3)     pasta
 4)     +pasta(expanded)
 5)   }
 6)   NOT{
 7)     UNION {
 8)       fresh
 9)       +fresh(expanded)
10)     }
11)   }
12)   UNION {
13)     dinner
14)     +dinner(expanded)
15)   }
16) }
17) 
```

Dialect 1 read `-fresh dinner` as "not (fresh and dinner)", and dialect 2 as "not fresh" and "dinner", which is what the query looks like it says. A field scope differs the same way: in dialect 1 `@title:pasta | chicken` scopes both words to the title, and in dialect 2 only `pasta`. Dialect 2 is needed for vector queries, `PARAMS`, comparisons and `ismissing()`, and dialects 3 and 4 add changes to JSON replies and to some optimizations. Use `DIALECT 2` for new code, and set it once with `FT.CONFIG SET DEFAULT_DIALECT 2` when every client agrees.

## Escaping and PARAMS

Punctuation separates words, so a tag that contains punctuation must escape it with a backslash. Spaces inside braces are fine:

```console runnable
$ redis-cli HSET tg:1 code a-b
(integer) 1

$ redis-cli HSET tg:2 code 'user@example.com'
(integer) 1

$ redis-cli FT.CREATE codes ON HASH PREFIX 1 tg: SCHEMA code TAG
OK

$ until [ "$(redis-cli FT.INFO codes | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH codes '@code:{a-b}' NOCONTENT
(error) SEARCH_SYNTAX Syntax error at offset 10 near b

$ redis-cli FT.SEARCH codes '@code:{a\-b}' NOCONTENT
1) (integer) 1
2) "tg:1"

$ redis-cli FT.SEARCH codes '@code:{$c}' PARAMS 2 c 'user@example.com' NOCONTENT DIALECT 2
1) (integer) 1
2) "tg:2"
```

`PARAMS count name value ...` passes values beside the query, and `$name` refers to one. The value is never parsed as query syntax, so it needs no escaping, and user input in it cannot change the query. Pass user input that way, as you would with placeholders in SQL.

## Other languages

The engine splits text on spaces and punctuation, which does not work for Chinese, written without spaces. `LANGUAGE chinese` switches to a dictionary-based segmenter:

```console runnable
$ redis-cli HSET zh:1 body '我们在北京的中心开了一家新咖啡店'
(integer) 1

$ redis-cli FT.CREATE zh ON HASH PREFIX 1 zh: LANGUAGE chinese SCHEMA body TEXT
OK

$ until [ "$(redis-cli FT.INFO zh | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH zh '咖啡店' NOCONTENT
1) (integer) 1
2) "zh:1"
```

The sentence was split into words, so `咖啡店` (coffee shop) matched one of them.

```mistakes
- **Leaving queries on dialect 1.** "-a b" and "@f:a | b" do not mean what they look like; add DIALECT 2.
- **Building queries by pasting user input into the string.** Pass it with PARAMS; it is never parsed.
- **Writing a tag with a hyphen or @ unescaped.** Escape punctuation with a backslash, or use PARAMS.
- **Expecting %word% to be cheap.** Fuzzy, infix and suffix queries expand over the dictionary.
- **Reading ~term as required.** It is optional and only raises the score.
```

## Practice

```quiz
id: qs-dialect
question: In dialect 1, how is 'pasta -fresh dinner' read?
options:
  - pasta, not fresh, and dinner
  - text: pasta, and not (fresh and dinner)
    correct: true
  - pasta or dinner, not fresh
  - A syntax error
explain: Dialect 2 reads it as pasta, not fresh, and dinner.
```

```quiz
id: qs-range
question: Which query matches year 2021 and 2022 but not 2020?
options:
  - '@year:[2020 2022]'
  - text: '@year:[(2020 2022]'
    correct: true
  - '@year:{2021 | 2022}'
  - '@year:2021..2022'
explain: '( excludes that end of the range.'
```

```quiz
id: qs-params
question: Why pass a user's search text with PARAMS?
options:
  - It is faster
  - text: It is never parsed as query syntax, so it needs no escaping and cannot change the query
    correct: true
  - It enables fuzzy matching
  - Dialect 1 requires it
explain: The same reason SQL uses placeholders.
```

```task
id: qs-gardening
title: Recent gardening without seeds
goal: |
  Using the `articles` index over the `doc:` hashes, count the `gardening` articles from 2023 or later that do not mention `seed`, with dialect 2, and write the count, as `FT.SEARCH ... LIMIT 0 0` prints it, to `~/lab/garden.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX articles >/dev/null 2>&1
  redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli FT.SEARCH articles '@topic:{gardening} @year:[2023 +inf] -seed' DIALECT 2 LIMIT 0 0`"
checks:
  - name: garden.txt holds the count
    run: test "$(cat /home/learner/lab/garden.txt)" = "$(redis-cli FT.SEARCH articles '@topic:{gardening} @year>=2023 -seed' DIALECT 2 LIMIT 0 0)" && echo match
    expect: match
solution: |
  redis-cli FT.SEARCH articles '@topic:{gardening} @year:[2023 +inf] -seed' DIALECT 2 LIMIT 0 0 > ~/lab/garden.txt
```

```task
id: qs-sku
title: Find a SKU safely
goal: |
  The `sku:` hashes have a TAG field `code` with values like `AB-12/x`, indexed as `skus`. Write the key of the hash whose code is `QZ-77/b`, as `FT.SEARCH ... NOCONTENT` prints it (count, then key), to `~/lab/sku.txt`, passing the code with `PARAMS` and dialect 2.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX skus >/dev/null 2>&1
  redis-cli HSET sku:1 code 'AB-12/x' >/dev/null
  redis-cli HSET sku:2 code 'QZ-77/b' >/dev/null
  redis-cli HSET sku:3 code 'QZ-77/c' >/dev/null
  redis-cli FT.CREATE skus ON HASH PREFIX 1 sku: SCHEMA code TAG >/dev/null
  i=0; until [ "$(redis-cli FT.INFO skus | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli FT.SEARCH skus '@code:{$c}' PARAMS 2 c 'QZ-77/b' NOCONTENT DIALECT 2`"
checks:
  - name: sku.txt names sku:2
    run: cat /home/learner/lab/sku.txt
    expect: |
      1
      sku:2
solution: |
  redis-cli FT.SEARCH skus '@code:{$c}' PARAMS 2 c 'QZ-77/b' NOCONTENT DIALECT 2 > ~/lab/sku.txt
```
