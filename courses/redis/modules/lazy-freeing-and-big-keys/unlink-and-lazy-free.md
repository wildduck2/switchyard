---
id: unlink-and-lazy-free
title: UNLINK and lazy freeing
summary: "Deleting a key with millions of elements frees millions of allocations, and DEL does that on the main thread while every client waits. Measure it, then let UNLINK, FLUSHALL ASYNC and the lazyfree settings hand the freeing to a background thread, so deletes, expiries, evictions and flushes stay fast."
minutes: 35
objectives:
  - Measure how long `DEL` of a large collection blocks other clients
  - Delete with `UNLINK`, and see the background freeing in `INFO`
  - Explain which values are freed in the background and which inline
  - Set `lazyfree-lazy-user-del`, `-expire`, `-eviction`, `-server-del`, `-user-flush` and `replica-lazy-flush`
  - Use `FLUSHALL ASYNC` and `FLUSHDB ASYNC`
sources:
  - title: "UNLINK"
    url: https://redis.io/docs/latest/commands/unlink/
  - title: "FLUSHALL"
    url: https://redis.io/docs/latest/commands/flushall/
---

## A private server and two big sets

A private server on port 6407, saving nothing, and two sets of two million members each, about 75 MB apiece:

```console runnable
$ redis-cli -p 6407 SHUTDOWN NOSAVE 2> /dev/null; mkdir -p ~/lab/lazy && redis-server --port 6407 --save '' --dir ~/lab/lazy --logfile ~/lab/lazy/log --daemonize yes; until redis-cli -p 6407 PING > /dev/null 2>&1; do sleep 0.1; done

$ mk() { redis-cli -p 6407 EVAL "for i = 1, 2000000 do redis.call('SADD', KEYS[1], i .. 'member') end return 1" 1 "$1" > /dev/null; }; mk big:a; mk big:b; redis-cli -p 6407 MEMORY USAGE big:a
(integer) 77666192
```

## DEL blocks everyone

A set stored as a hash table is millions of separate allocations: the table, and an entry and a string per member. `DEL` frees every one of them before replying, on the main thread ([[event-loop-and-threads]]). Time a `PING` from another client while it runs:

```console runnable
$ (redis-cli -p 6407 DEL big:a > /dev/null &); sleep 0.02; time redis-cli -p 6407 PING
PONG

real	0m0.177s
user	0m0.001s
sys	0m0.002s
```

The `PING` waited the better part of a tenth of a second for the `DEL` to finish freeing. With 20 million members it would be seconds.

## UNLINK

`UNLINK` removes the key from the keyspace at once, so it is gone for every client immediately, and hands the value to the `bio_lazy_free` background thread to free:

```console runnable
$ (redis-cli -p 6407 UNLINK big:b > /dev/null &); sleep 0.02; time redis-cli -p 6407 PING
PONG

real	0m0.002s
user	0m0.002s
sys	0m0.000s

$ redis-cli -p 6407 EXISTS big:b
(integer) 0

$ redis-cli -p 6407 INFO | grep -E '^lazyfree'
lazyfree_pending_objects:1
lazyfreed_objects:0
```

The `PING` answered in a few milliseconds and the key was already gone, while its memory was still being freed: `lazyfree_pending_objects` shows one value waiting for the background thread, and `lazyfreed_objects`, the count of values the thread has finished, had not yet moved.

Only values worth it go to the thread: those made of more than 64 allocations, such as a big set, hash, list or sorted set. A string, or a small collection stored as a single listpack, is one allocation and is freed inline, since handing it over would cost more than freeing it. So `UNLINK` is never slower than `DEL`, and is the safe default for deleting anything that might be big.

## The lazyfree settings

Deletes also happen without anyone typing `DEL`. Each source has a setting that sends its freeing to the background thread:

| Setting | Makes lazy |
|---|---|
| `lazyfree-lazy-user-del` | `DEL` itself, as if it were `UNLINK` |
| `lazyfree-lazy-expire` | deletion of keys whose TTL has passed |
| `lazyfree-lazy-eviction` | evictions under `maxmemory` ([[eviction]]) |
| `lazyfree-lazy-server-del` | implicit deletes, such as `SET` or `RENAME` overwriting a big value |
| `lazyfree-lazy-user-flush` | `FLUSHALL` and `FLUSHDB` without `SYNC` or `ASYNC` |
| `replica-lazy-flush` | the flush a replica does before loading a full copy from its primary |

