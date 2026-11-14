---
id: sampling-and-lfu
title: Approximate LRU, LFU counters and tenacity
summary: "See how eviction really chooses: Redis keeps no global LRU list, it samples a few keys and keeps the best candidates in a small pool, so maxmemory-samples trades CPU for accuracy. Then LFU's 8-bit logarithmic counters, read with OBJECT FREQ and shaped by lfu-log-factor and lfu-decay-time, and the tenacity setting that bounds how long one command may spend evicting."
minutes: 35
objectives:
  - Explain sampled eviction and the eviction pool, and what `maxmemory-samples` changes
  - Read a key's idle time with `OBJECT IDLETIME`, and its frequency counter with `OBJECT FREQ`
  - Watch the logarithmic LFU counter grow, and change its growth with `lfu-log-factor`
  - Explain `lfu-decay-time`, and when LFU beats LRU
  - Read eviction statistics, and know what `maxmemory-eviction-tenacity` bounds
sources:
  - title: "Key eviction"
    url: https://redis.io/docs/latest/develop/reference/eviction/
  - title: "OBJECT FREQ"
    url: https://redis.io/docs/latest/commands/object-freq/
---

## No list, just samples

An exact LRU needs every key on a linked list, moved to the front on each access: two pointers per key and work on every read. Redis instead stores in each key's object header a 24-bit clock of its last access, and when it must evict, it:

1. samples `maxmemory-samples` random keys (5 by default) from the candidates,
2. puts the best of them, the ones idle longest, into an **eviction pool** of 16 entries kept across rounds,
3. evicts the best key in the pool, and repeats until under the cap.

The pool makes the approximation good: a key found to be idle in one round stays a candidate in the next. Raising the samples to 10 gets very close to true LRU for a little more CPU per eviction.

```console runnable
$ redis-cli CONFIG GET maxmemory-samples
1) "maxmemory-samples"
2) "5"

$ redis-cli SET idle:demo x > /dev/null; sleep 2; redis-cli OBJECT IDLETIME idle:demo
(integer) 2

$ redis-cli GET idle:demo > /dev/null; redis-cli OBJECT IDLETIME idle:demo
(integer) 0
```

`OBJECT IDLETIME` ([[keys-and-the-keyspace]]) reads that clock: seconds since the last access, reset by the `GET`. The clock's resolution is one second, which is why the previous lesson paused between steps.

## LFU counters

`allkeys-lfu` and `volatile-lfu` evict the least **frequently** used keys. A key that is read in bursts but was idle a moment ago survives under LFU, where LRU would see only the idle moment. The same 24 header bits hold, under LFU, an 8-bit **logarithmic counter** and a 16-bit time of its last decrement. `OBJECT FREQ` reads the counter; it is only available while an LFU policy is in force, so this uses a private server:

```console runnable
$ redis-cli -p 6402 SHUTDOWN NOSAVE 2> /dev/null; mkdir -p ~/lab/lfu && redis-server --port 6402 --save '' --maxmemory 64mb --maxmemory-policy allkeys-lfu --dir ~/lab/lfu --logfile ~/lab/lfu/log --daemonize yes; until redis-cli -p 6402 PING > /dev/null 2>&1; do sleep 0.1; done

$ redis-cli -p 6402 SET f:new x > /dev/null; redis-cli -p 6402 OBJECT FREQ f:new
(integer) 5

$ for n in 10 100 1000 10000 100000; do redis-cli -p 6402 SET f:$n x > /dev/null; redis-cli -p 6402 EVAL "for i = 1, tonumber(ARGV[1]) do redis.call('GET', KEYS[1]) end return 1" 1 f:$n $n > /dev/null; echo "$n reads: freq $(redis-cli -p 6402 OBJECT FREQ f:$n)"; done
10 reads: freq 6
100 reads: freq 10
1000 reads: freq 23
10000 reads: freq 46
100000 reads: freq 147
```

