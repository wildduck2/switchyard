---
id: consumer-perf-tests
title: Consumer and share consumer perf tests
summary: "kafka-consumer-perf-test.sh reads a topic with a consumer group and reports what it moved, with the time spent joining the group split out; kafka-share-consumer-perf-test.sh does the same with a share group and any number of consumers on the same partitions. Read every option and column, see what the tools set behind your back, measure the join time of the classic and the new group protocol, watch fetch settings change fetch latency on a live topic, and compare share consumers with a classic consumer."
minutes: 40
objectives:
  - Run `kafka-consumer-perf-test.sh` with `--num-records`, `--timeout`, `--group`, `--from-latest`, `--fetch-size`, `--command-property` and `--command-config`, and know what the tool sets itself
  - Read every column of the summary and of `--show-detailed-stats`, and tell `MB.sec` from `fetch.MB.sec`
  - Measure `rebalance.time.ms` with the classic protocol and with `group.protocol=consumer`
  - Show `fetch.min.bytes` and `fetch.max.wait.ms` trading fetch latency for fewer fetches on a live topic, with the fetch metrics
  - Run `kafka-share-consumer-perf-test.sh` with `--threads` and `--show-consumer-stats`, set the group's start position, read its different columns, and avoid its timeout trap
sources:
  - title: "ConsumerPerformance.java (kafka-consumer-perf-test.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConsumerPerformance.java
  - title: "ShareConsumerPerformance.java (kafka-share-consumer-perf-test.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ShareConsumerPerformance.java
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "Consumer rebalance protocol"
    url: https://kafka.apache.org/44/operations/consumer-rebalance-protocol/
  - title: "Monitoring: consumer fetch metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
---

## What the consumer tool does

`kafka-consumer-perf-test.sh` runs `org.apache.kafka.tools.ConsumerPerformance`: one `KafkaConsumer<byte[], byte[]>` that subscribes to a topic (or a regular expression of topics) as a member of a group, then calls `poll(100 ms)` in a loop, counting records and the bytes of their keys and values. It stops when it has read `--num-records` records, or when `--timeout` milliseconds pass with no record. So it is bounded either way: an empty topic ends it after the timeout, with a warning.

| Option | Default | What it does |
| --- | --- | --- |
| `--bootstrap-server` | required | brokers |
| `--topic` or `--include REGEX` | one is required | the topic, or every topic matching a Java regular expression |
| `--num-records N` | required | stop after N records (4.2 renamed it from `--messages`, which still works with a warning) |
| `--timeout MS` | 10000 | stop after this long without a record |
| `--group ID` | `perf-consumer-` and a random number | the consumer group |
| `--from-latest` | off | with no committed offset, start at the end instead of the beginning |
| `--fetch-size N` | 1048576 | sets `max.partition.fetch.bytes` |
| `--socket-buffer-size N` | 2097152 | sets `receive.buffer.bytes` |
| `--command-property k=v` | | a consumer setting; repeat the flag for each |
| `--command-config F` | | consumer settings from a file |
| `--print-metrics` | off | print every consumer metric at the end |
| `--show-detailed-stats` | off | a progress line every `--reporting-interval` ms, and no final summary |
| `--reporting-interval MS` | 5000 | the progress interval |
| `--date-format F` | `yyyy-MM-dd HH:mm:ss:SSS` | how times are printed |
| `--hide-header` | off | leave out the column header |

Two differences from the producer tool trip people up. Here **`--command-property` takes one setting and is repeated** (`--command-property a=1 --command-property b=2`), where the producer tool takes several after one flag. And the consumer tool **overwrites some settings after reading yours**, from its 4.4 source:

- `group.id` from `--group`, `max.partition.fetch.bytes` from `--fetch-size`, `receive.buffer.bytes` from `--socket-buffer-size`: set these with the tool's options, not as properties, or they are silently replaced;
- `auto.offset.reset` to `earliest`, or `latest` with `--from-latest`;
- `check.crcs=false`: the benchmark skips checking each batch's CRC, work a real consumer does by default;
- `client.id=perf-consumer-client` if you set none, and the byte-array deserializers.

