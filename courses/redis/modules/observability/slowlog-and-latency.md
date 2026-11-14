---
id: slowlog-and-latency
title: The slow log and latency
summary: "Find what makes a server slow. The slow log records every command slower than a threshold, with its arguments and client. The latency monitor records spikes of any kind, commands, forks, expiry and disk syncs, with a history, an ASCII graph and a doctor's report. And LATENCY HISTOGRAM gives each command's full latency distribution."
minutes: 40
objectives:
  - Record slow commands with slowlog-log-slower-than, and read SLOWLOG GET entries
  - Turn on the latency monitor, and read LATENCY LATEST, HISTORY, GRAPH and DOCTOR
  - Read a command's latency distribution with LATENCY HISTOGRAM
  - Tell what the slow log can't see, and where to look instead
sources:
  - title: "SLOWLOG GET"
    url: https://redis.io/docs/latest/commands/slowlog-get/
  - title: "Latency monitoring"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/latency-monitor/
  - title: "LATENCY HISTOGRAM"
    url: https://redis.io/docs/latest/commands/latency-histogram/
---

## The slow log

The slow log keeps the last commands that took longer than `slowlog-log-slower-than` microseconds to run, 10000, 10 ms, by default. It keeps `slowlog-max-len` of them, 128. Start a server, and lower the threshold to see every command for a moment:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 CONFIG GET slowlog-log-slower-than
1) "slowlog-log-slower-than"
2) "10000"

$ redis-cli -p 6400 CONFIG GET slowlog-max-len
1) "slowlog-max-len"
2) "128"

$ redis-cli -p 6400 CONFIG SET slowlog-log-slower-than 0
OK

$ redis-cli -p 6400 SET greeting hello
OK

$ redis-cli -p 6400 DEBUG SLEEP 0.05
OK

$ redis-cli -p 6400 CONFIG SET slowlog-log-slower-than 10000
OK

$ redis-cli -p 6400 SLOWLOG LEN
(integer) 3

$ redis-cli -p 6400 SLOWLOG GET 2
1) 1) (integer) 2
   2) (integer) 1794619532
   3) (integer) 54290
   4) 1) "DEBUG"
      2) "SLEEP"
      3) "0.05"
   5) "127.0.0.1:52206"
   6) ""
   7) (integer) 3
2) 1) (integer) 1
   2) (integer) 1794619532
   3) (integer) 5
   4) 1) "SET"
      2) "greeting"
      3) "hello"
   5) "127.0.0.1:52198"
   6) ""
   7) (integer) 3
```

Each entry, newest first, has seven fields:

1. An ID, which only grows, so a monitoring tool can tell entries it already saw.
2. The Unix time the command ran.
3. How long it ran, in microseconds: the `DEBUG SLEEP` took 50 ms.
4. The command and its arguments, cut after `slowlog-max-argc` arguments, 32 by default, with long ones shortened, so the log never holds big values.
5. The client's address.
6. The client's name, set with `CLIENT SETNAME`, empty here.
7. The command's total number of arguments, its name included, even when the list in field 4 was cut. New in Redis 8.10.

The time measured is execution only: not waiting in the queue, not reading the request or sending the reply. A client can see 100 ms of latency while every command in the log took 10 µs, because one slow command made every other client wait behind it. That's why the slow log finds the culprit, not the victims. `SLOWLOG RESET` empties it:

```console runnable
$ redis-cli -p 6400 SLOWLOG RESET
OK

$ redis-cli -p 6400 SLOWLOG LEN
(integer) 0
```

`-1` for the threshold turns the log off, and `0` logs everything, as above. A threshold of 1000 to 10000 µs is usual: low enough to catch an `HGETALL` on a huge hash, high enough not to fill the log.

## The latency monitor

The slow log only sees commands. The **latency monitor** records spikes from every source, as **events**: `command` for slow commands, `fast-command` for slow O(1) ones, `fork` for the fork of a save, `expire-cycle` for active expiry, `aof-fsync-always` and others for disk syncs, `eviction-cycle` for eviction. It's off until `latency-monitor-threshold` is set, in milliseconds:

```console runnable
$ redis-cli -p 6400 CONFIG GET latency-monitor-threshold
1) "latency-monitor-threshold"
2) "0"