A new key starts at 5, so it is not evicted the instant it arrives. The counter then grows **logarithmically**: each access increments it only with a probability that falls as the counter rises, so 8 bits cover anything from a handful of reads to millions. Ten reads gave about 7, a thousand about 18, a hundred thousand about 150; a million would reach the maximum, 255. The counts vary a little from run to run, since the increments are random, and they match the table in the docs' eviction page.

`lfu-log-factor`, 10 by default, sets how fast the probability falls. Lower, and the counter rises faster and saturates at 255 sooner:

```console runnable
$ redis-cli -p 6402 CONFIG SET lfu-log-factor 1
OK

$ for n in 10 100 1000 10000; do redis-cli -p 6402 SET g:$n x > /dev/null; redis-cli -p 6402 EVAL "for i = 1, tonumber(ARGV[1]) do redis.call('GET', KEYS[1]) end return 1" 1 g:$n $n > /dev/null; echo "$n reads: freq $(redis-cli -p 6402 OBJECT FREQ g:$n)"; done
10 reads: freq 9
100 reads: freq 19
1000 reads: freq 53
10000 reads: freq 133

$ redis-cli -p 6402 CONFIG SET lfu-log-factor 10
OK
```

With factor 1, a thousand reads reached about 50 and ten thousand about 145, where factor 10 gave 18 and 59: finer distinctions among less popular keys, but the most popular ones pile up near 255 and look the same. The default suits workloads up to millions of accesses per key.

## Decay

A key popular last week but not today should lose its count, or LFU would keep yesterday's news forever. `lfu-decay-time`, in minutes, sets how often the counter is decremented when the key is idle: by default one point per idle minute, applied lazily the next time the key is accessed or sampled. A value of 0 never decays.

```console runnable
$ redis-cli -p 6402 CONFIG GET lfu-decay-time
1) "lfu-decay-time"
2) "1"
```

A key read 100,000 times, at about 150, falls back to a fresh key's level after some two and a half hours idle. LFU therefore fits caches with a stable set of popular keys, such as product pages or configuration, where a key read once in a scan should not displace them. LRU fits shifting interest, where what was read most recently is what will be read next. `redis-cli --hotkeys`, which lists the keys with the highest counters, needs an LFU policy for the same reason `OBJECT FREQ` does.

## Eviction statistics and tenacity

```console runnable
$ redis-cli -p 6402 INFO stats | grep -E '^(evicted_keys|evicted_clients|evicted_scripts|total_eviction_exceeded_time|current_eviction_exceeded_time):'
evicted_keys:0
evicted_clients:0
evicted_scripts:0
total_eviction_exceeded_time:0
current_eviction_exceeded_time:0

$ redis-cli -p 6402 CONFIG GET maxmemory-eviction-tenacity
1) "maxmemory-eviction-tenacity"
2) "10"

$ redis-cli -p 6402 SHUTDOWN NOSAVE
```

- **`evicted_keys`**: keys evicted since start. **`evicted_clients`** counts clients dropped by `maxmemory-clients`, and **`evicted_scripts`** cached Lua scripts dropped when the script cache grows too large.
- **`total_eviction_exceeded_time`**: milliseconds `used_memory` has spent above `maxmemory`. A command that needs memory evicts before running, but within a time budget; under very heavy writes the server can stay over the cap for a while, finishing the evictions in the background.
- **`maxmemory-eviction-tenacity`**, from 0 to 100, sets that budget: lower values keep each command fast and let memory overshoot more; 100 evicts until under the cap regardless of latency. The default 10 suits almost everyone.

```mistakes
- **Expecting exact LRU.** Eviction samples; raise maxmemory-samples to 10 if accuracy matters more than CPU.
- **Calling OBJECT FREQ under an LRU policy.** It is an error; frequency counters exist only under LFU.
- **Lowering lfu-log-factor too far.** Popular keys saturate at 255 and become indistinguishable.
- **Setting lfu-decay-time to 0.** Counters never fall, and once-popular keys are never evicted.
```

