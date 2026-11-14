---
id: key-commands
title: Commands for any key
summary: "The commands that work on a key of any type: EXISTS and TYPE, DEL, RENAME and RENAMENX, COPY, TOUCH, RANDOMKEY and DBSIZE, and OBJECT with its ENCODING, REFCOUNT, IDLETIME and FREQ subcommands, each with its edge cases and its cost."
minutes: 40
objectives:
  - Test keys with `EXISTS`, count them with `DBSIZE`, and pick one with `RANDOMKEY`
  - Delete keys with `DEL`, and say what deleting a large collection costs
  - Rename with `RENAME` and `RENAMENX`, and copy with `COPY`, `DB` and `REPLACE`
  - Read a value's internal encoding with `OBJECT ENCODING`, and its idle time and reference count
  - Update a key's last-access time with `TOUCH`, and read the access frequency with `OBJECT FREQ`
sources:
  - title: "Keys and values"
    url: https://redis.io/docs/latest/develop/using-commands/keyspace/
  - title: "OBJECT ENCODING"
    url: https://redis.io/docs/latest/commands/object-encoding/
  - title: "COPY"
    url: https://redis.io/docs/latest/commands/copy/
---

## EXISTS, TYPE and DBSIZE

`EXISTS` takes one or more keys and returns how many of them exist. A key named twice counts twice:

```console runnable
$ redis-cli EXISTS user:1 user:2 nope
(integer) 2

$ redis-cli EXISTS user:1 user:1
(integer) 2

$ redis-cli TYPE nope
none

$ redis-cli DBSIZE
(integer) 3207
```

`TYPE` of a missing key is `none`, not an error. `DBSIZE` counts the keys in the selected database in O(1), because the server keeps the count.

## DEL

`DEL` deletes keys and returns how many it deleted:

```console runnable
$ redis-cli SET a 1
OK

$ redis-cli SET b 2
OK

$ redis-cli DEL a b c
(integer) 2
```

`c` did not exist, so two were deleted. `DEL` frees the memory before it answers, and for a collection that means freeing every element: deleting a hash of ten million fields blocks the server for as long as that takes. `UNLINK` removes the key at once and frees the memory in a background thread; the lazy-freeing module measures the difference.

## RENAME, RENAMENX and COPY

`RENAME old new` renames a key, overwriting `new` if it exists. `RENAMENX` renames only if `new` does not exist, and returns 0 otherwise:

```console runnable
$ redis-cli SET draft "v1"
OK

$ redis-cli SET final "v0"
OK

$ redis-cli RENAMENX draft final
(integer) 0

$ redis-cli RENAME draft final
OK

$ redis-cli GET final
"v1"

$ redis-cli RENAME draft final
(error) ERR no such key
```

`RENAMENX` refused because `final` existed. `RENAME` overwrote it. A second `RENAME` fails with `ERR no such key`, because `draft` is gone. A rename keeps the key's TTL, and if the target held a large value, overwriting it deletes that value, at `DEL`'s cost.

`COPY src dst` copies a value of any type, with `REPLACE` to overwrite and `DB n` to copy into another database:

```console runnable
$ redis-cli COPY user:1 user:1:backup
(integer) 1

$ redis-cli COPY user:1 user:1:backup
(integer) 0

$ redis-cli COPY user:1 user:1:backup REPLACE
(integer) 1

$ redis-cli COPY user:1 user:1 DB 9
(integer) 1

$ redis-cli -n 9 HGET user:1 name
"Tara Fischer"
```

The second `COPY` returns 0 because the destination exists; `REPLACE` overwrites it. `DB 9` copied the hash to database 9 under the same name.

## RANDOMKEY and TOUCH

`RANDOMKEY` returns a random key from the database, or nil if it is empty, which is handy for sampling. `TOUCH` updates keys' last-access time without reading them, and returns how many existed:

```console runnable
$ redis-cli RANDOMKEY
"doc:515"

$ redis-cli TOUCH user:1 user:2 nope
(integer) 2
```

## OBJECT: what the server does inside

`OBJECT ENCODING` names how the value is stored inside, which is often not what the type suggests:

```console runnable
$ redis-cli SET n 12345
OK

$ redis-cli OBJECT ENCODING n
"int"

$ redis-cli SET s "hello"
OK

$ redis-cli OBJECT ENCODING s
"embstr"

$ redis-cli OBJECT ENCODING user:1
"listpack"

$ redis-cli OBJECT ENCODING leaderboard:global
"skiplist"

$ redis-cli OBJECT ENCODING stream:orders
"stream"
```

