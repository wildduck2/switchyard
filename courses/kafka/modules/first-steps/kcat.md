---
id: kcat
title: "kcat, a second tool"
summary: "kcat is a small command-line client in C, built on librdkafka, that produces, consumes and lists metadata in one binary. It starts in milliseconds, writes to the partition you name, stops at the end of a topic, prints any record field through a format string, and shows the brokers and leaders that the console tools keep out of sight."
minutes: 30
objectives:
  - Read cluster and topic metadata with `kcat -L`, and say what each line means
  - Produce with `kcat -P`, with keys (`-K`), headers (`-H`), a chosen partition (`-p`) and null values (`-Z`)
  - Consume with `kcat -C` from a chosen offset (`-o`) to the end of the topic (`-e`) or for a count (`-c`)
  - Print any field with `-f`, or the whole record with `-J`, and look up offsets by time with `-Q`
  - Say what kcat shows or does that the console tools do not
sources:
  - title: "kcat README"
    url: https://raw.githubusercontent.com/edenhill/kcat/master/README.md
  - title: "kcat.c (the usage text)"
    url: https://raw.githubusercontent.com/edenhill/kcat/master/kcat.c
  - title: "Quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
resources:
  - title: "Kafka clients"
    url: https://cwiki.apache.org/confluence/display/KAFKA/Clients
    kind: reference
    note: The list of Kafka clients by language, librdkafka among them.
---

## What kcat is

kcat, called kafkacat until 2021, is a command-line Kafka client written in C on **librdkafka**, the C client library that the Python, Go, .NET and Node clients from Confluent are also built on (the TypeScript client in [[node-clients]] is one of them). One binary does four jobs, chosen by a flag:

| Mode | Flag | Does |
| --- | --- | --- |
| producer | `-P` | reads standard input and writes records |
| consumer | `-C` | reads records and prints them |
| metadata | `-L` | prints brokers, topics, partitions and leaders |
| query | `-Q` | looks up offsets by time |

Two reasons to know it besides the console tools. It is fast to start, a few milliseconds where each Kafka script starts a Java virtual machine first, which adds up in a loop. And it is the same tool on every machine, with no Kafka installation, which is why so many runbooks use it. It is not part of Apache Kafka; it is a separate project, and the sandbox has it installed.

```console runnable
$ kcat -V
kcat - Apache Kafka producer and consumer tool
https://github.com/edenhill/kcat
Copyright (c) 2014-2021, Magnus Edenhill
Version 1.7.1 (JSON, Transactions, IncrementalAssign, librdkafka 2.13.0 builtin.features=gzip,snappy,ssl,sasl,regex,lz4,sasl_gssapi,sasl_plain,sasl_scram,plugins,zstd,sasl_oauthbearer,http,oidc)
```

`-V` prints the kcat and librdkafka versions and the features they were built with: kcat 1.7.1, built here on librdkafka 2.13.0, with compression (`gzip`, `snappy`, `lz4`, `zstd`), TLS (`ssl`) and the SASL login methods. Every other command needs `-b`, the broker list, kcat's `--bootstrap-server`.

Make a topic for this lesson:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic inbox --partitions 3
Created topic inbox.
```

## -L: metadata

```console runnable
$ kcat -b localhost:9092 -L
Metadata for all topics (from broker 1: localhost:9092/1):
 1 brokers:
  broker 1 at localhost:9092 (controller)
 1 topics:
  topic "inbox" with 3 partitions:
    partition 0, leader 1, replicas: 1, isrs: 1
    partition 1, leader 1, replicas: 1, isrs: 1
    partition 2, leader 1, replicas: 1, isrs: 1