The random default group means each run starts fresh from the beginning, which is what a read benchmark usually wants. A run with a fixed `--group` that has already committed offsets starts from them, and may find nothing left to read.

## The summary

Fill a topic, then read it:

```console runnable
$ mkdir -p ~/lab/cperf

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic reads --partitions 3
Created topic reads.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic reads --num-records 200000 --record-size 500 --throughput -1 | tail -1
200000 records sent, 78277.886497 records/sec (37.33 MB/sec), 639.42 ms avg latency, 1004.00 ms max latency, 665 ms 50th, 950 ms 95th, 991 ms 99th, 998 ms 99.9th.

$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic reads --num-records 200000
start.time, end.time, data.consumed.in.MB, MB.sec, data.consumed.in.nMsg, nMsg.sec, rebalance.time.ms, fetch.time.ms, fetch.MB.sec, fetch.nMsg.sec
2026-11-15 02:59:35:761, 2026-11-15 02:59:39:782, 95.3674, 23.7173, 200000, 49738.8709, 3592, 429, 222.3017, 466200.4662
```

The columns:

- **`start.time`, `end.time`**: just before the tool subscribed, and when it stopped reading, in `--date-format`.
- **`data.consumed.in.MB`**: key and value bytes read, over `1024 x 1024`: 200000 x 500 bytes is 95.3674.
- **`MB.sec`, `nMsg.sec`**: MB and records over the whole time, end minus start.
- **`data.consumed.in.nMsg`**: records read. It can be a little above `--num-records`, since the tool counts every record of the last poll.
- **`rebalance.time.ms`**: time from subscribing until the group handed the consumer its partitions, measured by the tool's rebalance listener.
- **`fetch.time.ms`, `fetch.MB.sec`, `fetch.nMsg.sec`**: the same rates over the whole time minus the joining time. **Compare these**; the whole-run rates mostly measure how long the group took to form.

About three and a half of those four seconds were joining, and the reading itself took less than half a second, which is why `fetch.MB.sec` here is about nine times `MB.sec`. The classic group protocol makes the first member of a new group wait `group.initial.rebalance.delay.ms` (3000 by default) in case more members arrive ([[rebalancing]]). In a short benchmark that is a large share of the time.

## Join time under the two protocols

The perf consumer uses the classic protocol unless told otherwise. Kafka 4's consumer protocol (KIP-848) has no initial delay: the group coordinator assigns partitions as members heartbeat. Compare the two, same topic, one after the other, keeping only the join and fetch columns:

```console runnable
$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic reads --num-records 200000 --hide-header | cut -d, -f7-10
 3226, 379, 251.6291, 527704.4855

$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic reads --num-records 200000 --hide-header --command-property group.protocol=consumer | cut -d, -f7-10
 305, 396, 240.8268, 505050.5051
```

- **`--hide-header`** drops the column names, so the output is one line; **`cut -d, -f7-10`** keeps the fields from `rebalance.time.ms` on.
- **`--command-property group.protocol=consumer`** switches this one consumer to the new protocol.

Join time dropped from about 3 seconds to about a tenth of that, and the fetch rate barely moved, because reading is the same work under either protocol. This is a measurement worth having before you move a fleet of consumers: it shows where the time goes in a short-lived job, such as a batch reader that starts, reads and leaves, where the join can cost more than the reading.

## Progress lines

`--show-detailed-stats` prints a progress line about every `--reporting-interval` ms instead of the single summary at the end:

```console runnable
$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic reads --num-records 200000 --show-detailed-stats --reporting-interval 1000
time, threadId, data.consumed.in.MB, MB.sec, data.consumed.in.nMsg, nMsg.sec, rebalance.time.ms, fetch.time.ms, fetch.MB.sec, fetch.nMsg.sec
2026-11-15 02:59:52:191, 0, 0.0005, 0.0001, 1, 0.3073, 3223, 31, 0.0154, 32.2581
```

