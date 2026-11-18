---
id: producer-perf-test
title: kafka-producer-perf-test.sh in depth
summary: "The producer perf test is the tool most Kafka benchmarks start from. Read all of its 4.4 options: the three payload sources, generated keys and the random seed, the rate cap, settings from properties and files and which wins, progress and summary lines and exactly how their numbers are computed, the producer's own metrics, and transactional runs. Then script a sweep over batch.size that writes one CSV row per run."
minutes: 45
objectives:
  - Choose a payload with `--record-size`, `--payload-file` with `--payload-delimiter`, or `--payload-monotonic`, and generate keys with `--key-distribution`, `--record-key-range` and `--random-seed`
  - Cap the rate with `--throughput` or run flat out with `-1`, and set `--reporting-interval`
  - Pass producer settings with `--command-property` and `--command-config`, knowing which wins and what the tool sets itself
  - Read every field of the progress and summary lines, and how the tool computes records/sec, MB/sec and the percentiles
  - Pick the producer metrics that explain a result from `--print-metrics`
  - Run transactional benchmarks with `--transactional-id` and `--transaction-duration-ms`
  - Write a sweep script that runs one test per `batch.size` and writes a CSV to ~/lab
sources:
  - title: "ProducerPerformance.java (kafka-producer-perf-test.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java
  - title: "ThroughputThrottler.java, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server-common/src/main/java/org/apache/kafka/server/util/ThroughputThrottler.java
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Monitoring: producer metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
---

## What the tool does

`kafka-producer-perf-test.sh` runs the class `org.apache.kafka.tools.ProducerPerformance`: one `KafkaProducer<byte[], byte[]>` in one thread, a loop that builds a record and calls `send()` with a callback, and a throttler that sleeps when the loop is ahead of the requested rate. The callback, when the broker acknowledges a record, records the time since `send()` was called. Everything the tool reports comes from those callbacks. [[producer-basics]] introduced its main options; this lesson reads the rest of its 4.4 source.

The options, all of them:

| Option | Default | What it does |
| --- | --- | --- |
| `--bootstrap-server` | | brokers; wins over `bootstrap.servers` from the other two sources |
| `--topic` | required | the topic; it must exist, or the broker's auto-creation makes it |
| `--num-records` | required | records to send; must be above 0 |
| `--record-size N` | one payload source is required | each value is N bytes of random capital letters, regenerated for every record |
| `--payload-file F` | | each value is a line (or delimited piece) of F, picked at random per record |
| `--payload-delimiter D` | `\n` | how F is split; ignored without `--payload-file` |
| `--payload-monotonic` | | each value is the record's number as text: `0`, `1`, `2`, ... |
| `--throughput R` | required | about R records a second; `-1` means no cap |
| `--command-property k=v ...` | | producer settings, several after one flag |
| `--command-config F` | | producer settings from a file |
| `--print-metrics` | off | flush, then print every producer metric at the end |
| `--transactional-id ID` | | turn transactions on with this ID |
| `--transaction-duration-ms N` | 3000 when transactions are on | commit after N ms |
| `--warmup-records N` | 0 | leave the first N records out of a second, steady-state summary |
| `--reporting-interval MS` | 5000 | how often a progress line is printed |
| `--key-distribution` | `none` | `none` (null keys), `range` (0, 1, 2, ... in turn) or `random` |
| `--record-key-range K` | | keys are integers from 0 to K-1; required with `range` or `random`, refused with `none` |
| `--random-seed S` | 0 | seed for random payloads, random keys and the picks from a payload file |

The old names `--producer-props` and `--producer.config` still work and print a deprecation line to stdout, which then lands in any file you save the output to. Use the new names.

## Payloads and keys

The three payload sources are exclusive: the tool refuses two of them, and refuses none.

- **`--record-size`** is the usual choice. The letters are random, so they compress about as well as random capital letters do, much better than encrypted data and much worse than real JSON. A codec comparison needs real data.
- **`--payload-file`** reads the file once at start, splits it, and picks a piece at random for each record. Give it samples of your real records, one per line, and the record size, compression ratio and batch fill match your workload.
- **`--payload-monotonic`** makes each value its record number, short and ordered: useful when you want to read the records back and check them.

