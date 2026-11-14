---
id: string-encodings
title: How strings are stored
summary: "Inside the server a string is an int, an embstr or a raw SDS, and the choice decides its memory. Find the embstr limit, which in Redis 8 counts the key name too, watch the encoding change when a number is appended to, measure each with MEMORY USAGE, and read how SDS keeps its length and spare room so APPEND and STRLEN are fast."
minutes: 30
objectives:
  - Name the three string encodings and when each is used
  - Watch a string move from `int` to `embstr` to `raw`, and say why it never moves back on its own
  - Measure what each encoding costs with `MEMORY USAGE`
  - 'Explain SDS: its length header, its spare capacity, and why `STRLEN` is O(1)'
  - Say why the shared integers 0 to 9999 save memory
sources:
  - title: "Hacking strings: SDS"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/internals-sds/
  - title: "OBJECT ENCODING"
    url: https://redis.io/docs/latest/commands/object-encoding/
---

## Three encodings

Every value in Redis sits behind a small header, the `redisObject`, which records its type, its encoding, its LRU or LFU clock and its reference count. For strings, the encoding is one of three:

- **`int`**: the value is a whole number that fits in 64 bits, stored in the header itself, with no separate allocation.
- **`embstr`**: a short string stored in the **same allocation** as the header. One allocation, one cache line or two, fast to create and free. In Redis 8 the key's name lives in that allocation too, so the limit counts both: the key and the value together can be up to 41 bytes.
- **`raw`**: a longer string, stored in a separate allocation the header points at.

```console runnable
$ redis-cli SET e1 1234567
OK

$ redis-cli SET e2 "$(printf 'a%.0s' $(seq 39))"
OK

$ redis-cli SET e3 "$(printf 'a%.0s' $(seq 40))"
OK

$ for k in e1 e2 e3; do redis-cli OBJECT ENCODING $k; done
"int"
"embstr"
"raw"
```

With a two-byte key, 39 bytes of value is `embstr` and 40 is `raw`: 2 + 39 is 41, the limit. The 64 bytes are jemalloc's size class, holding the 16-byte header, the key name with its own small header, the value's 3-byte SDS header, the value and a closing zero byte. Before Redis 8 the key was a separate allocation, and the limit was 44 bytes of value whatever the key; old articles still say 44. A longer key leaves less room: with a 10-byte key, 31 bytes of value is the most.

## Measuring them

```console runnable
$ for k in e1 e2 e3; do printf '%s ' $k; redis-cli MEMORY USAGE $k; done
e1 (integer) 21
e2 (integer) 64
e3 (integer) 69
```

`MEMORY USAGE` counts the key, the header, the value and the dictionary entry. One byte more crossed from `embstr` into `raw` and cost a second allocation. When you store millions of small values, keeping key and value within 41 bytes is a real saving.

## Changes are one-way

Redis converts encodings when a command needs to, and it does not convert back on its own:

```console runnable
$ redis-cli SET e:n 100
OK

$ redis-cli OBJECT ENCODING e:n
"int"

$ redis-cli APPEND e:n 0
(integer) 4

$ redis-cli OBJECT ENCODING e:n
"raw"

$ redis-cli GET e:n
"1000"

$ redis-cli INCR e:n
(integer) 1001

$ redis-cli OBJECT ENCODING e:n
"int"
```

`APPEND` turned the integer 100 into the string `1000`, stored `raw`, because an `embstr` is never modified in place: changing one means copying it into a `raw` string first. `INCR` then read `1000` as a number, added one, and stored the result back as an `int`. A plain `SET` always picks the best encoding for the new value.

## SDS

Raw and embstr strings are stored as **SDS**, Simple Dynamic Strings, Redis's own string library ([Hacking strings](https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/internals-sds/)). An SDS is a small header followed by the bytes:

- **`len`**: how many bytes are in use. That is why `STRLEN` is O(1): it reads `len`, where a C string would have to count up to the zero byte.
- **`alloc`**: how many bytes are allocated. The difference is spare room for growth.
- **`flags`**: which of five header sizes this is, so a short string uses a 3-byte header and a huge one a 17-byte header.
- The bytes, then a closing zero byte, so an SDS can still be passed to C functions that expect one.

When `APPEND` needs more room, SDS doubles the allocation up to 1 MB, then grows by 1 MB at a time. That is why appending is amortised O(1), and why a string grown by appending can hold more memory than its length:

```console runnable
$ redis-cli SET e:grow x
OK

$ for i in $(seq 1 50); do redis-cli APPEND e:grow 0123456789 > /dev/null; done

$ redis-cli STRLEN e:grow
(integer) 501

$ redis-cli MEMORY USAGE e:grow
(integer) 1049
```

501 bytes of content take 1049 bytes of memory, because each time the string outgrew its allocation, SDS doubled it. The spare room is what made the fifty appends cheap, and it stays until the value is rewritten.

## Shared integers

The integers 0 to 9999 are created once when the server starts, and every key holding one of them points at the shared object, which `OBJECT REFCOUNT` showed in the keyspace module. A million counters that each hold a small number cost the keys and the dictionary, but no value objects at all. Sharing is turned off when `maxmemory` with an LRU or LFU policy is set, because shared objects cannot each carry their own access clock.

```mistakes
- **Quoting the 44-byte limit.** That was before Redis 8. Now the key and the value together must fit in 41 bytes.
- **Expecting a modified string to go back to embstr.** APPEND and SETRANGE leave it raw. A plain SET picks again.
- **Counting `STRLEN` as the memory a string takes.** The header, the SDS spare room and the allocator's size class add to it; `MEMORY USAGE` measures it.
- **Thinking `STRLEN` walks the string.** SDS stores the length; it is O(1).
- **Relying on shared integers under an LRU policy.** With maxmemory and an LRU or LFU policy, each key gets its own object.
```

## Practice

```quiz
id: enc-44
question: The key t holds a string of 45 bytes. Which encoding does it have?
options:
  - embstr
  - text: raw
    correct: true
  - int
  - listpack
explain: In Redis 8 the key and the value together must fit in 41 bytes to be embstr.
```

```quiz
id: enc-strlen
question: Why is STRLEN O(1)?
options:
  - It counts bytes very quickly
  - text: SDS keeps the length in its header
    correct: true
  - It reads a cached value updated every second
  - It only works on short strings
explain: The len field is read directly; nothing is counted.
```

```task
id: enc-under-limit
title: Keep it embedded
goal: |
  `profile:bio` holds a 50-byte biography stored as `raw`. Shorten it to its first 30 bytes so that the server stores it as `embstr`. The key name is 11 bytes, so 30 bytes of value is the most that fits.
setup: |
  redis-cli SET profile:bio "$(printf 'B%.0s' $(seq 50))" >/dev/null
hints:
  - '`GETRANGE profile:bio 0 29` reads the first 30 bytes.'
  - 'A plain SET picks the encoding again; SETRANGE would leave it raw.'
checks:
  - name: the bio is 40 bytes
    run: redis-cli --raw STRLEN profile:bio
    expect: "30"
  - name: it is embstr
    run: redis-cli --raw OBJECT ENCODING profile:bio
    expect: embstr
solution: |
  redis-cli SET profile:bio "$(redis-cli --raw GETRANGE profile:bio 0 29)"
```
