---
id: the-cost-of-commands
title: The cost of commands
summary: "Commands run one at a time, so one slow command delays every client. Measure the cost of each family: O(1) against O(N), whole-collection reads, KEYS against SCAN, and deleting a big key with DEL against UNLINK. Measure latency from the client's side with redis-cli's latency tools, look inside the server with the DEBUG commands that matter for tuning, and see how CPU profiling finds where the time goes."
minutes: 40
objectives:
  - Predict a command's cost from its complexity, and measure it with redis-benchmark and the slow log
  - Delete big keys without blocking, and walk the keyspace without KEYS
  - Measure latency with redis-cli --latency, --latency-history and --intrinsic-latency
  - Use DEBUG OBJECT, HTSTATS, DIGEST and POPULATE, and describe CPU profiling with perf
sources:
  - title: "Diagnosing latency issues"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/latency/
  - title: "CPU profiling"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/cpu-profiling/
  - title: "DEBUG"
    url: https://redis.io/docs/latest/commands/debug/
---

## One thread, one command at a time

Redis runs commands one after the other, on one thread. A command that takes 10 ms makes every other client wait 10 ms, so the cost of each command is everyone's business. Each command page gives its **complexity**: `O(1)` for a fixed cost, `O(N)` for a cost that grows with N, which the page defines. Compare a command on one field with a command on all of them, on a hash of 10000 fields:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ bench() { redis-benchmark -p 6400 "$@" | tr '\r' '\n' | grep -v -e 'rps=' -e '^ *$'; }

$ seq 1 10000 | awk '{ print "HSET profile f" $1 " v" }' | redis-cli -p 6400 --pipe | tail -1
errors: 0, replies: 10000

$ bench -q -n 20000 HGET profile f1
HGET profile f1: 149253.73 requests per second, p50=0.143 msec

$ bench -q -n 1000 HGETALL profile
HGETALL profile: 488.76 requests per second, p50=19.823 msec
```

`HGET` is O(1); `HGETALL` is O(N), and with N at 10000 it runs hundreds of times slower, with a median latency in milliseconds. With 50 clients doing it, the server does nothing else. Read big collections a slice at a time, with `HSCAN`, `LRANGE` with a range, or `ZRANGE` with a limit, and keep collections from growing without bound. The suite's `LRANGE_100` and `LRANGE_600` tests measure the same effect:

```console runnable
$ bench -q -n 2000 -t lrange_100,lrange_600
LPUSH (needed to benchmark LRANGE): 181818.19 requests per second, p50=0.151 msec
LRANGE_100 (first 100 elements): 80000.00 requests per second, p50=0.327 msec
LRANGE_600 (first 600 elements): 19230.77 requests per second, p50=1.311 msec
```

## Deleting a big key

Deleting a key frees its memory, which for a big collection means freeing every element. Make two hashes of 300000 fields, and time `DEL` and `UNLINK` in the slow log:

```console runnable
$ for k in big1 big2; do seq 1 300000 | awk -v k=$k '{ print "HSET " k " f" $1 " v" }' | redis-cli -p 6400 --pipe | tail -1; done
errors: 0, replies: 300000
errors: 0, replies: 300000

$ redis-cli -p 6400 MEMORY USAGE big1
(integer) 15180430

$ redis-cli -p 6400 CONFIG SET slowlog-log-slower-than 0; redis-cli -p 6400 SLOWLOG RESET
OK
OK

$ redis-cli -p 6400 DEL big1; redis-cli -p 6400 UNLINK big2
(integer) 1
(integer) 1

$ redis-cli -p 6400 SLOWLOG GET 2
1) 1) (integer) 3
   2) (integer) 1794620017
   3) (integer) 10
   4) 1) "UNLINK"
      2) "big2"
   5) "127.0.0.1:36170"
   6) ""
   7) (integer) 2
2) 1) (integer) 2
   2) (integer) 1794620017
   3) (integer) 12270
   4) 1) "DEL"
      2) "big1"
   5) "127.0.0.1:36162"
   6) ""
   7) (integer) 2

