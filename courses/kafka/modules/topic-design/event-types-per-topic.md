---
id: event-types-per-topic
title: Several event types in one topic
summary: "Should CustomerCreated, AddressChanged and InvoicePaid share a topic? Martin Kleppmann's answer is that order decides: events that must stay in order go in one topic, under one key. This lesson puts several types in one topic with a type header, filters them on the consumer, weighs the other criteria (who reads what, ownership, throughput, retention and compaction), designs the message itself as a notification or as carried state, in an envelope or with headers, and connects it to the schema registry's subject strategies."
minutes: 35
objectives:
  - Apply Kleppmann's rule that events which must stay in order share a topic and a key, and the other criteria for splitting or joining topics
  - Put several event types in one topic with a `type` header, read them with kcat, and filter one type on the consumer side
  - See why a compacted topic must not mix event types under one key
  - Choose between event notification and event-carried state transfer, and between an envelope in the value and headers (CloudEvents' two modes)
  - Pick a subject name strategy, or an Avro union with references, for a topic with several types
sources:
  - title: "Should You Put Several Event Types in the Same Kafka Topic? (Martin Kleppmann, Confluent blog, 2018)"
    url: https://www.confluent.io/blog/put-several-event-types-kafka-topic/
  - title: "Putting Several Event Types in the Same Topic, Revisited (Robert Yokota, Confluent blog, 2020; vendor source)"
    url: https://www.confluent.io/blog/multiple-event-types-in-the-same-kafka-topic/
  - title: "What do you mean by Event-Driven? (Martin Fowler, 2017)"
    url: https://martinfowler.com/articles/201701-event-driven.html
  - title: "CloudEvents Kafka protocol binding"
    url: https://github.com/cloudevents/spec/blob/main/cloudevents/bindings/kafka-protocol-binding.md
  - title: "Design: log compaction"
    url: https://kafka.apache.org/44/design/design/
---

## One topic per type?

The first instinct is a topic per event type: `shop.customers.created`, `shop.customers.address-changed`, `shop.invoices.paid`. Each topic has one schema, consumers subscribe to exactly what they want, and the names read well. The first lesson's naming convention even suggests it.

It breaks the moment a consumer needs the events in order. Kafka orders records within a partition, and two topics are two sets of partitions with no order between them. A consumer subscribed to both reads them interleaved as its fetches come back.

## Kleppmann's rule: order decides

Martin Kleppmann's post on the question (on Confluent's blog, 2018) gives the rule that matters most: "any events that need to stay in a fixed order must go in the same topic" ([Kleppmann](https://www.confluent.io/blog/put-several-event-types-kafka-topic/)). Order usually matters between events about the same entity, so the events of one entity go in one topic, keyed by that entity.

His example: a customer is created, changes address, pays an invoice. With one topic per type, a consumer can see "a customerAddressChanged event for a customer that" it has not seen created yet. In live traffic that is rare, since the events are seconds apart; in a **replay**, reading a backlog of weeks from three topics at whatever pace each partition comes back, it is the normal case.

The rest of his criteria, roughly in his order, from the deciding one to the least important:

| Question | Points to |
| --- | --- |
| Must these events stay in order relative to each other? | one topic, one key: the deciding rule |
| Do consumers usually want them together? | one topic; a consumer that wants one type out of twenty reads and drops nineteen |
| Are they owned by different teams, or unrelated entities? | separate topics |
| Does one type have far more traffic than the others? | separate topics, so the small types' consumers are not buried |
| Is it just a different event type? | the least important reason to split: "this rule is the least important of all" |

Two more, from the topic configs the next lesson covers:

- **Retention.** A topic has one `retention.ms`. Types that must be kept for different times, an audit event for seven years and a page view for a week, need different topics.
- **Compaction.** On a compacted topic, the latest record per key survives and older ones go. Put `CustomerCreated` and `AddressChanged` under key `c-42` in a compacted topic, and once an address change follows it, compaction will in time delete `CustomerCreated`: it guarantees only "at least the last known value for each message key" ([design](https://kafka.apache.org/44/design/design/)). A compacted topic should hold one kind of record per key, a full snapshot of the entity; the events go in a topic with `cleanup.policy=delete`. [[compaction-and-tables]] goes into keys for compacted topics.

Kleppmann also advises recording a compound action as one atomic event, not as several events written separately, and splitting it later with a stream processor if consumers want the parts.

## Several types in one topic

Put a customer's events in one topic keyed by customer id, with the type in a header:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.customers.events --partitions 3 2>/dev/null | tail -1
Created topic shop.customers.events.

$ echo 'c-42|{"name":"Ana","email":"ana@example.com"}' | kcat -b localhost:9092 -P -t shop.customers.events -K '|' -X partitioner=murmur2_random -H type=CustomerCreated -H version=1

$ echo 'c-43|{"name":"Rui","email":"rui@example.com"}' | kcat -b localhost:9092 -P -t shop.customers.events -K '|' -X partitioner=murmur2_random -H type=CustomerCreated -H version=1

$ echo 'c-42|{"street":"Rua Nova 5","city":"Porto"}' | kcat -b localhost:9092 -P -t shop.customers.events -K '|' -X partitioner=murmur2_random -H type=AddressChanged -H version=1

$ echo 'c-42|{"invoice":"inv-7","amount":120}' | kcat -b localhost:9092 -P -t shop.customers.events -K '|' -X partitioner=murmur2_random -H type=InvoicePaid -H version=1
```

- **`tail -1`** keeps the `Created topic` line and drops the warning about `.` in names.
- **`-K '|'`** splits each line at the first `|` into key and value. The values are JSON, full of `:`, so `:` would not do as the separator; the quotes keep the shell from reading `|` as a pipe.
- **`-H type=CustomerCreated -H version=1`** adds two headers to every record of that run. A header is a name and a byte value next to the key and the value, which [[first-steps]] introduced. Here `type` names the event type and `version` its schema version.

Read the topic with everything shown:

```console runnable
$ kcat -b localhost:9092 -C -t shop.customers.events -o beginning -e -q -f 'p%p o%o %k %h %s\n' | sort
%4|1794684349.226|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
p0 o0 c-42 type=CustomerCreated,version=1 {"name":"Ana","email":"ana@example.com"}
p0 o1 c-42 type=AddressChanged,version=1 {"street":"Rua Nova 5","city":"Porto"}
p0 o2 c-42 type=InvoicePaid,version=1 {"invoice":"inv-7","amount":120}
p2 o0 c-43 type=CustomerCreated,version=1 {"name":"Rui","email":"rui@example.com"}
```

The first line, `%4|...|CONFWARN|...`, is a warning from librdkafka, the library kcat is built on, printed on stderr, which is why `sort` did not move it. kcat turns on the old setting `api.version.request` whenever its format prints headers (`%h`), and this version of librdkafka marks that setting deprecated, since it is always on now. It is harmless; `2>/dev/null` hides it, as the tasks' checks below do.

`%p`, `%o`, `%k`, `%h` and `%s` are the partition, offset, key, headers and value; `sort` puts the lines in partition and offset order. `%h` prints a record's headers as `name=value`, comma-separated, in the order the producer added them. Customer `c-42`'s three events are offsets 0, 1 and 2 of one partition, in the order they happened, whatever their types; any consumer of partition 0 reads `CustomerCreated` before `AddressChanged`. `c-43` is in another partition, and nobody cares about its order relative to `c-42`.

### Reading one type

Kafka has no server-side filter: a consumer fetches every record of its partitions and decides what to keep. A header makes that decision cheap, since the consumer can skip a record without deserializing its value:

```console runnable
$ kcat -b localhost:9092 -C -t shop.customers.events -o beginning -e -q -f '%h %k %s\n' | grep '^type=CustomerCreated,' | cut -d' ' -f2
%4|1794684349.839|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
c-42
c-43

$ kcat -b localhost:9092 -C -t shop.customers.events -o beginning -e -q -f '%h\n' | cut -d, -f1 | sort | uniq -c
%4|1794684350.419|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
      1 type=AddressChanged
      2 type=CustomerCreated
      1 type=InvoicePaid
```

Each read prints the same `CONFWARN` line first, for the same reason: both formats have `%h`.

- **`grep '^type=CustomerCreated,'`** keeps the records whose headers start with that type; **`cut -d' ' -f2`** prints the second space-separated field, the key.
- **`cut -d, -f1 | sort | uniq -c`** keeps the first header, `type=...`, and counts records per type, the per-type view of a mixed topic, in alphabetical order of type.

A real consumer does the same in code: read `record.headers`, dispatch on `type`, and skip what it does not handle. Skipping is not free, the bytes still travel, which is Kleppmann's "consumers want them together" criterion in practice. If most consumers want one type out of many, the mixed topic costs them.

## What goes in the message

### Notification or carried state

Martin Fowler's names for the two styles ([Fowler](https://martinfowler.com/articles/201701-event-driven.html)):

- **Event notification**: "a system sends event messages to notify other systems of a change in its domain". The event is small, often just an id: `{"customer":"c-42"}` with type `AddressChanged`. Consumers that need the new address call the customer service back. Coupling is low, but every consumer adds load on the source, and by the time it calls back the address may have changed again.
- **Event-carried state transfer**: the event carries the data, so consumers "don't need to contact the source system": `{"customer":"c-42","street":"Rua Nova 5","city":"Porto"}`. Consumers keep their own copy and keep working when the source is down. The cost is "lots of data schlepped around and lots of copies", and a schema that every consumer depends on.

Kafka's retention favours carried state: a consumer started next month can rebuild its copy by replaying the topic, which a notification cannot give it, because the source no longer has last month's state. A compacted topic of full snapshots per key is the extreme of the style. Notifications fit when the data is large (a document, an image: put it in object storage and send its location) or must not be copied (personal data with strict access).

### Envelope or headers

Where does the event's metadata go, its type, id, time, source and schema version? Two layouts:

| | An envelope in the value | Headers |
| --- | --- | --- |
| Looks like | `{"type":"AddressChanged","id":"e-91","time":"...","data":{...}}` | value `{...}`, headers `type`, `id`, `time` |
| Reading the type | deserialize the value | read a header, no deserializing |
| Schema registry | the envelope is part of the schema | headers are outside any schema; agree on them by convention |
| Tools | every tool shows it | some tools and connectors drop or ignore headers |
| Compaction, keys | unaffected | unaffected; headers never decide the partition |

The **CloudEvents** specification standardizes both for Kafka. In *structured* mode the whole event, metadata and data, is one JSON value with `content-type: application/cloudevents+json`. In *binary* mode the data is the value and the attributes are headers "prefixed with `ce_`": `ce_type`, `ce_source`, `ce_id`, `ce_specversion`. By default the record key is whatever key the application gives; implementations should also offer an opt-in "Key Mapper" that copies the event's `partitionkey` attribute into the key ([CloudEvents Kafka binding](https://github.com/cloudevents/spec/blob/main/cloudevents/bindings/kafka-protocol-binding.md)). Using its names, even without its SDKs, saves inventing your own.

## Schemas for a mixed topic

[[serialization-and-schemas]] used the default subject name strategy, `TopicNameStrategy`, which gives a topic one value subject, `shop.customers.events-value`, and so one schema line for every value in it. A mixed topic needs one of three ways round that:

| Approach | Subject | What the registry checks | What it gives up |
| --- | --- | --- | --- |
| `RecordNameStrategy` | the record's full name, `shop.CustomerCreated` | each type's evolution, "regardless of topic" | any link between a topic and the types allowed in it |
| `TopicRecordNameStrategy` | `shop.customers.events-shop.CustomerCreated` | each type's evolution within this topic | still no limit on which types the topic may carry |
| A union with references, `TopicNameStrategy` | `shop.customers.events-value`, whose schema is a union of references to each type's schema | the list of types allowed in the topic, and each type's evolution | needs `auto.register.schemas=false` and `use.latest.version=true` in the serializer |

Kleppmann's post introduced the first two strategies for exactly this ([Kleppmann](https://www.confluent.io/blog/put-several-event-types-kafka-topic/)). Robert Yokota's follow-up (Confluent, 2020) argues for the third: with record-name strategies "the set of event types in the topic can grow unbounded", while a union keeps the topic's types a list someone reviewed. Because the serializer would otherwise register each concrete type under the topic's subject, `auto.register.schemas=false` turns that off, and `use.latest.version=true` makes the serializer "look up the latest schema version" in the subject, the union, and write with it ([Yokota](https://www.confluent.io/blog/multiple-event-types-in-the-same-kafka-topic/)). In JSON Schema the same idea is a `oneOf`, in Protobuf a `oneof` field in a wrapper message.

## Deciding

1. List the events and the entity each is about.
2. Events about one entity whose order matters to any consumer: one topic, keyed by the entity.
3. Split off types that a different team owns, that need a different retention, or that dwarf the others in volume.
4. Keep compacted topics to one record kind per key, a snapshot; keep the events beside them in a delete-policy topic.
5. Put the type in a header (CloudEvents' `ce_type` if you have no convention), and decide the schema approach per topic before the first producer ships.

```mistakes
- **A topic per event type when order across types matters.** Consumers, and replays most of all, see an address change before the customer exists.
- **One topic for everything.** Consumers wanting one type read and drop all the others.
- **Mixing event types under one key in a compacted topic.** Compaction keeps only the latest, whatever its type.
- **Writing a compound action as several events.** Record it as one event and split it downstream.
- **Notifications that force every consumer to call back.** Carry the state unless the data is too big or too sensitive to copy.
- **Leaving TopicNameStrategy on a mixed topic.** The registry treats every type as a new version of one schema: refused as incompatible under a compatibility rule, meaningless without one.
```

## Practice

```quiz
id: ev-rule
question: Which events must share a topic, by Kleppmann's main rule?
options:
  - Events with the same schema
  - Events owned by the same team
  - text: Events that need to stay in a fixed order relative to each other
    correct: true
  - Events with the same retention
explain: Kafka orders records only within a partition, so ordered events need one topic and one key.
```

```quiz
id: ev-compact
question: A compacted topic keyed by customer holds CustomerCreated and AddressChanged events. What happens to a customer's CustomerCreated after an AddressChanged follows it?
options:
  - Both are kept, since their types differ
  - text: Compaction may delete it, keeping only the latest record for the key
    correct: true
  - The broker merges them into one record
  - The producer is refused
explain: Compaction keys on the record key and ignores headers and types.
```

```quiz
id: ev-filter
question: A consumer wants only InvoicePaid events from a mixed topic. What does it receive from the broker?
options:
  - Only the InvoicePaid records, filtered by the broker
  - text: Every record of its partitions; it skips the others itself, cheaply if the type is in a header
    correct: true
  - Only records whose key starts with inv-
  - Nothing until it subscribes by header
explain: Kafka has no server-side filtering; headers let a consumer skip without deserializing.
```

```quiz
id: ev-ecst
question: Why does a log with long retention favour event-carried state transfer over event notification?
options:
  - Notifications are bigger
  - text: A new consumer can rebuild its copy by replaying the events, which a notification cannot give it once the source has moved on
    correct: true
  - Kafka refuses events smaller than 1 KB
  - Notifications cannot have keys
explain: Carried state makes the log the source of the data, not a pointer to it.
```

```quiz
id: ev-strategy
question: Which approach lets a topic carry several Avro types while keeping a reviewed list of the types allowed in it?
options:
  - RecordNameStrategy
  - TopicRecordNameStrategy
  - text: A union of schema references under the topic's subject, with auto.register.schemas=false and use.latest.version=true
    correct: true
  - Turning compatibility to NONE
explain: The record-name strategies let the set of types grow without limit; the union is the list.
```

```task
id: ev-one-topic
title: One customer, three types, one topic
goal: |
  The topic `crm.customers.events` has 3 partitions. Write three events for customer `c-7`, keyed by `c-7`, in this order, each with a header `type` naming its type: `CustomerCreated`, `AddressChanged`, `InvoicePaid`. Values are up to you (JSON is fine). Place keys as the Java producer does.
setup: |
  @include shared/reset.sh
  reset_topic crm.customers.events
  make_topic crm.customers.events 3
hints:
  - "`echo 'c-7|{\"name\":\"Lia\"}' | kcat -b localhost:9092 -P -t crm.customers.events -K '|' -X partitioner=murmur2_random -H type=CustomerCreated`"
  - "Run it three times with the other two types, in order."
checks:
  - name: three records, all keyed c-7
    run: kcat -b localhost:9092 -C -t crm.customers.events -o beginning -e -q -f '%k\n' 2>/dev/null | sort | uniq -c | tr -s ' ' | sed 's/^ //'
    expect: "3 c-7"
    within: 20
  - name: all in one partition
    run: kcat -b localhost:9092 -C -t crm.customers.events -o beginning -e -q -f '%p\n' 2>/dev/null | sort -u | wc -l | tr -d ' '
    expect: "1"
  - name: the types are in order
    run: kcat -b localhost:9092 -C -t crm.customers.events -o beginning -e -q -f '%h\n' 2>/dev/null | grep -o 'type=[A-Za-z]*'
    expect: |
      type=CustomerCreated
      type=AddressChanged
      type=InvoicePaid
solution: |
  echo 'c-7|{"name":"Lia"}' | kcat -b localhost:9092 -P -t crm.customers.events -K '|' -X partitioner=murmur2_random -H type=CustomerCreated
  echo 'c-7|{"city":"Faro"}' | kcat -b localhost:9092 -P -t crm.customers.events -K '|' -X partitioner=murmur2_random -H type=AddressChanged
  echo 'c-7|{"invoice":"inv-1"}' | kcat -b localhost:9092 -P -t crm.customers.events -K '|' -X partitioner=murmur2_random -H type=InvoicePaid
```

```task
id: ev-count
title: Count one type in a mixed topic
goal: |
  The topic `crm.orders.events` mixes `OrderPlaced`, `OrderShipped` and `OrderCancelled` events, with the type in a header `type`. Write the number of `OrderCancelled` events to `~/lab/events/cancelled.txt`, as a plain number.
setup: |
  @include shared/reset.sh
  reset_topic crm.orders.events
  make_topic crm.orders.events 3
  mkdir -p /home/learner/lab/events
  rm -f /home/learner/lab/events/cancelled.txt
  for i in $(seq 1 15); do
    if [ $((i % 5)) -eq 0 ]; then t=OrderCancelled; elif [ $((i % 2)) -eq 0 ]; then t=OrderShipped; else t=OrderPlaced; fi
    echo "o-$i|{\"order\":\"o-$i\"}" | kcat -b localhost:9092 -P -t crm.orders.events -K '|' -X partitioner=murmur2_random -H type=$t
  done
folder: /home/learner/lab/events
hints:
  - "`kcat -b localhost:9092 -C -t crm.orders.events -o beginning -e -q -f '%h\\n'` prints each record's headers."
  - "`grep -c '^type=OrderCancelled$'` counts the matching lines."
checks:
  - name: cancelled.txt says 3
    run: tr -d ' \n' < /home/learner/lab/events/cancelled.txt
    expect: "3"
solution: |
  kcat -b localhost:9092 -C -t crm.orders.events -o beginning -e -q -f '%h\n' | grep -c '^type=OrderCancelled$' > ~/lab/events/cancelled.txt
```
