---
id: monitor-and-stats
title: MONITOR, HOTKEYS and the key scanners
summary: "See what a server is doing right now. MONITOR streams every command, at a real cost, so it's for seconds, not minutes. HOTKEYS, new in Redis 8.6, ranks the keys that use the most CPU and network, without the cost. And redis-cli's scanners walk the keyspace for the biggest keys, the keys using the most memory, and, under an LFU policy, the hottest ones."
minutes: 35
objectives:
  - Watch commands with MONITOR for a bounded time, and explain its cost
  - Find the hottest keys with HOTKEYS START, GET, STOP and RESET
  - Find big and memory-heavy keys with redis-cli --bigkeys and --memkeys, and hot ones with --hotkeys
sources:
  - title: "MONITOR"
    url: https://redis.io/docs/latest/commands/monitor/
  - title: "HOTKEYS"
    url: https://redis.io/docs/latest/commands/hotkeys/
  - title: "redis-cli: scanning for big keys"
    url: https://redis.io/docs/latest/develop/tools/cli/
---

## MONITOR

`MONITOR` turns the connection into a stream of every command the server runs, from every client, as it runs them. It never returns on its own, so run it in the background, under `timeout`, and send a few commands meanwhile:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ (timeout 1 redis-cli -p 6400 MONITOR > ~/monitor.out 2>&1 &); sleep 0.2

$ redis-cli -p 6400 SET user:1 Tara; redis-cli -p 6400 GET user:1; redis-cli -p 6400 AUTH secret
OK
"Tara"
(error) ERR AUTH <password> called without any password configured for the default user. Are you sure your configuration is correct?

$ sleep 1; cat ~/monitor.out; rm ~/monitor.out
OK
1794619535.348981 [0 127.0.0.1:52400] "SET" "user:1" "Tara"
1794619535.350586 [0 127.0.0.1:52412] "GET" "user:1"
1794619535.352076 [0 127.0.0.1:52418] "AUTH" "(redacted)"
```

The first line, `OK`, is `MONITOR`'s own reply. Each line after it is the time, with microseconds, the database and client address in brackets, and the command with its arguments. The `AUTH` failed, since this server has no password, but it still shows, with its argument replaced by `(redacted)`: passwords never leak into the stream.

`MONITOR` is for debugging, for seconds at a time. The server formats and sends every command to every monitoring client, which can halve its throughput, and a monitor that reads slowly piles up an output buffer. Never leave one running.

## HOTKEYS

Which keys get the most traffic? `HOTKEYS`, new in Redis 8.6, tracks the keys that use the most CPU time and network bytes, as a top-K list, with little cost. `START` takes the metrics to track, `CPU` and `NET`, and optionally how many keys to keep, `COUNT`, for how long, `DURATION`, and a `SAMPLE` ratio to track one key in N:

```console runnable
$ redis-cli -p 6400 HOTKEYS START
(error) ERR METRICS parameter is required

$ redis-cli -p 6400 HOTKEYS START METRICS 2 CPU NET COUNT 3
OK

$ for i in $(seq 1 300); do echo "GET product:7"; done | redis-cli -p 6400 > /dev/null

$ for i in $(seq 1 30); do echo "SET product:$i data"; done | redis-cli -p 6400 > /dev/null

$ redis-cli -p 6400 HOTKEYS STOP
OK

$ redis-cli -p 6400 HOTKEYS GET
1)  1) "tracking-active"
    2) (integer) 0
    3) "sample-ratio"
    4) (integer) 1
    5) "selected-slots"
    6) 1) 1) (integer) 0
          2) (integer) 16383
    7) "all-commands-all-slots-us"
    8) (integer) 164
    9) "net-bytes-all-commands-all-slots"
   10) (integer) 11232
   11) "collection-start-time-unix-ms"
   12) (integer) 1794619536358
   13) "collection-duration-ms"
   14) (integer) 19
   15) "total-cpu-time-user-ms"
   16) (integer) 2
   17) "total-cpu-time-sys-ms"
   18) (integer) 2
   19) "total-net-bytes"
   20) (integer) 11232
   21) "by-cpu-time-us"
   22) 1) "product:7"
       2) (integer) 108
       3) "product:14"
       4) (integer) 15
       5) "product:1"
       6) (integer) 4
   23) "by-net-bytes"
   24) 1) "product:7"
       2) (integer) 9943
       3) "product:29"
       4) (integer) 45
       5) "product:22"
       6) (integer) 45
