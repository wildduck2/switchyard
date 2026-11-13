---
id: shutting-down
title: Shutting down
summary: "Stop a server without losing data: what SHUTDOWN does step by step, its SAVE, NOSAVE, NOW, FORCE and ABORT options, what each signal does to a running server, and the shutdown-timeout that waits for replicas."
minutes: 30
objectives:
  - Say what `SHUTDOWN` does in order, and what it does with the data
  - Choose between `SHUTDOWN SAVE`, `NOSAVE`, `NOW`, `FORCE` and `ABORT`
  - Say what SIGTERM, SIGINT, SIGKILL and SIGSEGV do to a running server
  - Explain `shutdown-timeout` and why a primary waits for its replicas
  - Read the shutdown lines in the log
sources:
  - title: "SHUTDOWN"
    url: https://redis.io/docs/latest/commands/shutdown/
  - title: "Redis signal handling"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/signals/
---

## What SHUTDOWN does

`SHUTDOWN` is the clean way to stop a server. In order, it:

1. Pauses clients that write, if there are replicas, and waits up to `shutdown-timeout` seconds for them to catch up.
2. Stops every client.
3. Writes a snapshot, if the server has save points.
4. Flushes the append-only file, if it is on.
5. Removes the PID file and the Unix socket.
6. Exits.

Start a server with a save point and one key, and stop it:

```console runnable
$ rlab server 6395 --save "3600 1"
server 6395

$ redis-cli -p 6395 SET k v
OK

$ redis-cli -p 6395 SHUTDOWN

$ tail -4 /var/lib/rlab/6395/log
12176:M 13 Nov 2026 08:55:09.334 * BGSAVE done, 1 keys saved, 0 keys skipped, 99 bytes written.
12176:M 13 Nov 2026 08:55:09.341 * DB saved on disk
12176:M 13 Nov 2026 08:55:09.341 * Removing the pid file.
12176:M 13 Nov 2026 08:55:09.341 # Redis is now ready to exit, bye bye...
```

The connection closes before a reply, so redis-cli prints nothing. The log's last lines show the final save (`1 keys saved`, then `DB saved on disk`), the PID file removed, and `Redis is now ready to exit, bye bye...`. The key is in `/var/lib/rlab/6395/dump.rdb` for the next start.

## The options

- **`SAVE`**: save a snapshot even if there are no save points. The way to stop a server that runs with `save ""` and keep its data.
- **`NOSAVE`**: do not save, even with save points. The data since the last save is lost, which is what you want for a cache you are throwing away.
- **`NOW`**: skip the wait for replicas.
- **`FORCE`**: exit even if saving fails, for example when the disk is full. Without it, a failed save cancels the shutdown and the server keeps running, which is the safe default.
- **`ABORT`**: cancel a shutdown that is waiting for replicas.

```console runnable
$ rlab server 6396
server 6396

$ redis-cli -p 6396 SET k v
OK

$ redis-cli -p 6396 SHUTDOWN SAVE

$ ls /var/lib/rlab/6396
dump.rdb  log
```

`rlab` starts servers with `save ""`, so a plain `SHUTDOWN` would have saved nothing. `SAVE` wrote `dump.rdb` anyway.

## Signals

A server responds to signals the way the docs' [signal handling](https://redis.io/docs/latest/operate/oss_and_stack/reference/signals/) page describes:

- **SIGTERM** and **SIGINT** start the same clean shutdown as `SHUTDOWN` with no options. This is what `systemctl stop`, `docker stop` and Ctrl-C in a foreground server send. If saving fails, the server logs it and keeps running.
- **SIGKILL** cannot be caught: the process dies at once, saves nothing and leaves its PID file. Everything since the last snapshot or the last AOF write is lost.
- **SIGSEGV**, **SIGBUS**, **SIGFPE** and **SIGILL** are crashes: the server writes a bug report with a stack trace to the log, then exits. The debugging module reads one.
- **SIGUSR1**, sent to a child that is saving a snapshot, stops the child without the parent treating it as a failure.

```console runnable
$ rlab server 6397 --save "3600 1"
server 6397

$ redis-cli -p 6397 SET k v
OK

$ kill -TERM "$(cat /var/lib/rlab/6397/pid)"

$ i=0; while [ -e /var/lib/rlab/6397/pid ] && [ $i -lt 50 ]; do i=$((i+1)); sleep 0.1; done

$ grep -E 'SIGTERM|DB saved|bye bye' /var/lib/rlab/6397/log
12215:signal-handler (1794560109) Received SIGTERM scheduling shutdown...
12215:M 13 Nov 2026 08:55:09.901 * DB saved on disk
12215:M 13 Nov 2026 08:55:09.901 # Redis is now ready to exit, bye bye...
```

The signal handler logged `Received SIGTERM scheduling shutdown...`, and the same clean steps followed: a final snapshot, then exit, and the PID file is gone. The loop waits for the file to go rather than sleeping a fixed time.

## Waiting for replicas

