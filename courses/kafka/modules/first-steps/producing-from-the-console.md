---
id: producing-from-the-console
title: Producing from the console
summary: "kafka-console-producer.sh turns each line it reads into a record. Type lines at its prompt, pipe them in, or feed it a file, and use reader properties to split each line into headers, a key and a value, or to send a null value. Producer settings go through --command-property."
minutes: 35
objectives:
  - Write records with `kafka-console-producer.sh` from the keyboard, a pipe and a file
  - Send keyed records with `parse.key` and `key.separator`
  - Send headers with `parse.headers` and its three separators
  - Send a null value with `null.marker`, and say what a parse error does
  - Pass producer settings with `--command-property`, and recognise the deprecated option names
sources:
  - title: "Quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "Introduction"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "ConsoleProducer.java (the source of kafka-console-producer.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/ConsoleProducer.java
  - title: "LineMessageReader.java (how a line becomes a record)"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/LineMessageReader.java
---

## What a record is

"Conceptually, an event has a key, value, timestamp, and optional metadata headers" ([introduction](https://kafka.apache.org/44/getting-started/introduction/)). In the protocol the event is called a **record**:

- **value**: the payload, any bytes. Kafka does not look inside it.
- **key**: optional bytes. Records with the same key go to the same partition, which keeps them in order relative to each other. A record with no key has a null key.
- **timestamp**: set by the producer when it creates the record, unless the topic is told to use the broker's time.
- **headers**: optional name-value pairs, for metadata such as a trace id or a content type, kept apart from the value.

The console producer reads text, one line per record, and sends it as bytes.

This lesson writes to three topics; create them first:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic greetings --partitions 1
Created topic greetings.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic users --partitions 3
Created topic users.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic typed --partitions 1
Created topic typed.
```

## From the keyboard

The quickstart starts the producer and types at it. Run this one yourself, type the two lines, and press Ctrl-D:

```console
$ kafka-console-producer.sh --bootstrap-server localhost:9092 --topic typed
>hello
>world
>
```

- **`--topic typed`** is the topic to write to.
- **`>`** is the producer's prompt. It prints one before reading each line, and only when it runs in a terminal.
- **Ctrl-D** ends the input. The producer sends what it still holds and exits. **Ctrl-C** stops it too, also after a final flush.

Each line you typed became one record with a null key and the line as its value. Nothing is printed for a record that was sent; errors are.

## From a pipe

The producer reads standard input, so anything that writes lines can feed it. It exits on its own at the end of the input, which makes it safe in a script:

```console runnable
$ printf 'third\nfourth\nfifth\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic greetings

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic greetings
greetings:0:3
```

The producer printed nothing at all: no `>` prompts, since its input is a pipe, not a terminal, and nothing for the records it sent. `kafka-get-offsets.sh`, which the fourth lesson covers, prints `topic:partition:offset`, the offset the next record would get. Partition 0 of `greetings` holds three records, at offsets 0, 1 and 2, so the next one will get offset 3.

## From a file

A file works the same way, with the shell's `<`:

```console runnable
$ mkdir -p ~/lab/first-steps && printf 'sixth\nseventh\n' > ~/lab/first-steps/lines.txt

$ kafka-console-producer.sh --bootstrap-server localhost:9092 --topic greetings < ~/lab/first-steps/lines.txt

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic greetings
greetings:0:5
```

Each line of the file is one record. An empty line is a record with an empty value, not a skipped line. To send a whole file as one record, the console producer is the wrong tool; the last lesson's kcat does that with `-l`.

## Keys

The **reader** is the part of the producer that turns a line into a record, and `--reader-property` configures it. With `parse.key=true` it splits each line at the first **key separator**: the text before it is the key, the rest is the value. The default separator is a tab, which is hard to type, so set `key.separator` to something visible:

```console runnable
$ printf 'u1:alice\nu2:bob\nu1:alice-renamed\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic users --reader-property parse.key=true --reader-property key.separator=:

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic users
users:0:1
users:1:2
users:2:0
```

Three records, keys `u1`, `u2` and `u1`. Partition 1 holds two records and partition 0 one, so both `u1` records went to partition 1 and `u2` to partition 0. They are together because the producer hashes the key to choose the partition, and the same key always hashes the same way. Partition 2 got nothing: with three records and two keys, at most two partitions can get any. [[topics-partitions-and-offsets]] looks at that hash.

The value is everything after the first separator, so `u3:a:b` has the key `u3` and the value `a:b`. A line with no separator is an error:

```console runnable
$ printf 'no-separator-here\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic users --reader-property parse.key=true --reader-property key.separator=:
org.apache.kafka.common.KafkaException: No key separator found on line number 1: 'no-separator-here'
	at org.apache.kafka.tools.LineMessageReader.parse(LineMessageReader.java:177)
	at org.apache.kafka.tools.LineMessageReader$1.hasNext(LineMessageReader.java:132)
	at org.apache.kafka.tools.ConsoleProducer.loopReader(ConsoleProducer.java:99)
	at org.apache.kafka.tools.ConsoleProducer.start(ConsoleProducer.java:71)
	at org.apache.kafka.tools.ConsoleProducer.main(ConsoleProducer.java:60)
```

The first line is the exception, `KafkaException` with the line number and the text of the bad line; the `at ...` lines are its Java stack trace, which shows where in the tool it was thrown and can be ignored. The producer stops at the bad line; lines before it were sent. `--reader-property ignore.error=true` makes it send such a line as a value with a null key instead.

## Headers

With `parse.headers=true` the reader expects the headers first, then the key, then the value. Three settings split them, with these defaults:

| Property | Default | Separates |
| --- | --- | --- |
| `headers.delimiter` | tab | the headers from the rest of the line |
| `headers.separator` | `,` | one header from the next |
| `headers.key.separator` | `:` | a header's name from its value |

A tab is again awkward, so set `headers.delimiter` to `|`:

```console runnable
$ printf 'source:web,trace:a1b2|u3:carol\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic users --reader-property parse.headers=true --reader-property headers.delimiter='|' --reader-property parse.key=true --reader-property key.separator=:
```

The line splits like this:

- `source:web,trace:a1b2` before the `|` is the headers: `source` = `web` and `trace` = `a1b2`.
- `u3` before the next `:` is the key.
- `carol` is the value.

The `|` is quoted because the shell would otherwise read it as a pipe. Headers are kept apart from the value: a consumer that does not ask for them never sees them. The next lesson prints them.

## Null values

Every key and value read from a line is a string, so an empty value is an empty string, not "no value". A **null** value is different: on a compacted topic it is a tombstone, the instruction to forget a key ([[compaction-and-tables]]). `null.marker` names a string that the reader turns into null wherever a whole key, value or header value equals it:

```console runnable
$ printf 'u2:NULL\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic users --reader-property parse.key=true --reader-property key.separator=: --reader-property null.marker=NULL
```

That record has the key `u2` and a null value. The marker cannot equal any of the separators, and the reader refuses a header name equal to it, since header names cannot be null.

## Producer settings

`--reader-property` configures how lines are read. The **producer** itself, the client that batches records and sends them, is configured with `--command-property name=value`, which takes any producer config, or `--command-config file` for a file of them:

```console runnable
$ printf 'eighth\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic greetings --command-property acks=all --command-property linger.ms=0
```

`acks=all` waits until every in-sync replica has the record, and `linger.ms=0` sends without waiting to fill a batch. [[producer-basics]] and [[delivery-guarantees]] explain both. The tool also has short forms for common ones: `--sync` sends each record and waits for it before the next, `--compression-codec gzip` compresses, `--request-required-acks` sets `acks`. Its own defaults differ from a normal producer's: `client.id` is `console-producer` and `linger.ms` is 1000 unless you set it.

Kafka 4.2 renamed the options, so older guides use names that now print a deprecation notice:

| Old name (deprecated) | Name since 4.2 |
| --- | --- |
| `--property` | `--reader-property` |
| `--producer-property` | `--command-property` |
| `--producer.config` | `--command-config` |

The old names still work until Kafka 5.0, but an old and a new name cannot be mixed in one command.

```mistakes
- **Leaving the producer running in a script.** Feed it a pipe or a file so it ends with its input.
- **Forgetting `parse.key=true`.** Without it the whole line, separator and all, becomes the value, and the key is null.
- **Leaving `|` unquoted as a delimiter.** The shell treats it as a pipe.
- **Sending an empty value as a tombstone.** An empty string is not null; use `null.marker`.
- **Copying `--property` from an old guide.** It works but is deprecated; use `--reader-property`.
```

## Practice

```quiz
id: pc-key
question: 'You run the producer with parse.key=true and key.separator=: and type "k1:a:b". What is sent?'
options:
  - Key k1:a, value b
  - text: Key k1, value a:b
    correct: true
  - An error, since there are two separators
  - Key null, value k1:a:b
explain: The line splits at the first separator.
```

```quiz
id: pc-same-key
question: Why do two records with the key u1 end up in the same partition?
options:
  - The broker sorts records by key
  - text: The producer hashes the key to choose the partition, and the same key gives the same hash
    correct: true
  - The console producer writes everything to partition 0
  - Keys are unique per partition
explain: That is what keeps one key's records in order.
```

```quiz
id: pc-headers-order
question: With parse.headers=true and parse.key=true, in what order does a line hold its parts?
options:
  - Key, headers, value
  - Value, key, headers
  - text: Headers, key, value
    correct: true
  - Key, value, headers
explain: headers.delimiter ends the headers, key.separator ends the key.
```

```quiz
id: pc-command-property
question: How do you set the producer's acks to all from the console producer, in Kafka 4.4?
options:
  - --reader-property acks=all
  - text: --command-property acks=all
    correct: true
  - --acks all
  - --config acks=all
explain: --reader-property configures the line reader, --command-property the producer. --request-required-acks all also works.
```

```task
id: pc-file
title: Load users from a file
goal: |
  The file `~/lab/first-steps/users.txt` has one user per line, written `id:name`. Produce every line to the topic `accounts` as a keyed record, with the id as the key and the name as the value.
setup: |
  mkdir -p /home/learner/lab/first-steps
  printf 'a1:ada\na2:grace\na3:linus\n' > /home/learner/lab/first-steps/users.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic accounts >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic accounts --partitions 1 >/dev/null 2>&1
hints:
  - "Read the file with `< ~/lab/first-steps/users.txt`."
  - "`--reader-property parse.key=true --reader-property key.separator=:`"
checks:
  - name: accounts holds the three users, keyed by id
    run: kcat -b localhost:9092 -C -t accounts -o beginning -e -q -f '%k=%s\n'
    expect: |
      a1=ada
      a2=grace
      a3=linus
    within: 20
solution: |
  kafka-console-producer.sh --bootstrap-server localhost:9092 --topic accounts --reader-property parse.key=true --reader-property key.separator=: < ~/lab/first-steps/users.txt
```

```task
id: pc-headers
title: A record with headers
goal: |
  Write one record to the topic `audit`: key `u7`, value `deleted`, and two headers, `source` = `cli` and `actor` = `ops`, in that order.
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic audit >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic audit --partitions 1 >/dev/null 2>&1
hints:
  - "Turn on `parse.headers` and `parse.key`, and set `headers.delimiter` to something you can type, such as `'|'`."
  - "The line is `source:cli,actor:ops|u7:deleted` with `key.separator=:`."
checks:
  - name: audit holds one record with both headers, key u7 and value deleted
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic audit --partition 0 --offset earliest --max-messages 2 --timeout-ms 8000 --formatter-property print.headers=true --formatter-property print.key=true --formatter-property key.separator='|' 2>/dev/null
    expect: "source:cli,actor:ops|u7|deleted"
    within: 20
solution: |
  printf 'source:cli,actor:ops|u7:deleted\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic audit --reader-property parse.headers=true --reader-property headers.delimiter='|' --reader-property parse.key=true --reader-property key.separator=:
```
