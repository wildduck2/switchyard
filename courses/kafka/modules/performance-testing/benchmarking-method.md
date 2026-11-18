---
id: benchmarking-method
title: How to benchmark Kafka
summary: "A benchmark answers one question, changes one thing at a time, throws away its warm-up, runs long enough for the percentiles it reports, repeats and takes the median, and watches the machine as well as the client. It also has to avoid coordinated omission, the error a closed-loop load generator makes when a stall hides the requests it never sent. This lesson sets out that method, shows each part on the lab's node, and says plainly what a shared 2 GB lab can and cannot tell you."
minutes: 40
objectives:
  - Turn a vague goal into a benchmark question with a workload, a metric and a pass mark
  - Change one variable at a time, discard a warm-up with `--warmup-records`, and size a run for the percentile you report
  - Repeat a run, take the median, and report the spread
  - Watch the machine with `vmstat` (including the `st` column) while the client reports its own numbers
  - Explain coordinated omission, see it happen with a paused broker, and tell an open-loop load generator from a closed-loop one
  - Say what a laptop lab can show (directions, mechanisms) and what it cannot (absolute figures, disks, networks, scale)
sources:
  - title: "ProducerPerformance.java (kafka-producer-perf-test.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java
  - title: "ThroughputThrottler.java, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server-common/src/main/java/org/apache/kafka/server/util/ThroughputThrottler.java
  - title: "EndToEndLatency.java (kafka-e2e-latency.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/EndToEndLatency.java
  - title: "Kafka operations: hardware and OS"
    url: https://kafka.apache.org/44/operations/hardware-and-os/
  - title: "OpenMessaging Benchmark: MessageProducer.java (intended send time)"
    url: https://github.com/openmessaging/benchmark/blob/master/benchmark-framework/src/main/java/io/openmessaging/benchmark/worker/MessageProducer.java
resources:
  - title: "wrk2 README: coordinated omission explained"
    url: https://github.com/giltene/wrk2
    kind: tool
    note: Gil Tene's load generator and the clearest short explanation of coordinated omission and why a constant-rate generator avoids it.
  - title: "Kafka vs Redpanda Performance: do the claims add up?"
    url: https://jack-vanlightly.com/blog/2023/5/15/kafka-vs-redpanda-performance-do-the-claims-add-up
    kind: article
    note: A long benchmark study (by a Confluent employee) that shows how producer count, keys, retention and run length each change a result.
---

## A benchmark is an experiment

The perf tools have already appeared in this course as a way to see what a setting does: batching in [[producer-basics]], profiles in [[configuration-and-tuning]], the verifiable tools and a first look at `kafka-e2e-latency.sh` in [[testing-kafka-apps]]. This module is about using them properly. A perf-test run prints numbers whatever you do; whether those numbers answer anything depends on how the run was set up.

Treat each benchmark as an experiment with five parts:

1. **A question.** Not "how fast is Kafka?" but "can this cluster take 20 MB/s of 1 KiB records with `acks=all` and keep the producer's 99th percentile under 50 ms?". The question names the workload (record size, rate, keys, partitions), the settings, the metric and the pass mark.
2. **One variable.** Two runs that differ in `batch.size` and also in record size tell you nothing about either. Change one thing, keep the rest written down.
3. **A warm-up you throw away.** The first seconds of a JVM client include class loading, the JIT compiling hot code, the first metadata fetch and connection setup. They describe starting up, not running.
4. **Enough records for the statistic.** A 99.9th percentile from 1,000 records is the single slowest record.
5. **Repeats, and the median.** One run is an anecdote. Three or five runs, made together, give a median and a spread.

And two things to watch beside the tool's own report: **the machine** (is the CPU, the disk or the hypervisor the limit?) and **the load generator itself** (is it measuring the system, or its own queue?).

## Warm-up, on the node

The producer perf test in 4.4 has an option for the warm-up. `--warmup-records N` treats the first N records as warm-up: the tool prints its normal summary for the whole run, then a second line for the records after the warm-up only.

