---
id: rewrites-and-the-manifest
title: Rewrites and the manifest
summary: "Keep the append-only log from growing for ever: a rewrite replaces the history with the current data. Watch a counter incremented 100,000 times shrink to one key, follow BGREWRITEAOF from fork to new base and incremental files, read the manifest that ties the files together, and set the automatic rewrite thresholds and the RDB preamble."
minutes: 35
objectives:
  - Explain why the AOF grows and what a rewrite does
  - Run `BGREWRITEAOF`, and follow it in `INFO persistence`
  - Read the multi-part AOF directory and its manifest
  - Set `auto-aof-rewrite-percentage` and `auto-aof-rewrite-min-size`
  - Explain `aof-use-rdb-preamble`
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
  - title: "BGREWRITEAOF"
    url: https://redis.io/docs/latest/commands/bgrewriteaof/
---

## The log grows, the data does not

A private server on port 6420 with the AOF on and automatic rewrites switched off, so nothing happens behind our back. One counter is incremented 100,000 times:

```console runnable
$ redis-cli -p 6420 SHUTDOWN NOSAVE 2> /dev/null; rm -rf ~/lab/aof && mkdir -p ~/lab/aof && redis-server --port 6420 --save '' --appendonly yes --auto-aof-rewrite-percentage 0 --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; until [ "$(redis-cli -p 6420 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ seq 1 100000 | awk '{ printf "*2\r\n$4\r\nINCR\r\n$4\r\nhits\r\n" }' | redis-cli -p 6420 --pipe 2> /dev/null | tail -1
errors: 0, replies: 100000

$ redis-cli -p 6420 GET hits; ls -l ~/lab/aof/appendonlydir
"100000"
total 2352
-rw-r--r-- 1 learner learner      89 Nov 13 17:12 appendonly.aof.1.base.rdb
-rw-r--r-- 1 learner learner 2400023 Nov 13 17:12 appendonly.aof.1.incr.aof
-rw-r--r-- 1 learner learner     102 Nov 13 17:12 appendonly.aof.manifest
```

The data is one small key, but the log holds all 100,000 `INCR`s, over 2 MB of them, and a restart would replay every one. Left alone, an AOF grows without limit.

## BGREWRITEAOF

A **rewrite** replaces the history with the shortest description of the current data. Like `BGSAVE`, it forks: the child writes the current dataset into a new **base** file, while the parent keeps logging new writes into a new **incremental** file, and finally the manifest is switched to the new pair and the old files are deleted:

```console runnable
$ redis-cli -p 6420 BGREWRITEAOF
Background append only file rewriting started

$ until [ "$(redis-cli -p 6420 INFO persistence | sed -n 's/^aof_rewrite_in_progress:\([0-9]\).*/\1/p')" = 0 ]; do sleep 0.1; done; ls -l ~/lab/aof/appendonlydir
total 8
-rw-r--r-- 1 learner learner 105 Nov 13 17:12 appendonly.aof.2.base.rdb
-rw-r--r-- 1 learner learner   0 Nov 13 17:12 appendonly.aof.2.incr.aof
-rw-r--r-- 1 learner learner 107 Nov 13 17:12 appendonly.aof.manifest

$ redis-cli -p 6420 INFO persistence | grep -E '^(aof_rewrites|aof_last_bgrewrite_status|aof_current_size|aof_base_size|aof_last_cow_size):'
aof_last_bgrewrite_status:ok
aof_rewrites:1
aof_last_cow_size:393216
aof_current_size:105
aof_base_size:105
```

Over two megabytes became about a hundred bytes. The sequence number moved from 1 to 2, the new base holds the counter's value, and the new incremental file is empty, waiting for the next write. `aof_current_size` and `aof_base_size` are what automatic rewrites compare.

## The manifest

```console runnable
$ redis-cli -p 6420 SET after:rewrite yes > /dev/null; cat ~/lab/aof/appendonlydir/appendonly.aof.manifest
file appendonly.aof.2.base.rdb seq 2 type b
file appendonly.aof.2.incr.aof seq 2 type i startoffset 100000
```

The manifest lists the files to load, in order: one base (`type b`) and any incremental files (`type i`) after it. `startoffset` records the server's replication offset where the incremental file begins, here after the 100,000 writes, so Redis knows which part of its write stream each file holds. On startup, Redis reads the manifest, loads the base, then replays each incremental file. Because the switch to new files is a single rewrite of this small manifest, a crash during a rewrite leaves either the old set or the new set listed, never a mix. During a rewrite the list can briefly hold more than one incremental file: the old one and the one receiving writes since the fork.

## The RDB preamble

The base file ends in `.rdb`: with `aof-use-rdb-preamble yes`, the default, the base is written in RDB format ([[rdb]]), which is smaller and loads much faster than a long stream of commands. Only the incremental files are command logs. With `no`, the base would be `appendonly.aof.2.base.aof`, the data as commands.

