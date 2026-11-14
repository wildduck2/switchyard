---
id: redis-benchmark
title: redis-benchmark
summary: "Measure a server with redis-benchmark: its built-in tests, clients and requests, value sizes and random keys, pipelining, threads, CSV output, and any command you give it. Read the full latency distribution of a run, see what pipelining does to throughput, and learn the traps that make benchmark numbers lie."
minutes: 40
objectives:
  - Run chosen tests with -t, and size a run with -n, -c, -d and -r
  - 'Read a run''s full output: throughput, latency percentiles and the summary'
  - Measure what pipelining does with -P, and benchmark any command
  - Avoid the usual benchmark traps
sources:
  - title: "Redis benchmark"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/benchmarks/
  - title: "Optimizing Redis"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/
---

## A first run

`redis-benchmark` opens many connections to a server and sends them commands as fast as it can. Its defaults are 50 clients and 100000 requests per test, over a suite of tests. This lab shares its machine with other sandboxes, so keep runs small. While it runs, it redraws a progress line with carriage returns; the function `bench` drops those lines and the blank ones, to keep the output readable here:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ bench() { redis-benchmark -p 6400 "$@" | tr '\r' '\n' | grep -v -e 'rps=' -e '^ *$'; }

$ bench -q -n 20000 -t set,get,incr,lpush,hset
SET: 145985.41 requests per second, p50=0.143 msec
GET: 181818.19 requests per second, p50=0.151 msec
INCR: 181818.19 requests per second, p50=0.143 msec
LPUSH: 186915.89 requests per second, p50=0.143 msec
HSET: 186915.89 requests per second, p50=0.143 msec
```

`-t` picks tests from the suite, and `-q` prints one line each: requests per second, and the median latency. The numbers on this shared machine move from run to run by tens of percent, so compare runs made one after the other, never numbers from different days or machines.

## The full report

Without `-q`, each test gets a report. Run `GET` alone:

```console runnable
$ bench -n 20000 -t get
====== GET ======
  20000 requests completed in 0.11 seconds
  50 parallel clients
  3 bytes payload
  keep alive: 1
  host configuration "save": 
  host configuration "appendonly": no
  multi-thread: no
Latency by percentile distribution:
0.000% <= 0.039 milliseconds (cumulative count 1)
50.000% <= 0.143 milliseconds (cumulative count 11301)
75.000% <= 0.151 milliseconds (cumulative count 15846)
87.500% <= 0.159 milliseconds (cumulative count 18272)
93.750% <= 0.167 milliseconds (cumulative count 19328)
96.875% <= 0.175 milliseconds (cumulative count 19731)
99.219% <= 0.191 milliseconds (cumulative count 19889)
99.609% <= 0.199 milliseconds (cumulative count 19949)
99.805% <= 0.207 milliseconds (cumulative count 19975)
99.902% <= 0.215 milliseconds (cumulative count 19985)
99.951% <= 0.223 milliseconds (cumulative count 19992)
99.976% <= 0.255 milliseconds (cumulative count 19996)
99.988% <= 0.263 milliseconds (cumulative count 19998)
99.994% <= 0.271 milliseconds (cumulative count 19999)
99.997% <= 0.279 milliseconds (cumulative count 20000)
100.000% <= 0.279 milliseconds (cumulative count 20000)
Cumulative distribution of latencies:
0.115% <= 0.103 milliseconds (cumulative count 23)
99.875% <= 0.207 milliseconds (cumulative count 19975)
100.000% <= 0.303 milliseconds (cumulative count 20000)
Summary:
  throughput summary: 183486.25 requests per second
  latency summary (msec):
          avg       min       p50       p95       p99       max
        0.142     0.032     0.143     0.167     0.183     0.279
```

- The header: requests, time, parallel clients, the value size (`3 bytes`, the default), whether connections are kept open, and the server's `save` and `appendonly` settings, since persistence changes the numbers.
- **Latency by percentile distribution**: each line says that a share of the requests took at most that long. The percentiles halve the remaining gap each time, so the tail, the slowest requests, gets the most lines.
- **Cumulative distribution of latencies**: the same data in fixed buckets.
- **Summary**: throughput, then average, minimum, median, 95th and 99th percentile, and maximum latency.

The tail matters more than the average: with 50 clients, a 99th percentile of 0.2 ms means one request in 100 waited that long.

## Sizing a run

```console runnable
$ bench -q -n 20000 -t set -d 3
SET: 185185.19 requests per second, p50=0.143 msec

$ bench -q -n 20000 -t set -d 10000
SET: 157480.31 requests per second, p50=0.167 msec

$ bench -q -n 20000 -t get -c 1
GET: 19102.20 requests per second, p50=0.047 msec

$ bench -q -n 20000 -t set -r 100000
SET: 183486.25 requests per second, p50=0.143 msec

