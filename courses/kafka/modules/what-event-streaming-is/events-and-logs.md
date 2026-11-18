---
id: events-and-logs
title: Events, streams and the log
summary: "An event is a record that something happened. A stream is those records in order, and a log is the data structure that keeps them: append-only, ordered, each record numbered by its offset. Read the idea in Jay Kreps' essay \"The Log\", then write three events to a Kafka topic and read them back with their offsets."
minutes: 30
objectives:
  - "Say what an event is and name its four parts in Kafka: key, value, timestamp and headers"
  - Describe a log as an append-only, totally ordered sequence of records, each with an offset
  - Explain why a log is a good way to move data between systems, with the tables-and-events duality from Kreps' essay
  - Name Kafka's three capabilities from its own documentation
  - Write keyed events to a topic and read them back with their offsets, keys and timestamps
sources:
  - title: "Apache Kafka 4.4: Introduction"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Apache Kafka 4.4: Quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "The Log: What every software engineer should know about real-time data's unifying abstraction (Jay Kreps, 2013)"
    url: https://engineering.linkedin.com/distributed-systems/log-what-every-software-engineer-should-know-about-real-time-datas-unifying
resources:
  - title: "I Heart Logs (Jay Kreps, O'Reilly, 2014)"
    url: https://www.oreilly.com/library/view/i-heart-logs/9781491909379/
    kind: book
    note: "The essay grown into a short book: logs in databases, in distributed systems and in data integration."
---

## Something happened

An **event** is a record that something happened: a user viewed a page, a payment was taken, a sensor read 21.5 degrees, a row in a database changed. It describes the past, so it is a fact, and facts do not change. If the payment is later refunded, that is a new event, not an edit to the old one.

Kafka's documentation puts it this way: an event "records the fact that something happened". In Kafka an event (the docs also say **record** or **message**, and mean the same thing) has four parts ([Introduction](https://kafka.apache.org/44/getting-started/introduction/)):

- **Key**: an optional identifier the event is about, such as a user id or an order id. Events with the same key are kept in order relative to each other, which the partitions module takes apart.
- **Value**: the event itself, as bytes. Kafka never looks inside; the producer and consumer agree on the format (plain text here, JSON, Avro or Protobuf later in the course).
- **Timestamp**: when it happened, or when Kafka received it.
- **Headers**: optional key-value metadata, such as a trace id or the name of the schema the value uses.

An **event stream** is many events in the order they happened, arriving without end. **Event streaming** is the practice the documentation describes: capture events from wherever they happen as they happen, store them durably, process them now or later, and route them to the systems that need them.

## The log

