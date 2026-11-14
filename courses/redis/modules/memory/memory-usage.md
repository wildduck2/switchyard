---
id: memory-usage
title: Where the memory goes
summary: "Read a Redis server's memory: the INFO memory fields and what each counts, the cost of a single key with MEMORY USAGE, the fixed overhead every key carries, and how compact encodings keep small values small until a threshold is crossed, measured key by key."
minutes: 40
objectives:
  - Read `used_memory`, `used_memory_rss`, `used_memory_dataset`, `used_memory_overhead` and `used_memory_peak`
  - Measure a key with `MEMORY USAGE`, and use `SAMPLES` for large collections
  - Measure the overhead every key carries, and why many tiny keys cost more than one hash
  - Watch a hash and a set switch encoding at their thresholds, and measure the memory jump
sources:
  - title: "MEMORY USAGE"
    url: https://redis.io/docs/latest/commands/memory-usage/
  - title: "MEMORY"
    url: https://redis.io/docs/latest/commands/memory/
---

## INFO memory

Redis keeps everything in RAM, so memory is the resource that runs out first. `INFO memory` is where to start:

```console runnable
$ redis-cli INFO memory | grep -E '^(used_memory|used_memory_human|used_memory_rss|used_memory_peak|used_memory_dataset|used_memory_overhead|used_memory_startup|mem_fragmentation_ratio|mem_allocator):'
used_memory:6910032
used_memory_human:6.59M
used_memory_rss:27377664
used_memory_peak:6910376
used_memory_overhead:1618760
used_memory_startup:1414896
used_memory_dataset:5291272
mem_fragmentation_ratio:3.97
mem_allocator:jemalloc-5.3.0
```

- **`used_memory`**: bytes Redis has allocated through its allocator, jemalloc. This is what `maxmemory` limits.
- **`used_memory_rss`**: what the operating system has given the process, as `ps` shows it. It is larger than `used_memory` because of allocator bookkeeping and fragmentation (the third lesson).
- **`used_memory_dataset`**: the part holding keys and values.
- **`used_memory_overhead`**: everything else: the server's own structures, client buffers, the replication backlog, the dictionaries that index the keys. `used_memory_startup` is what an empty server uses.
- **`used_memory_peak`**: the most `used_memory` has ever been. Memory freed after a peak often stays with the process.
- **`mem_fragmentation_ratio`**: RSS divided by `used_memory`.

## One key at a time

`MEMORY USAGE` reports the bytes a key and its value take, including the key's own bookkeeping:

```console runnable
$ redis-cli SET mem:s1 hello > /dev/null; redis-cli MEMORY USAGE mem:s1
(integer) 40

$ redis-cli HSET mem:h1 name Ana country PT > /dev/null; redis-cli MEMORY USAGE mem:h1
(integer) 56

$ redis-cli MEMORY USAGE user:1
(integer) 141

$ redis-cli MEMORY USAGE doc:9
(integer) 2398
```

A five-byte string takes 40 bytes: most of it is the per-key overhead, the entry in the keyspace's hash table, the key name, and the object header. The lab's `doc:9`, with a 1,536-byte embedding and a body of text, takes over 2 KB.

For a big collection, `MEMORY USAGE` estimates from a sample of elements, 5 by default; `SAMPLES 0` measures every one, which is exact but O(N):

```console runnable
$ redis-cli DEL mem:big > /dev/null; redis-cli EVAL "for i = 1, 20000 do redis.call('SADD', KEYS[1], 'member-' .. i .. string.rep('x', i % 50)) end return 1" 1 mem:big
(integer) 1

$ redis-cli MEMORY USAGE mem:big
(integer) 1536346

$ redis-cli MEMORY USAGE mem:big SAMPLES 0
(integer) 1536346
```

The sampled estimate matched the full count here, because the members were similar in size. When they vary a lot, the estimate can be far off.

## The cost of a key

Every key has a fixed cost before its value: the hash-table entry, the key string, an object header and, if it has a TTL, an entry in the expires table. Store 10,000 small values as separate keys, then as fields of hashes, and compare:

```console runnable
$ redis-cli -n 3 FLUSHDB > /dev/null; before=$(redis-cli -n 3 INFO memory | sed -n 's/^used_memory:\([0-9]*\).*/\1/p'); redis-cli -n 3 EVAL "for i = 1, 10000 do redis.call('SET', 'u:' .. i, i * 7) end return 1" 0 > /dev/null; after=$(redis-cli -n 3 INFO memory | sed -n 's/^used_memory:\([0-9]*\).*/\1/p'); echo "10000 keys: $(( (after - before) / 10000 )) bytes each"
10000 keys: 54 bytes each

$ redis-cli -n 3 FLUSHDB > /dev/null; before=$(redis-cli -n 3 INFO memory | sed -n 's/^used_memory:\([0-9]*\).*/\1/p'); redis-cli -n 3 EVAL "for i = 1, 10000 do redis.call('HSET', 'u:' .. math.floor(i / 100), i % 100, i * 7) end return 1" 0 > /dev/null; after=$(redis-cli -n 3 INFO memory | sed -n 's/^used_memory:\([0-9]*\).*/\1/p'); echo "100 hashes of 100 fields: $(( (after - before) / 10000 )) bytes per value"
100 hashes of 100 fields: 8 bytes per value

$ redis-cli -n 3 FLUSHDB > /dev/null
```

