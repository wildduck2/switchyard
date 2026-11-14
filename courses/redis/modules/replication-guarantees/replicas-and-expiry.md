---
id: replicas-and-expiry
title: Expiry and eviction on replicas
summary: "See a replica hold an expired key it may not delete, answering as if it were gone until the primary's DEL arrives. Watch the primary's evictions arrive as deletes, then let a replica evict on its own with replica-ignore-maxmemory no, and repair the copy it broke with a full resync."
minutes: 35
objectives:
  - Explain why a replica never expires a key itself, and what reads on it answer for a key past its TTL
  - Show that the primary's evictions reach replicas as deletes
  - Explain replica-ignore-maxmemory, and what a replica that evicts on its own does to the copy
  - Force a full resync to repair a replica whose data differs from its primary's
sources:
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "Key eviction"
    url: https://redis.io/docs/latest/develop/reference/eviction/
  - title: "CLIENT PAUSE"
    url: https://redis.io/docs/latest/commands/client-pause/
---

## Deletes come from the primary

A replica is meant to be an exact copy of its primary, and the primary's stream of writes is the only thing that changes it. Two things delete keys without a client asking: **expiry**, when a key's TTL runs out, and **eviction**, when the server is over `maxmemory`. If each replica did those on its own, with its own clock and its own memory, the copies would drift apart. So a replica does neither. The primary expires and evicts, and sends a `DEL` (or `UNLINK`) down the stream for each key, which the replicas apply like any other write.

## A key past its TTL on a replica

Normally the primary's `DEL` reaches the replica within milliseconds of the key expiring, so the gap is hard to see. `CLIENT PAUSE ... WRITE` widens it: for the given number of milliseconds the primary holds every write, and it also stops expiring and evicting keys. Two private servers keep the lab data out of the counts:

```console runnable
$ rlab server 6390; rlab server 6391 --replicaof 127.0.0.1 6390; i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
server 6390
server 6391

$ redis-cli -p 6390 SET session:1 alice PX 300
OK

$ redis-cli -p 6390 CLIENT PAUSE 3000 WRITE
OK
```

The key lives 300 ms, and the primary may not delete it for 3 seconds. Half a second later it has expired, and the replica holds it:

```console runnable
$ sleep 0.5; redis-cli -p 6391 GET session:1
(nil)

$ redis-cli -p 6391 EXISTS session:1
(integer) 0

$ redis-cli -p 6391 TTL session:1
(integer) -2

$ redis-cli -p 6391 KEYS 'session:*'
(empty array)

$ redis-cli -p 6391 DBSIZE
(integer) 1

$ redis-cli -p 6391 INFO keyspace | grep '^db0:'
db0:keys=1,expires=1,avg_ttl=0,subexpiry=0
```

Every read answers as if `session:1` were gone: `GET` gives nil, `EXISTS` 0, `TTL` -2 (no such key), and `KEYS` skips it. Since Redis 3.2, a replica checks a key's TTL against its own clock on every read and hides an expired key, a **logical expiry**. But the key is still there, counted by `DBSIZE` and by `INFO keyspace`: the replica may not delete it. The primary answers the same way while it is paused:

```console runnable
$ redis-cli -p 6390 GET session:1
(nil)

$ redis-cli -p 6390 DBSIZE
(integer) 1
```

When the pause ends, the primary expires the key and sends the delete:

```console runnable
$ i=0; until [ "$(redis-cli -p 6391 DBSIZE)" = 0 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 DBSIZE
(integer) 0

$ redis-cli -p 6390 INFO stats | grep -E '^expired_keys:'
expired_keys:1

$ redis-cli -p 6391 INFO stats | grep -E '^expired_keys:'
expired_keys:0
```

The primary counts one expired key, the replica none: it only applied a delete.

What this means in practice:

- **Reads on replicas are right about TTLs**, as long as the replica's clock agrees with the primary's. A replica whose clock runs ahead hides keys a little early.
- **Counts on replicas can be high.** `DBSIZE` and `INFO keyspace` on a replica include keys waiting for their delete. When the primary falls behind on expiring, they wait longer.
- **A writable replica is the exception.** Keys written on the replica itself, with `replica-read-only no`, are not the primary's to delete, so since Redis 4.0 the replica expires those itself:

```console runnable
$ redis-cli -p 6391 CONFIG SET replica-read-only no
OK

$ redis-cli -p 6391 SET local:tmp x PX 200
OK

$ sleep 0.5; redis-cli -p 6391 INFO stats | grep -E '^expired_keys:'
expired_keys:1

$ redis-cli -p 6391 CONFIG SET replica-read-only yes
OK
```

## Evictions arrive as deletes

Fill the primary with 3,000 keys of about 200 bytes each:

```console runnable
$ seq 1 3000 | awk '{ printf "SET item:%d %0200d\n", $1, $1 }' | redis-cli -p 6390 > /dev/null

$ i=0; until [ "$(redis-cli -p 6391 DBSIZE)" = 3000 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 DBSIZE
(integer) 3000
```

