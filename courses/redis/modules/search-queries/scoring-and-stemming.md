---
id: scoring-and-stemming
title: Scoring, stemming and stop words
summary: "See how results are ranked: read scores with WITHSCORES and their arithmetic with EXPLAINSCORE, switch between BM25STD, TFIDF, DISMAX, DOCSCORE and HAMMING with SCORER, and boost fields and documents. Then see how words are matched: stemming per language and VERBATIM, stop words and NOSTOPWORDS, custom stop words on an index, and phonetic matching."
minutes: 35
objectives:
  - Read scores with `WITHSCORES` and explain one with `EXPLAINSCORE`
  - Choose a scoring function with `SCORER`, and boost with field weights and document scores
  - Explain stemming, choose a language, and turn it off with `VERBATIM`
  - Explain stop words, set them per index with `STOPWORDS`, and keep them with `NOSTOPWORDS`
  - Match words that sound alike with `PHONETIC`
sources:
  - title: "Scoring"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/scoring/
  - title: "Stemming"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/stemming/
  - title: "Stop words"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/stopwords/
  - title: "Phonetic matching"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/phonetic_matching/
---

## Setup

```console runnable
$ redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

## Scores

Without `SORTBY`, results come in score order, highest first. `WITHSCORES` shows each score:

```console runnable
$ redis-cli FT.SEARCH articles 'pasta dinner' LIMIT 0 3 WITHSCORES RETURN 1 title
 1) (integer) 13
 2) "doc:1929"
 3) "11.949655945717497"
 4) 1) "title"
    2) "How to braise fresh pasta for a weeknight dinner"
 5) "doc:897"
 6) "11.949655945717497"
 7) 1) "title"
    2) "How to bake fresh pasta for a weeknight dinner"
 8) "doc:1009"
 9) "11.949655945717497"
10) 1) "title"
    2) "How to grill fresh pasta for a weeknight dinner"
```

The default scorer is **BM25STD**, a standard formula from information retrieval. A word scores higher when it appears more often in the document, when it is rare across the index, and when the document is short. A match in `title` counts twice, because of `WEIGHT 2`. Articles with the same wording get the same score, and ties come back in index order.

## EXPLAINSCORE

`EXPLAINSCORE` with `WITHSCORES` prints the arithmetic behind a score:

```console runnable
$ redis-cli FT.SEARCH articles 'pasta' LIMIT 0 1 WITHSCORES EXPLAINSCORE NOCONTENT
1) (integer) 47
2) "doc:1889"
3) 1) "6.379296252206809"
   2) 1) Final BM25 : words BM25 6.38 * document score 1.00
      2) 1) pasta: (6.38 = Weight 1.00 * IDF 3.74 * (F 4.00 * (k1 1.2 + 1)) / (F 4.00 + k1 1.2 * (1 - b 0.75 + b 0.75 * Doc Len 38 / Average Doc Len 39.76)))
```

The label says BM25, but the scorer is the default BM25STD. Read the last line from the left: the word's IDF (how rare it is), its frequency `F` in the document (weighted by field), and a length correction. The whole is multiplied by the **document score**, 1 by default.

## SCORER

`SCORER name` picks another function for one query; the engine's `DEFAULT_SCORER` setting changes the default:

- `BM25STD`: the default, described above. `BM25STD.TANH` and `BM25STD.NORM` squash it into 0 to 1.
- `TFIDF`: the older term frequency times inverse document frequency. `TFIDF.DOCNORM` divides by document length.
- `BM25`: the engine's older BM25 variant, kept for compatibility.
- `DISMAX`: the sum of the frequencies of matched words, simple and predictable.
- `DOCSCORE`: the document's own score only, ignoring the text.
- `HAMMING`: for binary payloads, the distance between bits; rarely used.

```console runnable
$ redis-cli FT.SEARCH articles 'pasta dinner' LIMIT 0 1 WITHSCORES SCORER DISMAX NOCONTENT
1) (integer) 13
2) "doc:1929"
3) "8"

