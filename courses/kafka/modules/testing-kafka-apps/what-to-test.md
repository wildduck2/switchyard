---
id: what-to-test
title: What to test in a Kafka application
summary: "A Kafka application is several things that fail in different ways: your own logic, the bytes it writes and reads, its conversation with a real broker, the agreement with other teams about a topic's format, and its behaviour under load and failure. Sort tests into those layers, see why tests against a broker turn flaky (a consumer that starts too late, a fixed sleep, a topic left over from the last run), and write a first broker test as a shell script that uses a unique topic, a hard deadline and its own cleanup."
minutes: 30
objectives:
  - Sort the tests of a Kafka application into unit, serialization, integration, contract and system tests, and say what each one can catch
  - Explain three sources of flakiness in broker tests (start position, fixed waits, shared names) and the fix for each
  - Give every test its own topic and group, and delete them when the test ends, even when it fails
  - Write a broker test as a script that exits 0 or 1, with a deadline on every read
sources:
  - title: "Kafka Streams: testing a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/testing/
  - title: "Consumer configs: auto.offset.reset"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Basic Kafka operations: adding and removing topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Broker configs: auto.create.topics.enable, delete.topic.enable"
    url: https://kafka.apache.org/44/configuration/broker-configs/
resources:
  - title: "Testcontainers: Kafka module (Java)"
    url: https://java.testcontainers.org/modules/kafka/
    kind: docs
    note: The usual way Java projects start a throwaway broker for a test; the fourth lesson explains it.
  - title: "bash(1): the trap builtin"
    url: https://man7.org/linux/man-pages/man1/bash.1.html
    kind: reference
    note: How a script runs its cleanup on every exit, the tool this lesson's test script leans on.
---

## Five things that can be wrong

Modules [[node-clients]] and [[other-clients]] wrote programs that produce and consume. Before testing one, ask what could be wrong with it, because each kind of fault needs a different kind of test:

| Layer | What it checks | Needs a broker? | Example fault it catches |
| --- | --- | --- | --- |
| **Unit** | your own logic: parsing, validation, routing, the decision to retry or dead-letter | no | an order with a negative amount is accepted |
| **Serialization** | that the bytes you write are the bytes the other side expects | no | a field renamed in the code but not in the schema |
| **Integration** | the program against a real broker: topics, keys, partitions, offsets, commits | yes, one node | the consumer commits before it processes, or reads from the wrong position |
| **Contract** | that producer and consumer teams agree on a topic's format over time | a schema registry, or a shared schema file | a producer drops a field that a consumer still reads ([[serialization-and-schemas]]) |
| **System** | the whole pipeline under load and failure: no loss, no duplicates, latency | a cluster | a broker restart loses acknowledged records |

A healthy project has many fast tests at the top of the table and a few slow ones at the bottom. A unit test runs in milliseconds and never fails for a reason outside the code. A system test takes minutes, needs a cluster, and is the only one that can show that `acks`, `min.insync.replicas` and the consumer's commit order really hold together. The rest of this module goes down the table: unit tests without a broker (the second lesson), Streams topologies without a broker (the third), integration tests against a real node (the fourth), system checks with Kafka's own tools (the fifth) and failure tests on a three-node cluster (the last).

The way to make the top of the table large is to keep the Kafka client at the edge of the program. A handler that takes a record's key and value and returns what to do with it (write this, skip that, send this to the dead-letter topic) can be tested with plain values. The code that calls `consumer.run()` and `producer.send()` around it stays thin, and is what the integration tests cover.

## Why broker tests turn flaky

A test that talks to a broker deals with time, and with state that outlives the test. Three mistakes cause most flaky Kafka tests. All three are easy to see on the lab's node.

### The consumer starts too late

A new consumer group with no committed offset starts where `auto.offset.reset` says: `latest` by default, "automatically reset the offset to the latest offset" ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)). A test that produces first and then starts a consumer in a new group reads nothing:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic flaky-demo --partitions 1
Created topic flaky-demo.

