---
id: atomic-updates
title: Atomic updates, and when to use a hash
summary: "See a lost update happen when two clients read, change and write a document, then avoid it: change values in place with one command, make a change conditional with a filter so it applies only while the condition holds, and change several documents at once with JSON.MSET. Finish by measuring a flat object as a hash and as JSON, and choosing between them."
minutes: 30
objectives:
  - Reproduce a lost update from read-modify-write on a document
  - Replace read-modify-write with one in-place command
  - Make an update conditional with a filter path, and read the empty reply when it does not apply
  - Change several documents atomically with `JSON.MSET`
  - Choose between a hash and a JSON document using memory, field expiry and shape
sources:
  - title: "JSON"
    url: https://redis.io/docs/latest/develop/data-types/json/
  - title: "JSON RAM usage"
    url: https://redis.io/docs/latest/develop/data-types/json/ram/
  - title: "JSONPath"
    url: https://redis.io/docs/latest/develop/data-types/json/path/
---

## A lost update

Redis runs one command at a time, so each command sees and leaves a whole document. A change made of several commands has no such guarantee. Here two shop clients each sell one desk. Each reads the stock, takes one off, and writes the result back. They read before either writes, which happens whenever two requests arrive close together:

```console runnable
$ redis-cli JSON.SET inv:1 '$' '{"sku":"desk","stock":5}'
OK

$ a=$(redis-cli JSON.GET inv:1 .stock); b=$(redis-cli JSON.GET inv:1 .stock); echo "A read $a, B read $b"
A read 5, B read 5

$ redis-cli JSON.SET inv:1 '$.stock' $((a - 1))
OK

$ redis-cli JSON.SET inv:1 '$.stock' $((b - 1))
OK

$ redis-cli JSON.GET inv:1 .stock
"4"
```

Two desks were sold and the stock dropped by one. B's write was based on a value A had already changed, so A's change was lost.

## One command instead

`JSON.NUMINCRBY` reads and writes inside Redis, in one command, so nothing can run between the two:

```console runnable
$ redis-cli JSON.SET inv:1 '$.stock' 5
OK

$ for i in $(seq 1 5); do redis-cli JSON.NUMINCRBY inv:1 '$.stock' -1 > /dev/null & done; wait

$ redis-cli JSON.GET inv:1 .stock
"0"
```

Five clients ran at the same time and all five changes stuck. The same holds for the other in-place commands: `JSON.ARRAPPEND`, `JSON.ARRPOP`, `JSON.STRAPPEND`, `JSON.TOGGLE` and `JSON.MERGE`. Prefer them to reading a value into the client and writing it back.

## A condition in the path

The loop above would happily take the stock below zero. A filter path puts the condition into the same command: the update applies only to the values the filter matches, and the check and the change happen together. Filters select array elements, so the stock lives in an array of lines:

```console runnable
$ redis-cli JSON.SET inv:2 '$' '{"lines":[{"sku":"desk","stock":1},{"sku":"lamp","stock":0}]}'
OK

$ redis-cli JSON.NUMINCRBY inv:2 '$.lines[?(@.sku=="desk" && @.stock>0)].stock' -1
"[0]"

$ redis-cli JSON.NUMINCRBY inv:2 '$.lines[?(@.sku=="desk" && @.stock>0)].stock' -1
"[]"

$ redis-cli JSON.NUMINCRBY inv:2 '$.lines[?(@.sku=="lamp" && @.stock>0)].stock' -1
"[]"
```

The first call sold the last desk. The second found no desk with stock left, so it changed nothing and returned an empty array. The application reads `[]` as "sold out". `JSON.SET` and `JSON.DEL` accept the same filters, so "set the status of every line still pending" is one command too.

## Several documents at once

`JSON.MSET` writes several paths in several documents as one step, so no client sees some written and others not:

```console runnable
$ redis-cli JSON.SET order:77 '$' '{"status":"new"}'
OK

$ redis-cli JSON.MSET order:77 '$.status' '"paid"' inv:1 '$.stock' 10 inv:2 '$.lines[0].stock' 3
OK

$ redis-cli JSON.GET order:77 .status
"\"paid\""

$ redis-cli JSON.GET inv:2 '$.lines[0].stock'
"[3]"
```

A change that must read first and decide, across documents or commands, needs a transaction or a script, which later modules cover.

## A hash or a document?

A flat object of short fields fits both types. Measure both:

```console runnable
$ redis-cli HSET acct:h name Ada plan pro city Lisbon seats 5
(integer) 4

$ redis-cli JSON.SET acct:j '$' '{"name":"Ada","plan":"pro","city":"Lisbon","seats":5}'
OK

$ redis-cli MEMORY USAGE acct:h
(integer) 77

$ redis-cli MEMORY USAGE acct:j
(integer) 112
```

The hash is a compact listpack (see [[hashes]]) and the document is a tree of nodes, so the hash is smaller. It also gives each field its own expiry with `HEXPIRE`, which a document member does not have; `EXPIRE` works on a JSON key only as a whole.

Pick a document when the data has its own shape: nested objects, arrays, numbers and booleans that must stay typed, or values a search index will read by path. Pick a hash when the object is flat, the fields are strings or counters, and memory or per-field expiry matters. Both update single fields in place, so neither needs a read-modify-write for a simple change.

```mistakes
- **Reading a value into the client to change it.** Another client can write between the read and the write; use the in-place command.
- **Reading an empty reply as an error.** [] from a filtered update means the condition did not hold, which is the answer.
- **Putting a filter on an object's members.** Filters select array elements; keep conditional values in an array.
- **Choosing JSON for flat string fields by habit.** A hash is smaller and can expire fields one by one.
```

## Practice

```quiz
id: au-lost
question: Two clients read stock 5 with JSON.GET, and each writes stock - 1 with JSON.SET. What is the stock?
options:
  - '3'
  - text: '4'
    correct: true
  - '5'
  - It depends on the server load
explain: Both wrote 4; one update was lost.
```

```quiz
id: au-empty
question: "JSON.NUMINCRBY k '$.lines[?(@.stock>0)].stock' -1 returns []. What does that mean?"
options:
  - The key does not exist
  - text: No line had stock left, so nothing changed
    correct: true
  - The stock went negative
  - The filter syntax is wrong
explain: An empty array is no match; the condition and the change run together.
```

```quiz
id: au-hash
question: Which need points to a hash rather than JSON?
options:
  - Nested arrays of objects
  - text: Expiring individual fields
    correct: true
  - Typed booleans
  - Indexing values by path
explain: HEXPIRE expires hash fields; JSON expires only whole keys.
```

```task
id: au-reserve
title: Reserve only while in stock
goal: |
  `inv:50` has an array `lines` of objects with `sku` and `stock`. Take one `chair` from stock with a single command that changes nothing when no chair is left. Run the same command three times; the stock starts at 2 and must end at 0, not below.
setup: |
  redis-cli JSON.SET inv:50 '$' '{"lines":[{"sku":"chair","stock":2},{"sku":"desk","stock":4}]}' >/dev/null
hints:
  - "`JSON.NUMINCRBY inv:50 '$.lines[?(@.sku==\"chair\" && @.stock>0)].stock' -1`"
checks:
  - name: chair stock is 0
    run: redis-cli --raw JSON.GET inv:50 '$.lines[0].stock'
    expect: '[0]'
  - name: desk stock is unchanged
    run: redis-cli --raw JSON.GET inv:50 '$.lines[1].stock'
    expect: '[4]'
solution: |
  redis-cli JSON.NUMINCRBY inv:50 '$.lines[?(@.sku=="chair" && @.stock>0)].stock' -1
  redis-cli JSON.NUMINCRBY inv:50 '$.lines[?(@.sku=="chair" && @.stock>0)].stock' -1
  redis-cli JSON.NUMINCRBY inv:50 '$.lines[?(@.sku=="chair" && @.stock>0)].stock' -1
```

```task
id: au-counter
title: A safe counter
goal: |
  `page:3` is a JSON document with `hits` at 0. Run 20 increments of `hits` by 1 in parallel, as background jobs, so that none is lost and `hits` ends at 20.
setup: |
  redis-cli JSON.SET page:3 '$' '{"path":"/","hits":0}' >/dev/null
hints:
  - "`for i in $(seq 1 20); do redis-cli JSON.NUMINCRBY page:3 '$.hits' 1 > /dev/null & done; wait`"
checks:
  - name: hits is 20
    run: redis-cli --raw JSON.GET page:3 '$.hits'
    expect: '[20]'
solution: |
  for i in $(seq 1 20); do redis-cli JSON.NUMINCRBY page:3 '$.hits' 1 > /dev/null & done; wait
```
