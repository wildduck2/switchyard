---
id: choosing
title: Choosing a persistence strategy
summary: "Decide between no persistence, RDB snapshots, the append-only file, or both, by what each loses in a crash, how fast it restarts, and what it costs while running. Then prove it: four private servers, one per strategy, take the same stream of writes and are killed at the same moment, and the survivors are counted."
minutes: 35
objectives:
  - Compare no persistence, RDB, AOF and both by data loss, restart time and running cost
  - Explain which file Redis loads when both are on
  - Run a crash drill and count what each strategy kept
  - Know when to persist on replicas only, and when to persist nothing
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
---

## The four options

| | Loses in a crash | Restart | Running cost | Use it for |
|---|---|---|---|---|
| None | everything | instant, empty | none | pure caches that refill from a database |
| RDB | writes since the last snapshot, often minutes | fast: load one compact file | a fork per snapshot | caches you would rather warm-start; backups |
| AOF, `everysec` | at most about a second, only on machine failure | slower: base plus replayed commands | a write per command, plus rewrites | data that must survive, such as sessions, queues, counters |
| AOF and RDB | as AOF | as AOF | both | the docs' recommendation when durability matters |

When both are on, Redis loads the **AOF** at startup, since it is the more complete; the RDB snapshots still serve as compact backups and as the format for replica synchronisation. With `aof-use-rdb-preamble` ([[aof]]), the AOF's own base is an RDB file anyway, so the AOF's restart penalty is mostly the replay of the incremental part.

## A crash drill

Four private servers, one per strategy. The RDB servers get an hourly save point, so during the drill they snapshot only when told to: a `BGSAVE` halfway through stands in for their last scheduled snapshot.

```console runnable
$ rm -rf ~/lab/drill && mkdir -p ~/lab/drill; start() { n=$1; p=$2; shift 2; mkdir -p ~/lab/drill/$n; redis-server --port $p --dir ~/lab/drill/$n --logfile ~/lab/drill/$n/log --daemonize yes "$@"; }; start none 6430 --save '' --appendonly no; start rdb 6431 --save '3600 1' --appendonly no; start aof 6432 --save '' --appendonly yes; start both 6433 --save '3600 1' --appendonly yes; for p in 6430 6431 6432 6433; do i=0; until [ "$(redis-cli -p $p PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; done; echo ready
ready
```

The same 15 writes go to all four. Then the two RDB servers snapshot, and the loop waits until both snapshots are on disk:

```console runnable
$ for p in 6430 6431 6432 6433; do seq 1 15 | awk '{ print "SET k:" $1 " " $1 }' | redis-cli -p $p > /dev/null; done; for p in 6431 6433; do redis-cli -p $p BGSAVE > /dev/null; i=0; until [ "$(redis-cli -p $p INFO persistence | sed -n 's/^rdb_bgsave_in_progress:\([0-9]\).*/\1/p')" = 0 ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; done; echo snapshots done
snapshots done
```

Fifteen more writes, and then all four are killed with `kill -9`, the way a power cut or the kernel's out-of-memory killer would end them, giving no chance to save. The second loop waits until none of them answers:

```console runnable
$ for p in 6430 6431 6432 6433; do seq 16 30 | awk '{ print "SET k:" $1 " " $1 }' | redis-cli -p $p > /dev/null; done; echo 30 written
30 written

$ for p in 6430 6431 6432 6433; do kill -9 $(redis-cli -p $p INFO server | sed -n 's/^process_id:\([0-9]*\).*/\1/p'); done; for p in 6430 6431 6432 6433; do i=0; while redis-cli -p $p PING > /dev/null 2>&1 && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; done; echo killed
killed
```

Start them again with the same settings, and count what each kept:

```console runnable
$ start none 6430 --save '' --appendonly no; start rdb 6431 --save '3600 1' --appendonly no; start aof 6432 --save '' --appendonly yes; start both 6433 --save '3600 1' --appendonly yes; for p in 6430 6431 6432 6433; do i=0; until [ "$(redis-cli -p $p PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; done

$ for s in none:6430 rdb:6431 aof:6432 both:6433; do echo "${s%%:*}: $(redis-cli -p ${s#*:} DBSIZE) of 30 keys"; done
none: 0 of 30 keys
rdb: 15 of 30 keys
aof: 30 of 30 keys
both: 30 of 30 keys

$ for p in 6430 6431 6432 6433; do redis-cli -p $p SHUTDOWN NOSAVE; done
```

- **None** came back empty.
- **RDB** came back with the 15 keys of its last snapshot; the 15 writes after it were lost. With a real save point of minutes, minutes of writes would be lost.
- **AOF** and **both** came back with all 30: each write was logged as it happened. The process crash lost nothing, because the data had reached the kernel; only a power loss could cost the last second.
- **Both** had the same snapshot as the RDB server, yet came back with 30: when the AOF is on, Redis loads the AOF and ignores `dump.rdb`.