$ redis-cli -p 6400 CONFIG SET latency-monitor-threshold 20
OK

$ redis-cli -p 6400 DEBUG SLEEP 0.1
OK

$ sleep 1.1; redis-cli -p 6400 DEBUG SLEEP 0.04
OK

$ redis-cli -p 6400 LATENCY LATEST
1) 1) "command"
   2) (integer) 1794619534
   3) (integer) 41
   4) (integer) 101
```

`LATENCY LATEST` gives one line per event: its name, the time of the latest spike, how long it was in milliseconds, and the longest ever. Both sleeps were over 20 ms, so both counted. `LATENCY HISTORY` gives an event's spikes, up to 160, one per second at most:

```console runnable
$ redis-cli -p 6400 LATENCY HISTORY command
1) 1) (integer) 1794619532
   2) (integer) 101
2) 1) (integer) 1794619534
   2) (integer) 41

$ redis-cli -p 6400 LATENCY GRAPH command
command - high 101 ms, low 41 ms (all time high 101 ms)
--------------------------------------------------------------------------------
# 
| 
| 
|_
  
20
ss
```

`LATENCY GRAPH` draws them as ASCII art, one column per spike, scaled between the lowest and highest: the tall bar is the 101 ms spike, the `_` the 41 ms one. Under each, written downwards, is the time since the spike: `2s` and `0s`.

## LATENCY DOCTOR

`LATENCY DOCTOR` reads the events and writes a report in plain English, with advice:

```console runnable
$ redis-cli -p 6400 LATENCY DOCTOR
Dave, I have observed latency spikes in this Redis instance. You don't mind talking about it, do you Dave?

1. command: 2 latency spikes (average 71ms, mean deviation 30ms, period 1.00 sec). Worst all time event 101ms.

I have a few advices for you:

- Check your Slow Log to understand what are the commands you are running which are too slow to execute. Please check https://redis.io/commands/slowlog for more information.
- Deleting, expiring or evicting (because of maxmemory policy) large objects is a blocking operation. If you have very large objects that are often deleted, expired, or evicted, try to fragment those objects into multiple smaller objects.
```

It talks to you as Dave, after the computer in *2001: A Space Odyssey*. The advice matches the events: for `command`, the slow log and big objects; for `fork`, the size of the dataset and transparent huge pages; for `aof-fsync-always`, the disk. `LATENCY RESET` clears every event, or the ones named:

```console runnable
$ redis-cli -p 6400 LATENCY RESET
(integer) 1

$ redis-cli -p 6400 LATENCY LATEST
(empty array)
```

It answered the number of events it reset.

## LATENCY HISTOGRAM

The slow log and the latency monitor see the worst cases. `LATENCY HISTOGRAM`, from Redis 7.0, gives each command's whole distribution. Run some commands, and read two:

```console runnable
$ for i in $(seq 1 300); do echo "SET k:$i v"; done | redis-cli -p 6400 > /dev/null

$ for i in $(seq 1 300); do echo "GET k:$i"; done | redis-cli -p 6400 > /dev/null

$ redis-cli -p 6400 LATENCY HISTOGRAM get set
1) "get"
2) 1) "calls"
   2) (integer) 300
   3) "histogram_usec"
   4) 1) (integer) 1
      2) (integer) 299
      3) (integer) 4
      4) (integer) 300
3) "set"
4) 1) "calls"
   2) (integer) 301
   3) "histogram_usec"
   4)  1) (integer) 1
       2) (integer) 255
       3) (integer) 2
       4) (integer) 289
       5) (integer) 4
       6) (integer) 297
       7) (integer) 8
       8) (integer) 300
       9) (integer) 16
      10) (integer) 301
