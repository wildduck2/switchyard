---
id: json-types-and-memory
title: JSON types and memory
summary: "Every value in a document has a JSON type: read it with JSON.TYPE, empty containers and zero numbers with JSON.CLEAR, flip booleans with JSON.TOGGLE, read a document as RESP structures with JSON.RESP or RESP3's FORMAT, and measure memory with JSON.DEBUG MEMORY, including the 8.8 FPHA option that stores number arrays as compact floats."
minutes: 30
objectives:
  - Read value types with `JSON.TYPE`
  - Reset values with `JSON.CLEAR` and flip booleans with `JSON.TOGGLE`
  - Read a document as RESP with `JSON.RESP`, and expanded with `FORMAT` over RESP3
  - Measure a document or a path with `JSON.DEBUG MEMORY`
  - Store homogeneous number arrays compactly with `JSON.SET ... FPHA` (8.8)
sources:
  - title: "JSON RAM usage"
    url: https://redis.io/docs/latest/develop/data-types/json/ram/
  - title: "JSON and RESP3"
    url: https://redis.io/docs/latest/develop/data-types/json/resp3/
  - title: "JSON performance"
    url: https://redis.io/docs/latest/develop/data-types/json/performance/
  - title: "JSON.DEBUG"
    url: https://redis.io/docs/latest/commands/json.debug/
---

## JSON.TYPE

```console runnable
$ redis-cli JSON.SET t '$' '{"s":"x","n":1.5,"i":3,"b":true,"z":null,"a":[1],"o":{}}'
OK

$ redis-cli JSON.TYPE t '$.n'
1) "number"

$ redis-cli JSON.TYPE t '$.*'
1) "string"
2) "number"
3) "integer"
4) "boolean"
5) "null"
6) "array"
7) "object"
```

The types are `string`, `number` (floats), `integer`, `boolean`, `null`, `array` and `object`. Redis keeps integers and floats apart, which matters for arithmetic in the next module.

## JSON.CLEAR and JSON.TOGGLE

`JSON.CLEAR key [path]` empties arrays and objects and sets numbers to 0, returning how many values it cleared. `JSON.TOGGLE key path` flips booleans and returns the new values:

```console runnable
$ redis-cli JSON.CLEAR t '$.*'
(integer) 3

$ redis-cli JSON.TOGGLE t '$.b'
1) (integer) 0

$ redis-cli JSON.GET t
"{\"s\":\"x\",\"n\":0,\"i\":0,\"b\":false,\"z\":null,\"a\":[],\"o\":{}}"
```

`CLEAR` reset `n`, `i` and `a`, and returned 3: `o` was already empty, so it did not count. Strings, booleans and nulls are left alone. A path can name several members at once with a union, `$["beta","dark_mode"]`, which the task below uses. A toggle is atomic, so two clients flipping a feature flag never lose a flip.

## JSON.RESP and FORMAT

`JSON.RESP` returns a document as nested RESP data instead of text, so a client can walk it without a JSON parser: objects start with `{`, arrays with `[`, and over RESP2 a float arrives as a bulk string, `"12.8"`, while an integer is an integer:

```console runnable
$ redis-cli JSON.RESP catalog:1 '$.specs'
1) 1) {
   2) "weight_kg"
   3) "12.8"
   4) "warranty_years"
   5) (integer) 5
```

Over RESP3, `JSON.GET ... FORMAT EXPAND` does the same with RESP3's maps and doubles ([RESP3](https://redis.io/docs/latest/develop/data-types/json/resp3/)); over RESP2 the server refuses it:

```console runnable
$ redis-cli JSON.GET catalog:1 FORMAT EXPAND '$.specs'
(error) ERR FORMAT argument is not supported on RESP2

$ redis-cli -3 JSON.GET catalog:1 FORMAT EXPAND '$.specs'
1) 1) 1# "weight_kg" => (double) 12.8
      2# "warranty_years" => (integer) 5
```

## Memory

`JSON.DEBUG MEMORY key [path]` returns the bytes a document, or a part of it, takes:

```console runnable
$ redis-cli JSON.DEBUG MEMORY catalog:1
(integer) 512

$ redis-cli JSON.DEBUG MEMORY catalog:1 '$.tags'
1) (integer) 40

$ redis-cli MEMORY USAGE catalog:1
(integer) 544
```

