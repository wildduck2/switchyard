---
id: vector-set-attributes
title: Attributes and filtered search
summary: "Attach a small JSON object to each element with SETATTR or VSETATTR, read it with VGETATTR or WITHATTRIBS, and filter a similarity search by it with VSIM ... FILTER: comparisons, and, or, not, in, arithmetic on .fields. Raise FILTER-EF when a selective filter leaves too few results, and remove an attribute with an empty string."
minutes: 30
objectives:
  - Attach attributes with `VADD ... SETATTR` and `VSETATTR`, and read them with `VGETATTR` and `WITHATTRIBS`
  - Write `FILTER` expressions with comparisons, `and`, `or`, `not`, `in` and arithmetic
  - Explain how a filter combines with the graph search, and when to raise `FILTER-EF`
  - Remove an attribute, and know how missing fields behave in a filter
sources:
  - title: "Filtered search"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/filtered-search/
  - title: "VSETATTR"
    url: https://redis.io/docs/latest/commands/vsetattr/
  - title: "VGETATTR"
    url: https://redis.io/docs/latest/commands/vgetattr/
---

## Attributes

Each element can carry a JSON object of **attributes**: the facts you filter by, such as a category, a price or a year. `SETATTR json` on `VADD` sets them with the vector; `VSETATTR key element json` sets them later, replacing the old object; `VGETATTR` reads them:

```console runnable
$ redis-cli VADD compass VALUES 2 1 0 east SETATTR '{"kind":"axis","n":2}'
(integer) 1

$ redis-cli VADD compass VALUES 2 0 1 north SETATTR '{"kind":"axis","n":3}'
(integer) 1

$ redis-cli VADD compass VALUES 2 0.7 0.7 northeast SETATTR '{"kind":"diagonal","n":1}'
(integer) 1

$ redis-cli VADD compass VALUES 2 -1 0 west
(integer) 1

$ redis-cli VGETATTR compass northeast
"{\"kind\":\"diagonal\",\"n\":1}"

$ redis-cli VSETATTR compass west '{"kind":"axis","n":4}'
(integer) 1
```

Attributes are stored as text and parsed when a filter reads them, so keep them small: a few fields, not documents.

## FILTER

`FILTER expression` keeps only the elements whose attributes make the expression true. Fields are written `.name`:

```console runnable
$ redis-cli VSIM compass VALUES 2 1 0 FILTER '.kind == "axis"' WITHSCORES
1) "east"
2) "0.9999999907449819"
3) "north"
4) "0.5"
5) "west"
6) "0"

$ redis-cli VSIM compass VALUES 2 1 0 FILTER '.n >= 2 and .n < 4'
1) "east"
2) "north"

$ redis-cli VSIM compass VALUES 2 1 0 FILTER '.n in [1,4]' WITHATTRIBS
1) "northeast"
2) "{\"kind\":\"diagonal\",\"n\":1}"
3) "west"
4) "{\"kind\":\"axis\",\"n\":4}"
```

The language has `==`, `!=`, `>`, `>=`, `<`, `<=`, `and`, `or`, `not`, `in` over a list, parentheses, and arithmetic (`.price * 1.2 < 100`). Strings are in double quotes, so the whole filter goes in single quotes for the shell. `WITHATTRIBS` returns each element's attributes beside it.

An element with no attributes, or without a field the filter reads, does not match. A filter with a syntax error fails the command:

```console runnable
$ redis-cli VSIM compass VALUES 2 1 0 FILTER '.kind =='
(error) ERR syntax error in FILTER expression near: .kind ==
```

## Real data

The 200 articles, each with its topic and year as attributes:

```console runnable
$ for i in $(seq 1 200); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; a="{\"topic\":\"$(redis-cli HGET doc:$i topic)\",\"year\":$(redis-cli HGET doc:$i year)}"; redis-cli -X BLOB VADD arts FP32 BLOB doc:$i SETATTR "$a" < e.bin > /dev/null; done

$ redis-cli VSIM arts ELE doc:9 COUNT 3 FILTER '.topic == "cooking" and .year >= 2024' WITHSCORES WITHATTRIBS
1) "doc:9"
2) "0.9997977363236714"
3) "{\"topic\":\"cooking\",\"year\":2025}"
4) "doc:121"
5) "0.8680359572172165"
6) "{\"topic\":\"cooking\",\"year\":2025}"
7) "doc:49"
8) "0.8523942679166794"
9) "{\"topic\":\"cooking\",\"year\":2024}"

$ redis-cli VSIM arts ELE doc:9 COUNT 3 FILTER '.topic == "cycling"' WITHSCORES
1) "doc:194"
2) "0.7138032019138336"
3) "doc:162"
4) "0.7108925580978394"
5) "doc:74"
6) "0.7073111534118652"
```

