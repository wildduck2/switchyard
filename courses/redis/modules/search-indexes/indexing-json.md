---
id: indexing-json
title: Indexing JSON
summary: "Index JSON documents with FT.CREATE ... ON JSON: name each field by a JSONPath and an AS alias, reach nested members, index every element of an array as tags, text or numbers, store vectors as JSON arrays, and return whole documents or chosen paths from a search."
minutes: 30
objectives:
  - Create an index over JSON documents with `ON JSON` and JSONPath fields
  - Name fields with `AS` and query them by alias
  - Index nested members and every element of an array
  - Return the whole document, a JSONPath or an alias from `FT.SEARCH`
  - Index a vector stored as a JSON array of numbers
sources:
  - title: "Index and query JSON documents"
    url: https://redis.io/docs/latest/develop/data-types/json/indexing_json/
  - title: "FT.CREATE"
    url: https://redis.io/docs/latest/commands/ft.create/
---

## ON JSON

The lab's 500 `catalog:` keys are JSON documents with nested `specs` and an array of `tags`:

```console runnable
$ redis-cli --raw JSON.GET catalog:1
{"name":"Tyrell quiet ergonomic chair","category":"office","brand":"Tyrell","color":"red","price":891.33,"rating":4,"stock":3,"description":"A quiet red ergonomic chair from Tyrell, made for everyday use.","tags":["office","quiet","red"],"specs":{"weight_kg":12.8,"warranty_years":5}}
```

An index over JSON names each field by a JSONPath, and `AS` gives it a short name to query by:

```console runnable
$ redis-cli FT.CREATE cat ON JSON PREFIX 1 catalog: SCHEMA '$.name' AS name TEXT '$.tags[*]' AS tags TAG '$.price' AS price NUMERIC SORTABLE '$.specs.weight_kg' AS weight NUMERIC '$.specs.warranty_years' AS warranty NUMERIC
OK

$ until [ "$(redis-cli FT.INFO cat | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

`$.specs.weight_kg` reaches into the nested object, which a hash cannot hold. `$.tags[*]` indexes **every** element of the array, so each tag is one TAG value, the way a comma-separated hash field works.

## Querying by alias

Queries use the alias with `@`, as with hash fields:

```console runnable
$ redis-cli FT.SEARCH cat '@tags:{quiet} @weight:[0 5]' LIMIT 0 2 RETURN 2 name weight
1) (integer) 11
2) "catalog:199"
3) 1) "name"
   2) "Globex quiet microphone"
   3) "weight"
   4) "0.2"
4) "catalog:100"
5) 1) "name"
   2) "Northwind quiet turntable"
   3) "weight"
   4) "1.1"
```

Without `RETURN` a JSON result carries the whole document under the field `$`. `RETURN` also accepts a JSONPath, which returns that part of each document:

```console runnable
$ redis-cli FT.SEARCH cat '@tags:{quiet} @warranty:[5 5]' LIMIT 0 1 SORTBY price ASC
1) (integer) 11
2) "catalog:460"
3) 1) "price"
   2) "190.94"
   3) "$"
   4) "{\"name\":\"Wayne quiet wireless headphones\",\"category\":\"audio\",\"brand\":\"Wayne\",\"color\":\"green\",\"price\":190.94,\"rating\":5,\"stock\":2,\"description\":\"A quiet green wireless headphones from Wayne, made for everyday use.\",\"tags\":[\"audio\",\"quiet\",\"green\"],\"specs\":{\"weight_kg\":1.2,\"warranty_years\":5}}"

$ redis-cli FT.SEARCH cat '@tags:{quiet} @warranty:[5 5]' LIMIT 0 1 SORTBY price ASC RETURN 1 '$.specs'
1) (integer) 11
2) "catalog:460"
3) 1) "$.specs"
   2) "{\"weight_kg\":1.2,\"warranty_years\":5}"
