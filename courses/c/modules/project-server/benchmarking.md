---
id: benchmarking
title: "Benchmarking"
summary: "Drive the finished server with redis-benchmark, read its throughput and latency percentiles, see why pipelining changes the numbers, and check the server is still correct afterwards."
minutes: 20
objectives:
  - "Run redis-benchmark against the server and read its requests per second and latency percentiles"
  - "Explain why more clients and pipelining raise throughput, by the system calls they save"
  - "Verify the server is still correct after a benchmark, instead of asserting on the numbers"
sources:
  - title: "Redis benchmark"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/benchmarks/
  - title: "epoll(7)"
    url: https://man7.org/linux/man-pages/man7/epoll.7.html
  - title: "strace(1)"
    url: https://man7.org/linux/man-pages/man1/strace.1.html
resources:
  - title: "redis-benchmark"
    url: https://redis.io/docs/latest/operate/rs/references/cli-utilities/redis-benchmark/
    kind: reference
    note: "The options this lesson uses (-n, -c, -P, -r, -t) and how to read the report."
---

The server is finished. It speaks RESP, serves five data types, delivers messages, snapshots and
logs. Whether it is fast is a separate question, and the only honest way to answer it is to
measure. `redis-benchmark` ships with Redis and speaks the same protocol as `redis-cli`, so it
drives your server exactly as it drives the real one. This lesson reads its report, finds out what
the numbers depend on, and keeps the one rule of benchmarking that matters here. A benchmark is a
load, not a test.

## What the tool does

`redis-benchmark` opens several connections and sends a fixed number of commands, timing each
reply. A handful of options shape the load:

```text
-n 50000    total requests, split across all the clients
-c 20       parallel client connections
-P 16       pipeline: send 16 commands before waiting for any reply
-r 5000     random keys: replace __rand_int__ with a number below 5000
-t set,get  which commands to run
--csv       print one clean line per test (the default draws a progress bar)
```

With the task below finished, build the server with `cy-build .`, start it, and point the tool at
it. The port is the one you pass to `prog`:

```console
$ ./prog 7810 &
[1] 96532
listening on 127.0.0.1:7810
$ redis-benchmark -p 7810 -n 50000 -c 20 -t set,get --csv
WARNING: Could not fetch server CONFIG
"test","rps","avg_latency_ms","min_latency_ms","p50_latency_ms","p95_latency_ms","p99_latency_ms","max_latency_ms"
"SET","344827.59","0.033","0.008","0.031","0.055","0.063","0.199"
"GET","390624.97","0.029","0.008","0.031","0.039","0.047","0.383"
```

The warning is the tool asking the server `CONFIG GET` to learn its settings. The server answers
with the empty stub it has had since the first lesson, so the tool says it could not read them and
carries on. Everything after it is real, about 345 thousand `SET`s a second from one thread, which
is the epoll loop doing exactly what it was built to do. `cy-build` passes no `-O` flag, so this is
an unoptimized build, and the Mistakes box looks at what the build does to the numbers. Yours will
differ, because they depend on the machine and on what else it is doing.

## Reading the report

`rps` is requests per second. The latency columns are in milliseconds, and the order of the
columns teaches something. The *average* is the least useful, because one slow request hides in
it. The *percentiles* say what fraction of requests finished within a time. `p50` is the median,
so half of the requests were faster. `p99` says 99 of every 100 were faster, so it is the time a
request meets on a bad day. `max` is the single worst request.

For a server, the tail matters more than the middle. A page that makes a hundred calls meets the
`p99` about once on every load, so a server with a fine median and a bad `p99` feels slow. Here
the `p99` of `SET` is 0.063 ms against a median of 0.031, so the tail is about twice the middle,
which is ordinary for a single-threaded loop where a request sometimes waits behind another.

## Clients and pipelining

Two knobs raise the numbers, and they are not the same. First, clients, one connection against
fifty:

```console
$ redis-benchmark -p 7810 -n 50000 -c 1 -t set --csv | tail -1
WARNING: Could not fetch server CONFIG
"SET","41152.26","0.021","0.000","0.023","0.031","0.039","0.135"
$ redis-benchmark -p 7810 -n 50000 -c 50 -t set --csv | tail -1
WARNING: Could not fetch server CONFIG
"SET","349650.34","0.075","0.032","0.071","0.127","0.167","0.295"
```