The second query asks for the cycling articles most like a pasta article: the scores are lower, but they are the best cycling has.

## How the filter meets the graph

The filter is checked as the graph search walks: candidates that fail are skipped, and the search goes on until it has `COUNT` that pass. With a selective filter, one that few elements pass, the walk must visit many candidates. `FILTER-EF n` caps how many it visits, `COUNT` times 100 by default; raise it when a selective filter returns fewer results than asked:

```console runnable
$ redis-cli VSIM arts ELE doc:9 COUNT 3 FILTER '.topic == "music" and .year == 2019' FILTER-EF 5000
1) "doc:22"
2) "doc:126"
3) "doc:30"
```

The docs' [filtered search](https://redis.io/docs/latest/develop/data-types/vector-sets/filtered-search/) page covers the trade between filter selectivity and speed.

## Removing attributes

`VSETATTR` with an empty string removes the attributes:

```console runnable
$ redis-cli VSETATTR compass west ''
(integer) 1

$ redis-cli VGETATTR compass west
(nil)
```

```mistakes
- **Writing field names without the dot.** Fields are .name in a FILTER.
- **Using single quotes for strings inside the filter.** Strings are in double quotes; the filter goes in single quotes.
- **Expecting elements without the field to match.** They are skipped.
- **Storing documents as attributes.** Keep attributes to the few fields you filter by.
- **Accepting short results from a selective filter.** Raise FILTER-EF.
```

## Practice

```quiz
id: va-missing
question: An element has no year attribute. Does FILTER '.year > 2000' return it?
options:
  - Yes
  - text: No; an element without the field does not match
    correct: true
  - Only with WITHATTRIBS
  - It fails the command
explain: Missing fields never match.
```

```quiz
id: va-filter-ef
question: A selective FILTER returns 2 results for COUNT 10. What do you try?
options:
  - Raise COUNT
  - text: Raise FILTER-EF
    correct: true
  - Use NOTHREAD
  - Add SETATTR
explain: The walk stopped visiting candidates before it found ten.
```

```task
id: va-tag
title: Tag and filter
goal: |
  The vector set `tracks` holds three songs without attributes. Give `song:1` the attributes `{"genre":"jazz","bpm":90}`, `song:2` `{"genre":"rock","bpm":140}` and `song:3` `{"genre":"jazz","bpm":120}`. Then write the jazz songs faster than 100 bpm, most similar to `song:2` first, as `VSIM` prints them with `--raw`, to `~/lab/jazz.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL tracks >/dev/null
  redis-cli VADD tracks VALUES 2 0.1 0.9 song:1 >/dev/null
  redis-cli VADD tracks VALUES 2 0.9 0.2 song:2 >/dev/null
  redis-cli VADD tracks VALUES 2 0.7 0.6 song:3 >/dev/null
hints:
  - "`redis-cli VSETATTR tracks song:1 '{\"genre\":\"jazz\",\"bpm\":90}'`"
  - "`redis-cli --raw VSIM tracks ELE song:2 FILTER '.genre == \"jazz\" and .bpm > 100'`"
checks:
  - name: song:2 has its attributes
    run: redis-cli VGETATTR tracks song:2
    expect: '{"genre":"rock","bpm":140}'
  - name: jazz.txt holds song:3 only
    run: cat /home/learner/lab/jazz.txt
    expect: song:3
solution: |
  redis-cli VSETATTR tracks song:1 '{"genre":"jazz","bpm":90}'
  redis-cli VSETATTR tracks song:2 '{"genre":"rock","bpm":140}'
  redis-cli VSETATTR tracks song:3 '{"genre":"jazz","bpm":120}'
  redis-cli --raw VSIM tracks ELE song:2 FILTER '.genre == "jazz" and .bpm > 100' > ~/lab/jazz.txt
```
