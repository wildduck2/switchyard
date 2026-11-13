---
id: what-redis-is
title: What Redis is
summary: "Meet the server this course is about: ask it who it is with PING and INFO, see the lab data it already holds, and learn the four ideas the rest of the course stands on: keys, typed values, memory first, one command at a time."
minutes: 30
objectives:
  - Say what Redis is in one sentence, and what makes it different from a relational database
  - Ask a running server for its version, its mode and its process with `INFO server`
  - Count the keys a server holds with `DBSIZE` and read a few of them with `TYPE` and `GET`
  - Explain why Redis keeps its data in memory and what it does about losing it
  - Say why Redis runs one command at a time, and what that means for the commands you choose
sources:
  - title: "Redis documentation: Develop with Redis"
    url: https://redis.io/docs/latest/develop/
  - title: "Redis documentation: Get started"
    url: https://redis.io/docs/latest/develop/get-started/
  - title: "Redis FAQ"
    url: https://redis.io/docs/latest/develop/get-started/faq/
  - title: "Redis feature sets"
    url: https://redis.io/docs/latest/develop/whats-new/redis-feature-sets/
  - title: "Virtual memory (deprecated)"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/internals-vm/
  - title: "INFO"
    url: https://redis.io/docs/latest/commands/info/
resources:
  - title: "The Redis manifesto"
    url: https://github.com/redis/redis/blob/unstable/MANIFESTO
    kind: article
    note: "The project's founding principles, written by Salvatore Sanfilippo: a data structures server, memory is king, simplicity first."
---

## A server for data structures

Redis is a server that keeps **data structures** in memory and lets programs work on them over a network connection. A program connects, sends a command such as `INCR page:views`, and Redis changes the value at that key and answers in microseconds.

That one sentence holds the four ideas the whole course builds on:

- **Keys and values.** Every piece of data lives at a **key**, a name such as `user:42` or `page:views`. There are no tables, rows or schemas.
- **Typed values.** The value at a key is a string, a list, a hash, a set, a sorted set, a stream, a JSON document, a time series or one of the other types this course covers. Each type has its own commands: you push to a list, add to a set and increment a field of a hash.
- **Memory first.** The data lives in RAM, which is why the answers come back so fast. Redis can save it to disk too, and it can keep copies on other machines, but memory is where it is served from.
- **One command at a time.** Redis runs commands one after another, each to the end before the next starts. No two commands ever see each other half-done, so most commands need no locks at all.

The project's own documentation says the same in its words: Redis is "a data structure server" whose types are "the building blocks" for caching, queues, leaderboards, search and the other uses this course builds ([Develop with Redis](https://redis.io/docs/latest/develop/)).

## Ask the server who it is

The sandbox already runs a Redis server on this machine, on port 6379, the port Redis has always used. `redis-cli` is its command-line client. With no arguments it would open a prompt, and with a command after it, it sends that command, prints the answer and exits. Start with the simplest one there is:

```console runnable
$ redis-cli PING
PONG
```

`PING` asks the server whether it is alive, and `PONG` is its answer. Every client library sends a `PING` now and then to check its connection, and so does every health check you will ever write.

`INFO server` asks for the facts about the server itself. Each line is a field, a colon and its value:

```console runnable
$ redis-cli INFO server | head -16
# Server

redis_version:8.10.3

redis_git_sha1:00000000

redis_git_dirty:1

redis_build_id:6d77dcbd14a06edb

redis_mode:standalone

os:Linux 6.12.76-linuxkit aarch64

arch_bits:64

monotonic_clock:ARM CNTVCT @ 24 ticks/us

multiplexing_api:epoll

atomicvar_api:c11-builtin

gcc_version:15.2.0

process_id:3658

process_supervised:no

run_id:156b13afa75c25ab6f5a3acdf7f3ecd107b53080

tcp_port:6379
```

The lines that matter now:

- **`redis_version`** is the release this course is built on, 8.10.3. A lesson that uses something newer than 8.0 says which version added it.
- **`redis_mode`** is `standalone`: one server on its own. Later parts run it as a replica, under Sentinel and in a cluster, and this field changes with them.
- **`os`** and **`arch_bits`** say where it runs: Linux, 64-bit.
- **`multiplexing_api`** is `epoll`, the Linux call Redis uses to watch thousands of connections at once from its one thread. The event-loop lesson takes this apart.
- **`process_id`**, **`run_id`**, **`tcp_port`** and **`uptime_in_seconds`** identify this one running process. The `run_id` is a random name the server picks each time it starts, and replicas use it to know whether they are still talking to the same primary.

`INFO` has many more sections, which the observability module reads one by one. `INFO` with no argument prints the common ones, and `INFO everything` prints all of them.

## What is in it already

This server is not empty. The course's lab data was loaded when the sandbox started: users, products, articles, a leaderboard, cities, sensor readings and a stream of orders. `DBSIZE` counts the keys:

```console runnable
$ redis-cli DBSIZE
(integer) 3207
```

`(integer)` is redis-cli telling you the type of the reply: a whole number. Every reply has a type, and the protocol module shows how each one travels on the wire.

Each key holds a value of one type, and `TYPE` names it:

```console runnable
$ redis-cli TYPE user:1
hash

$ redis-cli TYPE leaderboard:global
zset

$ redis-cli TYPE stream:orders
stream

$ redis-cli TYPE catalog:1
ReJSON-RL
```

`user:1` is a hash, a small map of fields. `leaderboard:global` is a `zset`, the name Redis uses inside for a sorted set. `stream:orders` is a stream. `catalog:1` is `ReJSON-RL`, the internal name of the JSON type. The colon in the key names is a convention, not syntax: Redis sees `user:1` as one string, and people use the colons to group keys the way a path groups files.

`HGETALL` reads every field of a hash:

```console runnable
$ redis-cli HGETALL user:1
 1) "name"
 2) "Tara Fischer"
 3) "email"
 4) "tara.fischer1@example.com"
 5) "country"
 6) "MX"
 7) "plan"
 8) "team"
 9) "signup"
10) "2025-03-23"
11) "visits"
12) "8"
```

The reply is a list: field, value, field, value. Each type has its own commands for reading and writing, and the data-types part of this course goes through every one.

## Memory first, and what that costs

Redis serves everything from RAM. A lookup does not touch a disk, and that is most of why a `GET` takes a few microseconds inside the server. The price is size: the whole data set has to fit in memory, and memory costs more than disk.

```console runnable
$ redis-cli INFO memory | grep -E '^(used_memory_human|used_memory_peak_human|maxmemory_human|maxmemory_policy):'
used_memory_human:6.63M

used_memory_peak_human:6.63M

maxmemory_human:0B

maxmemory_policy:noeviction
```

- **`used_memory_human`** is what the data and the server's own structures take now. The exact number depends on the moment you ask.
- **`maxmemory_human`** is `0B`, which means no limit: this server would grow until the machine ran out. A cache sets a limit and lets Redis **evict** keys to stay under it, which is a module of its own.
- **`maxmemory_policy`** is `noeviction`: when a limit is set and reached, writes fail with an error rather than losing data.

Memory is not the same as volatile, though. Redis can write **snapshots** of the whole data set to disk (RDB) and an **append-only file** of every write (AOF), and it reloads them when it starts. This server saves snapshots, which is how the lab data came back when the sandbox started. Long ago Redis also tried swapping values out to disk on its own, a feature called virtual memory. It was removed in 2.6, because a server that sometimes waits for a disk loses the very thing that makes it fast ([Virtual memory](https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/internals-vm/)).

## One command at a time

Redis executes commands on a single thread. Thousands of clients can be connected, and their commands arrive at the same moment, but the server runs them one after another, each to completion.

That design is the reason two things in this course are true:

1. **Every single command is atomic.** `INCR page:views` from two clients at once gives 2, never 1, because the second increment starts only after the first one ended. There is no lock to take and none to forget.
2. **A slow command makes everyone wait.** While Redis runs a command that walks a million elements, no other client gets an answer. Each command page in the reference gives its **time complexity**, such as O(1) or O(N), and choosing commands by that number is part of using Redis well.

`TIME` shows the server's own clock, which is useful when clients disagree about what time it is:

```console runnable
$ redis-cli TIME
1) "1794559390"
2) "419599"
```