```

- **`from broker 1: localhost:9092/1`**: the broker that answered, by address and node id.
- **`1 brokers`**: every broker in the cluster, each with the address it **advertises**. That address, from the broker's `advertised.listeners`, is what clients connect to after the first contact. When a client can reach the bootstrap address but then fails, the advertised one is the usual culprit, and `-L` is the quickest way to see it.
- **`(controller)`**: the broker the metadata names as controller. In KRaft the real controllers are a quorum that clients never talk to, and a broker reports one of the brokers here for older clients. On this combined node, node 1 happens to be the KRaft controller too, but the label does not say so.
- **`topic "inbox" with 3 partitions`**, then per partition its **leader**, **replicas** and **isrs**: the same facts as `kafka-topics.sh --describe`, but from the client's view, the metadata a producer uses to decide where to send each record. `1 topics` is only `inbox`: no consumer group has used this node yet in this lesson, so there is no `__consumer_offsets`.

`-t inbox` limits the listing to one topic, and `-J` prints the same metadata as JSON for a script.

## -P: producing

`kcat -P` reads standard input and sends one record per line, then exits at the end of the input:

```console runnable
$ printf 'hello\nworld\n' | kcat -b localhost:9092 -P -t inbox -p 0

$ printf 'u1:alice\nu2:bob\n' | kcat -b localhost:9092 -P -t inbox -p 1 -K:

$ printf 'u3:carol\n' | kcat -b localhost:9092 -P -t inbox -p 2 -K: -H source=web -H trace=a1b2

$ T=$(date +%s%3N)

$ printf 'u2:\n' | kcat -b localhost:9092 -P -t inbox -p 2 -K: -Z
```

- **`-t inbox`**: the topic.
- **`-p 0`**: the partition to write to. The console producer cannot choose; kcat can, which is handy for setting up exactly the layout a test needs. Without `-p`, librdkafka's partitioner picks one from the key.
- **`-K:`**: split each line at the first `:` into key and value, the console producer's `parse.key` and `key.separator` in one flag.
- **`-H name=value`**: add a header; repeat it for more. Headers here are flags, so every record in the run gets the same ones.
- **`-Z`**: send an empty value as **null**. `u2:` has an empty value, so with `-Z` this is a tombstone for `u2`, the console producer's `null.marker`.

Other producer flags: `-k str` gives every record the same key, `-l` sends each named file as one record (`kcat -P -t t -l a.bin b.bin`), and `-z gzip` compresses. `-X name=value` passes any librdkafka setting, such as `-X acks=all`.

## -C: consuming

```console runnable
$ kcat -b localhost:9092 -C -t inbox -o beginning -e
hello
world
% Reached end of topic inbox [0] at offset 2
alice
bob
carol

