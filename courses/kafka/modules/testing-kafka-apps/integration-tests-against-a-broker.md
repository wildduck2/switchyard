---
id: integration-tests-against-a-broker
title: Integration tests against a real broker
summary: "An integration test runs the real client against a real broker. Write one with node --test and @confluentinc/kafka-javascript: create a topic of the test's own with the admin client, produce, consume with a deadline, assert on keys, order and partitions, and delete the topic and the group in an after hook. Run it against the lab's node, then against a throwaway cluster a script starts with klab second and always stops, and see how Testcontainers, the apache/kafka image and embedded brokers do the same job elsewhere."
minutes: 40
objectives:
  - Write an integration test with `node:test` hooks that creates and deletes its own topic and group
  - Consume with a deadline, so a missing record fails the test instead of hanging it
  - "Assert what only a broker can show: every record back once, order per key, one partition per key"
  - Point the same test at another cluster through an environment variable, and run it on a throwaway node started and stopped by a script
  - Write a JUnit XML report that CI can read, with `--test-reporter`
  - Explain Testcontainers' `KafkaContainer`, the `apache/kafka` and `apache/kafka-native` images, and in-process embedded brokers, and when each fits
sources:
  - title: "Node.js: test runner"
    url: https://nodejs.org/docs/latest-v24.x/api/test.html
  - title: "confluent-kafka-javascript: migration guide (KafkaJS API)"
    url: https://raw.githubusercontent.com/confluentinc/confluent-kafka-javascript/v1.11.0/MIGRATION.md
  - title: "Testcontainers for Java: Kafka module"
    url: https://java.testcontainers.org/modules/kafka/
  - title: "Testcontainers for Node.js: Kafka module"
    url: https://node.testcontainers.org/modules/kafka/
  - title: "Kafka: Docker images"
    url: https://kafka.apache.org/44/getting-started/docker/
  - title: "Spring for Apache Kafka: testing applications"
    url: https://docs.spring.io/spring-kafka/reference/testing.html
  - title: "Broker configs: group.initial.rebalance.delay.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
resources:
  - title: "Testcontainers"
    url: https://testcontainers.com/
    kind: tool
    note: The library behind throwaway containers in tests, with modules for Kafka, Redpanda, RabbitMQ and many more, in Java, Node, Go, Python and .NET.
---

## What only a broker can show

The last two lessons tested logic with no broker. Some promises a program makes can only be checked with one:

- the topic exists with the partitions the program expects, and the program's records land there;
- the key the program sets really sends one customer's records to one partition, so they stay in order ([[topics-partitions-and-offsets]]);
- the serializer on the producer side and the deserializer on the consumer side agree on the bytes;
- the consumer joins its group, starts where it should, and commits.

An **integration test** checks these with the real client against a real broker. It is slower than a unit test, seconds instead of milliseconds, and it has the three hazards of the first lesson: start position, time, and state left behind. The test below handles each one.

## The test file

This lesson's sandbox has Node 24 with `@confluentinc/kafka-javascript` ([[node-clients]]). The test uses the client's KafkaJS-style API, the one [[node-clients]] taught.