$ redis-cli FT.SEARCH articles 'pasta dinner' LIMIT 0 1 WITHSCORES SCORER TFIDF NOCONTENT
1) (integer) 13
2) "doc:1929"
3) "4.5"
```

## Document scores

Each document has a score that multiplies its text score. An index's `SCORE` sets the default, and `SCORE_FIELD` reads it from a field of each document, which lets you boost promoted or popular items:

```console runnable
$ redis-cli HSET boost:1 body 'red kettle' rank 1
(integer) 2

$ redis-cli HSET boost:2 body 'red kettle' rank 0.2
(integer) 2

$ redis-cli FT.CREATE boosts ON HASH PREFIX 1 boost: SCORE_FIELD rank SCHEMA body TEXT
OK

$ until [ "$(redis-cli FT.INFO boosts | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH boosts kettle WITHSCORES NOCONTENT
1) (integer) 2
2) "boost:1"
3) "0.3646431135879092"
4) "boost:2"
5) "0.072928623804303"
```

The two documents have the same text, and `boost:2` scored a fifth of `boost:1`. A score must be between 0 and 1.

## Stemming

A TEXT field indexes each word's **stem**, so `bake`, `bakes` and `baking` meet at one root, and a query is stemmed the same way:

```console runnable
$ redis-cli FT.SEARCH articles 'dinners' LIMIT 0 0
1) (integer) 67

$ redis-cli FT.SEARCH articles 'dinners' VERBATIM LIMIT 0 0
1) (integer) 0

$ redis-cli FT.EXPLAINCLI articles 'dinners'
1) UNION {
2)   dinners
3)   +dinner(expanded)
4)   dinner(expanded)
5) }
6) 
```

`VERBATIM` turns stemming off for the query, and the plural found nothing because only `dinner` appears. `FT.EXPLAINCLI` shows the expansion: the word as typed, and `dinner`, its stem. The stemmer follows the index's `LANGUAGE`, or `LANGUAGE` on a query, and more than 20 languages have one. Words shorter than four letters are not stemmed, and `NOSTEM` on a field turns it off there, which suits names and codes.

## Stop words

Very common words, such as `the`, `a` and `for`, are **stop words**: they are left out of the index because nearly every document has them and they say nothing about it. A query ignores them too:

```console runnable
$ redis-cli FT.SEARCH articles 'the' LIMIT 0 0
1) (integer) 0

$ redis-cli FT.SEARCH articles '"bake fresh pasta for a weeknight"' LIMIT 0 0
1) (integer) 2
```

The phrase still matched across `for a`, because those positions are skipped. `STOPWORDS count word...` on `FT.CREATE` replaces the default list, and `STOPWORDS 0` indexes every word, which a code search or a lyrics site might need:

```console runnable
$ redis-cli HSET song:1 title 'The Who'
(integer) 1

$ redis-cli FT.CREATE songs ON HASH PREFIX 1 song: STOPWORDS 0 SCHEMA title TEXT
OK

$ until [ "$(redis-cli FT.INFO songs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH songs '"the who"' NOCONTENT
1) (integer) 1
2) "song:1"
```

On the default index `who` would match alone, and `the` would mean nothing. `NOSTOPWORDS` on a query keeps stop words in that query, for an index that indexed them.

## Phonetic matching

`PHONETIC dm:en` on a TEXT field also indexes how each word sounds, with the Double Metaphone algorithm, so a query matches spellings that sound alike. It suits names:

```console runnable
$ redis-cli HSET person:1 name 'Jon Smyth'
(integer) 1

$ redis-cli FT.CREATE people ON HASH PREFIX 1 person: SCHEMA name TEXT PHONETIC dm:en
OK

$ until [ "$(redis-cli FT.INFO people | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH people 'john smith' NOCONTENT
1) (integer) 1
2) "person:1"

