---
id: eviction-policies
title: maxmemory and the eviction policies
summary: "Cap a server's memory with maxmemory and choose what happens at the cap: refuse writes with noeviction, or evict keys by recency, frequency, last modification, randomness or nearest expiry, among all keys or only those with a TTL. Run a hot set of keys through LRU, random and the new LRM policies on a small private server and count what survives."
minutes: 40
objectives:
  - Set `maxmemory`, and see `noeviction` refuse writes with an `OOM` error
  - 'Name every policy: the `allkeys-` and `volatile-` families with `lru`, `lfu`, `lrm` and `random`, plus `volatile-ttl` and `noeviction`'
  - Show LRU keeping a hot set that random eviction loses
  - Show LRM evicting keys that are read but never written
  - See `volatile-` policies fail when no key has a TTL, and read `evicted_keys`
sources:
  - title: "Key eviction"
    url: https://redis.io/docs/latest/develop/reference/eviction/
---

## A server with a cap

`maxmemory` caps `used_memory` ([[memory]]). What happens at the cap is the **eviction policy**. This lesson runs a private server on port 6400 with a cap of 4 MB, so the cap is reached in seconds:

```console runnable
$ redis-cli -p 6400 SHUTDOWN NOSAVE 2> /dev/null; mkdir -p ~/lab/evict && redis-server --port 6400 --save '' --maxmemory 4mb --dir ~/lab/evict --logfile ~/lab/evict/log --daemonize yes; until redis-cli -p 6400 PING > /dev/null 2>&1; do sleep 0.1; done

$ redis-cli -p 6400 CONFIG GET maxmemory maxmemory-policy
1) "maxmemory-policy"
2) "noeviction"
3) "maxmemory"
4) "4194304"

$ cat > ~/lab/evict/fill.sh <<'EOF'
# fill.sh PREFIX FROM TO [TTL]: SET PREFIX<n> to 1000 bytes for n = FROM..TO, one command each, through --pipe
v=$(head -c 1000 /dev/zero | tr '\0' x)
seq $2 $3 | awk -v p="$1" -v v="$v" -v ttl="$4" '{ k = p $1
  if (ttl == "") printf "*3\r\n$3\r\nSET\r\n$%d\r\n%s\r\n$%d\r\n%s\r\n", length(k), k, length(v), v
  else printf "*5\r\n$3\r\nSET\r\n$%d\r\n%s\r\n$%d\r\n%s\r\n$2\r\nEX\r\n$%d\r\n%s\r\n", length(k), k, length(v), v, length(ttl), ttl }' | redis-cli -p 6400 --pipe 2> /dev/null | tail -1
EOF
```

`fill.sh` writes keys of 1,000 bytes as separate `SET` commands sent through `redis-cli --pipe` ([[pipelining]]), so the server handles each one as it would from any client, evicting before each if it must. `--pipe` prints each error reply on stderr, silenced here, and a summary on stdout. A script would not do: Redis checks memory once when a script starts, not before each write inside it.

## noeviction

The default policy evicts nothing. Once the cap is reached, commands that need more memory are refused, while reads and deletes still work:

```console runnable
$ sh ~/lab/evict/fill.sh fill: 1 10000
errors: 6908, replies: 10000

$ redis-cli -p 6400 DBSIZE
(integer) 3092

$ redis-cli -p 6400 GET fill:1 | wc -c
1001

$ redis-cli -p 6400 SET one-more x
(error) OOM command not allowed when used memory > 'maxmemory'.
```

About 3,000 writes succeeded; the rest were refused with `OOM` errors, one per command. That is the right policy when Redis holds data that must not silently disappear, such as a queue or the only copy of something: the application gets an error it can handle instead.

## The policies

When Redis is a cache, evicting is better than refusing. A policy has two parts: **which keys** are candidates, and **how** to pick among them.

