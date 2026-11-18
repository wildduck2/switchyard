---
id: testing-failure-modes
title: Testing failure modes
summary: "The promises that matter, no loss and duplicates only where you allow them, show only when something breaks. Crash a consumer mid-stream and prove its group resumed without losing a record, counting the duplicates its last uncommitted poll caused; stop a broker under a producer on a three-node cluster in a script that always cleans up; and test that the processing is idempotent, so the duplicates at-least-once delivery brings do no harm. Then see how RabbitMQ, NATS, Redpanda, Pulsar and the cloud services are tested: Testcontainers modules, embedded servers, their benchmark tools and the emulators, with LocalStack's 2026 change."
minutes: 45
objectives:
  - Kill a consumer with SIGKILL mid-stream, resume its group with a second one, and prove no record was lost
  - Explain the duplicates in terms of the last commit, and why `session.timeout.ms` decides how fast the group recovers
  - Parse the events of a killed process safely with `jq -R 'fromjson?'`
  - Script a broker failure on a three-node cluster with `klab cluster`, `klab kill` and a trap that always ends with `klab stop`
  - Test idempotent processing with a redelivery test that fails against a naive handler
  - Compare how RabbitMQ, NATS, Redpanda, Pulsar and the cloud services are tested, and say when you would pick each approach
sources:
  - title: "VerifiableConsumer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/VerifiableConsumer.java
  - title: "Consumer configs: session.timeout.ms"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/#message-delivery-semantics
  - title: "Design: availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees
  - title: "Testcontainers for Java: RabbitMQ module"
    url: https://java.testcontainers.org/modules/rabbitmq/
  - title: "RabbitMQ PerfTest"
    url: https://perftest.rabbitmq.com/
  - title: "nats-server test package (Go)"
    url: https://pkg.go.dev/github.com/nats-io/nats-server/v2/test
  - title: "natscli README: nats bench"
    url: https://raw.githubusercontent.com/nats-io/natscli/main/README.md
  - title: "Testcontainers for Java: Redpanda module"
    url: https://java.testcontainers.org/modules/redpanda/
  - title: "Redpanda quick start (vendor docs)"
    url: https://docs.redpanda.com/current/get-started/quick-start/
  - title: "Testcontainers for Java: Pulsar module"
    url: https://java.testcontainers.org/modules/pulsar/
  - title: "LocalStack for AWS 2026.03.0 release (vendor blog)"
    url: https://blog.localstack.cloud/localstack-for-aws-release-2026-03-0/
  - title: "Google Cloud: testing apps locally with the Pub/Sub emulator"
    url: https://docs.cloud.google.com/pubsub/docs/emulator
  - title: "Azure Event Hubs emulator overview"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/overview-emulator
resources:
  - title: "Jepsen: Redpanda 21.10.1"
    url: https://jepsen.io/analyses/redpanda-21.10.1
    kind: article
    note: What failure testing at its most thorough looks like, with a discussion of how Kafka documents its transaction model along the way.
---

## Why break things on purpose

A Kafka application's promises are about failure. "At least once" means: when a consumer dies, its group resumes from the last commit, so nothing is skipped, and anything after that commit is read again ([design: delivery semantics](https://kafka.apache.org/44/design/design/#message-delivery-semantics)). "No acknowledged record is lost" means: with `acks=all`, `min.insync.replicas=2` and three replicas, a broker can stop and the records it held are on the others ([[delivery-guarantees]]). On a healthy system, the tests of the last lessons cannot tell a program that keeps these promises from one that does not. You have to cause the failure, then count.

This lesson causes three: a consumer killed mid-stream, a broker stopped under a producer, and a record delivered twice. Work goes under `~/lab/fail`.

## A consumer killed mid-stream

The check of the last lesson, made safe for a killed process, comes first. A process killed with SIGKILL can stop in the middle of writing a line, and plain `jq` stops at the first broken line. `jq -R 'fromjson?'` reads each line as text and parses it, skipping any that are not valid JSON:

```sh runnable
mkdir -p ~/lab/fail
cat > ~/lab/fail/check.sh <<'EOF'
#!/bin/bash
# check.sh PRODUCED.json CONSUMED.json...: lost and duplicated values; exit 1 on a loss
p=$1; shift
d=$(dirname "$p")
jq -rR 'fromjson? | select(.name == "producer_send_success") | .value' "$p" | sort > "$d/acked.txt"
cat "$@" | jq -rR 'fromjson? | select(.name == "record_data") | .value' | sort > "$d/seen.txt"
sort -u "$d/seen.txt" > "$d/seen-once.txt"
lost=$(comm -23 "$d/acked.txt" "$d/seen-once.txt" | wc -l)
duplicated=$(uniq -d "$d/seen.txt" | wc -l)
echo "acked $(wc -l < "$d/acked.txt") read $(wc -l < "$d/seen.txt") lost $lost duplicated $duplicated"
[ "$lost" -eq 0 ]
EOF
chmod +x ~/lab/fail/check.sh
```