```

The sorted field comes along with the document because `SORTBY` used it.

## Writes keep it current

JSON writes update the index exactly as `HSET` does, including partial writes deep inside a document:

```console runnable
$ redis-cli JSON.ARRAPPEND catalog:302 '$.tags' '"bestseller"'
1) (integer) 4

$ redis-cli FT.SEARCH cat '@tags:{bestseller}' RETURN 1 name
1) (integer) 1
2) "catalog:302"
3) 1) "name"
   2) "Wayne waterproof hiking boots"

$ redis-cli JSON.NUMINCRBY catalog:302 '$.specs.weight_kg' 10
"[23.8]"

$ redis-cli FT.SEARCH cat '@tags:{bestseller} @weight:[0 5]' LIMIT 0 0
1) (integer) 0
```

## Arrays of text and numbers

A TEXT field over an array indexes the words of every element, and a NUMERIC field over an array matches when **any** element is in range:

```console runnable
$ redis-cli JSON.SET trip:1 '$' '{"title":"Coast","stops":["Lisbon old town","Sintra palace"],"days":[2,5]}'
OK

$ redis-cli JSON.SET trip:2 '$' '{"title":"North","stops":["Porto riverside","Braga cathedral"],"days":[3]}'
OK

$ redis-cli FT.CREATE trips ON JSON PREFIX 1 trip: SCHEMA '$.title' AS title TEXT '$.stops[*]' AS stops TEXT '$.days[*]' AS days NUMERIC
OK

$ until [ "$(redis-cli FT.INFO trips | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.SEARCH trips '@stops:palace' RETURN 1 title
1) (integer) 1
2) "trip:1"
3) 1) "title"
   2) "Coast"

$ redis-cli FT.SEARCH trips '@days:[4 10]' RETURN 1 title
1) (integer) 1
2) "trip:1"
3) 1) "title"
   2) "Coast"
```

## Types are checked

A JSON value keeps its type, and the index checks it. A NUMERIC field pointing at a string fails to index that document, as text in a NUMERIC hash field does:

```console runnable
$ redis-cli JSON.SET trip:3 '$' '{"title":"Odd","days":["three"]}'
OK

$ redis-cli FT.INFO trips | grep -A1 -E '^(num_docs|hash_indexing_failures)$'
num_docs
2
--
hash_indexing_failures
1
```

The counter is called `hash_indexing_failures` for JSON documents too. One case does not count as a failure: `"days":"three"`, a string with no array around it, has no elements for `$.days[*]` to match, so the document is indexed as if it had no `days` at all.

## Vectors in JSON

A vector in a JSON document is a plain array of numbers, which is easier to write than the packed bytes a hash needs. The field type is the same `VECTOR`:

```console runnable
$ redis-cli JSON.SET pt:1 '$' '{"label":"a","v":[0.1,0.2,0.3]}'
OK

$ redis-cli JSON.SET pt:2 '$' '{"label":"b","v":[0.9,0.8,0.7]}'
OK

$ redis-cli FT.CREATE pts ON JSON PREFIX 1 pt: SCHEMA '$.label' AS label TAG '$.v' AS v VECTOR FLAT 6 TYPE FLOAT32 DIM 3 DISTANCE_METRIC L2
OK