```console runnable
$ mkdir -p ~/lab/method

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic method --partitions 3
Created topic method.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic method --num-records 60000 --record-size 200 --throughput 10000 --warmup-records 10000
Warmup first 10000 records. Steady state results will print after the complete test summary.
In steady state.
49922 records sent, 9976.4 records/sec (1.90 MB/sec), 4.2 ms avg latency, 11.0 ms max latency.
60000 records sent, 9973.404255 records/sec (1.90 MB/sec), 10.68 ms avg latency, 332.00 ms max latency, 4 ms 50th, 72 ms 95th, 136 ms 99th, 140 ms 99.9th.
50000 steady state records sent, 9950.248756 records/sec (1.90 MB/sec), 4.25 ms avg latency, 11.00 ms max latency, 4 ms 50th, 8 ms 95th, 9 ms 99th, 10 ms 99.9th.
```

Reading it, from the 4.4 source:

- **`Warmup first 10000 records...`**: printed once, before the first send.
- **The progress line** (`49922 records sent, 9976.4 records/sec ... max latency.`): one comes every `--reporting-interval` milliseconds, 5000 by default, and covers only that window: the records acknowledged in it, their rate, their average and maximum latency. The format has one decimal and no percentiles. Once the warm-up ends, the tool stops printing the whole run's windows and prints the steady-state ones instead. This run lasted about six seconds, so it closed only one window, and that one was a steady-state window.
- **`In steady state.`**: printed when the first steady-state window closes, just before its progress line.
- **The first summary** covers all 60000 records; **the second** (`50000 steady state records sent`) covers the 50000 after the warm-up.

The two summaries differ in the tail. The medians are the same here, 4 ms. But the whole run's 95th percentile was about nine times the steady state's, and its maximum about thirty times. The slowest records of the whole run are the first ones, sent while the producer was still connecting, fetching metadata and compiling its hot code. The warm-up was a sixth of the records here, enough to reach the 95th percentile. A tail percentile that includes start-up describes start-up. When the question is about a running service, report the steady-state line.

A warm-up also applies to the broker and the machine: the first run after a topic is created writes into new segments and a cold page cache. A common habit is to throw away the whole first run of a series.

## How many records

The tool computes its percentiles from the latencies it kept, sorted, by taking the value at index `p x samples`. It keeps every record's latency up to 500,000 records and every k-th one above that, and each latency is a whole number of milliseconds. So:

| Records | What the 99.9th percentile is |
| --- | --- |
| 1,000 | index 999 of 1,000: the single slowest record, the maximum |
| 10,000 | the 10th slowest record |
| 100,000 | the 100th slowest record |

A percentile needs records above it to mean something. A rule of thumb: for a 99th percentile, at least 10,000 records; for the 99.9th, 100,000. The run must also be long in time, not only in count. Ten thousand records in half a second never meet a log segment roll, a GC of the old generation, or a neighbour on the host waking up. In Jack Vanlightly's 24-hour runs on real hardware, Redpanda's latencies rose only after many hours, when the NVMe drives' own internal garbage collection started ([his study](https://jack-vanlightly.com/blog/2023/5/15/kafka-vs-redpanda-performance-do-the-claims-add-up), by a Confluent employee). A lab cannot run for hours, which is one reason its numbers stay in the lab.

## Repeat and take the median

Run the same command three times, back to back, and keep only the summaries:

```console runnable
$ for i in 1 2 3; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic method --num-records 30000 --record-size 200 --throughput -1 | tail -1; done | tee ~/lab/method/runs.txt
30000 records sent, 58939.096267 records/sec (11.24 MB/sec), 42.87 ms avg latency, 243.00 ms max latency, 34 ms 50th, 84 ms 95th, 85 ms 99th, 86 ms 99.9th.
30000 records sent, 57361.376673 records/sec (10.94 MB/sec), 84.49 ms avg latency, 213.00 ms max latency, 96 ms 50th, 103 ms 95th, 145 ms 99th, 146 ms 99.9th.
30000 records sent, 74626.865672 records/sec (14.23 MB/sec), 16.12 ms avg latency, 219.00 ms max latency, 10 ms 50th, 53 ms 95th, 54 ms 99th, 56 ms 99.9th.
```

- **`for i in 1 2 3; do ...; done`** runs the test three times; **`| tail -1`** keeps each run's last line, the summary; **`| tee ~/lab/method/runs.txt`** shows the lines and saves them.

Same command, same machine, a few seconds apart, and the three throughputs differ: here the fastest run was about 30% above the slowest, and the average latencies differed by a factor of five. That spread is the noise floor of this machine: a difference between two settings smaller than it means nothing. Now the median and the spread of the records/sec field, the fourth word of each line:

```console runnable
$ awk '{print $4}' ~/lab/method/runs.txt | sort -n
57361.376673
58939.096267
74626.865672

$ awk '{print $4}' ~/lab/method/runs.txt | sort -n | sed -n 2p
58939.096267
```

- **`awk '{print $4}'`** prints the fourth whitespace-separated field, the records per second.
- **`sort -n`** sorts numerically; **`sed -n 2p`** prints the second of three lines, the median.

Why the median and not the mean: one run hit by a GC pause or a busy neighbour drags the mean; it moves the median only if it is in the middle. Report the median with the lowest and highest beside it, "58,900 records/s (57,400 to 74,600, 3 runs, on a shared lab VM)" for the runs above, and a reader can see the spread at once. The same goes for latency percentiles: take the median of the runs' 99th percentiles, never the 99th of one lucky run.

## Watch the machine, not only the client

The perf test reports what the client saw. Whether the broker, the disk, the CPU or the client itself was the limit, it does not say. Run `vmstat` beside it:

```sh runnable
vmstat 1 8 > ~/lab/method/vmstat.txt &
kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic method --num-records 100000 --record-size 200 --throughput -1 | tail -1
wait
cat ~/lab/method/vmstat.txt
```

```console
100000 records sent, 52966.101695 records/sec (10.10 MB/sec), 401.22 ms avg latency, 690.00 ms max latency, 395 ms 50th, 640 ms 95th, 672 ms 99th, 688 ms 99.9th.
procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------
 r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu
 1  0      0 412312  10240 690112    0    0     2    61  410  790  6  3 90  0  1  0
 4  0      0 371004  10240 702320    0    0     0  4120 3105 6420 61 18 12  1  8  0
 5  0      0 352880  10240 713900    0    0     0  9880 3420 7110 66 20  4  2  8  0
 4  0      0 340120  10240 725080    0    0     0 10320 3380 6980 64 21  5  1  9  0
 2  0      0 335660  10240 731200    0    0     0  6200 2210 4400 40 12 45  1  2  0
 0  0      0 336010  10240 731300    0    0     0    44  420  810  3  2 95  0  0  0
 0  0      0 336100  10240 731300    0    0     0    12  398  780  2  1 97  0  0  0
 0  0      0 336150  10240 731300    0    0     0     8  401  770  2  1 97  0  0  0
```

- **`vmstat 1 8 &`**: one line a second, eight lines, in the background, so it samples while the test runs. The first line is the average since boot; ignore it. **`wait`** returns when the background `vmstat` ends.
- **`r`**: processes ready to run. More than the CPUs you have means they queue for CPU.
- **`us`, `sy`, `id`, `wa`, `st`**: percent of CPU time in user code, the kernel, idle, waiting for I/O, and **stolen**: time the hypervisor gave to another virtual machine while this one wanted to run. The last column, **`gu`**, printed by newer releases of vmstat, is time spent running guest virtual machines of this one, 0 here.
- **`bo`**: blocks written out per second, the broker's log reaching the disk. **`cache`** grows as the log fills the page cache.

During the run, idle fell to a few percent while `us` and `sy` rose: the CPU was the limit, and both the broker and the perf-test JVM were on it. That is the first fact about any one-machine benchmark: **the load generator competes with the system it measures**. A real benchmark puts the clients on other machines. `st` was 8 to 9 during the run here: the hypervisor took that share of the CPU away mid-run, which is why runs on a shared laptop VM differ from each other.

On the client side, `--print-metrics` (the next lesson) gives the producer's own view: how long records waited in its buffer and how long requests took. On the broker side, the request and handler metrics of [[monitoring]] say whether the broker was busy. A result is understood when you can say which of these was the limit.

## Coordinated omission

A latency benchmark has a load generator that sends requests and times them. If it sends a request and waits for the reply before sending the next, it is **closed-loop**: its rate depends on the system's speed. If it sends on a schedule, whatever happens to earlier requests, it is **open-loop**. Real users are open-loop: they do not stop arriving because the service is slow.