- **`-R`** reads raw lines; **`fromjson?`** parses one, and the `?` drops it silently if it is not JSON.
- **`CONSUMED.json...`**: any number of consumer files, joined with `cat`, since two consumers in turn will share the work.

Create a topic and start a producer in the background, 4000 records at 400 a second, about ten seconds of traffic:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic jobs --partitions 3
Created topic jobs.

$ kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic jobs --max-messages 4000 --throughput 400 --value-prefix 1 > ~/lab/fail/produced.json 2>/dev/null &
```

The `&` runs the producer in the background and gives the prompt back at once; an interactive bash also prints the job's number and process id, such as `[1] 26001`.

While it runs, start the first consumer and kill it with SIGKILL after 8 seconds, as a crash or an out-of-memory kill would:

```console runnable
$ timeout -s KILL 8 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group-id workers --session-timeout 10000 --verbose > ~/lab/fail/consumed-1.json 2>/dev/null; echo "exit $?"
Killed
exit 137

$ wait; jq -rR 'fromjson? | select(.name == "tool_data") | .acked' ~/lab/fail/produced.json
4000
```

- **`timeout -s KILL 8`** sends SIGKILL after 8 seconds. The JVM gets no chance to run its shutdown hook: no last commit, no leave-group message. **Exit 137** is 128 + 9, "killed by signal 9".
- **The `Killed` line** is bash reporting that the command it was waiting for died from a signal: `timeout -s KILL 8` sent SIGKILL after 8 seconds, which a process cannot catch, so the consumer had no chance to close or commit.
- **`--session-timeout 10000`**: the member's `session.timeout.ms`, 10 seconds instead of the default 45. The group notices a dead member only when its heartbeats stop for that long ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)), so this setting is how long the partitions sit unread after a crash. The broker accepts values between `group.min.session.timeout.ms` (6 seconds) and `group.max.session.timeout.ms`.
- **`wait`** waits for the background producer; its `tool_data` line says all 4000 were acknowledged.

How far had the dead consumer got? Its group's committed offsets say:

```console runnable
$ committed=$(kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers 2>/dev/null | awk '$2 == "jobs" {s += $4} END {print s + 0}'); echo "committed $committed of 4000"
committed 2664 of 4000

$ jq -rR 'fromjson? | select(.name == "record_data") | .value' ~/lab/fail/consumed-1.json | wc -l
2664
```

- The **awk** sums the `CURRENT-OFFSET` column over the three partitions: the records the group has committed. A partition with no commit shows `-`, which counts as 0.
- **The second count** is the records the dead consumer printed before it died: `select` keeps its `record_data` events, `.value` takes one line from each, and `wc -l` counts them. Here it equals the committed count, 2664. The verifiable consumer prints a poll's records and commits them at once, then waits in the next `poll()`, so a kill almost always lands in that wait, with everything it printed already committed. A kill that lands in the short gap between printing a poll and committing it leaves the read count higher, and the records in between are the ones the next consumer reads again.

Start the second consumer in the same group. It needs exactly the records after the commit, so give it that many:

```console runnable
$ timeout 60 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group-id workers --session-timeout 10000 --max-messages $((4000 - committed)) --verbose > ~/lab/fail/consumed-2.json 2>/dev/null

