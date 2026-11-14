---
id: synonyms
title: Synonyms
summary: "Make different words match each other with synonym groups: FT.SYNUPDATE creates or extends a group on an index and rescans existing documents unless told to skip, FT.SYNDUMP lists every word and its groups, and the old FT.SYNADD is gone."
minutes: 20
objectives:
  - Create and extend a synonym group with `FT.SYNUPDATE`
  - Explain how synonyms are applied at index time and expanded at query time
  - Skip the rescan with `SKIPINITIALSCAN`, and know what that leaves out
  - List synonyms with `FT.SYNDUMP`
sources:
  - title: "Synonym support"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/advanced-concepts/synonyms/
  - title: "FT.SYNUPDATE"
    url: https://redis.io/docs/latest/commands/ft.synupdate/
  - title: "FT.SYNDUMP"
    url: https://redis.io/docs/latest/commands/ft.syndump/
---

## Without synonyms

Two listings, one says automobile and one says car:

```console runnable
$ redis-cli HSET car:1 body 'a fast automobile'
(integer) 1

$ redis-cli HSET car:2 body 'a red car'
(integer) 1

$ redis-cli FT.CREATE cars ON HASH PREFIX 1 car: SCHEMA body TEXT
OK

$ until [ "$(redis-cli FT.INFO cars | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH cars car NOCONTENT
1) (integer) 1
2) "car:2"
```

## FT.SYNUPDATE

`FT.SYNUPDATE index group word...` puts words in a synonym group, creating the group or adding to it. The group id is any name you choose:

```console runnable
$ redis-cli FT.SYNUPDATE cars vehicles car automobile vehicle
OK

$ until [ "$(redis-cli FT.INFO cars | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH cars car NOCONTENT
1) (integer) 2
2) "car:2"
3) "car:1"

$ redis-cli FT.EXPLAINCLI cars car
1) UNION {
2)   car
3)   ~vehicles(expanded)
4)   +car(expanded)
5) }
6) 
```

Synonyms work at both ends. When a document is indexed, a word in a group is also indexed as the group, `~vehicles`. When a query has a word in a group, it is expanded to the group too, as the tree shows. So the update **rescanned** the existing documents in the background, which is why the example waits before searching; `SKIPINITIALSCAN` skips that, and then only documents written afterwards carry the group.

New documents pick up the group as they are written:

```console runnable
$ redis-cli HSET car:3 body 'a blue vehicle'
(integer) 1

$ redis-cli FT.SEARCH cars automobile NOCONTENT
1) (integer) 3
2) "car:1"
3) "car:2"
4) "car:3"
```

## FT.SYNDUMP

`FT.SYNDUMP index` lists every word with the groups it belongs to:

```console runnable
$ redis-cli FT.SYNUPDATE cars vehicles auto
OK

$ redis-cli FT.SYNDUMP cars
1) "vehicle"
2) 1) "vehicles"
3) "automobile"
4) 1) "vehicles"
5) "auto"
6) 1) "vehicles"
7) "car"
8) 1) "vehicles"
```

A word may belong to several groups. There is no command to remove a word from a group; rebuild the index to drop synonyms. The old `FT.SYNADD`, which made up the group id itself, is gone and replies "No longer supported, use FT.SYNUPDATE".

Synonyms are symmetric: every word in a group matches every other. For one-way rules ("laptop" should find "notebook", not the reverse) expand the query in the application instead.

```mistakes
- **Searching right after FT.SYNUPDATE.** Existing documents are rescanned in the background; wait.
- **Using SKIPINITIALSCAN on a full index.** Existing documents never get the group.
- **Expecting one-way synonyms.** Groups are symmetric.
- **Calling FT.SYNADD.** It was removed; use FT.SYNUPDATE with your own group id.
```

## Practice

```quiz
id: syn-when
question: Why does FT.SYNUPDATE rescan existing documents?
options:
  - To rebuild the whole index
  - text: Synonyms are indexed with each document, so existing ones must be indexed again
    correct: true
  - To delete old synonyms
  - It does not
explain: SKIPINITIALSCAN skips the rescan.
```

```quiz
id: syn-symmetric
question: Group g holds sofa and couch. Does a search for couch find a document that says sofa?
options:
  - text: Yes; groups are symmetric
    correct: true
  - Only if sofa was added first
  - Only with VERBATIM
  - No
explain: Every word matches every other in the group.
```

```task
id: syn-sizes
title: Sizes that mean the same
goal: |
  The `shirt:` hashes describe sizes as `large`, `big` or `xl`. An index `shirts` covers their `body`. Make a synonym group `size_l` on `shirts` so that `FT.SEARCH shirts large` finds all three shirts.
setup: |
  redis-cli FT.DROPINDEX shirts >/dev/null 2>&1
  redis-cli HSET shirt:1 body 'a large cotton shirt' >/dev/null
  redis-cli HSET shirt:2 body 'a big linen shirt' >/dev/null
  redis-cli HSET shirt:3 body 'size xl wool shirt' >/dev/null
  redis-cli FT.CREATE shirts ON HASH PREFIX 1 shirt: SCHEMA body TEXT >/dev/null
hints:
  - "`redis-cli FT.SYNUPDATE shirts size_l large big xl`"
checks:
  - name: large finds three shirts
    run: i=0; until [ "$(redis-cli FT.SEARCH shirts large LIMIT 0 0)" = 3 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.SEARCH shirts large LIMIT 0 0
    expect: "3"
  - name: the group is named size_l
    run: redis-cli FT.SYNDUMP shirts | grep -c size_l | awk '$1 >= 3 {print "ok"}'
    expect: ok
solution: |
  redis-cli FT.SYNUPDATE shirts size_l large big xl
```
