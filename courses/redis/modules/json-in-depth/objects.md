---
id: objects
title: Objects in JSON
summary: "List an object's member names with JSON.OBJKEYS and count them with JSON.OBJLEN, on one object or every object a path matches, and use them to inspect documents whose shape varies. Add, rename and remove members with the commands you already know."
minutes: 20
objectives:
  - List member names with `JSON.OBJKEYS` and count them with `JSON.OBJLEN`
  - Run both over every object a wildcard or recursive path matches
  - Add, replace and remove members with `JSON.SET`, `JSON.MERGE` and `JSON.DEL`
  - Rename a member, knowing that it takes two writes
sources:
  - title: "JSON.OBJKEYS"
    url: https://redis.io/docs/latest/commands/json.objkeys/
  - title: "JSON.OBJLEN"
    url: https://redis.io/docs/latest/commands/json.objlen/
---

## JSON.OBJKEYS and JSON.OBJLEN

A catalog document holds fixed members and a `specs` object whose members differ from product to product. `JSON.OBJKEYS key [path]` lists an object's member names, in the order they sit in the document. `JSON.OBJLEN key [path]` counts them:

```console runnable
$ redis-cli JSON.OBJKEYS catalog:1 '$.specs'
1) 1) "weight_kg"
   2) "warranty_years"

$ redis-cli JSON.OBJLEN catalog:1 '$'
1) (integer) 10

$ redis-cli JSON.OBJLEN catalog:1 '$.price'
1) (nil)
```

The nested reply is one list of names per match. A match that is not an object gets nil, here the number `price`. With a legacy path both return the first match directly:

```console runnable
$ redis-cli JSON.OBJKEYS catalog:1 .specs
1) "weight_kg"
2) "warranty_years"
```

## Over many objects

A wildcard runs them over every object it matches. This document has one object per warehouse:

```console runnable
$ redis-cli JSON.SET stock:9 '$' '{"lisbon":{"desk":4,"lamp":2},"porto":{"desk":1},"faro":{}}'
OK

$ redis-cli JSON.OBJKEYS stock:9 '$.*'
1) 1) "desk"
   2) "lamp"
2) 1) "desk"
3) (empty array)

$ redis-cli JSON.OBJLEN stock:9 '$.*'
1) (integer) 2
2) (integer) 1
3) (integer) 0
```

Neither command returns the warehouse names with the counts; the replies come in the order of the members in the document, so `JSON.OBJKEYS stock:9 '$'` gives the names to pair them with.

## Changing members

There are no special commands for adding or removing members. `JSON.SET` adds or replaces one, `JSON.MERGE` adds several, and `JSON.DEL` removes one:

```console runnable
$ redis-cli JSON.SET stock:9 '$.faro.desk' 6
OK

$ redis-cli JSON.MERGE stock:9 '$.porto' '{"lamp":3,"chair":2}'
OK

$ redis-cli JSON.DEL stock:9 '$.lisbon.lamp'
(integer) 1

$ redis-cli --raw JSON.GET stock:9
{"lisbon":{"desk":4},"porto":{"desk":1,"lamp":3,"chair":2},"faro":{"desk":6}}
```

There is no rename either. Renaming is a copy and a delete, so do both in one `JSON.MERGE` with the old name set to null:

```console runnable
$ redis-cli JSON.MERGE stock:9 '$.porto' '{"seat":2,"chair":null}'
OK

$ redis-cli --raw JSON.GET stock:9 '$.porto'
[{"desk":1,"lamp":3,"seat":2}]
```

`seat` took the place `chair` had, not the end. A new member goes at the end of the object, and deleting a member moves the last member into the gap, so the merge first added `seat` last, then moved it into `chair`'s slot. Code that depends on member order should sort the names itself.

The value had to be known to write it under the new name. For a value you do not know yet, you read it first, and the next lesson, on atomic updates, shows why two steps like that need care.

```mistakes
- **Relying on member order.** New members go last, but a delete moves the last member into the gap; sort the names if order matters.
- **Expecting member names paired with counts.** OBJLEN over $.* returns counts in document order only.
- **Looking for a rename command.** Rename by writing the new name and deleting the old, in one MERGE.
```

## Practice

```quiz
id: obj-nil
question: What does JSON.OBJLEN k '$.price' return when price is a number?
options:
  - 0
  - 1
  - text: nil for that match
    correct: true
  - An error
explain: Only objects have members.
```

```quiz
id: obj-rename
question: How do you rename member old to new, holding 5, in one atomic command?
options:
  - JSON.RENAME k '$.old' new
  - text: "JSON.MERGE k '$' '{\"new\":5,\"old\":null}'"
    correct: true
  - RENAME k old new
  - JSON.SET k '$.new' '$.old'
explain: The merge sets one and deletes the other.
```

```task
id: obj-count
title: Count the spec fields
goal: |
  Write the number of members in the `specs` object of `catalog:2`, as `JSON.OBJLEN` with the legacy path `.specs` prints it, to `~/lab/specs.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli JSON.OBJLEN catalog:2 .specs > ~/lab/specs.txt`"
checks:
  - name: specs.txt matches the document
    run: test "$(cat /home/learner/lab/specs.txt)" = "$(redis-cli JSON.OBJLEN catalog:2 .specs)" && echo match
    expect: match
solution: |
  redis-cli JSON.OBJLEN catalog:2 .specs > ~/lab/specs.txt
```

```task
id: obj-rename-member
title: Rename a member
goal: |
  In `settings:4`, rename the member `colour` to `color`, keeping its value `"blue"`, in one command.
setup: |
  redis-cli JSON.SET settings:4 '$' '{"theme":"dark","colour":"blue"}' >/dev/null
hints:
  - "`JSON.MERGE settings:4 '$' '{\"color\":\"blue\",\"colour\":null}'`"
checks:
  - name: color is blue and colour is gone
    run: redis-cli --raw JSON.GET settings:4
    expect: '{"theme":"dark","color":"blue"}'
solution: |
  redis-cli JSON.MERGE settings:4 '$' '{"color":"blue","colour":null}'
```
