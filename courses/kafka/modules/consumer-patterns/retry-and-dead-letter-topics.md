---
id: retry-and-dead-letter-topics
title: Retry topics and dead-letter topics
summary: "Non-blocking retry moves a failing record out of the way: the consumer writes it to a retry topic, with headers that say where it came from and why it failed, commits, and carries on. A separate consumer reads the retry topic after a delay and tries again, then passes it to a longer-delay tier, and finally to a dead-letter topic where a person looks at it. This lesson builds orders.retry-1, orders.retry-2 and orders.dlt with kcat, runs records through them, replays the dead-letter topic after a fix, and sets the pattern beside Enterprise Integration Patterns, Confluent's dead letter stream, Kafka Connect's dead-letter queue and Kafka 4.4's share-group DLQs."
minutes: 45
objectives:
  - Lay out a main topic, delay tiers and a dead-letter topic, and say why each delay gets its own topic
  - Carry the original topic, partition, offset, attempt and error in headers, and read them back with kcat
  - Send transient failures to the next retry tier and permanent ones straight to the dead-letter topic
  - Name what non-blocking retry gives up (order per key, exactly one copy) and what it costs (more topics, more consumers)
  - Reprocess a dead-letter topic after a fix, and commit so that it is not replayed twice
  - Configure Kafka Connect's errors.tolerance and errors.deadletterqueue settings, and describe the share-group DLQ of Kafka 4.4
sources:
  - title: "Confluent Event Streaming Patterns: Dead Letter Stream (vendor source)"
    url: https://developer.confluent.io/patterns/event-processing/dead-letter-stream/
  - title: "Enterprise Integration Patterns: Dead Letter Channel"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/DeadLetterChannel.html
  - title: "Enterprise Integration Patterns: Invalid Message Channel"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/InvalidMessageChannel.html
  - title: "Uber Engineering: Building Reliable Reprocessing and Dead Letter Queues with Apache Kafka"
    url: https://www.uber.com/blog/reliable-reprocessing/
  - title: "Spring for Apache Kafka: non-blocking retries, how the pattern works"
    url: https://docs.spring.io/spring-kafka/reference/retrytopic/how-the-pattern-works.html
  - title: "Kafka Connect configs (errors.tolerance, errors.deadletterqueue.*)"
    url: https://kafka.apache.org/44/configuration/kafka-connect-configs/
  - title: "Kafka Connect user guide: error reporting in Connect"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "KIP-298: Error Handling in Connect"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-298%3A+Error+Handling+in+Connect
  - title: "KIP-1191: Dead-letter queues for share groups"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1191%3A+Dead-letter+queues+for+share+groups
resources:
  - title: "Spring for Apache Kafka: non-blocking retries"
    url: https://docs.spring.io/spring-kafka/reference/retrytopic.html
    kind: docs
    note: The best-known library that builds this pattern for you with @RetryableTopic; worth reading for its topic naming and limits.
---

## Moving the failure out of the way

The previous lesson's blocking retry keeps order and stops the partition. Uber's engineering team described the trouble at scale: "repeatedly failed messages can clog batch processing", and everything behind them waits. Their answer, now common enough that Spring for Apache Kafka builds it for you, is **non-blocking retry**:

1. The main consumer reads `orders`. When a record fails, it writes a copy to `orders.retry-1`, commits the original, and goes on to the next record. The partition never stops.
2. A consumer of `orders.retry-1` waits until each record is, say, 5 seconds old, then tries again. If it fails again, the copy goes to `orders.retry-2`.
3. A consumer of `orders.retry-2` waits longer, say 10 seconds, and tries once more.
4. When the last tier fails, or the failure was permanent to begin with, the copy goes to `orders.dlt`, the **dead-letter topic**, where nothing retries it and a person, or a tool, decides what to do.

Spring's docs describe the same loop: "If message processing fails, the message is forwarded to a retry topic with a back off timestamp. The retry topic consumer then checks the timestamp and if it's not due it pauses the consumption for that topic's partition." Their example names, for a backoff starting at 1000 ms and doubling, are `main-topic-retry-1000`, `main-topic-retry-2000`, `main-topic-retry-4000` and `main-topic-dlt`. This lesson uses `orders.retry-1`, `orders.retry-2` and `orders.dlt`. Any scheme works; pick one per company and keep it.