| Policy | Candidates | Picks the key |
|---|---|---|
| `allkeys-lru` | all keys | least recently used, read or written |
| `allkeys-lfu` | all keys | least frequently used |
| `allkeys-lrm` | all keys | least recently modified, written (8.6) |
| `allkeys-random` | all keys | at random |
| `volatile-lru` | keys with a TTL | least recently used |
| `volatile-lfu` | keys with a TTL | least frequently used |
| `volatile-lrm` | keys with a TTL | least recently modified (8.6) |
| `volatile-random` | keys with a TTL | at random |
| `volatile-ttl` | keys with a TTL | nearest to expiring |
| `noeviction` | none | refuses writes instead |

The `volatile-` policies let one server hold both cache entries, given TTLs, and data that must stay, given none. With no candidates left they behave like `noeviction`. Eviction runs on the command that needs memory: before executing it, Redis frees keys until it is under the cap again.

## LRU keeps the hot keys

A test: write 2,000 old keys and 200 hot keys, read the hot keys after a pause so they are recently used, then write 1,500 new keys, more than the cap has room for, and count the survivors. About 3,000 keys fit, so roughly 700 must go. LRU's clock ticks once a second, which is why the pauses are needed:

```console runnable
$ cat > ~/lab/evict/run.sh <<'EOF'
p=6400
redis-cli -p $p FLUSHALL > /dev/null
redis-cli -p $p CONFIG SET maxmemory-policy $1 > /dev/null
sh ~/lab/evict/fill.sh old: 1 2000 > /dev/null
sh ~/lab/evict/fill.sh hot: 1 200 > /dev/null
sleep 2
redis-cli -p $p EVAL "for i = 1, 200 do redis.call('GET', 'hot:' .. i) end return 1" 0 > /dev/null
sleep 1
before=$(redis-cli -p $p INFO stats | sed -n 's/^evicted_keys:\([0-9]*\).*/\1/p')
sh ~/lab/evict/fill.sh new: 1 1500 > /dev/null
after=$(redis-cli -p $p INFO stats | sed -n 's/^evicted_keys:\([0-9]*\).*/\1/p')
count() { redis-cli -p $p EVAL "return #redis.call('KEYS', ARGV[1])" 0 "$1"; }
echo "$1: evicted $((after - before)), hot $(count 'hot:*')/200, old $(count 'old:*')/2000, new $(count 'new:*')/1500"
EOF

$ for policy in allkeys-lru allkeys-random; do sh ~/lab/evict/run.sh $policy; done
allkeys-lru: evicted 765, hot 200/200, old 1200/2000, new 1500/1500
allkeys-random: evicted 902, hot 150/200, old 1412/2000, new 1232/1500
```

Both policies evicted several hundred keys to make room. LRU kept all 200 hot keys and evicted old ones that nobody had touched; random eviction lost some of the hot keys too, the same share as everything else. For a cache, where recently read entries are the ones likely to be read again, LRU's choice is the point. `KEYS` is fine on this tiny private server; on a real one it would block.

## LRM: read does not count

`allkeys-lrm` and `volatile-lrm`, new in 8.6, look at when a key was last **modified**. Reads do not refresh it. That suits data that is read often but should be refreshed from its source regularly: a key that has not been rewritten in a long time is the stale one, however popular. Same test:

```console runnable
$ sh ~/lab/evict/run.sh allkeys-lrm
allkeys-lrm: evicted 973, hot 119/200, old 1107/2000, new 1500/1500
```

The hot keys were read after the pause but written before it, at the same time as the old keys, so to LRM they were as old as the rest, and many went with them. Under LRU, the reads saved every one.

## volatile policies need TTLs

```console runnable
$ redis-cli -p 6400 FLUSHALL > /dev/null; redis-cli -p 6400 CONFIG SET maxmemory-policy volatile-lru
OK

$ sh ~/lab/evict/fill.sh fill: 1 10000
errors: 7271, replies: 10000

$ redis-cli -p 6400 FLUSHALL > /dev/null; sh ~/lab/evict/fill.sh fill: 1 10000 3600
errors: 0, replies: 10000

$ redis-cli -p 6400 INFO stats | grep -E '^evicted_keys:'
evicted_keys:10136

$ redis-cli -p 6400 SHUTDOWN NOSAVE
```

With no TTLs, `volatile-lru` had no candidates and refused writes like `noeviction`. With a TTL on every key, it evicted freely, and all 10,000 writes succeeded. `evicted_keys` counts every eviction since the server started, here including the earlier runs; a cache that evicts steadily is working as designed, but a jump means the cap is too small for the working set.