$ ~/lab/fail/check.sh ~/lab/fail/produced.json ~/lab/fail/consumed-1.json ~/lab/fail/consumed-2.json; echo "exit $?"
acked 4000 read 4000 lost 0 duplicated 0
exit 0
```

- The second consumer joined the group. If the dead member's session has not run out yet, the rebalance waits for it, up to 10 seconds here; with the default 45, a crash costs up to 45 seconds of no progress on those partitions.
- It started at the committed offsets and read the 1336 records after them, `--max-messages $((4000 - committed))`.
- **Lost 0**: every acknowledged value was read by one consumer or the other. **Duplicated 0**: the dead consumer had committed everything it printed, so the second one read nothing twice. The duplicates are the dead consumer's reads minus its group's commits, 2664 - 2664 here; that is at-least-once working as designed. A test asserts the first number is 0 and that the second equals reads minus commits; asserting "no duplicates" would assert something Kafka does not promise.

Duplicates depend on how much a consumer reads between commits. The verifiable consumer commits after every poll, so at most one poll's worth (up to `max.poll.records`, 500 by default) is read again, and only when the kill falls between a poll and its commit. A consumer that auto-commits every 5 seconds (`auto.commit.interval.ms`) can redeliver up to 5 seconds of records, wherever the kill falls.

## A broker stopped under a producer

[[a-three-node-cluster]] stopped a broker under the verifiable producer and checked by hand. As a test, the same steps go in a script that sets up, injects the failure, counts, and **always** tears down, since a cluster left running holds most of the lab's memory. The three nodes run alone, with nothing else beside them, and the producer gets a smaller heap:

```sh runnable
cat > ~/lab/fail/failover.sh <<'EOF'
#!/bin/bash
# failover.sh: no acknowledged record is lost when a broker stops under the producer
B=localhost:9092,localhost:9192,localhost:9292
cd ~/lab/fail || exit 1
trap 'klab stop >/dev/null' EXIT
klab cluster || exit 1
kafka-topics.sh --bootstrap-server $B --create --topic pay --partitions 3 --replication-factor 3 --config min.insync.replicas=2 >/dev/null || exit 1

KAFKA_HEAP_OPTS=-Xmx128m kafka-verifiable-producer.sh --bootstrap-server $B --topic pay --max-messages 3000 --throughput 200 --acks -1 --value-prefix 1 > pay-produced.json 2>/dev/null &
i=0; until grep -q producer_send_success pay-produced.json 2>/dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
klab kill 2
wait

kcat -b $B -C -t pay -o beginning -e -q -f '%s\n' 2>/dev/null | sort > pay-seen.txt
jq -rR 'fromjson? | select(.name == "producer_send_success") | .value' pay-produced.json | sort > pay-acked.txt
lost=$(comm -23 pay-acked.txt <(sort -u pay-seen.txt) | wc -l)
errors=$(grep -c producer_send_error pay-produced.json)
echo "acked $(wc -l < pay-acked.txt) send-errors $errors lost $lost"
[ "$lost" -eq 0 ]
EOF
chmod +x ~/lab/fail/failover.sh
```

What it does, in order:

- **`trap 'klab stop >/dev/null' EXIT`** comes before anything else, so a failure at any later step still stops the cluster and brings the default node back.
- **`klab cluster`** stops the default node and starts three combined nodes; it returns once all three are up. **`|| exit 1`** stops the test if it does not.
- **The topic**: three replicas, `min.insync.replicas=2`. With one broker gone, two replicas remain in sync, so `acks=all` writes keep being accepted ([availability and durability](https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees)).
- **The producer** runs in the background with **`KAFKA_HEAP_OPTS=-Xmx128m`** for that one command, at 200 records a second for 3000 records, about 15 seconds.
- **The bounded `until` loop** waits for the first acknowledgement, so the failure lands while traffic flows; it gives up after 60 tries, so a producer that never starts cannot hang the test. **`klab kill 2`** stops node 2 and prints `node 2 stopped`.
- **`wait`** lets the producer finish. The verifiable producer does not retry (`retries=0`), so sends that hit the stopped leader fail and are logged as **`producer_send_error`**: those records were never promised.
- **kcat reads the whole topic** from the two live brokers (`-e` exits at the end of every partition), one value per line. kcat starts in milliseconds and needs no JVM, which matters with three brokers on the machine.
- **Lost** is acknowledged and not in the topic. The script's status is 0 only when it is 0.

```console runnable
$ ~/lab/fail/failover.sh; echo "exit $?"
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)
node 2 stopped
acked 3000 send-errors 0 lost 0
exit 0

$ klab status
default node: localhost:9092
```

This run had no send errors. `klab kill` stops the node with SIGTERM, so it shuts down in a controlled way: before it stops, the controller moves the leadership of its partitions to the other replicas, and the producer follows the new leaders. A run can still show some: a send that reaches node 2 just as leadership moves fails with `NOT_LEADER_OR_FOLLOWER` or a disconnect, and the verifiable producer does not retry it. A real application with retries and idempotence would have retried such sends, and they would have been acknowledged too. What the test proves is the other side: **everything the cluster acknowledged survived** the broker's loss. Change the topic to `min.insync.replicas=1` and `acks=1`, kill the leader at the wrong moment, and the same script can report a loss: that is how such a test earns its keep, by failing when a setting is wrong.

## Duplicates that do no harm

At-least-once delivery hands the application duplicates, as the first experiment counted. The fix is on the consumer side: **idempotent processing**, where applying a record twice has the same effect as applying it once ([[consumer-patterns]]). That is a property of the code, so it gets a test of its own, and a unit test is enough. The handler keeps a ledger and remembers which event ids it has applied:

```sh runnable
cat > ~/lab/fail/ledger.mts <<'EOF'
// ledger.mts: apply payment events to balances, each event id at most once
export type PaymentEvent = { id: string; account: string; amountCents: number };
export type Ledger = { applied: Set<string>; balances: Map<string, number> };