$ printf 'a\nb\nc\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic flaky-demo

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic flaky-demo --group flaky-1 --timeout-ms 5000 2>&1 | tail -1
Processed a total of 0 messages
```

- **`--group flaky-1`** is a new group, so the consumer has no committed offset and starts at the end of the partition, after `c`.
- **`--timeout-ms 5000`** stops it after 5 seconds without a record. The console consumer then logs an `ERROR ... TimeoutException` and the line `Processed a total of 0 messages`; `tail -1` keeps the last line. Without the timeout this command would wait forever, and so would a test.

A test written this way sometimes passes: when the consumer happens to join before the producer writes, it sees the records. That is the definition of flaky. Two fixes, each deterministic:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic flaky-demo --group flaky-2 --from-beginning --max-messages 3 --timeout-ms 15000 2>/dev/null
a
b
c
```

- **Start at the beginning** of a topic the test owns: `--from-beginning` here, `auto.offset.reset=earliest` or `fromBeginning: true` in a client. Since the topic is the test's own, the beginning is the start of the test's data.
- Or **start the consumer first and wait until it has its partitions**, then produce. That is slower and needs a signal that the assignment happened, so tests prefer the first fix.
- **`--max-messages 3`** ends the read as soon as the three expected records are in, so a passing test is fast; `--timeout-ms` still bounds a failing one.

### A fixed sleep

The other common answer to timing is `sleep 5` before reading. It is a bet on the machine's speed: too short on a loaded CI runner, which makes the test fail, and too long everywhere else, which makes the suite slow. Wait for the state you need instead, with a deadline:

```console runnable
$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic flaky-demo 2>/dev/null | cut -d: -f3)" = 3 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; echo "waited $i s"
waited 0 s
```

- **`kafka-get-offsets.sh`** prints `topic:partition:offset`, here `flaky-demo:0:3`, the end offset; `cut -d: -f3` keeps the `3`.
- The loop checks once a second and gives up after 30 tries, so it is fast when the state is already there and bounded when it never comes. The test then checks again and fails with a message, rather than hang.

In a program the same idea is a promise that resolves on the condition and a timer that rejects it: the fourth lesson writes one.

### A name shared between runs

Two runs of a test that both use the topic `orders` see each other's records: the second run reads the first run's three records plus its own three, and an assertion on "three records" fails. The same happens to two tests running at once, and to a consumer group whose committed offsets survive from the last run. The fix is a **unique name per test run**, and **cleanup** when it ends:

```console runnable
$ t="test-orders-$(date +%s)-$$"; echo "$t"
test-orders-1794710824-12135
```

- **`$(date +%s)`** is the time in seconds, **`$$`** the shell's process id. Together they differ between runs and between two scripts started in the same second. A program uses a random UUID instead.
- A **prefix** (`test-`) marks every topic a test created, so leftovers are easy to find and delete.

Deleting is not optional. The node keeps every topic until it is deleted, and a CI broker that lives across runs fills up with test topics. `delete.topic.enable` is `true` by default ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)), so a test may delete what it created. A topic name may hold letters, digits, `.`, `_` and `-`, up to 249 characters, so a UUID fits.

One more thing to know: `auto.create.topics.enable` is also `true` by default, so a producer that writes to a mistyped topic creates it with the broker's defaults instead of failing. A test that creates its topic explicitly, with the partition count the code expects, does not depend on that.

## A test as a script

Put the three fixes together. A test is anything that exits 0 when it passes and non-zero when it fails; CI runners, `make` and the shell's `&&` all read that exit status. The script below creates a unique topic, produces three records, reads them back with a deadline, compares, and deletes the topic whatever happened:

```sh runnable
mkdir -p ~/lab/testing
cat > ~/lab/testing/roundtrip.sh <<'EOF'
#!/bin/bash
# roundtrip.sh: three records in, the same three out, on a topic of the test's own
B=${B:-localhost:9092}
t="test-roundtrip-$(date +%s)-$$"
cleanup() { kafka-topics.sh --bootstrap-server "$B" --delete --if-exists --topic "$t" >/dev/null 2>&1; }
trap cleanup EXIT

kafka-topics.sh --bootstrap-server "$B" --create --topic "$t" --partitions 1 >/dev/null || exit 1
printf 'one\ntwo\nthree\n' | kafka-console-producer.sh --bootstrap-server "$B" --topic "$t" || exit 1
got=$(kafka-console-consumer.sh --bootstrap-server "$B" --topic "$t" --from-beginning --max-messages 3 --timeout-ms 20000 2>/dev/null)

if [ "$got" = "$(printf 'one\ntwo\nthree')" ]; then
  echo "PASS roundtrip"
else
  echo "FAIL roundtrip: got [$got]"
  exit 1
fi
EOF
chmod +x ~/lab/testing/roundtrip.sh
```

