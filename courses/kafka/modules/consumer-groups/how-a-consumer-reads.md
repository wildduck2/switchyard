---
id: how-a-consumer-reads
title: How a consumer reads
summary: "A Kafka consumer pulls. It calls poll() in a loop, and under it the client sends fetch requests to each partition's leader, which answer as soon as fetch.min.bytes are ready or fetch.max.wait.ms has passed. poll() hands back at most max.poll.records at a time and must be called again within max.poll.interval.ms. The consumer's position moves with every poll; its committed offset moves only when it commits, and the gap between the two is what a crash reads again."
minutes: 35
objectives:
  - Say why Kafka consumers pull, and what a long poll is
  - Read a Java poll loop and say what each line does
  - Explain `fetch.min.bytes`, `fetch.max.wait.ms`, `max.partition.fetch.bytes`, `fetch.max.bytes` and `max.poll.records`, and see `fetch.min.bytes` and `fetch.max.wait.ms` change how long a read takes
  - Explain `max.poll.interval.ms` and what happens when a loop is too slow
  - Tell a consumer's position from its committed offset, and show the difference with `enable.auto.commit=false`
sources:
  - title: "Design: the consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "KafkaConsumer (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html
  - title: "ConsoleConsumer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumer.java
  - title: "ConsoleConsumerOptions.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumerOptions.java
---

## The consumer pulls

Part 2 followed a record from `send()` to the broker. This part follows it out again. The design page puts the whole consumer in two sentences: "The Kafka consumer works by issuing 'fetch' requests to the brokers leading the partitions it wants to consume. The consumer specifies its offset in the log with each request and receives back a chunk of log beginning from that position."

So the broker never pushes records at a consumer. The consumer asks, saying where it is, and gets what is there. The design page gives two reasons:

- **A slow consumer is not flooded.** In a push system "the consumer tends to be overwhelmed when its rate of consumption falls below the rate of production". With pull, "the consumer simply falls behind and catches up when it can". Falling behind is safe because the records stay in the log ([[the-log-on-disk]]).
- **Batching comes free.** Each fetch returns everything after the consumer's position, up to a size limit, so a busy consumer gets big batches and an idle one gets records as soon as they arrive.

The cost of pull is busy-waiting: a consumer with nothing to read would ask again and again. Kafka avoids it with a **long poll**: a fetch request can wait on the broker "until data arrives (and optionally waiting until a given number of bytes is available to ensure large transfer sizes)". Two settings control that wait, and you will see them at work below.

## The poll loop

A program reads through `KafkaConsumer`. This is the loop from its Javadoc, with the settings this lesson is about added. Read it; [[node-clients]] writes the same loop in TypeScript.

```java
Properties props = new Properties();
props.setProperty("bootstrap.servers", "localhost:9092");
props.setProperty("group.id", "billing");
props.setProperty("key.deserializer", "org.apache.kafka.common.serialization.StringDeserializer");
props.setProperty("value.deserializer", "org.apache.kafka.common.serialization.StringDeserializer");
props.setProperty("fetch.min.bytes", "1");
props.setProperty("fetch.max.wait.ms", "500");
props.setProperty("max.poll.records", "500");

KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props);
consumer.subscribe(List.of("clicks"));
while (running) {
    ConsumerRecords<String, String> records = consumer.poll(Duration.ofMillis(100));
    for (ConsumerRecord<String, String> record : records) {
        handle(record.partition(), record.offset(), record.key(), record.value());
    }
}
consumer.close();
```

Line by line:

- **`bootstrap.servers`**: brokers to ask for the cluster's metadata, as for the producer. The consumer learns from it which broker leads each partition and fetches from those leaders.
- **`group.id`**: the consumer group this consumer belongs to. It is required for `subscribe()` and for committing offsets to Kafka. The next lesson is about groups.
- **`key.deserializer`, `value.deserializer`**: turn the bytes of each key and value back into objects, the mirror of the producer's serializers ([[producer-basics]]). They must match what the producer used.
- **`fetch.min.bytes`, `fetch.max.wait.ms`, `max.poll.records`**: their defaults, written out. Each has a section below.
- **`new KafkaConsumer<>(props)`**: creates the client. It is **not thread safe**, unlike the producer: one consumer belongs to one thread.
- **`subscribe(List.of("clicks"))`**: asks for the topic `clicks` and lets the group decide which of its partitions this consumer reads. Nothing is fetched yet.
- **`poll(Duration.ofMillis(100))`**: the heart of the consumer. It joins the group on the first call, sends heartbeats, fetches, and returns the records it has, waiting up to 100 ms if it has none. "As long as you continue to call poll, the consumer will stay in the group and continue to receive messages from the partitions it was assigned."
- **`for (ConsumerRecord ... : records)`**: each record carries its topic, partition, offset, timestamp, headers, key and value, the same fields the console consumer's formatter printed in [[first-steps]].
- **`consumer.close()`**: leaves the group at once, so its partitions go to other members without waiting for a timeout, and, by default, commits where it got to. A consumer killed without `close()` keeps its partitions until the group notices it is gone.

`kafka-console-consumer.sh` is exactly this loop. Its `--timeout-ms` is how long it lets `poll()` come back empty before it stops, and `--command-property name=value` adds lines to `props`.

## Fetching under poll()

`poll()` does not send one request per call. The client keeps fetch requests going to the partition leaders in the background, keeps what comes back in a buffer, and `poll()` hands records out of that buffer. Five settings shape it:

| Setting | Default | What it does |
| --- | --- | --- |
| `fetch.min.bytes` | 1 | "The minimum amount of data the server should return for a fetch request. If insufficient data is available the request will wait for that much data to accumulate before answering the request." |
| `fetch.max.wait.ms` | 500 | "The maximum amount of time the server will block before answering the fetch request" when `fetch.min.bytes` is not yet there. |
| `max.partition.fetch.bytes` | 1048576 (1 MiB) | "The maximum amount of data per-partition the server will return." |
| `fetch.max.bytes` | 52428800 (50 MiB) | "The maximum amount of data the server should return for a fetch request", across all its partitions. |
| `max.poll.records` | 500 | "The maximum number of records returned in a single call to poll()." |

The first two are the long poll. With the defaults the broker answers as soon as there is 1 byte, or after 500 ms with nothing: low latency, small fetches when traffic is light. Raising `fetch.min.bytes` makes the broker wait for bigger answers, "which can improve server throughput a bit at the cost of some additional latency", exactly the trade `linger.ms` makes on the producer side.

The size limits are soft in one way: a batch larger than them is still returned, so a consumer can never get stuck behind one big record. They are also why a consumer's memory use is bounded: at most about `fetch.max.bytes` per broker in flight.

`max.poll.records` is different from the rest: it "does not impact the underlying fetching behavior. The consumer will cache the records from each fetch request and returns them incrementally from each poll." It only controls how much work each turn of your loop gets.

### The long poll, measured

`fetch.min.bytes` and `fetch.max.wait.ms` are easy to see. Make a topic with four small records in partition 0:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clicks --partitions 3
Created topic clicks.

$ printf 'home\ncart\npay\ndone\n' | kcat -b localhost:9092 -P -t clicks -p 0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clicks
clicks:0:4
clicks:1:0
clicks:2:0
```

Now read them twice, timing each run with `date +%s` (seconds since 1970) before and after. `--partition 0 --offset earliest` reads the partition directly, with no group, so no joining time gets in the way. The second run asks the broker not to answer until it has 1 MiB, or 5 seconds have passed:

```console runnable
$ s=$(date +%s); kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic clicks --partition 0 --offset earliest --max-messages 4 --timeout-ms 10000 2>/dev/null; echo "took $(( $(date +%s) - s ))s"
home
cart
pay
done
took 2s

$ s=$(date +%s); kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic clicks --partition 0 --offset earliest --max-messages 4 --timeout-ms 10000 --command-property fetch.min.bytes=1048576 --command-property fetch.max.wait.ms=5000 2>/dev/null; echo "took $(( $(date +%s) - s ))s"
home
cart
pay
done
took 12s
```


`2>/dev/null` hides what the console consumer writes to standard error. Every console consumer first prints a notice there, `The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out.`: it means the tool still uses the classic group protocol unless you set `group.protocol=consumer`, and [[rebalancing]] compares the two. A run that ends on `--timeout-ms` also logs an `ERROR ... TimeoutException` and `Processed a total of N messages` there; that is how the tool ends a bounded read, not a failure. These two runs end on `--max-messages 4` instead.

The first run's 2 seconds are mostly the JVM starting. The second took 10 seconds longer: two waits of `fetch.max.wait.ms`. Four records are a few dozen bytes, far below 1 MiB, so the broker held the fetch for the full 5 seconds and then answered with what it had. As soon as that answer arrives the client sends its next fetch in the background, which the broker holds for another 5 seconds, and the consumer waits for it to come back before it closes. On a busy topic the 1 MiB would fill quickly and the wait would cost almost nothing. On a quiet one, `fetch.max.wait.ms` is the latency you add. That is the whole tuning question for these two settings.

## Staying in the group: max.poll.interval.ms

`poll()` is also how the consumer proves it is alive and working. Two clocks watch it:

- **Heartbeats**, sent from a background thread every `heartbeat.interval.ms` (3 s). If they stop for `session.timeout.ms` (45 s), the consumer "will be considered dead and its partitions will be reassigned". With the newer consumer protocol the broker sets these instead (`group.consumer.heartbeat.interval.ms` 5 s and `group.consumer.session.timeout.ms` 45 s).
- **`max.poll.interval.ms`** (300000, 5 minutes): "The maximum delay between invocations of poll()". Heartbeats only prove the process is up; a loop stuck on one slow record still heartbeats. If `poll()` is not called again within this time, "the consumer is considered failed and the group will rebalance in order to reassign the partitions to another member", and the consumer leaves on its own.

So the work done between two `poll()` calls, up to `max.poll.records` records, must fit in `max.poll.interval.ms`. When it does not, the Javadoc says you "may see an offset commit failure (as indicated by a CommitFailedException thrown from a call to commitSync())", because "only active members of the group are able to commit offsets". The two fixes are fewer records per poll (`max.poll.records`) or more time (`max.poll.interval.ms`). For work whose time varies a lot, the Javadoc recommends handing records to another thread and pausing the partition, so the loop keeps polling. [[rebalancing]] covers what happens to the partitions when a member leaves.

## Position and committed offset

A consumer tracks two numbers per partition. The Javadoc defines both:

- **The position**: "the offset of the next record that will be given out. It will be one larger than the highest offset the consumer has seen in that partition. It automatically advances every time the consumer receives messages in a call to poll(Duration)." It lives in the consumer's memory.
- **The committed offset**: "the last offset that has been stored securely. Should the process fail and restart, this is the offset that the consumer will recover to." It lives in Kafka, and it moves only when the consumer commits.

Both are "the next offset to read", not the last one read. A consumer that has handled offsets 0 to 3 commits 4.

The gap between the two numbers is what a crash costs: everything after the committed offset is read again by whoever takes the partition over. The design page's point is that this state is tiny, "just one number for each partition", so "the equivalent of message acknowledgements" is very cheap. And since the consumer owns it, it "can deliberately rewind back to an old offset and re-consume data", which this module's last lesson does with a tool.

### Seeing the difference

By default the consumer commits for you (`enable.auto.commit=true`), so position and committed offset stay close. Turn that off and the position still moves, but nothing is stored. A group named `audit`, first with commits off, twice:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic clicks --group audit --from-beginning --command-property enable.auto.commit=false --timeout-ms 10000 2>/dev/null | wc -l
4

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic clicks --group audit --from-beginning --command-property enable.auto.commit=false --timeout-ms 10000 2>/dev/null | wc -l
4
```

Both runs read all four. Each run's position went from 0 to 4 in memory, and each run threw it away on exit, so the next one started again from `--from-beginning` (`auto.offset.reset=earliest`, used because the group has no committed offset). Now with commits on, the default:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic clicks --group audit --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
4

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic clicks --group audit --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
0
```

The first run committed offset 4 for partition 0 when it closed. The second run found that commit and started there, at the end. `kafka-consumer-groups.sh` shows the stored number in its `CURRENT-OFFSET` column:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group audit 2>/dev/null | awk 'NF {print $1, $2, $3, $4, $5, $6}'
GROUP TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
audit clicks 0 4 4 0
audit clicks 1 0 0 0
audit clicks 2 0 0 0
```


`CURRENT-OFFSET` 4 is the committed offset, the next record to read. Partitions 1 and 2 show a committed 0, not `-`: the consumer held all three partitions, and its commit on close stored its position in each, 0 for the two empty ones. `LOG-END-OFFSET` is the offset the next record written will get, and `LAG` the difference. `awk 'NF {...}'` skips the blank line the tool prints first and keeps six columns. The fourth lesson of this module reads every column.

One detail of the console consumer matters for every lesson that follows. It may have fetched more records than `--max-messages` let it print, which moves its position past what it printed. Before closing it seeks back to the first record it did not print, so it commits exactly what it printed ("avoid auto-committing offsets which haven't been consumed", in its source). A program that stops in the middle of a poll's records has to do the same itself.

```mistakes
- **Calling poll() from several threads.** The consumer is not thread safe; give each thread its own.
- **Raising fetch.min.bytes on a quiet topic without watching latency.** The broker waits up to fetch.max.wait.ms for the bytes.
- **Thinking max.poll.records changes what is fetched.** It only limits what one poll() returns from the buffer.
- **Doing slow work between polls.** Past max.poll.interval.ms the consumer leaves the group and its commit fails.
- **Committing the offset of the last record handled.** Commit the next one to read: last handled plus one.
- **Expecting a consumer with enable.auto.commit=false to resume.** Without a commit, a restart starts from auto.offset.reset again.
```

## Practice

```quiz
id: hr-pull
question: Why does a Kafka consumer pull rather than have the broker push records to it?
options:
  - Pushing is not possible over TCP
  - text: A slow consumer just falls behind and catches up, and each fetch can take everything after its position as one batch
    correct: true
  - Pull uses less disk on the broker
  - The broker does not know which records a consumer needs
explain: In a push system the broker sets the rate and can overwhelm a slow consumer.
```

```quiz
id: hr-long-poll
question: A consumer sets fetch.min.bytes=65536 and keeps fetch.max.wait.ms=500. Its topic gets one 100-byte record every few seconds. What happens?
options:
  - Fetches fail until 64 KiB are available
  - text: The broker answers each fetch after about 500 ms with whatever it has
    correct: true
  - The consumer waits until 64 KiB arrive, however long that takes
  - The setting is ignored for small records
explain: fetch.max.wait.ms caps the wait when fetch.min.bytes is not reached.
```

```quiz
id: hr-max-poll-records
question: What does lowering max.poll.records from 500 to 50 change?
options:
  - The size of each fetch request to the broker
  - text: How many records one call to poll() returns; fetching is unchanged
    correct: true
  - How often offsets are committed
  - The number of partitions the consumer is assigned
explain: The consumer buffers what it fetched and hands it out max.poll.records at a time.
```

```quiz
id: hr-interval
question: Each record takes 2 seconds to handle, and max.poll.records is 500. What goes wrong with the defaults?
options:
  - Heartbeats stop and the session times out
  - text: 500 records take over 16 minutes, beyond max.poll.interval.ms (5 minutes), so the consumer leaves the group and its commit fails
    correct: true
  - The broker drops the fetched records
  - Nothing; heartbeats keep it in the group
explain: Heartbeats prove the process is alive; max.poll.interval.ms proves the loop is making progress.
```

```quiz
id: hr-position
question: A consumer has handled offsets 0 to 9 of a partition and committed after offset 5 was handled. It crashes. Where does the next owner of the partition start?
options:
  - At offset 10, the position
  - At offset 5
  - text: At offset 6, the committed offset
    correct: true
  - At offset 0
explain: The committed offset is the next record to read; records 6 to 9 are read a second time.
```

```task
id: hr-no-commit
title: A consumer that never commits
goal: |
  Write a consumer configuration file `~/lab/consumer-groups/audit.properties` with four settings, one per line: `group.id=auditors`, `enable.auto.commit=false`, `auto.offset.reset=earliest` and `client.id=auditor`. Then read the topic `ledger` with `kafka-console-consumer.sh --command-config` and that file, printing only the values to `~/lab/consumer-groups/ledger.txt`, with a bound so it stops by itself.
setup: |
  mkdir -p /home/learner/lab/consumer-groups
  rm -f /home/learner/lab/consumer-groups/audit.properties /home/learner/lab/consumer-groups/ledger.txt
  @include shared/reset.sh
  stop_consumers
  drop_group auditors
  fresh_topic ledger 2
  printf 'l1\nl2\nl3\n' | kcat -b localhost:9092 -P -t ledger -p 0
  printf 'l4\nl5\n' | kcat -b localhost:9092 -P -t ledger -p 1
hints:
  - "`printf 'group.id=auditors\\nenable.auto.commit=false\\n...' > ~/lab/consumer-groups/audit.properties`"
  - "`--command-config ~/lab/consumer-groups/audit.properties --timeout-ms 10000`; the group comes from the file, so no `--group`."
checks:
  - name: audit.properties has the four settings
    run: grep -cxE 'group\.id=auditors|enable\.auto\.commit=false|auto\.offset\.reset=earliest|client\.id=auditor' /home/learner/lab/consumer-groups/audit.properties
    expect: "4"
  - name: ledger.txt holds the five values
    run: sort /home/learner/lab/consumer-groups/ledger.txt
    expect: |
      l1
      l2
      l3
      l4
      l5
  - name: the group committed nothing, so the same file reads all five again
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic ledger --command-config /home/learner/lab/consumer-groups/audit.properties --timeout-ms 8000 2>/dev/null | wc -l
    expect: "5"
solution: |
  printf 'group.id=auditors\nenable.auto.commit=false\nauto.offset.reset=earliest\nclient.id=auditor\n' > ~/lab/consumer-groups/audit.properties
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --command-config ~/lab/consumer-groups/audit.properties --timeout-ms 10000 2>/dev/null > ~/lab/consumer-groups/ledger.txt
```
