---
id: snapshots
title: RDB snapshots
summary: "Persist the whole dataset as a point-in-time snapshot. Compare SAVE, which blocks every client, with BGSAVE, which forks a child to write the file while the parent keeps serving, and see the fork and copy-on-write in INFO. Configure automatic save points, check LASTSAVE, then crash a server with kill -9 and count what the last snapshot did not hold."
minutes: 40
objectives:
  - Take a snapshot with `SAVE` and with `BGSAVE`, and explain why one blocks and the other does not
  - Follow a background save in `INFO persistence`, and read fork time and copy-on-write
  - Configure `save` points and read `LASTSAVE` and `rdb_changes_since_last_save`
  - Restart a server from its snapshot, and lose the writes made after it in a crash
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
  - title: "BGSAVE"
    url: https://redis.io/docs/latest/commands/bgsave/
  - title: "SAVE"
    url: https://redis.io/docs/latest/commands/save/
  - title: "LASTSAVE"
    url: https://redis.io/docs/latest/commands/lastsave/
---

## A private server

Persistence means stopping and crashing servers, so this module uses a private one on port 6410 with its files in `~/lab/rdb`. It starts with no save points, `--save ''`, so nothing is written until asked, and loads a million keys:

```console runnable
$ redis-cli -p 6410 SHUTDOWN NOSAVE 2> /dev/null; rm -rf ~/lab/rdb && mkdir -p ~/lab/rdb && redis-server --port 6410 --save '' --dir ~/lab/rdb --logfile ~/lab/rdb/log --enable-debug-command local --daemonize yes; until [ "$(redis-cli -p 6410 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ redis-cli -p 6410 DEBUG POPULATE 1000000 key 50
OK
```

The wait loop compares the reply with `PONG` rather than trusting `redis-cli`'s exit status, which is 0 even when the server answers with an error such as `LOADING`.

## SAVE blocks

An **RDB** file is a compact snapshot of every key at one moment. `SAVE` writes it from the main thread:

```console runnable
$ time redis-cli -p 6410 SAVE
OK

real	0m0.565s
user	0m0.001s
sys	0m0.002s

$ ls -l ~/lab/rdb/dump.rdb
-rw-r--r-- 1 learner learner 34777608 Nov 13 16:50 /home/learner/lab/rdb/dump.rdb
```

For over half a second the server served nobody ([[event-loop-and-threads]]). `SAVE` is for a server about to shut down, or one with no clients; on a live server it is an outage.

## BGSAVE forks

`BGSAVE` calls `fork()`. The child process has the parent's memory as it was at that instant, writes it to a temporary file, and renames it over `dump.rdb` when done; the parent goes on serving clients:

```console runnable
$ time redis-cli -p 6410 BGSAVE
Background saving started

real	0m0.004s
user	0m0.000s
sys	0m0.002s

$ redis-cli -p 6410 INFO persistence | grep -E '^(rdb_bgsave_in_progress|rdb_current_bgsave_time_sec):'
rdb_bgsave_in_progress:1
rdb_current_bgsave_time_sec:0

$ until [ "$(redis-cli -p 6410 INFO persistence | sed -n 's/^rdb_bgsave_in_progress:\([0-9]\).*/\1/p')" = 0 ]; do sleep 0.1; done; redis-cli -p 6410 INFO persistence | grep -E '^(rdb_last_bgsave_status|rdb_last_bgsave_time_sec|rdb_last_cow_size|rdb_saves|rdb_changes_since_last_save):'
rdb_changes_since_last_save:0
rdb_last_bgsave_status:ok
rdb_last_bgsave_time_sec:0
rdb_saves:2
rdb_last_cow_size:839680

$ redis-cli -p 6410 INFO stats | grep -E '^(latest_fork_usec|total_forks):'
latest_fork_usec:1173
total_forks:1
```

The command returned in milliseconds. Two costs remain:

- **The fork.** `latest_fork_usec` is how long `fork()` held up the main thread: about a millisecond here, for 100 MB. The kernel copies the page tables, so the pause grows with the dataset: tens of milliseconds for tens of gigabytes, and more inside some virtual machines.
- **Copy-on-write.** Parent and child share memory pages until one of them writes. Every page the parent modifies during the save is copied first. `rdb_last_cow_size` is how much was copied, under 1 MB here since nothing was writing. On a busy server it can approach the size of the data, which is why a server needs free memory beyond its dataset to save safely.

## Save points and LASTSAVE

The `save` setting lists **save points**, pairs of seconds and changes: `save 3600 1 300 100 60 10000` means snapshot after an hour if at least 1 key changed, after 5 minutes if 100 did, or after a minute if 10,000 did, whichever comes first. Set a short one and watch it fire:

```console runnable
$ redis-cli -p 6410 CONFIG SET save "2 1"
OK

$ before=$(redis-cli -p 6410 LASTSAVE); redis-cli -p 6410 SET point:demo 1 > /dev/null; redis-cli -p 6410 INFO persistence | grep '^rdb_changes_since_last_save:'
rdb_changes_since_last_save:1

$ i=0; until [ "$(redis-cli -p 6410 LASTSAVE)" != "$before" ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; echo "snapshot taken $(( $(redis-cli -p 6410 LASTSAVE) - before )) s after the previous one"; grep -c 'changes in 2 seconds. Saving' ~/lab/rdb/log
snapshot taken 3 s after the previous one
1

$ redis-cli -p 6410 CONFIG SET save ""
OK
```

