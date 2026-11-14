---
id: hash-encodings
title: How hashes are stored
summary: "A small hash is a listpack, a large one a hashtable, and a hash with expiring fields a listpackex. Redis 8.10 adds compact hashes: a template-listpack that stores the field names once for every hash that shares them, filled in bulk with HIMPORT's fieldsets. Watch each conversion and measure what it costs."
minutes: 35
objectives:
  - Name the hash encodings `listpack`, `listpackex`, `hashtable` and `template-listpack`
  - Watch a hash convert at `hash-max-listpack-entries` and `hash-max-listpack-value`
  - Say why a hash with field TTLs uses `listpackex`
  - Load compact hashes with `HIMPORT PREPARE`, `SET`, `DISCARD` and `DISCARDALL`
  - Weigh the memory of many small hashes against one key per field
sources:
  - title: "Memory optimization: hashes"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/memory-optimization/
  - title: "HIMPORT PREPARE"
    url: https://redis.io/docs/latest/commands/himport-prepare/
  - title: "HIMPORT SET"
    url: https://redis.io/docs/latest/commands/himport-set/
---

## listpack and hashtable

A small hash is stored as a **listpack**: its fields and values packed one after another in one block of memory, searched by walking it. A large one is a **hashtable**, with O(1) lookups and much more overhead per field. Two settings decide when Redis converts:

```console runnable
$ redis-cli CONFIG GET hash-max-listpack-entries hash-max-listpack-value
1) "hash-max-listpack-value"
2) "64"
3) "hash-max-listpack-entries"
4) "512"

$ redis-cli OBJECT ENCODING user:1
"listpack"
```

A hash stays a listpack while it has at most 512 fields and every value is at most 64 bytes. One field more, or one value longer, and it converts, and it does not convert back:

```console runnable
$ redis-cli HSET h1 a 1
(integer) 1

$ redis-cli OBJECT ENCODING h1
"listpack"

$ redis-cli HSET h1 long "$(printf 'x%.0s' $(seq 65))"
(integer) 1

$ redis-cli OBJECT ENCODING h1
"hashtable"

$ redis-cli HDEL h1 long
(integer) 1

$ redis-cli OBJECT ENCODING h1
"hashtable"
```

The 65-byte value made `h1` a hashtable, and deleting that field left it one. Walking a listpack of 512 fields is fast enough because it fits in a few cache lines, which is why the default is that high.

## listpackex: fields with a TTL

A small hash whose fields have TTLs uses a variant, **listpackex**, which stores each field's expiry beside it:

```console runnable
$ redis-cli HSET h2 a 1 b 2
(integer) 2

$ redis-cli MEMORY USAGE h2
(integer) 38

$ redis-cli HEXPIRE h2 600 FIELDS 1 a
1) (integer) 1

$ redis-cli OBJECT ENCODING h2
"listpackex"

$ redis-cli MEMORY USAGE h2
(integer) 74
```

One field's expiry took the hash from 38 to 74 bytes: the listpackex keeps an expiry slot for every field. A large hash with TTLs is a hashtable with an expiry index.

## Why small hashes save memory

The docs' [memory optimization](https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/memory-optimization/) page recommends grouping small values into hashes. Compare 100 values as 100 keys and as 100 fields of one hash:

```console runnable
$ for i in $(seq 1 100); do echo "SET obj:1:f$i $i"; done | redis-cli --pipe > /dev/null

$ for i in $(seq 1 100); do redis-cli MEMORY USAGE obj:1:f$i; done | awk '{s += $NF} END {print s}'
2792

$ for i in $(seq 1 100); do echo "HSET obj:2 f$i $i"; done | redis-cli --pipe > /dev/null

$ redis-cli MEMORY USAGE obj:2
(integer) 723
```

100 keys took 2,792 bytes, and the same 100 values as fields of one hash took 723. Each key carries its own header and dictionary entry; the hash pays them once and packs the fields. That is why a million tiny records are often stored as a few thousand hashes of a few hundred fields each.

## Compact hashes: template-listpack (8.10)

Many hashes share their field names: every user has `name`, `email`, `country`. A listpack repeats those names in every hash. Redis 8.10's **compact hashes** store the names once, in a template shared by every hash that uses it, and keep only the values per hash. Such a hash has the encoding **`template-listpack`**.