A primary with replicas has written data they may not have received yet. `shutdown-timeout`, 10 seconds by default, is how long `SHUTDOWN` waits for them to reach the primary's offset before it stops, so a failover to one of them loses nothing:

```console runnable
$ redis-cli CONFIG GET shutdown-timeout shutdown-on-sigterm shutdown-on-sigint
1) "shutdown-timeout"
2) "10"
3) "shutdown-on-sigint"
4) "default"
5) "shutdown-on-sigterm"
6) "default"
```

`shutdown-on-sigterm` and `shutdown-on-sigint` set the options a signal behaves as, `default` meaning the same as a plain `SHUTDOWN`. Setting `shutdown-on-sigterm nosave` makes a container stop discard the data, which a pure cache might want.

```mistakes
- **Stopping a server with `kill -9`.** SIGKILL saves nothing and skips the replicas. Use `SHUTDOWN` or SIGTERM.
- **Expecting `SHUTDOWN` to save on a server with `save ""`.** With no save points it saves nothing. `SHUTDOWN SAVE` saves anyway.
- **Treating a failed shutdown as stopped.** If the final save fails, the server keeps running and says so in its log. `FORCE` exits anyway and loses the unsaved data.
- **Expecting a reply from `SHUTDOWN`.** The server closes the connection, so a client sees the connection drop. Check that the process is gone.
```

## Practice

```quiz
id: shutdown-nosave
question: A cache server has save points, and you want to stop it without spending time writing a snapshot. Which command?
options:
  - SHUTDOWN
  - SHUTDOWN SAVE
  - text: SHUTDOWN NOSAVE
    correct: true
  - SHUTDOWN ABORT
explain: NOSAVE skips the final snapshot even when save points are configured.
```

```quiz
id: shutdown-sigterm
question: What does SIGTERM do to a running Redis server by default?
options:
  - Kills it at once, saving nothing
  - text: Starts the same clean shutdown as SHUTDOWN, saving first if it has save points
    correct: true
  - Reloads the configuration file
  - Nothing; Redis ignores SIGTERM
explain: SIGTERM and SIGINT both run the normal shutdown path; shutdown-on-sigterm can change its options.
```

```task
id: shutdown-keep-data
title: Stop it and keep the data
goal: |
  A server runs on port 6410 with snapshots turned off, holding the key `important`. Stop it so that its data is saved to `/home/learner/lab/r6410/dump.rdb`.
setup: |
  mkdir -p /home/learner/lab/r6410
  if ! redis-cli -p 6410 PING >/dev/null 2>&1; then
    redis-server --port 6410 --daemonize yes --dir /home/learner/lab/r6410 --save "" --appendonly no --logfile /home/learner/lab/r6410/log
    i=0; until redis-cli -p 6410 PING >/dev/null 2>&1 || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
  fi
  redis-cli -p 6410 SET important yes >/dev/null
hints:
  - 'A plain SHUTDOWN saves only when there are save points.'
  - '`SHUTDOWN SAVE` saves anyway.'
checks:
  - name: the server on 6410 has stopped
    run: |
      i=0; while redis-cli -p 6410 PING >/dev/null 2>&1 && [ $i -lt 50 ]; do i=$((i+1)); sleep 0.1; done
      redis-cli -p 6410 PING >/dev/null 2>&1 && echo running || echo stopped
    expect: stopped
  - name: dump.rdb holds the key
    run: test -s /home/learner/lab/r6410/dump.rdb && grep -c important /home/learner/lab/r6410/dump.rdb
    expect: "1"
solution: |
  redis-cli -p 6410 SHUTDOWN SAVE
  ls -l ~/lab/r6410
```

```task
id: shutdown-sigterm-task
title: Stop it with a signal
goal: |
  A server runs on port 6411, and its process ID is in `/home/learner/lab/r6411/pid`. Stop it with SIGTERM, not with redis-cli, and let it finish cleanly.
setup: |
  mkdir -p /home/learner/lab/r6411
  if ! redis-cli -p 6411 PING >/dev/null 2>&1; then
    redis-server --port 6411 --daemonize yes --dir /home/learner/lab/r6411 --pidfile /home/learner/lab/r6411/pid --logfile /home/learner/lab/r6411/log --save "" --appendonly no
    i=0; until [ -s /home/learner/lab/r6411/pid ] || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
  fi
hints:
  - '`kill -TERM "$(cat ~/lab/r6411/pid)"` sends SIGTERM to the process.'
checks:
  - name: the log shows a clean shutdown after SIGTERM
    run: |
      i=0; while [ -e /home/learner/lab/r6411/pid ] && [ $i -lt 50 ]; do i=$((i+1)); sleep 0.1; done
      grep -q 'Received SIGTERM' /home/learner/lab/r6411/log && grep -q 'bye bye' /home/learner/lab/r6411/log && echo clean
    expect: clean
solution: |
  kill -TERM "$(cat ~/lab/r6411/pid)"
```
