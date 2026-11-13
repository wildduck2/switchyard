---
id: autocomplete
title: Autocomplete
summary: "Suggest completions as a user types with a suggestion dictionary: FT.SUGADD adds phrases with scores, INCR raises them and PAYLOAD attaches data, FT.SUGGET completes a prefix with FUZZY, MAX, WITHSCORES and WITHPAYLOADS, FT.SUGLEN counts and FT.SUGDEL removes. The dictionary is its own key, separate from any index."
minutes: 25
objectives:
  - Add phrases to a suggestion dictionary with `FT.SUGADD`, with scores, `INCR` and `PAYLOAD`
  - Complete a prefix with `FT.SUGGET`, with `MAX`, `WITHSCORES`, `WITHPAYLOADS` and `FUZZY`
  - Count and remove entries with `FT.SUGLEN` and `FT.SUGDEL`
  - Explain how a suggestion dictionary differs from a prefix query on an index
sources:
  - title: "Autocomplete with Redis"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/autocomplete/
  - title: "FT.SUGADD"
    url: https://redis.io/docs/latest/commands/ft.sugadd/
  - title: "FT.SUGGET"
    url: https://redis.io/docs/latest/commands/ft.sugget/
---

## A suggestion dictionary

A search box that completes `pas` to "pasta carbonara" needs an answer in a millisecond on every key press. A **suggestion dictionary** is a key that holds phrases in a trie, a tree of their prefixes, so finding every phrase that starts with `pas` is a short walk. It is a key of its own, not part of an index; the application decides what goes in it, typically popular queries or product names.

`FT.SUGADD key phrase score` adds a phrase and returns the dictionary's size:

```console runnable
$ redis-cli FT.SUGADD ac 'pasta carbonara' 10
(integer) 1

$ redis-cli FT.SUGADD ac 'pasta pesto' 5
(integer) 2

$ redis-cli FT.SUGADD ac 'pastry cream' 3
(integer) 3

$ redis-cli TYPE ac
trietype0
```

The score is your measure of how good a suggestion is: popularity, sales, clicks.

## FT.SUGGET

`FT.SUGGET key prefix` returns up to five completions, best first. `MAX n` changes the number, and `WITHSCORES` shows the scores:

```console runnable
$ redis-cli FT.SUGGET ac pas
1) "pasta carbonara"
2) "pasta pesto"
3) "pastry cream"

$ redis-cli FT.SUGGET ac pas WITHSCORES MAX 2
1) "pasta carbonara"
2) "2.773500919342041"
3) "pasta pesto"
4) "1.6666666269302368"
```

The returned score is not the stored one: it is adjusted by how much of the phrase the prefix covers, so a short phrase that matches well can beat a longer one with a higher score.

`FUZZY` also accepts prefixes one letter edit away, for a user's typo:

```console runnable
$ redis-cli FT.SUGGET ac pastr FUZZY
1) "pastry cream"
2) "pasta carbonara"
3) "pasta pesto"
```

## INCR and PAYLOAD

`INCR` adds to the existing score instead of replacing it, so counting every time a user picks a suggestion is one command. `PAYLOAD` stores a string with the phrase, such as an id to open, returned by `WITHPAYLOADS`:

```console runnable
$ redis-cli FT.SUGADD ac 'pasta pesto' 10 INCR
(integer) 3

$ redis-cli FT.SUGGET ac pasta WITHSCORES
1) "pasta pesto"
2) "5.669466972351074"
3) "pasta carbonara"
4) "3.015113353729248"

$ redis-cli FT.SUGADD ac 'pie crust' 1 PAYLOAD 'product:42'
(integer) 4

$ redis-cli FT.SUGGET ac pi WITHPAYLOADS
1) "pie crust"
2) "product:42"
```

Pesto now has 15 and leads.

## FT.SUGLEN and FT.SUGDEL

```console runnable
$ redis-cli FT.SUGLEN ac
(integer) 4

$ redis-cli FT.SUGDEL ac 'pastry cream'
(integer) 1

$ redis-cli FT.SUGDEL ac 'pastry cream'
(integer) 0

$ redis-cli FT.SUGLEN ac
(integer) 3
```