`rdb_changes_since_last_save` counted the one write; within a few seconds `serverCron` saw the save point reached and ran a `BGSAVE`, and `LASTSAVE`, the Unix time of the last successful snapshot, moved. The log records why: "1 changes in 2 seconds. Saving...". Monitoring often alerts when `LASTSAVE` is too old, or `rdb_last_bgsave_status` is `err`.

## What a crash loses

A snapshot holds the data as of its moment. Write a key, then kill the server without a chance to save:

```console runnable
$ redis-cli -p 6410 SET written:after 1
OK

$ kill -9 $(redis-cli -p 6410 INFO server | sed -n 's/^process_id:\([0-9]*\).*/\1/p'); sleep 0.5

$ redis-server --port 6410 --save '' --dir ~/lab/rdb --logfile ~/lab/rdb/log --daemonize yes; until [ "$(redis-cli -p 6410 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ redis-cli -p 6410 DBSIZE; redis-cli -p 6410 EXISTS point:demo written:after
(integer) 1000001
(integer) 1

$ grep -E 'Loading RDB|DB loaded from disk' ~/lab/rdb/log | tail -2
1111296:M 13 Nov 2026 16:50:07.370 * Loading RDB produced by version 8.10.3
1111296:M 13 Nov 2026 16:50:08.098 * DB loaded from disk: 0.728 seconds

$ redis-cli -p 6410 SHUTDOWN NOSAVE
```

On start, the server found `dump.rdb` in its directory and loaded it, a million keys in under a second. `point:demo`, written before the last snapshot, came back; `written:after` did not, so `EXISTS` counted one of the two. With save points of minutes, a crash can lose minutes of writes. The next module's append-only file narrows that to a second or less.

A clean `SHUTDOWN` would have saved first: it runs a final `SAVE` when save points are configured, and `SHUTDOWN SAVE` forces one. `SHUTDOWN NOSAVE`, used here to stop the private server, skips it.

```mistakes
- **SAVE on a live server.** It blocks every client for the whole write; use BGSAVE.
- **No memory headroom for copy-on-write.** A busy server can need up to twice its data while saving.
- **Treating RDB as durable to the last write.** It holds data as of the last snapshot; a crash loses the rest.
- **Never checking rdb_last_bgsave_status.** A failing disk silently stops snapshots, and by default writes are refused (stop-writes-on-bgsave-error).
```

## Practice

```quiz
id: sn-save
question: Why does SAVE block clients while BGSAVE does not?
options:
  - SAVE writes more data
  - text: SAVE writes the file on the main thread; BGSAVE forks a child that writes it
    correct: true
  - BGSAVE skips some keys
  - SAVE also writes the AOF
explain: The parent keeps serving clients.
```

```quiz
id: sn-cow
question: What does rdb_last_cow_size measure?
options:
  - The RDB file size
  - text: Memory copied because the parent modified pages while the child was saving
    correct: true
  - The fork time
  - Compression savings
explain: It grows with the write rate during the save.
```

```quiz
id: sn-points
question: With save 300 100, when does a snapshot happen?
options:
  - Every 300 seconds
  - text: 300 seconds after the last one, if at least 100 keys changed
    correct: true
  - After 100 seconds
  - After 300 writes
explain: Seconds and changes together.
```

```quiz
id: sn-crash
question: A server snapshots every 5 minutes and crashes 4 minutes after the last one. What is lost?
options:
  - Nothing
  - text: The writes of those 4 minutes
    correct: true
  - Everything
  - Only keys with TTLs
explain: The RDB holds data as of its moment.
```

```task
id: sn-points-task
title: Configure save points
goal: |
  Start a private server on port 6411 with its files in `/home/learner/lab/rdb2`, as a daemon, with two save points: after 60 seconds if at least 100 keys changed, and after 900 seconds if at least 1 key changed. Then write one key and take a background snapshot, so that `dump.rdb` exists in that folder. Leave it running.
setup: |
  redis-cli -p 6411 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/rdb2
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "`redis-server --port 6411 --save '60 100 900 1' --dir ~/lab/rdb2 --logfile ~/lab/rdb2/log --daemonize yes`"
  - "`redis-cli -p 6411 SET k v` and `redis-cli -p 6411 BGSAVE`."
checks:
  - name: the save points are set
    run: redis-cli -p 6411 CONFIG GET save | tail -1
    expect: 60 100 900 1
  - name: a snapshot was written
    run: i=0; until [ -s /home/learner/lab/rdb2/dump.rdb ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; head -c 5 /home/learner/lab/rdb2/dump.rdb; echo
    expect: REDIS
solution: |
  mkdir -p ~/lab/rdb2
  redis-server --port 6411 --save '60 100 900 1' --dir ~/lab/rdb2 --logfile ~/lab/rdb2/log --daemonize yes
  until [ "$(redis-cli -p 6411 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done
  redis-cli -p 6411 SET k v
  redis-cli -p 6411 BGSAVE
```
