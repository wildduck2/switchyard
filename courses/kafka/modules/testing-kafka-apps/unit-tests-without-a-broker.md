---
id: unit-tests-without-a-broker
title: Unit tests without a broker
summary: "Most of a Kafka application can be tested with no Kafka at all. Keep the decisions in plain functions and test them with Node's built-in test runner, pass the client in so a test can hand over a fake, and in Java use the MockProducer and MockConsumer that ship inside kafka-clients to check what a class sends, how it handles a failed send, what it commits, and what it does when poll throws."
minutes: 40
objectives:
  - Keep a consumer's decisions in a pure function and test it with `node --test` on a `.mts` file
  - Read the spec reporter's output and the exit status of a test run
  - Pass a send function into publishing code so a test can record what it would have sent
  - "Test a Java producer class with `MockProducer`: `history()`, `autoComplete`, `errorNext()`"
  - "Test a Java consumer class with `MockConsumer`: `assign`, `updateBeginningOffsets`, `addRecord`, `committed`, `setPollException`"
  - Check that a test can fail, by running it against a broken copy of the code
sources:
  - title: "Node.js: test runner"
    url: https://nodejs.org/docs/latest-v24.x/api/test.html
  - title: "MockProducer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/MockProducer.java
  - title: "MockConsumer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/MockConsumer.java
  - title: "MockProducer (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/MockProducer.html
  - title: "MockConsumer (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/MockConsumer.html
resources:
  - title: "Node.js: assert"
    url: https://nodejs.org/docs/latest-v24.x/api/assert.html
    kind: reference
    note: The assertion functions the Node tests use, `assert.deepEqual` and `assert.throws` among them, in their strict form.
  - title: "Node.js: modules, TypeScript type stripping"
    url: https://nodejs.org/docs/latest-v24.x/api/typescript.html
    kind: reference
    note: What Node removes from a `.mts` file before running it, and the TypeScript syntax it refuses.
---

## Keep the client at the edge

A consumer's handler usually does three things: it **decodes** the record, **decides** what to do with it, and **acts** (writes a database row, produces to another topic, sends the record to a dead-letter topic). Only the last part needs Kafka or anything else outside the process. If the first two live in a function that takes a key and a value and returns a decision, a test can call it with any input in a millisecond, including the inputs that are hard to produce on purpose: a tombstone, bytes that are not JSON, a field of the wrong type.

The lab's work for this lesson goes under `~/lab/unit`. Write the handler of a payment consumer:

```sh runnable
mkdir -p ~/lab/unit
cat > ~/lab/unit/handler.mts <<'EOF'
// handler.mts: what to do with one payment record. No Kafka in here.
export type Payment = { id: string; account: string; amountCents: number };
export type Decision =
  | { action: 'apply'; payment: Payment }
  | { action: 'dead-letter'; reason: string };

export function decide(key: string | null, value: Buffer | null): Decision {
  if (value === null) return { action: 'dead-letter', reason: 'tombstone' };
  let parsed: Partial<Payment>;
  try {
    parsed = JSON.parse(value.toString('utf8'));
  } catch {
    return { action: 'dead-letter', reason: 'not JSON' };
  }
  if (typeof parsed.id !== 'string' || typeof parsed.account !== 'string' || !Number.isInteger(parsed.amountCents)) {
    return { action: 'dead-letter', reason: 'missing field' };
  }
  if (parsed.amountCents! <= 0) return { action: 'dead-letter', reason: 'amount not positive' };
  if (key !== parsed.account) return { action: 'dead-letter', reason: 'key is not the account' };
  return { action: 'apply', payment: parsed as Payment };
}

// publishing takes the send function as an argument, so a test can pass its own
export type Send = (topic: string, key: string, value: string) => Promise<void>;

export async function publishApplied(send: Send, payments: Payment[]): Promise<number> {
  for (const p of payments) {
    await send('payments-applied', p.account, JSON.stringify(p));
  }
  return payments.length;
}
EOF
```

What the file holds:

- **`export type Payment`** and **`Decision`**: TypeScript types. Node 24 runs a `.mts` file directly by **stripping** the types, replacing them with spaces, and running what is left as JavaScript; it does not check them ([TypeScript in Node](https://nodejs.org/docs/latest-v24.x/api/typescript.html)). `.mts` makes the file an ES module whatever the nearest `package.json` says, so `import` and `export` work.
- **`Decision`** is a union: either `apply` with the payment, or `dead-letter` with a reason. The caller switches on `action`.
- **`decide(key, value)`** takes what a consumer gets from a record: the key as a string or `null`, the value as a `Buffer` or `null`. A `null` value is a tombstone ([[compaction-and-tables]]). The function returns a decision for every input and never throws, so one bad record cannot crash the consumer ([[consumer-patterns]]).
- **The checks, in order**: valid JSON, the three fields with the right types (`Number.isInteger` rejects `"500"` and `5.5`), a positive amount, and a key equal to the account. The last one matters for ordering: the producer keys by account so that one account's payments stay in one partition ([[topics-partitions-and-offsets]]), and a record keyed by something else breaks that.
- **`parsed.amountCents!`**: the `!` tells TypeScript the value is not `undefined` here; stripping removes it.
- **`publishApplied(send, payments)`** does not create a producer. It takes a `send` function with the shape of the real one, so the program passes a function that calls `producer.send(...)`, and a test passes one that records the calls. This is the Node way to the same end as Java's `MockProducer`: `@confluentinc/kafka-javascript` ships no mock client.

## Tests with node --test

Node has a test runner built in, `node:test`, and an assertion library, `node:assert`. No package to install:

```sh runnable
cat > ~/lab/unit/handler.test.mts <<'EOF'
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decide, publishApplied, type Payment } from './handler.mts';

const json = (o: unknown) => Buffer.from(JSON.stringify(o));
const good = { id: 'p-1', account: 'acct-1', amountCents: 500 };

test('a valid payment is applied', () => {
  assert.deepEqual(decide('acct-1', json(good)), { action: 'apply', payment: good });
});

test('a tombstone goes to the dead-letter topic', () => {
  assert.deepEqual(decide('acct-1', null), { action: 'dead-letter', reason: 'tombstone' });
});

test('bytes that are not JSON go to the dead-letter topic', () => {
  assert.equal(decide('acct-1', Buffer.from('{oops')).action, 'dead-letter');
});

test('an amount of zero or less is refused', () => {
  assert.deepEqual(decide('acct-1', json({ ...good, amountCents: 0 })), { action: 'dead-letter', reason: 'amount not positive' });
});

test('a record keyed by something else than its account is refused', () => {
  assert.deepEqual(decide('acct-9', json(good)), { action: 'dead-letter', reason: 'key is not the account' });
});

test('publishApplied sends each payment keyed by its account', async () => {
  const sent: string[] = [];
  const fake = async (topic: string, key: string, value: string) => { sent.push(`${topic} ${key} ${value}`); };
  const payments: Payment[] = [good, { id: 'p-2', account: 'acct-2', amountCents: 250 }];
  assert.equal(await publishApplied(fake, payments), 2);
  assert.deepEqual(sent, [
    'payments-applied acct-1 {"id":"p-1","account":"acct-1","amountCents":500}',
    'payments-applied acct-2 {"id":"p-2","account":"acct-2","amountCents":250}',
  ]);
});
EOF
```

- **`import { test } from 'node:test'`**: `test(name, fn)` registers a test. A function that returns normally passes; one that throws fails. An `async` function passes when its promise fulfils and fails when it rejects.
- **`import assert from 'node:assert/strict'`**: the strict assertions. **`assert.equal(a, b)`** is `strictEqual`, which compares with `Object.is()`: `===`, except that `NaN` equals `NaN` and `0` differs from `-0`. **`assert.deepEqual(a, b)`** compares objects and arrays field by field, so a whole decision is checked at once; in strict mode it also compares types, so `500` and `"500"` differ.
- **`from './handler.mts'`**: with type stripping the import names the file with its real extension. **`type Payment`** inside the braces imports a type only; stripping removes it.
- **`json(o)`** builds the `Buffer` a consumer would get, so the tests feed `decide` exactly what Kafka would.
- **The last test** passes `fake`, a function that pushes a line into the `sent` array and returns a resolved promise. The assertions check how many payments were published, and what would have gone to Kafka: the topic, the key and the value, in order.

Run the file:

```console runnable
$ cd ~/lab/unit && node --test handler.test.mts
✔ a valid payment is applied (1.243375ms)
✔ a tombstone goes to the dead-letter topic (0.119042ms)
✔ bytes that are not JSON go to the dead-letter topic (0.136125ms)
✔ an amount of zero or less is refused (0.108167ms)
✔ a record keyed by something else than its account is refused (0.105083ms)
✔ publishApplied sends each payment keyed by its account (0.175042ms)
ℹ tests 6
ℹ suites 0
ℹ pass 6
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 104.144625

$ echo $?
0
```

- **`node --test FILE`** runs the test file in a child process of its own and reports. Node 24 prints no `ExperimentalWarning` for the `.mts` file: type stripping stopped warning in 24.3 and is marked stable since 24.12. With no file named, it looks for files such as `*.test.mts` under the current directory; naming the file keeps the run to it.
- **The `spec` reporter** is the default: one line per test, `✔` for a pass with its duration in milliseconds, and a summary. `tests 6`, `pass 6`, `fail 0`; `suites` counts `describe` blocks (none here), `cancelled` tests that a timeout stopped, `skipped` and `todo` tests marked so; `duration_ms` is the run's whole time.
- **The exit status** is 0 when every test passed and 1 if any failed, which is what CI reads.

## A test that can fail

A test that cannot fail tests nothing. The quickest proof is to break the code on purpose and watch the test catch it. Make a copy of the handler that forgets the amount check, run the same tests against it in a scratch directory, and look at the summary:

```console runnable
$ mkdir -p ~/lab/unit/broken && cp ~/lab/unit/handler.test.mts ~/lab/unit/broken/ && grep -v 'amount not positive' ~/lab/unit/handler.mts > ~/lab/unit/broken/handler.mts

$ cd ~/lab/unit/broken && node --test handler.test.mts 2>&1 | grep -E '^(✖|ℹ (pass|fail))'
✖ an amount of zero or less is refused (1.111917ms)
ℹ pass 5
ℹ fail 1
✖ failing tests:
✖ an amount of zero or less is refused (1.111917ms)

$ cd ~/lab/unit/broken && node --test handler.test.mts >/dev/null 2>&1; echo $?
1
```

- **`grep -v 'amount not positive'`** copies the handler without the line that refuses non-positive amounts, a one-line **mutant** of the code.
- **`✖`** marks the failing test; the spec reporter lists the failures again at the end, under `failing tests:`, with the assertion's message: what was expected and what came back. `grep -E` keeps those lines and the counts.
- **Exit status 1**: a CI job running this would go red.

Mutation testing tools do this at scale, making many small changes and reporting each one the tests did not catch. Doing it by hand for the rules that matter, as here, already tells you whether a test protects them.

## MockProducer: what a Java class sends

Java programs have something Node does not: the `kafka-clients` jar ships a **`MockProducer`** and a **`MockConsumer`**, implementations of the `Producer` and `Consumer` interfaces that talk to no broker. Code written against the interfaces takes either the real client or the mock.

This module's sandbox has the JDK (`kafka-dev`), and the mocks are in the `kafka-clients-4.4.0.jar` in `/opt/kafka/libs`. JUnit, the usual Java test framework, is not installed, so the tests here are plain programs: a `main` that checks conditions, prints `ok` or `FAIL` for each, and exits with status 1 if any failed. Under JUnit each check would be an `assertEquals` in a `@Test` method, and the runner would do the counting.

```sh runnable
cat > ~/lab/unit/PublisherTest.java <<'EOF'
import org.apache.kafka.clients.producer.MockProducer;
import org.apache.kafka.clients.producer.Producer;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.apache.kafka.common.errors.TimeoutException;
import org.apache.kafka.common.serialization.StringSerializer;

import java.util.List;

// the code under test: publishes a payment, keyed by account, and counts failed sends
class Publisher {
    private final Producer<String, String> producer;
    int failures = 0;

    Publisher(Producer<String, String> producer) {
        this.producer = producer;
    }

    void publish(String account, int amountCents) {
        String value = "{\"account\":\"" + account + "\",\"amountCents\":" + amountCents + "}";
        producer.send(new ProducerRecord<>("payments", account, value), (metadata, e) -> {
            if (e != null) failures++;
        });
    }
}

public class PublisherTest {
    static int failed = 0;

    static void check(boolean ok, String name) {
        System.out.println((ok ? "ok   " : "FAIL ") + name);
        if (!ok) failed++;
    }

    public static void main(String[] args) {
        // every send succeeds at once
        MockProducer<String, String> mock = new MockProducer<>(true, null, new StringSerializer(), new StringSerializer());
        Publisher p = new Publisher(mock);
        p.publish("acct-1", 500);
        p.publish("acct-2", 250);
        List<ProducerRecord<String, String>> sent = mock.history();
        check(sent.size() == 2, "two records sent");
        check(sent.get(0).topic().equals("payments"), "to the payments topic");
        check(sent.get(0).key().equals("acct-1"), "keyed by the account");
        check(sent.get(0).value().equals("{\"account\":\"acct-1\",\"amountCents\":500}"), "the value is the JSON");
        check(p.failures == 0, "no failures counted");

        // sends wait until the test completes them
        MockProducer<String, String> slow = new MockProducer<>(false, null, new StringSerializer(), new StringSerializer());
        Publisher q = new Publisher(slow);
        q.publish("acct-3", 100);
        check(q.failures == 0, "nothing counted before the send completes");
        slow.errorNext(new TimeoutException("the broker did not answer"));
        check(q.failures == 1, "a failed send is counted");

        System.exit(failed == 0 ? 0 : 1);
    }
}
EOF
```

The code under test, **`Publisher`**, takes a `Producer<String, String>`, the interface both `KafkaProducer` and `MockProducer` implement, so the program passes a real producer and the test passes a mock. Its callback counts failed sends: the callback is where a producer reports most errors ([[producer-basics]]).

The test:

- **`new MockProducer<>(true, null, new StringSerializer(), new StringSerializer())`**: the arguments are `autoComplete`, the partitioner and the two serializers. **`autoComplete = true`** makes every `send()` succeed at once and run its callback during the call. The **partitioner** is `null`: the mock knows no topics, so every record goes to partition 0, which is fine when the test is about what is sent rather than where. The **serializers** run on each record, as in a real producer, so a value the serializer cannot handle fails in the test as it would in production.
- **`mock.history()`** returns every `ProducerRecord` sent, in order. The checks read the topic, the key and the value of the first one. A test of a real producer could not see this without consuming the topic.
- **`autoComplete = false`**: each `send()` waits. The test decides how it ends: **`completeNext()`** completes the oldest waiting send successfully, **`errorNext(e)`** fails it with the exception `e` and runs its callback with it. Here the publisher has counted nothing until `errorNext` fails the send with a `TimeoutException`, the error a real producer reports when `delivery.timeout.ms` runs out ([[delivery-guarantees]]). `flush()` completes every waiting send.
- **`System.exit(...)`** ends the program with status 0 or 1.

The mock has more for other cases: a public field **`sendException`** that, when set, makes `send()` throw; `flushed()`, `closed()`; and the transaction calls (`initTransactions`, `beginTransaction`, `commitTransaction`, `abortTransaction`, `sendOffsetsToTransaction`) with `transactionCommitted()` and `transactionAborted()` to check them, and exception fields such as `commitTransactionException` to make them fail ([MockProducer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/MockProducer.java)).

Compile and run:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/unit/out ~/lab/unit/PublisherTest.java

$ java -cp "/opt/kafka/libs/*:$HOME/lab/unit/out" PublisherTest; echo "exit $?"
ok   two records sent
ok   to the payments topic
ok   keyed by the account
ok   the value is the JSON
ok   no failures counted
ok   nothing counted before the send completes
ok   a failed send is counted
exit 0
```

- **`javac -cp '/opt/kafka/libs/*'`** compiles against every jar Kafka ships, quoted so the shell leaves the `*` to Java; **`-d`** writes `Publisher.class` and `PublisherTest.class` into `out`.
- **`java -cp "...:$HOME/lab/unit/out" PublisherTest`** runs the test's `main`. Nothing else is printed: the mocks log nothing, and there is no network to wait on.

## MockConsumer: what a Java class reads and commits

```sh runnable
cat > ~/lab/unit/TotalsTest.java <<'EOF'
import org.apache.kafka.clients.consumer.Consumer;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.clients.consumer.MockConsumer;
import org.apache.kafka.common.KafkaException;
import org.apache.kafka.common.TopicPartition;

import java.time.Duration;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

// the code under test: one poll, add each amount to its account's total, then commit
class Totals {
    private final Consumer<String, String> consumer;
    final Map<String, Long> totals = new HashMap<>();

    Totals(Consumer<String, String> consumer) {
        this.consumer = consumer;
    }

    void pollOnce() {
        for (ConsumerRecord<String, String> r : consumer.poll(Duration.ofMillis(100))) {
            totals.merge(r.key(), Long.parseLong(r.value()), Long::sum);
        }
        consumer.commitSync();
    }
}

public class TotalsTest {
    static int failed = 0;

    static void check(boolean ok, String name) {
        System.out.println((ok ? "ok   " : "FAIL ") + name);
        if (!ok) failed++;
    }

    public static void main(String[] args) {
        MockConsumer<String, String> mock = new MockConsumer<>("earliest");
        TopicPartition tp = new TopicPartition("payments", 0);
        mock.assign(List.of(tp));
        mock.updateBeginningOffsets(Map.of(tp, 0L));
        mock.addRecord(new ConsumerRecord<>("payments", 0, 0L, "acct-1", "500"));
        mock.addRecord(new ConsumerRecord<>("payments", 0, 1L, "acct-2", "250"));
        mock.addRecord(new ConsumerRecord<>("payments", 0, 2L, "acct-1", "100"));

        Totals t = new Totals(mock);
        t.pollOnce();
        check(t.totals.get("acct-1") == 600L, "acct-1 adds up to 600");
        check(t.totals.get("acct-2") == 250L, "acct-2 adds up to 250");
        check(mock.committed(Set.of(tp)).get(tp).offset() == 3L, "committed offset 3, after the last record");

        mock.setPollException(new KafkaException("the poll failed"));
        boolean thrown = false;
        try {
            t.pollOnce();
        } catch (KafkaException e) {
            thrown = true;
        }
        check(thrown, "a failed poll reaches the caller");
        check(t.totals.get("acct-1") == 600L, "the totals are unchanged after it");

        System.exit(failed == 0 ? 0 : 1);
    }
}
EOF
```

- **`Totals`** polls once, adds every amount to its account's total with `Map.merge`, and commits. It takes the `Consumer` interface.
- **`new MockConsumer<>("earliest")`**: the argument is the `auto.offset.reset` strategy as a string; the constructor that took an `OffsetResetStrategy` enum is deprecated since 4.0.
- **`assign(List.of(tp))`** gives the mock its partition, as a consumer that assigns partitions itself would. **`updateBeginningOffsets`** says where partition 0 begins. It is required: with no committed offset, the first `poll()` resets to the beginning, and without a beginning offset it fails with "MockConsumer didn't have beginning offset specified, but tried to seek to beginning" ([MockConsumer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/MockConsumer.java)).
- **`addRecord(new ConsumerRecord<>(topic, partition, offset, key, value))`** queues a record for the next `poll()`. The offsets are the test's to choose; here 0, 1, 2.
- **`committed(Set.of(tp))`** returns what was committed for the partition: offset 3, the position after the last record read, which is what a consumer commits ([[consumer-groups]]). A test like this is how you catch a consumer that commits before it processes, or commits the wrong offset.
- **`setPollException(e)`** makes the next `poll()` throw `e`. The check is that the error reaches the caller and nothing was half-applied.

A consumer that subscribes instead of assigning needs one more step: after `subscribe(...)`, the test calls **`rebalance(List.of(tp))`** to hand it its partitions, since there is no group coordinator to do it (it also runs the rebalance listener's `onPartitionsRevoked` and `onPartitionsAssigned`), and `schedulePollTask(runnable)` runs code inside a later `poll()`, for example to add records or to trigger a rebalance mid-stream.

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/unit/out ~/lab/unit/TotalsTest.java && java -cp "/opt/kafka/libs/*:$HOME/lab/unit/out" TotalsTest; echo "exit $?"
ok   acct-1 adds up to 600
ok   acct-2 adds up to 250
ok   committed offset 3, after the last record
ok   a failed poll reaches the caller
ok   the totals are unchanged after it
exit 0
```

There is a `MockAdminClient` too, but it is not in the main `kafka-clients` jar, so it is not in `/opt/kafka/libs`. It lives in Kafka's test fixtures, published on Maven Central as a separate jar, `kafka-clients-4.4.0-test-fixtures.jar`, and is not part of Kafka's public API, so it can change between releases.

### What mocks do not test

A mock follows the interface, not the broker. These pass against a mock and still fail on a real cluster:

- the topic does not exist, or has a different partition count;
- the serializer on the other side does not read what this side writes;
- the group's offsets, rebalances and session timeouts, the network, `acks`, retries and idempotence;
- the consumer's configuration: a mock reads no config at all. It takes the `auto.offset.reset` strategy from its constructor, returns every queued record in one `poll()` unless the test calls `setMaxPollRecords(n)`, and ignores every timeout.

That is what the integration tests of the fourth lesson are for.

```mistakes
- **Testing the decision only through a broker.** Slow, and the odd inputs (tombstones, bad JSON) are hard to produce. Put the decision in a function.
- **Creating the client inside the code under test.** A test cannot swap it. Take a `Producer`, a `Consumer` or a send function as an argument.
- **Never seeing a test fail.** Break the code once on purpose; a test that still passes protects nothing.
- **Forgetting `updateBeginningOffsets` on a `MockConsumer`.** The first `poll()` fails, since it has nowhere to start.
- **Treating a green mock test as proof the program works with Kafka.** It proves the logic; the broker's behaviour needs a broker.
```

## Practice

```quiz
id: ut-strip
question: How does Node 24 run `node --test handler.test.mts`?
options:
  - It compiles the file with tsc first, checking the types
  - text: It strips the type annotations and runs the rest as an ES module, without checking types
    correct: true
  - It needs ts-node installed
  - It refuses .mts files
explain: Type stripping removes the types; a type error is not reported. Run tsc separately to check types.
```

```quiz
id: ut-autocomplete
question: A MockProducer is created with autoComplete = false. What happens on send()?
options:
  - The send succeeds at once
  - The send fails at once
  - text: The send waits until the test calls completeNext() or errorNext(), or flush()
    correct: true
  - It connects to localhost:9092
explain: That lets a test check what the code does before and after a send completes, and when it fails.
```

```quiz
id: ut-history
question: Which MockProducer method returns every record the code under test sent?
options:
  - text: "`history()`"
    correct: true
  - "`flushed()`"
  - "`sent()`"
  - "`records()`"
explain: history() returns the ProducerRecords in the order they were sent.
```

```quiz
id: ut-beginning
question: A test assigns a partition to a MockConsumer("earliest"), adds records and calls poll(), which fails saying no beginning offset was specified. What is missing?
options:
  - A call to subscribe()
  - text: "`updateBeginningOffsets(...)` for the partition"
    correct: true
  - A running broker
  - A group id
explain: With no committed offset, the first poll resets to the beginning, which the test must define.
```

```quiz
id: ut-limits
question: Which of these can a MockConsumer test NOT catch?
options:
  - The consumer commits before it processes
  - The consumer adds the wrong amounts
  - text: The topic on the real cluster has a different partition count than the code expects
    correct: true
  - A failed poll is swallowed
explain: The mock has only the partitions the test gives it. Real topics need an integration test.
```

```task
id: ut-node-tests
title: Tests that catch a broken rule
goal: |
  The setup writes `~/lab/unit/route.mts`, which exports `route(value: string): string`: a value that starts with `!` goes to `alerts`, a value equal to `"ping"` goes to `ignore`, and anything else goes to `events`.

  Write `~/lab/unit/route.test.mts` with at least three tests, one for each of the three outcomes, using `node:test` and `node:assert/strict`. They must all pass against `route.mts`, and some must fail against each of the two broken copies the setup left in `~/lab/unit/mutants/` (one sends alerts to `events`, the other forgets the `ping` rule).
folder: /home/learner/lab/unit
setup: |
  rm -rf /home/learner/lab/unit
  mkdir -p /home/learner/lab/unit/mutants
  cat > /home/learner/lab/unit/route.mts <<'EOF'
  // route.mts: which topic a value goes to
  export function route(value: string): string {
    if (value.startsWith('!')) return 'alerts';
    if (value === 'ping') return 'ignore';
    return 'events';
  }
  EOF
  sed "s/return 'alerts'/return 'events'/" /home/learner/lab/unit/route.mts > /home/learner/lab/unit/mutants/no-alerts.mts
  grep -v "'ignore'" /home/learner/lab/unit/route.mts > /home/learner/lab/unit/mutants/no-ping.mts
hints:
  - "`import { test } from 'node:test'; import assert from 'node:assert/strict'; import { route } from './route.mts';`"
  - "`test('alerts', () => { assert.equal(route('!disk full'), 'alerts'); });`, and one each for `ping` and an ordinary value."
  - "Run it with `cd ~/lab/unit && node --test route.test.mts`."
checks:
  - name: the tests pass against route.mts
    run: cd /home/learner/lab/unit && node --test route.test.mts >/dev/null 2>&1; echo $?
    expect: "0"
  - name: there are at least three tests
    run: |
      cd /home/learner/lab/unit && node --test --test-reporter=tap route.test.mts 2>/dev/null | awk '/^# pass / {print ($3 >= 3) ? "ok" : "too few"}'
    expect: ok
  - name: they fail when alerts go to events
    run: d=$(mktemp -d) && cp /home/learner/lab/unit/route.test.mts "$d/" && cp /home/learner/lab/unit/mutants/no-alerts.mts "$d/route.mts" && cd "$d" && node --test route.test.mts >/dev/null 2>&1; echo $?
    expect: "1"
  - name: they fail when the ping rule is gone
    run: d=$(mktemp -d) && cp /home/learner/lab/unit/route.test.mts "$d/" && cp /home/learner/lab/unit/mutants/no-ping.mts "$d/route.mts" && cd "$d" && node --test route.test.mts >/dev/null 2>&1; echo $?
    expect: "1"
solution: |
  cat > ~/lab/unit/route.test.mts <<'EOF'
  import { test } from 'node:test';
  import assert from 'node:assert/strict';
  import { route } from './route.mts';

  test('a value starting with ! is an alert', () => {
    assert.equal(route('!disk full'), 'alerts');
  });

  test('ping is ignored', () => {
    assert.equal(route('ping'), 'ignore');
  });

  test('anything else is an event', () => {
    assert.equal(route('order placed'), 'events');
  });
  EOF
  cd ~/lab/unit && node --test route.test.mts
  cd
```

```task
id: ut-mock-producer
title: A MockProducer test of your own
goal: |
  The setup writes `~/lab/unit/Router.java`, a class with a constructor `Router(Producer<String, String> producer)` and a method `route(String key, String value)` that sends the record to the topic `alerts` when the value starts with `!`, and to `events` otherwise, with the key unchanged.

  Write `~/lab/unit/RouterTest.java`, a public class `RouterTest` whose `main` uses a `MockProducer` to check that `!disk full` goes to `alerts` and `order placed` goes to `events`, both with their keys, and exits with status 0 when every check passes and 1 otherwise. Compile both files into `~/lab/unit/out` and run it.
folder: /home/learner/lab/unit
setup: |
  rm -rf /home/learner/lab/unit
  mkdir -p /home/learner/lab/unit/mutants
  cat > /home/learner/lab/unit/Router.java <<'EOF'
  import org.apache.kafka.clients.producer.Producer;
  import org.apache.kafka.clients.producer.ProducerRecord;

  public class Router {
      private final Producer<String, String> producer;

      public Router(Producer<String, String> producer) {
          this.producer = producer;
      }

      public void route(String key, String value) {
          String topic = value.startsWith("!") ? "alerts" : "events";
          producer.send(new ProducerRecord<>(topic, key, value));
      }
  }
  EOF
  sed 's/? "alerts" : "events"/? "events" : "events"/' /home/learner/lab/unit/Router.java > /home/learner/lab/unit/mutants/Router.java
hints:
  - "`MockProducer<String, String> mock = new MockProducer<>(true, null, new StringSerializer(), new StringSerializer());`, then `new Router(mock).route(\"k1\", \"!disk full\")`."
  - "`mock.history().get(0).topic()` and `.key()`; end with `System.exit(failed == 0 ? 0 : 1)`."
  - "`javac -cp '/opt/kafka/libs/*' -d ~/lab/unit/out ~/lab/unit/Router.java ~/lab/unit/RouterTest.java`"
checks:
  - name: RouterTest passes against Router
    run: d=$(mktemp -d) && cd /home/learner/lab/unit && javac -cp '/opt/kafka/libs/*' -d "$d" Router.java RouterTest.java 2>/dev/null && java -cp "/opt/kafka/libs/*:$d" RouterTest >/dev/null 2>&1; echo $?
    expect: "0"
  - name: it fails against a Router that sends everything to events
    run: d=$(mktemp -d) && cp /home/learner/lab/unit/RouterTest.java /home/learner/lab/unit/mutants/Router.java "$d/" && cd "$d" && javac -cp '/opt/kafka/libs/*' -d out Router.java RouterTest.java 2>/dev/null && java -cp "/opt/kafka/libs/*:$d/out" RouterTest >/dev/null 2>&1; echo $?
    expect: "1"
  - name: it uses MockProducer
    run: |
      grep -c 'MockProducer' /home/learner/lab/unit/RouterTest.java | awk '{print ($1 > 0) ? "yes" : "no"}'
    expect: "yes"
  - name: the classes were compiled into ~/lab/unit/out
    run: ls /home/learner/lab/unit/out/RouterTest.class /home/learner/lab/unit/out/Router.class >/dev/null 2>&1 && echo yes
    expect: "yes"
solution: |
  cat > ~/lab/unit/RouterTest.java <<'EOF'
  import org.apache.kafka.clients.producer.MockProducer;
  import org.apache.kafka.clients.producer.ProducerRecord;
  import org.apache.kafka.common.serialization.StringSerializer;

  import java.util.List;

  public class RouterTest {
      static int failed = 0;

      static void check(boolean ok, String name) {
          System.out.println((ok ? "ok   " : "FAIL ") + name);
          if (!ok) failed++;
      }

      public static void main(String[] args) {
          MockProducer<String, String> mock = new MockProducer<>(true, null, new StringSerializer(), new StringSerializer());
          Router router = new Router(mock);
          router.route("k1", "!disk full");
          router.route("k2", "order placed");
          List<ProducerRecord<String, String>> sent = mock.history();
          check(sent.size() == 2, "two records");
          check(sent.get(0).topic().equals("alerts"), "an alert goes to alerts");
          check(sent.get(0).key().equals("k1"), "with its key");
          check(sent.get(1).topic().equals("events"), "anything else goes to events");
          check(sent.get(1).key().equals("k2"), "with its key");
          System.exit(failed == 0 ? 0 : 1);
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/unit/out ~/lab/unit/Router.java ~/lab/unit/RouterTest.java
  java -cp "/opt/kafka/libs/*:$HOME/lab/unit/out" RouterTest
```
