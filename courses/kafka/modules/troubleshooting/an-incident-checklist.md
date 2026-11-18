---
id: an-incident-checklist
title: An incident checklist
summary: "The drills of this module come down to one checklist: what changed, how wide the damage is, the cluster's health from the quorum to the log directories, the clients' side, the logs, then one fix at a time and the same checks again. Write it as a read-only triage script, run it on a node with two problems at once, work them both, and end with how RabbitMQ, NATS, Pulsar, Redpanda and the managed services find the same failures."
minutes: 35
objectives:
  - Work the first minutes of any Kafka incident from a checklist, widest question first
  - Write and run a read-only triage script that collects the evidence of every drill in this module
  - Work an incident with two causes behind one report, and verify each fix on its own
  - Compare how RabbitMQ, NATS, Pulsar, Redpanda, Redis Streams and managed services report health, protect themselves and package evidence for support
sources:
  - title: "Basic Kafka operations"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "RabbitMQ: monitoring, health checks"
    url: https://www.rabbitmq.com/docs/monitoring
  - title: "RabbitMQ: memory and disk alarms"
    url: https://www.rabbitmq.com/docs/alarms
  - title: "RabbitMQ: memory threshold and limit"
    url: https://www.rabbitmq.com/docs/memory
  - title: "NATS: monitoring"
    url: https://docs.nats.io/running-a-nats-service/nats_admin/monitoring
  - title: "NATS: Raft and leaders (JetStream clustering)"
    url: https://docs.nats.io/running-a-nats-service/configuration/clustering/jetstream_clustering/administration
  - title: "NATS: your first stream (limits and discard policy)"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "Pulsar: message retention and expiry, backlog quotas"
    url: https://pulsar.apache.org/docs/next/cookbooks-retention-expiry/
  - title: "Pulsar: managing topics (topics stats)"
    url: https://pulsar.apache.org/docs/next/admin-api-topics/
  - title: "Redpanda: rpk cluster health (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-cluster/rpk-cluster-health/
  - title: "Redpanda: rpk debug bundle (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-debug/rpk-debug-bundle/
  - title: "Redpanda: manage disk space (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/disk-utilization/
  - title: "Redis: XINFO GROUPS"
    url: https://redis.io/docs/latest/commands/xinfo-groups/
  - title: "Amazon MSK metrics for Standard brokers"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/metrics-details.html
  - title: "Amazon MSK logging"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/msk-logging.html
  - title: "Amazon MSK: reboot a broker"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/msk-reboot-broker.html
---

## The checklist

Every drill in this module started from a report and ended with the same evidence looking healthy. In between, the same questions came up in the same order, widest first, because the widest question rules out the most:

| Step | Question | Kafka tools | Drill |
| --- | --- | --- | --- |
| 1 | **What changed?** A deploy, a config change, a restart, a disk swap, traffic | your change log, `kafka-configs.sh --describe`, the shell history | all of them |
| 2 | **How wide is it?** One client, one topic, one broker, the whole cluster | the report itself; try the same operation elsewhere | the producer drills |
| 3 | **Is the control plane healthy?** A quorum leader, every voter caught up | `kafka-metadata-quorum.sh describe --status` and `--replication` | the metadata quorum |
| 4 | **Are all brokers registered?** | `kcat -L`, the process list, `FencedBrokerCount` | under-replicated and offline |
| 5 | **Which partitions are hurt, and how badly?** | `--unavailable-partitions`, `--under-min-isr-partitions`, `--under-replicated-partitions` | under-replicated and offline |
| 6 | **Are the disks healthy?** | `kafka-log-dirs.sh` (an `error` per directory), `df -h`, the size ranking | disks and log directories |
| 7 | **What do the clients see?** | the client's log, its first WARN line; `kafka-consumer-groups.sh --describe`, `--state`, `--members --verbose` | producer errors, stuck consumers |
| 8 | **What do the logs say, since when?** | `server.log`, `controller.log` on the active controller, `state-change.log`, `kafkaServer.out` for the JVM | all of them |
| 9 | **One fix, then verify** | the same commands again | all of them |
| 10 | **Write it down** | time, cause, fix, follow-up | all of them |

Two habits make the table work. **Collect before you change**: a restart throws away the state that explained the problem. And **note the time** at the start, so that the log lines from around it are easy to find; every Kafka log line starts with its timestamp.

## A triage script

Steps 3 to 8 are the same commands every time, read-only, so they belong in a script you run first. This one takes a bootstrap address, a controller address and a log directory, defaulting to the course's node, and gives every tool short timeouts so a dead broker cannot make it hang:

```sh runnable
cat > ~/lab/triage.sh <<'EOF'
#!/bin/sh
# triage.sh [BOOTSTRAP] [CONTROLLER] [LOGDIR]: the first minutes of a Kafka incident. Read-only.
b=${1:-localhost:9092}
c=${2:-localhost:9093}
l=${3:-/var/log/kafka}
f=$HOME/lab/fast.properties
printf 'request.timeout.ms=3000\ndefault.api.timeout.ms=5000\n' > "$f"
echo "== $(date -u +%T) brokers the cluster lists"
kcat -b "$b" -L -m 5 2>&1 | sed -n '/brokers:/,/topics:/p' | grep -v 'topics:'
echo "== metadata quorum"
kafka-metadata-quorum.sh --bootstrap-controller "$c" --command-config "$f" describe --status 2>/dev/null |
  grep -E '^(LeaderId|LeaderEpoch|MaxFollowerLag|MaxFollowerLagTimeMs):' || echo "no answer from $c"
for x in unavailable under-min-isr under-replicated; do
  echo "== $x partitions"
  kafka-topics.sh --bootstrap-server "$b" --command-config "$f" --describe --exclude-internal --$x-partitions 2>/dev/null |
    grep 'Partition:' || echo none
done
echo "== log directories with an error"
kafka-log-dirs.sh --bootstrap-server "$b" --command-config "$f" --describe 2>/dev/null | grep '^{' |
  tr '{' '\n' | grep '"error":"' | grep -o '"logDir":"[^"]*"' || echo none
echo "== consumer groups with lag"
kafka-consumer-groups.sh --bootstrap-server "$b" --command-config "$f" --describe --all-groups 2>/dev/null |
  awk '$6 ~ /^[0-9]+$/ && $6 > 0 {print $1, $2 "-" $3, "committed", $4, "lag", $6; n++} END {if (!n) print "none"}'
echo "== last errors in $l/server.log"
cat "$l"/server.log.* "$l/server.log" 2>/dev/null | grep -E '\] (ERROR|FATAL) ' | tail -n 5 | cut -c1-160
EOF
chmod +x ~/lab/triage.sh
```

What each part does:

- **`b=${1:-localhost:9092}`** and the next two lines: the first, second and third arguments, or the defaults when they are missing.
- **`fast.properties`**: the short admin timeouts from the producer drills, passed to every Java tool with `--command-config`, so each gives up after 5 seconds instead of 60.
- **The brokers**: `kcat -L`'s lines from `brokers:` up to `topics:` (a `sed` range), without the `topics:` line.
- **The quorum**: four lines of `describe --status`; a missing answer is itself evidence.
- **The partitions**: the three filters, worst first; `|| echo none` prints `none` when `grep` finds no partition line.
- **The log directories**: `tr '{' '\n'` cuts the JSON at each `{`, so each directory's `error` and `logDir` end up on one line; it prints the directories whose error is a string rather than `null`.
- **The groups**: every row of every group whose `LAG` column is a number above 0, with its committed offset, so two runs a minute apart show whether it moves.
- **The log**: the last five ERROR or FATAL lines. Kafka rolls `server.log` every hour into files named `server.log.` and the date and hour, so the script reads those first, oldest to newest, then the current file, and an error from just before the roll is still found.

Run it on the healthy node:

```console runnable
$ ~/lab/triage.sh
== 03:23:34 brokers the cluster lists
 1 brokers:
  broker 1 at localhost:9092 (controller)
== metadata quorum
LeaderId:               1
LeaderEpoch:            1
MaxFollowerLag:         0
MaxFollowerLagTimeMs:   0
== unavailable partitions
none
== under-min-isr partitions
none
== under-replicated partitions
none
== log directories with an error
none
== consumer groups with lag
none
== last errors in /var/log/kafka/server.log
```

Every section is clean, and the last one is empty: a fresh node's `server.log` has no ERROR or FATAL lines. That is the baseline. A script like this is also what you hand a colleague who is paged at night: it asks the questions in the right order.

## Drill: two problems, one report

The report: "the nightly `kafka-topics.sh --under-min-isr-partitions` check lists `orders`, and shipping has stopped." It sounds like one outage. Set it up, then work it:

```console runnable
$ mkdir -p ~/lab/incident && kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ printf '101\n102\noops\n104\n' | kcat -b localhost:9092 -P -t orders

$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name orders --add-config min.insync.replicas=2
Completed updating config for topic orders.
```

