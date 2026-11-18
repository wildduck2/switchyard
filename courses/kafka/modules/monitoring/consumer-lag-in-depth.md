---
id: consumer-lag-in-depth
title: Consumer lag in depth
summary: "The broker publishes no lag metric, so lag is measured from outside, from committed offsets, or from inside the consumer, from its position. Compare the two with kafka-consumer-groups.sh and the consumer's records-lag-max, turn lag in records into lag in time with record timestamps, and alert on lag that grows rather than lag that is large, the way Burrow's rules do."
minutes: 35
objectives:
  - Tell lag from committed offsets, as kafka-consumer-groups.sh and lag exporters measure it, from the consumer's own records-lag metrics, measured from its position
  - Read records-lag-max, records-lag and records-lead-min from a consumer's metrics
  - Turn lag in records into the age of the oldest unread record with the record's timestamp
  - Explain why an alert on lag growth beats an alert on lag size, and read Burrow's OK, WARNING, STALLED and STOPPED rules
  - Name the tools that export group lag to Prometheus
sources:
  - title: "Monitoring: consumer fetch metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "ConsumerPerformance.java (4.4.0), the tool behind kafka-consumer-perf-test.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConsumerPerformance.java
  - title: "ToolsUtils.java (4.4.0), the --print-metrics format"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ToolsUtils.java
  - title: "Burrow: consumer lag evaluation rules"
    url: https://github.com/linkedin/Burrow/wiki/Consumer-Lag-Evaluation-Rules
  - title: "kafka_exporter README"
    url: https://github.com/danielqsj/kafka_exporter
  - title: "kcat"
    url: https://github.com/edenhill/kcat
  - title: "Amazon MSK: metrics details (vendor documentation)"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/metrics-details.html
  - title: "kafka-lag-exporter (archived)"
    url: https://github.com/seglo/kafka-lag-exporter
resources:
  - title: "KMinion (Redpanda Data, vendor project)"
    url: https://github.com/redpanda-data/kminion
    kind: tool
    note: A Prometheus exporter for Kafka with group lag in offsets per partition.
---

## Where lag comes from

[[consumer-groups]] defined lag and read it with `kafka-consumer-groups.sh --describe`: per partition, `LOG-END-OFFSET` minus the group's committed `CURRENT-OFFSET`, with a healthy group showing a little and a stuck one showing more and more. This lesson is about watching it over time.

The first surprise is that the broker's metrics have no lag. A broker knows the end of each log, and the coordinator knows each group's commits, but no MBean subtracts them. Lag is measured in one of two places:

- **From outside, from commits.** A tool asks the cluster for the group's committed offsets and the partitions' end offsets, as `kafka-consumer-groups.sh` does, and subtracts. Lag exporters do this on a timer. It works for any group, even one whose consumers are down, which is when you need it most.
- **From inside, from the position.** The consumer knows how far its fetches have got and the high watermark each fetch returned, and publishes the difference as **`records-lag`**. It needs the consumer running, and its metrics collected, but it sees the lag before the next commit.

The monitoring page lists both: in its broker table, "Number of messages the consumer lags behind the producer by. Published by the consumer, not broker." with `kafka.consumer:type=consumer-fetch-manager-metrics,client-id={client-id} Attribute: records-lag-max`, and in the consumer's fetch metrics, "NOTE: This is based on current offset and not committed offset".

## The consumer's view

Make a topic with 30,000 records, then read it all with `kafka-consumer-perf-test.sh`, which prints its consumer's metrics at the end with `--print-metrics`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3
Created topic orders.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic orders --num-records 30000 --record-size 200 --throughput -1 | tail -1
30000 records sent, 44182.621502 records/sec (8.43 MB/sec), 246.99 ms avg latency, 365.00 ms max latency, 233 ms 50th, 360 ms 95th, 364 ms 99th, 365 ms 99.9th.