The warning goes to standard error, so `tail -1` cannot remove it, and the last line of the report
is the `SET` row. One client is a conversation of send, wait, read, send. The server sits idle while the client's
packet crosses the loopback, so throughput is capped by the round trip. More clients overlap those
waits, and epoll serves whichever is ready. Eight times the throughput, and each request's
latency triples, because requests now queue behind each other.

Pipelining attacks the round trip itself:

```console
$ redis-benchmark -p 7810 -n 50000 -c 20 -P 16 -t set --csv | tail -1
WARNING: Could not fetch server CONFIG
"SET","1515151.50","0.190","0.048","0.175","0.319","0.391","0.447"
```

With `-P 16` each client writes sixteen commands before reading any reply, and the throughput is
about four times the 20-client run without it, one and a half million a second. The latency of a
request rises, because its reply waits for the rest of its batch. The server did not get faster at
executing `SET`. It did less work around it, and `strace` shows where. Run the server under
`strace -c` for 20 thousand `SET`s, once without and once with pipelining, and count its system
calls. `strace -c` writes its table when the traced program exits, so stop the server before you
read it:

```console
$ strace -c -e trace=read,write,epoll_wait,epoll_pwait -o st1.txt ./prog 7811 &
[2] 97622
listening on 127.0.0.1:7811
$ redis-benchmark -p 7811 -n 20000 -c 10 -P 1 -t set --csv | tail -1
WARNING: Could not fetch server CONFIG
"SET","5509.64","1.812","0.976","1.799","1.951","2.487","6.183"
$ kill %2
[2]  + 97622 terminated  strace -c -e trace=read,write,epoll_wait,epoll_pwait -o st1.txt ./prog 7811
$ cat st1.txt
% time     seconds  usecs/call     calls    errors syscall
------ ----------- ----------- --------- --------- ----------------
 48.52    0.135152           3     40014     20001 read
 46.15    0.128549           6     20002           write
  5.34    0.014862           3      4008         1 epoll_pwait
------ ----------- ----------- --------- --------- ----------------
100.00    0.278563           4     64024     20002 total
```

Then the same run with `-P 16` into `st16.txt`:

```console
$ strace -c -e trace=read,write,epoll_wait,epoll_pwait -o st16.txt ./prog 7811 &
[2] 97714
listening on 127.0.0.1:7811
$ redis-benchmark -p 7811 -n 20000 -c 10 -P 16 -t set --csv | tail -1
WARNING: Could not fetch server CONFIG
"SET","79681.28","2.008","1.056","1.839","3.095","3.887","7.367"
$ kill %2
[2]  + 97714 terminated  strace -c -e trace=read,write,epoll_wait,epoll_pwait -o st16.txt ./prog 7811
$ cat st16.txt
% time     seconds  usecs/call     calls    errors syscall
------ ----------- ----------- --------- --------- ----------------
 48.68    0.009373           3      2514      1251 read
 45.87    0.008833           7      1252           write
  5.45    0.001050           4       258         1 epoll_pwait
------ ----------- ----------- --------- --------- ----------------
100.00    0.019256           4      4024      1252 total
```

The trace names both `epoll_wait` and `epoll_pwait` because glibc's `epoll_wait` makes the
`epoll_wait` system call on x86, while Arm has only `epoll_pwait`, and these captures come from an
Arm machine. The `rps` numbers under `strace` are useless as speed, a few thousand a second,
because `strace` stops the server at every system call. Count with it, never time with it.

Twenty thousand `write`s became 1252. With `-P 1` the server answers every command with its own
`write`. With `-P 16` one `read` brings in a pipeline of frames, the parser loop from the
event-loop lesson parses all of them from the client's buffer, their replies pile up in the output
buffer, and one `write` sends them together. A system call costs far more than parsing a `SET`, so
the program that makes fewer of them wins. The `errors` on `read` are the `EAGAIN` the loop
expects, because it reads until the socket is empty. This is also why `MSET` and `MGET` exist. One
command carrying many keys is the same saving, done in the protocol instead of in the client's
buffering. The task below
finishes them.

## A benchmark leaves data behind