One line, for one record of 200000. The tool looks at the clock only while it counts records, so a window closes at the first record that arrives after `--reporting-interval` has passed, and that record is the last one the window counts.

- **`time`**: the end of the window. **`threadId`**: always `0`; the tool has one consumer thread.
- **`data.consumed.in.MB`, `data.consumed.in.nMsg`**: running totals. **`MB.sec`, `nMsg.sec`**: this window's rates.
- **`rebalance.time.ms`**: join time that fell in this window. **`fetch.time.ms`**: the window minus that join time. Here the first window ran from the subscribe to the first record, about 3.25 seconds: 3223 ms of joining, 31 ms of fetching and one record, so its rates are tiny.
- The rest of the topic then arrived in well under a second, before the next window could close, and with `--show-detailed-stats` there is no summary line, so the other 199999 records were never reported. Use the option to see a rate change during a long run (a broker pause, a throttle), not for a final figure.

## Fetch settings, measured on a live topic

On a backlog, every fetch finds plenty of data, so fetch settings change little ([[configuration-and-tuning]] showed this with `--fetch-size`). They matter for a consumer that is caught up, reading records as they arrive. Measure that: start a consumer at the end of a topic, then a producer at a fixed rate, and read the consumer's fetch metrics.

```sh runnable
kafka-topics.sh --bootstrap-server localhost:9092 --create --topic live --partitions 3
for min in 1 65536; do
  kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic live --num-records 15000 --from-latest --command-property group.protocol=consumer --command-property fetch.min.bytes=$min --command-property fetch.max.wait.ms=500 --print-metrics > ~/lab/cperf/live-$min.txt &
  sleep 5
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic live --num-records 20000 --record-size 100 --throughput 2000 > /dev/null
  wait
done
grep -hE '^consumer-fetch-manager-metrics:(fetch-latency-avg|fetch-rate|fetch-size-avg|records-per-request-avg):\{client-id=[^,}]*\}' ~/lab/cperf/live-1.txt ~/lab/cperf/live-65536.txt
```

```console
consumer-fetch-manager-metrics:fetch-latency-avg:{client-id=perf-consumer-client}            : 3.412
consumer-fetch-manager-metrics:fetch-rate:{client-id=perf-consumer-client}                   : 210.330
consumer-fetch-manager-metrics:fetch-size-avg:{client-id=perf-consumer-client}               : 1066.000
consumer-fetch-manager-metrics:records-per-request-avg:{client-id=perf-consumer-client}      : 9.480
consumer-fetch-manager-metrics:fetch-latency-avg:{client-id=perf-consumer-client}            : 352.004
consumer-fetch-manager-metrics:fetch-rate:{client-id=perf-consumer-client}                   : 2.811
consumer-fetch-manager-metrics:fetch-size-avg:{client-id=perf-consumer-client}               : 71050.000
consumer-fetch-manager-metrics:records-per-request-avg:{client-id=perf-consumer-client}      : 666.700
```

The first four lines come from the run with `fetch.min.bytes=1`, the last four from 65536. The `grep` keeps the client-wide metrics, whose only tag is the client ID, and leaves out the per-topic copies.

- **`for min in 1 65536`**: one run with the default `fetch.min.bytes` of 1 byte, one with 64 KiB; **`fetch.max.wait.ms=500`** is the default, written out so the run states it.
- **`--from-latest`** starts the new group at the end of the topic, so it reads only what arrives; **`group.protocol=consumer`** joins quickly. **`sleep 5`** gives it time to join before the producer starts; records sent before it has its partitions are skipped, which is why it asks for 15000 of the 20000.
- **`--throughput 2000 --record-size 100`**: 200 kB a second arriving, about 10 seconds of it.
- **`fetch-latency-avg`**: ms from sending a fetch to its reply; **`fetch-rate`**: fetches per second; **`fetch-size-avg`**: bytes per fetch; **`records-per-request-avg`**: records per fetch.