$ redis-cli FT.SEARCH people '(john) => { $phonetic: false; }' NOCONTENT DIALECT 2
1) (integer) 0
```

The `$phonetic` attribute turns it off for one part of a query: `john` then has to match as written, and nothing does. It works on a plain group, not on one scoped with `@name:`. Phonetic matches widen results a lot, so keep them to name fields.

```mistakes
- **Expecting a plural to miss its singular.** Words are stemmed; use VERBATIM or NOSTEM for exact forms.
- **Searching for "the".** Stop words are not indexed; create the index with STOPWORDS 0 if they matter.
- **Setting a document score above 1.** Scores run from 0 to 1.
- **Turning on PHONETIC for prose.** It matches far too widely; keep it for names.
- **Comparing scores across queries.** BM25 scores are relative within one query.
```

## Practice

```quiz
id: ss-verbatim
question: What does VERBATIM change in a query?
options:
  - It turns off scoring
  - text: It searches the words as typed, without stemming
    correct: true
  - It returns raw field values
  - It disables stop words
explain: The plural no longer reaches the stem.
```

```quiz
id: ss-stop
question: A lyrics index must find songs titled with "the". What do you do?
options:
  - Use VERBATIM
  - text: Create the index with STOPWORDS 0
    correct: true
  - Use PHONETIC
  - Quote the word
explain: Stop words are dropped at indexing time.
```

```quiz
id: ss-score
question: Two documents have the same text; one has a document score of 0.5. How do their scores compare?
options:
  - They are equal
  - text: Its score is half the other's
    correct: true
  - It is ranked first
  - It is excluded
explain: The document score multiplies the text score.
```

```task
id: ss-dismax
title: Score with DISMAX
goal: |
  Using the `articles` index, write the score of the best match for `pasta dinner` under the `DISMAX` scorer, as the third line of `FT.SEARCH ... LIMIT 0 1 WITHSCORES NOCONTENT` with `--raw`, to `~/lab/dismax.txt`. The file holds just the score.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX articles >/dev/null 2>&1
  redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli --raw FT.SEARCH articles 'pasta dinner' SCORER DISMAX LIMIT 0 1 WITHSCORES NOCONTENT | sed -n 3p`"
checks:
  - name: dismax.txt holds the DISMAX score
    run: test "$(cat /home/learner/lab/dismax.txt)" = "$(redis-cli --raw FT.SEARCH articles 'pasta dinner' SCORER DISMAX LIMIT 0 1 WITHSCORES NOCONTENT | sed -n 3p)" && echo match
    expect: match
solution: |
  redis-cli --raw FT.SEARCH articles 'pasta dinner' SCORER DISMAX LIMIT 0 1 WITHSCORES NOCONTENT | sed -n 3p > ~/lab/dismax.txt
```

```task
id: ss-codes
title: Index every word
goal: |
  The `cmd:` hashes hold shell commands in a `text` field. Create an index named `cmds` over them with `text` as TEXT, keeping stop words and turning off stemming on `text`, so that `FT.SEARCH cmds '"is a"'` finds `cmd:1` and `FT.SEARCH cmds 'runs' VERBATIM` finds only `cmd:2`.
setup: |
  redis-cli FT.DROPINDEX cmds >/dev/null 2>&1
  redis-cli HSET cmd:1 text 'test -d dir is a directory' >/dev/null
  redis-cli HSET cmd:2 text 'make runs the build' >/dev/null
  redis-cli HSET cmd:3 text 'cron run at night' >/dev/null
hints:
  - "`redis-cli FT.CREATE cmds ON HASH PREFIX 1 cmd: STOPWORDS 0 SCHEMA text TEXT NOSTEM`"
checks:
  - name: the stop words are indexed
    run: i=0; until [ "$(redis-cli FT.INFO cmds 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.SEARCH cmds '"is a"' NOCONTENT
    expect: |
      1
      cmd:1
  - name: run does not reach runs
    run: redis-cli FT.SEARCH cmds 'run' NOCONTENT
    expect: |
      1
      cmd:3
solution: |
  redis-cli FT.CREATE cmds ON HASH PREFIX 1 cmd: STOPWORDS 0 SCHEMA text TEXT NOSTEM
```