A string holding a number is stored as an `int`, a short string as `embstr` (stored in one allocation with its header), a small hash as a `listpack` (one compact block of memory), a large sorted set as a `skiplist`, and a stream as a `stream`. Each type's module ends with its encodings and the settings that decide when Redis converts between them.

`OBJECT IDLETIME` is the number of seconds since the key was last read or written, and `OBJECT REFCOUNT` how many references point at the value:

```console runnable
$ redis-cli OBJECT IDLETIME user:150
(integer) 0

$ redis-cli GET n
"12345"

$ redis-cli OBJECT IDLETIME n
(integer) 0

$ redis-cli OBJECT REFCOUNT n
(integer) 1
```

Both are 0 here, for different reasons: the sandbox's server started moments ago, and a key's idle clock starts when the server loads it, while `n` was read a moment ago. On a server that has run for a day, a key nobody reads shows a large number, which is what the eviction policies look at. Small integers are shared: the server keeps one object for each of 0 to 9999 and points every key holding that number at it, so their reference count is huge. 12345 is outside that range, so its count is 1.

`OBJECT FREQ` returns the key's access frequency counter, which exists only under an LFU eviction policy, the same requirement `--hotkeys` had:

```console runnable
$ redis-cli OBJECT FREQ user:1
(error) ERR An LFU maxmemory policy is not selected, access frequency not tracked. Please note that when switching between policies at runtime LRU and LFU data will take some time to adjust.
```

`IDLETIME` is the opposite case: it works only when the policy is not LFU, because the two share one field in the key's header.

```mistakes
- **Using `DEL` on huge collections.** It frees every element before answering. Use `UNLINK`.
- **Expecting `RENAME` to fail when the target exists.** It overwrites. Use `RENAMENX` to refuse.
- **Expecting `EXISTS a a` to return 1.** Each repetition counts.
- **Reading `OBJECT ENCODING` as the type.** A hash can be `listpack` or `hashtable`; the type is the same.
- **Asking `OBJECT FREQ` without an LFU policy, or `OBJECT IDLETIME` with one.** Each needs the other policy family.
```

## Practice

```quiz
id: key-renamenx
question: final exists. What does RENAMENX draft final return, and what happens?
options:
  - text: 0, and nothing changes
    correct: true
  - 1, and final is overwritten
  - An error
  - 1, and draft is deleted
explain: RENAMENX renames only when the new name is free.
```

```quiz
id: key-int-shared
question: Why does OBJECT REFCOUNT of a key holding 42 return a huge number?
options:
  - The key was read many times
  - text: The server shares one object for each small integer, 0 to 9999, among every key that holds it
    correct: true
  - It counts the replicas
  - It is a bug
explain: Shared integers save memory; numbers outside the range get their own object.
```

```task
id: key-copy-task
title: Copy, do not move
goal: |
  Make `product:1:archive` an exact copy of the hash `product:1`, overwriting whatever `product:1:archive` holds now. `product:1` must stay as it is.
setup: |
  redis-cli SET product:1:archive "stale" >/dev/null
hints:
  - '`COPY` refuses when the destination exists, unless you add `REPLACE`.'
checks:
  - name: product:1:archive is a hash with product:1's fields
    run: test "$(redis-cli --raw HGETALL product:1:archive)" = "$(redis-cli --raw HGETALL product:1)" && redis-cli TYPE product:1:archive
    expect: hash
  - name: product:1 is still there
    run: redis-cli --raw EXISTS product:1
    expect: "1"
solution: |
  redis-cli COPY product:1 product:1:archive REPLACE
```

```task
id: key-encoding-task
title: Encodings by value
goal: |
  Store `42` at `enc:int`, `hi` at `enc:short`, and a string of 100 `x` characters at `enc:long`, then check that `OBJECT ENCODING` reports `int`, `embstr` and `raw` for them.
hints:
  - "`printf 'x%.0s' $(seq 100)` prints 100 x characters."
  - 'In Redis 8 a string is embstr while the key and the value together are at most 41 bytes; longer ones are raw.'
checks:
  - name: the three encodings
    run: for k in enc:int enc:short enc:long; do redis-cli --raw OBJECT ENCODING $k; done
    expect: |
      int
      embstr
      raw
  - name: enc:long is 100 bytes
    run: redis-cli --raw STRLEN enc:long
    expect: "100"
solution: |
  redis-cli SET enc:int 42
  redis-cli SET enc:short hi
  redis-cli SET enc:long "$(printf 'x%.0s' $(seq 100))"
```