The shipping worker is the stuck-consumers lesson's worker, handling `orders` as the group `shipping`:

```sh runnable
cat > ~/lab/incident/worker <<'PROG'
#!/bin/sh
# worker TOPIC GROUP: one pass over partition 0 of TOPIC as the consumer group GROUP.
# Each value must be a whole number; handled values are appended to handled.txt next to
# this program. The pass starts at the group's committed offset and commits the offset
# after the last record it handled. A value that is not a number stops the pass there.
t=$1 g=$2 b=localhost:9092
d=$(dirname "$0")
from=$(kafka-consumer-groups.sh --bootstrap-server $b --describe --group "$g" 2>/dev/null |
  awk -v t="$t" '$2 == t && $3 == 0 && $4 ~ /^[0-9]+$/ {print $4}')
from=${from:-0}
next=$from
kcat -b $b -C -t "$t" -p 0 -o "$from" -e -q -f '%o %s\n' > "$d/batch.txt"
status=0
while read -r o v; do
  case $v in
    ''|*[!0-9]*) echo "worker: cannot parse value '$v' at $t-0 offset $o" >&2; status=1; break ;;
  esac
  echo "$v" >> "$d/handled.txt"
  next=$((o + 1))
done < "$d/batch.txt"
kafka-consumer-groups.sh --bootstrap-server $b --reset-offsets --group "$g" --topic "$t:0" --to-offset "$next" --execute > /dev/null
echo "worker: committed $t-0 at offset $next"
exit $status
PROG
chmod +x ~/lab/incident/worker
```

```console runnable
$ ~/lab/incident/worker orders shipping 2> ~/lab/incident/worker.log
worker: committed orders-0 at offset 2

$ echo 105 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --command-property delivery.timeout.ms=6000 --command-property request.timeout.ms=3000 2>&1 | grep -o 'Error: [A-Z_]*' | sort -u
```

The worker handled two records and committed 2. The producer printed no error code: its record, `105`, was written. A one-replica topic with a minimum of 2 still takes `acks=all` writes in 4.4, since the leader caps the minimum at the replication factor (the producer-errors lesson of this module). Now the checklist. Step 1, what changed: someone set `min.insync.replicas=2` a minute ago, which your change log would say. Steps 3 to 8 at once:

```console runnable
$ ~/lab/triage.sh
== 03:23:50 brokers the cluster lists
 1 brokers:
  broker 1 at localhost:9092 (controller)
== metadata quorum
LeaderId:               1
LeaderEpoch:            1
MaxFollowerLag:         0
MaxFollowerLagTimeMs:   0
== unavailable partitions
none
== under-min-isr partitions
	Topic: orders	Partition: 0	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 
== under-replicated partitions
none
== log directories with an error
none
== consumer groups with lag
shipping orders-0 committed 2 lag 3
== last errors in /var/log/kafka/server.log
```

The control plane, the brokers and the disks are fine, which rules out most of this module. Two lines stand out, and they are **two different problems**:

1. **`orders-0` under min ISR**: one replica in sync, two required by the topic's setting. `kafka-topics.sh` compares the ISR with the configured value, so it lists the partition, though writes still work. The setting is the config change, and it is wrong: it protects nothing on one replica, and it keeps the partition on the under-min-ISR list, where it hides a real one.
2. **`shipping` with lag, committed at 2**: three records it has not handled, the producer's `105` among them. Run the worker again and the committed offset stays at 2. Its log says why:

```console runnable
$ cat ~/lab/incident/worker.log
worker: cannot parse value 'oops' at orders-0 offset 2
```

A poison record, unrelated to the config change, though it surfaced in the same minute. Had you fixed only the config, the check would be clean and shipping still stuck, and the incident would have been closed half-done. Fix each, and verify each on its own. The config first:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name orders --delete-config min.insync.replicas
Completed updating config for topic orders.

$ echo 105 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --command-property delivery.timeout.ms=6000 --command-property request.timeout.ms=3000 && echo sent
sent
```

`--delete-config` removes the topic's own value, so the cluster default, 1, applies again. Then the poison record, parked and skipped:

```console runnable
$ kcat -b localhost:9092 -C -t orders -p 0 -o 2 -c 1 -e -q | kcat -b localhost:9092 -P -t orders.dlt -H orig-offset=2

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group shipping --topic orders:0 --to-offset 3 --execute > /dev/null