% Reached end of topic inbox [1] at offset 2
% Reached end of topic inbox [2] at offset 2: exiting
```

By default kcat prints each record's value on its own line, partition by partition as the fetches return them. Here that is partition 0's `hello` and `world`, partition 1's `alice` and `bob`, then partition 2's `carol` and an empty line. Each partition's end is reported as kcat reaches it, with the partition in brackets and its end offset, and the last one adds `: exiting`. The stdout and stderr lines can mix differently from run to run.

- **`-o beginning`**: start at the earliest offset. It also takes `end` (the default, like the console consumer), `stored` (a group's committed offset), a number, `-N` for the last N records of each partition, and `s@ms` for the first record at or after a time.
- **`-e`**: exit when every partition has reached its end. The console consumer has no such option: its `--timeout-ms` waits for silence, while `-e` knows when it has read everything there is. That makes kcat the better tool for "dump this topic" in a script.
- The **`% Reached end of topic`** lines go to stderr; `-q` silences them.

The tombstone for `u2` printed as an empty line, the same as an empty string would. Plain output cannot tell them apart. A format string can.

`-c N` exits after N records, like `--max-messages`. Without `-G`, kcat does not join a consumer group: it is assigned every partition, commits nothing, and leaves no trace in `__consumer_offsets`. `-G group topic` joins a group instead, which [[consumer-groups]] uses.

## -f and -J: every field

`-f` prints each record through a format string:

| Token | Prints |
| --- | --- |
| `%t` | the topic |
| `%p` | the partition |
| `%o` | the offset |
| `%k` | the key |
| `%K` | the key's length, or -1 for a null key |
| `%s` | the value |
| `%S` | the value's length, or -1 for a null value |
| `%T` | the timestamp, in Unix milliseconds |
| `%h` | the headers, as `name=value` pairs separated by commas; nothing for a record without headers |
| `\n`, `\t` | a newline, a tab |

```console runnable
$ kcat -b localhost:9092 -C -t inbox -p 2 -o beginning -e -q -f 'p%p o%o key=%k (%K) value=%s (%S) headers=%h\n'
%4|1794672604.086|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
p2 o0 key=u3 (2) value=carol (5) headers=source=web,trace=a1b2
p2 o1 key=u2 (2) value= (-1) headers=
```

The first line is not a record: it is a warning from librdkafka, on stderr, which `-q` does not silence (`-q` quiets kcat's own `%` lines). `%4` is its level, 4 for a warning, then the time in seconds, `CONFWARN` (a configuration warning) and the client's name. It says the setting `api.version.request` is deprecated and will go in librdkafka 3.x; it is about how this kcat build sets up its client, changes nothing in what is read, and `2>/dev/null` hides it. The same warning shows up in some of the commands below.

The records follow. `headers=` is empty on the second, which has none. Its value length is **-1**: null, the tombstone, where an empty string would say 0. That difference decides whether a compacted topic forgets the key, and neither the console consumer's plain output nor kcat's shows it without asking.

`-J` prints each record as a JSON object instead:

```console runnable
$ kcat -b localhost:9092 -C -t inbox -p 2 -o beginning -e -q -J
{"topic":"inbox","partition":2,"offset":0,"tstype":"create","ts":1794672603265,"broker":1,"headers":["source","web","trace","a1b2"],"key":"u3","payload":"carol"}
{"topic":"inbox","partition":2,"offset":1,"tstype":"create","ts":1794672603299,"broker":1,"key":"u2","payload":null}
```

The second record has no headers, and its object has no `headers` field at all.

- **`tstype`**: the timestamp type, `create` for the producer's time (`CreateTime`) or `logappend` for the broker's.
- **`ts`**: the timestamp, in Unix milliseconds.
- **`broker`**: the broker the record was fetched from, the partition's leader.
- **`headers`**: a flat list, name then value.
- **`payload`**: the value, `null` for a tombstone.

JSON goes straight into `jq`, which is how most scripts pick records apart.

## -Q: offsets by time

`-Q -t topic:partition:timestamp` asks for the first offset at or after a time, like `kafka-get-offsets.sh --time`:

```console runnable
$ kcat -b localhost:9092 -Q -t inbox:2:$T
%4|1794672605.272|CONFWARN|rdkafka#producer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
inbox [2] offset 1
```

The warning from before comes first, then the answer, `inbox [2] offset 0`: the topic, the partition in brackets and the offset. The time asked for, `$T`, is the clock saved just before the tombstone was written, so the first record at or after it is the tombstone. `-Q` sends the same request as `kafka-get-offsets.sh --time`, and the same rule applies: the first offset whose timestamp is at or after the time.

## What kcat shows that the console tools hide

| | Console tools | kcat |
| --- | --- | --- |
| Start-up | a JVM per command, seconds | milliseconds |
| Choose the partition to write to | no | `-p` |
| Stop at the end of the topic | no, only after a silence (`--timeout-ms`) | `-e` |
| Null against empty value | not in the plain output | `%S` is -1, `-J` says `null` |
| Advertised broker addresses and leaders | not shown | `-L` |
| Broker a record came from | not shown | `-J` `broker` |
| Joins a group by default | yes, a random one | no, unless `-G` |
| Comes with Kafka | yes | no, a separate install |

The console tools are the reference: they are Kafka's own, use the Java client every other JVM tool uses, and take every Kafka setting by its documented name. kcat is the quick probe. Both are worth having in your hands.

```mistakes
- **Leaving out `-e` or `-c` in a script.** Without them `kcat -C` waits for new records for ever.
- **Expecting `kcat -C` to commit offsets.** Without `-G` it joins no group and commits nothing.
- **Sending an empty value and calling it a tombstone.** Add `-Z`.
- **Reading an empty line as an empty string.** It may be a null; check `%S` or `-J`.
- **Assuming `-o end` is a mistake.** It is the default, the same as the console consumer's.
```

## Practice

```quiz
id: kc-e
question: Why is kcat -C ... -e better than kafka-console-consumer.sh --timeout-ms for dumping a topic in a script?
options:
  - It reads faster from the disk
  - text: It exits as soon as every partition has reached its end, rather than waiting for a silence
    correct: true
  - It commits offsets
  - It reads only one partition
