---
id: system-checks-with-kafka-tools
title: System and soak checks with Kafka's own tools
summary: "Kafka's own system tests check clusters with two small tools that print a JSON line per event: the verifiable producer, which logs every acknowledged value, and the verifiable consumer, which logs every value it reads and every commit. Run both, count acknowledged against consumed to find lost and duplicated records, see why each run needs values of its own, measure the round trip with kafka-e2e-latency.sh, and learn what Trogdor adds for long workloads and injected faults."
minutes: 35
objectives:
  - Run `kafka-verifiable-producer.sh` with `--value-prefix` and `--throughput`, and read its events
  - Run `kafka-verifiable-consumer.sh` with `--verbose` and read `partitions_assigned`, `record_data`, `records_consumed` and `offsets_committed`
  - Compare acknowledged and consumed values with `jq`, `sort`, `comm` and `uniq` to count lost, duplicated and unacknowledged records
  - Explain why values must be unique per run, and what a soak check repeats
  - Measure the produce-to-consume round trip with `kafka-e2e-latency.sh` and read its output
  - Say what Trogdor's agents, coordinator, workloads and faults are for
sources:
  - title: "VerifiableProducer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/VerifiableProducer.java
  - title: "VerifiableConsumer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/VerifiableConsumer.java
  - title: "EndToEndLatency.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/EndToEndLatency.java
  - title: "Trogdor (README, 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/trogdor/README.md
resources:
  - title: "Kafka's system tests (tests/kafkatest)"
    url: https://github.com/apache/kafka/tree/4.4.0/tests
    kind: reference
    note: The ducktape suites that drive the verifiable producer and consumer against real clusters, for upgrades, failures and security.
  - title: "jq manual"
    url: https://jqlang.org/manual/
    kind: reference
    note: The JSON filter this lesson uses to pull values out of the tools' event lines.
---

## Testing the system, not the code

