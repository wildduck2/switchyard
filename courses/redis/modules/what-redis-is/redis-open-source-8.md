---
id: redis-open-source-8
title: Redis Open Source 8
summary: "What changed when Redis Community Edition became Redis Open Source 8 and folded the modules into the server, what each 8.x release added up to 8.10, and how to tell from a running server which features it has."
minutes: 30
objectives:
  - Say what Redis 8 folded into the server, and why that removed the separate Redis Stack
  - Name the headline features of 8.0, 8.2, 8.4, 8.6, 8.8 and 8.10
  - Find a running server's version and its built-in modules with `INFO server` and `MODULE LIST`
  - Find the version that added a command from `COMMAND DOCS`
  - Read the docs' what's-new pages for the Stack releases (6.2, 7.2, 7.4) and know what they describe
sources:
  - title: "What's new"
    url: https://redis.io/docs/latest/develop/whats-new/
  - title: "What's new in Redis 8.0"
    url: https://redis.io/docs/latest/develop/whats-new/8-0/
  - title: "What's new in Redis 8.2"
    url: https://redis.io/docs/latest/develop/whats-new/8-2/
  - title: "What's new in Redis 8.4"
    url: https://redis.io/docs/latest/develop/whats-new/8-4/
  - title: "What's new in Redis 8.6"
    url: https://redis.io/docs/latest/develop/whats-new/8-6/
  - title: "What's new in Redis 8.8"
    url: https://redis.io/docs/latest/develop/whats-new/8-8/
  - title: "What's new in Redis 8.10"
    url: https://redis.io/docs/latest/develop/whats-new/8-10/
  - title: "What's new in Redis Stack 6.2"
    url: https://redis.io/docs/latest/develop/whats-new/6-2/
  - title: "What's new in Redis Stack 7.2"
    url: https://redis.io/docs/latest/develop/whats-new/7-2/
  - title: "What's new in Redis Stack 7.4"
    url: https://redis.io/docs/latest/develop/whats-new/7-4/
  - title: "Redis design drafts"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/rdd/
resources:
  - title: "Redis releases on GitHub"
    url: https://github.com/redis/redis/releases
    kind: reference
    note: "Every release with its full notes, including the patch releases the docs summarise."
---

## One server instead of a stack

Until version 7.4, Redis was a small core plus **modules**: RediSearch for queries, RedisJSON, RedisTimeSeries and RedisBloom, each a separate project loaded into the server with `loadmodule`. The bundle of the core and those modules was sold and packaged as **Redis Stack**.