$ ~/lab/incident/worker orders shipping
worker: committed orders-0 at offset 6
```

Offset 6: the worker handled `104` and both `105` records, the one written during the incident and the test write after the fix. And the checklist once more, as the verification of both:

```console runnable
$ ~/lab/triage.sh | sed -n '/under-min-isr/,/under-replicated/p;/groups with lag/,/last errors/p'
== under-min-isr partitions
none
== under-replicated partitions
== consumer groups with lag
none
== last errors in /var/log/kafka/server.log
```

`sed -n` with two ranges prints only the sections that were red; each range ends on the next section's heading, which is why `under-replicated partitions` and `last errors` show with nothing under them. Both are clean.

## How others do it

Every system in this course fails in the same few ways: a node down, a replica behind, a consumer stuck, a disk full, a split control plane. They differ in what they tell you, and in what they do by themselves before you arrive.

| Platform | One-command health check | What it does when resources run out | Where a stuck consumer shows | Evidence for support |
| --- | --- | --- | --- | --- |
| Kafka | none built in: the describe filters, `kafka-metadata-quorum.sh`, `kafka-log-dirs.sh` | a failed or full log directory goes offline; producers are never throttled for disk | lag and a frozen committed offset in `kafka-consumer-groups.sh` | logs and metrics you collect |
| RabbitMQ | `rabbitmq-diagnostics ping`, `status`, `check_running`, `check_local_alarms`, `alarms` | memory and disk **alarms block publishing connections** across the cluster; consumers keep receiving | queue depth: ready and unacknowledged counts per queue | `rabbitmq-diagnostics` output |
| NATS JetStream | `/healthz` on the monitoring port: 200 or 503; `nats server report jetstream` | stream limits (maximum messages, bytes, age) with a discard policy: `Old` deletes the oldest messages, `New` turns new ones away | pending and unacknowledged per consumer, in `/jsz` and `nats consumer info` | the monitoring endpoints |
| Pulsar | `pulsar-admin topics stats` per topic | **backlog quotas**: hold producers, fail them, or evict the oldest backlog | `msgBacklog` and `unackedMessages` per subscription | topic stats and metrics |
| Redpanda | `rpk cluster health`: exit code 10 when unhealthy | an alert at one free-space threshold; below `storage_min_free_bytes` it rejects writes from clients, while replication goes on | `rpk group describe`, the same lag as Kafka | `rpk debug bundle`, a ZIP for support |
| Redis Streams | `INFO`, `XINFO STREAM` | `maxmemory` and its eviction policy | `XINFO GROUPS` pending and lag; `XPENDING` per consumer | `INFO`, the slow log |
| Managed Kafka (MSK and others) | the provider's console and metrics | the provider's, plus your own retention settings | the provider's lag metrics | a support case; broker logs only where the provider delivers them |

- **RabbitMQ** has the health checks Kafka lacks, as a ladder: `rabbitmq-diagnostics ping` "ensures that the runtime is running", `status` adds system information, `check_running` "makes sure that the runtime is running and the RabbitMQ application on it is not stopped or paused", `check_local_alarms` "checks that there are no local alarms in effect" and exits non-zero if there are, and `alarms` lists them cluster-wide ([monitoring](https://www.rabbitmq.com/docs/monitoring)). Its **alarms** are the part Kafka has no equivalent of: when memory or free disk crosses its limit, "RabbitMQ will block connections that publish messages", and "if one node goes over the limit then all nodes will block connections", while "Connections that only consume are not blocked" ([alarms](https://www.rabbitmq.com/docs/alarms)). Connections show as `blocking` or `blocked`. The memory limit's default is "0.6 stands for 60% of available (detected) RAM" ([memory](https://www.rabbitmq.com/docs/memory)). So a RabbitMQ disk-full incident shows up as producers that hang, not as a node that dies. (In the sandbox's RabbitMQ 4.0.5, these commands need `sudo`.)
- **NATS** exposes `/healthz` on its monitoring port, which answers "a `200` when the node is healthy, a `503` when it isn't", for a load balancer or an orchestrator to act on, and `/jsz` for the JetStream state: streams, consumers and the meta leader ([monitoring](https://docs.nats.io/running-a-nats-service/nats_admin/monitoring)). For a cluster, `nats server report jetstream` names the leader of the RAFT meta group, and `nats stream info` shows whether each replica of a stream is current and how recently its leader heard from it ([Raft and leaders](https://docs.nats.io/running-a-nats-service/configuration/clustering/jetstream_clustering/administration)): the same questions `describe --replication` and `--under-replicated-partitions` answer for Kafka. A stream protects its disk with limits: when one is reached, discard policy `Old` deletes the oldest messages and `New` turns new ones away ([streams](https://docs.nats.io/nats-concepts/jetstream/streams)).
- **Pulsar** reports backlog per subscription in `pulsar-admin topics stats` (`msgBacklog`, `unackedMessages`, and `blockedConsumerOnUnackedMsgs` for a consumer that hit its limit of unacknowledged messages) ([topics](https://pulsar.apache.org/docs/next/admin-api-topics/)). Where Kafka lets a stuck consumer fall behind until retention deletes what it never read, Pulsar can protect the disk with **backlog quotas**, "a hard limit on the logical size of the backlogs in a topic", by size or age, with a policy: `producer_request_hold` (the producer waits), `producer_exception` (it fails), or `consumer_backlog_eviction` (the broker discards the oldest backlog) ([retention and expiry](https://pulsar.apache.org/docs/next/cookbooks-retention-expiry/)).
- **Redpanda** speaks Kafka's protocol, so every client-side drill here applies unchanged, and adds the one-command check: a cluster is healthy when "All cluster nodes are responding", "All partitions have leaders" and "The cluster controller is present"; when not, `rpk cluster health` exits with code 10, and `--watch` or `--exit-when-healthy` follow it ([rpk cluster health](https://docs.redpanda.com/current/reference/rpk/rpk-cluster/rpk-cluster-health/), vendor documentation). `rpk debug bundle` packs the configuration, controller logs, metrics, kernel logs and disk usage into a ZIP for diagnosing ([rpk debug bundle](https://docs.redpanda.com/current/reference/rpk/rpk-debug/rpk-debug-bundle/), vendor documentation): what this lesson's triage script does by hand, for Kafka. And unlike Kafka it protects its disks: past an alert threshold it logs a storage space alert, and when free space falls to `storage_min_free_bytes` it enters a degraded state that rejects writes from clients while still allowing replication ([disk space](https://docs.redpanda.com/current/manage/cluster-maintenance/disk-utilization/), vendor documentation).
- **Redis Streams** keep a consumer group's pending entries list, so a stuck consumer shows as entries delivered to it and never acknowledged: `XINFO GROUPS` gives each group's `pending`, "messages that were delivered but are yet to be acknowledged", and its `lag`, entries not yet delivered ([XINFO GROUPS](https://redis.io/docs/latest/commands/xinfo-groups/)), `XPENDING` lists them per consumer, and `XCLAIM` or `XAUTOCLAIM` takes them over; the Redis course works through them.
- **Managed services** take most of the broker side away from you: no shell on a broker, no `server.log` on its disk, no disk to replace. What is left is what the provider offers: Amazon MSK delivers INFO-level broker logs to CloudWatch Logs, S3 or Firehose once you turn that on ([MSK logging](https://docs.aws.amazon.com/msk/latest/developerguide/msk-logging.html)), and reboots a broker on request ([reboot a broker](https://docs.aws.amazon.com/msk/latest/developerguide/msk-reboot-broker.html)). You watch their metrics, which are Kafka's under the provider's names: Amazon MSK publishes `ActiveControllerCount` ("Only one controller per cluster should be active at any given time"), `OfflinePartitionsCount`, `UnderReplicatedPartitions`, `UnderMinIsrPartitionCount` and `KafkaDataLogsDiskUsed` ("The percentage of disk space used for data logs") free at its `DEFAULT` level, and consumer lag as `MaxOffsetLag`, `SumOffsetLag` and `EstimatedMaxTimeLag` ([MSK metrics](https://docs.aws.amazon.com/msk/latest/developerguide/metrics-details.html)). The client half of this module (producer errors, stuck consumers, poison records) stays yours; the broker half becomes a support case, with your evidence attached.

**When you would pick it:** Kafka when you are prepared to assemble health from its tools and metrics, as this module did, in exchange for control over every broker; RabbitMQ when you want publishers held back automatically before a node runs out of memory or disk, and built-in health checks for your orchestrator; NATS when a yes-or-no health endpoint per server and a small JetStream report are enough; Pulsar when one slow subscription must not be allowed to fill the disks, through backlog quotas; Redpanda when you want Kafka's API with a one-command cluster health check and a support bundle; a managed service when you would rather open a support case than replace a disk, accepting that the brokers, and most of what they log, are someone else's.

```mistakes
- **Treating one report as one problem.** Two causes can surface in the same minute; verify each fix on its own.
- **Starting at the logs.** Without the scope from the checklist, a log is a haystack; the filters and the triage script say which logs to read.
- **Writing a triage script that changes things.** Keep it read-only, so anyone can run it at any time.
- **Letting tools hang on a dead broker.** Give the admin tools short timeouts while diagnosing.
- **Closing the incident without a follow-up.** The trigger is fixed; the reason it hurt (a replication factor of 1, a worker with no dead-letter topic) is still there.
```

## Practice

```quiz
id: ic-order
question: A page says "producers failing". Which question comes first?
options:
  - What does server.log say?
  - text: What changed, and how wide is it, one client, one topic, one broker or the cluster?
    correct: true
  - Which consumer groups have lag?
  - Is the disk full?