Every request the tool sends changes the server. Without `-r` it writes one key, so `DBSIZE` stays
tiny. With `-r` it writes a different key each time:

```console
$ redis-cli -p 7810 dbsize
(integer) 1
$ redis-cli -p 7810 flushall
OK
$ redis-benchmark -p 7810 -n 20000 -c 20 -r 5000 -t set --csv >/dev/null 2>&1
$ redis-cli -p 7810 dbsize
(integer) 4911
$ kill %1
[1]  + 96532 terminated  ./prog 7810
```

That count is not 5000, because 20 thousand random draws from 5000 values leave some values
unpicked, about 90 on average. It also means you cannot assert on it, but you can assert on a
count that has no randomness. The one-key run above always ends with `DBSIZE` 1. A server that survived the load
should answer the same questions afterwards as before, and that is the part worth checking.

## Never assert on the numbers

The throughput above would differ on your machine, differ on the next run, and differ with what else
the machine was doing. A test that says "at least 100,000 requests per second" passes on a fast
laptop and fails in a busy CI container, which teaches the team to ignore it. So the graded checks
here never read `rps`. They run a benchmark as a load and then assert on *correctness*. The
server is alive, a key written before the load is still readable, and a command that touches the
keys the benchmark made returns what it should. If a performance claim must be tested, test a
property that does not depend on the clock, such as the system-call count above, or the instruction
counts `cy-count` reports in the performance module.

```quiz
id: benchmarking-requests
question: "You run `redis-benchmark -n 1000 -c 5 -P 10 -t set`. How many SET requests does the server execute in total?"
options:
  - text: "1000: -n is the total across all clients, however they are spread and pipelined."
    correct: true
    why: "-n counts every request in the run. The 5 clients share them, and -P only changes how many are in flight at once."
  - text: "5000: each of the 5 clients sends 1000."
    why: "-n is the grand total, not per client, so each client sends about 200."
  - text: "10000: each request is sent 10 times by the pipeline."
    why: "Pipelining batches distinct requests into one write and does not repeat them."
  - text: "50: 5 clients each send one batch of 10."
    why: "A batch is 10 requests, but the run keeps sending batches until 1000 requests are done."
explain: "-n is the total number of requests. -c splits them over connections and -P lets each connection keep 10 outstanding, so the count stays 1000 and only the timing changes."
```

```quiz
id: benchmarking-pipeline
question: "Pipelining with -P 16 raised throughput about fourfold on the same server code. What is the main reason?"
options:
  - text: "The server made far fewer read and write system calls, because one read held many commands and one write sent their replies."
    correct: true
    why: "strace showed 20002 writes become 1252. Each system call costs far more than parsing a command."
  - text: "The server executes SET faster when commands arrive together."
    why: "Execution time per command is unchanged. The saving is in the work around it, the system calls and the round trips."
  - text: "The kernel compresses pipelined packets."
    why: "TCP does no such thing. The gain is fewer, larger reads and writes."
  - text: "redis-benchmark stops measuring the replies when pipelining."
    why: "It still times every reply. The numbers are real, which is what makes the effect worth understanding."
explain: "Running a SET takes less time than the system calls around it. With pipelining one read brings in many frames and one write carries many replies, so the same work needs a fraction of the calls."
```

```quiz
id: benchmarking-assert
question: "After a benchmark run, which assertion belongs in an automated test of the server?"
options:
  - text: "A key written before the run still reads back, and DBSIZE is the count the load must have produced."
    correct: true
    why: "Those results are deterministic. They prove the load did not corrupt or drop data."
  - text: "The SET throughput is at least 300000 requests per second."
    why: "Throughput varies with the machine and the moment, so this fails randomly on a busy host."
  - text: "The p99 latency is below 0.05 ms."
    why: "A latency bound is a timing claim, as unstable as a throughput one."
  - text: "The benchmark prints exactly the same report on every run."
    why: "No two runs print the same numbers, so an exact comparison always fails."
explain: "A load test's numbers are measurements, not results. What a test can pin down is that the server is correct under load. It answers, keeps earlier data, and holds the count the commands imply."
```

## The task

The tool has a `-t mset` test of ten keys per request, and until now the server answered it with an
error. `MSET` and `MGET` are the commands that put many keys in one round trip, and they are
stubs in `commands.c`. Implement them, then confirm the server still behaves after a pipelined
benchmark.

