---
id: arrays-in-json
title: Arrays in JSON
summary: "Change arrays inside a document without rewriting them: JSON.ARRAPPEND and JSON.ARRINSERT add elements, JSON.ARRLEN counts them, JSON.ARRINDEX finds one, JSON.ARRPOP removes one and returns it, and JSON.ARRTRIM keeps a range. Each works on every array a path matches."
minutes: 30
objectives:
  - Add elements with `JSON.ARRAPPEND` and `JSON.ARRINSERT`, including negative indexes
  - Count elements with `JSON.ARRLEN` and find one with `JSON.ARRINDEX`
  - Remove and return an element with `JSON.ARRPOP`
  - Keep a range with `JSON.ARRTRIM`, and cap an array the way LTRIM caps a list
  - Read the per-match replies when a path matches several values
sources:
  - title: "JSON.ARRAPPEND"
    url: https://redis.io/docs/latest/commands/json.arrappend/
  - title: "JSON.ARRINSERT"
    url: https://redis.io/docs/latest/commands/json.arrinsert/
  - title: "JSON.ARRINDEX"
    url: https://redis.io/docs/latest/commands/json.arrindex/
  - title: "JSON.ARRPOP"
    url: https://redis.io/docs/latest/commands/json.arrpop/
  - title: "JSON.ARRTRIM"
    url: https://redis.io/docs/latest/commands/json.arrtrim/
  - title: "JSON.ARRLEN"
    url: https://redis.io/docs/latest/commands/json.arrlen/
---

## Why array commands

[[json]] showed `JSON.SET` replacing a value at a path. To add one tag to an array that way, a client would read the array, add the tag, and write the whole array back. Two clients doing that at once lose one of the tags. The array commands change the array **inside** Redis, in one command, so nothing is lost and only the new element crosses the network.

Every array command takes a path, and works on every array the path matches. The reply has one entry per match.

## JSON.ARRAPPEND

`JSON.ARRAPPEND key path value [value ...]` adds values to the end of the array and returns its new length:

```console runnable
$ redis-cli JSON.SET post:1 '$' '{"title":"Hello","tags":["redis","json"],"meta":{"tags":"draft"}}'
OK

$ redis-cli JSON.ARRAPPEND post:1 '$.tags' '"intro"' '"howto"'
1) (integer) 4

$ redis-cli --raw JSON.GET post:1 '$.tags'
[["redis","json","intro","howto"]]
```

Each value is JSON, so strings carry their own double quotes. The reply is an array because `$.tags` is a JSONPath. `JSON.GET` wraps its match in an array too, which is why there are two pairs of brackets.

When a path matches something that is not an array, that match gets nil and the others still change. `$..tags` finds both the array and the string `meta.tags`:

```console runnable
$ redis-cli JSON.ARRAPPEND post:1 '$..tags' '"guide"'
1) (integer) 5
2) (nil)
```

## JSON.ARRINSERT

`JSON.ARRINSERT key path index value [value ...]` inserts before the element at `index`. Index 0 is the front, and a negative index counts from the end, so -1 inserts before the last element:

```console runnable
$ redis-cli JSON.ARRINSERT post:1 '$.tags' 0 '"top"'
1) (integer) 6

$ redis-cli JSON.ARRINSERT post:1 '$.tags' -1 '"almost-last"'
1) (integer) 7

$ redis-cli --raw JSON.GET post:1 '$.tags'
[["top","redis","json","intro","howto","almost-last","guide"]]

$ redis-cli JSON.ARRINSERT post:1 '$.tags' 99 '"far"'
(error) ERR index out of bounds
```

An index past the end is an error, not an append. To append, use `JSON.ARRAPPEND` or insert at the array's length.

## JSON.ARRLEN and JSON.ARRINDEX

`JSON.ARRLEN key path` counts elements. `JSON.ARRINDEX key path value [start [stop]]` returns the position of the first element equal to the value, or -1:

```console runnable
$ redis-cli JSON.ARRLEN post:1 '$.tags'
1) (integer) 7

$ redis-cli JSON.ARRINDEX post:1 '$.tags' '"intro"'
1) (integer) 3

$ redis-cli JSON.ARRINDEX post:1 '$.tags' '"intro"' 0 2
1) (integer) -1

$ redis-cli JSON.ARRINDEX post:1 '$.tags' '"nope"'
1) (integer) -1
```

The third call searched only from index 0 up to, but not including, index 2, so it did not reach position 3. The value is JSON here too: `'intro'` without the inner quotes is an error, and `'3'` searches for the number 3, not the string `"3"`.

## JSON.ARRPOP

`JSON.ARRPOP key [path [index]]` removes an element and returns it. With no index it takes the last one, and 0 takes the first:

```console runnable
$ redis-cli JSON.ARRPOP post:1 '$.tags'
1) "\"guide\""

$ redis-cli JSON.ARRPOP post:1 '$.tags' 0
1) "\"top\""

$ redis-cli JSON.ARRLEN post:1 '$.tags'
1) (integer) 5
```

The popped value comes back as JSON text, so a string arrives with its quotes. An array in a document can serve as a small stack (append and pop the end) or a queue (append, pop index 0), all inside one key.

## JSON.ARRTRIM

`JSON.ARRTRIM key path start stop` keeps the elements from `start` to `stop`, both included, and returns the new length:

```console runnable
$ redis-cli JSON.ARRTRIM post:1 '$.tags' 1 3
1) (integer) 3

$ redis-cli --raw JSON.GET post:1 '$.tags'
[["json","intro","howto"]]
```

Appending and then trimming keeps an array capped, the way `LPUSH` and `LTRIM` cap a list in [[lists]]. This keeps the last five views on a product document:

```console runnable
$ redis-cli JSON.SET seen:1 '$' '{"user":"rin","recent":[]}'
OK

$ for p in 11 12 13 14 15 16 17; do redis-cli JSON.ARRAPPEND seen:1 '$.recent' $p > /dev/null; redis-cli JSON.ARRTRIM seen:1 '$.recent' -5 -1 > /dev/null; done

$ redis-cli --raw JSON.GET seen:1 '$.recent'
[[13,14,15,16,17]]
```

A range that falls outside the array leaves it empty, and the reply is 0.

```mistakes
- **Forgetting the inner quotes on a string.** Values in ARRAPPEND, ARRINSERT and ARRINDEX are JSON, so a string needs '"x"'.
- **Inserting past the end.** ARRINSERT fails with "index out of bounds"; append instead.
- **Reading ARRINDEX's stop as included.** The search stops before index stop.
- **Expecting ARRTRIM's stop to be excluded.** Unlike ARRINDEX, ARRTRIM keeps both start and stop.
- **Expecting an error when the path matches a non-array.** That match gets nil and the others still change.
```

## Practice

```quiz
id: aj-reply
question: post:1 has tags as an array and meta.tags as a string. What does JSON.ARRAPPEND post:1 '$..tags' '"x"' return?
options:
  - An error
  - text: The array's new length, and nil for the string
    correct: true
  - The new length only
  - Two new lengths, after converting the string
explain: Every match gets its own reply; non-arrays get nil.
```

```quiz
id: aj-pop
question: What does JSON.ARRPOP k '$.q' 0 do?
options:
  - Removes the last element
  - text: Removes the first element and returns it as JSON
    correct: true
  - Removes the element equal to 0
  - Empties the array
explain: The index chooses the element; with none it is the last.
```

```quiz
id: aj-trim
question: '$.a is [1,2,3,4,5]. After JSON.ARRTRIM k ''$.a'' -3 -1, what is $.a?'
options:
  - '[1,2,3]'
  - text: '[3,4,5]'
    correct: true
  - '[4,5]'
  - '[]'
explain: Negative indexes count from the end, and both ends are kept.
```

```task
id: aj-playlist
title: Edit a playlist
goal: |
  `playlist:1` is a JSON document with an array `songs`. Add `"s9"` at the front of `songs`, then remove its last element, so the array reads `["s9","s1","s2","s3"]`.
setup: |
  redis-cli JSON.SET playlist:1 '$' '{"name":"mix","songs":["s1","s2","s3","s4"]}' >/dev/null
hints:
  - "`JSON.ARRINSERT playlist:1 '$.songs' 0 '\"s9\"'`"
  - "`JSON.ARRPOP playlist:1 '$.songs'` takes the last element."
checks:
  - name: songs reads s9, s1, s2, s3
    run: redis-cli --raw JSON.GET playlist:1 '$.songs'
    expect: '[["s9","s1","s2","s3"]]'
solution: |
  redis-cli JSON.ARRINSERT playlist:1 '$.songs' 0 '"s9"'
  redis-cli JSON.ARRPOP playlist:1 '$.songs'
```

```task
id: aj-cap
title: Cap a history
goal: |
  `history:1` has an array `events` with 8 numbers. Append the number 9, then trim `events` so it keeps only its last 4 elements.
setup: |
  redis-cli JSON.SET history:1 '$' '{"events":[1,2,3,4,5,6,7,8]}' >/dev/null
hints:
  - "`JSON.ARRAPPEND history:1 '$.events' 9`"
  - "`JSON.ARRTRIM history:1 '$.events' -4 -1`"
checks:
  - name: events keeps the last four
    run: redis-cli --raw JSON.GET history:1 '$.events'
    expect: '[[6,7,8,9]]'
solution: |
  redis-cli JSON.ARRAPPEND history:1 '$.events' 9
  redis-cli JSON.ARRTRIM history:1 '$.events' -4 -1
```