explain: The widest questions rule out the most, and tell you which logs to read.
```

```quiz
id: ic-two
question: In the drill, why did fixing min.insync.replicas not end the incident?
options:
  - The config change needed a broker restart
  - text: The stuck consumer had its own cause, a poison record, which only appeared at the same time
    correct: true
  - The producer kept its old metadata
  - The worker needs min.insync.replicas=2
explain: One report can hide two problems; the triage output showed two separate red lines.
```

```quiz
id: ic-rabbit
question: A RabbitMQ node crosses its disk free limit. What happens?
options:
  - The node shuts down
  - The oldest messages are deleted
  - text: Connections that publish are blocked across the cluster, while consumers keep receiving
    correct: true
  - Only the full node stops accepting messages
explain: RabbitMQ's resource alarms throttle publishers before the node runs out.
```

```quiz
id: ic-pulsar
question: Which Pulsar feature stops one slow subscription from filling the brokers' disks?
options:
  - Topic compaction
  - text: Backlog quotas, with a hold, exception or eviction policy
    correct: true
  - Geo-replication
  - Tiered storage
explain: Kafka has no equivalent; retention deletes by time or size whatever the consumers have read.
```

```task
id: ic-mixed
title: Work a two-part incident
goal: |
  The report: "the under-min-ISR check lists orders, and shipping has stopped." The shipping worker is `~/lab/incident/worker`, run as `~/lab/incident/worker orders shipping`. Fix both problems: `orders` must ask for no more in-sync replicas than the one it has, the record the worker cannot handle must be kept in the topic `orders.dlt`, and `shipping` must have no lag on `orders`. (If you test a write, send a number, such as `105`.)