Line by line:

- **`B=${B:-localhost:9092}`**: the broker, `localhost:9092` unless the caller sets `B`. Running `B=localhost:9392 ~/lab/testing/roundtrip.sh` points the same test at another cluster without editing it, and sets `B` for that one command only.
- **`t=...`**: the unique topic name.
- **`cleanup()` and `trap cleanup EXIT`**: `trap` runs `cleanup` when the script exits for any reason: the end of the script, an `exit 1`, or Ctrl-C. So the topic is deleted after a failure too. `--if-exists` keeps the delete quiet when the create never happened.
- **`|| exit 1`** after the create and the produce: if the setup fails, the test fails at once instead of going on to a confusing assertion.
- **The read** starts at the beginning, stops after 3 records, and gives up after 20 seconds. `2>/dev/null` drops the consumer's log lines, including the KIP-848 notice every console consumer prints (the console consumer still uses the classic group protocol, [[rebalancing]]), so `got` holds only the values.
- **The assertion** compares the whole output with the expected three lines and prints `PASS` or `FAIL` with what came back, which is what you want to read in a CI log. `exit 1` marks the failure.

Run it, then check it left nothing behind:

```console runnable
$ ~/lab/testing/roundtrip.sh; echo "exit $?"
PASS roundtrip
exit 0

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -c '^test-'
0
```

`echo "exit $?"` prints the script's exit status; 0 is a pass. No topic starting with `test-` is left. The console consumer, given no `--group`, joined a group of its own with a random name, `console-consumer-` and a number. A program's test names its group, so it makes that name unique too and deletes the group at the end, as the fourth lesson's test does.

```mistakes
- **Producing first, then reading from a new group at `latest`.** The consumer starts after the records and reads nothing. Read from the beginning of a topic the test owns.
- **A fixed `sleep` before the assertion.** It is too short on a slow machine and too long on a fast one. Wait for the state, with a bound.
- **Reading without a deadline.** A missing record makes the test hang instead of fail. Every read has a timeout.
- **One topic name for every run.** Records from the last run, or from a test running beside it, end up in this run's assertion. Use a unique name.
- **Cleanup only on success.** A failing test then leaves its topic behind. Clean up in a `trap`, an `after` hook or a `finally`.
- **Relying on auto-created topics.** They get the broker's default partition count, not the one the code expects.
```

## Practice

```quiz
id: wt-layer
question: A consumer's handler should send a record to the dead-letter topic when its value is not valid JSON. Which test checks that decision most cheaply?
options:
  - text: A unit test that calls the handler with a bad value and checks what it returns
    correct: true
  - An integration test against a real broker
  - A system test on a three-node cluster
  - A contract test in the schema registry
explain: The decision is the program's own logic. Keep it in a function that needs no broker, and test it with plain values.
```

```quiz
id: wt-latest
question: A test produces three records to a topic, then starts a consumer in a brand-new group with the default settings. It reads nothing. Why?
options:
  - The producer did not flush
  - text: A new group with no committed offset starts at `latest` by default, after the records
    correct: true
  - Consumers cannot read records written before they connected
  - The topic needs more partitions
explain: auto.offset.reset defaults to latest. Start from the beginning of a topic the test owns.
```

```quiz
id: wt-sleep
question: What should replace `sleep 5` before an assertion in a broker test?
options:
  - A longer sleep, to be safe
  - text: A loop that checks for the state the test needs, with a bound, then fails with a message if the state never came
    correct: true
  - Retrying the whole test three times
  - Nothing; the sleep is fine
explain: A wait on the condition is fast when the state is there and bounded when it is not.
```