The data structure behind a stream is a **log**. Not a text file of error messages, but the older, simpler idea Jay Kreps described in his 2013 essay "The Log": "an append-only, totally-ordered sequence of records ordered by time" ([The Log](https://engineering.linkedin.com/distributed-systems/log-what-every-software-engineer-should-know-about-real-time-datas-unifying)).

```
 offset:   0        1        2        3        4
        +--------+--------+--------+--------+--------+
        | u1     | u2     | u1     | u3     | u2     |  <- new records are appended here
        | home   | pricing| signup | home   | docs   |
        +--------+--------+--------+--------+--------+
          oldest                              newest
```

Three properties define it:

- **Append-only.** New records go on the end. Nothing is inserted in the middle and nothing is edited in place.
- **Totally ordered.** Every record has a position, and every reader sees the records in the same order.
- **Numbered.** Each record gets "a unique sequential log entry number", which Kafka calls the **offset**. The offset is the record's address: offset 2 is always the same record.

Reading a log does not change it. A reader is just a position, an offset it will read next, and any number of readers can each be at their own position in the same log. That one property is what separates a log from a queue, and the next lesson is about it.

## Why a log

Kreps wrote the essay while building Kafka at LinkedIn, and argued that the log is the right abstraction for moving data between systems. Two of his ideas run through this whole course.

**Replaying a log rebuilds state.** He calls it the state machine replication principle: "If two identical, deterministic processes begin in the same state and get the same inputs in the same order", they produce the same output and end in the same state. A database replica works this way, reading the primary's log; so does a Kafka consumer that rebuilds a cache by reading a topic from the start.

**Tables and events are dual.** A table holds the current value of each thing; a log holds every change that led there. "Tables support data at rest and logs capture change." Replay the log and you get the table; record every change to the table and you get the log. The compaction module shows Kafka keeping a topic as exactly such a changelog, and Kafka Streams turns topics into tables and back.

Kreps also explained the name: he preferred "log" to "messaging system" or "pub sub" because it is "a lot more specific about semantics". A messaging system can mean many things. A log says exactly what you get: ordered records, kept, read by position.

## What Kafka is

The Kafka documentation describes Kafka as an event streaming platform with three key capabilities ([Introduction](https://kafka.apache.org/44/getting-started/introduction/)):

1. To **publish** (write) and **subscribe to** (read) streams of events, including continuous import and export of data from other systems.
2. To **store** streams of events durably and reliably for as long as you want.
3. To **process** streams of events as they occur or afterwards.

The pieces have names you will use from now on:

- A **broker** is a Kafka server that stores events. Several brokers form a **cluster**.
- A **producer** is a client that writes events. A **consumer** is a client that reads them. They never wait for each other: a producer writes whether or not anyone reads.
- A **topic** is a named stream, such as `page-views` or `payments`. A topic can have many producers and many consumers, and "events are not deleted after consumption".
- A topic is split into **partitions**, and each partition is one log with its own offsets. The topics in this module have one partition each, so each topic is exactly one log.
- **Retention** is how long a topic keeps events, set per topic. When it runs out, the oldest events are discarded, whether or not anyone read them.

## A log you can see

The sandbox runs one Kafka 4.4 node on `localhost:9092`, holding both roles: a **broker** that stores data and a **controller** that manages the cluster. Kafka's command-line tools are on your `PATH`. Create a topic with one partition:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic page-views --partitions 1
Created topic page-views.
```

- **`kafka-topics.sh`** creates, lists, describes and deletes topics. Every Kafka tool is a `.sh` script in `/opt/kafka/bin` that starts a small Java program, which is why each takes a second or two.
- **`--bootstrap-server localhost:9092`** is the broker to connect to first. A client asks this one broker for the layout of the whole cluster and then talks to whichever brokers it needs; every tool takes this flag.
- **`--create --topic page-views`** names the action and the topic.
- **`--partitions 1`** makes it a single log, so every event lands in the same ordered sequence.

Now write three events. The console producer reads lines from standard input and sends each as one event; a pipe gives it the lines and it exits when the input ends:

```console runnable
$ printf 'u1:home\nu2:pricing\nu1:signup\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic page-views --reader-property parse.key=true --reader-property key.separator=:
```

- **`kafka-console-producer.sh`** turns each input line into an event and sends it to `--topic`.
- **`--reader-property parse.key=true`** tells the line reader that each line holds a key as well as a value. Without it, the whole line is the value and the key is empty.
- **`--reader-property key.separator=:`** says the key ends at the first `:`. So `u1:home` is key `u1`, value `home`.

It prints nothing when every send succeeds. Typed at a terminal it would show a `>` prompt for each line; with a pipe on its input it shows none. Read the topic back, from the start:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic page-views --from-beginning --max-messages 3 --timeout-ms 10000 --formatter-property print.offset=true --formatter-property print.key=true --formatter-property print.timestamp=true
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
CreateTime:1794667325225	Offset:0	u1	home
CreateTime:1794667325233	Offset:1	u2	pricing
CreateTime:1794667325234	Offset:2	u1	signup
Processed a total of 3 messages
```

- **`kafka-console-consumer.sh`** reads events from a topic and prints them, one per line.
- **`--from-beginning`** starts at the oldest event still kept. Without it, a new consumer starts at the end and waits only for events written after it started.
- **`--max-messages 3`** stops after three events. Without it the consumer waits for more forever, as a consumer of a stream should; in this course every console consumer has a limit, so it always returns.
- **`--formatter-property print.offset=true`**, **`print.key=true`** and **`print.timestamp=true`** ask the formatter to print each event's timestamp, offset and key before the value, in that order, separated by tabs. By default it prints only the value.

The first line is not an event. It is a notice the console consumer prints on standard error: the tool joins a consumer group with Kafka's classic group protocol unless told otherwise, and points at the newer consumer protocol of KIP-848. It is a notice, not an error, and every console consumer in the course prints it; [[rebalancing]] explains both protocols.

Each line after it is one event:

- **`CreateTime:1794667325225`** is the timestamp, in milliseconds since 1970; yours will differ. `CreateTime` means the producer set it when it created the event; a topic can instead be told to stamp the time the broker received it, `LogAppendTime`.
- **`Offset:0`**, `1`, `2` are the positions in the log, in the order the events were written.
- **`u1`** is the key and **`home`** the value.
- **`Processed a total of 3 messages`** is the consumer's own summary as it exits, printed on standard error, so it never ends up in a file you redirect standard output to.

Run the same command again and you get the same three events at the same offsets. Reading did not remove anything. One more tool shows where the log starts and ends:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic page-views --time -2
page-views:0:0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic page-views --time -1
page-views:0:3
```

- **`kafka-get-offsets.sh`** prints one offset per partition, as `topic:partition:offset`.
- **`--time -2`** asks for the **earliest** offset still kept: 0, the first event.
- **`--time -1`** asks for the **latest**, the **log end offset**: 3, the offset the next event will get. It is one past the last event, so it is also the count of events written to an empty partition.

Two reads later, the log still starts at 0. Events leave a Kafka topic only when retention removes them, never because someone read them.

```mistakes
- **Thinking of an event as a command.** An event says what happened ("payment taken"), not what to do ("take payment"). Commands fit queues; facts fit logs.
- **Editing an event to correct it.** Events are immutable. Write a new event that corrects the old one.
- **Reading the log end offset as the last event's offset.** It is the offset the next event will get, one past the last.
- **Running a console consumer without a limit in a script.** It waits for new events forever. Give it `--max-messages` or `--timeout-ms`.
```

## Practice

```quiz
id: el-event
question: Which of these is an event in the sense this course uses?
options:
  - "\"Send the welcome email to user 42\""
  - text: "\"User 42 signed up at 10:02\""
    correct: true
    why: It records a fact about the past.
  - "\"The current number of users is 1,000\""
  - "\"Delete user 42\""
explain: An event says that something happened. The other three are a command, a current state and another command.
```

```quiz
id: el-parts
question: Which are parts of a Kafka event?
options:
  - text: A key
    correct: true
  - text: A value
    correct: true
  - text: A timestamp
    correct: true
  - text: Headers
    correct: true
  - A delete-after-read flag
explain: Key, value, timestamp and optional headers. Kafka has no per-event delete-after-read; retention decides when events go.
```

```quiz
id: el-log
question: What is a log, in Kreps' sense?
options:
  - A text file of error messages
  - text: An append-only, totally ordered sequence of records, each with a sequential number
    correct: true
  - A queue that deletes each record when it is read
  - A table that holds the latest value of each key
explain: Appends at the end, one order for every reader, and an offset for each record.
```

```quiz
id: el-duality
question: What does "tables and events are dual" mean?
options:
  - Every table must have a topic
  - text: Replaying a log of changes gives you the table, and recording every change to a table gives you the log
    correct: true
  - Tables are faster than logs
  - Events can be stored only in tables
explain: '"Tables support data at rest and logs capture change."'
```

```quiz
id: el-end-offset
question: A one-partition topic was empty and has had 5 events written to it. What does `kafka-get-offsets.sh --time -1` print for it?
options:
  - "`topic:0:4`"
  - text: "`topic:0:5`"
    correct: true
  - "`topic:0:0`"
  - "`topic:0:-1`"
explain: The log end offset is the offset the next event gets, one past the last event at offset 4.
```

```task
id: el-signups
title: Write and read a log
goal: |
  Create the topic `signups` with one partition, and write three events to it, in this order, each with a key: `u7` with the value `basic`, `u8` with the value `pro`, and `u7` with the value `pro`. Then read the topic from the beginning with the offsets shown, and save that output (standard output only) to `/home/learner/lab/events/signups.txt`.
setup: |
  @include shared/reset.sh
  reset_topic signups
  mkdir -p /home/learner/lab/events
  rm -f /home/learner/lab/events/signups.txt
folder: /home/learner/lab/events
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic signups --partitions 1`"
  - "Pipe `printf 'u7:basic\\nu8:pro\\nu7:pro\\n'` into the console producer with `--reader-property parse.key=true --reader-property key.separator=:`."
  - "Read with `--from-beginning --max-messages 3 --formatter-property print.offset=true` and redirect with `>`."
checks:
  - name: signups has one partition and three events
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic signups --time -1 2>/dev/null
    expect: "signups:0:3"
  - name: the events are u7 basic, u8 pro, u7 pro, in that order
    run: /opt/kafka/bin/kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic signups --from-beginning --max-messages 3 --timeout-ms 8000 --formatter-property print.key=true --formatter-property key.separator=':' 2>/dev/null
    expect: |
      u7:basic
      u8:pro
      u7:pro
  - name: signups.txt shows the offsets 0, 1 and 2
    run: grep -o 'Offset:[0-9]*' /home/learner/lab/events/signups.txt
    expect: |
      Offset:0
      Offset:1
      Offset:2
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic signups --partitions 1
  printf 'u7:basic\nu8:pro\nu7:pro\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic signups --reader-property parse.key=true --reader-property key.separator=:
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic signups --from-beginning --max-messages 3 --timeout-ms 10000 --formatter-property print.offset=true --formatter-property print.key=true > ~/lab/events/signups.txt
```