The tests so far checked a program. A **system check** treats the whole path, producer client, brokers, replication, consumer client and the settings of each, as a black box and asks one question: did every record that was acknowledged come out the other end, once? Kafka answers it for its own releases with **system tests**, Python suites run with the ducktape framework against real clusters, which upgrade, restart and break brokers while traffic flows ([tests/kafkatest](https://github.com/apache/kafka/tree/4.4.0/tests)). Their traffic comes from two tools that ship in `bin/`:

- **`kafka-verifiable-producer.sh`** writes the values `0`, `1`, `2`, ... and prints one JSON line per acknowledgement or error ([[delivery-guarantees]] read its output).
- **`kafka-verifiable-consumer.sh`** reads in a group and prints one JSON line per poll, per commit and, with `--verbose`, per record.

Both print machine-readable events instead of records, so a script can compare what was promised with what was delivered. Work goes under `~/lab/soak`:

```console runnable
$ mkdir -p ~/lab/soak

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic soak --partitions 3
Created topic soak.
```

## The producer side

```console runnable
$ kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic soak --max-messages 2000 --throughput 1000 --value-prefix 1 > ~/lab/soak/produced.json 2> ~/lab/soak/producer.log

$ head -2 ~/lab/soak/produced.json
{"timestamp":1794710894004,"name":"startup_complete"}
{"timestamp":1794710894230,"name":"producer_send_success","key":null,"value":"1.0","partition":1,"offset":0,"topic":"soak"}

$ tail -2 ~/lab/soak/produced.json
{"timestamp":1794710896012,"name":"shutdown_complete"}
{"timestamp":1794710896013,"name":"tool_data","sent":2000,"acked":2000,"target_throughput":1000,"avg_throughput":994.5300845350572}
```

- **`--max-messages 2000`**: send 2000 records, then stop. Without it the producer runs until it is stopped, which is what a soak test wants.
- **`--throughput 1000`**: at most about 1000 records a second; `-1`, the default, is as fast as it can. A fixed rate makes a long run comparable from hour to hour, and leaves the cluster room for other work.
- **`--value-prefix 1`**: each value is `1.` and the counter: `1.0`, `1.1`, ..., `1.1999`. The prefix names the run; the next section shows why that matters.
- **`--acks`** is `-1` (`all`) by default, and the tool sets `retries=0`, so a send that fails is reported as `producer_send_error` instead of being retried behind the scenes. Every value is either acknowledged once or reported as failed.
- **`> produced.json 2> producer.log`**: the events go to standard output, the client's log lines to standard error, kept apart so the JSON file holds only JSON.
- **`producer_send_success`** carries the value, the partition and the offset the broker gave it. The keys are `null` (no `--repeating-keys N`, which would cycle the keys `0` to `N-1`), so the sticky partitioner spreads batches over the three partitions.
- **`tool_data`**, the last line, sums up: `sent` and `acked` are both 2000, `target_throughput` is the `--throughput` asked for, and `avg_throughput` the rate the run reached, just under it. The partition of the first record varies from run to run.

Pull out the acknowledged values, one per line, sorted:

```console runnable
$ jq -r 'select(.name == "producer_send_success") | .value' ~/lab/soak/produced.json | sort > ~/lab/soak/acked.txt

$ wc -l < ~/lab/soak/acked.txt
2000
```

- **`jq -r 'select(.name == "producer_send_success") | .value'`** reads each JSON line, keeps those whose `name` is `producer_send_success`, and prints their `value` raw (`-r`, without quotes).
- **`sort`** sorts as text, not as numbers. That is deliberate: `comm`, below, needs both of its inputs in the same text order.

## The consumer side

```console runnable
$ timeout 60 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic soak --group-id soak-check --max-messages 2000 --verbose > ~/lab/soak/consumed.json 2> ~/lab/soak/consumer.log

$ jq -r .name ~/lab/soak/consumed.json | sort | uniq -c
      4 offsets_committed
      1 partitions_assigned
      1 partitions_revoked
   2000 record_data
      4 records_consumed
      1 shutdown_complete
      1 shutdown_requested
      1 startup_complete
```

- **`--group-id soak-check`** is required: the tool always reads in a group and commits.
- **`--max-messages 2000`** stops it after 2000 records. It has no timeout of its own, so **`timeout 60`** in front is the hard stop: if records are missing, `timeout` sends it SIGTERM after 60 seconds, and its shutdown hook still closes the consumer and prints its last events.
- **`--verbose`** adds a `record_data` line per record; without it there is only the summary per poll.
- **`jq -r .name | sort | uniq -c`** counts the events by name: 2000 `record_data` lines, one per record, and 4 `records_consumed` and 4 `offsets_committed`, one per poll. Here each poll returned 500 records, `max.poll.records` by default; how the fetches fall, and so these two counts, varies from run to run.
- **`partitions_revoked`** comes from closing the consumer at the end, which leaves the group. **`shutdown_requested`** comes from the tool's shutdown hook, which the JVM runs on every exit, so it appears even on a normal finish, after `shutdown_complete`.

The events, in the order they come:

```console runnable
$ grep -m3 -E 'partitions_assigned|records_consumed|offsets_committed' ~/lab/soak/consumed.json
{"timestamp":1794710900828,"name":"partitions_assigned","partitions":[{"topic":"soak","partition":0},{"topic":"soak","partition":1},{"topic":"soak","partition":2}]}
{"timestamp":1794710900906,"name":"records_consumed","count":500,"partitions":[{"topic":"soak","partition":1,"count":500,"minOffset":0,"maxOffset":499}]}
{"timestamp":1794710900919,"name":"offsets_committed","offsets":[{"topic":"soak","partition":1,"offset":500}],"success":true}
```

- **`partitions_assigned`**: the group gave this member all three partitions. It starts at the beginning, since **`--reset-policy`** is `earliest` by default.
- **`records_consumed`**: one per `poll()`, with the number of records and, per partition, how many and the lowest and highest offset. `maxOffset - minOffset + 1 = count` when no offset was skipped.
- **`offsets_committed`**: the tool commits after each poll, synchronously, unless **`--enable-autocommit`** is given. The offsets are the next ones to read (500 after 0 to 499), and `success: true` says the commit was accepted; a failed one carries an `error`. A crash between `records_consumed` and `offsets_committed` is where at-least-once duplicates come from (the last lesson).
- **`record_data`** lines carry each record's `key`, `value`, `topic`, `partition` and `offset`.
- The group protocol is **`--group-protocol`**, `classic` by default; `--group-protocol consumer` runs the KIP-848 protocol ([[rebalancing]]), and `--group-instance-id` gives the member a static id.

## Count lost and duplicated records

Three questions, each answered by comparing two sorted lists:

```sh runnable
cat > ~/lab/soak/check.sh <<'EOF'
#!/bin/bash
# check.sh PRODUCED.json CONSUMED.json: lost, duplicated and unacknowledged records; exit 1 on a loss
d=$(dirname "$1")
jq -r 'select(.name == "producer_send_success") | .value' "$1" | sort > "$d/acked.txt"
jq -r 'select(.name == "record_data") | .value' "$2" | sort > "$d/seen.txt"
sort -u "$d/seen.txt" > "$d/seen-once.txt"

acked=$(wc -l < "$d/acked.txt")
read_total=$(wc -l < "$d/seen.txt")
lost=$(comm -23 "$d/acked.txt" "$d/seen-once.txt" | wc -l)
duplicated=$(uniq -d "$d/seen.txt" | wc -l)
unacked=$(comm -13 "$d/acked.txt" "$d/seen-once.txt" | wc -l)

echo "acked $acked read $read_total lost $lost duplicated $duplicated unacked-but-read $unacked"
[ "$lost" -eq 0 ]
EOF
chmod +x ~/lab/soak/check.sh
```

- **`seen.txt`** is every value read, duplicates included; **`seen-once.txt`** the same without duplicates (`sort -u`).
- **Lost**: **`comm -23 acked seen-once`** prints the lines only in the first file, values that were acknowledged and never read. This is the one that must be 0: an acknowledged record that is not in the topic is data loss.
- **Duplicated**: **`uniq -d seen.txt`** prints each value that appears more than once in the sorted list. Under at-least-once delivery duplicates are allowed, and the count tells you how many the consumer side would have to absorb ([[consumer-patterns]]).
- **Unacknowledged but read**: **`comm -13`** prints the lines only in the second file: values the producer reported as failed, or never heard back about, but that are in the topic. The broker wrote them and the reply was lost. They are not a broker fault, but they show exactly the records a retrying producer without idempotence would have written twice ([[delivery-guarantees]]).
- **`[ "$lost" -eq 0 ]`** is the last command, so the script's exit status is 0 with no loss and 1 with any.

```console runnable
$ ~/lab/soak/check.sh ~/lab/soak/produced.json ~/lab/soak/consumed.json; echo "exit $?"
acked 2000 read 2000 lost 0 duplicated 0 unacked-but-read 0
exit 0
```

On one healthy node the answer is the boring one. The last lesson runs the same check while a broker is stopped and a consumer is killed.

## Every run needs values of its own

The check compares values, so values must not repeat between runs. Run the producer again with the same prefix, read the topic from the start with a new group, and check:

```console runnable
$ kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic soak --max-messages 2000 --value-prefix 1 > ~/lab/soak/produced-again.json 2>/dev/null

$ timeout 60 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic soak --group-id soak-check-2 --max-messages 4000 --verbose > ~/lab/soak/consumed-all.json 2>/dev/null

$ ~/lab/soak/check.sh ~/lab/soak/produced-again.json ~/lab/soak/consumed-all.json
acked 2000 read 4000 lost 0 duplicated 2000 unacked-but-read 0
```

Every value was "duplicated", though Kafka duplicated nothing: the topic simply holds two runs that wrote the same values. A check that reads a topic shared with an earlier run must tell the runs apart, with a prefix per run (`--value-prefix 2` here), a fresh topic per run, or both. The same holds for a soak test that restarts its producer: each restart gets a new prefix, or the counter starting again at 0 looks like duplicates.

## A soak check

A **soak** check is the same comparison over hours: a producer at a fixed rate, one or more consumers in a group, and the check run on the files at the end, or on windows of them while the run goes on. It finds what a two-minute run cannot: a slow leak of memory or file handles in a client, a log segment roll or a retention deletion that a consumer trips over, a rebalance every few hours, a consumer that falls slowly behind. In outline:

```sh
kafka-verifiable-producer.sh --bootstrap-server $B --topic soak --throughput 200 --value-prefix "$RUN" > produced.json 2> producer.log &
kafka-verifiable-consumer.sh --bootstrap-server $B --topic soak --group-id "soak-$RUN" --verbose > consumed.json 2> consumer.log &
# hours later: stop the producer, let the consumer catch up, stop it, then
./check.sh produced.json consumed.json
```

Meanwhile the operator watches the consumer group's lag ([[consumer-groups]]) and the brokers' metrics ([[monitoring]]). The `record_data` lines grow large over hours; a long soak drops `--verbose` and checks the `records_consumed` ranges instead, which show any gap in the offsets per partition.

## End-to-end latency

The perf tests of [[performance-testing]] measure throughput. **`kafka-e2e-latency.sh`** measures something else: how long one record takes from `send()` to the moment a consumer receives it. It sends one record, waits until its own consumer has it, records the time, and only then sends the next:

```console runnable
$ kafka-e2e-latency.sh --bootstrap-server localhost:9092 --topic e2e --num-records 3000 --producer-acks all --record-size 100
Topic "e2e" does not exist. Will create topic with 1 partition(s) and replication factor = 1
0	55.516957999999995
1000	0.56275
2000	0.506
Avg latency: 1.0354 ms
Percentiles: 50th = 0, 99th = 12, 99.9th = 42
```

- **`--num-records 3000`**, **`--record-size 100`**: 3000 records of 100 bytes. **`--producer-acks all`**: `1` or `all`, the only two it accepts. **`--command-config FILE`** would pass client settings. The old positional form (`kafka-e2e-latency.sh localhost:9092 e2e 3000 all 100`) is deprecated since 4.2 and goes in 5.0 ([EndToEndLatency.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/EndToEndLatency.java)).
- **`Topic "e2e" does not exist...`**: the tool creates its topic, with one partition and replication factor 1, if it is missing.
- **`0	55.516957999999995`**: every 1000th record it prints the record's number, a tab, and its latency in milliseconds, unrounded. Record 0 includes connecting and the first metadata fetch; later ones take about half a millisecond on one node.
- **`Avg latency`** and **`Percentiles`**: the mean, then the median, the 99th and the 99.9th percentile over all records. The percentiles are whole milliseconds, rounded down, so a median of `0` means most round trips took less than 1 ms; the slow tail, 12 ms at the 99th percentile, pulls the mean up to about 1 ms. The tail is what users notice, and what `acks=all` across three brokers, a GC pause or a busy disk raises.

Because it sends one record at a time and waits, the tool measures latency with no batching at all: the best case, not what an application with `linger.ms` sees. Run against a cluster with `--producer-acks all`, it shows the cost of replication to the in-sync replicas.

## Trogdor

For longer and harder runs, Kafka ships **Trogdor**, "a test framework for Apache Kafka" that runs workloads and injects faults, for development clusters only ([Trogdor](https://raw.githubusercontent.com/apache/kafka/4.4.0/trogdor/README.md)). It has two kinds of process, both started with `bin/trogdor.sh`:

- **Agents**, one per cluster node (`trogdor.sh agent -c trogdor.conf -n node0`), do the work on that node.
- **A coordinator** (`trogdor.sh coordinator -c trogdor.conf -n node0`) holds the tasks and tells agents what to run and when. Both have a REST API, and `trogdor.sh client` talks to it.

A **task** is a JSON spec naming a class, a start time and a duration, submitted with `trogdor.sh client createTask -t localhost:8889 -i produce0 --spec spec.json` and followed with `showTask --show-status`:

- **Workloads**: `ProduceBenchSpec` (produce latency and throughput), `ConsumeBenchSpec` (consume latency), `RoundTripWorkloadSpec` (produce and consume together, checking what comes back).
- **Faults**: `ProcessStopFaultSpec` pauses a process with SIGSTOP and resumes it with SIGCONT when the fault ends; `NetworkPartitionFaultSpec` cuts nodes off from each other with iptables.

A round-trip workload with a fault on a schedule is a soak test with failures built in. [[performance-testing]] starts an agent and a coordinator and runs a workload; the lab's single node cannot partition its own network, so the faults stay on paper here.

```mistakes
- **Running the verifiable consumer with no hard stop.** It has no timeout; a missing record keeps it waiting. Put `timeout N` in front.
- **Comparing numerically sorted lists with `comm`.** `comm` needs text order; `sort -n` output gives wrong answers. Sort both with plain `sort`.
- **Reusing values across runs.** A second run looks like a full set of duplicates. Use `--value-prefix`, a fresh topic, or both.
- **Calling an unacknowledged-but-read record a loss.** It is the opposite: a write whose reply was lost. Loss is acknowledged but never read.
- **Reading e2e latency as application latency.** The tool sends one record at a time with no batching; an application's records wait in batches.
```

## Practice

```quiz
id: sc-lost
question: Which records count as lost in the check?
options:
  - Records the producer reported as failed
  - text: Values that the producer saw acknowledged and the consumer never read
    correct: true
  - Values read twice
  - Values read but never acknowledged
explain: An acknowledged record is a promise; one that never appears is data loss.
```

```quiz
id: sc-unacked
question: The check reports `unacked-but-read 3`. What happened?
options:
  - Three records were lost
  - text: The broker wrote three records whose acknowledgement the producer never got, so it never counted them as acknowledged
    correct: true
  - The consumer invented three records
  - Three records were read before they were written
explain: These are the records a retrying producer without idempotence would duplicate.
```

```quiz
id: sc-prefix
question: Why does each run of the verifiable producer get its own `--value-prefix`?
options:
  - The broker refuses repeated values
  - text: The counter restarts at 0, so a second run on the same topic would look like duplicates of the first
    correct: true
  - It enables idempotence
  - It sets the record keys
explain: The check compares values, so values must identify one run.
```

```quiz
id: sc-e2e
question: What does kafka-e2e-latency.sh measure?
options:
  - The throughput of a batching producer
  - text: The time from sending one record to its own consumer receiving it, one record at a time
    correct: true
  - The replication lag of followers
  - The time a rebalance takes
explain: It waits for each record before sending the next, so it shows latency with no batching.
```

```quiz
id: sc-trogdor
question: What does a Trogdor ProcessStopFaultSpec do?
options:
  - Kills a broker with SIGKILL
  - text: Pauses a process with SIGSTOP and resumes it with SIGCONT when the fault ends
    correct: true
  - Deletes a topic
  - Cuts the network with iptables
explain: NetworkPartitionFaultSpec is the one that uses iptables.
```

```task
id: sc-audit
title: Prove a run lost nothing
goal: |
  The setup creates the topic `audit` with 2 partitions. Send 1500 records to it with the verifiable producer, with the value prefix `7`, writing its events to `~/lab/soak/produced.json`. Read all of them with the verifiable consumer in the group `audit-check`, with `--verbose` and a hard stop, writing its events to `~/lab/soak/consumed.json`.

  Then write the line `acked 1500 lost 0 duplicated 0` to `~/lab/soak/report.txt`, with the three numbers computed from the two files (not typed by hand).
folder: /home/learner/lab/soak
setup: |
  @include shared/testing.sh
  drop_group audit-check
  fresh_topic audit 2
  lab_dir soak
hints:
  - "`kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic audit --max-messages 1500 --value-prefix 7 > ~/lab/soak/produced.json 2>/dev/null`"
  - "`timeout 60 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic audit --group-id audit-check --max-messages 1500 --verbose > ~/lab/soak/consumed.json 2>/dev/null`"
  - "The setup emptied `~/lab/soak`, so the lesson's `check.sh` is gone: run its `jq`, `sort`, `comm` and `uniq` lines again, and print only acked, lost and duplicated into the report."
checks:
  - name: produced.json has 1500 acknowledgements with values 7.0 to 7.1499
    run: f=/home/learner/lab/soak/produced.json; jq -r 'select(.name == "producer_send_success") | .value' $f | sort -u | grep -c '^7\.[0-9]*$'
    expect: "1500"
  - name: consumed.json has 1500 record_data events
    run: jq -r 'select(.name == "record_data") | .value' /home/learner/lab/soak/consumed.json | grep -c '^7\.'
    expect: "1500"
  - name: the group audit-check committed all 1500
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group audit-check 2>/dev/null | awk '$2 == "audit" {s += $4} END {print s}'
    expect: "1500"
  - name: the report says nothing was lost or duplicated
    run: cat /home/learner/lab/soak/report.txt
    expect: acked 1500 lost 0 duplicated 0
solution: |
  mkdir -p ~/lab/soak
  kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic audit --max-messages 1500 --value-prefix 7 > ~/lab/soak/produced.json 2>/dev/null
  timeout 60 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic audit --group-id audit-check --max-messages 1500 --verbose > ~/lab/soak/consumed.json 2>/dev/null
  cd ~/lab/soak
  jq -r 'select(.name == "producer_send_success") | .value' produced.json | sort > acked.txt
  jq -r 'select(.name == "record_data") | .value' consumed.json | sort > seen.txt
  sort -u seen.txt > seen-once.txt
  echo "acked $(wc -l < acked.txt) lost $(comm -23 acked.txt seen-once.txt | wc -l) duplicated $(uniq -d seen.txt | wc -l)" > report.txt
  cat report.txt
  cd
```
