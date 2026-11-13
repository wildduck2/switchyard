---
id: reading-and-writing
title: Reading and writing JSON
summary: "Create documents and change parts of them with JSON.SET and its NX and XX conditions, merge a patch with JSON.MERGE, set several paths and keys atomically with JSON.MSET, read from many keys with JSON.MGET, format output with INDENT, NEWLINE and SPACE, and delete with JSON.DEL and JSON.FORGET."
minutes: 35
objectives:
  - Create a document and set values at paths with `JSON.SET`, with `NX` and `XX`
  - Apply a partial update with `JSON.MERGE`, including deletion by null
  - Set several key-path-value triples atomically with `JSON.MSET`, and read one path from many keys with `JSON.MGET`
  - Format `JSON.GET` output with `INDENT`, `NEWLINE` and `SPACE`
  - Delete with `JSON.DEL` and its alias `JSON.FORGET`
sources:
  - title: "JSON.SET"
    url: https://redis.io/docs/latest/commands/json.set/
  - title: "JSON.MERGE"
    url: https://redis.io/docs/latest/commands/json.merge/
  - title: "JSON.MSET"
    url: https://redis.io/docs/latest/commands/json.mset/
  - title: "JSON.MGET"
    url: https://redis.io/docs/latest/commands/json.mget/
---

## JSON.SET

`JSON.SET key path value` sets the value at a path. At `$` on a new key it creates the document; at a deeper path it changes or adds that part:

```console runnable
$ redis-cli JSON.SET user:900 '$' '{"name":"Rin","plan":"free","prefs":{"theme":"dark"}}'
OK

$ redis-cli JSON.SET user:900 '$.plan' '"pro"'
OK

$ redis-cli JSON.SET user:900 '$.prefs.lang' '"pt"'
OK

$ redis-cli JSON.SET user:900 '$.address.city' '"Lisbon"'
(nil)

$ redis-cli --raw JSON.GET user:900
{"name":"Rin","plan":"pro","prefs":{"theme":"dark","lang":"pt"}}
```

The value is JSON, so a string needs its own double quotes inside the shell's single quotes. Setting a new member of an existing object adds it; but `address` did not exist, and a path can only create its **last** step, so the fourth call returned nil and changed nothing.

`NX` sets only if the path does not exist, `XX` only if it does:

```console runnable
$ redis-cli JSON.SET user:900 '$.plan' '"team"' NX
(nil)

$ redis-cli JSON.SET user:900 '$.created' '"2026-11-13"' NX
OK

$ redis-cli JSON.SET user:900 '$.nickname' '"r"' XX
(nil)
```

## JSON.MERGE

`JSON.MERGE key path patch` (2.6) applies an RFC 7396 merge patch: members of the patch are set, objects merge recursively, and a member set to `null` is **deleted**:

```console runnable
$ redis-cli JSON.MERGE user:900 '$' '{"plan":"team","prefs":{"lang":null,"font":"mono"},"address":{"city":"Porto"}}'
OK

$ redis-cli --raw JSON.GET user:900
{"name":"Rin","plan":"team","prefs":{"theme":"dark","font":"mono"},"created":"2026-11-13","address":{"city":"Porto"}}
```

The patch changed the plan, removed `prefs.lang`, added `prefs.font`, and created `address` with its city, which `JSON.SET` could not do in one step. Arrays in a patch replace arrays; they are not merged element by element.

## JSON.MSET and JSON.MGET

`JSON.MSET key path value [key path value ...]` (2.6) sets several values, in one or several documents, atomically:

```console runnable
$ redis-cli JSON.MSET user:900 '$.plan' '"free"' catalog:1 '$.stock' 9 catalog:2 '$.stock' 4
OK

$ redis-cli --raw JSON.MGET catalog:1 catalog:2 catalog:999 '$.stock'
[9]
[4]
```

`JSON.MGET keys... path` reads one path from many documents, nil for missing keys. Both need their keys in one slot in a cluster.

## Formatting

`JSON.GET` returns compact JSON. `INDENT`, `NEWLINE` and `SPACE` pretty-print it for people. `$'\n'` is Bash's way to write a newline character as an argument:

```console runnable
$ redis-cli --raw JSON.GET user:900 INDENT '  ' NEWLINE $'\n' SPACE ' '
{
  "name": "Rin",
  "plan": "free",
  "prefs": {
    "theme": "dark",
    "font": "mono"
  },
  "created": "2026-11-13",
  "address": {
    "city": "Porto"
  }
}
```

## Deleting

`JSON.DEL key [path]` deletes the value at a path, or the whole key with no path or `$`, and returns how many values it deleted. `JSON.FORGET` is an alias:

```console runnable
$ redis-cli JSON.DEL user:900 '$.address'
(integer) 1

$ redis-cli JSON.FORGET user:900 '$.nosuch'
(integer) 0

$ redis-cli JSON.DEL user:900
(integer) 1

$ redis-cli EXISTS user:900
(integer) 0
```

```mistakes
- **Forgetting the inner quotes on a string value.** '"pro"' is a JSON string; 'pro' is not valid JSON.
- **Expecting JSON.SET to create intermediate objects.** Only the last step of a path is created; use JSON.MERGE or set the parent.
- **Expecting JSON.MERGE to merge arrays.** A patch array replaces the array.
- **Deleting with null in JSON.SET.** null sets the value null; it deletes only in MERGE.
```

## Practice

```quiz
id: jrw-merge-null
question: In JSON.MERGE, what does a member set to null do?
options:
  - Sets it to null
  - text: Deletes it
    correct: true
  - Is ignored
  - Fails the merge
explain: That is the merge-patch rule.
```

```quiz
id: jrw-intermediate
question: k is {"a":1}. What does JSON.SET k '$.b.c' 2 do?
options:
  - Creates b and sets c
  - text: Nothing, because b does not exist and only the last step of a path is created
    correct: true
  - Sets a to 2
  - Fails with a syntax error
explain: Use JSON.MERGE k '$' '{"b":{"c":2}}' instead.
```

```task
id: jrw-patch
title: Patch a profile
goal: |
  `profile:7` is a JSON document. In one command, set its `plan` to `"pro"`, remove its `trial` member, and add `limits` with `seats` = 5.
setup: |
  redis-cli JSON.SET profile:7 '$' '{"name":"Kai","plan":"free","trial":true}' >/dev/null
hints:
  - "`JSON.MERGE profile:7 '$' '{\"plan\":\"pro\",\"trial\":null,\"limits\":{\"seats\":5}}'`"
checks:
  - name: the document is patched
    run: redis-cli --raw JSON.GET profile:7
    expect: '{"name":"Kai","plan":"pro","limits":{"seats":5}}'
solution: |
  redis-cli JSON.MERGE profile:7 '$' '{"plan":"pro","trial":null,"limits":{"seats":5}}'
```

```task
id: jrw-mget
title: Stock across products
goal: |
  Write the `stock` of `catalog:10`, `catalog:11` and `catalog:12`, as one `JSON.MGET` with a JSONPath returns them, to `~/lab/stock.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli --raw JSON.MGET catalog:10 catalog:11 catalog:12 '$.stock'`"
checks:
  - name: stock.txt matches the documents
    run: test "$(cat /home/learner/lab/stock.txt)" = "$(redis-cli --raw JSON.MGET catalog:10 catalog:11 catalog:12 '$.stock')" && wc -l < /home/learner/lab/stock.txt | tr -d ' '
    expect: "3"
solution: |
  redis-cli --raw JSON.MGET catalog:10 catalog:11 catalog:12 '$.stock' > ~/lab/stock.txt
```