Every value in the tree carries a node of its own, so a document takes more memory than its text, often several times more for small values ([RAM usage](https://redis.io/docs/latest/develop/data-types/json/ram/)). `MEMORY USAGE` adds the key and the dictionary entry.

## FPHA: compact number arrays (8.8)

Redis already packs an array whose numbers are all integers or all floats: it stores them at the narrowest width that holds every value exactly. An array that mixes the two, like `[0.5,0.25,0.125,1]` with its integer `1`, falls back to one full JSON node per element. `JSON.SET ... FPHA type` (8.8) forces the array into packed floats of the width you choose, `BF16`, `FP16`, `FP32` or `FP64`, converting integers on the way:

```console runnable
$ redis-cli JSON.SET v1 '$' '[0.5,0.25,0.125,1]'
OK

$ redis-cli JSON.SET v2 '$' '[0.5,0.25,0.125,1]' FPHA FP32
OK

$ redis-cli JSON.DEBUG MEMORY v1
(integer) 88

$ redis-cli JSON.DEBUG MEMORY v2
(integer) 32

$ redis-cli JSON.GET v2
"[0.5,0.25,0.125,1.0]"
```

The array reads the same, as numbers, and took 32 bytes instead of 88. Each element went from a full JSON node to a packed 4-byte float, and the `1` came back as `1.0`.

An all-float array is packed without FPHA, so the option only pays when it picks a narrower width than Redis would. Values like `0.1` have no exact short float, so Redis keeps them as 64-bit floats, and FPHA trades exactness for space:

```console runnable
$ redis-cli JSON.SET v3 '$' '[0.1,0.2,0.3,0.4]'
OK

$ redis-cli JSON.SET v4 '$' '[0.1,0.2,0.3,0.4]' FPHA FP32
OK

$ redis-cli JSON.DEBUG MEMORY v3
(integer) 48

$ redis-cli JSON.DEBUG MEMORY v4
(integer) 32
```

The narrower types round the values, so `FP16` suits embeddings, which tolerate it, and not prices.

`JSON.DEBUG HELP` lists the debug subcommands. The docs' [performance](https://redis.io/docs/latest/develop/data-types/json/performance/) page gives the costs of the path operations: reaching a path is proportional to its depth and, for wildcards and recursive descent, to the values visited.

```mistakes
- **Assuming JSON memory equals the text length.** Every value is a tree node; measure with JSON.DEBUG MEMORY.
- **Using FPHA FP16 for money.** It rounds; use it for vectors.
- **Asking for FORMAT EXPAND over RESP2.** It needs RESP3.
- **Expecting CLEAR to empty strings.** It resets containers and numbers only.
```

## Practice

```quiz
id: jtm-fpha
question: What does FPHA FP32 change for an array of 1,000 floats?
options:
  - Its values become strings
  - text: It is stored as packed 32-bit floats, rounding values that need 64 bits
    correct: true
  - It is compressed with LZF
  - Nothing
explain: FPHA forces a float width (8.8); Redis would otherwise keep values like 0.1 at 64 bits.
```

```quiz
id: jtm-clear
question: What does JSON.CLEAR do to a number?
options:
  - Deletes it
  - text: Sets it to 0
    correct: true
  - Sets it to null
  - Nothing
explain: It empties containers and zeroes numbers.
```

```task
id: jtm-flag
title: Flip a flag
goal: |
  `flags:app` is a JSON document of feature flags. Flip `beta` and `dark_mode` in one command, and write the new values, as JSON.TOGGLE returns them, to `~/lab/flags.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli JSON.SET flags:app '$' '{"beta":false,"dark_mode":true,"new_ui":false}' >/dev/null
hints:
  - 'A JSONPath union names several members: `$["beta","dark_mode"]`.'
checks:
  - name: beta is true and dark_mode false
    run: redis-cli --raw JSON.GET flags:app
    expect: '{"beta":true,"dark_mode":false,"new_ui":false}'
solution: |
  redis-cli --raw JSON.TOGGLE flags:app '$["beta","dark_mode"]' > ~/lab/flags.txt
```
