---
id: numbers-and-strings
title: Numbers and strings in JSON
summary: "Change numbers in place with JSON.NUMINCRBY, JSON.NUMMULTBY and JSON.NUMPOWBY, which return the new values, and grow and measure strings with JSON.STRAPPEND and JSON.STRLEN. See what each returns for a missing path, a value of the wrong type, and an overflow."
minutes: 25
objectives:
  - Add to a number with `JSON.NUMINCRBY`, including negative and fractional amounts
  - Multiply with `JSON.NUMMULTBY` and raise to a power with `JSON.NUMPOWBY`
  - Append to a string with `JSON.STRAPPEND` and measure it with `JSON.STRLEN`
  - Tell apart the replies for a missing path, a value of the wrong type, and an overflow
sources:
  - title: "JSON.NUMINCRBY"
    url: https://redis.io/docs/latest/commands/json.numincrby/
  - title: "JSON.NUMMULTBY"
    url: https://redis.io/docs/latest/commands/json.nummultby/
  - title: "JSON.STRAPPEND"
    url: https://redis.io/docs/latest/commands/json.strappend/
  - title: "JSON.STRLEN"
    url: https://redis.io/docs/latest/commands/json.strlen/
---

## JSON.NUMINCRBY

`JSON.NUMINCRBY key path value` adds `value` to the number at the path and returns the new value. It is `INCRBY` from [[strings]], for a number inside a document:

```console runnable
$ redis-cli JSON.SET product:900 '$' '{"name":"Desk lamp","stock":12,"price":19.5,"views":0}'
OK

$ redis-cli JSON.NUMINCRBY product:900 '$.views' 1
"[1]"

$ redis-cli JSON.NUMINCRBY product:900 '$.stock' -3
"[9]"

$ redis-cli JSON.NUMINCRBY product:900 '$.price' 0.25
"[19.75]"
```

The reply is a JSON array in a string, one new value per match. A negative amount subtracts, and a fractional amount works on any number. There is no separate decrement command.

`$..` changes every match at once:

```console runnable
$ redis-cli JSON.SET shelf:1 '$' '{"a":{"count":1},"b":{"count":5},"c":{"label":"x"}}'
OK

$ redis-cli JSON.NUMINCRBY shelf:1 '$..count' 10
"[11,15]"
```

## What comes back when it cannot add

Three cases look alike at first and mean different things:

```console runnable
$ redis-cli JSON.NUMINCRBY product:900 '$.nosuch' 1
"[]"

$ redis-cli JSON.NUMINCRBY product:900 '$.name' 1
"[null]"

$ redis-cli JSON.SET product:900 '$.big' 9223372036854775807
OK

$ redis-cli JSON.NUMINCRBY product:900 '$.big' 1
(error) ERR numeric overflow
```

An empty array means the path matched nothing. `null` means it matched a value that is not a number, here the string `name`, which stays unchanged. An integer that would pass the 64-bit limit is an error, and the value stays as it was.

With the legacy path syntax the reply is the bare value of the first match:

```console runnable
$ redis-cli JSON.NUMINCRBY product:900 .views 1
"2"
```

## JSON.NUMMULTBY and JSON.NUMPOWBY

`JSON.NUMMULTBY key path value` multiplies, and `JSON.NUMPOWBY key path value` raises to a power. A 10% price rise is one multiplication:

```console runnable
$ redis-cli JSON.NUMMULTBY product:900 '$.price' 1.1
"[21.725]"

$ redis-cli JSON.SET grid:1 '$' '{"side":3}'
OK

$ redis-cli JSON.NUMPOWBY grid:1 '$.side' 2
"[9]"
```

The results are floating-point numbers, so money stored this way picks up the usual binary rounding. Store prices in cents as integers when they must be exact, and add whole cents.

## JSON.STRAPPEND and JSON.STRLEN

`JSON.STRAPPEND key [path] value` appends to a string and returns its new length. The value is JSON, so it is a quoted string:

```console runnable
$ redis-cli JSON.STRAPPEND product:900 '$.name' '" (warm white)"'
1) (integer) 22

$ redis-cli --raw JSON.GET product:900 '$.name'
["Desk lamp (warm white)"]

$ redis-cli JSON.STRLEN product:900 '$.name'
1) (integer) 22

$ redis-cli JSON.STRAPPEND product:900 '$.name' 'x'
(error) ERR expected value at line 1 column 1
```

The last call passed `x`, which is not valid JSON. `JSON.STRLEN` on a value that is not a string gives nil for that match, the same rule the array commands follow.

```mistakes
- **Looking for a decrement command.** NUMINCRBY with a negative amount is the decrement.
- **Reading [] and [null] as the same.** [] matched nothing; [null] matched a value that is not a number.
- **Keeping exact money in floats.** NUMMULTBY returns binary floats; store cents as integers.
- **Passing a bare word to STRAPPEND.** The value must be a JSON string, '"..."'.
```

## Practice

```quiz
id: ns-null
question: JSON.NUMINCRBY k '$.name' 1 returns [null]. What happened?
options:
  - name was set to null
  - text: The path matched a value that is not a number, which stayed unchanged
    correct: true
  - The key does not exist
  - name was converted to 1
explain: An empty array would mean no match at all.
```

```quiz
id: ns-decr
question: How do you take 2 from $.stock?
options:
  - JSON.NUMDECRBY k '$.stock' 2
  - text: JSON.NUMINCRBY k '$.stock' -2
    correct: true
  - JSON.NUMMULTBY k '$.stock' -2
  - JSON.SET k '$.stock' -2
explain: There is no decrement command.
```

```quiz
id: ns-strappend
question: Which call appends the text ok to $.note?
options:
  - "JSON.STRAPPEND k '$.note' ok"
  - text: "JSON.STRAPPEND k '$.note' '\"ok\"'"
    correct: true
  - "JSON.APPEND k '$.note' ok"
  - "APPEND k ok"
explain: The value is JSON, so a string needs its quotes.
```

```task
id: ns-restock
title: Restock and reprice
goal: |
  `sku:500` is a JSON document. Add 25 to its `stock`, and double its `price`, using commands that change the numbers in place.
setup: |
  redis-cli JSON.SET sku:500 '$' '{"stock":5,"price":4}' >/dev/null
hints:
  - "`JSON.NUMINCRBY sku:500 '$.stock' 25`"
  - "`JSON.NUMMULTBY sku:500 '$.price' 2`"
checks:
  - name: stock is 30
    run: redis-cli --raw JSON.GET sku:500 '$.stock'
    expect: '[30]'
  - name: price is 8
    run: redis-cli --raw JSON.GET sku:500 '$.price'
    expect: '[8]'
solution: |
  redis-cli JSON.NUMINCRBY sku:500 '$.stock' 25
  redis-cli JSON.NUMMULTBY sku:500 '$.price' 2
```

```task
id: ns-suffix
title: Add a suffix
goal: |
  Append the text ` v2` (with its leading space) to the `title` of `relnotes:31`, then write the new length of `title`, as `JSON.STRLEN` with the legacy path `.title` prints it, to `~/lab/len.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli JSON.SET relnotes:31 '$' '{"title":"Release notes"}' >/dev/null
hints:
  - "`JSON.STRAPPEND relnotes:31 '$.title' '\" v2\"'`"
  - "`redis-cli JSON.STRLEN relnotes:31 .title > ~/lab/len.txt`"
checks:
  - name: the title has its suffix
    run: redis-cli --raw JSON.GET relnotes:31 .title
    expect: '"Release notes v2"'
  - name: len.txt holds 16
    run: cat /home/learner/lab/len.txt
    expect: "16"
solution: |
  redis-cli JSON.STRAPPEND relnotes:31 '$.title' '" v2"'
  redis-cli JSON.STRLEN relnotes:31 .title > ~/lab/len.txt
```
