---
id: librdkafka-and-kcat
title: librdkafka and kcat
summary: "Most clients outside the JVM are built on librdkafka, a C library with its own configuration names and defaults. Read its settings with kcat -X list and -X dump, map them to the Java names, match the Java partitioner with partitioner=murmur2_random, see delivery reports, know what statistics.interval.ms emits, and use kcat as a librdkafka front end with a config file and a group."
minutes: 35
objectives:
  - Say what librdkafka is and name the clients built on it
  - Read librdkafka's settings and defaults with `kcat -X list` and the resolved configuration with `kcat -X dump`
  - Map librdkafka names to Java names, and know the defaults that differ
  - Match the Java client's key placement with `partitioner=murmur2_random`
  - Explain delivery reports and `statistics.interval.ms`, and see kcat's delivery reports with `-vv`
  - Run kcat from a config file with `-F` and as a group member with `-G`
sources:
  - title: "librdkafka README"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/README.md
  - title: "librdkafka configuration"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
  - title: "librdkafka statistics"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/STATISTICS.md
  - title: "librdkafka changelog"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CHANGELOG.md
  - title: "kcat README"
    url: https://raw.githubusercontent.com/edenhill/kcat/master/README.md
  - title: "kcat.c (usage text)"
    url: https://raw.githubusercontent.com/edenhill/kcat/master/kcat.c
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
---

## What librdkafka is