$ redis-cli -p 6400 CONFIG SET slowlog-log-slower-than 10000
OK
```

`DEL` held the server for milliseconds while it freed 300000 fields. `UNLINK` took microseconds: it removed the key from the keyspace, and left the freeing to a background thread. Use `UNLINK` for anything big, or turn on `lazyfree-lazy-user-del` so `DEL` behaves the same, as the [[configuration]] module showed. Expiry and eviction of big keys block too, unless `lazyfree-lazy-expire` and `lazyfree-lazy-eviction` are on.

## KEYS and SCAN

`KEYS` walks the whole keyspace in one go. `SCAN` walks it a slice at a time, a call per slice:

```console runnable
$ redis-cli -p 6400 DEBUG POPULATE 200000 item 10
OK

$ redis-cli -p 6400 CONFIG SET slowlog-log-slower-than 0; redis-cli -p 6400 SLOWLOG RESET
OK
OK

$ redis-cli -p 6400 KEYS 'item:1999*' | wc -l
111

$ redis-cli -p 6400 SCAN 0 MATCH 'item:1999*' COUNT 1000 | head -1
115328

$ redis-cli -p 6400 SLOWLOG GET 2
1) 1) (integer) 9
   2) (integer) 1794620017
   3) (integer) 204
   4) 1) "SCAN"
      2) "0"
      3) "MATCH"
      4) "item:1999*"
      5) "COUNT"
      6) "1000"
   5) "127.0.0.1:36242"
   6) ""
   7) (integer) 6
2) 1) (integer) 8
   2) (integer) 1794620017
   3) (integer) 10969
   4) 1) "KEYS"
      2) "item:1999*"
   5) "127.0.0.1:36238"
   6) ""
   7) (integer) 2

$ redis-cli -p 6400 CONFIG SET slowlog-log-slower-than 10000
OK
```

`KEYS` took milliseconds on 200000 keys, and would take seconds on millions. Each `SCAN` call looked at about 1000 keys, took a fraction of that, and returned a cursor to continue from, so other clients ran in between. The [[keys-and-the-keyspace]] module covered `SCAN`'s guarantees.

## Latency from the client's side

redis-cli measures latency the way a client sees it, round trip included:

```console runnable
$ timeout 3 redis-cli -p 6400 --latency | cat
0.063 0.497 0.168 80

$ timeout 3 redis-cli --intrinsic-latency 2
Max latency so far: 1 microseconds.
Max latency so far: 21 microseconds.
Max latency so far: 35 microseconds.
Max latency so far: 45 microseconds.
Max latency so far: 53 microseconds.
Max latency so far: 244 microseconds.

34040776 total runs (avg latency: 0.0588 microseconds / 58.75 nanoseconds per run).
Worst run took 4153x longer than the average latency.
```

- `--latency` sends `PING` in a loop until stopped. In a terminal, it redraws one line with the minimum, maximum and average in milliseconds, and the number of samples. Piped, as here through `cat`, it prints the same four numbers plain, once.
- `--latency-history -i 15` starts a new line every 15 seconds in a terminal, so a spike shows in time.
- `--latency-dist` draws a live, coloured distribution in the terminal, for a person to watch.
- `--intrinsic-latency` doesn't touch Redis: it measures how long this machine itself stalls the process, from the hypervisor or the kernel. Run it on the server's machine. No command can be faster than the worst stall it shows, and a shared virtual machine like this one shows large ones.

## DEBUG for tuning

`DEBUG` has subcommands for developers; a few help with tuning. It's refused unless `enable-debug-command` allows it, as the lab's servers do from this machine:

```console runnable
$ redis-cli -p 6400 HSET small a 1
(integer) 1

$ redis-cli -p 6400 DEBUG OBJECT small
Value at:0xffffb7c9c180 refcount:1 encoding:listpack serializedlength:13 lru:16235124 lru_seconds_idle:0

$ redis-cli -p 6400 DEBUG OBJECT profile
Value at:0xffffb7c38040 refcount:1 encoding:hashtable serializedlength:78896 lru:16235120 lru_seconds_idle:4

$ redis-cli -p 6400 DEBUG HTSTATS 0 | head -4
[Dictionary HT]
Hash table 0 stats (main hash table):
 table size: 262144
 number of elements: 200003