## Choosing

Start from the question "what does losing the last N seconds cost?":

- **Nothing, the data can be rebuilt**: a cache in front of a database. No persistence, or RDB to restart warm instead of cold, which spares the database a stampede ([[caching-and-sessions]]).
- **A little, minutes are acceptable**: analytics counters, leaderboards rebuilt from events. RDB.
- **A lot**: sessions, queues, rate-limit state, primary data. AOF with `everysec`, plus RDB snapshots for backups. `appendfsync always` only where losing even one acknowledged write is unacceptable and the disk is fast.

Two variations:

- **Persistence on replicas only.** The primary does no forks and writes no files, and a replica ([[what-redis-is]]) keeps the AOF or snapshots. Fast, but if the primary restarts with no data while the replica follows it, the replica is emptied too; never let a primary without persistence restart automatically while replicas follow it.
- **Durability is not just disk.** With replicas, `WAIT` and `WAITAOF` let a client wait until its write has reached other machines or their disks, which the replication module covers.

```mistakes
- **Treating RDB alone as durable.** A crash loses everything since the last snapshot.
- **No persistence on a primary that restarts automatically with replicas attached.** It comes back empty and the replicas copy the emptiness.
- **AOF without enough disk for rewrites.** A rewrite needs room for the new base while the old files exist.
- **Never running a crash drill.** The strategy is only as good as the last test that proved it.
```

## Practice

```quiz
id: ch-both
question: Both AOF and RDB are on. Which does Redis load at startup?
options:
  - The RDB, it is faster
  - text: The AOF, it is more complete
    correct: true
  - Whichever is newer
  - Both, merged
explain: RDB snapshots still serve as backups.
```

```quiz
id: ch-drill
question: In the drill, why did the RDB server lose some keys while the AOF server lost none?
options:
  - The RDB file was damaged
  - text: The RDB held only the keys as of its last snapshot; the AOF logged every write as it happened
    correct: true
  - The AOF server was faster
  - RDB cannot store strings
explain: kill -9 gave no chance to save.
```

```quiz
id: ch-cache
question: Which strategy suits a pure cache in front of a database?
options:
  - AOF with always
  - text: None, or RDB to restart warm
    correct: true
  - AOF and RDB
  - Replicas only
explain: The data can be rebuilt.
```

```quiz
id: ch-replica
question: What is the danger of a primary without persistence that restarts automatically?
options:
  - Slow restarts
  - text: It comes back empty, and its replicas copy the empty dataset
    correct: true
  - It forks too often
  - Nothing
explain: Disable automatic restart, or persist on the primary.
```

```task
id: ch-task
title: Both, and a test
goal: |
  Start a private server on port 6434 with its files in `/home/learner/lab/both`, as a daemon, with the AOF on (syncing every second) and an RDB save point of 300 seconds and 1 change. Write `invoice:7` with the value `sent`, kill the server with `kill -9`, start it again with the same settings, and leave it running. The key must have survived.
setup: |
  redis-cli -p 6434 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/both
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "`redis-server --port 6434 --dir ~/lab/both --logfile ~/lab/both/log --daemonize yes --appendonly yes --appendfsync everysec --save '300 1'`"
  - "`kill -9 $(redis-cli -p 6434 INFO server | sed -n 's/^process_id:\\([0-9]*\\).*/\\1/p')`"
checks:
  - name: the server runs both, as asked
    run: redis-cli -p 6434 CONFIG GET appendonly | tail -1; redis-cli -p 6434 CONFIG GET save | tail -1
    expect: |
      yes
      300 1
  - name: the key survived a crash
    run: redis-cli -p 6434 GET invoice:7; grep -c 'Redis is starting' /home/learner/lab/both/log
    expect: |
      sent
      2
solution: |
  mkdir -p ~/lab/both
  redis-server --port 6434 --dir ~/lab/both --logfile ~/lab/both/log --daemonize yes --appendonly yes --appendfsync everysec --save '300 1'
  i=0; until [ "$(redis-cli -p 6434 PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 6434 SET invoice:7 sent
  pid=$(redis-cli -p 6434 INFO server | sed -n 's/^process_id:\([0-9]*\).*/\1/p'); kill -9 $pid
  i=0; while kill -0 $pid 2> /dev/null && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done
  redis-server --port 6434 --dir ~/lab/both --logfile ~/lab/both/log --daemonize yes --appendonly yes --appendfsync everysec --save '300 1'
  i=0; until [ "$(redis-cli -p 6434 PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 6434 GET invoice:7
```