$ until [ "$(redis-cli FT.INFO pts | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.INFO pts | grep -A1 '^num_docs$'
num_docs
2
```

An array of the wrong length for `DIM` fails to index, like any other wrong type. A JSON vector costs more memory in the document than packed bytes; 8.8's `FPHA` option from [[json]] stores it compactly.

```mistakes
- **Querying by the JSONPath instead of the alias.** Give each path an AS name and query @name.
- **Forgetting [*] on an array of tags.** $.tags indexes the array as one value; $.tags[*] indexes each element.
- **Storing numbers as JSON strings.** "12.5" in quotes is a string and fails a NUMERIC field.
- **Expecting RETURN without paths to give fields.** A JSON hit returns the whole document as $.
```

## Practice

```quiz
id: ij-star
question: Why write '$.tags[*]' rather than '$.tags' for a TAG field?
options:
  - It is faster
  - text: '[*] indexes each element as its own tag'
    correct: true
  - '$.tags is invalid'
  - To make tags case-sensitive
explain: Each element becomes a separate value.
```

```quiz
id: ij-dollar
question: What does an FT.SEARCH hit on a JSON index return without RETURN?
options:
  - Only the key
  - text: The whole document as a field named $
    correct: true
  - Each indexed alias
  - The first 10 members
explain: RETURN with a JSONPath or alias narrows it.
```

```quiz
id: ij-numeric-array
question: '$.days[*] is a NUMERIC field and a document has days [2,5]. Does @days:[4 10] match it?'
options:
  - text: Yes, because one element is in range
    correct: true
  - No, because 2 is out of range
  - Only with DIALECT 2
  - It fails to index
explain: A multi-value numeric field matches on any element.
```

```task
id: ij-catalog
title: Index the catalog's warranty
goal: |
  Create an index named `warranty` over the `catalog:` JSON documents with `$.category` as a TAG aliased `category` and `$.specs.warranty_years` as NUMERIC aliased `years`. Wait for its scan, then write the number of `audio` documents with a warranty of at least 4 years, as `FT.SEARCH ... LIMIT 0 0` prints it, to `~/lab/audio.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli FT.CREATE warranty ON JSON PREFIX 1 catalog: SCHEMA '$.category' AS category TAG '$.specs.warranty_years' AS years NUMERIC`"
  - "`redis-cli FT.SEARCH warranty '@category:{audio} @years:[4 +inf]' LIMIT 0 0`"
checks:
  - name: the index covers the catalog
    run: i=0; until [ "$(redis-cli FT.INFO warranty 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.INFO warranty | grep -A1 '^num_docs$' | tail -1
    expect: "500"
  - name: audio.txt matches the index
    run: test "$(cat /home/learner/lab/audio.txt)" = "$(redis-cli FT.SEARCH warranty '@category:{audio} @years:[4 +inf]' LIMIT 0 0)" && echo match
    expect: match
solution: |
  redis-cli FT.CREATE warranty ON JSON PREFIX 1 catalog: SCHEMA '$.category' AS category TAG '$.specs.warranty_years' AS years NUMERIC
  until [ "$(redis-cli FT.INFO warranty | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
  redis-cli FT.SEARCH warranty '@category:{audio} @years:[4 +inf]' LIMIT 0 0 > ~/lab/audio.txt
```

```task
id: ij-recipes
title: Ingredients as tags
goal: |
  The `recipe:` JSON documents have an array `ingredients`. Create an index named `recipes` that indexes each ingredient as a TAG aliased `ing`, so that `FT.SEARCH recipes '@ing:{basil}'` finds both basil recipes.
setup: |
  redis-cli JSON.SET recipe:1 '$' '{"name":"Pesto","ingredients":["basil","garlic","pine nuts"]}' >/dev/null
  redis-cli JSON.SET recipe:2 '$' '{"name":"Caprese","ingredients":["tomato","mozzarella","basil"]}' >/dev/null
  redis-cli JSON.SET recipe:3 '$' '{"name":"Aioli","ingredients":["garlic","oil"]}' >/dev/null
hints:
  - "`redis-cli FT.CREATE recipes ON JSON PREFIX 1 recipe: SCHEMA '$.ingredients[*]' AS ing TAG`"
checks:
  - name: two recipes use basil
    run: i=0; until [ "$(redis-cli FT.INFO recipes 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.SEARCH recipes '@ing:{basil}' LIMIT 0 0
    expect: "2"
  - name: pine nuts is one tag
    run: redis-cli FT.SEARCH recipes '@ing:{pine nuts}' LIMIT 0 0
    expect: "1"
solution: |
  redis-cli FT.CREATE recipes ON JSON PREFIX 1 recipe: SCHEMA '$.ingredients[*]' AS ing TAG
```
