---
id: spelling
title: Spelling correction
summary: "Suggest corrections for misspelled query words with FT.SPELLCHECK, which draws on the words already in an index; widen it with DISTANCE, and steer it with custom dictionaries built with FT.DICTADD, FT.DICTDEL and FT.DICTDUMP, included as extra words or excluded as words never to correct."
minutes: 25
objectives:
  - Get corrections for a query with `FT.SPELLCHECK`, and read its scores
  - Widen the search for corrections with `DISTANCE`
  - Build a dictionary with `FT.DICTADD`, list it with `FT.DICTDUMP`, and trim it with `FT.DICTDEL`
  - Add dictionary words as suggestions with `TERMS INCLUDE`, or protect them with `TERMS EXCLUDE`
sources:
  - title: "Spellchecking"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/spellcheck/
  - title: "FT.SPELLCHECK"
    url: https://redis.io/docs/latest/commands/ft.spellcheck/
  - title: "FT.DICTADD"
    url: https://redis.io/docs/latest/commands/ft.dictadd/
---

## FT.SPELLCHECK

A search for `chiken` finds nothing, and "did you mean chicken?" is the friendly answer. `FT.SPELLCHECK index query` checks each word of a query against the words the index holds and suggests the close ones:

```console runnable
$ redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE
OK

$ until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SPELLCHECK articles 'chiken pasat dinner'
1) 1) TERM
   2) "chiken"
   3) 1) 1) "0.03"
         2) "chicken"
2) 1) TERM
   2) "pasat"
   3) 1) 1) "0.0235"
         2) "pasta"
```

Each misspelled word gets a list of suggestions with a score: the fraction of documents that contain the suggestion, so more common words rank first. `dinner` is in the index, so it is not listed. Suggestions come from the index's own words, which makes them relevant to the data: a recipe site suggests `pasta`, not `pastel`.

## DISTANCE

`DISTANCE n` sets how many letter edits a suggestion may be away, 1 by default and at most 4:

```console runnable
$ redis-cli FT.SPELLCHECK articles 'chiken' DISTANCE 2
1) 1) TERM
   2) "chiken"
   3) 1) 1) "0.03"
         2) "chicken"
      2) 1) "0.0255"
         2) "+hike"
```

A wider distance finds more and noisier suggestions. The `+hike` is a stem the index holds, marked with `+`; an application usually drops such entries or keeps the first suggestion only.

## Custom dictionaries

A **dictionary** is a named set of words kept by the engine. `FT.DICTADD dict word...` adds words and returns how many were new, `FT.DICTDUMP dict` lists them, and `FT.DICTDEL dict word...` removes them:

```console runnable
$ redis-cli FT.DICTADD brands Tyrell Initech Globex
(integer) 3

$ redis-cli FT.DICTDUMP brands
1) "Globex"
2) "Initech"
3) "Tyrell"

$ redis-cli FT.DICTDEL brands Globex nosuch
(integer) 1
```

`TERMS INCLUDE dict` adds the dictionary's words as possible suggestions, and `TERMS EXCLUDE dict` lists words that must never be reported as misspelled, such as product names or jargon:

```console runnable
$ redis-cli FT.SPELLCHECK articles 'tyrel' TERMS INCLUDE brands
1) 1) TERM
   2) "tyrel"
   3) 1) 1) "0.022"
         2) "tyre"
      2) 1) "0"
         2) "Tyrell"

$ redis-cli FT.DICTADD jargon pasat
(integer) 1

$ redis-cli FT.SPELLCHECK articles 'chiken pasat' TERMS EXCLUDE jargon
1) 1) TERM
   2) "chiken"
   3) 1) 1) "0.03"
         2) "chicken"
```

A word from an included dictionary scores 0, because no document contains it. Dictionaries are global, not tied to one index, and persist with the data.

```mistakes
- **Expecting suggestions from a general dictionary.** They come from the index's own words, plus any INCLUDE dictionaries.
- **Raising DISTANCE to catch everything.** More distance brings noisier suggestions; keep 1 or 2.
- **Reporting product names as typos.** Put them in a dictionary and pass it with TERMS EXCLUDE.
```

## Practice

```quiz
id: sp-source
question: Where do FT.SPELLCHECK's suggestions come from by default?
options:
  - An English dictionary
  - text: The words the index holds
    correct: true
  - The client's history
  - Synonym groups
explain: TERMS INCLUDE adds a custom dictionary.
```

```quiz
id: sp-exclude
question: What does TERMS EXCLUDE jargon do?
options:
  - Removes jargon words from the index
  - text: Never reports words in the jargon dictionary as misspelled
    correct: true
  - Suggests jargon words
  - Deletes the dictionary
explain: INCLUDE adds suggestions; EXCLUDE protects words.
```

```task
id: sp-dict
title: A dictionary of cities
goal: |
  Create a dictionary named `cities` holding `Lisbon`, `Porto` and `Faro`. Then, using the `articles` index, write the corrections `FT.SPELLCHECK` suggests for `porot` with that dictionary included, with `--raw`, to `~/lab/spell.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL cities >/dev/null
  redis-cli FT.DICTDEL cities Lisbon Porto Faro >/dev/null 2>&1
  redis-cli FT.DROPINDEX articles >/dev/null 2>&1
  redis-cli FT.CREATE articles ON HASH PREFIX 1 doc: SCHEMA title TEXT WEIGHT 2 body TEXT topic TAG year NUMERIC SORTABLE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO articles | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli FT.DICTADD cities Lisbon Porto Faro`"
  - "`redis-cli --raw FT.SPELLCHECK articles porot TERMS INCLUDE cities > ~/lab/spell.txt`"
checks:
  - name: the dictionary holds three cities
    run: redis-cli FT.DICTDUMP cities | wc -l | tr -d ' '
    expect: "3"
  - name: Porto is suggested
    run: grep -x -c Porto /home/learner/lab/spell.txt
    expect: "1"
solution: |
  redis-cli FT.DICTADD cities Lisbon Porto Faro
  redis-cli --raw FT.SPELLCHECK articles porot TERMS INCLUDE cities > ~/lab/spell.txt
```