Redis 8.0, in May 2025, ended that split. The open-source server was renamed from Redis Community Edition to **Redis Open Source**, and it now ships with the query engine, JSON, time series and the probabilistic types inside one distribution. The 8.0 notes call it "the full power of Redis — no modules, no fragmentation" ([What's new in 8.0](https://redis.io/docs/latest/develop/whats-new/8-0/)). 8.0 also added the **vector set**, a new core type for similarity search.

On this server the old modules are still separate files, loaded by the packaged configuration, but you never install or choose them. `MODULE LIST` shows them:

```console runnable
$ redis-cli MODULE LIST
1) 1) "name"
   2) "search"
   3) "ver"
   4) (integer) 81001
   5) "path"
   6) "/usr/lib/redis/modules/redisearch.so"
   7) "args"
   8) (empty array)
2) 1) "name"
   2) "bf"
   3) "ver"
   4) (integer) 81001
   5) "path"
   6) "/usr/lib/redis/modules/redisbloom.so"
   7) "args"
   8) (empty array)
3) 1) "name"
   2) "ReJSON"
   3) "ver"
   4) (integer) 81000
   5) "path"
   6) "/usr/lib/redis/modules/rejson.so"
   7) "args"
   8) (empty array)
4) 1) "name"
   2) "vectorset"
   3) "ver"
   4) (integer) 1
   5) "path"
   6) ""
   7) "args"
   8) (empty array)
5) 1) "name"
   2) "timeseries"
   3) "ver"
   4) (integer) 81001
   5) "path"
   6) "/usr/lib/redis/modules/redistimeseries.so"
   7) "args"
   8) (empty array)
```

Each entry names a module, its version and the file it was loaded from: `bf` is the probabilistic types, `ReJSON` is JSON, `search` is the query engine and `timeseries` is time series. `vectorset` has an empty path because it is compiled into the server itself. A version such as `81001` reads as 8.10.1: the module's own numbering follows the server's minor releases.

## What each release added

The docs keep one page per release. The headlines, in order:

- **8.0 (May 2025).** Vector sets in beta. `HGETEX`, `HSETEX` and `HGETDEL` for hash fields with expiry. The modules folded in. Over 30 performance improvements, the notes claiming up to 87% faster commands.
- **8.2.** `XDELEX` and `XACKDEL`, and the `KEEPREF`, `DELREF` and `ACKED` options for deleting stream entries without breaking consumer groups. New `BITOP` operators. `CLUSTER SLOT-STATS` for per-slot usage. New keyspace events.
- **8.4.** `CLUSTER MIGRATION` for atomic slot migration. Compare-and-set on strings: `SET` with value conditions, `DELEX` and `DIGEST`. `MSETEX` to set several keys with one expiry. Idle-entry claiming in `XREADGROUP`. `FT.HYBRID`, which combines full-text and vector ranking in one query.
- **8.6.** Idempotent `XADD` with `IDMP` and `IDMPAUTO`. Eviction policies for least recently **modified** keys. Hot-key detection with `HOTKEYS`. Client authentication by TLS certificate. NaN values and new aggregators in time series.
- **8.8.** The **Array** type. Keyspace notifications for single hash fields. `INCREX`, a counter with bounds and expiry in one command. `XNACK`. The `COUNT` aggregator for sorted-set unions and intersections.
- **8.10 (this course's version).** A compact hash encoding and `HIMPORT` for bulk loading. `BACKUP` for node-side backups built on the multi-part AOF. `LMOVEM` and `BLMOVEM`. `SUNIONCARD` and `SDIFFCARD`. `MAXCOUNT` and `MAXSIZE` caps on `XREAD`. New time-series reads such as `TS.NRANGE` and `TS.READ`.

Every one of these gets taught where its type is taught, with the version that added it.

## Which version added a command

You never have to remember the list above. The server knows when each of its commands arrived, and `COMMAND DOCS` says so in the `since` field:

```console runnable
$ redis-cli COMMAND DOCS INCREX | head -8
increx
summary
Increments the numeric value of a key by a number and sets its expiration time. Uses 0 as initial value if the key doesn't exist.
since
8.8.0
group
string
complexity

$ redis-cli COMMAND DOCS GET | sed -n '1,6p'
get
summary
Returns the string value of a key.
since
1.0.0
group
```

`INCREX` arrived in 8.8.0 and `GET` in 1.0.0. Module commands carry the module's own version, which matters when you read an old tutorial: `JSON.MERGE` says 2.6.0, the RedisJSON release that added it, which shipped with Redis Stack 7.2.

The pages titled **What's new in 6.2, 7.2 and 7.4** in the same section describe **Redis Stack** releases, not the core server: 6.2 brought t-digest and multi-value indexing, 7.2 `JSON.MERGE`, `JSON.MSET` and polygon search, and 7.4 the 16-bit vector types and hash-field expiry. When a tutorial names a version, check whether it means the core or a Stack release.

## Telling what a server has

Production servers run many versions at once, and a client that sends a command the server does not know gets an error. Three checks tell you what you are talking to:

```console runnable
$ redis-cli INFO server | grep -E '^redis_version:'
redis_version:8.10.3

$ redis-cli COMMAND INFO INCREX | head -3
increx
-2
write

$ redis-cli COMMAND INFO NOSUCHCOMMAND
1) (nil)
```

`INFO server` gives the version. `COMMAND INFO` with a name returns that command's details, or `(nil)` for a command the server lacks, which is the safest test because it does not depend on parsing a version string.

## How Redis is designed

Bigger changes to Redis begin as **Redis design drafts**, short documents the docs keep as history ([RDD](https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/rdd/)). The release notes on GitHub hold the full detail of every release, patch releases included, and they are where a fixed bug or a changed default is recorded.

```mistakes
- **Installing RediSearch or RedisJSON by hand on Redis 8.** They are part of the distribution now. A separate module build loaded on top conflicts with the one already there.
- **Reading "Redis 7.2" in a search tutorial as the core version.** The what's-new pages for 6.2, 7.2 and 7.4 describe Redis Stack. Check `since` in `COMMAND DOCS` instead.
- **Testing for a feature by comparing version strings.** `COMMAND INFO name` returns nil for a missing command, which is simpler and survives backports.
- **Expecting module versions to match the server's.** Modules number themselves: `81001` is the module's 8.10.1, not a typo.
```

## Practice

```quiz
id: redis8-folded
question: What did Redis 8.0 change about the query engine, JSON, time series and the probabilistic types?
options:
  - It removed them, to keep the core small
  - text: It ships them with the server as one distribution, Redis Open Source, so there is no separate Redis Stack
    correct: true
  - It made them paid features of Redis Software
  - It rewrote them as Lua scripts
explain: 8.0 renamed Community Edition to Redis Open Source and folded the former modules in, so every 8.x server has them.
```

```quiz
id: redis8-since
question: Where does a running server say which version added a command?
options:
  - In INFO server
  - text: In the since field of COMMAND DOCS
    correct: true
  - In MODULE LIST
  - 'Nowhere: you have to read the release notes'
explain: COMMAND DOCS returns each command's documentation, including since, the version that added it.
```

```quiz
id: redis8-releases
question: Which release added the Array type and INCREX?
options:
  - '8.0'
  - '8.4'
  - text: '8.8'
    correct: true
  - '8.10'
explain: 8.8 added the Array type, INCREX, XNACK, hash-field notifications and the COUNT aggregator. 8.10 added compact hashes, BACKUP, LMOVEM and SDIFFCARD.
```

```task
id: redis8-since-file
title: When did they arrive?
goal: |
  Write the `since` versions of `LMOVEM`, `HGETEX` and `XACKDEL` to `~/lab/since.txt`, one per line in that order, each line just the version, such as `8.10.0`.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli --raw COMMAND DOCS LMOVEM` prints field names and values one per line: the line after `since` is the version.'
  - '`grep -A1 -x since` prints the line `since` and the line after it, and `tail -1` keeps the last.'
checks:
  - name: since.txt has the three versions
    run: cat /home/learner/lab/since.txt
    expect: |
      8.10.0
      8.0.0
      8.2.0
solution: |
  for c in LMOVEM HGETEX XACKDEL; do redis-cli --raw COMMAND DOCS $c | grep -A1 -x since | tail -1; done > ~/lab/since.txt
  cat ~/lab/since.txt
```

```task
id: redis8-has-command
title: Does this server have it?
goal: |
  Write `yes` or `no` on one line each to `~/lab/has.txt` for whether this server knows `VSIM`, `GRAPH.QUERY` and `ARGREP`, in that order. Find out by asking the server, not from memory.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli COMMAND INFO name` prints `(nil)` for a command the server lacks, and an empty line when its output goes into a pipe.'
  - '`COMMAND COUNT` and `COMMAND LIST` are other ways: `redis-cli COMMAND LIST | grep -qix vsim`.'
checks:
  - name: has.txt says yes, no, yes
    run: cat /home/learner/lab/has.txt
    expect: |
      yes
      no
      yes
solution: |
  for c in vsim graph.query argrep; do redis-cli COMMAND LIST | grep -qix $c && echo yes || echo no; done > ~/lab/has.txt
  cat ~/lab/has.txt
```
