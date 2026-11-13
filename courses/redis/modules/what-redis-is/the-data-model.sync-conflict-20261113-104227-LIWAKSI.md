---
id: the-data-model
title: The data model
summary: "Keys are binary-safe strings in one flat keyspace, and each holds one value of one type. Meet every type the server ships with, see why the type decides which commands work, and use the three commands every connection starts with: PING, ECHO and TIME."
minutes: 35
objectives:
  - Describe the keyspace: flat, binary-safe keys, one value of one type each
  - Name the core types and the types Redis 8 adds, and say what each is for
  - Explain the WRONGTYPE error and why a key's type is fixed until it is deleted
  - Use `PING` with and without a message, `ECHO` and `TIME`
  - Choose a type for a piece of data by the operations it needs
sources:
  - title: "Redis as a data store"
    url: https://redis.io/docs/latest/develop/get-started/data-store/
  - title: "Understand Redis data types"
    url: https://redis.io/docs/latest/develop/data-types/
  - title: "Compare data types"
    url: https://redis.io/docs/latest/develop/data-types/compare-data-types/
  - title: "PING"
    url: https://redis.io/docs/latest/commands/ping/
  - title: "ECHO"
    url: https://redis.io/docs/latest/commands/echo/
  - title: "TIME"
    url: https://redis.io/docs/latest/commands/time/
resources:
  - title: "Compare data types"
    url: https://redis.io/docs/latest/develop/data-types/compare-data-types/
    kind: docs
    note: "The docs' own table of which type suits which job, with the complexity of the common operations."
---

## One flat keyspace

Every value in Redis lives at a **key**, and all the keys of a database live in one flat space. There are no folders, tables or namespaces inside the server. A key is a **binary-safe string**: any sequence of bytes, up to 512 MB, though a real key is a few dozen bytes. `user:42`, `cache:/products?page=2` and a 16-byte UUID are all fine keys.

Each key holds **one value of one type**. A key is created by the first command that writes to it, and the command decides the type: `SET` makes a string, `LPUSH` a list, `HSET` a hash. The key keeps that type until it is deleted. When its last element goes (the last item popped from a list, the last field deleted from a hash), Redis deletes the key itself, so an empty list never lingers.

```console runnable
$ redis-cli EXISTS jobs

$ redis-cli LPUSH jobs build

$ redis-cli TYPE jobs

$ redis-cli LPOP jobs

$ redis-cli EXISTS jobs
```

`EXISTS` answers `0` before the push: the key is not there. `LPUSH` creates it as a list and says it now holds one element. After `LPOP` takes that one element away, the key is gone again, and `EXISTS` is back to `0`.

## The types

The server ships with these types. Each gets its own module in this course.

| Type | `TYPE` says | What it is | Typical use |
| --- | --- | --- | --- |
| String | `string` | Bytes: text, a number, a serialized object, a bitmap | Caching a value, counters, flags |
| List | `list` | An ordered sequence, fast at both ends | Queues, recent items |
| Hash | `hash` | A map of fields to string values | Objects, sessions |
| Set | `set` | Unique strings, no order | Tags, membership, unique visitors |
| Sorted set | `zset` | Unique members, each with a score, kept in score order | Leaderboards, priority queues, time indexes |
| Stream | `stream` | An append-only log of entries with IDs, with consumer groups | Event logs, job queues |
| Array | `array` | An ordered collection indexed by position (8.8) | Fixed slots, ring buffers |
| Geospatial | `zset` | Places stored in a sorted set, by a geohash score | Nearby search |
| HyperLogLog | `string` | A sketch that counts distinct items in 12 KB | Unique counts at scale |
| Bitmap, bitfield | `string` | A string read and written bit by bit | Flags per user, compact counters |
| JSON | `ReJSON-RL` | A JSON document, updated by path | Documents, nested objects |
| Time series | `TSDB-TYPE` | Timestamped samples with retention and rollups | Metrics, sensors |
| Vector set | `vectorset` | Members with vectors, searched by similarity (8.0) | Recommendations, semantic search |
| Bloom, Cuckoo, Count-Min, Top-K, t-digest | `MBbloom--`, `MBbloomCF`, `CMSk-TYPE`, `TopK-TYPE`, `TDIS-TYPE` | Probabilistic sketches | Deduplication, frequencies, percentiles |

Some rows share a type underneath: geospatial data is a sorted set, and HyperLogLogs and bitmaps are strings with special commands. The lab data has one of almost everything:

```console runnable
$ redis-cli TYPE ts:sensor:1

$ redis-cli TYPE geo:cities

$ redis-cli TYPE product:1
```

`ts:sensor:1` is a time series, whose internal name is `TSDB-TYPE`. `geo:cities` is a sorted set, because a geo key is one. `product:1` is a hash.

On top of the types sits the **query engine**, which is not a type: it builds secondary indexes over hashes and JSON documents and answers full-text, numeric, tag, geo and vector queries. The search modules teach it.

## The type decides the commands

A command works on one type, and using it on another is an error. `GET` reads a string, so on a list it refuses:

```console runnable
$ redis-cli RPUSH colours red green

$ redis-cli GET colours

$ redis-cli LRANGE colours 0 -1
```

`WRONGTYPE Operation against a key holding the wrong kind of value` is the error you will meet most often while learning, and it means exactly what it says. The fix is to use the list's commands (`LRANGE` here), or to delete the key and write it again as the type you meant. A few commands work on every type: `DEL`, `EXISTS`, `TYPE`, `EXPIRE`, `RENAME` and the other key commands, which the keyspace lesson covers.

## Choosing a type

The docs' advice is to pick the type by what you will **do** with the data, not by what it looks like ([Compare data types](https://redis.io/docs/latest/develop/data-types/compare-data-types/)):

- **Read and write it whole?** A string, holding JSON or another serialization.
- **Read and write single fields of an object?** A hash, or a JSON document when it nests.
- **Ask "is X in it?" or combine groups?** A set.
- **Keep it in order by a number and ask for ranges?** A sorted set.
- **Add to the end and read it in order, maybe by several consumers?** A stream, or a list for a simple queue.
- **Count distinct things, or test membership, with a fixed small size and a small error?** HyperLogLog or a Bloom filter.
- **Search by fields you did not put in the key?** Hashes or JSON with a query-engine index.

## PING, ECHO and TIME

Three commands do not touch the keyspace at all, and every client uses them.

`PING` checks the connection. With an argument it sends that argument back instead of `PONG`, which lets a client match a reply to the request it sent:

```console runnable
$ redis-cli PING

$ redis-cli PING "are you there"

$ redis-cli ECHO "hello"
```

`ECHO` returns its argument too. The difference is that `PING` works inside a subscribed connection, where most commands are refused, so it is the one clients use for health checks. `TIME` returns the server's clock as seconds and microseconds:

```console runnable
$ redis-cli TIME
```

Use `TIME` when several clients need one clock: a client's own clock can be wrong, and the server's is the one the expirations run on.

```mistakes
- **Expecting a key to change type when you write it with another type's command.** It refuses with WRONGTYPE. Delete the key first, or use a different key.
- **Expecting an empty list or hash to stay.** Redis deletes a collection key when its last element goes, so `EXISTS` returns 0 afterwards.
- **Thinking colons in key names are folders.** `user:42` is one string. The colon is a naming convention for people and tools.
- **Storing every object as a JSON string because it is simplest.** Then every change reads and rewrites the whole value. A hash or a JSON document changes one field in place.
- **Treating geo and HyperLogLog as separate types.** `TYPE` reports `zset` and `string` for them, and the sorted-set and string commands work on them.
```

## Practice

```quiz
id: redis-wrongtype
question: colours is a list. What does GET colours return?
options:
  - The list's elements joined by spaces
  - The first element
  - text: A WRONGTYPE error
    correct: true
  - (nil), because no string is stored there
explain: GET works only on strings. A command used on a key of another type is refused with WRONGTYPE, and the key is left as it was.
```

```quiz
id: redis-empty-collection
question: A list holds one element and you LPOP it. What does EXISTS return for the key afterwards?
options:
  - text: 0, because Redis deletes a collection when its last element goes
    correct: true
  - 1, because the empty list is still there
  - An error, because the key holds nothing
explain: Redis never keeps empty lists, sets, hashes or sorted sets. Removing the last element removes the key.
```

```quiz
id: redis-choose-type
question: You need the top 10 players by score, and each player's rank. Which type fits?
options:
  - A list, pushed in score order
  - A hash of player to score
  - text: A sorted set with the score as each member's score
    correct: true
  - A set of players
explain: A sorted set keeps members in score order and answers ranges and ranks in O(log N). A hash would have to be read whole and sorted by the client.
```

```task
id: redis-make-a-list
title: Make a list, not a string
goal: |
  The key `todo` holds a string by mistake. Replace it with a list holding `write`, `test` and `ship`, in that order from the head.
setup: redis-cli SET todo "write test ship" >/dev/null
hints:
  - 'A key keeps its type until it is deleted: `DEL todo` first.'
  - '`RPUSH todo write test ship` adds the three at the tail, so they read in that order.'
checks:
  - name: todo is a list
    run: redis-cli TYPE todo
    expect: list
  - name: it holds write, test, ship in order
    run: redis-cli --raw LRANGE todo 0 -1
    expect: |
      write
      test
      ship
solution: |
  redis-cli DEL todo
  redis-cli RPUSH todo write test ship
  redis-cli LRANGE todo 0 -1
```

```task
id: redis-ping-message
title: A PING that says something
goal: |
  Write the server's reply to a `PING` with the message `node check` into `~/lab/ping.txt`, the reply alone, as `redis-cli --raw` prints it.
setup: mkdir -p /home/learner/lab
hints:
  - '`PING` with an argument returns the argument.'
  - '`--raw` prints the reply without quotes.'
checks:
  - name: ping.txt holds the reply
    run: cat /home/learner/lab/ping.txt
    expect: node check
solution: |
  redis-cli --raw PING "node check" > ~/lab/ping.txt
  cat ~/lab/ping.txt
```