Now give the primary a `maxmemory` half a megabyte below what it uses, and a policy that evicts any key. The `awk` reads `used_memory` from `INFO memory`; `+ 0` turns the field into a number and drops the line's `\r`:

```console runnable
$ used=$(redis-cli -p 6390 INFO memory | awk -F: '/^used_memory:/ { print $2 + 0 }'); redis-cli -p 6390 CONFIG SET maxmemory $((used - 500000))
OK

$ redis-cli -p 6390 CONFIG SET maxmemory-policy allkeys-random
OK

$ redis-cli -p 6390 SET trigger 1
OK
```

A server evicts when it runs a command and finds itself over the limit, so the `SET` set it off. Compare the two:

```console runnable
$ i=0; until [ "$(redis-cli -p 6391 DBSIZE)" = "$(redis-cli -p 6390 DBSIZE)" ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6390 DBSIZE; redis-cli -p 6391 DBSIZE
(integer) 812
(integer) 812

$ redis-cli -p 6390 INFO stats | grep -E '^evicted_keys:'
evicted_keys:2189

$ redis-cli -p 6391 INFO stats | grep -E '^evicted_keys:'
evicted_keys:0
```

The primary evicted 2,189 keys, the replica none, and both hold the same 812: each eviction reached the replica as a delete. Lift the primary's limit again:

```console runnable
$ redis-cli -p 6390 CONFIG SET maxmemory 0
OK
```

## replica-ignore-maxmemory

A replica can have a `maxmemory` of its own; it usually does when it was built from the same configuration file as its primary, or was a primary once. By default it **ignores** it while it is a replica: `replica-ignore-maxmemory yes`, since Redis 5. Give the replica a limit below what it uses:

```console runnable
$ used=$(redis-cli -p 6391 INFO memory | awk -F: '/^used_memory:/ { print $2 + 0 }'); redis-cli -p 6391 CONFIG SET maxmemory $((used - 100000))
OK

$ redis-cli -p 6391 CONFIG SET maxmemory-policy allkeys-random
OK

$ redis-cli -p 6390 SET trigger 2
OK

$ sleep 0.3; redis-cli -p 6391 DBSIZE; redis-cli -p 6391 INFO memory | grep -E '^(used_memory|maxmemory):'
(integer) 813
used_memory:2731008
maxmemory:2632440
```

The replica uses 2,731,008 bytes against a limit of 2,632,440, and keeps all 813 keys, waiting, as with expiry, for the primary's deletes. That is the safe default, and it has a cost the config file spells out: a replica can use **more** memory than its `maxmemory`, and some of its buffers can grow larger than the primary's. Give replicas enough memory to never run out before the primary reaches its own limit, and watch their `used_memory`.

Turn the default off, and the replica evicts on its own:

```console runnable
$ redis-cli -p 6391 CONFIG SET replica-ignore-maxmemory no
OK

$ redis-cli -p 6390 SET trigger 3
OK

$ sleep 0.3; redis-cli -p 6390 DBSIZE; redis-cli -p 6391 DBSIZE
(integer) 813
(integer) 347
```

Now the copy is wrong: the replica evicted until it was under its limit, down to 347 keys, and dropped 466 the primary still has, and a read on the replica misses keys that exist. Nothing will bring them back on its own, since the primary never sends a key again unless it is written again. The config file suggests `no` only for a writable replica or one meant to have a different memory setting, and only when you are sure every write the replica gets is idempotent.

## Repairing the copy

Set the default back first. A dropped connection doesn't help: the replica resumes with a partial resync, which sends only new writes:

```console runnable
$ redis-cli -p 6391 CONFIG SET replica-ignore-maxmemory yes
OK

$ redis-cli -p 6391 CLIENT KILL TYPE master; i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 DBSIZE
(integer) 1
(integer) 347
```

Still 347. To get a full copy, the replica has to ask with a history the primary doesn't know. `REPLICAOF NO ONE` gives it a new replication ID of its own, so when it follows 6390 again its request names that ID, the primary refuses a partial resync, and sends everything:

```console runnable
$ redis-cli -p 6391 REPLICAOF NO ONE; redis-cli -p 6391 REPLICAOF 127.0.0.1 6390
OK
OK

$ i=0; until [ "$(redis-cli -p 6391 DBSIZE)" = "$(redis-cli -p 6390 DBSIZE)" ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6390 DBSIZE; redis-cli -p 6391 DBSIZE
(integer) 813
(integer) 813

$ grep -E 'Partial resynchronization not accepted|Full resync requested' /var/lib/rlab/6390/log | tail -2 | cut -d ' ' -f 1,5- | cut -c 1-150
30323:M 20:40:59.178 * Partial resynchronization not accepted: Replication ID mismatch (Replica asked for '116f45861bbf30e2e6a2fe3a8a8d5b2dee2d72bc', 
30323:M 20:40:59.178 * Full resync requested by replica 127.0.0.1:6391 (rdb-channel)
```

