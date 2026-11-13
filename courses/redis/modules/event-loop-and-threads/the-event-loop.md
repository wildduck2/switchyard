---
id: the-event-loop
title: The event loop and its threads
summary: "See how one Redis process serves thousands of clients: a single main thread runs an event loop that waits on all sockets with epoll and executes one command at a time, so every command is atomic. Meet the other threads, background bio threads for slow cleanup and I/O threads that read and write sockets, by name in /proc, and read the loop's own counters in INFO."
minutes: 40
objectives:
  - 'Explain the event loop: epoll, file events for clients, time events for serverCron'
  - Show that commands from many concurrent clients execute one at a time, and why that makes each atomic
  - Name the server's threads and what each does, from /proc
  - Start a private server with I/O threads and read their work in `INFO threads`
  - Read the event loop's counters in `INFO stats` and the `hz` setting
sources:
  - title: "Redis reference"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/
  - title: "Redis internals"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/
  - title: "The event library"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/internals/internals-rediseventlib/
---

## One loop, many clients

A Redis server is one process, and its commands are executed by one **main thread**. That thread runs an **event loop** built on Redis's own small event library, `ae`:

1. Ask the kernel, through `epoll` on Linux, which sockets have something to do, waiting until one does or a timer is due.
2. For each client socket with data, read its bytes into the client's query buffer, parse whole commands, and **execute** them, appending each reply to the client's output buffer.
3. Before going back to sleep, write pending replies to the sockets, and do small jobs such as flushing the AOF buffer.
4. Run due **time events**, chiefly `serverCron`: expiring a sample of keys, updating statistics, closing timed-out clients, resizing hash tables, checking on child processes.

A command runs from start to finish before the next one starts. Nothing else can observe a half-done `INCR` or `LPUSH`, which is why single commands are atomic without locks, and why one slow command makes everyone wait (the next lesson).

```console runnable
$ redis-cli INFO server | grep -x 'multiplexing_api:.*\|hz:.*\|configured_hz:.*\|process_id:.*'
multiplexing_api:epoll
process_id:1030788
hz:10
configured_hz:10
```

`multiplexing_api:epoll` is the kernel interface the loop waits on. `hz:10` means `serverCron` runs ten times a second; raising it makes expiry and timeouts more prompt at the cost of more idle CPU.

## Concurrent clients, one at a time

Fire 400 `INCR`s from 20 clients at once:

```console runnable
$ redis-cli DEL loop:counter > /dev/null; seq 1 400 | xargs -P 20 -I{} redis-cli INCR loop:counter > /dev/null; redis-cli GET loop:counter
"400"
```

Twenty processes connected at the same time, yet the counter is exactly 400. The main thread executed the increments one after another, so no two read the same old value. The same holds for every single command; groups of commands need [[transactions]] or [[lua-scripting]] to be atomic together.

The loop keeps counters about itself:

```console runnable
$ redis-cli INFO stats | grep '^eventloop\|^instantaneous_eventloop\|^total_commands_processed'
total_commands_processed:412
eventloop_cycles:926
eventloop_duration_sum:49525
eventloop_duration_cmd_sum:1160
instantaneous_eventloop_cycles_per_sec:556
instantaneous_eventloop_duration_usec:29
eventloop_cycles_with_clients_processing:344
```

- **`eventloop_cycles`**: turns of the loop since start; an idle server turns about `hz` times a second, a busy one far more.
- **`eventloop_duration_sum`** and **`eventloop_duration_cmd_sum`**: microseconds spent in the loop, and the part of that spent executing commands.
- **`instantaneous_eventloop_duration_usec`**: how long a recent cycle took. If this grows to milliseconds, every client's latency grows with it.

## The other threads

One thread executes commands, but the process has more. Linux lists a process's threads under `/proc/<pid>/task`, each with its name in `comm`:

```console runnable
$ p=$(redis-cli INFO server | sed -n 's/^process_id:\([0-9]*\).*/\1/p'); for t in /proc/$p/task/*; do cat $t/comm; done | sort | uniq -c
      1 bio_aof
      1 bio_close_file
      1 bio_lazy_free
      1 iou-sqp-840001
      2 jemalloc_bg_thd
      1 redis-server
```

- **`redis-server`** is the main thread, the event loop.
- **`bio_close_file`**, **`bio_aof`** and **`bio_lazy_free`** are the background I/O threads. They take jobs that would stall the loop: closing a big file the kernel takes long to release, calling `fsync` on the append-only file, and freeing large values deleted with `UNLINK`, which a later module covers.
- **`jemalloc_bg_thd`** threads belong to the memory allocator, returning freed memory to the operating system in the background.
- Others come and go with what the server is doing. The query engine module starts threads named `workers-…` and `gc-…` once indexes are in use, and an `iou-sqp-…` thread is the kernel's side of an io_uring, an interface for asynchronous I/O.