### Why one topic per delay

Every record in `orders.retry-1` waits the same 5 seconds, so they become due in the order they were written: the record at the head of the partition is always the next one due. The consumer only ever waits for the head, pauses the partition until then, and never has to look past it. Put two delays in one topic and a 5-second record could be stuck behind a 10-minute one. Each tier is a FIFO of equal delays; that is why the pattern needs a topic per delay rather than one retry topic.

## Topics, headers and a program

Create the four topics:

```console runnable
$ mkdir -p ~/lab/patterns && cd ~/lab/patterns

$ for t in orders orders.retry-1 orders.retry-2 orders.dlt; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1; done
Created topic orders.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic orders.retry-1.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic orders.retry-2.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic orders.dlt.
```

`kafka-topics.sh` prints the `WARNING` once for each name with a period in it, so three times here and not for `orders`. The warning is about metrics: Kafka turns `.` into `_` in metric names, so `orders.dlt` and `orders_dlt` would report as one topic. Using dots and never underscores, as here, is safe ([[topic-design]]).

A retry topic in production has the same partition count as its source, so that a record's copy can go to the same partition number and keep its key's neighbours together, and a retention long enough to cover its delay many times over. The dead-letter topic gets a long retention: its records wait for people, and people take holidays.

### What the copy carries

The copy has the original key and value. The rest of what an operator needs goes in headers:

| Header | Why |
| --- | --- |
| `orig-topic`, `orig-partition`, `orig-offset` | where the record came from, to find it in the source and to tell copies of one record apart |
| `attempt` | how many attempts have failed, so a tier knows when to give up and a dashboard can count |
| `error` | what went wrong, the exception class and message |

The header names are yours to choose; two Kafka components choose their own, and they carry the same facts. Kafka Connect's dead-letter queue writes `__connect.errors.topic`, `__connect.errors.partition`, `__connect.errors.offset`, `__connect.errors.exception.class.name`, `__connect.errors.exception.message` and more (KIP-298), and Kafka 4.4's share-group DLQ writes `__dlq.errors.topic`, `__dlq.errors.partition`, `__dlq.errors.offset`, `__dlq.errors.group`, `__dlq.errors.delivery.count` and `__dlq.errors.message` (KIP-1191). Both appear at the end of the lesson.

### The business logic, and one pass