```quiz
id: wt-names
question: Why does each test run use a topic and a group name of its own? Choose all that apply.
options:
  - text: So records left by another run, or by a test running at the same time, cannot reach this run's assertions
    correct: true
  - text: So committed offsets of an old group with the same name do not move the start position
    correct: true
  - Because Kafka refuses to create a topic twice in one hour
  - Because topic names expire
explain: Shared names leak state between runs. Unique names, plus cleanup, keep each run on its own.
```

```quiz
id: wt-trap
question: In the lesson's script, what makes the topic get deleted even when the assertion fails?
options:
  - "`--if-exists` on the delete"
  - text: "`trap cleanup EXIT`, which runs the cleanup whenever the script exits"
    correct: true
  - "`--max-messages 3`"
  - The broker deletes test topics on its own
explain: The trap runs on every exit path, including exit 1 and Ctrl-C.
```

```task
id: wt-keys
title: A test for keys
goal: |
  Write the test script `~/lab/testing/keys.sh` (and make it executable). It must:

  - create a topic of its own with a unique name starting with `test-keys-`, with 1 partition;
  - produce the three keyed records `a:1`, `b:2`, `a:3` (key `a`, value `1`, and so on);
  - read them back from the beginning with the keys printed, stopping after 3 records or 20 seconds;
  - print `PASS keys` and exit 0 if it read exactly `a 1`, `b 2`, `a 3` (key, a space, value, one per line), or print `FAIL keys` and exit 1 otherwise;
  - delete its topic on every exit.

  Run it once.
folder: /home/learner/lab/testing
setup: |
  @include shared/testing.sh
  drop_prefix test-keys-
  mkdir -p /home/learner/lab/testing
  rm -f /home/learner/lab/testing/keys.sh
hints:
  - "Start from `roundtrip.sh`. Keys on the way in: `--reader-property parse.key=true --reader-property key.separator=:`."
  - "Keys on the way out: `--formatter-property print.key=true --formatter-property key.separator=' '`."
  - "Compare with `\"$(printf 'a 1\\nb 2\\na 3')\"`."
checks:
  - name: keys.sh is executable
    run: test -x /home/learner/lab/testing/keys.sh && echo yes
    expect: "yes"
  - name: it passes on the lab's node
    run: cd /home/learner/lab/testing && out=$(./keys.sh 2>/dev/null); rc=$?; echo "$out" | tail -1; echo "exit $rc"
    expect: |
      PASS keys
      exit 0
  - name: it uses a unique test-keys- topic and a trap
    run: f=/home/learner/lab/testing/keys.sh; grep -q 'test-keys-' "$f" && grep -q 'trap ' "$f" && echo ok || echo missing
    expect: ok
  - name: no test-keys- topic is left behind
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -c '^test-keys-'
    expect: "0"
    within: 30
solution: |
  mkdir -p ~/lab/testing
  cat > ~/lab/testing/keys.sh <<'EOF'
  #!/bin/bash
  # keys.sh: keyed records in, the same keys and values out
  B=${B:-localhost:9092}
  t="test-keys-$(date +%s)-$$"
  cleanup() { kafka-topics.sh --bootstrap-server "$B" --delete --if-exists --topic "$t" >/dev/null 2>&1; }
  trap cleanup EXIT

  kafka-topics.sh --bootstrap-server "$B" --create --topic "$t" --partitions 1 >/dev/null || exit 1
  printf 'a:1\nb:2\na:3\n' | kafka-console-producer.sh --bootstrap-server "$B" --topic "$t" --reader-property parse.key=true --reader-property key.separator=: || exit 1
  got=$(kafka-console-consumer.sh --bootstrap-server "$B" --topic "$t" --from-beginning --max-messages 3 --timeout-ms 20000 --formatter-property print.key=true --formatter-property key.separator=' ' 2>/dev/null)

  if [ "$got" = "$(printf 'a 1\nb 2\na 3')" ]; then
    echo "PASS keys"
  else
    echo "FAIL keys: got [$got]"
    exit 1
  fi
  EOF
  chmod +x ~/lab/testing/keys.sh
  ~/lab/testing/keys.sh
```