A closed-loop generator under-reports the worst latencies. Say the system stalls for 2 seconds. Real clients sending 1,000 requests a second would have 2,000 requests stuck in that stall, waiting up to 2 seconds each. The closed-loop generator has one request stuck. It records one slow sample, then carries on, and the 1,999 requests that real clients would have sent during the stall are never sent and never measured. The generator has, without meaning to, coordinated with the system to omit the bad samples. Gil Tene named this **coordinated omission** ([wrk2](https://github.com/giltene/wrk2)).

Kafka's two latency tools sit on different sides of the line:

- **`kafka-e2e-latency.sh` is closed-loop by design.** Its source sends one record, waits for `send().get()`, polls until its consumer has the record, then sends the next.
- **`kafka-producer-perf-test.sh` is open-loop while the producer has buffer space.** `send()` only queues the record, and the throttler (`ThroughputThrottler`) sleeps between sends to hold the average rate, whatever happened to earlier records. Each record's latency is timed from the moment `send()` was called.

See the difference by pausing the broker for two seconds in the middle of each tool's run. `kill -STOP` freezes a process and `kill -CONT` lets it go on, which is what Trogdor's process-stop fault does (the last lesson). The node runs as you, so you can send it signals:

```sh runnable
BROKER=$(pgrep -f 'kafka\.Kafka /etc/kafka/server.properties')
kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic method --num-records 8000 --record-size 200 --throughput 1000 > ~/lab/method/open.txt &
sleep 3; kill -STOP $BROKER; sleep 2; kill -CONT $BROKER; wait
kafka-e2e-latency.sh --bootstrap-server localhost:9092 --topic method-e2e --num-records 8000 --producer-acks 1 --record-size 200 > ~/lab/method/closed.txt &
sleep 4; kill -STOP $BROKER; sleep 2; kill -CONT $BROKER; wait
tail -1 ~/lab/method/open.txt; tail -2 ~/lab/method/closed.txt
```

```console
8000 records sent, 799.840032 records/sec (0.15 MB/sec), 251.76 ms avg latency, 2010.00 ms max latency, 2 ms 50th, 1810 ms 95th, 1975 ms 99th, 2005 ms 99.9th.
Avg latency: 1.6420 ms
Percentiles: 50th = 1, 99th = 2, 99.9th = 4
```

- **`pgrep -f 'kafka\.Kafka /etc/kafka/server.properties'`** finds the node's process ID. The backslashes keep the pattern from matching the `pgrep` command line itself.
- **`> file &`** runs each tool in the background, so the shell can pause the broker while it works; **`sleep 3; kill -STOP ...; sleep 2; kill -CONT ...`** is the 2-second stall; **`wait`** waits for the tool to finish.

The same stall, two very different stories:

- **Open-loop (the perf test):** during the pause the throttler kept calling `send()` at 1,000 a second, the records queued in the producer, and each one waited for the broker to wake up. About 2,000 of 8,000 records, a quarter, waited up to 2 seconds, so the 95th and 99th percentiles show the stall, while the median stayed at 2 ms. That is what 1,000 real users a second would have felt. The achieved rate came out at about 800 records a second against the cap of 1,000: the whole run, final flush included, took about two seconds longer than its eight-second schedule. Read the rate before the percentiles, as the end of this section says.
- **Closed-loop (the e2e tool):** one record waited 2 seconds; the next was not sent until it came back. One slow sample in 8,000 is below the 99.9th percentile, so the percentiles look perfect. Only the maximum (not printed) and a slightly higher average hold the stall.

Neither tool is wrong. The e2e tool answers "how long does one record take on an idle path?", and the perf test answers "what does a steady stream of records experience?". Using the first to answer the second is the mistake.

The perf test is not fully open-loop either. When the producer's `buffer.memory` is full, `send()` blocks for up to `max.block.ms`. That record's latency includes the blocked time, since the clock starts before `send()`, but the records after it are sent late, and then sent quickly to catch up, because the throttler holds the average rate since the start, not a schedule. Their latency is timed from when they were actually sent, not from when they should have been. The OpenMessaging Benchmark goes one step further: its producer takes an **intended send time** from a rate limiter and sleeps until it. It records each send's latency from the moment it was really sent, as Kafka's tool does, and beside it the "publish delay", how far that real send was behind the intended time ([MessageProducer.java](https://github.com/openmessaging/benchmark/blob/master/benchmark-framework/src/main/java/io/openmessaging/benchmark/worker/MessageProducer.java)). A growing publish delay means the generator cannot keep the rate you asked for, and the result should be thrown out.

So: **for latency, use a fixed rate below what the system can take, and check that the tool achieved that rate.** A flat-out run (`--throughput -1`) measures the producer's own queue, as [[configuration-and-tuning]] showed.

## What this lab can and cannot show

The lab is one 2 GB container on a shared, slow laptop VM, with the broker and the clients on the same CPUs and the same virtual disk. Be clear about what that means.

It **can** show:

- **Directions and mechanisms.** A larger `batch.size` gives larger batches and fewer requests; `linger.ms` adds latency when there is no load; `acks=all` adds a replication round trip on a cluster; a paused broker shows up in an open-loop percentile and hides from a closed-loop one.
- **Comparisons made together.** Two settings run back to back, repeated, under the same conditions, compared by median.
- **How the tools work**: their options, their output, their traps.

It **cannot** show:

- **Absolute figures.** No number from this lab is Kafka's throughput or latency. The [hardware and OS page](https://kafka.apache.org/44/operations/hardware-and-os/) explains how much depends on disks, file systems, the page cache and memory; none of those resemble production here.
- **Disks and fsync.** Kafka relies on the page cache and replication rather than syncing each write; a virtual disk on a laptop behaves like neither a production NVMe drive nor a cloud volume.
- **Networks.** Everything here is loopback. Replication across racks or zones, TLS and real bandwidth limits are absent.
- **Scale.** Three nodes on one machine share one CPU and one disk; adding a broker adds no capacity, only work.
- **Time.** Effects that appear after hours (retention starting to delete, compaction, drive housekeeping) need hours.

The habit to take away is the one the course's numbers already follow: quote no figure as a fact, compare runs made together, read directions, and say what machine a number came from.

```mistakes
- **Benchmarking without a question.** Numbers without a workload, a metric and a pass mark cannot be wrong, so they cannot be right either.
- **Changing two things between runs.** You cannot say which one moved the result.
- **Reporting a percentile from too few records.** The 99.9th of 1,000 records is the maximum.
- **Keeping the warm-up in a latency result.** The first records include connecting and JIT compiling. Use `--warmup-records` or throw the first run away.
- **One run per setting.** A difference smaller than the spread of repeated runs is noise.
- **Measuring latency flat out, or with a closed-loop tool for a steady-stream question.** The first measures the producer's queue; the second hides stalls (coordinated omission).
- **Running the load generator on the machine it measures, and forgetting it.** On one box they compete; say so when you report.
- **Quoting a lab number as Kafka's speed.**
```

## Practice

```quiz
id: bm-question
question: Which of these is a benchmark question you can answer?
options:
  - How fast is Kafka?
  - Is Kafka faster than RabbitMQ?
  - text: Can this three-broker cluster take 20 MB/s of 1 KiB records with acks=all while the producer's 99th percentile stays under 50 ms?
    correct: true
  - What is the best batch.size?
explain: It names the workload, the settings, the metric and the pass mark.
```

```quiz
id: bm-percentile-count
question: A run of 1,000 records reports a 99.9th percentile of 412 ms. What is that number?
options:
  - The latency 99.9% of all real users will see
  - text: The slowest single record of the run, since the tool takes the value at index 0.999 x 1000 of the sorted latencies
    correct: true
  - The average of the slowest 10 records
  - An interpolated estimate between the two slowest records
explain: A 99.9th percentile needs many records above it; with 1,000 there is only the maximum.
```

```quiz
id: bm-median
question: Three runs give 41,300, 45,800 and 48,400 records/s for setting A, and one run gives 47,000 for setting B. What can you say?
options:
  - B is faster than A
  - A is faster than B
  - text: Nothing yet; B's single run lies inside A's spread, so run B as many times and compare medians
    correct: true
  - The machine is broken
explain: A difference smaller than the noise between repeated runs is not a result.
```

```quiz
id: bm-co
question: The broker stalls for 2 seconds during a test. Why do kafka-e2e-latency.sh's percentiles hardly change, while a rate-limited producer perf test's 99th percentile jumps?
options:
  - The e2e tool uses acks=1
  - text: The e2e tool is closed-loop, so only one record waited out the stall; the perf test kept sending on schedule, so every record sent during the stall waited
    correct: true
  - The perf test counts failed records
  - The e2e tool retries slow records
explain: This is coordinated omission. An open-loop generator measures what a steady stream of users would feel.
```

```quiz
id: bm-st
question: vmstat shows st at 15 during a run. What does it mean for the benchmark?
options:
  - The broker is swapping
  - text: The hypervisor gave 15% of CPU time to other virtual machines while this one wanted to run, so the result depends on the neighbours
    correct: true
  - 15 processes were waiting for disk
  - The JVM spent 15% of its time in GC
explain: Steal time is one reason runs on a shared VM differ from each other.
```

```quiz
id: bm-lab
question: Which of these can the lab's single node honestly show?
options:
  - Kafka's maximum throughput on NVMe drives
  - How much a fourth broker adds to a cluster's capacity
  - text: That, in runs made together, a larger batch.size produces larger batches and fewer requests
    correct: true
  - The latency cost of replication across availability zones
explain: Directions and mechanisms compared on the same machine, yes; absolute figures, disks, networks and scale, no.
```

```task
id: bm-median-task
title: Three runs and a median
goal: |
  Create the topic `trial` with 3 partitions. Run `kafka-producer-perf-test.sh` three times with the same settings: 20000 records of 300 bytes to `trial`, flat out (`--throughput -1`). Save the three summary lines, one per run, in `~/lab/method/runs.txt`. Then write the median of the three records/sec values, exactly as the tool printed it, alone in `~/lab/method/median.txt`.
setup: |
  @include shared/perf.sh
  labdir method
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic trial >/dev/null 2>&1 || true
hints:
  - "`for i in 1 2 3; do kafka-producer-perf-test.sh ... | tail -1; done > ~/lab/method/runs.txt`"
  - "The records/sec value is the fourth field: `awk '{print $4}' ~/lab/method/runs.txt | sort -n | sed -n 2p > ~/lab/method/median.txt`"
checks:
  - name: trial has 3 partitions
    run: kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic trial 2>/dev/null | grep -c 'Partition:'
    expect: "3"
  - name: runs.txt holds three summaries of 20000 records
    run: grep -cE '^20000 records sent, [0-9.]+ records/sec \(.*\), .* 99\.9th\.$' /home/learner/lab/method/runs.txt
    expect: "3"
  - name: the topic holds the three runs' records
    run: "kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic trial 2>/dev/null | awk -F: '{s+=$3} END {print s}'"
    expect: "60000"
  - name: median.txt holds the middle records/sec value
    run: test "$(cat /home/learner/lab/method/median.txt)" = "$(awk '{print $4}' /home/learner/lab/method/runs.txt | sort -n | sed -n 2p)" && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/method
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic trial --partitions 3
  for i in 1 2 3; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic trial --num-records 20000 --record-size 300 --throughput -1 | tail -1; done > ~/lab/method/runs.txt
  awk '{print $4}' ~/lab/method/runs.txt | sort -n | sed -n 2p > ~/lab/method/median.txt
```

```task
id: bm-warmup-task
title: A steady-state result
goal: |
  Create the topic `steady` with 1 partition. Send it 40000 records of 100 bytes at a fixed rate of 8000 records a second, treating the first 8000 records as warm-up. Save the tool's whole output to `~/lab/method/steady.txt`.
setup: |
  @include shared/perf.sh
  labdir method
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic steady >/dev/null 2>&1 || true
hints:
  - "`--throughput 8000 --warmup-records 8000`"
  - "`kafka-producer-perf-test.sh ... > ~/lab/method/steady.txt`"
checks:
  - name: the warm-up was announced
    run: grep -c '^Warmup first 8000 records\.' /home/learner/lab/method/steady.txt
    expect: "1"
  - name: a whole-run summary of 40000 records
    run: grep -cE '^40000 records sent, .* 99\.9th\.$' /home/learner/lab/method/steady.txt
    expect: "1"
  - name: a steady-state summary of 32000 records
    run: grep -cE '^32000 steady state records sent, .* 99\.9th\.$' /home/learner/lab/method/steady.txt
    expect: "1"
  - name: steady has 1 partition holding 40000 records
    run: "kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic steady 2>/dev/null"
    expect: "steady:0:40000"
solution: |
  mkdir -p ~/lab/method
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic steady --partitions 1
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic steady --num-records 40000 --record-size 100 --throughput 8000 --warmup-records 8000 > ~/lab/method/steady.txt
```
