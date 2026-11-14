---
id: append-only
title: The append-only file
summary: "Log every write so a crash loses at most a second. Turn on appendonly, read the RESP commands Redis appends to the file, choose among the always, everysec and no fsync policies, and kill a server mid-stream to see what each persistence mode keeps."
minutes: 35
objectives:
  - Turn on the append-only file and find its files
  - Read the logged writes, and say which commands are logged
  - Choose an `appendfsync` policy and state what each can lose
  - Show, with `kill -9`, that the AOF keeps writes an RDB snapshot would have lost
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
---

## Turning it on

The **append-only file**, AOF, records every command that changes data, in the order executed. On restart, Redis replays it and arrives at the same dataset. A private server on port 6420 with `--appendonly yes`:

```console runnable
$ redis-cli -p 6420 SHUTDOWN NOSAVE 2> /dev/null; rm -rf ~/lab/aof && mkdir -p ~/lab/aof && redis-server --port 6420 --save '' --appendonly yes --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; until [ "$(redis-cli -p 6420 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ ls ~/lab/aof/appendonlydir
appendonly.aof.1.base.rdb  appendonly.aof.1.incr.aof  appendonly.aof.manifest
```

The AOF is a directory, `appendonlydir`, of several files: a **base** file, an **incremental** file and a **manifest**. The next lesson takes them apart; for now, the incremental file is where new writes go.

## What gets logged

```console runnable
$ redis-cli -p 6420 SET counter 1 > /dev/null; redis-cli -p 6420 INCR counter > /dev/null; redis-cli -p 6420 GET counter > /dev/null; redis-cli -p 6420 EXPIRE counter 600 > /dev/null

$ cat ~/lab/aof/appendonlydir/appendonly.aof.1.incr.aof | tr -d '\r' | paste -sd ' '
*2 $6 SELECT $1 0 *3 $3 SET $7 counter $1 1 *2 $4 INCR $7 counter *3 $9 PEXPIREAT $7 counter $13 1794590525014
```

The file is the commands in RESP ([[resp-protocol]]), as a client would send them. A `SELECT` names the database, then `SET` and `INCR` as typed. The `GET` is missing: reads change nothing and are never logged. And `EXPIRE counter 600` became `PEXPIREAT` with an absolute time in milliseconds, because replaying a relative TTL after a restart would extend it. Commands whose result depends on time or randomness are rewritten into deterministic forms like this, so a replay always gives the same data.

## fsync policies

Writing to a file puts data in the operating system's page cache; it reaches the disk when the kernel flushes it, or when the program calls `fsync`. `appendfsync` decides when Redis calls it:

| Policy | fsync | A crash of Redis loses | A power loss loses | Cost |
|---|---|---|---|---|
| `always` | after every write batch, before replying | nothing | nothing | every write waits for the disk |
| `everysec` | once a second, on a background thread | nothing | about the last second | negligible; the default |
| `no` | when the kernel decides, typically every 30 s | nothing | up to tens of seconds | none |

A crash of the Redis process alone loses nothing under any policy: the data was already handed to the kernel. The policies differ when the machine itself goes down. `everysec` is the usual choice: at most about a second of writes at risk, with no effect on latency, since `fsync` runs on the `bio_aof` thread ([[event-loop-and-threads]]).

```console runnable
$ redis-cli -p 6420 CONFIG GET appendfsync
1) "appendfsync"
2) "everysec"
```

## A crash, with and without the AOF

Write a key and kill the server at once:

```console runnable
$ redis-cli -p 6420 SET last:write "just before the crash"
OK

$ kill -9 $(redis-cli -p 6420 INFO server | sed -n 's/^process_id:\([0-9]*\).*/\1/p'); sleep 0.5

$ redis-server --port 6420 --save '' --appendonly yes --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; until [ "$(redis-cli -p 6420 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ redis-cli -p 6420 MGET counter last:write
1) "2"
2) "just before the crash"

$ redis-cli -p 6420 SHUTDOWN NOSAVE
```

Both keys came back: the write logged a millisecond before the crash was replayed. With only RDB snapshots ([[rdb]]), everything since the last snapshot would have been lost. The price is a file that grows with every write, and a startup that replays it; rewriting keeps both in check, the next lesson.

```mistakes
- **appendfsync always on a busy server.** Every write waits for the disk; use everysec unless losing a second is unacceptable.
- **Expecting reads in the AOF.** Only writes are logged.
- **Turning on appendonly with CONFIG SET and assuming it is instant.** The server first writes a base file from the current data, in the background.
- **Thinking everysec loses a second on every crash.** A process crash loses nothing; only a machine failure risks the last second.
```

## Practice

```quiz
id: ao-reads
question: Which commands are written to the AOF?
options:
  - All commands
  - text: Commands that change data
    correct: true
  - Only SET
  - Only commands with keys
explain: GET and other reads are never logged.
```

```quiz
id: ao-expire
question: Why is EXPIRE k 600 logged as PEXPIREAT with an absolute time?
options:
  - It is shorter
  - text: Replaying a relative TTL after a restart would extend the key's life
    correct: true
  - PEXPIREAT is faster
  - For replicas only
explain: Replays must reproduce the same data.
```

```quiz
id: ao-everysec
question: With appendfsync everysec, what can a power failure lose?
options:
  - Nothing
  - text: About the last second of writes
    correct: true
  - Everything since the last snapshot
  - The whole file
explain: A Redis process crash alone loses nothing.
```

```quiz
id: ao-always
question: What does appendfsync always cost?
options:
  - Memory
  - text: Every write waits for the disk before Redis replies
    correct: true
  - Nothing
  - Replication lag
explain: The safest and slowest policy.
```

```task
id: ao-on
title: A durable server
goal: |
  Start a private server on port 6421 with its files in `/home/learner/lab/aof2`, as a daemon, with the append-only file on, syncing every second, and no RDB save points. Write `order:1` with the value `paid`. Leave it running.
setup: |
  redis-cli -p 6421 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/aof2
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "`redis-server --port 6421 --save '' --appendonly yes --appendfsync everysec --dir ~/lab/aof2 --logfile ~/lab/aof2/log --daemonize yes`"
checks:
  - name: the AOF is on, syncing every second
    run: redis-cli -p 6421 CONFIG GET appendonly | tail -1; redis-cli -p 6421 CONFIG GET appendfsync | tail -1
    expect: |
      yes
      everysec
  - name: the write is in the incremental file
    run: i=0; until grep -q paid /home/learner/lab/aof2/appendonlydir/*.incr.aof 2>/dev/null || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; grep -c -a -x 'order:1.' /home/learner/lab/aof2/appendonlydir/*.incr.aof
    expect: "1"
solution: |
  mkdir -p ~/lab/aof2
  redis-server --port 6421 --save '' --appendonly yes --appendfsync everysec --dir ~/lab/aof2 --logfile ~/lab/aof2/log --daemonize yes
  until [ "$(redis-cli -p 6421 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done
  redis-cli -p 6421 SET order:1 paid
```