## A dictionary or a prefix query?

A prefix query, `FT.SEARCH idx 'pas*'`, also completes, over every document in an index. Use the dictionary when you want a curated, scored list (popular searches, top products) that is cheap to query on every keystroke. Use a prefix query when the completion should cover whatever is in the data right now. Many sites use both: the dictionary for the drop-down, the index for the results page.

A suggestion dictionary is not updated by writes to documents. Keep it in step from the application, and rebuild it from the data now and then.

```mistakes
- **Expecting FT.SUGGET to see new documents.** The dictionary holds only what FT.SUGADD put in.
- **Using a plain FT.SUGADD to count picks.** Without INCR it replaces the score.
- **Expecting the stored score back.** WITHSCORES returns a score adjusted for the prefix.
- **Deleting with DEL by phrase.** DEL removes the whole dictionary; FT.SUGDEL removes one phrase.
```

## Practice

```quiz
id: ac-incr
question: How do you count one more pick of the suggestion 'red shoes'?
options:
  - FT.SUGADD ac 'red shoes' 1
  - text: FT.SUGADD ac 'red shoes' 1 INCR
    correct: true
  - FT.SUGINCR ac 'red shoes'
  - INCR ac
explain: Without INCR the score is replaced.
```

```quiz
id: ac-index
question: Does FT.SUGGET return products added with HSET after the dictionary was built?
options:
  - Yes, automatically
  - text: No; the dictionary holds only what FT.SUGADD added
    correct: true
  - Only if indexed
  - Only with FUZZY
explain: It is a separate key, not part of an index.
```

```task
id: ac-cities
title: Complete city names
goal: |
  Build a suggestion dictionary `ac:cities` with `Lisbon` (score 10), `Lisburn` (score 2) and `Leeds` (score 5). Then write the completions of `lis`, best first, as `FT.SUGGET` prints them with `--raw`, to `~/lab/cities.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL ac:cities >/dev/null
hints:
  - "`redis-cli FT.SUGADD ac:cities Lisbon 10`, and so on."
  - "`redis-cli --raw FT.SUGGET ac:cities lis > ~/lab/cities.txt`"
checks:
  - name: the dictionary holds three cities
    run: redis-cli FT.SUGLEN ac:cities
    expect: "3"
  - name: cities.txt lists Lisbon then Lisburn
    run: cat /home/learner/lab/cities.txt
    expect: |
      Lisbon
      Lisburn
solution: |
  redis-cli FT.SUGADD ac:cities Lisbon 10
  redis-cli FT.SUGADD ac:cities Lisburn 2
  redis-cli FT.SUGADD ac:cities Leeds 5
  redis-cli --raw FT.SUGGET ac:cities lis > ~/lab/cities.txt
```

```task
id: ac-picks
title: Count the picks
goal: |
  The dictionary `ac:top` holds `rain jacket` with score 2 and `rain boots` with score 1. Users picked `rain boots` three times: record each pick, one command per pick, so that `rain boots` becomes the first completion of `rain`.
setup: |
  redis-cli DEL ac:top >/dev/null
  redis-cli FT.SUGADD ac:top 'rain jacket' 2 >/dev/null
  redis-cli FT.SUGADD ac:top 'rain boots' 1 >/dev/null
hints:
  - "`redis-cli FT.SUGADD ac:top 'rain boots' 1 INCR`, three times."
checks:
  - name: rain boots leads
    run: redis-cli --raw FT.SUGGET ac:top rain MAX 1
    expect: rain boots
  - name: the dictionary still has two phrases
    run: redis-cli FT.SUGLEN ac:top
    expect: "2"
solution: |
  redis-cli FT.SUGADD ac:top 'rain boots' 1 INCR
  redis-cli FT.SUGADD ac:top 'rain boots' 1 INCR
  redis-cli FT.SUGADD ac:top 'rain boots' 1 INCR
```