```task
id: build-mset-mget
title: Implement MSET and MGET, then load the server
goal: |
  In `~/lab/project-server/server`, `cmd_mset` and `cmd_mget` in `commands.c` answer with an error.
  Implement them:

  - `MSET key value [key value ...]`, which sets every pair, replies `OK`, and marks the command a
    write so the AOF logs it, with an odd number of arguments a wrong-arity error
  - `MGET key [key ...]`, which replies an array with the string value of each key, or nil for a
    missing key or one that is not a string

  The check writes keys, runs a pipelined `redis-benchmark` against the server, then reads the keys
  back. It never looks at the throughput.
hints:
  - "`db_set_obj` with a fresh `obj_string` replaces any old value, and frees it for you."
  - "`MGET` always replies an array of `argc - 1` items, so use `reply_array`, then `reply_bulk` or `reply_nil` per key."
  - "`MSET` is a write: bump `*c->dirty` and set `c->is_write = true`, or the AOF never sees it."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/benchmarking.sh
  prepare_benchmarking
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: MSET and MGET answer through redis-cli
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7812 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7812 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7812 mset a 1 b 2
      redis-cli -p 7812 mget a missing b
      redis-cli -p 7812 mset odd
      kill $p 2>/dev/null
    expect: |
      OK
      1

      2
      ERR wrong number of arguments for 'mset' command
  - name: the server is still correct after a pipelined benchmark
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7813 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7813 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7813 mset k1 v1 k2 v2 >/dev/null
      timeout 30 redis-benchmark -p 7813 -n 5000 -c 10 -P 8 -t set,get,mset -q >/dev/null 2>&1
      echo "bench-exit=$?"
      redis-cli -p 7813 mget k1 k2
      redis-cli -p 7813 dbsize
      kill $p 2>/dev/null
    expect: |
      bench-exit=0
      v1
      v2
      3
solution: |
  @include shared/benchmarking.sh
  solve_benchmarking
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
Benchmarking a build you would not ship gives numbers about the build, not the design. Compile the
server with `-O0 -fsanitize=address,undefined` and again with `-O2`, run the same `SET` and `GET`
load against each, and the sanitizer build reports the slower server:

```console
$ gcc -std=c23 -O2 resp.c db.c skiplist.c aof.c commands.c main.c -o prog-o2
$ gcc -std=c23 -O0 -g -fsanitize=address,undefined resp.c db.c skiplist.c aof.c commands.c main.c -o prog-asan
$ ./prog-o2 7803 &
[1] 97247
listening on 127.0.0.1:7803
$ redis-benchmark -p 7803 -n 20000 -c 20 -t set,get --csv 2>/dev/null
"test","rps","avg_latency_ms","min_latency_ms","p50_latency_ms","p95_latency_ms","p99_latency_ms","max_latency_ms"
"SET","294117.62","0.038","0.008","0.039","0.063","0.087","0.167"
"GET","370370.38","0.030","0.008","0.031","0.039","0.063","0.119"
$ kill %1
[1]  + 97247 terminated  ./prog-o2 7803
$ ./prog-asan 7803 &
[1] 97298
listening on 127.0.0.1:7803
$ redis-benchmark -p 7803 -n 20000 -c 20 -t set,get --csv 2>/dev/null
"test","rps","avg_latency_ms","min_latency_ms","p50_latency_ms","p95_latency_ms","p99_latency_ms","max_latency_ms"
"SET","240963.86","0.071","0.016","0.071","0.127","0.175","0.271"
"GET","357142.84","0.050","0.024","0.047","0.071","0.087","0.135"
$ kill %1
[1]  + 97298 terminated  ./prog-asan 7803
```

The sanitizer build nearly doubles the median `SET` latency, from 0.039 ms to 0.071, yet the code
is identical. The `-O2` build is not faster than the unoptimized `prog` from earlier, because a
request here spends most of its time in system calls, which the compiler cannot speed up. Two
more habits spoil a benchmark the same way. One is running the load generator on the same cores
as the server without noticing, so it competes with the thing it measures. The other is quoting
the best of several runs. Measure the build you would deploy, say how the load was generated, and report the spread of
several runs, never one number.
````