Compact hashes are loaded with `HIMPORT`, which works per connection: `HIMPORT PREPARE` defines a **fieldset**, a name for a list of field names, and `HIMPORT SET` creates a hash from that fieldset and values in the same order. The fieldset exists only for that connection, so the commands must go down one connection, here a pipe into one `redis-cli`:

```console runnable
$ printf 'HIMPORT PREPARE person name email age\nHIMPORT SET person:1 person Ada ada@example.com 36\nHIMPORT SET person:2 person Ben ben@example.com 41\nHIMPORT DISCARD person\n' | redis-cli
OK
OK
OK
(integer) 1

$ redis-cli HGETALL person:1
1) "age"
2) "36"
3) "name"
4) "Ada"
5) "email"
6) "ada@example.com"

$ redis-cli OBJECT ENCODING person:1
"template-listpack"

$ redis-cli HSET person:1 city Rome
(integer) 1

$ redis-cli OBJECT ENCODING person:1
"template-listpack"
```

`PREPARE` and each `SET` answered `OK`, and `HIMPORT DISCARD` returned 1: it dropped the fieldset from the connection; `HIMPORT DISCARDALL` drops all of a connection's fieldsets. The hashes read like any others, but `HGETALL` lists the fields in the template's own order, here age, name, email, not the order they were given. Writing a field the template lacks keeps the compact encoding.

The saving comes at scale, when thousands of hashes share one template: per hash, only the values are stored. For a single small hash the template's bookkeeping can make it larger, which `MEMORY USAGE` on one key shows. The `hash-*-template-entries` settings control when hashes loaded from a snapshot become compact; at their default of 0, only `HIMPORT` creates them.

```mistakes
- **Expecting a hash to shrink back to a listpack.** Conversion to hashtable is one-way.
- **Raising `hash-max-listpack-entries` very high.** Lookups in a listpack are O(N); past a few hundred fields a hashtable is faster.
- **Sending `HIMPORT PREPARE` and `SET` on different connections.** The fieldset belongs to the connection that prepared it. With a pool, pin one connection.
- **Measuring compact hashes one key at a time.** Their saving is the shared field names, which shows only across many hashes.
```

## Practice

```quiz
id: he-convert
question: A listpack hash gets a value of 100 bytes. What happens?
options:
  - Nothing
  - text: It converts to a hashtable, and stays one
    correct: true
  - The value is truncated to 64 bytes
  - The command fails
explain: hash-max-listpack-value is 64 by default; conversion is one-way.
```

```quiz
id: he-himport-conn
question: Why must HIMPORT PREPARE and HIMPORT SET use the same connection?
options:
  - For speed
  - text: A fieldset is session-local; another connection does not know it
    correct: true
  - They are one transaction
  - HIMPORT locks the keyspace
explain: Pipe both into one redis-cli, or pin one connection from a pool.
```

```task
id: he-import
title: Import compact hashes
goal: |
  Create `city:1` and `city:2` as compact hashes sharing one fieldset with the fields `name`, `country` and `pop`: `city:1` is `Lisbon`, `PT`, `545000` and `city:2` is `Oslo`, `NO`, `709000`. Both must report the encoding `template-listpack`.
setup: |
  redis-cli DEL city:1 city:2 >/dev/null
hints:
  - "Pipe all three commands into one redis-cli: `printf 'HIMPORT PREPARE c name country pop\\nHIMPORT SET city:1 c Lisbon PT 545000\\n...' | redis-cli`."
checks:
  - name: both are template-listpack
    run: redis-cli --raw OBJECT ENCODING city:1; redis-cli --raw OBJECT ENCODING city:2
    expect: |
      template-listpack
      template-listpack
  - name: city:2 holds Oslo's values
    run: redis-cli --raw HMGET city:2 name country pop
    expect: |
      Oslo
      NO
      709000
solution: |
  printf 'HIMPORT PREPARE c name country pop\nHIMPORT SET city:1 c Lisbon PT 545000\nHIMPORT SET city:2 c Oslo NO 709000\n' | redis-cli
```
