---
id: starting-the-server
title: Starting a server
summary: "Start redis-server by hand: with no configuration, with options on the command line, with a configuration file and overrides, and from standard input. Read the start-up log line by line, see what the process title tells ps, and stop what you started."
minutes: 35
objectives:
  - Start a server with `redis-server` and options such as `--port`, `--dir` and `--daemonize`
  - Combine a configuration file with command-line overrides, and say which wins
  - Read a configuration from standard input with `redis-server -`
  - Read the start-up log, and find the server in `ps` by its process title
  - Connect to a server on another port with `redis-cli -p`, and stop it cleanly
sources:
  - title: "Redis configuration"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/config/
  - title: "Install Redis Open Source"
    url: https://redis.io/docs/latest/operate/oss_and_stack/install/
resources:
  - title: "redis.conf for Redis 8.10"
    url: https://raw.githubusercontent.com/redis/redis/8.10.3/redis.conf
    kind: reference
    note: "The upstream configuration file, every setting with its comment. The packaged one is the same file with a few Debian paths."
---

## The server this sandbox runs

The server on port 6379 was started when the sandbox came up, as the user `redis`, with the packaged configuration. `ps` shows it:

```console runnable
$ ps -o user,pid,args -C redis-server
USER         PID COMMAND
redis      11714 redis-server 127.0.0.1:6379
```

The last column is not the command line it was started with. Redis rewrites its **process title** to show what it is: here the program, the address it listens on, and nothing for its mode, which is standalone. The configuration's `proc-title-template` decides the shape, and a replica or a cluster node shows its mode in the third part.

You will not touch that server in this lesson. Every server you start here is your own, on another port, and the reset between lessons removes them.

## A server with no configuration

`redis-server` with no arguments starts with every setting at its default, on port 6379, in the foreground. Port 6379 is taken, so give it another one, and send it to the background with `--daemonize yes`:

```console runnable
$ mkdir -p ~/lab/r1

$ cd ~/lab/r1

$ redis-server --port 6390 --daemonize yes --logfile ~/lab/r1/redis.log

$ redis-cli -p 6390 PING
PONG
```

Every setting in the configuration file can be given on the command line as `--name value`. `redis-cli -p 6390` connects to that port instead of 6379. Ask it where it keeps its data and what it loaded:

```console runnable
$ redis-cli -p 6390 CONFIG GET dir
1) "dir"
2) "/home/learner/lab/r1"

$ redis-cli -p 6390 DBSIZE
(integer) 0

$ redis-cli -p 6390 MODULE LIST
1) 1) "name"
   2) "vectorset"
   3) "ver"
   4) (integer) 1
   5) "path"
   6) ""
   7) "args"
   8) (empty array)
```

Its `dir` is the directory it was started in, `~/lab/r1`, because `dir` defaults to `./`. It holds no keys, and its only module is `vectorset`, which is compiled into the server. The query engine, JSON, time series and the probabilistic types come from `loadmodule` lines in the packaged configuration, and a server started without that file has none of them. That is worth remembering when a test server says `ERR unknown command 'FT.SEARCH'`.

## The start-up log

```console runnable
$ cat ~/lab/r1/redis.log
11748:C 13 Nov 2026 08:55:05.753 * oO0OoO0OoO0Oo Redis is starting oO0OoO0OoO0Oo
11748:C 13 Nov 2026 08:55:05.753 * Redis version=8.10.3, bits=64, commit=00000000, modified=1, pid=11748, just started
11748:C 13 Nov 2026 08:55:05.753 * Configuration loaded
11748:M 13 Nov 2026 08:55:05.754 * monotonic clock: ARM CNTVCT @ 24 ticks/us
11748:M 13 Nov 2026 08:55:05.755 # Failed to write PID file: Permission denied
11748:M 13 Nov 2026 08:55:05.755 * Running mode=standalone, port=6390.
11748:M 13 Nov 2026 08:55:05.755 * Server initialized
11748:M 13 Nov 2026 08:55:05.755 * Ready to accept connections tcp
11748:M 13 Nov 2026 08:55:05.755 # WARNING: Redis does not require authentication. Redis will accept connections from any local client.
```

Each line starts with the process ID, a role letter, the time and a level mark. The role is `C` for the parent before it is up and `M` for the main process (a replica would show `S`, a child process saving a snapshot `C`). The mark is `#` for warnings, `*` for notices, `-` for verbose and `.` for debug.

The lines say, in order: Redis is starting, with its version, its bits and its PID; the configuration is loaded; the monotonic clock it uses for timing; a warning that it could not write its PID file; that it runs in standalone mode on port 6390; `Ready to accept connections tcp`; and a warning that it accepts clients with no password.

The PID-file warning is because `--daemonize yes` with no `pidfile` writes to `/var/run/redis_6390.pid`, and the learner cannot write there. Give a daemonized server `--pidfile` in a directory it owns, as `rlab` does. On many Linux machines a warning about `vm.overcommit_memory` appears here too: Redis wants the kernel to allow the memory a snapshot's fork may need, which the persistence module explains.

## A file, then overrides

A real server reads a configuration file. Write a small one and start a second server with it:

```console runnable
$ mkdir -p ~/lab/r2

$ printf 'port 6391\ndaemonize yes\ndir /home/learner/lab/r2\nlogfile /home/learner/lab/r2/redis.log\nmaxmemory 50mb\n' > ~/lab/r2/r2.conf

$ redis-server ~/lab/r2/r2.conf --maxmemory 80mb

$ redis-cli -p 6391 CONFIG GET maxmemory
1) "maxmemory"
2) "83886080"
```

