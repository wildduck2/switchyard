---
id: blocking-the-server
title: What blocks the server
summary: "Because one thread executes every command, one slow command delays every client. Measure it: a DEBUG SLEEP and a KEYS over a million keys hold up a PING from another client, a busy script makes the server answer BUSY, and CLIENT PAUSE stops writes while reads continue. Then the list of latency sources the docs keep, and how to avoid each."
minutes: 35
objectives:
  - Show a slow command delaying another client's PING, and measure the delay
  - Explain why O(N) commands such as `KEYS` on a large keyspace block, and what to use instead
  - See a long script make other clients get `BUSY`, and end it with `SCRIPT KILL`
  - Pause writes with `CLIENT PAUSE ... WRITE` while reads continue
  - Name the main sources of latency and their fixes
sources:
  - title: "Diagnosing latency issues"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/latency/
---

## One slow command, every client waits

`DEBUG SLEEP` makes the server's main thread sleep, which is exactly what a slow command does to everyone else. The `DEBUG` command is only allowed from local connections on this server. Start a 1.5-second sleep in the background, then time a `PING` from another client:

```console runnable
$ (redis-cli DEBUG SLEEP 1.5 > /dev/null &); sleep 0.1; time redis-cli PING
PONG

real	0m1.401s
user	0m0.001s
sys	0m0.004s
```

A `PING` normally answers in well under a millisecond. This one waited until the sleep ended, about 1.4 seconds after it was sent. Nothing else ran meanwhile: no other client's commands, no expiry, no replication. That is the cost of the single-threaded design, and why every command's complexity, printed on its page ([[what-redis-is]]), matters.

## O(N) on a big keyspace

`KEYS` walks the entire keyspace. `DEBUG POPULATE` creates test keys fast; put a million in database 9, away from the lab data, and run `KEYS` while timing a `PING`:

```console runnable
$ redis-cli -n 9 DEBUG POPULATE 1000000 big
OK

$ (redis-cli -n 9 KEYS 'nomatch*' > /dev/null &); sleep 0.02; time redis-cli PING
PONG

real	0m0.056s
user	0m0.002s
sys	0m0.001s

$ redis-cli -n 9 FLUSHDB ASYNC
OK
```

Matching nothing still meant checking a million names, and the `PING` waited for it. With ten million keys it would be close to a second. The alternative is `SCAN` ([[keys-and-the-keyspace]]), which returns the keyspace in small batches across many calls, letting other clients run in between. The same goes for other commands that are O(N) in the size of one value: `SMEMBERS`, `HGETALL` or `LRANGE 0 -1` on a key with millions of elements, `DEL` of such a key (use `UNLINK`), `SORT`, and `ZUNIONSTORE` over large sets. `FLUSHDB ASYNC` emptied the test database on a background thread, without blocking.

## A busy script

A script ([[lua-scripting]]) runs atomically, so a long one blocks like a slow command. Past `busy-reply-threshold`, 5 seconds by default, the server keeps running the script but starts answering other clients with a `BUSY` error, so they know why they are waiting. Lower the threshold to half a second for the demonstration, and run a script that loops for two seconds:

```console runnable
$ redis-cli CONFIG SET busy-reply-threshold 500
OK

$ (redis-cli EVAL "local t = redis.call('TIME') local stop = t[1] + 2 while tonumber(redis.call('TIME')[1]) < stop do end return 1" 0 > /dev/null 2>&1 &); sleep 0.8; redis-cli HGET user:1 name
(error) BUSY Redis is busy running a script. You can only call SCRIPT KILL or SHUTDOWN NOSAVE.

$ redis-cli SCRIPT KILL
OK

$ redis-cli CONFIG SET busy-reply-threshold 5000
OK
```

While the script ran, an ordinary `HGET` was refused with `BUSY`, listing the only things still allowed. `SCRIPT KILL` stopped the script; that works only for a script that has not written anything yet, since a half-applied script would break atomicity. One that has written can only be stopped with `SHUTDOWN NOSAVE`, losing data since the last save. Keep scripts short, and loop in the client.

## Pausing writes

`CLIENT PAUSE` ([[resp-protocol]]) makes the server hold clients' commands for a time. With `WRITE`, only commands that modify data wait; reads go on. Operators use it to stop writes for a moment, for example while a replica catches up before a manual failover:

```console runnable
$ redis-cli CLIENT PAUSE 1000 WRITE
OK

$ time redis-cli HGET user:1 name
"Tara Fischer"

real	0m0.003s
user	0m0.001s
sys	0m0.001s

$ time redis-cli INCR pause:demo
(integer) 1

real	0m1.007s
user	0m0.001s
sys	0m0.002s
```

The `HGET` answered at once; the `INCR` waited out the pause and then ran. `CLIENT UNPAUSE` ends a pause early.

## Where latency comes from

The docs' latency guide lists the usual causes. Most are outside any one command:

| Source | What happens | Fix |
|---|---|---|
| Slow commands | O(N) work on big data blocks the loop | `SCAN` instead of `KEYS`, `UNLINK` instead of `DEL`, smaller values; find them in the slow log |
| Fork | `BGSAVE` and AOF rewrites fork the process; copying page tables of a large dataset pauses the main thread | Smaller instances, persistence on replicas, enough free memory; `latest_fork_usec` in `INFO stats` |
| Swapping | Part of the dataset is on disk and each touch waits for it | Enough RAM, `maxmemory`, no swap for Redis |
| Transparent huge pages | Copy-on-write after a fork copies 2 MB pages instead of 4 KB | Disable THP for Redis, which the server warns about at startup |
| Expiry storms | Many keys with the same expiry time expire together | Add jitter to TTLs |
| The network and the client | Round trips, a slow or overloaded client host | Pipelining, connection reuse, measure from the client |

The observability module covers the slow log and the latency monitor, which record which of these is happening.

```mistakes
- **KEYS in production.** It blocks for the whole keyspace; use SCAN.
- **DEL of a huge key.** Freeing millions of elements blocks; UNLINK frees them on a background thread.
- **Long Lua loops.** Every client waits, then gets BUSY; keep scripts short.
- **Forgetting to restore a lowered busy-reply-threshold or a long CLIENT PAUSE.** Both affect every client.
```

## Practice

```quiz
id: bl-ping
question: A client runs a command that takes 2 seconds. What happens to another client's PING sent meanwhile?
options:
  - It answers at once on another thread
  - text: It waits until the slow command finishes
    correct: true
  - It fails with BUSY
  - It is dropped
explain: One thread executes all commands.
```

```quiz
id: bl-keys
question: What should replace KEYS user:* on a production server?
options:
  - KEYS with a smaller pattern
  - text: SCAN with MATCH, iterating the cursor
    correct: true
  - DEBUG POPULATE
  - FLUSHDB
explain: SCAN works in small batches.
```

```quiz
id: bl-busy
question: When do other clients receive BUSY?
options:
  - When memory is full
  - text: When a script has run longer than busy-reply-threshold
    correct: true
  - During BGSAVE
  - During CLIENT PAUSE
explain: The script keeps running; SCRIPT KILL can stop it if it has not written.
```

```quiz
id: bl-pause
question: During CLIENT PAUSE 5000 WRITE, what happens to a GET and a SET?
options:
  - Both wait
  - text: The GET answers; the SET waits until the pause ends
    correct: true
  - Both fail
  - The SET fails with an error
explain: Only writes are held.
```

```task
id: bl-latency
title: Catch a latency spike
goal: |
  Set the latency monitor's threshold to 100 milliseconds, then make the server stall for 0.3 seconds with `DEBUG SLEEP`, so that `LATENCY LATEST` records a `command` event of at least 300 ms.
setup: |
  redis-cli CONFIG SET latency-monitor-threshold 0 >/dev/null
  redis-cli LATENCY RESET >/dev/null
hints:
  - "`redis-cli CONFIG SET latency-monitor-threshold 100`"
  - "`redis-cli DEBUG SLEEP 0.3`, then `redis-cli LATENCY LATEST`."
checks:
  - name: the threshold is 100
    run: redis-cli CONFIG GET latency-monitor-threshold | tail -1
    expect: "100"
  - name: a command spike of at least 300 ms
    run: redis-cli LATENCY LATEST | grep -A3 -x command | sed -n 3p | awk '$1 >= 300 {print "spike"}'
    expect: spike
solution: |
  redis-cli CONFIG SET latency-monitor-threshold 100
  redis-cli DEBUG SLEEP 0.3
  redis-cli LATENCY LATEST
```