setup: |
  @include shared/node.sh
  @include shared/worker.sh
  default_node
  install_worker /home/learner/lab/incident
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic orders.dlt >/dev/null 2>&1 || true
  drop_group shipping
  fresh_topic orders 1
  printf '101\n102\noops\n104\n' | kcat -b localhost:9092 -P -t orders
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name orders --add-config min.insync.replicas=2 >/dev/null
  /home/learner/lab/incident/worker orders shipping >/dev/null 2>&1 || true
folder: /home/learner/lab/incident
hints:
  - "Run the checks in order: `--under-min-isr-partitions`, then `kafka-consumer-groups.sh --describe --group shipping` and the worker's own error."
  - "`kafka-configs.sh --describe --all --entity-type topics --entity-name orders | grep min.insync` shows where the 2 comes from; `--delete-config` removes it."
  - "Copy the record at the stuck offset to `orders.dlt` with kcat, then `--reset-offsets --to-offset` one past it, then run the worker."
checks:
  - name: orders needs only the one replica it has
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --all --entity-type topics --entity-name orders | grep -o '^ *min.insync.replicas=[0-9]*' | tr -d ' '
    expect: min.insync.replicas=1
  - name: orders.dlt holds the poison record
    run: timeout 20 kcat -b localhost:9092 -C -t orders.dlt -e -q | sort -u
    expect: oops
  - name: shipping has no lag on orders
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group shipping 2>/dev/null | awk '$1=="shipping" && $2=="orders" {print $3, $6}'
    expect: "0 0"
    within: 30
  - name: the worker handled 104
    run: grep -cx 104 /home/learner/lab/incident/handled.txt
    expect: "1"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-min-isr-partitions
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name orders --delete-config min.insync.replicas
  ~/lab/incident/worker orders shipping
  kcat -b localhost:9092 -C -t orders -p 0 -o 2 -c 1 -e -q | kcat -b localhost:9092 -P -t orders.dlt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group shipping --topic orders:0 --to-offset 3 --execute
  ~/lab/incident/worker orders shipping
```