With `fetch.min.bytes=1` the broker answered each fetch as soon as a little data existed: many small fetches, each quick, about ten records each. With 64 KiB, the broker held each fetch until 64 KiB had arrived, which at 200 kB/s takes about a third of a second: a few large fetches, each slow. In this run each fetch took about a hundred times longer and carried about seventy times as many records, and the consumer sent about seventy-five times fewer of them. The total read is the same; the trade is fewer requests for the broker against up to `fetch.max.wait.ms` of extra delay for each record. That delay belongs in any end-to-end latency figure for a consumer with these settings, which is the next lesson.

## The share consumer tool

`kafka-share-consumer-perf-test.sh` runs `ShareConsumerPerformance`: one or more `KafkaShareConsumer`s in a share group ([[share-groups]]), each in its own thread, all reading the same topic. In a share group, several consumers can read one partition, each record goes to one of them, and each poll acknowledges the records of the poll before (implicit acknowledgement, the default).

Its options are the consumer tool's, with these differences from its 4.4 source:

- **`--threads N`** (default 1): N share consumers. With several, each gets the client ID `perf-share-consumer-client-1`, `-2`, ...
- **`--show-consumer-stats`**: one line per consumer at the end, as well as the group total.
- **`--group`** defaults to the fixed name `perf-share-consumer`, not a random one. A second run with the default group finds the records already acknowledged by the first, reads nothing, and waits out its timeout. Give each run its own group.
- **`--fetch-size`** sets `fetch.max.bytes` here, not `max.partition.fetch.bytes`.
- There is no `--from-latest` and no `--include`: a share group's start position is a **group config**, `share.auto.offset.reset`, `latest` by default. To read records already in the topic, set it to `earliest` for the group before the run.
- **The run must end within `--timeout` plus 100 ms.** The tool waits that long for its consumer threads, counted from their start, joining included, then interrupts them, and an interrupted share consumer fails the run. Set `--timeout` longer than you expect the whole run to take.

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name share-bench-1 --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group share-bench-1.

$ kafka-share-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic reads --group share-bench-1 --num-records 200000 --timeout 60000
start.time, end.time, data.consumed.in.MB, MB.sec, nMsg.sec, data.consumed.in.nMsg, fetch.time.ms
2026-11-15 03:00:28:981, 2026-11-15 03:00:35:745, 95.3674, 14.0993, 29568.3028, 200000, 6764
```

- **`kafka-configs.sh --entity-type groups --entity-name share-bench-1 --alter --add-config share.auto.offset.reset=earliest`**: the group starts at the beginning of each partition.
- **`--timeout 60000`**: a minute, comfortably more than the run takes.

Read the header carefully, because it is not the consumer tool's: **`nMsg.sec` comes before `data.consumed.in.nMsg`**, there is no `rebalance.time.ms`, and **`fetch.time.ms` is the whole run**, joining included. A script that parses both tools' output by column number gets one of them wrong.

Now two share consumers on the same topic, and their split:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name share-bench-2 --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group share-bench-2.

$ kafka-share-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic reads --group share-bench-2 --num-records 200000 --timeout 60000 --threads 2 --show-consumer-stats
start.time, end.time, data.consumed.in.MB, MB.sec, nMsg.sec, data.consumed.in.nMsg, fetch.time.ms
Share consumer 1 having client id perf-share-consumer-client-1 consumption metrics- 2026-11-15 03:00:38:291, 2026-11-15 03:00:44:632, 31.8298, 5.0197, 10527.0462, 66752, 6341
Share consumer 2 having client id perf-share-consumer-client-2 consumption metrics- 2026-11-15 03:00:38:291, 2026-11-15 03:00:44:632, 63.5376, 10.0201, 21013.7202, 133248, 6341
2026-11-15 03:00:38:291, 2026-11-15 03:00:44:634, 95.3674, 15.0351, 31530.8214, 200000, 6343
```

- **`Share consumer 1 having client id ... consumption metrics-`** then the same seven columns for that consumer alone; the last line is the group total.