```

`METRICS` is required: the first `START` was refused. The report gives the tracking settings, the totals over every command, and then the top keys by each metric: `by-cpu-time-us`, with microseconds of CPU, and `by-net-bytes`, with bytes in and out. `product:7`, read 300 times, leads both. `STOP` ends the tracking and keeps the results; `RESET` frees them:

```console runnable
$ redis-cli -p 6400 HOTKEYS RESET
OK

$ redis-cli -p 6400 HOTKEYS GET
(nil)
```

A hot key is a key one node can't serve fast enough, however many nodes the cluster has, since a key lives in one slot. The fixes are a client-side cache, as the [[client-side-caching]] module built, or splitting the key, as the [[hash-slots]] module discussed. In a cluster, `SLOTS` limits tracking to some slots.

## The key scanners

redis-cli has three options that walk the keyspace with `SCAN` and report on it. They read every key, so run them against a replica, or with `-i` to sleep between batches. Make some keys of different sizes:

```console runnable
$ redis-cli -p 6400 DEBUG POPULATE 2000 small 10
OK

$ redis-cli -p 6400 RPUSH queue:big $(seq 1 5000) > /dev/null

$ redis-cli -p 6400 HSET profile:1 name Tara city Lyon > /dev/null

$ redis-cli -p 6400 SET blob:1 "$(head -c 50000 /dev/zero | tr '\0' x)"
OK

$ redis-cli -p 6400 --bigkeys | sed -n '/summary/,$p'
-------- summary -------

Sampled 2034 keys in the keyspace!
Total key length in bytes is 19211 (avg len 9.44)

Biggest   list found "queue:big" has 5000 items
Biggest   hash found "profile:1" has 2 fields
Biggest string found "blob:1" has 50000 bytes

1 lists with 5000 items (00.05% of keys, avg size 5000.00)
1 hashs with 2 fields (00.05% of keys, avg size 2.00)
0 streams with 0 entries (00.00% of keys, avg size 0.00)
2032 strings with 70124 bytes (99.90% of keys, avg size 34.51)
0 sets with 0 members (00.00% of keys, avg size 0.00)
0 zsets with 0 members (00.00% of keys, avg size 0.00)
```

`--bigkeys` reports the biggest key of each type by its length: bytes for a string, elements for the rest, and how many keys of each type there are. `--memkeys` ranks by `MEMORY USAGE`, which counts the real cost, overhead included:

```console runnable
$ redis-cli -p 6400 --memkeys | sed -n '/summary/,$p' | head -8
-------- summary -------

Sampled 2034 keys in the keyspace!
Total key length in bytes is 19211 (avg len 9.44)

Biggest   list found "queue:big" has 15948 bytes
Biggest   hash found "profile:1" has 59 bytes
Biggest string found "blob:1" has 57369 bytes
```

`--hotkeys` ranks keys by their LFU counter, which only exists under an LFU eviction policy, as the [[eviction]] module explained. Switch the policy, read one key often, and scan:

```console runnable
$ redis-cli -p 6400 --hotkeys | tail -2
Error: ERR An LFU maxmemory policy is not selected, access frequency not tracked. Please note that when switching between policies at runtime LRU and LFU data will take some time to adjust.
# per 100 SCAN commands (not usually needed).

$ redis-cli -p 6400 CONFIG SET maxmemory-policy allkeys-lfu
OK

$ for i in $(seq 1 2000); do echo "GET profile:1"; done | redis-cli -p 6400 > /dev/null; for i in $(seq 1 2000); do echo "HGET profile:1 name"; done | redis-cli -p 6400 > /dev/null