## I/O threads

Reading requests from sockets and writing replies costs CPU too, and with many clients on a fast network it can saturate the main thread. **I/O threads** take that part off it: each client is assigned to one, which reads and parses its commands and writes its replies, while the main thread still executes every command. `io-threads` sets how many, counting the main thread, and can only be set at startup. This server has 1, so the main thread does everything:

```console runnable
$ redis-cli CONFIG GET io-threads
1) "io-threads"
2) "1"

$ redis-cli INFO threads
# Threads
io_thread_0:clients=1,reads=815,writes=407
```

A private server on another port, started with 4, shows the extra threads. It saves nothing, so it leaves no files behind:

```console runnable
$ mkdir -p ~/lab/io && redis-server --port 6391 --io-threads 4 --save '' --dir ~/lab/io --logfile ~/lab/io/log --daemonize yes; until redis-cli -p 6391 PING > /dev/null 2>&1; do sleep 0.1; done

$ p=$(redis-cli -p 6391 INFO server | sed -n 's/^process_id:\([0-9]*\).*/\1/p'); for t in /proc/$p/task/*; do cat $t/comm; done | sort | uniq -c
      1 bio_aof
      1 bio_close_file
      1 bio_lazy_free
      1 io_thd_1
      1 io_thd_2
      1 io_thd_3
      2 jemalloc_bg_thd
      1 redis-server

$ seq 1 300 | xargs -P 12 -I{} redis-cli -p 6391 INCR c > /dev/null; redis-cli -p 6391 INFO threads
# Threads
io_thread_0:clients=0,reads=0,writes=0
io_thread_1:clients=1,reads=325,writes=162
io_thread_2:clients=0,reads=182,writes=91
io_thread_3:clients=0,reads=98,writes=49

$ redis-cli -p 6391 SHUTDOWN NOSAVE
```

Three I/O threads, `io_thd_1` to `io_thd_3`, and the 300 short-lived clients spread across them, as did the `INFO` client itself; the main thread, `io_thread_0`, read and wrote nothing for clients. Each read counts a pass over a client's socket, so a client that sent one command shows a read or two and a write. The private server has no modules loaded, so no query engine threads. I/O threads pay off with many busy connections and large replies; for a handful of clients they add nothing, which is why the default is 1.

```mistakes
- **Thinking Redis is single-threaded.** Command execution is; the process also has background, allocator and optionally I/O threads.
- **Thinking I/O threads execute commands in parallel.** They read, parse and write; the main thread still executes one command at a time.
- **Expecting CONFIG SET io-threads to work.** It is fixed at startup.
- **Assuming atomicity across several commands.** Each command is atomic; a sequence needs MULTI or a script.
```

## Practice

```quiz
id: el-atomic
question: Why is a single INCR atomic even with thousands of clients?
options:
  - It takes a lock
  - text: The main thread executes one command at a time, start to finish
    correct: true
  - Each client has its own copy
  - I/O threads serialise it
explain: No other command runs in between.
```

```quiz
id: el-cron
question: What does hz control?
options:
  - The number of I/O threads
  - text: How many times a second serverCron runs its periodic work
    correct: true
  - The network buffer size
  - The command timeout
explain: Expiry sampling, statistics, timeouts.
```

```quiz
id: el-bio
question: What does the bio_lazy_free thread do?
options:
  - Executes commands
  - text: Frees large values deleted with UNLINK, off the main thread
    correct: true
  - Reads sockets
  - Writes the RDB file
explain: bio_aof fsyncs; bio_close_file closes files.
```

```quiz
id: el-io
question: What do I/O threads do?
options:
  - Execute commands in parallel
  - text: Read and parse requests and write replies for the clients assigned to them
    correct: true
  - Save snapshots
  - Run Lua scripts
explain: The main thread still executes every command.
```

```task
id: el-io-task
title: A server with I/O threads
goal: |
  Start a private Redis server on port 6392 with 3 I/O threads (counting the main thread), saving nothing, with its files and log in `/home/learner/lab/io2`, as a daemon. Leave it running.
setup: |
  redis-cli -p 6392 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/io2
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
hints:
  - "`redis-server --port 6392 --io-threads 3 --save '' --dir ~/lab/io2 --logfile ~/lab/io2/log --daemonize yes` after `mkdir -p ~/lab/io2`."
checks:
  - name: the server answers on 6392
    run: i=0; until redis-cli -p 6392 PING > /dev/null 2>&1 || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6392 PING
    expect: PONG
  - name: it runs 3 I/O threads
    run: redis-cli -p 6392 INFO threads | grep -c '^io_thread_'
    expect: "3"
  - name: it logs to the lab folder
    run: test -s /home/learner/lab/io2/log && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/io2
  redis-server --port 6392 --io-threads 3 --save '' --dir ~/lab/io2 --logfile ~/lab/io2/log --daemonize yes
```
