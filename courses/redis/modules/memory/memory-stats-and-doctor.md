---
id: memory-stats-and-doctor
title: MEMORY STATS, DOCTOR, MALLOC-STATS and PURGE
summary: "Get the detailed memory breakdown with MEMORY STATS, ask MEMORY DOCTOR for a diagnosis in plain words, read the allocator's own report with MEMORY MALLOC-STATS, and hand unused pages back with MEMORY PURGE, on a private server where a memory peak is made and then examined."
minutes: 30
objectives:
  - Read the fields of `MEMORY STATS` and relate them to `INFO memory`
  - Create a memory peak, and read `MEMORY DOCTOR`'s diagnosis of it
  - Find jemalloc's figures in `MEMORY MALLOC-STATS`
  - Use `MEMORY PURGE`, and know what it can and cannot reclaim
sources:
  - title: "MEMORY STATS"
    url: https://redis.io/docs/latest/commands/memory-stats/
  - title: "MEMORY DOCTOR"
    url: https://redis.io/docs/latest/commands/memory-doctor/
  - title: "MEMORY MALLOC-STATS"
    url: https://redis.io/docs/latest/commands/memory-malloc-stats/
  - title: "MEMORY PURGE"
    url: https://redis.io/docs/latest/commands/memory-purge/
---

## A private server

This lesson fills and empties a server on purpose, so it uses a private one on port 6394 that saves nothing. `--enable-debug-command local` allows the `DEBUG` command from this machine, which a server started without a config file refuses:

```console runnable
$ redis-cli -p 6394 SHUTDOWN NOSAVE 2> /dev/null; mkdir -p ~/lab/mem && redis-server --port 6394 --save '' --enable-debug-command local --dir ~/lab/mem --logfile ~/lab/mem/log --daemonize yes; until redis-cli -p 6394 PING > /dev/null 2>&1; do sleep 0.1; done
```

## MEMORY STATS

`MEMORY STATS` breaks `used_memory` into its parts. Load 400,000 keys first, so there is something to see:

```console runnable
$ redis-cli -p 6394 DEBUG POPULATE 400000 item 100
OK

$ s=$(redis-cli -p 6394 MEMORY STATS); for f in peak.allocated total.allocated startup.allocated replication.backlog clients.normal aof.buffer overhead.total keys.count keys.bytes-per-key dataset.bytes dataset.percentage allocator.resident fragmentation; do printf '%-22s %s\n' $f "$(echo "$s" | grep -A1 -x "$f" | tail -1)"; done
peak.allocated         64557376
total.allocated        64557416
startup.allocated      748088
replication.backlog    0
clients.normal         0
aof.buffer             0
overhead.total         17810800
keys.count             400000
keys.bytes-per-key     116
dataset.bytes          46746616
dataset.percentage     73.25984191894531
allocator.resident     70938624
fragmentation          1.1244789361953735
```

The reply alternates names and values, with one nested entry per database (`db.0`) holding that database's hash-table overheads, which is why the loop finds each value by the line after its name instead of pairing lines blindly. The fields that matter most:

- **`total.allocated`** is `used_memory`; **`peak.allocated`** its peak.
- **`startup.allocated`**: an empty server's memory.
- **`replication.backlog`**, **`clients.normal`**, **`clients.slaves`** and **`aof.buffer`**: buffers that can grow under load, each a common cause of unexpected memory use.
- **`overhead.total`**: all of the above plus the keyspace's own structures; **`dataset.bytes`** is the rest, the data.
- **`keys.count`** and **`keys.bytes-per-key`**: here 400,000 keys at about 116 bytes each: the memory above startup, value and per-key overhead together, divided by the number of keys.
- **`fragmentation`**: resident memory over allocated, the same idea as `mem_fragmentation_ratio`.

The full reply also has the allocator's own figures, such as `allocator-fragmentation.ratio`.

## A peak, and the doctor

Delete three keys in four. The data shrinks, but the memory the process holds does not follow:

```console runnable
$ redis-cli -p 6394 EVAL "for i = 0, 399999 do if i % 4 ~= 0 then redis.call('DEL', 'item:' .. i) end end return 1" 0
(integer) 1

$ redis-cli -p 6394 INFO memory | grep -E '^(used_memory|used_memory_rss|used_memory_peak|mem_fragmentation_ratio):'
used_memory:20039760
used_memory_rss:72724480
used_memory_peak:64582040
mem_fragmentation_ratio:3.63

$ redis-cli -p 6394 MEMORY DOCTOR | fold -s -w 100 | head -8; echo
Sam, I detected a few issues in this Redis instance memory implants:

 * Peak memory: In the past this instance used more than 150% the memory that is currently using. 
The allocator is normally not able to release memory after a peak, so you can expect to see a big 
fragmentation ratio, however this is actually harmless and is only due to the memory peak, and if 
the Redis instance Resident Set Size (RSS) is currently bigger than expected, the memory will be 
used as soon as you fill the Redis instance with more data. If the memory peak was only occasional 
and you want to try to reclaim memory, please try the MEMORY PURGE command, otherwise the only 
```

Redis now uses a quarter of its peak, yet the process holds as much memory as before: freed memory sits in the allocator's pages, partly empty, partly reusable. The fragmentation ratio looks alarming, and `MEMORY DOCTOR` explains in plain words that after a peak this is expected: the space will be reused as data grows again. The doctor needs some data to work with; on a nearly empty server it declines, saying there is too little memory in use to judge.

## The allocator's own report