$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic orders --group lag-demo --num-records 30000 --timeout 10000 --print-metrics 2>/dev/null | grep -E 'records-lag-max|records-lag:|records-lead-min'
consumer-fetch-manager-metrics:records-lag-max:{client-id=perf-consumer-client, topic=orders, partition=0}        : 10312.000
consumer-fetch-manager-metrics:records-lag-max:{client-id=perf-consumer-client, topic=orders, partition=1}        : 9664.000
consumer-fetch-manager-metrics:records-lag-max:{client-id=perf-consumer-client, topic=orders, partition=2}        : 9500.000
consumer-fetch-manager-metrics:records-lag-max:{client-id=perf-consumer-client}                                   : 10312.000
consumer-fetch-manager-metrics:records-lag:{client-id=perf-consumer-client, topic=orders, partition=0}            : 0.000
consumer-fetch-manager-metrics:records-lag:{client-id=perf-consumer-client, topic=orders, partition=1}            : 0.000
consumer-fetch-manager-metrics:records-lag:{client-id=perf-consumer-client, topic=orders, partition=2}            : 0.000
consumer-fetch-manager-metrics:records-lead-min:{client-id=perf-consumer-client, topic=orders, partition=0}       : 500.000
consumer-fetch-manager-metrics:records-lead-min:{client-id=perf-consumer-client, topic=orders, partition=1}       : 8.000
consumer-fetch-manager-metrics:records-lead-min:{client-id=perf-consumer-client, topic=orders, partition=2}       : 16.000
consumer-fetch-manager-metrics:records-lead-min:{client-id=perf-consumer-client}                                  : 8.000
```

- **`kafka-producer-perf-test.sh ... --throughput -1`** writes as fast as it can; `tail -1` keeps its summary.
- **`kafka-consumer-perf-test.sh`** reads `--num-records` records as group `--group lag-demo` and stops; **`--timeout 10000`** makes it give up if no record arrives for 10 seconds, so it cannot wait for ever. Its consumer's `client.id` is `perf-consumer-client` unless you set one.
- **`--print-metrics`** prints every metric of the consumer before it closes, one per line, as `GROUP:NAME:{TAGS} : VALUE`, sorted as text, so a name's per-partition lines come before its client-wide one. `grep` keeps three of the lag and lead metrics; `records-lag-avg` and `records-lead-avg` exist too.

What the lines say:

- **`records-lag`**, per partition, is the latest lag: the high watermark the last fetch returned minus the consumer's position. The consumer records it each time `poll()` hands over records from that partition, which is at most `max.poll.records`, 500 by default, at a time across all partitions. 0 at the end: it has read everything.
- **`records-lag-max`**, per partition, is the maximum of that over the metrics window (`records-lag-avg` is the average). Without the partition tags, **`records-lag-max`** is the maximum over all partitions, the one number the monitoring page puts in its broker table. The peak came at the first records of each partition, while almost all of it was still unread: the end offsets (shown below) minus the first handful read, 10812 − 500 = 10312 on partition 0, 9672 − 8 = 9664 on partition 1 and 9516 − 16 = 9500 on partition 2. The window is `metrics.sample.window.ms`, 30 seconds by default, times `metrics.num.samples`, 2: so the max covers roughly the last minute.
- **`records-lead-min`** is the other end: the smallest value over the window of the consumer's position minus the partition's **log start offset**. It is recorded at the same moments, so the smallest value is the position after the first records `poll()` handed over from the partition: a full 500 from partition 0, but only 8 and 16 from partitions 1 and 2, whose first records came as the small share of a poll mostly filled from another partition. It is how close the consumer is to falling off the start of the log. If retention deletes records the group has not read, the consumer jumps by `auto.offset.reset` and the data is gone for it, so a `records-lead-min` falling toward 0 is a warning that lag in records never gives.

The per-partition metrics exist only while the consumer is assigned the partition, and all of them only while the consumer runs. A dead consumer publishes no lag at all, which is why outside measurement is the one to alert on.

Now the outside view of the same group:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lag-demo 2>/dev/null | awk 'NF {print $2, $3, $4, $5, $6}'
TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
orders 0 10812 10812 0
orders 1 9672 9672 0
orders 2 9516 9516 0
```

Zero everywhere: the consumer committed its position when it closed. The three end offsets add up to the 30,000 records; the producer spread them unevenly over the partitions. The two views agree when the group is at rest, and differ while it runs by the records read since the last commit, up to `auto.commit.interval.ms` worth.

## Lag in time

Lag in records hides what you usually care about: how late the data is. A thousand records behind is a second on a busy topic and a day on a quiet one. Kafka has no "time lag" metric, but every record carries a timestamp, so the age of the oldest unread record is one read away: find the group's committed offset, read the record at that offset, and compare its timestamp with now.

Build a small case: five records written a second apart, and a group whose commit sits at offset 2:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic invoices --partitions 1
Created topic invoices.