The experiment runs in database 3, away from the lab data, and measures `used_memory` before and after. Ten thousand integers as keys cost about 54 bytes each; the same values packed 100 to a hash cost about 8. The docs' memory optimization guide calls this bucketing: when you have millions of tiny values, grouping them into small hashes can cut memory several times over, at the price of addressing them by field instead of by key.

## Encodings and their thresholds

The saving comes from **encodings** ([[keys-and-the-keyspace]]): small hashes, sets, sorted sets and lists are stored as a **listpack**, one contiguous block of memory, rather than a hash table with a separate allocation per element. When a collection grows past a threshold, Redis converts it, and its memory per element jumps:

```console runnable
$ redis-cli CONFIG GET hash-max-listpack-entries
1) "hash-max-listpack-entries"
2) "512"

$ t=$(redis-cli CONFIG GET hash-max-listpack-entries | tail -1); for n in 100 $t $((t + 1)) $((t * 2)); do redis-cli DEL mem:h > /dev/null; redis-cli EVAL "for i = 1, tonumber(ARGV[1]) do redis.call('HSET', KEYS[1], 'f' .. i, 'v' .. i) end return 1" 1 mem:h $n > /dev/null; echo "$n fields: $(redis-cli OBJECT ENCODING mem:h) $(redis-cli MEMORY USAGE mem:h) bytes"; done
100 fields: listpack 1015 bytes
512 fields: listpack 5959 bytes
513 fields: hashtable 23446 bytes
1024 fields: hashtable 38826 bytes
```

At the threshold, 512 fields in this version, the hash was a compact listpack; one more field converted it to a hash table, several times the memory for one extra field. The conversion goes one way: shrinking the hash back does not turn it into a listpack again. The other thresholds work the same way:

| Type | Compact encoding | Converts when |
|---|---|---|
| Hash | listpack | more than `hash-max-listpack-entries` (512) fields, or a value longer than `hash-max-listpack-value` (64) bytes |
| Set | intset, then listpack | non-integer members, or more than `set-max-intset-entries` (512) / `set-max-listpack-entries` (128) |
| Sorted set | listpack | more than `zset-max-listpack-entries` (128) or a member over `zset-max-listpack-value` (64) bytes |
| List | listpack, then quicklist | over `list-max-listpack-size` |
| String | int, embstr | a non-integer, or longer than 44 bytes (raw) |

Raising the thresholds saves memory for larger collections, but listpack operations are O(N) scans, so very large listpacks slow down reads and writes. The defaults suit most workloads.

```console runnable
$ redis-cli DEL mem:s1 mem:h1 mem:big mem:h
(integer) 4
```

```mistakes
- **Reading RSS as data size.** RSS includes fragmentation and freed-but-kept memory; used_memory_dataset is the data.
- **Millions of tiny keys.** Each pays tens of bytes of overhead; bucket them into small hashes.
- **Trusting MEMORY USAGE's default sample on uneven collections.** Use SAMPLES 0 when accuracy matters, on a quiet server.
- **Growing a hash past its listpack threshold without noticing.** Memory per field can jump several times.
```

## Practice

```quiz
id: mu-limit
question: Which number does maxmemory limit?
options:
  - used_memory_rss
  - text: used_memory
    correct: true
  - used_memory_peak
  - used_memory_dataset
explain: The allocator's count of Redis's own allocations.
```

```quiz
id: mu-overhead
question: Why do 10,000 values stored as separate keys use far more memory than the same values in 100 hashes?
options:
  - Hashes compress values
  - text: Every key carries fixed overhead, and small hashes are compact listpacks
    correct: true
  - Strings are padded
  - Keys are replicated
explain: Bucketing saves the per-key cost.
```

```quiz
id: mu-convert
question: A hash with as many short fields as hash-max-listpack-entries gets one more. What happens?
options:
  - Nothing
  - text: It converts from a listpack to a hash table, and its memory jumps
    correct: true
  - It is rejected
  - It splits into two keys
explain: Here, past hash-max-listpack-entries, 512 in this version.
```

```quiz
id: mu-samples
question: What does MEMORY USAGE key SAMPLES 0 do?
options:
  - Returns 0
  - text: Measures every element instead of estimating from a sample
    correct: true
  - Skips the value
  - Samples no keys
explain: Exact, but O(N).
```

```task
id: mu-bucket
title: Measure bucketing
goal: |
  In database 4, store each number `i` from 1 to 5000 in the hash `b:<i / 100, rounded down>`, under the field `<i mod 100>`, with the value `i`; so 1234 goes in `b:12` under the field `34`. Every hash must stay a listpack.
setup: |
  redis-cli -n 4 FLUSHDB >/dev/null
hints:
  - "`redis-cli -n 4 EVAL \"for i = 1, 5000 do redis.call('HSET', 'b:' .. math.floor(i / 100), i % 100, i) end return 1\" 0`"
checks:
  - name: all 5000 values are stored
    run: redis-cli -n 4 EVAL "local n = 0 for _, k in ipairs(redis.call('KEYS', 'b:*')) do n = n + redis.call('HLEN', k) end return n" 0
    expect: "5000"
  - name: every hash is a listpack
    run: for k in $(redis-cli -n 4 --scan --pattern 'b:*'); do redis-cli -n 4 OBJECT ENCODING $k; done | sort -u
    expect: listpack
  - name: a value is where it belongs
    run: redis-cli -n 4 HGET b:12 34
    expect: "1234"
solution: |
  redis-cli -n 4 EVAL "for i = 1, 5000 do redis.call('HSET', 'b:' .. math.floor(i / 100), i % 100, i) end return 1" 0
```