## Practice

```quiz
id: sl-sample
question: How does Redis choose a key to evict under allkeys-lru?
options:
  - It keeps every key on an ordered list
  - text: It samples a few keys, keeps the longest-idle ones in a 16-entry pool, and evicts the best in the pool
    correct: true
  - It evicts the oldest key exactly
  - At random
explain: maxmemory-samples sets the sample size.
```

```quiz
id: sl-freq
question: A new key under allkeys-lfu has OBJECT FREQ 5. Why not 0?
options:
  - It was read five times
  - text: New keys start at 5 so they are not evicted the moment they arrive
    correct: true
  - It is the log factor
  - It has a TTL
explain: Then the counter grows logarithmically.
```

```quiz
id: sl-log
question: Why is the LFU counter logarithmic?
options:
  - To save CPU
  - text: So 8 bits can tell apart keys read a few times from keys read millions of times
    correct: true
  - Redis cannot count
  - For replication
explain: Each access increments it with a falling probability.
```

```quiz
id: sl-decay
question: What does lfu-decay-time 1 do?
options:
  - Deletes keys after a minute
  - text: Decrements an idle key's counter by one per idle minute, applied when the key is next touched
    correct: true
  - Resets counters every minute
  - Nothing
explain: 0 disables decay.
```

```quiz
id: sl-which
question: A cache holds a stable set of very popular product pages, plus one-off pages read once by crawlers. Which policy protects the popular pages best?
options:
  - allkeys-random
  - allkeys-lru
  - text: allkeys-lfu
    correct: true
  - noeviction
explain: A crawler's single read does not displace a frequently read key.
```

```task
id: sl-lfu
title: Read a frequency counter
goal: |
  Start a private server on port 6403 that saves nothing, with its files in `/home/learner/lab/lfu2`, as a daemon, with a 32 MB cap and the policy that evicts any key by least frequent use. Create the key `popular` and read it 1,000 times, and create the key `rare` and read it once. Then save `OBJECT FREQ` of `popular` and of `rare`, one per line, to `/home/learner/lab/lfu2/freq.txt`. Leave the server running.
setup: |
  redis-cli -p 6403 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/lfu2
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "`redis-server --port 6403 --save '' --maxmemory 32mb --maxmemory-policy allkeys-lfu --dir ~/lab/lfu2 --logfile ~/lab/lfu2/log --daemonize yes`"
  - "`redis-cli -p 6403 EVAL \"for i = 1, 1000 do redis.call('GET', KEYS[1]) end return 1\" 1 popular`"
checks:
  - name: the server uses allkeys-lfu
    run: redis-cli -p 6403 CONFIG GET maxmemory-policy | tail -1
    expect: allkeys-lfu
  - name: popular counts more than rare
    run: p=$(sed -n 1p /home/learner/lab/lfu2/freq.txt); r=$(sed -n 2p /home/learner/lab/lfu2/freq.txt); [ -n "$p" ] && [ -n "$r" ] && [ "$p" -gt "$r" ] && [ "$r" -ge 5 ] && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/lfu2
  redis-server --port 6403 --save '' --maxmemory 32mb --maxmemory-policy allkeys-lfu --dir ~/lab/lfu2 --logfile ~/lab/lfu2/log --daemonize yes
  until redis-cli -p 6403 PING > /dev/null 2>&1; do sleep 0.1; done
  redis-cli -p 6403 SET popular x
  redis-cli -p 6403 EVAL "for i = 1, 1000 do redis.call('GET', KEYS[1]) end return 1" 1 popular
  redis-cli -p 6403 SET rare x
  redis-cli -p 6403 GET rare
  redis-cli -p 6403 OBJECT FREQ popular > ~/lab/lfu2/freq.txt
  redis-cli -p 6403 OBJECT FREQ rare >> ~/lab/lfu2/freq.txt
  cat ~/lab/lfu2/freq.txt
```