The first number is seconds since 1970 and the second is microseconds within that second. The FAQ explains the single thread from the other side: Redis is rarely limited by its processor, because it is usually waiting on memory or the network, and recent versions use extra threads for reading and writing sockets while the commands themselves still run one at a time ([FAQ](https://redis.io/docs/latest/develop/get-started/faq/)).

## Redis Open Source, and the rest of the family

What runs here is **Redis Open Source**, the server you can download and run yourself. Since version 8 it ships with features that used to be separate modules: the query engine for search, JSON, time series, and the probabilistic types such as Bloom filters, plus vector sets. The docs' [feature sets](https://redis.io/docs/latest/develop/whats-new/redis-feature-sets/) page lists which version brought which.

The same company sells **Redis Software**, to run on your own machines with extra features for large deployments, and **Redis Cloud**, a hosted service. Both run the same commands as the open source server. This course teaches the open source server, and its last module says what the paid products add.

```mistakes
- **Thinking Redis is only a cache.** A cache is one use. Redis is also used as a primary database, a message broker, a job queue and a search engine, and the course builds each of them.
- **Thinking memory means the data is lost on a restart.** Redis saves snapshots or an append-only file and reloads them when it starts. How much it can lose in a crash is a choice you make, which the persistence part covers.
- **Expecting tables and SQL.** There are keys and typed values, and each type has its own commands. The query engine adds secondary indexes and queries over hashes and JSON, but it is not SQL.
- **Running a slow command in production because it worked on a laptop.** One command at a time means an O(N) command on a large key blocks every client. Check a command's complexity before you run it on real data.
- **Reading `TYPE` and expecting `sortedset` or `json`.** Redis names its types the way it stores them: `zset` for a sorted set and `ReJSON-RL` for JSON.
```

## Practice

```quiz
id: redis-what-is
question: Which description of Redis is the most accurate?
options:
  - A relational database that keeps its tables in memory
  - text: A server that keeps typed data structures at keys, in memory, and runs commands on them one at a time
    correct: true
  - A key-value cache that stores only strings and forgets everything on a restart
  - A file system for small files
explain: Values are typed (lists, hashes, sets, streams, JSON and more), served from memory, and changed by commands that run one after another. Redis can persist to disk, and strings are only one of its types.
```

```quiz
id: redis-one-thread
question: Two clients send INCR counter at the same instant, and counter was 10. What is it afterwards?
options:
  - 11, because both read 10 before either wrote
  - text: 12, because Redis runs one command to the end before it starts the next
    correct: true
  - It depends on which client's network is faster
  - An error, because two clients cannot write one key at once
explain: Commands execute one at a time on the server, so each INCR reads and writes in one step that the other cannot interleave with.
```

```quiz
id: redis-type-names
question: TYPE leaderboard:global answers zset. What kind of value is it?
options:
  - A compressed string
  - text: A sorted set
    correct: true
  - A list sorted when it was written
  - A set with a size limit
explain: zset is Redis's internal name for a sorted set, the type that keeps each member with a score in order.
```

```task
id: redis-first-key
title: Your first key
goal: |
  Store the string `hello, redis` at the key `greeting`, then read it back. The key must hold exactly that string.
hints:
  - '`redis-cli SET key value` stores a string, and the value needs quotes because it has a space and a comma in it.'
  - '`redis-cli GET greeting` reads it back.'
checks:
  - name: greeting holds hello, redis
    run: redis-cli --raw GET greeting
    expect: hello, redis
solution: |
  redis-cli SET greeting "hello, redis"
  redis-cli GET greeting
```

```task
id: redis-version-file
title: Write down the version
goal: |
  Write the server's version, as `INFO server` prints it in its `redis_version` line, to `~/lab/version.txt`: just the line `redis_version:8.10.3`, with nothing else in the file.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli INFO server` prints the section, and `grep` picks out one line.'
  - '`INFO` ends each line with a carriage return. `tr -d "\r"` removes it.'
checks:
  - name: version.txt is the redis_version line
    run: cat /home/learner/lab/version.txt
    expect: redis_version:8.10.3
solution: |
  redis-cli INFO server | grep '^redis_version:' | tr -d '\r' > ~/lab/version.txt
  cat ~/lab/version.txt
```