The two consumers split the records between them, 66752 and 133248, which add up to the 200000. Records are handed out in batches, so the split is rarely even; here one consumer got about twice the other's share. A classic consumer group could not do this on one partition: there, one partition has one consumer. For throughput, compare the share consumer's `MB.sec` with the classic consumer's `fetch.MB.sec` above, made together on the same topic, and remember what each record costs the broker in a share group: it tracks each record's delivery state, its acquisition lock and its acknowledgement, work a classic group replaces with one offset per partition. On this machine the cost showed: the share runs read about 15 MB a second with joining included, below the classic consumer's whole-run rate of about 24 and far below its fetch rate of about 240, and a second share consumer added almost nothing on this one-broker machine. That is this lab's reading, not a rule; on a cluster it is the brokers' CPU you would watch.

```mistakes
- **Setting max.partition.fetch.bytes or group.id with --command-property on the consumer tool.** The tool overwrites them from `--fetch-size` and `--group`.
- **Reading MB.sec instead of fetch.MB.sec.** The first includes joining the group, about 3 s with the classic protocol.
- **Passing several settings after one --command-property on the consumer tools.** They take one each; repeat the flag.
- **Reusing a group with committed offsets, or the share tool's default group.** The run finds nothing to read and ends on its timeout with a WARNING.
- **Running the share tool on old records with the default share.auto.offset.reset.** It is `latest`; set `earliest` on the group first.
- **A share run longer than --timeout.** The tool interrupts its own consumers and fails.
- **Parsing both tools' output by column number.** The share tool's columns are in a different order.
- **Benchmarking fetch settings on a backlog.** Every fetch is full anyway; measure a caught-up consumer.
```

## Practice

```quiz
id: cp-fetch-time
question: A consumer perf test shows MB.sec 13.98 and fetch.MB.sec 25.71. Which do you compare between two settings, and why?
options:
  - MB.sec, because it covers the whole run
  - text: fetch.MB.sec, because it leaves out the time spent joining the group
    correct: true
  - Either, they measure the same thing
  - Neither; only nMsg.sec matters
explain: With the classic protocol the join is about 3 s of a short run.
```

```quiz
id: cp-overwrite
question: You run kafka-consumer-perf-test.sh with --command-property max.partition.fetch.bytes=65536. What fetch limit does the consumer use?
options:
  - text: 1048576, because the tool sets max.partition.fetch.bytes from --fetch-size after reading your properties
    correct: true
  - '65536'
  - fetch.max.bytes
  - It refuses the property
explain: Use --fetch-size 65536 instead.
```

```quiz
id: cp-join
question: Why is rebalance.time.ms about 3000 with the default consumer and much lower with group.protocol=consumer?
options:
  - The new protocol skips the group
  - text: The classic protocol makes a new group wait group.initial.rebalance.delay.ms (3000) for more members; the consumer protocol has no such delay
    correct: true
  - The new protocol fetches faster
  - The perf test sleeps 3 s on start
explain: Reading is the same work; only joining differs.
```

```quiz
id: cp-min-bytes
question: A caught-up consumer reads a topic receiving 200 kB/s. Raising fetch.min.bytes from 1 to 65536 (fetch.max.wait.ms 500) does what?
options:
  - Reads more data in total
  - text: Fewer, larger fetches, each taking about the time 64 KiB takes to arrive, so each record waits longer
    correct: true
  - Nothing, fetch settings only matter on a backlog
  - Fetches fail with a timeout
explain: The broker holds each fetch until 64 KiB is there or 500 ms pass.
```

```quiz
id: cp-share-columns
question: A script reads field 5 of each tool's summary as the record count. What does it get from kafka-share-consumer-perf-test.sh?
options:
  - The record count, as with the consumer tool
  - text: nMsg.sec, because the share tool prints nMsg.sec before data.consumed.in.nMsg
    correct: true
  - fetch.time.ms
  - The rebalance time
explain: The share tool's columns are start, end, MB, MB.sec, nMsg.sec, nMsg, fetch.time.ms.
```