explain: --timeout-ms has to guess a silence long enough; -e knows where the end is.
```

```quiz
id: kc-null
question: kcat -f '%S' prints -1 for a record. What does that mean?
options:
  - The record was deleted
  - text: Its value is null, a tombstone
    correct: true
  - Its value is an empty string
  - The value could not be read
explain: An empty string has length 0.
```

```quiz
id: kc-advertised
question: A client reaches the bootstrap address but every later request fails. Which kcat command shows the likely cause, and why?
options:
  - text: kcat -L, since it prints the addresses brokers advertise, which clients connect to after the first contact
    correct: true
  - kcat -Q, since it shows the offsets
  - kcat -C -e, since it reads the topic
  - kcat -V, since it shows the version
explain: The advertised address comes from advertised.listeners.
```

```quiz
id: kc-group
question: You read a topic with kcat -C -o beginning -e. Afterwards, does any consumer group have committed offsets for it?
options:
  - Yes, a random group like the console consumer's
  - text: No; without -G, kcat joins no group and commits nothing
    correct: true
  - Yes, the group kcat
  - Only if the topic has one partition
explain: -G group joins a group.
```

```task
id: kc-layout
title: Records exactly where a test needs them
goal: |
  Write these records to the topic `routing` with kcat, each to the partition given: `k1` = `a` to partition 0, `k2` = `b` to partition 1, `k3` = `c` to partition 2. Each record has a key and a value.
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic routing >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic routing --partitions 3 >/dev/null 2>&1
hints:
  - "`-p N` chooses the partition, `-K:` splits a line into key and value."
  - "`printf 'k1:a\\n' | kcat -b localhost:9092 -P -t routing -p 0 -K:`"
checks:
  - name: each record is in its partition with its key
    run: kcat -b localhost:9092 -C -t routing -o beginning -e -q -f '%p %k=%s\n' | sort
    expect: |
      0 k1=a
      1 k2=b
      2 k3=c
    within: 20
solution: |
  printf 'k1:a\n' | kcat -b localhost:9092 -P -t routing -p 0 -K:
  printf 'k2:b\n' | kcat -b localhost:9092 -P -t routing -p 1 -K:
  printf 'k3:c\n' | kcat -b localhost:9092 -P -t routing -p 2 -K:
```

```task
id: kc-tombstones
title: Find the tombstones
goal: |
  The topic `profiles` (one partition) holds updates and some tombstones, records whose value is null. Write the keys of the tombstones, one per line, in offset order, to `~/lab/first-steps/tombstones.txt`. Records with an empty but non-null value are not tombstones.
setup: |
  mkdir -p /home/learner/lab/first-steps
  rm -f /home/learner/lab/first-steps/tombstones.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic profiles >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic profiles --partitions 1 >/dev/null 2>&1
  printf 'p1:ada\np2:grace\np3:linus\n' | kcat -b localhost:9092 -P -t profiles -p 0 -K:
  printf 'p2:\n' | kcat -b localhost:9092 -P -t profiles -p 0 -K: -Z
  printf 'p3:\n' | kcat -b localhost:9092 -P -t profiles -p 0 -K:
  printf 'p1:\n' | kcat -b localhost:9092 -P -t profiles -p 0 -K: -Z
hints:
  - "`%S` prints -1 for a null value and 0 for an empty one."
  - "`kcat ... -f '%S %k\\n' | grep '^-1 '`, then keep the key with `cut -d' ' -f2`."
checks:
  - name: tombstones.txt lists p2 and p1
    run: cat /home/learner/lab/first-steps/tombstones.txt
    expect: |
      p2
      p1
solution: |
  kcat -b localhost:9092 -C -t profiles -o beginning -e -q -f '%S %k\n' | grep '^-1 ' | cut -d' ' -f2 > ~/lab/first-steps/tombstones.txt
```
