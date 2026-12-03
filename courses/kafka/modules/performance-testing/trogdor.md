---
id: trogdor
title: Trogdor and how others benchmark
summary: "Trogdor is the test framework that ships in Kafka's bin/: a coordinator that holds tasks and agents that run them, driven by JSON specs over a REST API. Write a trogdor.conf and a ProduceBench spec, run the agent and coordinator with small heaps, submit the task, read its status, run the same spec in exec mode, and stop both processes. Then compare how RabbitMQ, NATS, Pulsar and Redpanda benchmark, what the OpenMessaging Benchmark is for, how to read vendor benchmarks, and why the cloud services publish limits instead."
minutes: 45
objectives:
  - Say what Trogdor's coordinator, agents, tasks, workers, workloads and faults are
  - Write a `trogdor.conf` for one node and a `ProduceBenchSpec` with topics, a rate, a message count and producer settings
  - Start an agent and a coordinator with `trogdor.sh` and a small heap, and wait until they answer
  - Submit a task with `trogdor.sh client createTask`, follow it with `showTask` and `--show-status`, list tasks, and stop and destroy them
  - Run a spec without a coordinator with `trogdor.sh agent --exec`, and stop every Trogdor process
  - Compare RabbitMQ PerfTest, `nats bench`, `pulsar-perf`, the OpenMessaging Benchmark and published vendor benchmarks, and use cloud services' published limits
sources:
  - title: "Trogdor README, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/trogdor/README.md
  - title: "bin/trogdor.sh, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/bin/trogdor.sh
  - title: "ProduceBenchSpec.java, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/trogdor/src/main/java/org/apache/kafka/trogdor/workload/ProduceBenchSpec.java
  - title: "ProduceBenchWorker.java, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/trogdor/src/main/java/org/apache/kafka/trogdor/workload/ProduceBenchWorker.java
  - title: "CoordinatorClient.java, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/trogdor/src/main/java/org/apache/kafka/trogdor/coordinator/CoordinatorClient.java
  - title: "RabbitMQ PerfTest"
    url: https://perftest.rabbitmq.com/
  - title: "natscli bench command source"
    url: https://github.com/nats-io/natscli/blob/main/cli/bench_command.go
  - title: "Pulsar: pulsar-perf"
    url: https://pulsar.apache.org/docs/4.0.x/performance-pulsar-perf/
  - title: "OpenMessaging Benchmark"
    url: https://openmessaging.cloud/docs/benchmarks/
  - title: "Amazon Kinesis Data Streams quotas and limits"
    url: https://docs.aws.amazon.com/streams/latest/dev/service-sizes-and-limits.html
  - title: "Azure Event Hubs scalability"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-scalability
  - title: "Amazon MSK best practices"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/bestpractices.html
  - title: "Redis benchmark"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/benchmarks/
resources:
  - title: "OpenMessaging Benchmark on GitHub"
    url: https://github.com/openmessaging/benchmark
    kind: tool
    note: The vendor-neutral harness most published Kafka, Pulsar and Redpanda comparisons use; its workloads directory is a catalogue of benchmark shapes.
  - title: "Redpanda vs. Kafka: a performance comparison (Redpanda, 2022)"
    url: https://redpanda.com/blog/redpanda-vs-kafka-performance-benchmark
    kind: article
    note: A vendor benchmark, run by Redpanda, with its hardware, workloads and OMB changes.
  - title: "Kafka vs Redpanda performance: do the claims add up? (Jack Vanlightly, 2023)"
    url: https://jack-vanlightly.com/blog/2023/5/15/kafka-vs-redpanda-performance-do-the-claims-add-up
    kind: article
    note: A rerun and extension of that benchmark by a Confluent employee, with his OMB fork and every change listed.
  - title: "Benchmarking Apache Kafka, Apache Pulsar, and RabbitMQ (Confluent, 2020)"
    url: https://www.confluent.io/blog/kafka-fastest-messaging-system/
    kind: article
    note: A vendor benchmark, run by Confluent with OMB; StreamNative, a Pulsar vendor, published a rebuttal.
  - title: "Google Cloud Pub/Sub quotas and limits"
    url: https://cloud.google.com/pubsub/quotas
    kind: reference
    note: The published throughput quotas a Pub/Sub design is sized against.
---

## What Trogdor is