"librdkafka is a C library implementation of the Apache Kafka protocol, providing Producer, Consumer and Admin clients" ([README](https://raw.githubusercontent.com/confluentinc/librdkafka/master/README.md)). Magnus Edenhill wrote it; Confluent maintains it, under the 2-clause BSD licence. It implements the protocol itself, with no JVM: idempotent and transactional producers, the balanced consumer, the admin API, all four compression codecs, TLS and SASL, and its own statistics.

Because writing a full Kafka client is a large job, most languages wrap librdkafka instead:

| Client | Language | Wraps librdkafka |
| --- | --- | --- |
| `confluent-kafka-python` | Python | yes, Confluent's |
| `confluent-kafka-go` | Go | yes, Confluent's, with cgo |
| `confluent-kafka-dotnet` | C#/.NET | yes, Confluent's |
| `@confluentinc/kafka-javascript` | Node.js | yes, Confluent's, based on `node-rdkafka` ([[node-clients]]) |
| `node-rdkafka`, `rdkafka-ruby`, `php-rdkafka`, `rust-rdkafka` | Node.js, Ruby, PHP, Rust | yes, community |
| `kcat` | command line | yes |

So one library's behaviour, and one configuration reference, covers a large share of the Kafka applications that are not on the JVM. A setting you learn here works the same in Python, Go, .NET and the TypeScript client of [[node-clients]], all of which pass their configuration through to librdkafka by name.

## kcat, a librdkafka front end

kcat (called kafkacat until August 2021) is "a generic non-JVM producer and consumer for Apache Kafka" ([README](https://raw.githubusercontent.com/edenhill/kcat/master/README.md)): a thin command line over librdkafka. Everything it does, it does through the library, so it is the quickest way to try a librdkafka setting without writing a program. Its version line says which librdkafka it carries:

```console runnable
$ kcat -V
kcat - Apache Kafka producer and consumer tool
https://github.com/edenhill/kcat
Copyright (c) 2014-2021, Magnus Edenhill
Version 1.7.1 (JSON, Transactions, IncrementalAssign, librdkafka 2.13.0 builtin.features=gzip,snappy,ssl,sasl,regex,lz4,sasl_gssapi,sasl_plain,sasl_scram,plugins,zstd,sasl_oauthbearer,http,oidc)
```

- **`Version 1.7.1`** is kcat's own version; the list in brackets is what this build was compiled with: JSON output (`-J`), transactions and incremental assignment. Avro is not in the list, so this build cannot deserialize Avro through a schema registry.
- **`librdkafka 2.13.0`** is the library underneath, here Ubuntu's shared library. kcat's behaviour follows this number, not kcat's.
- **`builtin.features`** is librdkafka's own setting of that name, read-only: the codecs (`gzip`, `snappy`, `lz4`, `zstd`) and security mechanisms compiled in.

The relevant options, from `kcat -h` ([kcat.c](https://raw.githubusercontent.com/edenhill/kcat/master/kcat.c)):

- **`-X prop=val`**: "Set librdkafka configuration property", any of them, as often as you like; "Properties prefixed with "topic." are applied as topic properties".
- **`-X list`**: "List available librdkafka configuration properties", with defaults, then exit.
- **`-X dump`**: "Dump configuration and exit", the configuration as resolved after every `-X` and config file.
- **`-F <config-file>`**: "Read configuration properties from file", one `property=value` per line.
- **`-d <contexts>`**: turn on librdkafka's debug logging, the same as `-X debug=...`.

## The settings and their names

`kcat -X list` prints the table the library itself carries, the same one as [CONFIGURATION.md](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md):

```console runnable
$ kcat -X list | head -3
## Global configuration properties

Property                                 | C/P | Range           |       Default | Importance | Description              

$ kcat -X list | grep -E '^(linger.ms|queue.buffering.max.ms|batch.size|enable.idempotence) '
enable.idempotence                       |  P  | true, false     |         false | high       | When set to `true`, the producer will ensure that messages are successfully produced exactly once and in the original produce order. The following configuration properties are adjusted automatically (if not modified by the user) when idempotence is enabled: `max.in.flight.requests.per.connection=5` (must be less than or equal to 5), `retries=INT32_MAX` (must be greater than 0), `acks=all`, `queuing.strategy=fifo`. Producer instantation will fail if user-supplied configuration is incompatible. <br>*Type: boolean*
queue.buffering.max.ms                   |  P  | 0 .. 900000     |             5 | high       | Delay in milliseconds to wait for messages in the producer queue to accumulate before constructing message batches (MessageSets) to transmit to brokers. A higher value allows larger and more effective (less overhead, improved compression) batches of messages to accumulate at the expense of increased message delivery latency. <br>*Type: float*
linger.ms                                |  P  | 0 .. 900000     |             5 | high       | Alias for `queue.buffering.max.ms`: Delay in milliseconds to wait for messages in the producer queue to accumulate before constructing message batches (MessageSets) to transmit to brokers. A higher value allows larger and more effective (less overhead, improved compression) batches of messages to accumulate at the expense of increased message delivery latency. <br>*Type: float*
batch.size                               |  P  | 1 .. 2147483647 |       1000000 | medium     | Maximum size (in bytes) of all messages batched in one MessageSet, including protocol framing overhead. This limit is applied after the first message has been added to the batch, regardless of the first message's size, this is to ensure that messages that exceed batch.size are produced. The total MessageSet size is also limited by batch.num.messages and message.max.bytes. <br>*Type: integer*
```

- **`C/P`**: `C` consumer only, `P` producer only, `*` both.
- **`Range` and `Default`**: the allowed values and the default. **`Importance`** says which settings matter most.
- **`linger.ms` is an alias.** librdkafka's own name is `queue.buffering.max.ms`; it accepts the Java name so the same configuration works in both. Many Java names are aliases of this kind; a few Java settings have no librdkafka equivalent at all, and librdkafka has some Java lacks.

`-X dump` shows what an alias resolves to. Set two settings by their Java names and look:

```console runnable
$ kcat -X linger.ms=20 -X compression.type=lz4 -X dump | grep -E '^(client.id|queue.buffering.max.ms|compression.codec|enable.idempotence|batch.size|batch.num.messages|message.timeout.ms|partitioner) '
client.id = rdkafka
enable.idempotence = false
queue.buffering.max.ms = 20
compression.codec = none
batch.num.messages = 10000
batch.size = 1000000
message.timeout.ms = 300000
partitioner = consistent_random
compression.codec = lz4
```

- **`-X dump`** needs no broker: it builds the configuration, prints it and exits. The dump uses each property's own name, so `linger.ms=20` shows as **`queue.buffering.max.ms = 20`** and `compression.type=lz4` as **`compression.codec = lz4`**.
- **Two sections.** The dump prints the global configuration under `# Global config`, then the default topic configuration under `# Topic config`; the `grep` drops both header lines. `message.timeout.ms`, `partitioner` and the second `compression.codec` are topic settings.
- **`compression.codec` twice.** kcat tries each `-X` on the topic configuration first and on the global one only if the topic has no such property ([kcat.c](https://raw.githubusercontent.com/edenhill/kcat/master/kcat.c)). Both have a `compression.codec`, so `compression.type=lz4` set the topic's, and the global one stayed `none`. The topic's value wins for the topics this producer writes, so it compresses with lz4.
- **`client.id = rdkafka`**: librdkafka's default name, where the Java client makes one up (`producer-1`, `consumer-mygroup-1`).
- The rest are defaults, and several differ from Java's.

The ones that differ, side by side ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/), [CONFIGURATION.md](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md)):

| Concern | Java client | librdkafka |
| --- | --- | --- |
| batching delay | `linger.ms` 5 | `queue.buffering.max.ms` 5 (alias `linger.ms`) |
| bytes per batch | `batch.size` 16384 | `batch.size` 1000000, and at most `batch.num.messages` 10000 records |
| producer memory | `buffer.memory` 32 MB | `queue.buffering.max.kbytes` 1048576 (1 GB) and `queue.buffering.max.messages` 100000 |
| delivery deadline | `delivery.timeout.ms` 120000 | `message.timeout.ms` 300000 (alias `delivery.timeout.ms`) |
| idempotence | `enable.idempotence` true | `enable.idempotence` false |
| acks | `acks` all | `acks` all (alias of `request.required.acks`, -1) |
| compression | `compression.type` none | `compression.codec` none (alias `compression.type`) |
| key partitioner | murmur2 | `partitioner` `consistent_random` (CRC32) |
| consumer offsets | `enable.auto.commit` commits what `poll()` returned | `enable.auto.commit` commits the *stored* offsets; `enable.auto.offset.store` true stores each message as it is handed to the app |
| group protocol | `group.protocol` classic | `group.protocol` classic; `consumer` production-ready since librdkafka 2.12.0 |

Two rows are traps. **Idempotence** is on by default in Java and off in librdkafka: a librdkafka producer that should not duplicate on retries needs `enable.idempotence=true` written out ([[delivery-guarantees]]). And the **partitioner**.

## Matching the Java partitioner

[[producer-basics]] showed that librdkafka's default partitioner is `consistent_random`, a CRC32 hash, where Java uses murmur2, so the same key can land in different partitions. The full list of librdkafka partitioners, from CONFIGURATION.md:

- `random`: random distribution.
- `consistent`: CRC32 hash of key (empty and NULL keys to a single partition).
- `consistent_random`: CRC32 hash of key (empty and NULL keys randomly partitioned). The default.
- `murmur2`: "Java Producer compatible Murmur2 hash of key (NULL keys are mapped to single partition)".
- `murmur2_random`: Java-compatible murmur2 (NULL keys randomly partitioned).
- `fnv1a`, `fnv1a_random`: an FNV-1a hash, the one Sarama, a Go client, uses by default.

`murmur2_random` is the one that agrees with the Java client for keyed records. Check it against the Java console producer:

```console runnable
$ mkdir -p ~/lab/clients

$ for t in by-java by-kcat; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 3; done
Created topic by-java.
Created topic by-kcat.

$ printf 'k1:x\nk2:x\nk3:x\nk4:x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic by-java --property parse.key=true --property key.separator=:
Warning: --property is deprecated and will be removed in a future version. Use --reader-property instead.

$ printf 'k1:x\nk2:x\nk3:x\nk4:x\n' | kcat -b localhost:9092 -P -t by-kcat -K: -X partitioner=murmur2_random

$ for t in by-java by-kcat; do echo "$t: $(kcat -b localhost:9092 -C -t $t -o beginning -e -q -f '%k=%p ' | tr ' ' '\n' | sort | paste -sd' ')"; done
by-java: k1=2 k2=0 k3=1 k4=1
by-kcat: k1=2 k2=0 k3=1 k4=1
```

- The console producer's `Warning:` line is about its own options (`--property` is deprecated in favour of `--reader-property`), not about the records.
- **`-K:`** splits each input line at the first `:` into key and value.
- **`-f '%k=%p '`** prints each record's key and partition; `tr`, `sort` and `paste` put them on one line per topic.
- With `murmur2_random`, every key landed in the same partition as the Java producer put it. Without it, a topic written by both a Python service and a Java service would split a key's records over two partitions, and their order with them.

## Delivery reports

A Java producer learns each record's fate from its callback. librdkafka has the same idea under another name: a **delivery report**, delivered once per message to a callback the application registers (`dr_msg_cb` in C, `on_delivery` or `callback` in Python, the `Events()` channel in Go). One difference matters: librdkafka calls it **only from the application's own thread**, during `poll()` or `flush()`. A producer that never polls never hears about its messages, and its queue of undelivered reports grows. The next lesson's Python code shows the `poll(0)` this needs.

kcat registers one and prints it at verbosity 3:

```console runnable
$ printf 'k1:x\nk2:y\n' | kcat -b localhost:9092 -P -t by-kcat -K: -X partitioner=murmur2_random -vv 2>&1 | grep 'delivered'
% Message delivered to partition 2 (offset 1) on broker 1
% Message delivered to partition 0 (offset 1) on broker 1
```

- `k1` went to partition 2 again and `k2` to partition 0 again, each at offset 1, after the record the last section put there.
- **`-vv`** raises kcat's verbosity from 1 to 3; its delivery report callback prints at 3. Its messages go to standard error with a `% ` prefix, hence `2>&1`.
- Each line is one report: the partition, the offset the broker gave the message, and the broker that led the partition. A failed message reports `Delivery failed for message: ...` with librdkafka's error, and kcat then exits with status 1.

## Statistics

The Java client exposes its metrics through JMX and `producer.metrics()` ([[monitoring]]). librdkafka has no JMX, so it does the same work another way: with **`statistics.interval.ms`** above 0, it calls a statistics callback at that interval with "a JSON object string" ([STATISTICS.md](https://raw.githubusercontent.com/confluentinc/librdkafka/master/STATISTICS.md)). The application has to register the callback (`stats_cb` in Python); "The granularity is 1000ms. A value of 0 disables statistics", and 0 is the default.

The JSON is large, one object with sections per broker, topic and partition. Some of its fields:

| Field | Meaning |
| --- | --- |
| `name`, `client_id`, `type` | the handle's name, its `client.id`, and `producer` or `consumer` |
| `msg_cnt`, `msg_size` | messages and bytes waiting in the producer's queues now |
| `txmsgs`, `rxmsgs` | messages produced and consumed since start |
| `brokers.<name>.rtt` | round-trip time to that broker, in microseconds, with min, max, avg and percentiles |
| `topics.<name>.batchsize` | batch sizes in bytes |
| `topics.<name>.partitions.<n>.consumer_lag` | the partition's high watermark (or last stable offset) minus the committed offset |

Applications usually forward this JSON to their metrics system. kcat registers no statistics callback, so `-X statistics.interval.ms=1000` on kcat changes nothing you can see.

## kcat as a configured client and a group member

A config file holds the same `property=value` lines a Python or Go program would put in its config map, so one file can describe a client for both:

```console runnable
$ printf 'bootstrap.servers=localhost:9092\nclient.id=kcat-lab\npartitioner=murmur2_random\nlinger.ms=20\n' > ~/lab/clients/kcat.conf

$ printf 'k5:z\n' | kcat -F ~/lab/clients/kcat.conf -P -t by-kcat -K:
% Reading configuration from file /home/learner/lab/clients/kcat.conf

$ kcat -F ~/lab/clients/kcat.conf -X dump | grep -E '^(client.id|queue.buffering.max.ms|partitioner) '
% Reading configuration from file /home/learner/lab/clients/kcat.conf
client.id = kcat-lab
queue.buffering.max.ms = 20
partitioner = murmur2_random
```

- **`% Reading configuration from file ...`** is kcat naming the file it read, on standard error like its other `%` lines. It prints it for a file named with `-F` at the default verbosity; `-q` would hide it.
- **`bootstrap.servers` in the file** replaces `-b`: kcat accepts the broker list from either.
- **`-F file`** is read at its place on the command line, in order with the `-X` options, so a `-X` after `-F` overrides a line of the file. With no `-F`, kcat reads the file named by `KCAT_CONFIG`, or else `$HOME/.config/kcat.conf` if it exists ([README](https://raw.githubusercontent.com/edenhill/kcat/master/README.md)).

**`-G group`** makes kcat a balanced consumer in a group, librdkafka's high-level consumer, with the topics after the options. It takes the group protocol as any librdkafka client does:

```console runnable
$ timeout 30 kcat -b localhost:9092 -G kcat-new -X group.protocol=consumer -o beginning -e -q -f '%t-%p@%o %k\n' by-java | sort
by-java-0@0 k2
by-java-1@0 k3
by-java-1@1 k4
by-java-2@0 k1

$ kafka-groups.sh --bootstrap-server localhost:9092 --list | grep -E '^(GROUP|kcat-new)'
GROUP                TYPE                 PROTOCOL            
kcat-new             Consumer             consumer             
```

- **`-G kcat-new ... by-java`**: join the group `kcat-new` and subscribe to `by-java`. The four records are the ones the Java console producer wrote, in the partitions the first comparison showed.
- **`-X group.protocol=consumer`**: the KIP-848 protocol, the same name and value as the Java setting. librdkafka moved it from early access (2.4.0) through preview (2.10.0) to production-ready in 2.12.0 ([changelog](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CHANGELOG.md)). As in Java, `session.timeout.ms`, `heartbeat.interval.ms` and `partition.assignment.strategy` are not supported with it, and [CONFIGURATION.md](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md) says the default, `classic`, "will change to `consumer` in next releases".
- **`timeout 30`** ends kcat after 30 seconds whatever happens, a hard stop in case the group never gets an assignment.
- **`-o beginning`**: where a group with no committed offset starts. **`-e`**: exit once every assigned partition is at its end. **`-q`**: no informational messages.
- `kafka-groups.sh` lists the group as **`Consumer`**: a C client, on the same new protocol as the Java client of the last lesson.

```mistakes
- **Assuming a librdkafka client has the Java defaults.** Idempotence is off, `batch.size` is 1 MB, `message.timeout.ms` is 5 minutes, and the partitioner is CRC32.
- **Mixing a Java producer and a librdkafka producer on a keyed topic without `partitioner=murmur2_random`.** A key's records end up in two partitions.
- **Never polling a librdkafka producer.** Delivery reports are served only from `poll()` or `flush()`; without them you never learn about failures.
- **Setting `statistics.interval.ms` without a statistics callback.** Nothing receives the JSON.
- **Reading kcat's version as the client's version.** Behaviour follows the librdkafka version in `kcat -V`.
```

## Practice

```quiz
id: lk-what
question: What do confluent-kafka-python, confluent-kafka-go and kcat have in common?
options:
  - They are maintained by the Apache Kafka project
  - They each implement the Kafka protocol in their own language
  - text: They are built on librdkafka and pass their configuration to it by name
    correct: true
  - They run inside a JVM
explain: One C library, one configuration reference, many languages.
```

```quiz
id: lk-alias
question: kcat -X linger.ms=20 -X dump prints queue.buffering.max.ms = 20. Why?
options:
  - kcat renamed the setting
  - text: linger.ms is an alias librdkafka accepts for its own property queue.buffering.max.ms
    correct: true
  - linger.ms is ignored and the dump shows another setting
  - The broker changed it
explain: Aliases let a Java-style configuration work unchanged; the dump shows the canonical name.
```

```quiz
id: lk-idem
question: A Go service built on confluent-kafka-go sets acks=all and nothing else about delivery. Is its producer idempotent?
options:
  - Yes, as in Java since 3.0
  - text: No; librdkafka's enable.idempotence defaults to false
    correct: true
  - Only if the broker requires it
  - Only with transactions
explain: Set enable.idempotence=true explicitly in librdkafka-based clients.
```

```quiz
id: lk-dr
question: A Python producer calls produce() in a loop and never calls poll() or flush(). What happens to its delivery reports?
options:
  - They are logged to stderr
  - text: Its callbacks never run, so the program never learns which messages failed
    correct: true
  - They are sent to the broker
  - They run on a background thread anyway
explain: librdkafka serves delivery reports from the application's poll() and flush() calls.
```

```quiz
id: lk-stats
question: What does statistics.interval.ms=5000 do in a librdkafka client?
options:
  - Logs a line every 5 seconds
  - Registers JMX beans
  - text: Calls the application's statistics callback every 5 seconds with a JSON object of the client's metrics
    correct: true
  - Sends metrics to the broker
explain: The callback must be registered; without one nothing receives the JSON.
```

```task
id: lk-config
title: A Java-compatible kcat
goal: |
  The topic `java-keys` (three partitions) holds the keys `a` to `f`, written by the Java console producer. Write a kcat config file `~/lab/clients/kcat.conf` with `bootstrap.servers=localhost:9092`, `client.id=kcat-lab` and the partitioner that matches the Java client. Then, using only that file for configuration (`-F`), write the same six keys, each with the value `1`, to the topic `kcat-keys` (three partitions), so that every key lands in the same partition number as in `java-keys`.
folder: /home/learner/lab/clients
setup: |
  @include shared/clients.sh
  fresh_topic java-keys 3
  fresh_topic kcat-keys 3
  printf 'a:1\nb:1\nc:1\nd:1\ne:1\nf:1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic java-keys --property parse.key=true --property key.separator=: >/dev/null 2>&1
  wait_end_offset java-keys 6
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/kcat.conf
hints:
  - "`printf 'bootstrap.servers=localhost:9092\\nclient.id=kcat-lab\\npartitioner=murmur2_random\\n' > ~/lab/clients/kcat.conf`"
  - "`printf 'a:1\\nb:1\\n...' | kcat -F ~/lab/clients/kcat.conf -P -t kcat-keys -K:`"
checks:
  - name: kcat.conf names the broker, the client id and the Java-compatible partitioner
    run: grep -cxE 'bootstrap\.servers=localhost:9092|client\.id=kcat-lab|partitioner=murmur2_random' /home/learner/lab/clients/kcat.conf
    expect: "3"
  - name: kcat-keys holds a to f once each
    run: kcat -b localhost:9092 -C -t kcat-keys -o beginning -e -q -f '%k\n' 2>/dev/null | sort | paste -sd' '
    expect: "a b c d e f"
    within: 20
  - name: every key is in the same partition as in java-keys
    run: |
      kcat -b localhost:9092 -C -t java-keys -o beginning -e -q -f '%k %p\n' 2>/dev/null | sort > /tmp/lk-java.txt
      kcat -b localhost:9092 -C -t kcat-keys -o beginning -e -q -f '%k %p\n' 2>/dev/null | sort > /tmp/lk-kcat.txt
      diff /tmp/lk-java.txt /tmp/lk-kcat.txt >/dev/null && echo same || echo different
    expect: "same"
    within: 20
solution: |
  mkdir -p ~/lab/clients
  printf 'bootstrap.servers=localhost:9092\nclient.id=kcat-lab\npartitioner=murmur2_random\n' > ~/lab/clients/kcat.conf
  printf 'a:1\nb:1\nc:1\nd:1\ne:1\nf:1\n' | kcat -F ~/lab/clients/kcat.conf -P -t kcat-keys -K:
```