```quiz
id: cp-share-empty
question: A second share perf run with the default --group reads nothing and prints a WARNING after its timeout. Why?
options:
  - The topic was deleted
  - text: The default share group is the fixed name perf-share-consumer, and the first run acknowledged the records
    correct: true
  - Share groups can be read only once
  - The tool needs --from-latest
explain: Give each run its own group, with share.auto.offset.reset=earliest.
```

```task
id: cp-read-task
title: A read benchmark, recorded
goal: |
  The setup fills the topic `catalog` (3 partitions) with exactly 60000 records. Read all 60000 with `kafka-consumer-perf-test.sh` in the group `catalog-bench`, using the consumer protocol (`group.protocol=consumer`), with no header line, and save the output to `~/lab/cperf/catalog.csv`.
setup: |
  @include shared/perf.sh
  labdir cperf
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group catalog-bench >/dev/null 2>&1 || true
  ftopic catalog 3
  fill catalog 60000 200
hints:
  - "`--group catalog-bench --num-records 60000 --hide-header --command-property group.protocol=consumer`"
  - "`> ~/lab/cperf/catalog.csv`"
checks:
  - name: catalog.csv is one line of ten fields
    run: "awk -F, 'END {print NR, NF}' /home/learner/lab/cperf/catalog.csv"
    expect: 1 10
  - name: it read 60000 records
    run: "awk -F, '{gsub(/ /, \"\", $5); print $5}' /home/learner/lab/cperf/catalog.csv"
    expect: "60000"
  - name: the group catalog-bench committed the whole topic
    run: "kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group catalog-bench 2>/dev/null | awk '$2 == \"catalog\" {s += $4} END {print s}'"
    expect: "60000"
    within: 20
solution: |
  mkdir -p ~/lab/cperf
  kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic catalog --group catalog-bench --num-records 60000 --hide-header --command-property group.protocol=consumer > ~/lab/cperf/catalog.csv
```

```task
id: cp-share-task
title: Two share consumers on one partition
goal: |
  The setup fills the topic `jobs` (1 partition) with exactly 20000 records. Make the share group `jobs-bench` start at the earliest records, then read all 20000 with `kafka-share-consumer-perf-test.sh` in that group with 2 share consumers, printing each consumer's line, with a `--timeout` of 60000. Save the output to `~/lab/cperf/share.txt`.
setup: |
  @include shared/perf.sh
  labdir cperf
  kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group jobs-bench >/dev/null 2>&1 || true
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name jobs-bench --alter --delete-config share.auto.offset.reset >/dev/null 2>&1 || true
  ftopic jobs 1
  fill jobs 20000 200
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name jobs-bench --alter --add-config share.auto.offset.reset=earliest`"
  - "`--group jobs-bench --num-records 20000 --threads 2 --show-consumer-stats --timeout 60000`"
checks:
  - name: jobs-bench starts at earliest
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name jobs-bench --describe 2>/dev/null | grep -o '^ *share.auto.offset.reset=[a-z]*' | tr -d ' '
    expect: share.auto.offset.reset=earliest
  - name: one line per share consumer
    run: grep -oE '^Share consumer [0-9]+ having client id perf-share-consumer-client-[0-9]+' /home/learner/lab/cperf/share.txt
    expect: |
      Share consumer 1 having client id perf-share-consumer-client-1
      Share consumer 2 having client id perf-share-consumer-client-2
  - name: the group total is 20000 records
    run: "grep -E '^[0-9]{4}-' /home/learner/lab/cperf/share.txt | awk -F, '{gsub(/ /, \"\", $6); print $6}'"
    expect: "20000"
  - name: no early stop
    run: grep -c WARNING /home/learner/lab/cperf/share.txt
    expect: "0"
solution: |
  mkdir -p ~/lab/cperf
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name jobs-bench --alter --add-config share.auto.offset.reset=earliest
  kafka-share-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic jobs --group jobs-bench --num-records 20000 --threads 2 --show-consumer-stats --timeout 60000 > ~/lab/cperf/share.txt
```