export function newLedger(): Ledger {
  return { applied: new Set(), balances: new Map() };
}

// returns false when the event was already applied
export function apply(ledger: Ledger, e: PaymentEvent): boolean {
  if (ledger.applied.has(e.id)) return false;
  ledger.applied.add(e.id);
  ledger.balances.set(e.account, (ledger.balances.get(e.account) ?? 0) + e.amountCents);
  return true;
}
EOF
cat > ~/lab/fail/ledger.test.mts <<'EOF'
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { newLedger, apply, type PaymentEvent } from './ledger.mts';

const events: PaymentEvent[] = [
  { id: 'e-1', account: 'acct-1', amountCents: 500 },
  { id: 'e-2', account: 'acct-2', amountCents: 250 },
  { id: 'e-3', account: 'acct-1', amountCents: -100 },
];

test('a redelivered batch changes nothing', () => {
  const ledger = newLedger();
  for (const e of events) apply(ledger, e);
  const once = new Map(ledger.balances);
  const again = events.map((e) => apply(ledger, e));
  assert.deepEqual(again, [false, false, false]);
  assert.deepEqual(ledger.balances, once);
});

test('a redelivered tail, as after a crash before the commit, changes nothing', () => {
  const ledger = newLedger();
  for (const e of [...events, ...events.slice(1)]) apply(ledger, e);
  assert.deepEqual(ledger.balances, new Map([['acct-1', 400], ['acct-2', 250]]));
});
EOF
```

- **`apply`** checks the event id first, records it, then changes the balance. In production the set of applied ids lives in the same database transaction as the balances; otherwise a crash between the two writes breaks the property again ([[consumer-patterns]]).
- **The first test** applies the whole batch twice and asserts that the second pass applied nothing and the balances did not move. `assert.deepEqual` compares `Map`s entry by entry.
- **The second test** is the exact shape of the first experiment: the records after the last commit come again (`events.slice(1)`, everything but the first). The expected balances are written out, 500 - 100 for `acct-1`, rather than computed by the code under test.

```console runnable
$ cd ~/lab/fail && node --test ledger.test.mts 2>&1 | grep -E '^(✔|✖|ℹ (pass|fail))'
✔ a redelivered batch changes nothing (1.332666ms)
✔ a redelivered tail, as after a crash before the commit, changes nothing (0.156042ms)
ℹ pass 2
ℹ fail 0
```

The tests pass. Run them against a ledger without the id check, the naive `+=` most first versions have, and both fail: that is the test the task asks for.

```mistakes
- **Asserting "no duplicates" after a consumer crash.** At-least-once allows them. Assert no loss, and that duplicates equal reads after the last commit.
- **Parsing a killed process's output with plain `jq`.** One half-written line stops it. Use `jq -R 'fromjson?'`.
- **A failure test without a trap.** A failed step leaves the cluster running. Set the trap before starting anything.
- **Counting send errors as lost records.** They were never acknowledged. Loss is acknowledged and missing.
- **A failure test that cannot fail.** Run it once with a setting that should lose data (`acks=1`, `min.insync.replicas=1`) to see it go red.
- **Leaving `session.timeout.ms` at 45 seconds in a test that crashes consumers.** The group waits that long; the test is slow or times out.
```

## How others do it

Every messaging system needs the same three kinds of test help: a throwaway instance a test can start, a load tool, and a way to cause failures. The systems differ in how light the instance is and whether it is the real server or a stand-in.

| System | A throwaway instance for tests | Load and soak tool | Failure testing |
| --- | --- | --- | --- |
| Kafka | Testcontainers `KafkaContainer` (`apache/kafka`, `apache/kafka-native`), Spring's embedded KRaft broker, or a local node | verifiable producer and consumer, the perf tests, `kafka-e2e-latency.sh` | Trogdor's process-stop and network-partition faults; the system tests |
| Redpanda | Testcontainers `RedpandaContainer`, with `getBootstrapServers()` and `getSchemaRegistryAddress()` | the Kafka tools, since it speaks the Kafka protocol; `rpk` | stop a node, as here; Jepsen has analysed it |
| RabbitMQ | Testcontainers' RabbitMQ module (`testcontainers-rabbitmq`) | PerfTest: publishers `-x`, consumers `-y`, `--rate`, `--quorum-queue`; prints send and receive rates and consumer latency | stop a node of a quorum queue's cluster |
| NATS | the real server **embedded in a Go test**: `test.RunServer(&opts)` or `RunDefaultServer()` from `nats-server/v2/test` | `nats bench pub`, `nats bench sub`, `nats bench js pub` | stop a server of an R3 stream's cluster |
| Pulsar | Testcontainers `PulsarContainer` (`apachepulsar/pulsar`), standalone mode with `getPulsarBrokerUrl()` | `pulsar-perf` | stop a broker or a bookie |
| Kinesis, SQS, SNS | LocalStack, which since 2026.03.0 needs an auth token | the service itself, at a cost | LocalStack's FIS emulation, from its Ultimate plan; otherwise AWS FIS against the real service |
| Pub/Sub | the Pub/Sub emulator, `gcloud beta emulators pubsub start`, found through `PUBSUB_EMULATOR_HOST` | the service itself | none locally |
| Event Hubs | the Event Hubs emulator in Docker, with its Kafka endpoint | the service itself | none locally |

What the rows say:

- **Redpanda** is a single C++ binary with no JVM ([[redpanda-compared]]), which is one reason teams use it as the broker in their Kafka tests. Testcontainers starts it with `RedpandaContainer`, which hands the test `getBootstrapServers()` and `getSchemaRegistryAddress()` ([Testcontainers Redpanda](https://java.testcontainers.org/modules/redpanda/)). Its quick start runs it with `--mode dev-container`, "well-known configuration properties for development in containers" (vendor docs, [Redpanda quick start](https://docs.redpanda.com/current/get-started/quick-start/)). The catch for a test is the one the name hides: it is a different implementation of the protocol, so a test that passes on Redpanda tests the client against Redpanda. [[redpanda-compared]] runs it next to Kafka.
- **RabbitMQ**'s Testcontainers module starts the real broker ([RabbitMQ module](https://java.testcontainers.org/modules/rabbitmq/)), and **PerfTest**, a Java tool on the AMQP 0.9.1 client, is its counterpart to Kafka's perf tests: `-x` publishers, `-y` consumers, `-u` the queue, `--rate`, `-C` messages or `-z` seconds, `--quorum-queue`; every second it prints the sent and received rates and the consumer latency at min, median, 75th, 95th and 99th percentile ([PerfTest](https://perftest.rabbitmq.com/)). There is no tool like the verifiable consumer; a loss check counts confirms against deliveries in the test's own code.
- **NATS** goes furthest the other way: the server is a Go library, so a Go test starts the real server inside the test process. The `nats-server/v2/test` package exports `RunServer(opts *server.Options)`, which "starts a new Go routine based server", and `RunDefaultServer()` ([test package](https://pkg.go.dev/github.com/nats-io/nats-server/v2/test)); it starts in milliseconds and needs no container. `nats bench` covers load for core NATS and JetStream ([natscli](https://raw.githubusercontent.com/nats-io/natscli/main/README.md)).
- **Pulsar** has a Testcontainers module, `PulsarContainer`, that runs the `apachepulsar/pulsar` image and hands the test `getPulsarBrokerUrl()` ([Pulsar module](https://java.testcontainers.org/modules/pulsar/)). The container runs `bin/pulsar standalone` ([PulsarContainer.java](https://raw.githubusercontent.com/testcontainers/testcontainers-java/main/modules/pulsar/src/main/java/org/testcontainers/pulsar/PulsarContainer.java)), the mode that "runs all components of a Pulsar cluster inside a single Java Virtual Machine (JVM) process", broker and BookKeeper included ([Pulsar standalone](https://pulsar.apache.org/docs/next/getting-started-standalone/)), so it is heavier than the others.
- **Redis Streams** test against a real `redis-server`, small enough to start per test run; the Redis course covers it.
- **The cloud services** cannot be started locally, only imitated. **LocalStack** emulates Kinesis, SQS, SNS and most of AWS, and from its Ultimate plan also AWS's Fault Injection Service, for stopping instances and injecting API errors (vendor docs, [LocalStack FIS](https://docs.localstack.cloud/aws/services/fis/)). Its 2026.03.0 release made it "a single image", and "an auth token or CI auth token is required to start LocalStack for AWS"; a free Hobby plan for non-commercial use has "the equivalent functionality of the prior community image" (vendor source, [LocalStack 2026.03.0](https://blog.localstack.cloud/localstack-for-aws-release-2026-03-0/)). A CI pipeline that pulled the old image without a token stopped working; teams either add a token or pin an older version. **Google's Pub/Sub emulator** runs from the gcloud CLI, clients find it through `PUBSUB_EMULATOR_HOST`, and it differs from the service: no IAM, no configurable retention ("all messages are retained indefinitely"), no protocol-buffer schemas ([Pub/Sub emulator](https://docs.cloud.google.com/pubsub/docs/emulator)). The **Event Hubs emulator** runs in Docker and speaks AMQP and Kafka, but over Kafka "only producer and consumer APIs are compatible", with SASL PLAIN only, at most 10 event hubs of 32 partitions, and no data kept across a restart ([Event Hubs emulator](https://learn.microsoft.com/en-us/azure/event-hubs/overview-emulator)).

An emulator tests your code against someone's model of the service. It is right for the logic of calls and payloads, and wrong for limits, throttling, latency and failure behaviour, which only the real service has. Kafka, Redpanda, RabbitMQ, NATS and Pulsar let a test run the real thing; the cloud services do not.

When you would pick each, for testing:

- **The real broker in a container** (Kafka, Redpanda, RabbitMQ, Pulsar) when you can have Docker in CI: real behaviour, a clean instance per run.
- **An embedded server** when the language allows it and start-up time dominates: NATS in Go, Spring's embedded Kafka on the JVM.
- **A local throwaway node**, as `klab second` here, when there is no Docker but the server can be installed.
- **An emulator** (LocalStack, the Pub/Sub and Event Hubs emulators) for a cloud service's API logic, with a few tests against the real service for everything an emulator cannot model.
- **Kafka's verifiable tools, or your own counting**, whichever system it is, for the one test that matters most: acknowledged against delivered, while something breaks.

## Practice

```quiz
id: lf-dups
question: A consumer is killed with SIGKILL. It had read 1702 records and its group had committed 1630. How many duplicates should the next consumer in the group produce?
options:
  - 0
  - text: 72, the records read after the last commit
    correct: true
  - 1630
  - 1702