$ redis-cli -p 6400 DBSIZE
(integer) 18125
```

- `-d` sets the value size in bytes: big values cost copying and network.
- `-c` sets the number of clients. One client waits for each reply before sending the next request, so its throughput is one over the round-trip time: far less than 50 clients get.
- `-r` makes the tests use random keys among that many, through `__rand_int__` in the key names: without it, every `SET` writes the same key. `DBSIZE` shows the keys `-r` spread the writes over.

## Pipelining

`-P` sends that many requests at once on each connection before reading the replies, which is **pipelining**, as the [[pipelining]] module showed:

```console runnable
$ for p in 1 4 16 64; do echo "-P $p: $(bench -q -n 50000 -t get -P $p | sed 's/.*: //')"; done
-P 1: 141242.94 requests per second, p50=0.183 msec
-P 4: 314465.41 requests per second, p50=0.255 msec
-P 16: 403225.81 requests per second, p50=0.343 msec
-P 64: 231620.36 requests per second, p50=7.063 msec
```

Throughput grows several times over: the server reads many commands per system call, and the round trips are shared. Past a point, the gain stops, and each request's latency grows, since it waits for its whole batch: here, at 64, throughput fell back and the median latency jumped. Pipelining is the biggest single speedup a client can make.

## Any command

After the options, `redis-benchmark` takes any command, and runs it instead of the suite. `__rand_int__` in an argument is replaced with a random number below `-r`:

```console runnable
$ bench -q -n 20000 -r 1000 HSET user:__rand_int__ name Tara visits 1
HSET user:__rand_int__ name Tara visits 1: 176991.16 requests per second, p50=0.151 msec

$ bench -q -n 20000 -r 1000 HINCRBY user:__rand_int__ visits 1
HINCRBY user:__rand_int__ visits 1: 175438.59 requests per second, p50=0.151 msec

$ bench -n 20000 -t get --csv | tail -2
"test","rps","avg_latency_ms","min_latency_ms","p50_latency_ms","p95_latency_ms","p99_latency_ms","max_latency_ms"
"GET","129870.13","0.198","0.096","0.191","0.247","0.287","0.759"
```

`--csv` writes one line per test for a spreadsheet or a script. Other options:

- `--threads` runs the benchmark itself on several threads, when one client process can't saturate a fast server.
- `--cluster` benchmarks a cluster, sending each command to its slot's node.
- `-l` loops forever, for a steady load while you watch something else, and `-I` opens idle connections.
- `-a`, `--user`, `--tls` and the TLS options connect as the [[security-and-acls]] module's servers require.

## Traps

The benchmark docs list the ways numbers lie:

- **The client is the bottleneck.** A single-threaded `redis-benchmark` on a slow machine measures itself. Watch its CPU, and use `--threads`.
- **The network isn't the one in production.** Over loopback, as here, round trips take microseconds; between machines, a few hundred. A benchmark on one machine says nothing about a network.
- **The workload isn't yours.** `SET` of 3-byte values on one key is no application. Benchmark your own commands, value sizes and key counts, with `-d`, `-r` and custom commands.
- **Comparing unlike runs.** Persistence, `maxmemory`, other processes, and even the order of tests change the numbers. Change one thing at a time.

```console runnable
$ rlab stop
```

```quiz
id: rb-q
question: "What does redis-benchmark -q -t set,get print?"
options:
  - text: "One line per test: requests per second and median latency"
    correct: true
  - "Nothing"
  - "The full latency distribution"
  - "Only errors"
explain: "Without -q, each test gets a full report."
```

```quiz
id: rb-tail
question: "Why look at the 99th percentile, not only the average?"
options:
  - text: "The slow tail is what some clients actually wait; an average hides it"
    correct: true
  - "The average is always wrong"
  - "Percentiles are faster to compute"
  - "redis-benchmark has no average"
explain: "The percentile lines halve the gap each time, so the tail gets the most detail."
```

```quiz
id: rb-c1
question: "Why does -c 1 give far less throughput than -c 50?"
options:
  - "The server limits single clients"
  - text: "One client waits for each reply before sending the next request, so it's bound by the round trip"
    correct: true
  - "-c 1 disables pipelining in the server"
  - "It uses a slower protocol"
explain: "More clients keep the server busy during each other's round trips."
```

```quiz
id: rb-r
question: "What does -r 100000 change?"
options:
  - text: "Tests use random keys among 100000, through __rand_int__, instead of one key"
    correct: true
  - "100000 requests"
  - "100000 clients"
  - "Values of 100000 bytes"
explain: "Without it, every SET writes the same key."
```

```quiz
id: rb-pipeline
question: "What does -P 16 do, and what's its cost?"
options:
  - text: "Sends 16 requests per connection before reading replies: throughput rises, and each request waits for its batch"
    correct: true
  - "Uses 16 threads"
  - "Runs 16 tests"
  - "Nothing in recent versions"
explain: "Past a point, larger batches only add latency."
```

```quiz
id: rb-traps
question: "A benchmark over loopback shows 0.1 ms latency. What does it say about production, where clients are on other machines?"
options:
  - "Production will see 0.1 ms"
  - text: "Little: round trips between machines take far longer than loopback"
    correct: true
  - "Production will be faster"
  - "Loopback is slower"
explain: "Benchmark in conditions like production, with your own workload."
```

```task
id: rb-pipeline-task
title: Measure pipelining
goal: |
  A server runs on 6400. Run `redis-benchmark` for `GET` alone, 20000 requests, pipelining 32 requests per connection, with one line of output per test, and save its output into `~/pipe.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  rm -f /home/learner/pipe.txt
hints:
  - "`-t get -n 20000 -P 32 -q`."
checks:
  - name: the file has a GET result
    run: "tr '\\r' '\\n' < ~/pipe.txt | grep -c '^ *GET: [0-9.]* requests per second'"
    expect: "1"
  - name: the server counted the GETs
    run: "redis-cli -p 6400 INFO commandstats | tr -d '\\r' | sed -n 's/^cmdstat_get:calls=\\([0-9]*\\),.*/\\1/p'"
    expect: "20000"
solution: |
  redis-benchmark -p 6400 -t get -n 20000 -P 32 -q > ~/pipe.txt
```