$ redis-cli -p 6400 DEBUG DIGEST
f199f075fc1db7aebf6ab3447057518b6f776c94
```

- `DEBUG OBJECT` gives a key's encoding, `listpack` for the small hash and `hashtable` for the big one, as the [[memory]] module explained, and its `serializedlength`, the size it would take in an RDB file.
- `DEBUG HTSTATS` gives the main hash table of a database: its size and number of elements, and whether it's rehashing.
- `DEBUG DIGEST` gives a checksum of the whole dataset. Two servers with the same digest hold the same data: a quick check that a replica, or a restored backup, matches.
- `DEBUG POPULATE` makes test keys, and `DEBUG SLEEP` blocks the server, both used across this course.

Others are dangerous: `DEBUG RELOAD` saves and reloads the whole dataset, blocking; `DEBUG SEGFAULT` crashes the server on purpose, as the next module's crash reports need.

## CPU profiling

When a server uses a full core and the slow log doesn't say why, a **CPU profiler** shows which functions inside Redis take the time. The CPU profiling guide uses Linux `perf`, which this lab doesn't include:

1. `perf record -g --pid $(pidof redis-server)` samples the process's call stacks for a while.
2. `perf report` lists the functions by the time spent in them, with their callers.
3. Turned into a **flame graph**, each stack is a bar whose width is its share of the time, so the widest bars are where the time goes.

Redis is built with symbols, so the functions have names: a profile that's mostly `dictScan` points at `SCAN`-like work, mostly `listpack` functions at big encoded collections, mostly `write` and `epoll` at network I/O, which `io-threads` can spread.

```console runnable
$ rlab stop
```

```quiz
id: cc2-one-thread
question: "Why does one 10 ms command hurt every client?"
options:
  - text: "Commands run one at a time on one thread, so every other client waits"
    correct: true
  - "It locks the network"
  - "It slows the disk"
  - "It doesn't"
explain: "That's why each command's cost is everyone's business."
```

```quiz
id: cc2-hgetall
question: "A hash grows to a million fields. What happens to HGETALL on it?"
options:
  - "Same speed: hashes are O(1)"
  - text: "It becomes very slow, since it's O(N), blocking every other client while it runs"
    correct: true
  - "It's refused"
  - "It reads a sample"
explain: "Read it a slice at a time with HSCAN, or keep it small."
```

```quiz
id: cc2-unlink
question: "Why is UNLINK fast on a huge key while DEL is slow?"
options:
  - text: "UNLINK removes the key at once and frees its memory in a background thread"
    correct: true
  - "UNLINK only marks it expired"
  - "DEL writes to disk"
  - "They're equally fast"
explain: "lazyfree-lazy-user-del yes makes DEL do the same."
```

```quiz
id: cc2-keys
question: "Why use SCAN instead of KEYS in production?"
options:
  - text: "KEYS walks the whole keyspace in one blocking call; SCAN walks it in small slices, letting others run between"
    correct: true
  - "KEYS returns wrong keys"
  - "SCAN is O(1) overall"
  - "KEYS needs admin"
explain: "SCAN returns a cursor to continue from."
```

```quiz
id: cc2-intrinsic
question: "What does redis-cli --intrinsic-latency measure?"
options:
  - text: "How long the machine itself stalls a process, without touching Redis"
    correct: true
  - "Redis's command latency"
  - "Network latency"
  - "Disk latency"
explain: "No command can be faster than the worst stall it shows."
```

```quiz
id: cc2-digest
question: "How can you check that a restored backup holds the same data as the original server?"
options:
  - text: "Compare DEBUG DIGEST on both"
    correct: true
  - "Compare DBSIZE"
  - "Compare INFO memory"
  - "Compare the RDB file sizes"
explain: "The digest is a checksum of the whole dataset."
```

```quiz
id: cc2-perf
question: "How does a CPU profile show where a busy server spends its time?"
options:
  - text: "perf samples its call stacks; a flame graph draws each stack as wide as its share of the time"
    correct: true
  - "It reads the slow log"
  - "It counts commands"
  - "It measures memory"
explain: "Wide bars in network functions point at I/O, which io-threads can spread."
```

```task
id: cc2-big-delete
title: Delete a big key without blocking
goal: |
  A server runs on 6400, and the hash `report:2024` has 200000 fields. Delete it without blocking the server for the time it takes to free them.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  seq 1 200000 | awk '{ print "HSET report:2024 f" $1 " v" }' | redis-cli -p 6400 --pipe > /dev/null
  redis-cli -p 6400 CONFIG RESETSTAT > /dev/null
hints:
  - "`UNLINK` frees in the background."
checks:
  - name: the key is gone, deleted with UNLINK
    run: "echo \"$(redis-cli -p 6400 EXISTS report:2024) $(redis-cli -p 6400 INFO commandstats | grep -c '^cmdstat_unlink:')\""
    expect: 0 1
solution: |
  redis-cli -p 6400 UNLINK report:2024
```