```console runnable
$ redis-check-rdb ~/lab/aof/appendonlydir/appendonly.aof.2.base.rdb | grep -E 'aof-base|keys read'
[offset 80] AUX FIELD aof-base = '1'
[info] 1 keys read
```

The base is an ordinary RDB file, marked `aof-base = '1'`.

## Automatic rewrites

Production servers rewrite on their own when the log has grown enough:

- **`auto-aof-rewrite-percentage`** (100): rewrite when the AOF has grown by this percentage since the last rewrite, so 100 means "doubled". 0 turns automatic rewrites off, as on this server.
- **`auto-aof-rewrite-min-size`** (64mb): never rewrite a log smaller than this, so small servers do not rewrite constantly.

```console runnable
$ redis-cli -p 6420 CONFIG SET auto-aof-rewrite-percentage 100 auto-aof-rewrite-min-size 1mb
OK

$ seq 1 60000 | awk '{ printf "*2\r\n$4\r\nINCR\r\n$4\r\nhits\r\n" }' | redis-cli -p 6420 --pipe 2> /dev/null | tail -1; i=0; until [ "$(redis-cli -p 6420 INFO persistence | sed -n 's/^aof_rewrites:\([0-9]*\).*/\1/p')" = 2 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; grep -c 'Starting automatic rewriting' ~/lab/aof/log
errors: 0, replies: 60000
1

$ redis-cli -p 6420 SHUTDOWN NOSAVE
```

Once the log passed 1 MB, double its size after the last rewrite, the server started a rewrite by itself and logged it. A rewrite costs a fork and copy-on-write, like a snapshot, so large servers keep the thresholds generous.

```mistakes
- **auto-aof-rewrite-percentage 0 with nothing else rewriting.** The AOF grows until the disk fills.
- **Deleting files in appendonlydir by hand.** The manifest still lists them; the server will not start.
- **Copying only the incremental file as a backup.** It means nothing without the base and the manifest; copy the directory, or use BACKUP.
- **Turning off the RDB preamble.** The base becomes a long command log that loads slowly.
```

## Practice

```quiz
id: rw-why
question: Why does an AOF need rewriting?
options:
  - It gets corrupted
  - text: It keeps every write ever made, so it grows without limit and replays slowly
    correct: true
  - Redis requires it daily
  - To change format
explain: A rewrite keeps only the current data.
```

```quiz
id: rw-files
question: After a rewrite, what does the AOF directory hold?
options:
  - One file
  - text: A new base file, a new empty incremental file, and the manifest listing them
    correct: true
  - Only the manifest
  - The old files and the new ones, for ever
explain: The old ones are deleted once the manifest switches.
```

```quiz
id: rw-preamble
question: What does aof-use-rdb-preamble yes change?
options:
  - It turns off the AOF
  - text: The base file is written in RDB format, smaller and faster to load
    correct: true
  - It adds an RDB snapshot every hour
  - It compresses the incremental file
explain: The incremental files stay command logs.
```

```quiz
id: rw-auto
question: auto-aof-rewrite-percentage 100 and min-size 64mb. The last rewrite left 50 MB. When is the next one?
options:
  - At 64 MB
  - text: At 100 MB, when the file has doubled
    correct: true
  - At 150 MB
  - Never
explain: Both conditions must hold.
```

```task
id: rw-task
title: Shrink a log
goal: |
  A private server on port 6422 has its AOF on, with a long history of writes to one key. Rewrite its AOF in the background, and wait until the rewrite has finished successfully.
setup: |
  redis-cli -p 6422 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /tmp/aof-task && mkdir -p /tmp/aof-task
  redis-server --port 6422 --save '' --appendonly yes --auto-aof-rewrite-percentage 0 --dir /tmp/aof-task --logfile /tmp/aof-task/log --daemonize yes
  i=0; until [ "$(redis-cli -p 6422 PING 2>/dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  seq 1 50000 | awk '{ printf "*2\r\n$4\r\nINCR\r\n$1\r\nn\r\n" }' | redis-cli -p 6422 --pipe >/dev/null 2>&1
hints:
  - "`redis-cli -p 6422 BGREWRITEAOF`, then poll `aof_rewrite_in_progress` until 0."
checks:
  - name: a rewrite succeeded
    run: i=0; until [ "$(redis-cli -p 6422 INFO persistence | sed -n 's/^aof_rewrite_in_progress:\([0-9]\).*/\1/p')" = 0 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6422 INFO persistence | tr -d '\r' | grep -x 'aof_rewrites:1'
    expect: aof_rewrites:1
  - name: the log is small now
    run: s=$(redis-cli -p 6422 INFO persistence | sed -n 's/^aof_current_size:\([0-9]*\).*/\1/p'); [ "$s" -lt 10000 ] && echo small
    expect: small
solution: |
  redis-cli -p 6422 BGREWRITEAOF
  until [ "$(redis-cli -p 6422 INFO persistence | sed -n 's/^aof_rewrite_in_progress:\([0-9]\).*/\1/p')" = 0 ]; do sleep 0.1; done
  redis-cli -p 6422 INFO persistence | grep aof_current_size
```