explain: The next member starts at the committed offsets, so it reads those 72 again.
```

```quiz
id: lf-session
question: Why does the lesson's consumer set `--session-timeout 10000`?
options:
  - To make commits more frequent
  - text: The group detects the killed member only after its session times out, so a shorter timeout lets the next consumer take over sooner
    correct: true
  - Because the verifiable consumer has no default
  - To avoid duplicates
explain: The default is 45 seconds; the broker accepts values from group.min.session.timeout.ms (6 seconds).
```

```quiz
id: lf-trap
question: In failover.sh, why is the trap set before `klab cluster`?
options:
  - klab requires it
  - text: So that a failure at any later step still stops the cluster and brings the default node back
    correct: true
  - To catch the producer's errors
  - To make the script faster
explain: A cluster left running holds most of the machine's memory and breaks the next lesson.
```

```quiz
id: lf-errors
question: The failover test reports `send-errors 39 lost 0`. What do the 39 errors mean?
options:
  - 39 records were lost
  - text: 39 sends failed while leadership moved, so the cluster never acknowledged them; nothing it acknowledged was lost
    correct: true
  - 39 records were written twice
  - The test is broken
explain: The verifiable producer does not retry, so such sends are reported, not promised.
```

```quiz
id: lf-emulator
question: What changed for LocalStack in its 2026.03.0 release?
options:
  - It stopped emulating Kinesis
  - text: It ships as a single image that needs an auth token to start, with a free non-commercial plan
    correct: true
  - It became part of AWS
  - It dropped Docker support