```console runnable
$ mkdir -p ~/lab/perf

$ printf '%s\n' '{"order":1001,"sku":"A-17","qty":2,"price":19.90}' '{"order":1002,"sku":"B-03","qty":1,"price":5.25}' '{"order":1003,"sku":"A-17","qty":7,"price":19.90}' > ~/lab/perf/orders.json

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic perf --partitions 3
Created topic perf.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic perf --num-records 20000 --payload-file ~/lab/perf/orders.json --throughput -1
Reading payloads from: /home/learner/lab/perf/orders.json
Number of records read: 3
20000 records sent, 48661.800487 records/sec (2.26 MB/sec), 139.62 ms avg latency, 328.00 ms max latency, 133 ms 50th, 160 ms 95th, 162 ms 99th, 162 ms 99.9th.
```

- **`Reading payloads from:`** prints the file's absolute path; **`Number of records read: 3`** says how many pieces it found. Each record is one of the three, picked at random.
- The MB/sec counts value bytes only (`1024 x 1024` bytes to the MB), so short records give a small MB/sec at a high record rate: here about 49 bytes a record, the length of the JSON lines.

Keys matter because they decide partitions and so how batches fill. `--key-distribution range --record-key-range 100` sends the keys `0` to `99` in turn, as text; `random` picks one at random each time. With null keys (the default) the sticky partitioner fills one batch at a time, as [[producer-basics]] showed, which is the best case for batching. A workload with many keys spreads records across partitions and fills batches more slowly, which is one reason keyed benchmarks look slower: Jack Vanlightly found record keys changed results a great deal in his comparison ([part 4](https://jack-vanlightly.com/analyses/2023/5/15/kafka-vs-redpanda-performance-part-4-impact-of-record-keys), by a Confluent employee).

`--random-seed` (default 0) seeds the one generator behind the random payload letters, random keys and the line picked from a payload file, so two runs with the same seed send the same bytes in the same order. That makes runs repeatable; set different seeds when you want them to differ.

## The rate

`--throughput R` is a cap, not a promise. The throttler compares the average rate since the start with R and, if the loop is ahead, sleeps (in steps of at least 2 ms). If the producer cannot keep up, the tool just runs slower than R and says so in its records/sec. So the first thing to read in a capped run is whether the achieved rate matches the cap: if it does not, the system was saturated and the latency numbers describe a queue.

`--throughput -1` sends as fast as `send()` returns. Records pile up in the producer's buffer (`buffer.memory`, 32 MiB) faster than requests carry them away, `send()` blocks once the buffer is full, and the latency of each record is mostly its wait inside the producer. Flat-out runs answer "what is the most this producer can push?", never "what latency will records see?" (the first lesson of this module shows why).

## Settings, and which wins

Producer settings come from three places. In the 4.4 source, the tool builds them in this order, each step overwriting the one before:

1. the file given to `--command-config`;
2. each `k=v` of `--command-property`;
3. the tool's own: `ByteArraySerializer` for keys and values, `client.id=perf-producer-client` if you set none, `bootstrap.servers` from `--bootstrap-server`, and `transactional.id` when transactions are on.

So a property beats the file, and `--bootstrap-server` beats both. The tool splits each property on `=` and refuses one with a second `=` in it (`Invalid property`), so a value containing `=` (a SASL JAAS line) goes in the file.

```console runnable
$ printf '%s\n' 'linger.ms=50' 'batch.size=262144' 'compression.type=lz4' > ~/lab/perf/bulk.properties

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic perf --num-records 50000 --record-size 500 --throughput -1 --command-config ~/lab/perf/bulk.properties --command-property linger.ms=0 client.id=bulk-test --print-metrics | grep -E '^producer-metrics:(batch-size-avg|record-queue-time-avg|request-latency-avg|records-per-request-avg|bufferpool-wait-ratio|compression-rate-avg|io-wait-ratio):'
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

producer-metrics:batch-size-avg:{client-id=bulk-test}                            : 190886.511
producer-metrics:bufferpool-wait-ratio:{client-id=bulk-test}                     : 0.000
producer-metrics:compression-rate-avg:{client-id=bulk-test}                      : 0.996
producer-metrics:io-wait-ratio:{client-id=bulk-test}                             : 0.011
producer-metrics:record-queue-time-avg:{client-id=bulk-test}                     : 14.699
producer-metrics:records-per-request-avg:{client-id=bulk-test}                   : 568.182
producer-metrics:request-latency-avg:{client-id=bulk-test}                       : 14.511
```

- **The four `WARNING:` lines** come from the JVM, not from Kafka. With `compression.type=lz4` the lz4 library loads native code, recent Java releases warn when a library does that, and the warning goes to stderr, which the `grep` does not filter. It is harmless.
- **`--command-config ~/lab/perf/bulk.properties`** loads the throughput profile; **`--command-property linger.ms=0 client.id=bulk-test`**, two settings after one flag, overrides its `linger.ms` and names the client. The `{client-id=bulk-test}` tag on every metric shows the property was applied.
- **`--print-metrics`** flushes the producer, prints the summary, then every producer metric as `group:name:{tags} : value`, sorted by name. There are well over a hundred; the `grep` keeps the ones that explain a run.

Two of the values say something already. `compression-rate-avg` is 0.996: lz4 left the random letters almost exactly as big as they were, which is why a codec comparison needs real data. `bufferpool-wait-ratio` is 0.000: in this run `send()` never had to wait for buffer space.

The metrics that explain a result, from the [monitoring page](https://kafka.apache.org/44/operations/monitoring/):

| Metric | What it says |
| --- | --- |
| `batch-size-avg` | bytes per partition batch sent; compare with `batch.size` to see whether batches filled |
| `records-per-request-avg` | records per produce request; higher means fewer round trips |
| `record-queue-time-avg` | ms a batch waited in the accumulator; large in a flat-out run, near `linger.ms` in a quiet one |
| `request-latency-avg` | ms from sending a request to its reply: the broker and network part |
| `bufferpool-wait-ratio` | the share of time `send()` was blocked waiting for buffer space |
| `compression-rate-avg` | compressed size over uncompressed; lower is better |
| `io-wait-ratio` | the share of time the producer's network thread waited for the socket, idle |

A record's latency in the summary is roughly `record-queue-time` plus `request-latency`. When the first is large and the second small, the producer's queue is the bottleneck, not the broker: the usual picture of a flat-out run. A non-zero `bufferpool-wait-ratio` means `send()` blocked, so the run stopped being open-loop.

## The lines it prints

Every `--reporting-interval` ms (5000 by default) the tool prints a progress line for that window only:

```
253201 records sent, 50630.2 records/sec (24.14 MB/sec), 590.3 ms avg latency, 712.0 ms max latency.
```

- **`253201 records sent`**: records acknowledged in this window.
- **`50630.2 records/sec (24.14 MB/sec)`**: that count over the window's length; MB is value bytes over `1024 x 1024`.
- **`590.3 ms avg latency, 712.0 ms max latency`**: of the records acknowledged in the window.

At the end, one summary line for the whole run:

```
1000000 records sent, 50410.122595 records/sec (24.04 MB/sec), 601.87 ms avg latency, 802.00 ms max latency, 598 ms 50th, 700 ms 95th, 744 ms 99th, 790 ms 99.9th.
```

- **`1000000 records sent`**: records acknowledged without error. A failed send is printed as a stack trace and not counted, so a count below `--num-records` means errors.
- **records/sec, MB/sec**: over the time from creating the stats (just before the first send) to printing, which includes the final flush or close.
- **avg, max**: over every acknowledged record, in ms.
- **50th, 95th, 99th, 99.9th**: from the latencies kept, as whole ms. Up to 500,000 records every latency is kept; above that, one in every `num-records / 500000`, rounded down. The sorted array is read at index `p x samples`, so a percentile is always one of the recorded latencies.

Two consequences. Each latency is the difference of two millisecond clock readings, so one under 1 ms reads as `0 ms` (or `1 ms` when it crosses a tick of the clock), and on a fast path the low percentiles are coarse. And with `--warmup-records`, the steady-state summary follows the whole-run one, as the first lesson showed.

## Transactional runs

Transactions turn on when any of these is set: `--transactional-id`, `--transaction-duration-ms`, or `transactional.id` in the properties. The tool then calls `initTransactions()`, begins a transaction before the first record, and after each `send()` commits if `--transaction-duration-ms` (default 3000) has passed since the transaction began. The last open transaction is committed after the loop. With `--transaction-duration-ms` alone, the ID is `performance-producer-` and a random UUID.

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic perf --num-records 50000 --record-size 500 --throughput -1 | tail -1
50000 records sent, 42444.821732 records/sec (20.24 MB/sec), 314.15 ms avg latency, 475.00 ms max latency, 371 ms 50th, 469 ms 95th, 473 ms 99th, 474 ms 99.9th.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic perf --num-records 50000 --record-size 500 --throughput -1 --transactional-id perf-tx --transaction-duration-ms 100 | tail -1
50000 records sent, 57208.237986 records/sec (27.28 MB/sec), 66.02 ms avg latency, 164.00 ms max latency, 74 ms 50th, 114 ms 95th, 162 ms 99th, 163 ms 99.9th.

$ kafka-transactions.sh --bootstrap-server localhost:9092 list
TransactionalId	Coordinator	ProducerId	TransactionState	
perf-tx        	1          	3         	CompleteCommit  	
```

- **`--transactional-id perf-tx --transaction-duration-ms 100`**: transactions with that ID, one commit about every 100 ms, so about ten a second.
- **`kafka-transactions.sh list`** shows the ID with its last state, `CompleteCommit` ([[transactions-and-exactly-once]]).

Each commit is a round of requests to the transaction coordinator and markers written to every partition the transaction touched, and the producer waits for it: `commitTransaction()` flushes and blocks. Short transactions mean more of that per record. Raise `--transaction-duration-ms` and the cost per record falls, while a `read_committed` consumer waits longer to see each record. That trade is the question a transactional benchmark answers.

On this run the transactions made no clear difference to throughput. The transactional run was in fact about a third faster, but that is about the spread the first lesson saw between three identical runs, so one pair of runs cannot say which is faster. Its average latency was about a fifth of the plain run's, and that has a cause: every commit flushes, so the flat-out loop stops every 100 ms until everything sent so far is acknowledged, and no record waits behind more than about 100 ms of others in the producer's buffer.

## A sweep, as a script

A single comparison is two commands. A sweep, the same test over a range of values, belongs in a script that writes a CSV: one row per run, the variable in the first column, the summary's fields in the rest. Then the results can be sorted, plotted or compared with the next machine's.

```sh runnable
mkdir -p ~/lab/perf
cat > ~/lab/perf/sweep.sh <<'EOF'
#!/bin/bash
# sweep.sh TOPIC: one flat-out producer perf test per batch.size, written as CSV rows.
topic=${1:-sweep}
out=~/lab/perf/sweep.csv
echo 'batch_size,records,records_per_sec,mb_per_sec,avg_ms,max_ms,p50_ms,p95_ms,p99_ms,p999_ms' > "$out"
for bs in 16384 65536 262144; do
  line=$(kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic "$topic" \
    --num-records 30000 --record-size 500 --throughput -1 \
    --command-property batch.size=$bs linger.ms=20 | tail -1)
  echo "$line" | awk -v bs="$bs" '{gsub(/[(),]/, ""); print bs "," $1 "," $4 "," $6 "," $8 "," $12 "," $16 "," $19 "," $22 "," $25}' >> "$out"
done
EOF
chmod +x ~/lab/perf/sweep.sh
```

- **`cat > file <<'EOF' ... EOF`** writes the script; the quotes around `EOF` stop the shell from expanding `$topic` and the rest while writing it.
- **`for bs in 16384 65536 262144`**: the variable and its values; everything else stays fixed, including `linger.ms=20`, so batches have time to fill.
- **`tail -1`** keeps the summary. **`gsub(/[(),]/, "")`** strips the brackets and commas, so the summary splits into fields: `$1` records, `$4` records/sec, `$6` MB/sec, `$8` avg, `$12` max, `$16` 50th, `$19` 95th, `$22` 99th, `$25` 99.9th.

Run it on a fresh topic and read the file:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sweep --partitions 3
Created topic sweep.

$ ~/lab/perf/sweep.sh sweep

$ cat ~/lab/perf/sweep.csv
batch_size,records,records_per_sec,mb_per_sec,avg_ms,max_ms,p50_ms,p95_ms,p99_ms,p999_ms
16384,30000,48543.689320,23.15,88.70,212.00,93,171,173,175
65536,30000,63965.884861,30.50,7.10,227.00,4,46,51,52
262144,30000,70422.535211,33.58,12.26,216.00,3,57,64,67
```

Read it the way the first lesson taught: the rows ran one after the other on the same machine, so they compare with each other and with nothing else. Here the larger batches moved more data a second, with diminishing returns: from 16 KiB to 64 KiB about a third more, from 64 KiB to 256 KiB about a tenth more. The second step is smaller than the spread between the first lesson's three identical runs, so on this machine it is not a result yet. One run per value is not enough to trust a small step; a real sweep runs each value several times (an outer loop) and compares medians. Extending it is a small change: loop over `acks`, `linger.ms` or `compression.type` instead, keep the variable in the first column, and the CSV stays comparable.

```mistakes
- **Putting two payload options on one run.** The tool refuses; choose `--record-size`, `--payload-file` or `--payload-monotonic`.
- **Benchmarking compression with `--record-size`.** Random capital letters are not your data; use `--payload-file` with real samples.
- **Reading a capped run without checking the achieved rate.** If records/sec is below `--throughput`, the system saturated and the latencies are a queue.
- **Putting a value containing `=` in `--command-property`.** The tool rejects it; use `--command-config`.
- **Using `--producer-props` or `--producer.config`.** They work, but print a deprecation line into your saved output.
- **Expecting the tool to create a topic with your partition count.** It writes to whatever exists or what auto-creation makes; create the topic first.
- **Counting a run with errors.** Failed sends print stack traces and are left out of `records sent`.
```

## Practice

```quiz
id: pp-precedence
question: The file has linger.ms=50, --command-property has linger.ms=0, and both name bootstrap.servers. Which values does the producer use?
options:
  - linger.ms=50 and the file's bootstrap.servers
  - text: linger.ms=0, and --bootstrap-server if given, else the property's bootstrap.servers
    correct: true
  - It refuses conflicting settings
  - linger.ms=50, because files are read last
explain: The file is read first, then the properties overwrite it, then --bootstrap-server overwrites both.
```

```quiz
id: pp-percentile-zero
question: A run's summary shows "0 ms 50th". What does it mean?
options:
  - Half the records were lost
  - text: Half the records were acknowledged in under 1 ms; the tool keeps latencies as whole milliseconds
    correct: true
  - The 50th percentile was not computed
  - The clock went backwards
explain: Percentiles are read from integer-ms latencies, so sub-millisecond ones read as 0.
```

```quiz
id: pp-queue
question: "A flat-out run shows record-queue-time-avg 480 ms and request-latency-avg 4 ms. Where is the latency coming from?"
options:
  - The broker is slow to answer
  - text: The records wait in the producer's own accumulator; the broker answers each request quickly
    correct: true
  - The network
  - Compression
explain: Record latency is roughly queue time plus request latency. Flat out, the queue dominates.
```

```quiz
id: pp-tx
question: What makes kafka-producer-perf-test.sh use transactions?
options:
  - Only --transactional-id
  - text: Any of --transactional-id, --transaction-duration-ms, or transactional.id in the properties
    correct: true
  - acks=all
  - enable.idempotence=true
explain: With only --transaction-duration-ms, the ID is performance-producer- and a random UUID; with only an ID, transactions commit every 3000 ms.
```

```quiz
id: pp-seed
question: Two runs use --record-size 200 and the default --random-seed. What is true of their payloads?
options:
  - They differ, since the letters are random
  - text: They are the same bytes in the same order, because the default seed 0 makes the generator repeat
    correct: true
  - All values are the same letter
  - The seed only affects keys
explain: The seed drives random payloads and random keys, so runs are repeatable unless you change it.
```

```task
id: pp-sweep
title: A batch.size sweep in CSV
goal: |
  The setup creates the topic `sweep` with 3 partitions, empty. Write an executable script `~/lab/perf/sweep.sh` that runs `kafka-producer-perf-test.sh` once for each `batch.size` of 16384, 65536 and 262144, each time sending 20000 records of 500 bytes to `sweep` flat out with `linger.ms=20`, and writes `~/lab/perf/sweep.csv`: the header line `batch_size,records,records_per_sec,mb_per_sec,avg_ms,max_ms,p50_ms,p95_ms,p99_ms,p999_ms`, then one row per run with the batch size first and the summary's numbers in that order. Run it.
setup: |
  @include shared/perf.sh
  labdir perf
  ftopic sweep 3
hints:
  - "Keep the summary with `tail -1`, strip `(`, `)` and `,` with awk's `gsub(/[(),]/, \"\")`, then the fields are $1, $4, $6, $8, $12, $16, $19, $22, $25."
  - "The lesson's script does exactly this, with 30000 records; change the count."
checks:
  - name: the script is executable
    run: test -x /home/learner/lab/perf/sweep.sh && echo ok
    expect: ok
  - name: the CSV has the header and three rows
    run: head -1 /home/learner/lab/perf/sweep.csv; tail -n +2 /home/learner/lab/perf/sweep.csv | wc -l
    expect: |
      batch_size,records,records_per_sec,mb_per_sec,avg_ms,max_ms,p50_ms,p95_ms,p99_ms,p999_ms
      3
  - name: one row per batch size, each of 20000 records, ten numeric fields
    run: "tail -n +2 /home/learner/lab/perf/sweep.csv | awk -F, 'NF == 10 && $2 == 20000 { ok = 1; for (i = 1; i <= 10; i++) if ($i !~ /^[0-9]+(\\.[0-9]+)?$/) ok = 0; if (ok) print $1 }'"
    expect: |
      16384
      65536
      262144
  - name: the topic holds all three runs
    run: "kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sweep 2>/dev/null | awk -F: '{s+=$3} END {print s}'"
    expect: "60000"
solution: |
  mkdir -p ~/lab/perf
  cat > ~/lab/perf/sweep.sh <<'EOF'
  #!/bin/bash
  topic=${1:-sweep}
  out=~/lab/perf/sweep.csv
  echo 'batch_size,records,records_per_sec,mb_per_sec,avg_ms,max_ms,p50_ms,p95_ms,p99_ms,p999_ms' > "$out"
  for bs in 16384 65536 262144; do
    line=$(kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic "$topic" --num-records 20000 --record-size 500 --throughput -1 --command-property batch.size=$bs linger.ms=20 | tail -1)
    echo "$line" | awk -v bs="$bs" '{gsub(/[(),]/, ""); print bs "," $1 "," $4 "," $6 "," $8 "," $12 "," $16 "," $19 "," $22 "," $25}' >> "$out"
  done
  EOF
  chmod +x ~/lab/perf/sweep.sh
  ~/lab/perf/sweep.sh sweep
```

```task
id: pp-transactions
title: A transactional run
goal: |
  Create the topic `txbench` with 2 partitions. Send it 30000 records of 200 bytes, flat out, as transactions with the transactional ID `bench-tx`, committing about every 500 ms. Save the summary line to `~/lab/perf/tx.txt`.
setup: |
  @include shared/perf.sh
  labdir perf
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic txbench >/dev/null 2>&1 || true
hints:
  - "`--transactional-id bench-tx --transaction-duration-ms 500`"
  - "`kafka-transactions.sh --bootstrap-server localhost:9092 list` shows the ID once it has committed."
checks:
  - name: tx.txt holds a summary of 30000 records
    run: cat /home/learner/lab/perf/tx.txt
    match: '30000 records sent, .* 99\.9th\.'
  - name: the coordinator knows bench-tx, committed
    run: "kafka-transactions.sh --bootstrap-server localhost:9092 list 2>/dev/null | awk '$1 == \"bench-tx\" {print $1, $4}'"
    expect: bench-tx CompleteCommit
  - name: txbench has 2 partitions holding the records and the commit markers
    run: "kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic txbench 2>/dev/null | awk -F: '{n++; s+=$3} END {print n, (s > 30000) ? \"more than 30000\" : \"30000 or fewer\"}'"
    expect: 2 more than 30000
solution: |
  mkdir -p ~/lab/perf
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic txbench --partitions 2
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic txbench --num-records 30000 --record-size 200 --throughput -1 --transactional-id bench-tx --transaction-duration-ms 500 | tail -1 > ~/lab/perf/tx.txt
```