`MEMORY MALLOC-STATS` prints jemalloc's statistics, hundreds of lines, mostly per size class. The summary near the top is the useful part:

```console runnable
$ redis-cli -p 6394 MEMORY MALLOC-STATS | grep -m 1 -E '^Allocated:'
Allocated: 22745312, active: 67551232, metadata: 4337504 (n_thp 0), resident: 71405568, mapped: 75972608, retained: 8437760
```

- **allocated**: bytes in use by Redis, close to `used_memory`.
- **active**: bytes in pages that hold at least one allocation. Active minus allocated is fragmentation inside pages.
- **resident**: pages the process has in RAM, including empty ones the allocator has not yet returned.
- **retained**: virtual memory jemalloc kept for reuse but returned to the operating system.

## MEMORY PURGE

jemalloc returns empty pages to the operating system gradually, on its own background threads, and `MEMORY PURGE` asks it to do so now. To watch the effect without delay, read the process's resident memory straight from the kernel: `INFO`'s `used_memory_rss` is sampled periodically and can lag by a second.

```console runnable
$ pid=$(redis-cli -p 6394 INFO server | sed -n 's/^process_id:\([0-9]*\).*/\1/p'); grep VmRSS /proc/$pid/status
VmRSS:	   71356 kB

$ redis-cli -p 6394 MEMORY PURGE; grep VmRSS /proc/$pid/status
OK
VmRSS:	   71348 kB

$ redis-cli -p 6394 FLUSHALL > /dev/null; grep VmRSS /proc/$pid/status
VmRSS:	    9512 kB

$ redis-cli -p 6394 SHUTDOWN NOSAVE
```

The purge released nothing. It returns only **completely empty** pages, and after deleting three keys in four, almost every page still held some of the survivors; that kind of waste needs active defragmentation, the next lesson. `FLUSHALL` then freed everything at once, the pages became empty, and the allocator handed them back by itself, without a purge: resident memory fell to about 9 MB. `MEMORY PURGE` matters in between, when pages are empty but the background threads have not yet returned them. The private server is stopped.

```mistakes
- **Panicking at a high fragmentation ratio right after deleting data.** After a peak it is expected; check MEMORY DOCTOR and the peak.
- **Ignoring the buffer fields.** Client output buffers and the replication backlog can grow large under load.
- **Expecting MEMORY PURGE to cure fragmentation.** It frees only empty pages, which jemalloc usually returns by itself soon anyway.
- **Reading MALLOC-STATS line by line.** The summary at the top answers most questions.
```

## Practice

```quiz
id: ms-total
question: Which MEMORY STATS field equals INFO's used_memory?
options:
  - allocator.resident
  - dataset.bytes
  - text: total.allocated
    correct: true
  - peak.allocated
explain: dataset.bytes plus overhead.total make it up.
```

```quiz
id: ms-peak
question: After deleting most keys, used_memory is 4 MB and RSS is 35 MB. What does MEMORY DOCTOR say?
options:
  - The server is leaking memory
  - text: The ratio is expected after a peak, and the memory will be reused as data grows
    correct: true
  - Restart immediately
  - The keys were not deleted
explain: It suggests MEMORY PURGE for an occasional peak.
```

```quiz
id: ms-purge
question: What does MEMORY PURGE release?
options:
  - All free space
  - text: Pages that are completely empty
    correct: true
  - Expired keys
  - Client buffers
explain: Partly used pages need active defragmentation.
```

```quiz
id: ms-active
question: In MALLOC-STATS, what does active minus allocated measure?
options:
  - Memory returned to the OS
  - text: Free space inside pages that still hold allocations
    correct: true
  - Metadata
  - Swap
explain: Fragmentation within pages.
```

```task
id: ms-perkey
title: Bytes per key
goal: |
  Start a private server on port 6395 that saves nothing and allows `DEBUG` from local connections, with its files in `/home/learner/lab/mem2`, as a daemon. Load 50,000 test keys with 200-byte values into it with `DEBUG POPULATE`, and save its `keys.bytes-per-key` figure from `MEMORY STATS` to `/home/learner/lab/mem2/perkey.txt`. Leave the server running.
setup: |
  redis-cli -p 6395 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/mem2
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "Start it with `--enable-debug-command local`, then `redis-cli -p 6395 DEBUG POPULATE 50000 k 200`."
  - "`redis-cli -p 6395 MEMORY STATS | grep -A1 -x keys.bytes-per-key | tail -1 > ~/lab/mem2/perkey.txt`"
checks:
  - name: the server holds the keys
    run: redis-cli -p 6395 DBSIZE
    expect: "50000"
  - name: the figure matches the server, within a few bytes
    run: v=$(cat /home/learner/lab/mem2/perkey.txt); now=$(redis-cli -p 6395 MEMORY STATS | grep -A1 -x keys.bytes-per-key | tail -1); [ -n "$v" ] && [ "$v" -gt 0 ] && [ $((v - now)) -le 5 ] && [ $((now - v)) -le 5 ] && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/mem2
  redis-server --port 6395 --save '' --enable-debug-command local --dir ~/lab/mem2 --logfile ~/lab/mem2/log --daemonize yes
  until redis-cli -p 6395 PING > /dev/null 2>&1; do sleep 0.1; done
  redis-cli -p 6395 DEBUG POPULATE 50000 k 200
  redis-cli -p 6395 MEMORY STATS | grep -A1 -x keys.bytes-per-key | tail -1 > ~/lab/mem2/perkey.txt
  cat ~/lab/mem2/perkey.txt
```