Two more settings belong here. A replica ignores its own `maxmemory` by default and lets the primary's evictions replicate to it, so the copies stay identical. And `maxmemory-clients` can cap the memory all client connections' buffers use together, evicting the clients with the biggest buffers rather than keys.

```mistakes
- **No maxmemory on a cache.** Redis grows until the machine runs out of memory or the OOM killer stops it.
- **A volatile- policy with keys that have no TTL.** They are never evicted, and writes fail once the TTL keys are gone.
- **allkeys- policies on a server that also holds data that must stay.** It can be evicted like any cache entry; separate the two, or use volatile- with TTLs on the cache keys only.
- **Expecting LRM to protect read-hot keys.** Only writes refresh it.
```

## Practice

```quiz
id: ev-noevict
question: Under noeviction, what happens to a SET once memory is over maxmemory?
options:
  - The oldest key is removed
  - text: It fails with an OOM error
    correct: true
  - It waits
  - It is written to disk
explain: Reads and deletes still work.
```

```quiz
id: ev-volatile
question: Policy volatile-lru, and no key has a TTL. What happens at the cap?
options:
  - Any key is evicted by LRU
  - text: Nothing can be evicted, so writes fail with OOM
    correct: true
  - Random keys are evicted
  - The server restarts
explain: volatile- policies only consider keys with a TTL.
```

```quiz
id: ev-lrm
question: How does allkeys-lrm differ from allkeys-lru?
options:
  - It ignores TTLs
  - text: Only writes refresh a key's age, so keys read often but not rewritten are evicted
    correct: true
  - It evicts the newest keys
  - It is random
explain: Least recently modified, new in 8.6.
```

```quiz
id: ev-random
question: Why did allkeys-random lose about half of the hot keys?
options:
  - They were larger
  - text: It ignores use, so hot keys are as likely to go as any other
    correct: true
  - They had TTLs
  - Random prefers recent keys
explain: LRU kept all of them.
```

```task
id: ev-cache
title: Configure a cache
goal: |
  Start a private server on port 6401 that saves nothing, with its files in `/home/learner/lab/cache`, as a daemon, capped at 8 MB and evicting any key by least recent use. Then write 20,000 keys of 1,000 bytes to it; all the writes must succeed. Leave it running.
setup: |
  redis-cli -p 6401 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/cache
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "`redis-server --port 6401 --save '' --maxmemory 8mb --maxmemory-policy allkeys-lru --dir ~/lab/cache --logfile ~/lab/cache/log --daemonize yes`"
  - "Send the writes as separate commands, so each can evict, as `fill.sh` in the lesson does with `redis-cli --pipe`; a single script would check memory only once."
checks:
  - name: capped at 8 MB with LRU
    run: redis-cli -p 6401 CONFIG GET maxmemory | tail -1; redis-cli -p 6401 CONFIG GET maxmemory-policy | tail -1
    expect: |
      8388608
      allkeys-lru
  - name: keys were evicted to make room
    run: e=$(redis-cli -p 6401 INFO stats | sed -n 's/^evicted_keys:\([0-9]*\).*/\1/p'); [ "$e" -gt 0 ] && echo evicting
    expect: evicting
  - name: the newest key is there
    run: redis-cli -p 6401 EXISTS k:20000
    expect: "1"
solution: |
  mkdir -p ~/lab/cache
  redis-server --port 6401 --save '' --maxmemory 8mb --maxmemory-policy allkeys-lru --dir ~/lab/cache --logfile ~/lab/cache/log --daemonize yes
  until redis-cli -p 6401 PING > /dev/null 2>&1; do sleep 0.1; done
  v=$(head -c 1000 /dev/zero | tr '\0' x); seq 1 20000 | awk -v v="$v" '{ k = "k:" $1; printf "*3\r\n$3\r\nSET\r\n$%d\r\n%s\r\n$%d\r\n%s\r\n", length(k), k, length(v), v }' | redis-cli -p 6401 --pipe 2> /dev/null | tail -1
```