```sh runnable
mkdir -p ~/lab/it
cat > ~/lab/it/orders.test.mts <<'EOF'
// orders.test.mts: orders in, orders out, through a real broker
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import kafka from '@confluentinc/kafka-javascript';

const { Kafka, logLevel } = kafka.KafkaJS;
const brokers = (process.env.KAFKA_BROKERS ?? 'localhost:9092').split(',');
const run = randomUUID();
const topic = `it-orders-${run}`;
const groupId = `it-orders-${run}`;

const client = new Kafka({ 'allow.auto.create.topics': false, kafkaJS: { brokers, logLevel: logLevel.NOTHING } });
const admin = client.admin();

before(async () => {
  await admin.connect();
  await admin.createTopics({ topics: [{ topic, numPartitions: 3 }] });
});

after(async () => {
  await admin.deleteGroups([groupId]).catch(() => {});
  await admin.deleteTopics({ topics: [topic] });
  await admin.disconnect();
});

// read from the beginning until `count` records arrived; reject after `ms` milliseconds
async function readAll(count: number, ms: number) {
  const consumer = client.consumer({ kafkaJS: { groupId, fromBeginning: true } });
  const got: { partition: number; key: string; value: string }[] = [];
  await consumer.connect();
  await consumer.subscribe({ topic });
  try {
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`only ${got.length} of ${count} records in ${ms} ms`)), ms);
      consumer.run({
        eachMessage: async ({ partition, message }) => {
          got.push({ partition, key: message.key!.toString(), value: message.value!.toString() });
          if (got.length >= count) {
            clearTimeout(timer);
            resolve();
          }
        },
      }).catch(reject);
    });
  } finally {
    await consumer.disconnect();
  }
  return got;
}

test('every order comes back once, in order per customer', async () => {
  const orders = [
    { key: 'c-1', value: 'o-1' },
    { key: 'c-2', value: 'o-2' },
    { key: 'c-1', value: 'o-3' },
    { key: 'c-3', value: 'o-4' },
    { key: 'c-1', value: 'o-5' },
    { key: 'c-2', value: 'o-6' },
  ];
  const producer = client.producer();
  await producer.connect();
  await producer.send({ topic, messages: orders });
  await producer.disconnect();

  const got = await readAll(orders.length, 30000);

  assert.deepEqual(got.map((r) => r.value).sort(), orders.map((o) => o.value).sort(), 'each order once');
  for (const customer of ['c-1', 'c-2', 'c-3']) {
    const sent = orders.filter((o) => o.key === customer).map((o) => o.value);
    const read = got.filter((r) => r.key === customer).map((r) => r.value);
    assert.deepEqual(read, sent, `the orders of ${customer} in the order they were sent`);
  }
  const partitionsOfC1 = new Set(got.filter((r) => r.key === 'c-1').map((r) => r.partition));
  assert.equal(partitionsOfC1.size, 1, 'one customer, one partition');
});
EOF
```

From the top:

- **`before` and `after`** are hooks from `node:test`: `before` runs once before the file's tests, `after` once after them, whether they passed or failed. The test's setup and cleanup go there, so a failing assertion still deletes the topic.
- **`KAFKA_BROKERS`**: the brokers come from the environment, `localhost:9092` if it is not set. The same file runs against any cluster.
- **`randomUUID()`** makes the run's own **topic** and **group** names, `it-orders-` and a UUID. Two runs, or two CI jobs on one broker, never share a topic or a committed offset. The `it-` prefix marks what tests created.
- **`logLevel: logLevel.NOTHING`** silences the client's own log lines, so the test output is only the test runner's. While writing a test, `logLevel.INFO` shows what the client does.
- **`admin.createTopics`** creates the topic with **3 partitions**, explicitly. On a broker with `auto.create.topics.enable=true` a producer would create a missing topic itself, with `num.partitions` partitions (1 on the lab's node), and the partition assertion below would pass for the wrong reason.
- **`'allow.auto.create.topics': false`**: a librdkafka setting, written beside the `kafkaJS` block, so it applies to every client made from `client`. A producer or consumer asks the broker for a topic's metadata, and on a broker with `auto.create.topics.enable=true` such a request creates a topic that does not exist. This library's producer or consumer can still send such a request just after its `disconnect()` has returned, so without this setting it can arrive after `after` has deleted the topic, and the broker creates it again, empty, with a new topic id. On the lab's node that left a topic behind in about one run in five; the broker's log shows the delete, then a create of the same name tens of milliseconds later. With it off, a deleted topic stays deleted.
- **`after`**: delete the group, then the topic, then disconnect. `deleteGroups` is wrapped in `.catch(() => {})` because a failure there must not hide the test's own result. Without the disconnect the admin client keeps the process alive.
- **`readAll(count, ms)`** is the deadline. It starts a consumer at the beginning of the test's topic (**`fromBeginning: true`** is `auto.offset.reset=earliest`, the first fix of the first lesson), collects records in **`eachMessage`**, and resolves as soon as `count` have arrived. A **timer** rejects the promise after `ms` milliseconds with a message that says how many came, so a lost record fails in 30 seconds with a reason, rather than hang the suite. **`consumer.run(...).catch(reject)`**: `run` starts the fetch loop and returns; an error starting it rejects too. The **`finally`** disconnects the consumer in both cases, which leaves the group.
- **The test** produces six orders for three customers in one `send()` and reads them back. It then asserts three things the broker decides: every order came back once (the sorted lists are equal, so a missing or a doubled one fails); each customer's orders arrived in the order they were sent; and all of `c-1`'s orders came from one partition. With three partitions and three customers, a key that was not set, or not used by the partitioner, would very likely spread them.

The order check is per customer, not overall: across partitions there is no order, and `got` interleaves partitions in whatever order the fetches came back. An assertion on the overall order would be flaky.

## Run it on the lab's node

```console runnable
$ cd ~/lab/it && node --test --test-timeout=60000 --test-force-exit orders.test.mts
✔ every order comes back once, in order per customer (6455.420503ms)
ℹ tests 1
ℹ suites 0
ℹ pass 1
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 6687.079211
```

- **`--test-timeout=60000`**: any test that runs longer than 60 seconds is cancelled and fails. It is a second deadline, around the whole test, for a hang the test's own timer does not cover, such as a `connect()` that never returns.
- **`--test-force-exit`**: once every test has finished, exit even if something still holds the event loop open, a timer or a client that was not disconnected. A CI job then ends instead of waiting for its own time limit.
- **The output** is only the test runner's: with `logLevel.NOTHING` the client prints nothing.
- **The duration**, about 6.5 seconds here, includes 3 seconds of the consumer joining its group. The client's consumer uses the classic group protocol by default, and a new classic group waits `group.initial.rebalance.delay.ms` (3000 ms by default) before its first assignment, so that members starting together join one rebalance instead of several ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). Test brokers often set it to 0.

Then count what the run left behind, topics and groups whose names start with `it-`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -c '^it-'
0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list | grep -c '^it-'
0
```
No topic and no group: the test cleaned up after itself. The group went with `deleteGroups`, the topic with `deleteTopics`, and with automatic topic creation off in the client nothing made the topic again.

## Run it on a throwaway cluster

The lab's node is shared by everything the learner does, as a long-lived CI broker would be. A test can also bring its own cluster, use it and throw it away. Here `klab second` starts a second single-node cluster on `localhost:9392`, empty, with its own data directory, and `klab stop` stops it and deletes its data. A script makes the pair one step:

```sh runnable
cat > ~/lab/it/run-on-second.sh <<'EOF'
#!/bin/bash
# run-on-second.sh TEST-FILE: start a fresh cluster, run the test against it, always stop it
klab second || exit 1
trap 'klab stop >/dev/null' EXIT
cd ~/lab/it && KAFKA_BROKERS=localhost:9392 node --test --test-timeout=60000 --test-force-exit \
  --test-reporter=spec --test-reporter-destination=stdout \
  --test-reporter=junit --test-reporter-destination=report.xml \
  "$1"
EOF
chmod +x ~/lab/it/run-on-second.sh
```

- **`klab second || exit 1`**: start the cluster; `klab` waits until the node is up and prints `second cluster up: localhost:9392`, and the script stops at once if the node never comes (klab gives up after 120 seconds).
- **`trap 'klab stop >/dev/null' EXIT`**: stop it when the script ends, however it ends. The script's exit status is still the one of its last command, `node --test`.
- **`KAFKA_BROKERS=localhost:9392 node ...`**: the variable is set for this one command, and the test's `process.env.KAFKA_BROKERS` reads it.
- **Two reporters**: each `--test-reporter` pairs with the `--test-reporter-destination` that follows it. `spec` goes to the terminal; **`junit`** writes `report.xml`, the JUnit XML format that CI systems (GitHub Actions, GitLab, Jenkins) read to show each test's result.

```console runnable
$ ~/lab/it/run-on-second.sh orders.test.mts; echo "exit $?"
second cluster up: localhost:9392
✔ every order comes back once, in order per customer (6528.682669ms)
ℹ tests 1
ℹ suites 0
ℹ pass 1
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 6747.402045
exit 0

$ grep -o '<testcase [^>]*>' ~/lab/it/report.xml
<testcase name="every order comes back once, in order per customer" time="6.528683" classname="test" file="/home/learner/lab/it/orders.test.mts"/>

$ klab status
default node: localhost:9092
```

- The second cluster started, the test ran against it and passed, and the trap stopped it: `klab status` lists only the default node again.
- **`<testcase name=... time=... classname="test" file=...>`**: one element per test, with its time in seconds and the file it is in. A passing test's element is empty; a failing test gets a `<failure>` element inside it with the assertion's message.

Starting the node adds its own seconds to every run, on top of the test's. That is the trade: a clean cluster per run, with no state from earlier runs and nothing a crash could leave behind, against seconds of start-up. Many teams start one throwaway cluster per test suite, not per test, and keep the unique topic names inside it.

## Testcontainers, images and embedded brokers

The lab has no Docker, so `klab second` plays the part that **Testcontainers** plays in most projects: a library that starts a Docker container from a test, waits until it is ready, hands the test its address, and removes it at the end ([Testcontainers](https://testcontainers.com/)). Its Kafka modules start a single-node KRaft broker:

```java
// Java, JUnit: org.testcontainers:testcontainers-kafka
KafkaContainer kafka = new KafkaContainer("apache/kafka:4.4.0");
kafka.start();
props.put("bootstrap.servers", kafka.getBootstrapServers());
// ... the test ...
kafka.stop();
```

```ts
// Node: npm install --save-dev @testcontainers/kafka; IMAGE is a confluentinc/cp-kafka 8.x tag
await using container = await new KafkaContainer(IMAGE).start();
const brokers = [`${container.getHost()}:${container.getMappedPort(9093)}`];
```

- **`org.testcontainers.kafka.KafkaContainer`** (Java) supports the **`apache/kafka`** and **`apache/kafka-native`** images; `ConfluentKafkaContainer` supports `confluentinc/cp-kafka` 7.4.0 and later; the older `org.testcontainers.containers.KafkaContainer` is deprecated ([Java module](https://java.testcontainers.org/modules/kafka/)).
- **`getBootstrapServers()`** returns the address the container's port was mapped to on the host, a random free port, so parallel test runs on one machine do not collide.
- The **Node module**, `@testcontainers/kafka`, documents `confluentinc/cp-kafka` images: 8.x runs KRaft as is, and 7.x needs `.withKraft()` (it starts with ZooKeeper otherwise). The test reads the host port mapped to the container's port 9093; `await using` stops the container when the variable goes out of scope ([Node module](https://node.testcontainers.org/modules/kafka/)).
- **`apache/kafka`** is the project's own JVM image, published since 3.7.0 (`docker run -p 9092:9092 apache/kafka:4.4.0`). **`apache/kafka-native`**, since 3.8.0, is the same broker compiled ahead of time to a native program with GraalVM. The project calls it experimental: "intended for local development and testing purposes only; it is not recommended for production use", and it supports SASL only from 4.4.0 ([Docker images](https://kafka.apache.org/44/getting-started/docker/)). Without a JVM to start and warm up, it starts faster and needs less memory, which is the point of it in a test suite.

The other way is an **embedded broker**: a broker started inside the test's own JVM. Spring for Apache Kafka's `spring-kafka-test` provides `@EmbeddedKafka`, which since Kafka 4.0 runs `EmbeddedKafkaKraftBroker`, "Kraft in combined controller and broker modes" ([Spring testing](https://docs.spring.io/spring-kafka/reference/testing.html)). Kafka's own test suites use internal classes such as `KafkaClusterTestKit` that are not a public API.

| | A long-lived test broker | A throwaway node (here `klab second`) | Testcontainers | An embedded broker |
| --- | --- | --- | --- | --- |
| Start-up | none | seconds | seconds (JVM image), less with the native image, plus the first image pull | seconds, in the test's JVM |
| Isolation | unique names only | a clean cluster per run | a clean cluster per run, random ports | a clean cluster per run |
| Needs | a broker everyone shares | Kafka installed on the test machine | Docker | Java, and a classpath shared with the broker's own jars |
| Realism | the real thing, with its configuration | the real broker | the real broker, the version the image tag says | the real broker code, in an unusual process |
| Languages | any | any | Java, Node, Go, Python, .NET and more | JVM only |

The embedded broker's catch is the shared classpath: the broker's dependencies (Jackson, Log4j, the Scala library) sit next to the application's, and a version clash breaks one or the other. The container's catch is Docker on every developer machine and CI runner. Both test a single node: replication, `min.insync.replicas` and failover need a cluster, which the last lesson builds.

```mistakes
- **Letting the producer auto-create the topic.** It gets the broker's default partition count, and a partition assertion passes for the wrong reason. Create it in `before`.
- **Asserting the overall order of records read from several partitions.** Only the order within a partition is defined. Assert per key.
- **A consumer read with no deadline.** One lost record hangs the whole suite. Race the read against a timer, and set `--test-timeout` too.
- **Cleanup inside the test body.** A failed assertion skips it. Put it in `after`.
- **Leaving clients connected.** The process does not exit. Disconnect in `finally` and `after`; `--test-force-exit` is the safety net, not the fix.
- **Hard-coding `localhost:9092`.** The test cannot run against CI's cluster or a container. Read the brokers from the environment.
```

## Practice

```quiz
id: it-after
question: Why does the test delete its topic in an `after` hook rather than at the end of the test function?
options:
  - "`after` runs faster"
  - text: "`after` runs whether the test passed or failed, so a failed assertion still cleans up"
    correct: true
  - The admin client only works in hooks
  - Topics cannot be deleted while a test runs
explain: A failing assertion throws out of the test body, skipping anything after it.
```

```quiz
id: it-order
question: The test reads six records from a topic with 3 partitions. Which assertion is reliable?
options:
  - The records arrive in the order they were sent
  - text: For each key, its records arrive in the order they were sent
    correct: true
  - Each partition holds exactly two records
  - The first record read is o-1
explain: Order holds within a partition, and the key decides the partition.
```

```quiz
id: it-deadline
question: What does the timer in readAll protect against?
options:
  - A slow producer
  - text: A record that never arrives, which would otherwise make the test wait forever
    correct: true
  - Duplicate records
  - The consumer reading too fast
explain: It rejects with how many records came, so the test fails with a reason.
```

```quiz
id: it-slow-join
question: The first read of a new consumer group takes about three seconds even on an idle node. Why?
options:
  - The producer has linger.ms of 3000
  - text: The broker waits group.initial.rebalance.delay.ms (3000 ms by default) before a new classic group's first assignment
    correct: true
  - Node's test runner waits between tests
  - fromBeginning makes the consumer rewind slowly
explain: Test brokers often set it to 0.
```

```quiz
id: it-native
question: What is the apache/kafka-native image for?
options:
  - Production clusters that need the lowest latency
  - text: Local development and tests; the project marks it experimental and not for production
    correct: true
  - Running Kafka without KRaft
  - Running Kafka Streams applications
explain: It is the broker compiled ahead of time with GraalVM, so it starts without a JVM.
```

```task
id: it-tombstone
title: An integration test for tombstones
goal: |
  Write `~/lab/it/tombstone.test.mts`, an integration test with `node:test` and `@confluentinc/kafka-javascript` that:

  - reads its brokers from `KAFKA_BROKERS`, defaulting to `localhost:9092`;
  - in `before`, creates a topic named `it-tombstone-` plus a random UUID, with 1 partition;
  - produces the record key `o-1` value `paid`, then the record key `o-1` with a `null` value;
  - reads both back from the beginning within 20 seconds and asserts that the first value is `paid` and the second is `null`;
  - creates its client with automatic topic creation off, so nothing makes the topic again after it is deleted;
  - in `after`, deletes its consumer group and its topic and disconnects.

  Run it once against the lab's node, then against a throwaway cluster with a script `~/lab/it/run-on-second.sh` like the lesson's, so that `~/lab/it/report.xml` holds the JUnit report of that run and the second cluster is stopped at the end.
folder: /home/learner/lab/it
setup: |
  @include shared/testing.sh
  klab stop >/dev/null 2>&1 || true
  drop_prefix it-tombstone-
  lab_dir it
hints:
  - "The setup emptied `~/lab/it`, so start from `orders.test.mts` on this page: one partition, and in `eachMessage` keep `message.value === null ? null : message.value.toString()`."
  - "`await producer.send({ topic, messages: [{ key: 'o-1', value: 'paid' }, { key: 'o-1', value: null }] })`"
  - "Write the lesson's `run-on-second.sh` again, make it executable, and run it as `~/lab/it/run-on-second.sh tombstone.test.mts`."
checks:
  - name: the test passes against the lab's node
    run: cd /home/learner/lab/it && node --test --test-timeout=25000 --test-force-exit tombstone.test.mts >/dev/null 2>&1; echo $?
    expect: "0"
  - name: it left no it-tombstone- topic behind
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -c '^it-tombstone-'
    expect: "0"
    within: 30
  - name: report.xml holds a passing run
    run: |
      f=/home/learner/lab/it/report.xml; [ -f $f ] && echo "$(grep -c '<testcase' $f) $(grep -c '<failure' $f)" | awk '{print ($1 >= 1 && $2 == 0) ? "passed" : "failed"}'
    expect: passed
  - name: the second cluster is stopped
    run: klab status | grep -c 'second cluster'
    expect: "0"
solution: |
  mkdir -p ~/lab/it
  cat > ~/lab/it/tombstone.test.mts <<'EOF'
  import { test, before, after } from 'node:test';
  import assert from 'node:assert/strict';
  import { randomUUID } from 'node:crypto';
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka, logLevel } = kafka.KafkaJS;
  const brokers = (process.env.KAFKA_BROKERS ?? 'localhost:9092').split(',');
  const run = randomUUID();
  const topic = `it-tombstone-${run}`;
  const groupId = `it-tombstone-${run}`;
  const client = new Kafka({ 'allow.auto.create.topics': false, kafkaJS: { brokers, logLevel: logLevel.NOTHING } });
  const admin = client.admin();

  before(async () => {
    await admin.connect();
    await admin.createTopics({ topics: [{ topic, numPartitions: 1 }] });
  });

  after(async () => {
    await admin.deleteGroups([groupId]).catch(() => {});
    await admin.deleteTopics({ topics: [topic] });
    await admin.disconnect();
  });

  test('a tombstone arrives as a null value', async () => {
    const producer = client.producer();
    await producer.connect();
    await producer.send({ topic, messages: [{ key: 'o-1', value: 'paid' }, { key: 'o-1', value: null }] });
    await producer.disconnect();

    const consumer = client.consumer({ kafkaJS: { groupId, fromBeginning: true } });
    const values: (string | null)[] = [];
    await consumer.connect();
    await consumer.subscribe({ topic });
    try {
      await new Promise<void>((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error(`only ${values.length} of 2 records`)), 20000);
        consumer.run({
          eachMessage: async ({ message }) => {
            values.push(message.value === null ? null : message.value.toString());
            if (values.length >= 2) {
              clearTimeout(timer);
              resolve();
            }
          },
        }).catch(reject);
      });
    } finally {
      await consumer.disconnect();
    }
    assert.deepEqual(values, ['paid', null]);
  });
  EOF
  cd ~/lab/it && node --test --test-timeout=60000 --test-force-exit tombstone.test.mts
  cat > ~/lab/it/run-on-second.sh <<'EOF'
  #!/bin/bash
  klab second || exit 1
  trap 'klab stop >/dev/null' EXIT
  cd ~/lab/it && KAFKA_BROKERS=localhost:9392 node --test --test-timeout=60000 --test-force-exit \
    --test-reporter=spec --test-reporter-destination=stdout \
    --test-reporter=junit --test-reporter-destination=report.xml \
    "$1"
  EOF
  chmod +x ~/lab/it/run-on-second.sh
  ~/lab/it/run-on-second.sh tombstone.test.mts
  cd
```