explain: Pipelines that pulled the image without a token stopped working (vendor source).
```

```quiz
id: lf-nats
question: How do Go tests of a NATS application usually get a server?
options:
  - From a Docker container only
  - text: They start the real server inside the test process, with RunServer from the nats-server test package
    correct: true
  - From an emulator
  - From a shared cluster
explain: The server is a Go library, so it embeds in a test and starts in milliseconds.
```

```task
id: lf-restart
title: A consumer crash, proved harmless
goal: |
  The setup creates the topic `tasks` with 3 partitions. In `~/lab/fail`:

  - start the verifiable producer in the background: 3000 records at 300 a second, value prefix `5`, events to `produced.json`;
  - while it runs, start a verifiable consumer in the group `crash-test` with `--session-timeout 10000` and `--verbose`, events to `consumed-1.json`, and kill it with SIGKILL after 8 seconds;
  - wait for the producer, then read the rest with a second verifiable consumer in the same group, events to `consumed-2.json`, with `--max-messages` set to 3000 minus what the group had committed, and a hard stop.

  Every acknowledged value must be in one of the two consumer files.
folder: /home/learner/lab/fail
setup: |
  @include shared/testing.sh
  drop_group crash-test
  fresh_topic tasks 3
  lab_dir fail
hints:
  - "`timeout -s KILL 8 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic tasks --group-id crash-test --session-timeout 10000 --verbose > consumed-1.json 2>/dev/null`"
  - "`committed=$(kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crash-test 2>/dev/null | awk '$2 == \"tasks\" {s += $4} END {print s + 0}')`"
  - "`timeout 60 kafka-verifiable-consumer.sh ... --max-messages $((3000 - committed)) --verbose > consumed-2.json`"
