---
id: documents-and-paths
title: Documents and paths
summary: "The JSON type stores a whole JSON document at a key and lets you read and change any part of it by path. Learn JSONPath, with $ for the root, dots and brackets, wildcards, recursive descent and filters, the legacy dot paths that return single values, and when JSON beats a hash."
minutes: 35
objectives:
  - Store and read a JSON document with `JSON.SET` and `JSON.GET`
  - Write JSONPath expressions with `$`, `.field`, `[n]`, `[*]`, `..` and `[?()]` filters
  - Tell JSONPath replies, always arrays, from legacy path replies, single values
  - Say what a missing path returns in each syntax
  - Choose between a JSON document and a hash
sources:
  - title: "JSON"
    url: https://redis.io/docs/latest/develop/data-types/json/
  - title: "JSON path"
    url: https://redis.io/docs/latest/develop/data-types/json/path/
  - title: "JSON use cases"
    url: https://redis.io/docs/latest/develop/data-types/json/use_cases/
  - title: "Developer notes"
    url: https://redis.io/docs/latest/develop/data-types/json/developer/
---

## A document at a key

The JSON type stores a JSON document, nested objects and arrays included, and every command takes a **path** into it, so a client can read or change one field of a large document without moving the rest ([JSON](https://redis.io/docs/latest/develop/data-types/json/)). The lab's catalogue is JSON:

```console runnable
$ redis-cli --raw JSON.GET catalog:1
{"name":"Tyrell quiet ergonomic chair","category":"office","brand":"Tyrell","color":"red","price":891.33,"rating":4,"stock":3,"description":"A quiet red ergonomic chair from Tyrell, made for everyday use.","tags":["office","quiet","red"],"specs":{"weight_kg":12.8,"warranty_years":5}}

$ redis-cli TYPE catalog:1
ReJSON-RL
```

At a terminal redis-cli prints a JSON reply as a quoted string with every inner quote escaped, so this module reads documents with `--raw`, which prints the JSON as it is. The values keep their JSON types: `price` is a number, `tags` an array, `specs` an object. Inside Redis the document is parsed into a tree, not stored as text, which is why a path can reach any part of it directly.

## JSONPath

A path starts at `$`, the root:

```console runnable
$ redis-cli --raw JSON.GET catalog:1 '$.name'
["Tyrell quiet ergonomic chair"]

$ redis-cli --raw JSON.GET catalog:1 '$.specs.weight_kg'
[12.8]

$ redis-cli --raw JSON.GET catalog:1 '$.tags[0]' '$.tags[-1]'
{"$.tags[-1]":["red"],"$.tags[0]":["office"]}

$ redis-cli --raw JSON.GET catalog:1 '$.tags[*]'
["office","quiet","red"]

$ redis-cli --raw JSON.GET catalog:1 '$..warranty_years'
[5]
```

- **`.field`** or **`['field']`**: a member of an object.
- **`[n]`**: an array element, negative from the end; **`[a:b]`** a slice.
- **`[*]`** or **`.*`**: every element or member.
- **`..`**: recursive descent, every match at any depth.

Every JSONPath reply is an **array of matches**, because a path can match many values. With several paths, `JSON.GET` returns an object keyed by path. Paths need quotes in the shell for the `$` and the brackets.

## Filters

`[?(expression)]` keeps the elements of an array for which the expression is true; `@` is the current element:

```console runnable
$ redis-cli JSON.SET order:1 '$' '{"id":1,"lines":[{"sku":"A","qty":2,"price":10},{"sku":"B","qty":1,"price":45},{"sku":"C","qty":5,"price":3}]}'
OK

$ redis-cli --raw JSON.GET order:1 '$.lines[?(@.price>5)].sku'
["A","B"]

$ redis-cli --raw JSON.GET order:1 '$.lines[?(@.qty>1 && @.price<20)]'
[{"sku":"A","qty":2,"price":10},{"sku":"C","qty":5,"price":3}]

$ redis-cli --raw JSON.GET catalog:1 '$.tags[?(@=="red")]'
["red"]
```

Filters compare with `==`, `!=`, `<`, `<=`, `>`, `>=`, match regular expressions with `=~`, and combine with `&&` and `||`. They apply to arrays: a filter on an object's members returns nothing.

## Legacy paths

Before JSONPath, RedisJSON used a simpler syntax that starts with `.` instead of `$`. It is still accepted, and its replies differ: a legacy path returns **one value**, the first match, not an array:

```console runnable
$ redis-cli --raw JSON.GET catalog:1 .name
"Tyrell quiet ergonomic chair"

$ redis-cli --raw JSON.GET catalog:1 '$.nofield'
[]

$ redis-cli --raw JSON.GET catalog:1 .nofield
ERR Path does not exist

$ redis-cli --raw JSON.GET nokey
```

A missing JSONPath gives an empty array; a missing legacy path is an error; a missing key is nil. New code uses `$` paths, and the docs mark the legacy form as kept for compatibility ([developer notes](https://redis.io/docs/latest/develop/data-types/json/developer/)).

## JSON or a hash?

The docs' [use cases](https://redis.io/docs/latest/develop/data-types/json/use_cases/) page names the reasons to pick JSON: nested data, arrays, typed numbers and booleans, and partial updates deep inside a document. A flat object of string fields is smaller and faster as a hash. Both can be indexed by the query engine, which the search modules show.

```mistakes
- **Expecting a $ path to return a value.** It returns an array of matches.
- **Forgetting to quote paths in the shell.** $ and brackets are shell syntax.
- **Filtering an object's members with [?()].** Filters apply to arrays.
- **Mixing legacy and $ paths without knowing the reply shapes.** Legacy returns one value or an error.
- **Storing flat string-only objects as JSON.** A hash is smaller.
```

## Practice

```quiz
id: jp-array
question: What does JSON.GET k '$.name' return when name is "Ada"?
options:
  - '"Ada"'
  - text: '["Ada"]'
    correct: true
  - Ada
  - '{"name":"Ada"}'
explain: JSONPath replies are arrays of matches.
```

```quiz
id: jp-missing
question: What does a JSONPath that matches nothing return?
options:
  - nil
  - An error
  - text: An empty array
    correct: true
  - 'null'
explain: A missing legacy path is an error; a missing key is nil.
```

```task
id: jp-filter
title: Find the heavy items
goal: |
  `shipment:4` holds a JSON document with an array `items` of objects with `name` and `kg`. Write the names of the items heavier than 10 kg, as `JSON.GET` returns them with a JSONPath, to `~/lab/heavy.json`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli JSON.SET shipment:4 '$' '{"items":[{"name":"desk","kg":32},{"name":"lamp","kg":2},{"name":"chair","kg":11}]}' >/dev/null
hints:
  - "`JSON.GET shipment:4 '$.items[?(@.kg>10)].name'`"
checks:
  - name: heavy.json lists desk and chair
    run: cat /home/learner/lab/heavy.json
    expect: '["desk","chair"]'
solution: |
  redis-cli --raw JSON.GET shipment:4 '$.items[?(@.kg>10)].name' > ~/lab/heavy.json
```