The file said `50mb`, the command line said `80mb`, and the server uses 80 MB: options on the command line come after the file and override it. The file's path has to be the first argument. 83886080 is 80 times 1024 times 1024, because in Redis's configuration `mb` means mebibytes (`50mb` is 52428800), while `50m` without the `b` means 50,000,000 bytes.

## From standard input

`redis-server -` reads the configuration from standard input, which lets a script start a server without writing a file:

```console runnable
$ printf 'port 6392\ndaemonize yes\nsave ""\nappendonly no\n' | redis-server - --dir /home/learner/lab/r2
11770:C 13 Nov 2026 08:55:05.946 * Reading config from stdin

$ redis-cli -p 6392 CONFIG GET save
1) "save"
2) ""
```

`save ""` turns snapshots off, which suits a throwaway server, and the course's `rlab server` starts its servers this way: no snapshots and no AOF, unless a lesson asks for them.

## Stop what you started

```console runnable
$ redis-cli -p 6390 SHUTDOWN

$ redis-cli -p 6391 SHUTDOWN

$ redis-cli -p 6392 SHUTDOWN

$ ps -o pid,args -C redis-server
    PID COMMAND
  11714 redis-server 127.0.0.1:6379
```

`SHUTDOWN` stops a server cleanly, saving first if it has save points, and the connection closes with no reply, so redis-cli prints nothing for it. Only the sandbox's own server is left. The shutting-down lesson covers its options.

## rlab

Starting servers by hand is the point of this lesson. Later lessons use the course's helper instead, which does the same in one line and waits until the server answers:

```console runnable
$ rlab server 6393
server 6393

$ rlab status
master 6393

$ rlab stop

$ rlab status
```

`rlab server` starts one with the modules loaded, its data in `/var/lib/rlab/6393`, no snapshots and no AOF. `rlab stop` stops everything it started.

```mistakes
- **Starting a test server and expecting FT.SEARCH or JSON.SET.** The modules are loaded by the packaged configuration. A bare `redis-server` has none: give it `--loadmodule` lines or start it from a copy of the file.
- **Putting the configuration file after an option.** The file must be the first argument; options after it override it.
- **Reading `50m` as 50 MB of mebibytes.** `50m` is 50,000,000 bytes, and `50mb` is 50 times 1024 times 1024.
- **Leaving `dir` at its default.** A server started in your home writes `dump.rdb` there. Give each server its own `dir`.
- **Running two servers on one port.** The second fails with `Address already in use` in its log, and with `--daemonize yes` that is the only place it says so.
```

## Practice

```quiz
id: start-override
question: r.conf says maxmemory 10mb, and you run redis-server r.conf --maxmemory 20mb. What is maxmemory?
options:
  - text: 20mb, because options on the command line come after the file and override it
    correct: true
  - 10mb, because the file wins
  - The server refuses to start
  - 30mb
explain: The server applies the file first and then each --name value, so the command line wins.
```

```quiz
id: start-no-modules
question: You start redis-server --port 7777 and FT.CREATE fails with unknown command. Why?
options:
  - FT.CREATE needs a password
  - text: The modules are loaded by the packaged configuration's loadmodule lines, and this server read no file
    correct: true
  - The query engine only works on port 6379
  - FT.CREATE was removed in Redis 8
explain: Start it with the packaged file, or pass --loadmodule for each module it needs.
```

```task
id: start-own-server
title: A server of your own
goal: |
  Start a server in the background on port 6400 whose data directory is `~/lab/r6400` and whose `maxmemory` is `64mb`, and leave it running.
setup: mkdir -p /home/learner/lab/r6400
hints:
  - '`redis-server --port 6400 --daemonize yes --dir ~/lab/r6400 --maxmemory 64mb`'
  - 'Check it with `redis-cli -p 6400 CONFIG GET dir`.'
checks:
  - name: a server answers on 6400
    run: |
      i=0; until redis-cli -p 6400 PING >/dev/null 2>&1 || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
      redis-cli -p 6400 --raw PING
    expect: PONG
  - name: its dir is ~/lab/r6400
    run: redis-cli -p 6400 --raw CONFIG GET dir | tail -1
    expect: /home/learner/lab/r6400
  - name: its maxmemory is 64mb
    run: redis-cli -p 6400 --raw CONFIG GET maxmemory | tail -1
    expect: "67108864"
solution: |
  redis-server --port 6400 --daemonize yes --dir ~/lab/r6400 --maxmemory 64mb
```

```task
id: start-from-file
title: Start one from a file
goal: |
  `~/lab/r6401/r.conf` holds a configuration for a server on port 6401. Start a server from it, with one change made on the command line rather than in the file: `databases` must be `4`. Leave the file as it is.
setup: |
  mkdir -p /home/learner/lab/r6401
  printf 'port 6401\ndaemonize yes\ndir /home/learner/lab/r6401\nlogfile /home/learner/lab/r6401/redis.log\ndatabases 16\n' > /home/learner/lab/r6401/r.conf
hints:
  - 'The file comes first, then `--databases 4`.'
checks:
  - name: a server answers on 6401 with 4 databases
    run: |
      i=0; until redis-cli -p 6401 PING >/dev/null 2>&1 || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
      redis-cli -p 6401 --raw CONFIG GET databases | tail -1
    expect: "4"
  - name: the file still says 16
    run: grep '^databases' /home/learner/lab/r6401/r.conf
    expect: databases 16
solution: |
  redis-server ~/lab/r6401/r.conf --databases 4
```