The perf tools run one client for one run. Trogdor is for longer and harder runs: "a test framework for Apache Kafka" that "can run benchmarks and other workloads" and "can also inject faults in order to stress test the system" ([README](https://raw.githubusercontent.com/apache/kafka/4.4.0/trogdor/README.md)). Kafka's own system tests use it. [[testing-kafka-apps]] described its parts; this lesson runs it.

- **The coordinator**, one process, holds the **tasks**. A task is anything to do on the cluster: a benchmark, a fault, a workload. When a task's start time comes, the coordinator creates **workers** for it on the agents.
- **An agent**, one process per cluster node, runs the workers: for a produce benchmark, the agent's process is the producer.
- Both have a **REST API** taking JSON, and `trogdor.sh client` (for the coordinator) and `trogdor.sh agent-client` (for an agent) send its requests without hand-written JSON. All requests are idempotent except shutdown.
- **Workloads**: `ProduceBenchSpec` (one producer, latency and throughput), `ConsumeBenchSpec` (consumers, latency), `RoundTripWorkloadSpec` (produce and read back, checking every record), and `ExternalCommandSpec`, which runs any program as a worker and reads JSON status lines from its stdout.
- **Faults**: `ProcessStopFaultSpec` stops a process with SIGSTOP and resumes it with SIGCONT when the fault ends, as the first lesson of this module did by hand; `NetworkPartitionFaultSpec` cuts nodes apart with iptables.

The README warns that Trogdor "should only be used in development environment and it is designed to allow users to inject commands": anyone who can reach its ports can run commands as its user. Never expose those ports.

`bin/trogdor.sh` takes an action, `agent`, `coordinator`, `client` or `agent-client`, sets `INCLUDE_TEST_JARS=1` and runs the matching class through `kafka-run-class.sh`. That script's default heap for a tool is 256 MB; with the broker already in this 2 GB lab, give each Trogdor JVM less with `KAFKA_HEAP_OPTS` in front of the command.

## The platform file

Agents and the coordinator read the same JSON file, naming each node, its host and the two ports. For the lab's one node, the example Kafka ships as `config/trogdor.conf`, written to ~/lab:

```sh runnable
mkdir -p ~/lab/trogdor
cat > ~/lab/trogdor/trogdor.conf <<'EOF'
{
  "platform": "org.apache.kafka.trogdor.basic.BasicPlatform",
  "nodes": {
    "node0": {
      "hostname": "localhost",
      "trogdor.agent.port": 8888,
      "trogdor.coordinator.port": 8889
    }
  }
}
EOF
```

- **`platform`**: the class that describes the cluster; `BasicPlatform` reads the `nodes` map.
- **`node0`**: the node's name, which every process is started with (`-n node0`) and which specs use to say where a worker runs.
- **`trogdor.agent.port`** 8888 and **`trogdor.coordinator.port`** 8889: the REST ports. On a real cluster every node has an agent, and one also runs the coordinator.

## A ProduceBench spec

```sh runnable
cat > ~/lab/trogdor/produce.json <<'EOF'
{
  "class": "org.apache.kafka.trogdor.workload.ProduceBenchSpec",
  "durationMs": 120000,
  "producerNode": "node0",
  "bootstrapServers": "localhost:9092",
  "targetMessagesPerSec": 2000,
  "maxMessages": 10000,
  "producerConf": { "acks": "all", "linger.ms": "5" },
  "activeTopics": {
    "bench[1-2]": { "numPartitions": 3, "replicationFactor": 1 }
  }
}
EOF
```

The fields, from `ProduceBenchSpec` in 4.4:

- **`class`**: the task type, a full Java class name.
- **`startMs`** (left out here) and **`durationMs`**: when the task starts, in ms since 1970 (0 or absent means now), and how long it may last. The worker stops early when it has sent `maxMessages`.
- **`producerNode`**: the agent that runs the producer. **`bootstrapServers`**: the brokers.
- **`targetMessagesPerSec`**: the rate. The worker's throttle counts sends per 100 ms period and, before sleeping, flushes the producer, so the sleep is not counted in any record's latency.
- **`maxMessages`**: records to send.
- **`producerConf`**, and also **`commonClientConf`** and **`adminClientConf`**: client settings, as strings.
- **`activeTopics`**: topics to create and write to. `bench[1-2]` expands to `bench1` and `bench2`; each gets 3 partitions and 1 replica. The worker sends to each partition in turn. **`inactiveTopics`**, not used here, are created and never written, to test a broker with idle partitions.
- Left at their defaults: **`keyGenerator`**, sequential 4-byte keys; **`valueGenerator`**, constant 512-byte values; **`transactionGenerator`**, none; **`useConfiguredPartitioner`** `false`, so the worker picks the partition, not the producer's partitioner; **`skipFlush`** `false`.

## Starting the agent and the coordinator

```sh runnable
cd ~/lab/trogdor
KAFKA_HEAP_OPTS="-Xmx128m -Xms64m" nohup trogdor.sh agent -c ~/lab/trogdor/trogdor.conf -n node0 > ~/lab/trogdor/agent.log 2>&1 &
KAFKA_HEAP_OPTS="-Xmx128m -Xms64m" nohup trogdor.sh coordinator -c ~/lab/trogdor/trogdor.conf -n node0 > ~/lab/trogdor/coordinator.log 2>&1 &
i=0; until curl -sf localhost:8888/agent/status > /dev/null && curl -sf localhost:8889/coordinator/status > /dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
```

```console runnable
$ curl -s localhost:8889/coordinator/status; echo
{"serverStartMs":1794777557153}
```

- **`KAFKA_HEAP_OPTS="-Xmx128m -Xms64m"`** before the command sets the heap for that one process only, without changing the shell.
- **`nohup ... > file 2>&1 &`**: in the background, its output in a log, kept running if the terminal closes. Each log starts with `Starting agent process.` or `Starting coordinator process.`.
- **`-c`** the platform file, **`-n node0`** which node this process is.
- **The `until` loop** asks each REST API for its status once a second and stops when both answer, or gives up after 60 tries so a process that never starts cannot hang the terminal. **`curl -sf`** is silent and fails on an HTTP error, so the loop goes on while a port is not ready.
- **`/coordinator/status`** returns one field, `serverStartMs`: when the coordinator started, in ms since 1970. `1794777557153` is 21:19:17 UTC; the task below finished eleven seconds later.

## Submitting a task

```console runnable
$ KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client createTask -t localhost:8889 -i produce1 --spec ~/lab/trogdor/produce.json
Sent CreateTaskRequest for task produce1.

$ i=0; until KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client showTask -t localhost:8889 -i produce1 | grep -q ' is DONE' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client showTask -t localhost:8889 -i produce1 --show-status
Task produce1 of type org.apache.kafka.trogdor.workload.ProduceBenchSpec is DONE. FINISHED at 2026-11-15T21:19:27.686Z after 6s
Status: {
  "totalSent" : 10000,
  "averageLatencyMs" : 22.283,
  "p50LatencyMs" : 8,
  "p95LatencyMs" : 44,
  "p99LatencyMs" : 275,
  "transactionsCommitted" : 0
}
```

- **`client createTask -t localhost:8889 -i produce1 --spec FILE`**: `-t` the coordinator, `-i` the task ID (your choice, unique), `--spec` a file or the JSON itself. Creating the same ID again with the same spec is a no-op; with a different spec, a 409 error.
- **`showTask -i produce1`** prints one line: the ID, the type, the state and, for a finished task, `FINISHED`, `CANCELLED` or `FAILED`, when (in the node's time zone, UTC here, hence the `Z`) and how long it ran. The states are `PENDING` (waiting for `startMs`), `RUNNING`, `STOPPING` and `DONE`. **The `until` loop** waits for `DONE` and gives up after 60 tries, so a task that never finishes cannot hang the terminal; each `showTask` is a short JVM, so a try takes a second or two.
- **`--show-status`** adds the worker's last status: **`totalSent`**, the sends that completed (a failed send is logged as an error and still counted); **`averageLatencyMs`** and **`p50LatencyMs`**, **`p95LatencyMs`**, **`p99LatencyMs`**, from a histogram of send-to-callback times in ms; **`transactionsCommitted`**. The status is updated every 30 seconds while the task runs, and once at the end.

Here `totalSent` is the spec's `maxMessages`, 10000, and the task ran for 6 seconds. 10000 records at 2000 a second need five; the other second went to creating the topics and starting the producer. The latencies spread wide: 8 ms at the median and 44 ms at the 95th percentile, but 275 ms at the 99th, a tail that pulls the average up to 22.3 ms. One run on a shared machine is not a measurement, which is why this module repeats runs and takes the median.

The records are in the two topics, spread over six partitions:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic 'bench[12]'
bench1:0:1666
bench1:1:1667
bench1:2:1667
bench2:0:1667
bench2:1:1666
bench2:2:1667
```

`--topic` of `kafka-get-offsets.sh` also takes a regular expression, so `'bench[12]'` (quoted, so the shell leaves the brackets alone) matches both topics. The worker sent to the six partitions in turn, so each holds a sixth of the 10000, give or take one; which partitions get the extra record depends on the order the worker happens to hold them in.

`showTasks` lists every task, and `stopTask` and `destroyTask` end one:

```console runnable
$ KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client showTasks -t localhost:8889
ID       TYPE                                               STATE INFO                                          
produce1 org.apache.kafka.trogdor.workload.ProduceBenchSpec DONE  FINISHED at 2026-11-15T21:19:27.686Z after 6s 

$ KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client destroyTask -t localhost:8889 -i produce1
Sent DestroyTaskRequest for task produce1.
```

- **`showTasks`** prints a grid with the columns `ID`, `TYPE`, `STATE` and `INFO`, each as wide as its longest value. It takes `--id` (repeatable), `--id-pattern REGEX` or `--state` to filter.
- **`stopTask -i ID`** stops a running task early: its workers end and it goes to `DONE` with `CANCELLED`. **`destroyTask -i ID`** removes a task, so its ID can be used again.

A real test chains tasks with start times: a ProduceBench from now for ten minutes, a `ProcessStopFaultSpec` on a broker's node starting two minutes in for 30 seconds, and a `RoundTripWorkloadSpec` checking that nothing was lost. The lab's single node cannot partition its own network, and stopping its only broker stops everything, so the faults stay on paper here; the hand-made pause of the first lesson is the same fault.

## Exec mode

For one task on one node, the coordinator is not needed. `trogdor.sh agent --exec SPEC` starts an agent, runs the spec, prints the result and exits. It still opens the agent's port, so stop the running agent first:

```sh runnable
pkill -f 'org[.]apache[.]kafka[.]trogdor[.]agent[.]Agent'
i=0; while pgrep -f 'org[.]apache[.]kafka[.]trogdor[.]agent[.]Agent' > /dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
KAFKA_HEAP_OPTS="-Xmx128m -Xms64m" trogdor.sh agent -c ~/lab/trogdor/trogdor.conf -n node0 --exec ~/lab/trogdor/produce.json > ~/lab/trogdor/exec.txt 2>&1
```

```console runnable
$ grep -A7 '^Task succeeded' ~/lab/trogdor/exec.txt
Task succeeded with status {
  "totalSent" : 801,
  "averageLatencyMs" : 75.60674,
  "p50LatencyMs" : 32,
  "p95LatencyMs" : 212,
  "p99LatencyMs" : 213,
  "transactionsCommitted" : 0
}
```

- **`pkill -f 'org[.]apache[.]kafka[.]trogdor[.]agent[.]Agent'`** sends SIGTERM to the running agent, whose shutdown hook stops it cleanly. The brackets match a literal dot and keep the pattern from matching the `pkill` command itself. **The `while` loop** waits up to 30 seconds for it to go.
- **`--exec FILE`**: run this spec, then exit; the exit code is 0 if the task succeeded. The output starts with `Starting agent process.`, then `Waiting for completion of task:` and the spec as the agent understood it, then `Task succeeded with status` and the status, or `Task failed with status ... and error ...`, and ends with `Running agent shutdown hook.` as the process exits by itself. The `grep -A7` keeps the `Task succeeded` line and up to seven lines after it, room for a status like the one `--show-status` printed.

That is not what came back. The status is one string, `"Creating 2 topic(s)"`, the first status a ProduceBench worker sets, before it creates its topics and before it sends a single record; then the agent shut down. The coordinator did that. It is still running, and every second it asks the agent on node0's port, 8888, for its workers. The exec agent now answers on that port with a worker the coordinator never created, and the coordinator stops any worker it does not know. A stopped ProduceBench ends without an error, so exec mode reports `Task succeeded` with whatever status the worker had at that moment. Two habits follow: stop the coordinator as well before an `--exec` run with the same platform file, and read the status, not only the word `succeeded`. A status with `totalSent` is a finished run; a string like this one is a worker that never got going.

The coordinator's log has its side of it:

```console runnable
$ grep -m1 -i 'unknown worker' ~/lab/trogdor/coordinator.log
[2026-11-15 21:19:38,431] WARN node0: scheduling unknown worker with ID 3309975175562515830 for stopping. (org.apache.kafka.trogdor.coordinator.NodeManager)
```

`scheduling unknown worker ... for stopping` is the coordinator's `NodeManager` finding a worker on `node0` that it never created, the exec agent's, and stopping it, as the paragraph above says. It logs it as a `WARN`, once per worker; the exec agent's own output shows nothing of it.

Stop the coordinator as well, and run the same spec again:

```sh runnable
pkill -f 'org[.]apache[.]kafka[.]trogdor[.]coordinator[.]Coordinator'
i=0; while pgrep -f 'org[.]apache[.]kafka[.]trogdor[.]coordinator[.]Coordinator' > /dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
KAFKA_HEAP_OPTS="-Xmx128m -Xms64m" trogdor.sh agent -c ~/lab/trogdor/trogdor.conf -n node0 --exec ~/lab/trogdor/produce.json > ~/lab/trogdor/exec2.txt 2>&1
```

```console runnable
$ grep -A7 '^Task succeeded' ~/lab/trogdor/exec2.txt
Task succeeded with status {
  "totalSent" : 10000,
  "averageLatencyMs" : 6.8101,
  "p50LatencyMs" : 6,
  "p95LatencyMs" : 12,
  "p99LatencyMs" : 18,
  "transactionsCommitted" : 0
}
```

This time the status is a finished run: `totalSent` 10000, the average and the percentiles, and `transactionsCommitted` 0, because the spec is not transactional. With no coordinator to stop it, the exec agent ran the ProduceBench to the end; `-A7` holds all seven lines of the status. The same 10000 records went to `bench1` and `bench2` again, on top of the first run's.

Exec mode is the convenient way to use Trogdor's workloads as a better perf test on one machine: a JSON spec checked into a repository is a reproducible benchmark.

## Stopping Trogdor

The agent and the coordinator are both stopped now, but this is the step that ends any Trogdor session, whatever is left running: stop every Trogdor process and wait until they are gone:

```sh runnable
pkill -f 'org[.]apache[.]kafka[.]trogdor[.]'
i=0; while pgrep -f 'org[.]apache[.]kafka[.]trogdor[.]' > /dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
cd ~
```

```console runnable
$ pgrep -fc 'org[.]apache[.]kafka[.]trogdor[.]'
0
```

`pgrep -fc` counts the matching processes: none are left. It exits with status 1 when it finds none, which is fine here. The coordinator's REST API also takes a shutdown request, `PUT /coordinator/shutdown`, whose `stopAgents` field asks it to stop the agents as well; on one node a signal is simpler.

```mistakes
- **Starting Trogdor JVMs with the default heap beside a broker in a small machine.** Each takes up to 256 MB; set `KAFKA_HEAP_OPTS`.
- **Exposing the agent or coordinator ports.** Trogdor runs commands for whoever asks; development clusters only.
- **Running `--exec` while an agent already holds port 8888.** The exec agent cannot open its REST port.
- **Running `--exec` while a coordinator still runs with the same platform file.** The coordinator stops the exec agent's worker as unknown, and exec mode still prints `Task succeeded`; stop the coordinator first, and check that the status has `totalSent`.
- **Leaving out `activeTopics`.** The worker fails with `You must specify at least one active topic.`; the topics a ProduceBench writes to must be in the spec.
- **Reading a task's status while it runs and calling it the result.** It is refreshed every 30 seconds; wait for `DONE`.
- **Reusing a task ID with a different spec.** The coordinator answers 409; destroy the old task first, or use a new ID.
- **Leaving Trogdor running when you are done.** Stop the processes and check that `pgrep` finds none.
```

## How others do it

Every messaging system ships or recommends a load generator, and they measure much the same things: a rate, a message size, producers and consumers, and latency percentiles. They differ in where latency is measured and in whether a stall can hide.

| System | Tool | What it measures | Notes |
| --- | --- | --- | --- |
| Kafka | `kafka-producer-perf-test.sh`, `kafka-consumer-perf-test.sh`, `kafka-share-consumer-perf-test.sh`, `kafka-e2e-latency.sh`, Trogdor | produce latency (send to ack), consume rate, closed-loop end-to-end latency | bundled in `bin/`; one client per run, or Trogdor workloads across agents |
| RabbitMQ | PerfTest (`java -jar perf-test.jar`) | publish and consume rates per second and **consumer latency** (publish to delivery), confirm latency | `-x` producers, `-y` consumers, `-s` size, `-r` rate, `-z` seconds, `--quorum-queue` or `--stream-queue`; Prometheus metrics with `-mpr` |
| NATS | `nats bench` | publish and subscribe rates; request-reply latency in service mode | `nats bench pub SUBJECT`, `nats bench sub SUBJECT`, `nats bench js pub sync SUBJECT` (or `async`, `atomic`, `fast`); `--msgs`, `--size`, `--clients`, `--throughput`, `--csv` |
| Pulsar | `pulsar-perf` | produce and consume rates, latency percentiles to 99.99th and max | `pulsar-perf produce TOPIC` with `-r` rate and `-m` count; also `consume`, `read`, `transaction` |
| Redis Streams | `redis-benchmark` | requests per second and latency percentiles per command | `-t` picks built-in tests, or give any command (`XADD s '*' f v`) after the options; `-n` requests, `-c` clients, `-P` pipelining |
| Redpanda | the Kafka tools work unchanged; Redpanda publishes OMB results | as Kafka's tools | its benchmark claims are vendor sources (below) |
| OpenMessaging Benchmark | a driver and workers, one driver per system | publish rate, publish latency, **publish delay**, end-to-end latency, backlog | drivers for Kafka, Pulsar, RabbitMQ, NATS JetStream, RocketMQ, Redis and more; YAML workloads |
| Kinesis, Event Hubs, Pub/Sub, MSK | none to run; published limits and sizing guidance | per-shard, per-unit or per-broker limits | you size against the limit, then load-test your own client |

What the rows say:

- **RabbitMQ PerfTest** measures latency at the consumer: each message carries its send time, and the consumer computes the latency on delivery. A line reads `id: test-101517-299, time 1.000 s, sent: 188898 msg/s, received: 85309 msg/s, min/median/75th/95th/99th consumer latency: 24/234/364/462/474 ms` ([PerfTest](https://perftest.rabbitmq.com/)). That is end-to-end latency under load, which Kafka's perf tests do not report and its e2e tool measures only one record at a time. By default the timestamps use `System.nanoTime()`, so producer and consumer must run in one JVM; `--use-millis` uses wall clocks for separate machines with synchronised clocks. PerfTest can run its own scenarios against quorum queues and streams ([[rabbitmq-compared]]).
- **`nats bench`** in the current CLI has subcommands per mode: core NATS `pub` and `sub`, JetStream `js pub sync`, `async`, `atomic` (atomic batches, also accepted as `batch`) and `fast`, consumers `js ordered`, `js consume` and others, KV, and `service request`/`serve` for request-reply latency ([bench_command.go](https://github.com/nats-io/natscli/blob/main/cli/bench_command.go)). `--throughput` caps the rate across all clients and `--csv` saves the results, the same habits as this module's sweep. Older CLI releases used one command with `--pub` and `--sub` counts; check `nats bench --help` for the installed version. [[nats-jetstream-compared]] runs it.
- **`pulsar-perf produce`** prints a line every 10 seconds such as `Throughput produced: 100.0 msg/s --- 0.8 Mbit/s --- failure 0.0 msg/s --- Latency: mean: 3.437 ms - med: 3.328 - 95pct: 4.656 - 99pct: 5.071 - 99.9pct: 5.519 - 99.99pct: 5.588 - Max: 5.588`, then aggregated throughput and latency when it stops ([pulsar-perf](https://pulsar.apache.org/docs/4.0.x/performance-pulsar-perf/)). Note it reports the 99.99th percentile, where Kafka's producer summary stops at the 99.9th and the maximum, and that `pulsar-perf consume` reports end-to-end latency for a stream of records, which Kafka's perf tests do not.
- **`redis-benchmark`** ships with Redis and measures one command at a time from many clients; its page shows pipelining (`-P`) raising the request rate a great deal, so a result means something only if the application pipelines the same way ([Redis benchmark](https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/benchmarks/)). For streams, it times `XADD` round trips, not a consumer's delivery.
- **The OpenMessaging Benchmark (OMB)** is the vendor-neutral harness: one framework, a driver per system, the same YAML workload for all of them, with fields such as `topics`, `partitionsPerTopic`, `messageSize`, `producersPerTopic`, `subscriptionsPerTopic`, `producerRate`, `consumerBacklogSizeGB` and `testDurationMinutes` ([OMB](https://openmessaging.cloud/docs/benchmarks/)). Its producer sends at an **intended time** from a rate limiter and records the **publish delay**, how far each send ran behind schedule; the docs call a large or growing delay "a sign that the workload configuration cannot achieve the requested throughput". That is the coordinated-omission check of the first lesson, built in. Because the same harness runs every system, it is what published comparisons use, and what you should use for your own.

**Vendor benchmarks.** Most published Kafka comparisons are run with OMB by a vendor with a stake in the result. Read them as claims to check, and look at what was tuned:

- **Redpanda (vendor)** published in 2022 that it "delivers at least 10x faster tail latencies than Apache Kafka and uses up to 3x fewer nodes", from OMB runs on AWS i3en instances at 50, 500 and 1,000 MB/s with Kafka 3.2 ([Redpanda](https://redpanda.com/blog/redpanda-vs-kafka-performance-benchmark)).
- **Jack Vanlightly**, who works at Confluent (a Kafka vendor), reran it on the same hardware with Redpanda's OMB fork after fixing what he found, including a Kafka setting (`log.flush.interval.messages=1`) that forced an fsync on every message batch and an OMB bug that dropped latency data, then changed one thing at a time: 50 producers instead of 4, record keys, runs of 24 hours, retention reached, backlogs drained. His conclusion was that the claims were "greatly exaggerated", that results swung with each change, and that "benchmarks are really only useful when you run them yourself and for your own specific workload" ([Vanlightly](https://jack-vanlightly.com/blog/2023/5/15/kafka-vs-redpanda-performance-do-the-claims-add-up)).
- **Confluent (vendor)** published in 2020 that Kafka beat Pulsar and RabbitMQ on throughput and had the lowest end-to-end latency up to the 99.9th percentile, with RabbitMQ lowest at low throughput, using OMB ([Confluent](https://www.confluent.io/blog/kafka-fastest-messaging-system/)). StreamNative, a Pulsar vendor, replied that the durability settings compared were not equivalent: asynchronous durability for Kafka, synchronous for Pulsar ([StreamNative](https://streamnative.io/blog/perspective-on-pulsars-performance-compared-to-kafka)).

The lesson of the exchange is the method of this module: each side's result was true for its workload and its settings, and the arguments were about which knobs were held equal.

**Cloud services publish limits instead.** A managed service cannot be benchmarked in the abstract, because its capacity is what you buy. So the providers publish units and limits, and you size against them:

- **Kinesis Data Streams**: each shard takes up to 1 MB/s or 1,000 records/s of writes ([quotas](https://docs.aws.amazon.com/streams/latest/dev/service-sizes-and-limits.html)); throughput is shards times that.
- **Azure Event Hubs**: one throughput unit (Standard) allows "up to 1 MB per second or 1,000 events per second" in and 2 MB/s or 4,096 events/s out; Premium processing units are quoted as "~5-10 MB/s ingress" for one unit, and the page says to "validate with load tests" ([scalability](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-scalability)).
- **Google Pub/Sub** publishes throughput quotas per project and region ([quotas](https://cloud.google.com/pubsub/quotas)).
- **Amazon MSK** runs real Kafka, so the brokers are yours to benchmark: its best practices give recommended partitions per broker size and a CPU ceiling of 60%, and say to "run performance tests to verify that your client configurations allow you to meet your performance objectives" ([MSK](https://docs.aws.amazon.com/msk/latest/developerguide/bestpractices.html)).

What you still test on a cloud service is your own client: its batching, its retries when throttled, and its end-to-end latency, with the same tools and the same method. [[cloud-services-compared]] compares the services themselves.

When you would pick each:

- **Kafka's own tools** for a quick, single-client answer on a Kafka or Kafka-compatible cluster (Redpanda included), and **Trogdor** for repeatable specs, workloads across nodes and faults.
- **OMB** when comparing systems, or Kafka against itself on new hardware, with one workload definition and a publish-delay check.
- **RabbitMQ PerfTest**, **`nats bench`**, **`pulsar-perf`** for their own systems, where they know the protocol's options (confirms, quorum queues, JetStream acks, Pulsar batching) better than any generic harness.
- **The published limits** for sizing a managed service, then your own load test for your client.

## Practice

```quiz
id: tg-roles
question: In Trogdor, which process actually runs a ProduceBench producer?
options:
  - The coordinator
  - text: The agent on the node named in producerNode
    correct: true
  - The broker
  - trogdor.sh client
explain: The coordinator holds tasks and creates workers on agents; the agent runs them.
```

```quiz
id: tg-done
question: "showTask prints: Task produce1 of type ...ProduceBenchSpec is DONE. FINISHED at ... after 5s. What does it say about the task?"
options:
  - It is still sending
  - text: It ended normally after 5 seconds; CANCELLED would mean stopped, FAILED an error
    correct: true
  - It failed
  - It is waiting for its start time
explain: DONE is the last state; FINISHED, CANCELLED or FAILED says how it got there.
```

```quiz
id: tg-exec
question: What does trogdor.sh agent --exec spec.json do?
options:
  - Submits the spec to the coordinator
  - text: Starts an agent, runs that one task without a coordinator, prints its status and exits
    correct: true
  - Validates the spec without running it
  - Runs the spec on every node in the platform file
explain: Exec mode is for a quick single-node run; it still opens the agent's port.
```

```quiz
id: tg-flush
question: Why does ProduceBench flush its producer before its throttle sleeps?
options:
  - To save memory
  - text: So the time spent sleeping is not added to the latency of records still waiting in the producer's buffer
    correct: true
  - To commit transactions
  - Because the broker requires it
explain: The worker's comment says it "avoids including throttling latency in latency measurements".
```

```quiz
id: tg-omb
question: What does the OpenMessaging Benchmark's publish delay tell you?
options:
  - The broker's disk latency
  - text: How far each send ran behind its intended time; a large or growing delay means the run did not achieve the requested rate
    correct: true
  - The consumer lag
  - The network round trip
explain: It is the built-in check against coordinated omission.
```

```quiz
id: tg-vendor
question: Two vendors publish OMB results that contradict each other. What is the right first step?
options:
  - Trust the newer one
  - Trust the one with more nodes
  - text: Compare what each held equal (durability settings, producers, keys, run length, retention), then run your own workload
    correct: true
  - Average them
explain: Each result can be true for its settings; the argument is about which settings are fair.
```

```task
id: tg-exec-task
title: A ProduceBench in exec mode
goal: |
  Write `~/lab/trogdor/trogdor.conf` for one node `node0` on localhost (agent port 8888, coordinator port 8889), and a spec `~/lab/trogdor/bench.json` for a `ProduceBenchSpec` that runs on `node0` against `localhost:9092`, sends 4000 records at 1000 a second with `acks` `all`, to one active topic `tbench` with 2 partitions and replication factor 1, with `durationMs` 120000. Run it with `trogdor.sh agent --exec` and a heap of at most 128 MB, saving all its output to `~/lab/trogdor/exec.txt`. No Trogdor process may be left running.
setup: |
  @include shared/perf.sh
  trogdor_down
  labdir trogdor
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic tbench >/dev/null 2>&1 || true
hints:
  - "The topic goes in `activeTopics`: `{\"tbench\": {\"numPartitions\": 2, \"replicationFactor\": 1}}`; `producerConf` values are strings: `{\"acks\": \"all\"}`."
  - "`KAFKA_HEAP_OPTS=\"-Xmx128m\" trogdor.sh agent -c ~/lab/trogdor/trogdor.conf -n node0 --exec ~/lab/trogdor/bench.json > ~/lab/trogdor/exec.txt 2>&1`"
checks:
  - name: the platform file names node0 with both ports
    run: |
      tr -d ' \n' < /home/learner/lab/trogdor/trogdor.conf | grep -oE '"node0":\{[^}]*\}'
    match: '"node0":\{("[a-z.]+":("localhost"|8888|8889),?){3}\}'
  - name: the spec is a ProduceBenchSpec for 4000 records at 1000 a second
    run: |
      tr -d ' \n' < /home/learner/lab/trogdor/bench.json | grep -oE '"(class|producerNode|bootstrapServers|targetMessagesPerSec|maxMessages)":("[^"]*"|[0-9]+)' | sort
    expect: |
      "bootstrapServers":"localhost:9092"
      "class":"org.apache.kafka.trogdor.workload.ProduceBenchSpec"
      "maxMessages":4000
      "producerNode":"node0"
      "targetMessagesPerSec":1000
  - name: the task succeeded and sent 4000 records
    run: |
      grep -E '^Task succeeded|"totalSent" : ' /home/learner/lab/trogdor/exec.txt
    expect: |
      Task succeeded with status {
        "totalSent" : 4000,
  - name: tbench has 2 partitions holding 4000 records
    run: "kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic tbench 2>/dev/null | awk -F: '{n++; s+=$3} END {print n, s}'"
    expect: 2 4000
  - name: the spec asked for acks=all
    run: |
      tr -d ' \n' < /home/learner/lab/trogdor/bench.json | grep -o '"acks":"all"'
    expect: '"acks":"all"'
  - name: no Trogdor process is running
    run: pgrep -fc 'org[.]apache[.]kafka[.]trogdor[.]' || true
    expect: "0"
solution: |
  mkdir -p ~/lab/trogdor
  printf '%s\n' '{"platform": "org.apache.kafka.trogdor.basic.BasicPlatform", "nodes": {"node0": {"hostname": "localhost", "trogdor.agent.port": 8888, "trogdor.coordinator.port": 8889}}}' > ~/lab/trogdor/trogdor.conf
  printf '%s\n' '{"class": "org.apache.kafka.trogdor.workload.ProduceBenchSpec", "durationMs": 120000, "producerNode": "node0", "bootstrapServers": "localhost:9092", "targetMessagesPerSec": 1000, "maxMessages": 4000, "producerConf": {"acks": "all"}, "activeTopics": {"tbench": {"numPartitions": 2, "replicationFactor": 1}}}' > ~/lab/trogdor/bench.json
  KAFKA_HEAP_OPTS="-Xmx128m" trogdor.sh agent -c ~/lab/trogdor/trogdor.conf -n node0 --exec ~/lab/trogdor/bench.json > ~/lab/trogdor/exec.txt 2>&1
```

```task
id: tg-coordinator-task
title: A task through the coordinator
goal: |
  Start a Trogdor agent and coordinator for `node0` (platform file `~/lab/trogdor/trogdor.conf`, which the setup writes), each with a heap of at most 128 MB. Submit the spec `~/lab/trogdor/queue.json` (also written by the setup: 3000 records to `qbench`) as the task `queue1`, wait until it is DONE, and save the output of `showTask` for `queue1` with its status to `~/lab/trogdor/queue1.txt`. Then stop both Trogdor processes.
setup: |
  @include shared/perf.sh
  trogdor_down
  labdir trogdor
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic qbench >/dev/null 2>&1 || true
  printf '%s\n' '{"platform": "org.apache.kafka.trogdor.basic.BasicPlatform", "nodes": {"node0": {"hostname": "localhost", "trogdor.agent.port": 8888, "trogdor.coordinator.port": 8889}}}' > /home/learner/lab/trogdor/trogdor.conf
  printf '%s\n' '{"class": "org.apache.kafka.trogdor.workload.ProduceBenchSpec", "durationMs": 120000, "producerNode": "node0", "bootstrapServers": "localhost:9092", "targetMessagesPerSec": 1000, "maxMessages": 3000, "activeTopics": {"qbench": {"numPartitions": 1, "replicationFactor": 1}}}' > /home/learner/lab/trogdor/queue.json
hints:
  - "Start each with `KAFKA_HEAP_OPTS=\"-Xmx128m\" nohup trogdor.sh agent -c ~/lab/trogdor/trogdor.conf -n node0 > ~/lab/trogdor/agent.log 2>&1 &` (and `coordinator`), then wait with `curl -sf localhost:8889/coordinator/status` in a bounded loop."
  - "`trogdor.sh client createTask -t localhost:8889 -i queue1 --spec ~/lab/trogdor/queue.json`, then `showTask -t localhost:8889 -i queue1 --show-status > ~/lab/trogdor/queue1.txt` once it is DONE; stop with `pkill -f 'org[.]apache[.]kafka[.]trogdor[.]'`."
checks:
  - name: queue1 finished
    run: head -1 /home/learner/lab/trogdor/queue1.txt
    match: 'Task queue1 of type org\.apache\.kafka\.trogdor\.workload\.ProduceBenchSpec is DONE\. FINISHED at .*'
  - name: its status shows 3000 records sent
    run: |
      grep -o '"totalSent" : [0-9]*' /home/learner/lab/trogdor/queue1.txt
    expect: '"totalSent" : 3000'
  - name: qbench holds the 3000 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic qbench 2>/dev/null
    expect: "qbench:0:3000"
  - name: no Trogdor process is left
    run: pgrep -fc 'org[.]apache[.]kafka[.]trogdor[.]' || true
    expect: "0"
    within: 30
solution: |
  cd ~/lab/trogdor
  KAFKA_HEAP_OPTS="-Xmx128m -Xms64m" nohup trogdor.sh agent -c ~/lab/trogdor/trogdor.conf -n node0 > ~/lab/trogdor/agent.log 2>&1 &
  KAFKA_HEAP_OPTS="-Xmx128m -Xms64m" nohup trogdor.sh coordinator -c ~/lab/trogdor/trogdor.conf -n node0 > ~/lab/trogdor/coordinator.log 2>&1 &
  i=0; until curl -sf localhost:8888/agent/status > /dev/null && curl -sf localhost:8889/coordinator/status > /dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client createTask -t localhost:8889 -i queue1 --spec ~/lab/trogdor/queue.json
  i=0; until KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client showTask -t localhost:8889 -i queue1 | grep -q ' is DONE' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  KAFKA_HEAP_OPTS="-Xmx64m" trogdor.sh client showTask -t localhost:8889 -i queue1 --show-status > ~/lab/trogdor/queue1.txt
  pkill -f 'org[.]apache[.]kafka[.]trogdor[.]'
  i=0; while pgrep -f 'org[.]apache[.]kafka[.]trogdor[.]' > /dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
  cd ~
```