The lab uses the `handle` script from the previous lesson. Each lesson starts with an empty `~/lab`, so this writes it again; it exits 0 when it handled a value, 1 for a value that can never succeed (`BAD...`), and 75 for "try later" (a `TEMP...` value's first attempt, or any value while the file `down` exists):

```sh runnable
mkdir -p ~/lab/patterns && cd ~/lab/patterns
cat > handle <<'EOF'
#!/bin/sh
# handle VALUE: the lab's business logic.
# Exit 0: done. Exit 1: this value can never succeed. Exit 75: try again later.
d="$HOME/lab/patterns"
tries=$(grep -cx -- "$1" "$d/attempts.log" 2>/dev/null)
echo "$1" >> "$d/attempts.log"
case "$1" in
  BAD*) echo "permanent: cannot parse $1" >&2; exit 1 ;;
  TEMP*) [ "${tries:-0}" -ge 1 ] || { echo "transient: timeout on $1" >&2; exit 75; } ;;
esac
if [ -e "$d/down" ]; then echo "transient: stock service down" >&2; exit 75; fi
echo "$1" >> "$d/handled.txt"
EOF
chmod +x handle
rm -f handled.txt attempts.log down
```

Every tier, the main topic included, is the same consumer with different settings, so one script does them all. `pass` makes one bounded pass over partition 0 of a topic as a group: it reads from the group's commit to the end, waits until each record is old enough, hands it to `handle`, routes failures, and commits at the end:

```sh runnable
cd ~/lab/patterns
cat > pass <<'EOF'
#!/bin/sh
# pass SOURCE GROUP RETRY ATTEMPT DELAY DLT
# One bounded pass over partition 0 of SOURCE as the group GROUP. Each record waits until it
# is DELAY seconds old, then goes to handle. A transient failure (exit 75) is produced to RETRY,
# any other failure to DLT, with headers saying where it came from and which attempt failed.
# After the pass, the group commits the offset after the last record it read.
src=$1 group=$2 retry=$3 attempt=$4 delay=$5 dlt=$6
d="$HOME/lab/patterns"
b=localhost:9092
next=$(kafka-consumer-groups.sh --bootstrap-server $b --describe --group "$group" 2>/dev/null |
  awk -v t="$src" '$2 == t && $3 == 0 && $4 ~ /^[0-9]+$/ {print $4}')
kcat -b $b -C -t "$src" -p 0 -o "${next:-0}" -e -q -f '%o %T %k %s %h\n' > "$d/batch.txt"
[ -s "$d/batch.txt" ] || exit 0
while read -r o ts k v h; do
  due=$((ts / 1000 + delay - $(date +%s)))
  [ "$due" -gt 0 ] && sleep "$due"
  "$d/handle" "$v" 2> "$d/err.txt" && continue
  if [ $? -eq 75 ]; then to=$retry; else to=$dlt; fi
  otopic=$(printf '%s\n' "$h" | tr ',' '\n' | sed -n 's/^orig-topic=//p')
  ooffset=$(printf '%s\n' "$h" | tr ',' '\n' | sed -n 's/^orig-offset=//p')
  printf '%s\n' "$v" | kcat -b $b -P -t "$to" -k "$k" \
    -H orig-topic="${otopic:-$src}" -H orig-partition=0 -H orig-offset="${ooffset:-$o}" \
    -H attempt="$attempt" -H error="$(cat "$d/err.txt")"
done < "$d/batch.txt"
last=$(tail -n 1 "$d/batch.txt" | cut -d' ' -f1)
kafka-consumer-groups.sh --bootstrap-server $b --reset-offsets --group "$group" \
  --topic "$src:0" --to-offset $((last + 1)) --execute > /dev/null
EOF
chmod +x pass
```

Line by line:

- **`next=$(... awk ...)`**: the group's committed offset on partition 0 of the source; `$4 ~ /^[0-9]+$/` ignores a `-` (no commit yet), and `${next:-0}` then starts at 0.
- **`kcat ... -f '%o %T %k %s %h\n'`**: offset, timestamp in milliseconds, key, value and headers, one record per line. `%h` comes last because the `error` header contains spaces, and `read`'s last variable takes the rest of the line. Keys and values must not be empty or contain spaces, or the fields would shift; the lab's never do.
- **`due=$((ts / 1000 + delay - $(date +%s)))`** and **`sleep "$due"`**: wait until the record is `DELAY` seconds old. That is the pause of a Java consumer's `pause()` until the head record is due, in shell form.
- **`"$d/handle" "$v" 2> "$d/err.txt" && continue`**: handled: on to the next record.
- **`if [ $? -eq 75 ]; then to=$retry; else to=$dlt; fi`**: classify. "Try later" goes to the next tier; anything else goes straight to the dead-letter topic, because retrying it would only waste every tier's delay.
- **`otopic=...`, `ooffset=...`**: if the record is already a copy, keep its original topic and offset from its headers; the `${otopic:-$src}` and `${ooffset:-$o}` forms fall back to this record's own when it is an original.
- **`printf '%s\n' "$v" | kcat -P -t "$to" -k "$k" -H ...`**: produce the copy with the same key and value and the five headers. Each `-H` adds one.
- **`--to-offset $((last + 1)) --execute`**: after the pass, commit past everything read: the records handled and the ones copied aside alike. That commit is what makes the retry non-blocking.

## Running records through the tiers

Four orders: one that works, one that can never work, one that times out once, and another that works:

```console runnable
$ printf 'c1:o1\nc2:BAD-o2\nc3:TEMP-o3\nc4:o4\n' | kcat -b localhost:9092 -P -t orders -p 0 -K:

$ ./pass orders order-svc orders.retry-1 1 0 orders.dlt
%4|1794682061.841|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.

$ cat handled.txt
o1
o4
```

The main pass, as the group `order-svc`, with no delay. `pass` itself prints nothing; the `%4|...|CONFWARN|` line is librdkafka's warning on stderr from the kcat read inside it, which kcat triggers itself whenever its format has `%T` or `%h` (the idempotent consumers lesson has the details). It shows up on every read with headers below and changes nothing. `o1` and `o4` were handled, and the main partition did not wait for the other two:

```console runnable
$ kcat -b localhost:9092 -C -t orders.retry-1 -o beginning -e -q -f '%o %k %s | %h\n'
%4|1794682064.940|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 c3 TEMP-o3 | orig-topic=orders,orig-partition=0,orig-offset=2,attempt=1,error=transient: timeout on TEMP-o3

$ kcat -b localhost:9092 -C -t orders.dlt -o beginning -e -q -f '%o %k %s | %h\n'
%4|1794682065.518|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 c2 BAD-o2 | orig-topic=orders,orig-partition=0,orig-offset=1,attempt=1,error=permanent: cannot parse BAD-o2

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group order-svc 2>/dev/null | awk '$1=="order-svc" {print $2, $4, $6}'
orders 4 0
```

`%h` prints the headers in the order the producer added them, `name=value`, separated by commas; the `error` value runs to the end of the line, spaces included. The timeout went to the first retry tier, the parse error straight to the dead-letter topic, each with its origin and reason. `order-svc` is at 4 with no lag.

Now, before the retry tier runs, break the stock service, so the retried record fails again:

```console runnable
$ touch down

$ ./pass orders.retry-1 order-svc-retry-1 orders.retry-2 2 5 orders.dlt
%4|1794682071.380|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.

$ kcat -b localhost:9092 -C -t orders.retry-2 -o beginning -e -q -f '%o %k %s | %h\n'
%4|1794682073.397|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 c3 TEMP-o3 | orig-topic=orders,orig-partition=0,orig-offset=2,attempt=2,error=transient: stock service down
```

The pass over `orders.retry-1`, as `order-svc-retry-1`, with a 5-second delay: if the record was younger than that it waited first. `TEMP-o3` would have worked this time, but the service was down, so it moved on to `orders.retry-2` with `attempt=2` and the new reason, and kept its original offset 2. The last tier, with the service still down:

```console runnable
$ ./pass orders.retry-2 order-svc-retry-2 orders.dlt 3 10 orders.dlt
%4|1794682075.529|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.

$ kcat -b localhost:9092 -C -t orders.dlt -o beginning -e -q -f '%o %k %s | %h\n'
%4|1794682082.805|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 c2 BAD-o2 | orig-topic=orders,orig-partition=0,orig-offset=1,attempt=1,error=permanent: cannot parse BAD-o2
1 c3 TEMP-o3 | orig-topic=orders,orig-partition=0,orig-offset=2,attempt=3,error=transient: stock service down
```

The last tier's "next tier" is the dead-letter topic itself, so retries end there. Two records in `orders.dlt`, for two different reasons, which is exactly what the headers are for: one needs its data fixed, the other only needs the service back. Every group is caught up:

```console runnable
$ for g in order-svc order-svc-retry-1 order-svc-retry-2; do kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group $g 2>/dev/null | awk -v g=$g '$1==g {print g, $2, $4, $6}'; done
order-svc orders 4 0
order-svc-retry-1 orders.retry-1 1 0
order-svc-retry-2 orders.retry-2 1 0
```

In production each tier is a long-running consumer with its own group (or one consumer subscribed to all tiers with per-topic delays); here each is one bounded pass you run by hand.

## What non-blocking retry costs

The main partition never stopped. That was bought with three things:

- **Order.** `o4` was handled before `o2` and `o3`, which were written before it. Spring's docs say it bluntly: "By using this strategy you lose Kafka's ordering guarantees for that topic." Confluent's dead letter stream pattern, a vendor source, warns that "Reprocessing events automatically will often lead to reorderings and hence the potential for corruption". If `c3`'s next event, "cancel order o3", had arrived on `orders` while `TEMP-o3` sat in a retry tier, the cancel would have been processed first. Consumers protect themselves with versions on upserts (the idempotent consumers lesson), or by parking every later record of a key that has a record in retry, which some frameworks do and which brings back blocking per key.
- **Exactly one copy.** Each pass copies aside and then commits. A crash between the copy and the commit copies the record again on restart: retry topics are at-least-once, like everything else, and their consumers need to be idempotent too.
- **Moving parts.** Uber's write-up names the sprawl: "a set of topics for each work stream of each event type could result in a large number of topics to manage". Each tier is a topic, a consumer group and something to monitor.

And the delays are a floor, not a schedule: Uber calls re-execution "best-effort", at least the configured delay "but possibly later". A retry tier that falls behind delays everything in it.

## Reprocessing the dead-letter topic

Confluent's pattern page observes that many teams treat a dead-letter stream as an error log, and look rather than replay. When you do replay, the order is: find out why, fix the cause, then send the records back, once.

Here the stock service comes back, and `BAD-o2` turns out to be a client that prefixed its order ids with `BAD-` by mistake. Fix both, and replay the DLT through the main topic with the data corrected:

```console runnable
$ rm -f down

$ kcat -b localhost:9092 -C -t orders.dlt -p 0 -o 0 -e -q -f '%k:%s\n' | sed 's/:BAD-/:/' | kcat -b localhost:9092 -P -t orders -p 0 -K:

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group dlt-replay --topic orders.dlt:0 --to-offset 2 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
dlt-replay      orders.dlt      0          2
```

- **`-f '%k:%s\n'`** and **`-K:`** on the other side: copy key and value, as `key:value` lines. The headers are dropped: on the main topic the records are originals again.
- **`sed 's/:BAD-/:/'`**: the data fix, applied to every line that has it.
- **`--group dlt-replay ... --to-offset 2`**: record that the replay covered offsets 0 and 1. Without it, the next person to replay this topic would replay these two again. A DLT gets a group of its own for this, like any other topic.

The main consumer picks them up on its next pass:

```console runnable
$ ./pass orders order-svc orders.retry-1 1 0 orders.dlt
%4|1794682091.253|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.

$ cat handled.txt
o1
o4
o2
TEMP-o3
```

Both handled. `TEMP-o3` succeeded on its first try from the main topic, since `handle` counts it as tried before; the replay arrived after `o4`, in a new order, which is the reordering warning above made concrete.

Other choices for a replay: send records to the first retry tier rather than the main topic, so they get the delays again; filter by the `error` header and replay only one kind; or, when a DLT record turns out to be junk, do nothing, commit past it, and let retention take it. What not to do is replay without committing, or replay a DLT whose cause is not fixed: everything comes straight back.

Watch the DLT like an alarm. Its log-end offset should not grow; when it does, someone should hear about it ([[monitoring]]).

## Two names for the same idea

Enterprise Integration Patterns has two patterns here, and the difference is worth keeping:

- **Dead Letter Channel**: "What will the messaging system do with a message it cannot deliver?" The messaging system "may elect to move the message to a Dead Letter Channel." In EIP it is the messaging system's own, for messages it could not deliver.
- **Invalid Message Channel**: "How can a messaging receiver gracefully handle receiving a message that makes no sense?" "The receiver should move the improper message to an Invalid Message Channel."

Kafka has no broker-side dead letters for consumer groups: a log never fails to deliver, it only holds records until retention. What Kafka users call a dead-letter topic is mostly EIP's invalid message channel (records the receiver could not make sense of) plus records whose retries ran out. Confluent's Dead Letter Stream pattern, a vendor source, puts it as a problem, "How can an event processing application handle processing failures without terminating, or becoming stuck", and a solution, "the problematic event is published to a 'dead letter stream'", with the reason for the failure carried in the "dead letter event".

## Kafka Connect's dead-letter queue

Connect ([[kafka-connect]]) builds this pattern into sink connectors with settings, no code. The user guide says its error reporting can "capture errors when a sink connector is processing the messages consumed from its Kafka topics, and all of the errors can be written to a configurable 'dead letter queue' (DLQ) Kafka topic":

```properties
# keep going past records that fail to convert or transform, instead of failing the task
errors.tolerance=all
# write those records to this topic
errors.deadletterqueue.topic.name=orders-sink.dlq
# replication factor if Connect creates the topic (default 3; 1 on a single-node lab)
errors.deadletterqueue.topic.replication.factor=1
# add __connect.errors.* headers with the topic, partition, offset, stage and exception
errors.deadletterqueue.context.headers.enable=true
# also log each failure (the record's contents only with errors.log.include.messages=true)
errors.log.enable=true
```

| Setting | Default | Meaning |
| --- | --- | --- |
| `errors.tolerance` | `none` | "'none' is the default value and signals that any error will result in an immediate connector task failure"; `all` skips problem records |
| `errors.deadletterqueue.topic.name` | blank | "The topic name is blank by default, which means that no messages are to be recorded in the DLQ." |
| `errors.deadletterqueue.topic.replication.factor` | 3 | "Replication factor used to create the dead letter queue topic when it doesn't already exist." |
| `errors.deadletterqueue.context.headers.enable` | false | "If true, add headers containing error context to the messages written to the dead letter queue." |
| `errors.retry.timeout` | 0 | how long to retry a failed operation; "Use -1 for infinite retries." |
| `errors.retry.delay.max.ms` | 60000 | "The maximum duration in milliseconds between consecutive retry attempts." |

Two limits from KIP-298: tolerance covers the converters and the transformations, where a bad record is the usual problem, while errors inside the connector's own `put()` are tolerated only when they are Connect's `RetriableException`. And the DLQ is for sink connectors; a source connector has no Kafka record to dead-letter yet.

## Share groups: a broker-side DLQ

Kafka 4.4 adds the first dead-letter queue that the broker runs itself, for share groups ([[share-groups]]), the queue-like groups where records are acknowledged one by one. KIP-1191: when a consumer rejects a record, or the record reaches its delivery limit, the broker writes it to the group's DLQ topic with `__dlq.errors.*` headers and archives it. The settings, which [[share-groups]] uses hands-on:

- **`errors.deadletterqueue.topic.name`** (group config): the DLQ topic, empty by default, meaning no DLQ.
- **`errors.deadletterqueue.copy.record.enable`** (group config, default false): copy the original key, value and headers too.
- **`errors.deadletterqueue.group.enable`** (topic config, default false): a topic must opt in to being a DLQ.
- **`errors.deadletterqueue.auto.create.topics.enable`** (default false) and **`errors.deadletterqueue.topic.name.prefix`** (default `dlq.`): cluster configs, whether the broker creates a group's DLQ topic when it is missing, and the prefix every DLQ topic's name must start with.

It needs the `share.version=2` feature, so every broker must support it. Consumer groups, the subject of this module, still have no broker-side DLQ: for them, the pattern is the one you just built.

```mistakes
- **One retry topic for every delay.** A short-delay record waits behind a long-delay one; give each delay its own topic.
- **Sending permanent failures through the retry tiers.** They fail the same way each time and only add delay; send them straight to the DLT.
- **Copying the value without headers.** Without the original topic, partition, offset and error, nobody can tell why a DLT record is there.
- **Forgetting that order is lost.** A later event for the same key can overtake a record in retry; use versions, or block per key.
- **Replaying a DLT without committing.** The next replay sends the same records again; give the DLT its own group.
- **A DLT nobody watches, with short retention.** It is an alarm; alert on its growth, and keep records long enough for people to act.
```

## Practice

```quiz
id: rd-nonblocking
question: What makes non-blocking retry non-blocking?
options:
  - The retry topics have more partitions than the main topic
  - text: The main consumer writes the failing record to a retry topic, commits past it, and carries on with the next record
    correct: true
  - The broker redelivers failed records to another member
  - Retries happen in a separate thread of the same consumer
explain: The failure leaves the main partition; a different consumer retries it later.
```

```quiz
id: rd-tier
question: Why does each retry delay get its own topic?
options:
  - Kafka limits the number of records per topic
  - text: With one delay per topic, records become due in the order they were written, so the consumer only ever waits for the head
    correct: true
  - Headers cannot be copied between topics with different delays
  - Each topic can have only one consumer group
explain: Mixing delays puts short-delay records behind long-delay ones.
```

```quiz
id: rd-permanent
question: A record fails because its value does not parse. Where should the main consumer send it?
options:
  - To the first retry tier, like every failure
  - Back to the main topic
  - text: Straight to the dead-letter topic, with the error in a header
    correct: true
  - Nowhere; commit past it
explain: A permanent failure will fail every retry; the tiers only delay it.
```

```quiz
id: rd-order
question: Order c7 is created, then cancelled. The create fails once and goes to orders.retry-1; the cancel succeeds on the main topic. What can happen?
options:
  - Nothing; Kafka keeps order per key
  - text: The cancel is processed before the create, so the order may end up created after being cancelled
    correct: true
  - The cancel waits in the main topic until the create succeeds
  - The retry topic rejects the create
explain: Non-blocking retry gives up order per key; guard with versions or park later records of the key.
```

```quiz
id: rd-connect
question: Which settings make a Kafka Connect sink skip records that fail to convert and write them, with error headers, to orders-sink.dlq?
options:
  - errors.tolerance=none and errors.log.enable=true
  - text: errors.tolerance=all, errors.deadletterqueue.topic.name=orders-sink.dlq and errors.deadletterqueue.context.headers.enable=true
    correct: true
  - errors.retry.timeout=-1
  - errors.deadletterqueue.group.enable=true
explain: errors.tolerance=all skips the failing records instead of failing the task, the topic name turns the DLQ on, and context headers add the __connect.errors.* headers. errors.deadletterqueue.group.enable is the topic config for share-group DLQs, not Connect.
```

```quiz
id: rd-eip
question: In Enterprise Integration Patterns, which channel matches a consumer that moves a record it cannot make sense of aside?
options:
  - Dead Letter Channel
  - text: Invalid Message Channel
    correct: true
  - Point-to-Point Channel
  - Guaranteed Delivery
explain: EIP's Dead Letter Channel is for messages the messaging system cannot deliver; the receiver's own rejects go to an Invalid Message Channel.
```

```task
id: rd-route
title: Route failures by kind, with headers
goal: |
  The topic `payments` (one partition) holds five records keyed `k1` to `k5`. `~/lab/patterns/handle` is installed, and the topics `payments.retry-1` and `payments.dlt` exist. Act as the group `pay-svc`, which has committed 0: give each value to `handle`, and when it fails, produce the record with its key and value to `payments.retry-1` if `handle` exited 75, or to `payments.dlt` otherwise. Each copy carries the headers `orig-topic=payments`, `orig-partition=0`, `orig-offset=<its offset>` and `attempt=1` (an `error` header is welcome too). Finally commit `pay-svc` past the last record. You may use `~/lab/patterns/pass`, or build the loop yourself.
setup: |
  @include shared/reset.sh
  @include shared/programs.sh
  install_programs
  clean_lab batch.txt err.txt
  drop_group pay-svc
  fresh_topic payments 1
  fresh_topic payments.retry-1 1
  fresh_topic payments.dlt 1
  printf 'k1:p1\nk2:BAD-p2\nk3:p3\nk4:TEMP-p4\nk5:p5\n' | kcat -b localhost:9092 -P -t payments -p 0 -K:
  set_offset pay-svc payments:0 0
hints:
  - "`~/lab/patterns/pass payments pay-svc payments.retry-1 1 0 payments.dlt` does all of it: source, group, retry tier, attempt number, delay, dead-letter topic."
  - "By hand: `printf '%s\\n' \"$v\" | kcat -b localhost:9092 -P -t payments.retry-1 -k \"$k\" -H orig-topic=payments -H orig-partition=0 -H orig-offset=\"$o\" -H attempt=1`."
checks:
  - name: p1, p3 and p5 were handled
    run: tr '\n' ' ' < /home/learner/lab/patterns/handled.txt
    expect: "p1 p3 p5"
  - name: payments.retry-1 holds TEMP-p4 with its origin
    run: |
      kcat -b localhost:9092 -C -t payments.retry-1 -o beginning -e -q -f '%k %s %h\n' 2>/dev/null | while read -r k v h; do echo "$k $v $(printf '%s\n' "$h" | tr ',' '\n' | grep -E '^(orig-topic|orig-partition|orig-offset|attempt)=' | sort | tr '\n' ' ')"; done
    expect: "k4 TEMP-p4 attempt=1 orig-offset=3 orig-partition=0 orig-topic=payments"
  - name: payments.dlt holds BAD-p2 with its origin
    run: |
      kcat -b localhost:9092 -C -t payments.dlt -o beginning -e -q -f '%k %s %h\n' 2>/dev/null | while read -r k v h; do echo "$k $v $(printf '%s\n' "$h" | tr ',' '\n' | grep -E '^(orig-topic|orig-partition|orig-offset|attempt)=' | sort | tr '\n' ' ')"; done
    expect: "k2 BAD-p2 attempt=1 orig-offset=1 orig-partition=0 orig-topic=payments"
  - name: pay-svc has committed 5
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pay-svc 2>/dev/null | awk '$1=="pay-svc" {print $4, $6}'
    expect: "5 0"
    within: 30
solution: |
  ~/lab/patterns/pass payments pay-svc payments.retry-1 1 0 payments.dlt
```

```task
id: rd-replay
title: Replay a dead-letter topic once
goal: |
  The bug that sent records to `invoices.dlt` is fixed. Copy every record of `invoices.dlt` (one partition, two records) back onto `invoices` with its key and value, then commit the group `dlt-replay` past them on `invoices.dlt`, so that a later replay with that group would copy nothing. `invoices` already holds `k1:i1` and `k2:i2`.
setup: |
  @include shared/reset.sh
  drop_group dlt-replay
  fresh_topic invoices 1
  fresh_topic invoices.dlt 1
  printf 'k1:i1\nk2:i2\n' | kcat -b localhost:9092 -P -t invoices -p 0 -K:
  printf 'i3\n' | kcat -b localhost:9092 -P -t invoices.dlt -p 0 -k k3 -H orig-topic=invoices -H orig-offset=2 -H attempt=3 -H 'error=transient: tax service down'
  printf 'i4\n' | kcat -b localhost:9092 -P -t invoices.dlt -p 0 -k k4 -H orig-topic=invoices -H orig-offset=3 -H attempt=3 -H 'error=transient: tax service down'
  set_offset dlt-replay invoices.dlt:0 0
hints:
  - "`kcat -b localhost:9092 -C -t invoices.dlt -p 0 -o 0 -e -q -f '%k:%s\\n' | kcat -b localhost:9092 -P -t invoices -p 0 -K:` copies them."
  - "Then `kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group dlt-replay --topic invoices.dlt:0 --to-offset 2 --execute`."
checks:
  - name: invoices holds i1 to i4 with their keys, once each
    run: kcat -b localhost:9092 -C -t invoices -o beginning -e -q -f '%k %s\n' 2>/dev/null
    expect: |
      k1 i1
      k2 i2
      k3 i3
      k4 i4
  - name: dlt-replay has committed 2 on invoices.dlt
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group dlt-replay 2>/dev/null | awk '$1=="dlt-replay" {print $2, $4, $6}'
    expect: "invoices.dlt 2 0"
    within: 30
solution: |
  kcat -b localhost:9092 -C -t invoices.dlt -p 0 -o 0 -e -q -f '%k:%s\n' | kcat -b localhost:9092 -P -t invoices -p 0 -K:
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group dlt-replay --topic invoices.dlt:0 --to-offset 2 --execute
```
