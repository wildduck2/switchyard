---
id: fragmentation-and-defrag
title: Fragmentation and active defragmentation
summary: "Create real fragmentation on a private server, by writing values of mixed sizes and deleting most of them, and see it in allocator_frag_ratio. Turn on active defragmentation and watch the server move live values into fewer pages while serving clients, then tune its thresholds and CPU budget, and apply the docs' memory optimisation advice."
minutes: 35
objectives:
  - Tell external fragmentation from a peak, using `allocator_frag_ratio` and `allocator_frag_bytes`
  - Create fragmentation with mixed sizes and deletions
  - Turn on `activedefrag`, and read its effect in `INFO memory` and `INFO stats`
  - Tune `active-defrag-ignore-bytes`, the thresholds and the CPU cycles
  - Apply the memory optimisation guide's advice
sources:
  - title: "Memory optimization"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/memory-optimization/
---

## Fragmentation

The allocator hands out memory in size classes, carved from pages. Values of many sizes, created and deleted over time, leave pages that are mostly empty but hold one or two live values; the free space in them can only be reused for values of the same size class. That is **external fragmentation**: the process holds much more memory than the data needs, and, unlike after a simple peak, it does not go away when data grows again in different sizes.

`INFO memory` separates it from other causes:

- **`allocator_frag_ratio`** and **`allocator_frag_bytes`**: active pages over allocated bytes, the space wasted inside pages that hold data. This is the figure active defragmentation can reduce.
- **`mem_fragmentation_ratio`**: RSS over `used_memory`, which also counts empty pages not yet returned and the process's own code, so it is high on a nearly empty server too.

## Making some

A private server on port 6394, saving nothing. Write 400,000 values of seven different sizes, then delete three in four, so every size class keeps a scattering of survivors:

```console runnable
$ redis-cli -p 6394 SHUTDOWN NOSAVE 2> /dev/null; mkdir -p ~/lab/frag && redis-server --port 6394 --save '' --dir ~/lab/frag --logfile ~/lab/frag/log --daemonize yes; until redis-cli -p 6394 PING > /dev/null 2>&1; do sleep 0.1; done

$ mem() { redis-cli -p 6394 INFO memory | grep -E '^(used_memory|used_memory_rss|allocator_frag_ratio|allocator_frag_bytes):' | tr '\r\n' '  '; echo; }

$ redis-cli -p 6394 EVAL "for i = 1, 400000 do redis.call('SET', 'k:' .. i, string.rep('x', 20 + (i % 7) * 40)) end return 1" 0 > /dev/null; mem
used_memory:84649456  used_memory_rss:92770304  allocator_frag_ratio:1.00  allocator_frag_bytes:237272  

$ redis-cli -p 6394 EVAL "for i = 1, 400000 do if i % 4 ~= 0 then redis.call('DEL', 'k:' .. i) end end return 1" 0 > /dev/null; mem
used_memory:24477064  used_memory_rss:93032448  allocator_frag_ratio:3.27  allocator_frag_bytes:57737200  
```

`mem` is a small shell function that prints the four fields on one line. Before the deletions, fragmentation was negligible, a ratio of 1.00. After them, the data is about 24 MB, but the pages holding it span about 85 MB: a ratio over 3, with more than 50 MB wasted inside pages that still hold live values. `MEMORY PURGE` cannot touch it, because none of those pages is empty.

## Active defragmentation

With `activedefrag` on, the server scans the keyspace in small steps from `serverCron` and moves values that sit in sparse pages into fresh, dense ones, updating the pointers to them, so the sparse pages empty and can be released. It does this while serving clients, within a CPU budget. It starts only past both thresholds, `active-defrag-ignore-bytes` of waste (100 MB by default) and `active-defrag-threshold-lower` percent (10%), so for this small server the first threshold is lowered:

```console runnable
$ redis-cli -p 6394 CONFIG SET activedefrag yes active-defrag-ignore-bytes 1mb
OK

$ i=0; until [ "$(redis-cli -p 6394 INFO memory | sed -n 's/^active_defrag_running:\([0-9]*\).*/\1/p')" = 0 ] && [ $i -gt 10 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; mem
used_memory:24506544  used_memory_rss:35520512  allocator_frag_ratio:1.11  allocator_frag_bytes:2694432  

$ redis-cli -p 6394 INFO stats | grep -E '^(active_defrag_hits|active_defrag_misses|total_active_defrag_time):'
active_defrag_hits:174356
active_defrag_misses:784522
total_active_defrag_time:31684

$ redis-cli -p 6394 DBSIZE
(integer) 100000

$ redis-cli -p 6394 SHUTDOWN NOSAVE
```