$ for n in 1 2 3 4 5; do echo "invoice-$n" | kcat -b localhost:9092 -P -t invoices; sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group billing --reset-offsets --topic invoices:0 --to-offset 2 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
billing         invoices        0          2
```

`--reset-offsets --to-offset 2 --execute` stores a commit of 2 for a group with no members ([[consumer-groups]] covers resets). The group has read `invoice-1` and `invoice-2`, offsets 0 and 1; its lag is 3. Now the age of what it has not read:

```console runnable
$ off=$(kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" && $3==0 {print $4}')

$ echo "$off"
2

$ ts=$(kcat -b localhost:9092 -C -t invoices -p 0 -o "$off" -c 1 -e -f '%T' 2>/dev/null)

$ echo "$ts"
1794711451550

$ echo "oldest unread record is $(( $(date +%s) - ts / 1000 )) s old"
oldest unread record is 6 s old
```

`invoice-3` was written about 3 seconds before the loop ended, and the reset and the reads took the rest; the age grows for as long as the group does not read it.
- **`awk '$1=="billing" && $3==0 {print $4}'`** picks the data row for partition 0 and prints column 4, `CURRENT-OFFSET`.
- **`kcat -C -t invoices -p 0 -o "$off"`** consumes partition 0 from that absolute offset; **`-c 1`** stops after one record; **`-e`** exits at the end of the partition, so a group with no lag gives no record instead of waiting; **`-f '%T'`** prints only the record's timestamp, in milliseconds since 1970. `2>/dev/null` drops kcat's end-of-partition notice.
- **`$(( $(date +%s) - ts / 1000 ))`** is now in seconds minus the record's time in seconds.

The record at the committed offset is the next one the group would read, the oldest it has not read, so its age is the group's lag in time on that partition. It is only as good as the timestamp: by default (`message.timestamp.type=CreateTime`) the producer sets it, and a producer with a wrong clock or replaying old data makes ages wrong; with `LogAppendTime` the broker sets it on append ([[first-steps]] showed both).

Tools that report time lag estimate it instead of reading records. Amazon MSK publishes `EstimatedMaxTimeLag`, a "Time estimate (in seconds) to drain MaxOffsetLag" (vendor documentation). The open-source `kafka-lag-exporter`, which "interpolates latency based on observed latest committed offset measurements", was archived on GitHub in March 2024; per-record reads like the one above are the exact measure, at the cost of one fetch per partition.

## Alert on growth, not size

What size of lag is bad? It depends on the topic's rate, the consumer's speed and how late the business can stand the data, and it changes during the day. A fixed threshold either fires on every traffic peak or misses a consumer that has stopped on a quiet topic. Better questions:

- **Is it growing?** Lag that keeps rising over many minutes means the consumer is slower than the producers, or stopped. On a graph, the slope matters more than the level.
- **Is the committed offset moving?** If not, while there is lag, the consumer is stuck, whatever the size.
- **Is the oldest unread record older than the business can accept?** That is a time threshold, which means something to the people who own the data.

Burrow, LinkedIn's lag monitor, is built on the first two. It keeps a sliding window of each partition's last commits (10 by default) and gives each partition a status by rules, quoted from its wiki:

| Status | Rule |
| --- | --- |
| **OK** | "If any lag within the window is zero, the status is considered to be OK." Also when the lag fell between some pair of commits: the consumer caught up for a while. |
| **WARNING** | "If the consumer offsets are increasing over the window, but the lag either stays the same or increases between every pair of offsets": the consumer is slow and falling behind. |
| **ERROR, STALLED** | "If the consumer offset does not change over the window, and the lag is either fixed or increasing": the consumer commits but does not move. |
| **ERROR, STOPPED** | If the time since the last commit is longer than the time between the oldest and newest commit in the window: the consumer "has not recently committed offsets", unless it is fully caught up. |

No threshold on the number of records appears anywhere: "we can check whether or not the consumer is performing well without the need for setting a discrete threshold for the number of messages a consumer is allowed to be behind". Burrow runs as its own service, reads `__consumer_offsets` and the brokers, and serves the statuses over HTTP; it is still maintained (v1.9.6 in 2026).

In a Prometheus setup, lag usually comes from an exporter that queries the cluster with the admin API: **kafka_exporter** publishes `kafka_consumergroup_lag{consumergroup, topic, partition}` and `kafka_consumergroup_lag_sum`, and **KMinion** (from Redpanda Data) publishes similar series. With lag as a time series, "growing" is a rule over a window, such as `deriv(kafka_consumergroup_lag_sum[15m]) > 0`, combined with a floor so a group with tiny, harmless lag does not page anyone. The next lesson writes such alerts.

Share groups have lag too, with a different meaning, since records are acknowledged one by one rather than committed as an offset: `kafka-share-groups.sh --describe` shows a `START-OFFSET` and a `LAG` column per partition ([[share-groups]]).

```mistakes
- **Looking for a lag MBean on the broker.** There is none; lag comes from the group tool, an exporter, or the consumer.
- **Alerting on records-lag-max alone.** It disappears when the consumer dies, which is the worst case.
- **One fixed lag threshold for every topic.** Alert on growth, on a stuck commit, or on the age of the oldest unread record.
- **Ignoring records-lead-min.** A consumer close to the log start loses records to retention without any lag alarm.
- **Trusting CreateTime from producers with bad clocks.** The age of a record is only as good as its timestamp.
```

## Practice

```quiz
id: cl-where
question: Why does a lag alert usually use kafka-consumer-groups.sh or an exporter, not the consumer's records-lag-max?
options:
  - records-lag-max is wrong
  - text: The exporter reads committed offsets from the cluster, so it still reports when the consumer is down; the consumer's metric vanishes with it
    correct: true
  - The broker publishes a more accurate lag metric
  - records-lag-max counts bytes, not records
explain: Outside measurement keeps working in the failure you most need to see.
```

```quiz
id: cl-position
question: "A running consumer's records-lag is 0 but kafka-consumer-groups.sh shows a lag of 400. What is going on?"
options:
  - The group tool is broken
  - text: The consumer has read up to the end, but its last commit is 400 records behind its position
    correct: true
  - 400 records were deleted
  - The consumer is stuck
explain: records-lag is measured from the position, the group tool from the commit.
```

```quiz
id: cl-lead
question: What does a records-lead-min falling toward 0 warn of?
options:
  - The consumer is about to catch up
  - text: The consumer is close to the log start offset, and retention may delete records it has not read
    correct: true
  - The producer is slowing down
  - The partition has no leader
explain: Lead is position minus log start; at 0 the next segment deletion skips records.
```

```quiz
id: cl-burrow
question: "Over Burrow's window, a partition's committed offset rises at every commit, and its lag grows between every pair. What status does it get?"
options:
  - OK
  - text: WARNING, the consumer is moving but falling behind
    correct: true
  - ERROR, STALLED
  - ERROR, STOPPED
explain: STALLED is a commit that does not move; STOPPED is no commits at all.
```

```quiz
id: cl-time
question: How do you turn a group's lag on a partition into a lag in time?
options:
  - Divide the lag by the topic's partition count
  - text: Read the record at the group's committed offset and subtract its timestamp from now
    correct: true
  - Multiply the lag by auto.commit.interval.ms
  - Read records-lag-max in seconds
explain: The record at the committed offset is the oldest one the group has not read.
```

```task
id: cl-oldest
title: How old is the oldest unread invoice?
goal: |
  The group `billing` reads the one-partition topic `invoices` and is behind. Write its lag on partition 0 as a bare number to `~/lab/monitoring/lag.txt`, and the timestamp (milliseconds since 1970, as stored in the record) of the oldest record the group has not read yet to `~/lab/monitoring/oldest.txt`. Do not read as the group: its offsets must stay where they are.
setup: |
  @include shared/monitoring.sh
  mkdir -p /home/learner/lab/monitoring
  rm -f /home/learner/lab/monitoring/lag.txt /home/learner/lab/monitoring/oldest.txt
  drop_group billing
  fresh_topic invoices 1
  seq 1 9 | sed 's/^/invoice-/' | kcat -b localhost:9092 -P -t invoices -p 0
  $kbin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group billing --reset-offsets --topic invoices:0 --to-offset 6 --execute >/dev/null 2>&1
folder: /home/learner/lab/monitoring
hints:
  - "`kafka-consumer-groups.sh --describe --group billing` gives `CURRENT-OFFSET` and `LAG` for partition 0."
  - "`kcat -b localhost:9092 -C -t invoices -p 0 -o OFFSET -c 1 -e -f '%T'` prints the timestamp of the record at OFFSET."
checks:
  - name: lag.txt holds the group's lag
    run: cat /home/learner/lab/monitoring/lag.txt
    expect: "3"
  - name: oldest.txt holds the timestamp of the record at the committed offset
    run: |
      t=$(kcat -b localhost:9092 -C -t invoices -p 0 -o 6 -c 1 -e -f '%T' 2>/dev/null)
      [ -n "$t" ] && [ "$t" = "$(tr -d '[:space:]' < /home/learner/lab/monitoring/oldest.txt 2>/dev/null)" ] && echo same
    expect: same
  - name: billing is still at offset 6
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" {print $3, $4}'
    expect: "0 6"
solution: |
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" && $3==0 {print $6}' > ~/lab/monitoring/lag.txt
  off=$(kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" && $3==0 {print $4}')
  kcat -b localhost:9092 -C -t invoices -p 0 -o "$off" -c 1 -e -f '%T' 2>/dev/null > ~/lab/monitoring/oldest.txt
```