```

For each command: its number of `calls`, then `histogram_usec`, pairs of a bucket and a count. Buckets are powers of 2, in microseconds, and counts are cumulative: for `get`, `1 299` means 299 calls took 1 µs or less, and `4 300` that all 300 took 4 µs or less. Buckets where the count didn't change are left out. `set` also counts the `SET` from the start of the lesson. Commands not named are left out; with no names, it lists every command that ran. The same histograms give `INFO latencystats` its percentiles, and `CONFIG RESETSTAT` clears them.

```console runnable
$ rlab stop
```

```quiz
id: sl-threshold
question: "What does slowlog-log-slower-than 10000 mean?"
options:
  - "Keep 10000 entries"
  - text: "Log commands that run longer than 10000 microseconds, 10 ms"
    correct: true
  - "Log every 10000th command"
  - "Log commands slower than 10 seconds"
explain: "0 logs everything, a negative value nothing."
```

```quiz
id: sl-execution
question: "Clients see 100 ms latency, but every slow log entry is under 1 ms. Why might that be?"
options:
  - "The slow log is broken"
  - text: "The slow log measures execution only: the clients waited behind other work, or on the network"
    correct: true
  - "Clients round up"
  - "The threshold is too high"
explain: "The latency monitor sees forks, expiry and disk syncs too."
```

```quiz
id: sl-fields
question: "Which field of a slow log entry tells you which application sent it?"
options:
  - "The ID"
  - text: "The client address and the client name"
    correct: true
  - "The duration"
  - "The timestamp"
explain: "Applications that set a name with CLIENT SETNAME are easy to tell apart."
```

```quiz
id: sl-monitor-off
question: "Why does LATENCY LATEST return nothing on a fresh server?"
options:
  - text: "The latency monitor is off until latency-monitor-threshold is set"
    correct: true
  - "Nothing was slow yet"
  - "It needs a restart"
  - "It only works on replicas"
explain: "The threshold is in milliseconds."
```

```quiz
id: sl-events
question: "Which event would the latency monitor record for a slow BGSAVE start?"
options:
  - "command"
  - text: "fork"
    correct: true
  - "aof-fsync-always"
  - "expire-cycle"
explain: "LATENCY DOCTOR then talks about dataset size and transparent huge pages."
```

```quiz
id: sl-histogram
question: "LATENCY HISTOGRAM shows get with 4 1000 and 8 1200. What does that mean?"
options:
  - text: "1000 GETs took 4 µs or less, and 1200 took 8 µs or less"
    correct: true
  - "1000 GETs took exactly 4 µs"
  - "4 GETs took 1000 µs"
  - "1200 GETs took 8 ms"
explain: "Buckets are powers of 2 in microseconds, and counts are cumulative."
```

```task
id: sl-find
title: Find the slow command
goal: |
  A server runs on 6400, and one client ran a slow command among many fast ones. Find the name of the slow command from the slow log, and write it, in capitals, into `~/slow.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  redis-cli -p 6400 SLOWLOG RESET > /dev/null
  for i in 1 2 3; do redis-cli -p 6400 SET k$i v > /dev/null; done
  redis-cli -p 6400 DEBUG SLEEP 0.03 > /dev/null
  redis-cli -p 6400 GET k1 > /dev/null
  rm -f /home/learner/slow.txt
hints:
  - "`SLOWLOG GET` lists the entries, with the command as the fourth field."
checks:
  - name: the file names it
    run: tr -d ' \n' < ~/slow.txt
    expect: DEBUG
solution: |
  redis-cli -p 6400 SLOWLOG GET 1 | sed -n 4p > ~/slow.txt
```

```task
id: sl-monitor-on
title: Watch for spikes
goal: |
  A server runs on 6400. Make its latency monitor record every event of 5 ms or more, and its slow log keep the last 1000 commands slower than 2 ms.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
hints:
  - "`latency-monitor-threshold` is in milliseconds, `slowlog-log-slower-than` in microseconds."
checks:
  - name: the settings match
    run: "for n in latency-monitor-threshold slowlog-log-slower-than slowlog-max-len; do redis-cli -p 6400 CONFIG GET $n | tail -1; done | paste -sd ' '"
    expect: 5 2000 1000
solution: |
  redis-cli -p 6400 CONFIG SET latency-monitor-threshold 5 slowlog-log-slower-than 2000 slowlog-max-len 1000
```