```console runnable
$ redis-cli -p 6407 CONFIG GET 'lazyfree*'
 1) "lazyfree-lazy-user-del"
 2) "no"
 3) "lazyfree-lazy-eviction"
 4) "no"
 5) "lazyfree-lazy-expire"
 6) "no"
 7) "lazyfree-lazy-user-flush"
 8) "no"
 9) "lazyfree-lazy-server-del"
10) "no"
```

All are off by default in this version, for compatibility: freeing inline returns memory a little sooner, which matters for eviction under pressure. Servers that hold big values usually turn them on. With `lazyfree-lazy-user-del` on, existing code that calls `DEL` gets the same benefit as `UNLINK`:

```console runnable
$ redis-cli -p 6407 CONFIG SET lazyfree-lazy-user-del yes
OK

$ mk big:c; (redis-cli -p 6407 DEL big:c > /dev/null &); sleep 0.02; time redis-cli -p 6407 PING
PONG

real	0m0.002s
user	0m0.002s
sys	0m0.000s
```

## Flushing

`FLUSHALL` and `FLUSHDB` take `ASYNC` to empty the keyspace at once and free everything in the background, or `SYNC` to free inline, overriding `lazyfree-lazy-user-flush`:

```console runnable
$ mk big:d; mk big:e; (redis-cli -p 6407 FLUSHALL ASYNC > /dev/null &); sleep 0.02; time redis-cli -p 6407 PING
PONG

real	0m0.002s
user	0m0.000s
sys	0m0.002s

$ redis-cli -p 6407 DBSIZE
(integer) 0

$ redis-cli -p 6407 SHUTDOWN NOSAVE
```

```mistakes
- **DEL of a collection with millions of elements.** It blocks every client while it frees; use UNLINK.
- **Expecting UNLINK to return memory at once.** The key is gone immediately; the memory comes back as the background thread frees it.
- **Leaving lazy expiry and eviction off on a server with big values.** A big key expiring or being evicted blocks just like a DEL.
- **FLUSHALL without ASYNC on a large server.** It frees everything inline.
```

## Practice

```quiz
id: ul-del
question: Why does DEL of a set with two million members block other clients?
options:
  - It writes to disk
  - text: It frees millions of allocations on the main thread before replying
    correct: true
  - It locks the set
  - It replicates slowly
explain: About 0.2 s in the lesson.
```

```quiz
id: ul-unlink
question: What does UNLINK do differently?
options:
  - It keeps the key
  - text: It removes the key at once and frees the value on a background thread
    correct: true
  - It deletes later
  - It compresses the value
explain: The key is gone for every client immediately.
```

```quiz
id: ul-small
question: Is a 100-byte string freed in the background by UNLINK?
options:
  - Yes, always
  - text: No; it is one allocation, freed inline because that is cheaper
    correct: true
  - Only with lazyfree-lazy-user-del
  - Only on replicas
explain: Values of more than 64 allocations go to the thread.
```

```quiz
id: ul-expire
question: Which setting stops a big key's expiry from blocking the server?
options:
  - lazyfree-lazy-user-del
  - text: lazyfree-lazy-expire
    correct: true
  - lazyfree-lazy-eviction
  - replica-lazy-flush
explain: Expiry deletes without any client command.
```

```task
id: ul-config
title: Make every delete lazy
goal: |
  Start a private server on port 6408 that saves nothing, with its files in `/home/learner/lab/lazy2`, as a daemon, with lazy freeing for user deletes, expiry, eviction, implicit server deletes and user flushes all turned on. Leave it running.
setup: |
  redis-cli -p 6408 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/lazy2
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "Pass each as an option: `--lazyfree-lazy-user-del yes --lazyfree-lazy-expire yes ...`"
checks:
  - name: all five are on
    run: for k in lazyfree-lazy-user-del lazyfree-lazy-expire lazyfree-lazy-eviction lazyfree-lazy-server-del lazyfree-lazy-user-flush; do redis-cli -p 6408 CONFIG GET $k | tail -1; done | sort -u
    expect: "yes"
solution: |
  mkdir -p ~/lab/lazy2
  redis-server --port 6408 --save '' --dir ~/lab/lazy2 --logfile ~/lab/lazy2/log --daemonize yes --lazyfree-lazy-user-del yes --lazyfree-lazy-expire yes --lazyfree-lazy-eviction yes --lazyfree-lazy-server-del yes --lazyfree-lazy-user-flush yes
  until redis-cli -p 6408 PING > /dev/null 2>&1; do sleep 0.1; done
```