$ redis-cli -p 6400 --hotkeys | sed -n '/summary/,$p'
-------- summary -------

Sampled 2034 keys in the keyspace!
hot key found with counter: 43	keyname: "profile:1"

$ rlab stop
```

Without LFU, `--hotkeys` refuses. With it, keys rank by their access counter, a logarithmic one, so the ranking is rough, and `HOTKEYS` is the better tool on 8.6 and later.

```quiz
id: ms-cost
question: "Why use MONITOR only for seconds at a time?"
options:
  - "It shows passwords"
  - text: "The server formats and sends every command to the monitor, which can halve its throughput"
    correct: true
  - "It blocks writes"
  - "It fills the slow log"
explain: "A slow monitor also piles up an output buffer."
```

```quiz
id: ms-auth
question: "Does MONITOR show AUTH commands and their passwords?"
options:
  - "Yes, both"
  - text: "It shows AUTH, with its arguments replaced by (redacted)"
    correct: true
  - "Neither"
  - "Only with TLS off"
explain: "Passwords never leak into a monitoring stream."
```

```quiz
id: ms-hotkeys-metrics
question: "What must HOTKEYS START name?"
options:
  - "The keys to track"
  - text: "The metrics to rank by: CPU, NET or both, after METRICS and their count"
    correct: true
  - "A duration"
  - "A slot"
explain: "COUNT, DURATION, SAMPLE and SLOTS are optional."
```

```quiz
id: ms-hotkeys-stop
question: "What's the difference between HOTKEYS STOP and HOTKEYS RESET?"
options:
  - text: "STOP ends tracking and keeps the results for GET; RESET frees them, and needs tracking stopped"
    correct: true
  - "They're the same"
  - "RESET restarts tracking"
  - "STOP deletes the keys"
explain: "HOTKEYS is new in Redis 8.6."
```

```quiz
id: ms-bigkeys
question: "What does redis-cli --bigkeys measure a list by?"
options:
  - "Its memory"
  - text: "Its number of elements"
    correct: true
  - "Its access count"
  - "Its TTL"
explain: "--memkeys ranks by MEMORY USAGE instead."
```

```quiz
id: ms-hotkeys-lfu
question: "Why does redis-cli --hotkeys need an LFU policy?"
options:
  - "It uses eviction"
  - text: "It ranks keys by their LFU access counter, which only exists under an LFU policy"
    correct: true
  - "It reads the slow log"
  - "It needs maxmemory"
explain: "The counter is logarithmic, so the ranking is rough."
```

```task
id: ms-hot
title: The hottest key
goal: |
  A server runs on 6400, and `~/lab/traffic.sh` sends it the traffic of a busy minute. Find the key that uses the most CPU time: start tracking by CPU with `HOTKEYS`, run the script, stop tracking, and write the hottest key's name into `~/hot.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  mkdir -p /home/learner/lab
  printf 'for i in $(seq 1 200); do echo "GET cart:42"; done | redis-cli -p 6400 > /dev/null\nfor i in $(seq 1 20); do echo "GET cart:$i"; done | redis-cli -p 6400 > /dev/null\n' > /home/learner/lab/traffic.sh
  rm -f /home/learner/hot.txt
hints:
  - "`HOTKEYS START METRICS 1 CPU`, then `sh ~/lab/traffic.sh`, then `HOTKEYS STOP`."
  - "`HOTKEYS GET` lists keys after `by-cpu-time-us`, hottest first."
checks:
  - name: the file names the key
    run: tr -d ' \n' < ~/hot.txt
    expect: cart:42
solution: |
  redis-cli -p 6400 HOTKEYS START METRICS 1 CPU
  sh ~/lab/traffic.sh
  redis-cli -p 6400 HOTKEYS STOP
  redis-cli -p 6400 HOTKEYS GET | awk 'p { print; exit } $0 == "by-cpu-time-us" { p = 1 }' > ~/hot.txt
```