The wait loop polls `active_defrag_running` in `INFO memory` until the run ends. The fragmentation ratio fell from over 3 to about 1.1, and RSS from about 93 MB to under 40 MB, with all 100,000 surviving keys intact. `active_defrag_hits` counts values moved; misses are values checked and found already in a good place. `total_active_defrag_time` is how long, in milliseconds, fragmentation stayed over the threshold while the defragmenter worked, in small slices between clients' commands.

## Tuning it

| Setting | Default | Meaning |
|---|---|---|
| `activedefrag` | no | Turn it on |
| `active-defrag-ignore-bytes` | 100mb | Do nothing below this much waste |
| `active-defrag-threshold-lower` | 10 | Start above this fragmentation percentage |
| `active-defrag-threshold-upper` | 100 | At this percentage, work at the maximum effort |
| `active-defrag-cycle-min` / `-max` | 1 / 25 | Percent of CPU time to spend, between the thresholds |
| `active-defrag-max-scan-fields` | 1000 | Fields of a big collection handled per step |

On a large production server the defaults are sensible: it starts only for real waste and costs at most a quarter of a CPU at full effort. Active defragmentation needs Redis built with its bundled jemalloc, as the official packages are; `mem_allocator` in `INFO memory` shows it.

## Using less memory in the first place

The docs' memory optimisation guide, in short:

- **Keep collections in their compact encodings**: small hashes, sets and sorted sets are listpacks, many times smaller than hash tables, as the first lesson measured. Bucket millions of tiny values into small hashes rather than separate keys.
- **Use short field names in hashes** when there are millions of them; every field name is stored with every hash.
- **Use integers where you can**: small integers are shared objects, and integer-only sets are compact intsets.
- **Set `maxmemory`** with headroom below the machine's RAM, for fragmentation, buffers, and the copy-on-write of a fork during persistence. The next module covers what happens when the limit is reached.

```mistakes
- **Turning on activedefrag and expecting instant results.** It works in small slices; watch active_defrag_running.
- **Reading mem_fragmentation_ratio on a tiny server.** Fixed overheads dominate; allocator_frag_ratio is the figure for wasted pages.
- **Setting maxmemory to the machine's RAM.** Fragmentation, buffers and fork copy-on-write need room.
- **Running active defrag with a non-jemalloc build.** It is not available there.
```

## Practice

```quiz
id: fd-which
question: Which figure shows waste inside pages that still hold data?
options:
  - used_memory
  - text: allocator_frag_ratio
    correct: true
  - used_memory_peak
  - keys.count
explain: mem_fragmentation_ratio also counts empty pages and fixed overhead.
```

```quiz
id: fd-why
question: Why could MEMORY PURGE not reclaim the fragmentation in this lesson?
options:
  - It was disabled
  - text: None of the wasted pages was empty; each still held some live values
    correct: true
  - The server had no jemalloc
  - The keys had TTLs
explain: Only active defragmentation moves live values.
```

```quiz
id: fd-how
question: What does active defragmentation do?
options:
  - Restarts the server
  - text: Moves live values from sparse pages into dense ones, so sparse pages can be released
    correct: true
  - Deletes old keys
  - Compresses values
explain: In small slices, while serving clients.
```

```quiz
id: fd-start
question: Active defrag is on, with 30 MB of waste and the default settings. Does it start?
options:
  - Yes
  - text: No; active-defrag-ignore-bytes is 100 MB by default
    correct: true
  - Only after a restart
  - Only at night
explain: Both thresholds must be passed.
```

```task
id: fd-config
title: Defrag settings for a small server
goal: |
  Start a private server on port 6396 that saves nothing, with its files in `/home/learner/lab/frag2`, as a daemon. Turn on active defragmentation on it, starting at 5 MB of waste and 20 percent fragmentation, and using at most 10 percent of CPU. Leave it running.
setup: |
  redis-cli -p 6396 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/frag2
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "`redis-cli -p 6396 CONFIG SET activedefrag yes active-defrag-ignore-bytes 5mb active-defrag-threshold-lower 20 active-defrag-cycle-max 10`"
checks:
  - name: the settings are in place
    run: for k in activedefrag active-defrag-ignore-bytes active-defrag-threshold-lower active-defrag-cycle-max; do redis-cli -p 6396 CONFIG GET $k | tail -1; done
    expect: |
      yes
      5242880
      20
      10
solution: |
  mkdir -p ~/lab/frag2
  redis-server --port 6396 --save '' --dir ~/lab/frag2 --logfile ~/lab/frag2/log --daemonize yes
  until redis-cli -p 6396 PING > /dev/null 2>&1; do sleep 0.1; done
  redis-cli -p 6396 CONFIG SET activedefrag yes active-defrag-ignore-bytes 5mb active-defrag-threshold-lower 20 active-defrag-cycle-max 10
```