checks:
  - name: the producer had 3000 acknowledgements with prefix 5
    run: jq -rR 'fromjson? | select(.name == "producer_send_success") | .value' /home/learner/lab/fail/produced.json | grep -c '^5\.'
    expect: "3000"
  - name: both consumers read records
    run: |
      for f in consumed-1 consumed-2; do jq -rR 'fromjson? | select(.name == "record_data") | .value' /home/learner/lab/fail/$f.json | grep -c '^5\.' | awk '{print ($1 > 0) ? "yes" : "no"}'; done
    expect: |
      yes
      yes
  - name: no acknowledged value is missing from the two files
    run: t=$(mktemp -d) && cd /home/learner/lab/fail && jq -rR 'fromjson? | select(.name == "producer_send_success") | .value' produced.json | sort > $t/acked && cat consumed-1.json consumed-2.json | jq -rR 'fromjson? | select(.name == "record_data") | .value' | sort -u > $t/seen && comm -23 $t/acked $t/seen | wc -l
    expect: "0"
  - name: the group crash-test committed all 3000
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crash-test 2>/dev/null | awk '$2 == "tasks" {s += $4} END {print s + 0}'
    expect: "3000"
    within: 30
solution: |
  mkdir -p ~/lab/fail && cd ~/lab/fail
  kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic tasks --max-messages 3000 --throughput 300 --value-prefix 5 > produced.json 2>/dev/null &
  timeout -s KILL 8 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic tasks --group-id crash-test --session-timeout 10000 --verbose > consumed-1.json 2>/dev/null
  wait
  committed=$(kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crash-test 2>/dev/null | awk '$2 == "tasks" {s += $4} END {print s + 0}')
  timeout 60 kafka-verifiable-consumer.sh --bootstrap-server localhost:9092 --topic tasks --group-id crash-test --session-timeout 10000 --max-messages $((3000 - committed)) --verbose > consumed-2.json 2>/dev/null
  cd
```

```task
id: lf-failover
title: A broker failure test that cleans up
goal: |
  Write and run `~/lab/fail/failover.sh` as in the lesson, but stop node **3** instead of node 2, and write its result line (`acked N send-errors N lost N`) to `~/lab/fail/failover.txt` as well as to the terminal. It must stop everything it started with `klab stop` however it ends, and exit 0 only when nothing acknowledged was lost.
folder: /home/learner/lab/fail
setup: |
  klab stop >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/fail
  mkdir -p /home/learner/lab/fail
hints:
  - "The setup emptied `~/lab/fail`, so copy the script from this page; change `klab kill 2` to `klab kill 3`."
  - "End with `echo \"acked ... lost $lost\" | tee failover.txt`, then `[ \"$lost\" -eq 0 ]`."
  - "The trap line `trap 'klab stop >/dev/null' EXIT` must come before `klab cluster`."
checks:
  - name: the result says nothing acknowledged was lost
    run: grep -E '^acked [0-9]+ send-errors [0-9]+ lost 0$' /home/learner/lab/fail/failover.txt | wc -l
    expect: "1"
  - name: the script stops node 3 and stops klab on exit
    run: f=/home/learner/lab/fail/failover.sh; grep -q 'klab kill 3' "$f" && grep -Eq '^[[:space:]]*trap .*klab stop' "$f" && echo yes || echo no
    expect: "yes"
  - name: the cluster is gone and the default node is back
    run: klab status
    expect: "default node: localhost:9092"
    within: 60