The full sync flushed the replica and loaded the primary's data, all 813 keys, and the copy is exact again. With `replica-ignore-maxmemory yes`, the replica keeps it so, whatever its own `maxmemory` says.

When a replica is promoted, it is no longer a replica: from then on it applies its own `maxmemory` and evicts, as any primary does.

```console runnable
$ rlab stop
```

## Practice

```quiz
id: re-who
question: A key with a TTL is replicated. Which server deletes it when the TTL runs out?
options:
  - Each server, on its own clock
  - text: The primary. It sends a delete down the stream, and replicas apply it
    correct: true
  - The replica that is read first
  - Nobody. Expired keys stay until a client deletes them
explain: Replicas never expire the primary's keys themselves, so the copies cannot drift.
```

```quiz
id: re-read
question: A replica still holds a key whose TTL has passed, because the primary's delete hasn't arrived. What does `GET` on the replica answer?
options:
  - The value
  - text: Nil. The replica hides keys that have expired by its clock
    correct: true
  - An error saying the key is waiting for deletion
  - The value, with a warning
explain: Since Redis 3.2, replicas apply logical expiry on reads.
```

```quiz
id: re-dbsize
question: In the same situation, does `DBSIZE` on the replica count the key?
options:
  - text: Yes, it is still there until the delete arrives
    correct: true
  - No, DBSIZE skips expired keys
  - Only if the key was read
  - Only on a writable replica
explain: Reads hide it, but the key still exists. Counts on replicas can include keys waiting to be deleted.
```

```quiz
id: re-pause
question: Why does `CLIENT PAUSE 3000 WRITE` on the primary keep an expired key on its replicas?
options:
  - It pauses the replicas too
  - text: A write pause also stops the primary from expiring and evicting keys, so no deletes are sent
    correct: true
  - It stops the replicas from reading their clocks
  - It doesn't. The replicas expire it themselves
explain: Expiring a key is a write, so a write pause holds it back.
```

```quiz
id: re-evict
question: The primary evicts 1,000 keys to stay under maxmemory. What happens on its replicas?
options:
  - They evict their own choice of 1,000 keys
  - Nothing. They keep all the keys
  - text: The primary sends a delete for each evicted key, and they apply them
    correct: true
  - They take a full sync
explain: Evictions replicate like any other delete, so replicas hold the same keys.
```

```quiz
id: re-ignore
question: "A replica has `maxmemory 2gb` and `replica-ignore-maxmemory yes`, and uses 2.5 GB. What does it do?"
options:
  - text: Keeps every key. It leaves eviction to the primary
    correct: true
  - Evicts down to 2 GB
  - Refuses the primary's writes
  - Disconnects from its primary
explain: Make sure replicas have enough memory to hold a full copy.
```

```quiz
id: re-repair
question: A replica lost keys to its own eviction. Which of these makes it an exact copy again?
options:
  - "`CLIENT KILL TYPE master` on the replica"
  - Setting `replica-ignore-maxmemory yes`, on its own
  - text: "`REPLICAOF NO ONE` then `REPLICAOF` back to the primary, which forces a full sync"
    correct: true
  - Waiting for the next partial resync
explain: A partial resync sends only new writes. Only a full sync sends the keys the replica dropped.
```

```task
id: re-task
title: A replica that keeps everything
goal: |
  The private server on 6393 replicates the one on 6392, and has a `maxmemory` of 2mb with the policy `allkeys-random`. Make sure 6393 stays an exact copy of 6392 however much data 6392 gets. Keep 6393's maxmemory as it is.
setup: |
  kill -CONT $(cat /var/lib/rlab/*/pid 2>/dev/null) 2>/dev/null
  rlab stop > /dev/null 2>&1
  rlab server 6392 > /dev/null
  rlab server 6393 --replicaof 127.0.0.1 6392 --maxmemory 2mb --maxmemory-policy allkeys-random --replica-ignore-maxmemory no > /dev/null
  i=0; until redis-cli -p 6393 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "A replica evicts on its own only when one setting says so. `CONFIG GET replica-*` on 6393 lists it."
  - "`redis-cli -p 6393 CONFIG SET replica-ignore-maxmemory yes`"
checks:
  - name: 6393 leaves eviction to its primary
    run: redis-cli -p 6393 CONFIG GET replica-ignore-maxmemory
    expect: |
      replica-ignore-maxmemory
      yes
  - name: 6393 keeps its maxmemory
    run: redis-cli -p 6393 CONFIG GET maxmemory
    expect: |
      maxmemory
      2097152
  - name: after 3,000 writes on 6392, 6393 holds the same number of keys
    run: seq 1 3000 | awk '{ printf "SET item:%d %0200d\n", $1, $1 }' | redis-cli -p 6392 > /dev/null; i=0; until [ "$(redis-cli -p 6393 DBSIZE)" = "$(redis-cli -p 6392 DBSIZE)" ] || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done; [ $i -lt 50 ] && echo same
    expect: same
solution: |
  redis-cli -p 6393 CONFIG SET replica-ignore-maxmemory yes
```