solution: |
  mkdir -p ~/lab/fail
  cat > ~/lab/fail/failover.sh <<'EOF'
  #!/bin/bash
  B=localhost:9092,localhost:9192,localhost:9292
  cd ~/lab/fail || exit 1
  trap 'klab stop >/dev/null' EXIT
  klab cluster || exit 1
  kafka-topics.sh --bootstrap-server $B --create --topic pay --partitions 3 --replication-factor 3 --config min.insync.replicas=2 >/dev/null || exit 1
  KAFKA_HEAP_OPTS=-Xmx128m kafka-verifiable-producer.sh --bootstrap-server $B --topic pay --max-messages 3000 --throughput 200 --acks -1 --value-prefix 1 > pay-produced.json 2>/dev/null &
  i=0; until grep -q producer_send_success pay-produced.json 2>/dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  klab kill 3
  wait
  kcat -b $B -C -t pay -o beginning -e -q -f '%s\n' 2>/dev/null | sort > pay-seen.txt
  jq -rR 'fromjson? | select(.name == "producer_send_success") | .value' pay-produced.json | sort > pay-acked.txt
  lost=$(comm -23 pay-acked.txt <(sort -u pay-seen.txt) | wc -l)
  errors=$(grep -c producer_send_error pay-produced.json)
  echo "acked $(wc -l < pay-acked.txt) send-errors $errors lost $lost" | tee failover.txt
  [ "$lost" -eq 0 ]
  EOF
  chmod +x ~/lab/fail/failover.sh
  ~/lab/fail/failover.sh
```

```task
id: lf-redelivery
title: A redelivery test that catches a naive handler
goal: |
  The setup writes `~/lab/fail/ledger.mts` (the lesson's idempotent ledger) and `~/lab/fail/mutants/ledger.mts`, a naive copy that adds every event it is given, even one it has seen.

  Write `~/lab/fail/redelivery.test.mts` with `node:test`: apply the events `e-1` (`acct-1`, 300), `e-2` (`acct-1`, 200), then `e-2` again, as a redelivery would, and assert that `acct-1`'s balance is 500. It must pass against `ledger.mts` and fail against the naive copy.
folder: /home/learner/lab/fail
setup: |
  rm -rf /home/learner/lab/fail
  mkdir -p /home/learner/lab/fail/mutants
  cat > /home/learner/lab/fail/ledger.mts <<'EOF'
  export type PaymentEvent = { id: string; account: string; amountCents: number };
  export type Ledger = { applied: Set<string>; balances: Map<string, number> };

  export function newLedger(): Ledger {
    return { applied: new Set(), balances: new Map() };
  }

  export function apply(ledger: Ledger, e: PaymentEvent): boolean {
    if (ledger.applied.has(e.id)) return false;
    ledger.applied.add(e.id);
    ledger.balances.set(e.account, (ledger.balances.get(e.account) ?? 0) + e.amountCents);
    return true;
  }
  EOF
  grep -v 'ledger.applied.has(e.id)' /home/learner/lab/fail/ledger.mts > /home/learner/lab/fail/mutants/ledger.mts
hints:
  - "`import { newLedger, apply } from './ledger.mts';`"
  - "`const l = newLedger(); for (const e of [e1, e2, e2]) apply(l, e); assert.equal(l.balances.get('acct-1'), 500);`"
checks:
  - name: the test passes against the idempotent ledger
    run: cd /home/learner/lab/fail && node --test redelivery.test.mts >/dev/null 2>&1; echo $?
    expect: "0"
  - name: it fails against the naive ledger
    run: d=$(mktemp -d) && cp /home/learner/lab/fail/redelivery.test.mts "$d/" && cp /home/learner/lab/fail/mutants/ledger.mts "$d/ledger.mts" && cd "$d" && node --test redelivery.test.mts >/dev/null 2>&1; echo $?
    expect: "1"
solution: |
  cat > ~/lab/fail/redelivery.test.mts <<'EOF'
  import { test } from 'node:test';
  import assert from 'node:assert/strict';
  import { newLedger, apply } from './ledger.mts';

  test('a redelivered event is applied once', () => {
    const e1 = { id: 'e-1', account: 'acct-1', amountCents: 300 };
    const e2 = { id: 'e-2', account: 'acct-1', amountCents: 200 };
    const l = newLedger();
    for (const e of [e1, e2, e2]) apply(l, e);
    assert.equal(l.balances.get('acct-1'), 500);
  });
  EOF
  cd ~/lab/fail && node --test redelivery.test.mts
  cd
```
