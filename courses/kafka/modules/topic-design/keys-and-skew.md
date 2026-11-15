---
id: keys-and-skew
title: Keys and skew
summary: "The key decides which records keep their order, which consumer sees them, and how evenly the work spreads. Choose it from the ordering the consumers need, then measure the spread: per-partition counts with kafka-get-offsets.sh, per-key counts with kcat, and a skew ratio from both. When one key is too hot, a finer key, a deterministic salt, a topic of its own or a custom partitioner can spread it, and each of them gives something up."
minutes: 40
objectives:
  - Choose a key from the ordering scope, the locality and the compaction a topic needs, and compare candidate keys for one topic
  - Tell skew from too few distinct keys apart from skew from one hot key
  - Measure skew with `kafka-get-offsets.sh` per partition, kcat per partition and per key, and a max-to-mean ratio
  - Spread a hot key with a composite key or a deterministic salt, and say what each breaks (order across salts, compaction, lookups, aggregates)
  - Know the other remedies, a topic for one tenant and a custom partitioner, and why more partitions do not help
sources:
  - title: "Design: the producer, load balancing and semantic partitioning"
    url: https://kafka.apache.org/44/design/design/
  - title: "Basic Kafka operations: modifying topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "librdkafka configuration: partitioner"
    url: https://github.com/confluentinc/librdkafka/blob/master/CONFIGURATION.md
resources:
  - title: "Event Hubs features: mapping of events to partitions"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features
    kind: docs
    note: Another log service's advice on partition keys, in the same terms.
---

## What a key buys

A record's key does three jobs at once. The design page puts the first plainly: with a key, the producer hashes it to choose the partition, so "if the key chosen was a user id then all data for a given user would be sent to the same partition" ([design](https://kafka.apache.org/44/design/design/)). From that follow:

- **Order.** Records with one key are in one partition, so a consumer reads them in the order they were written. That is the only order Kafka offers.
- **Locality.** One consumer in a group owns that partition, so it sees every record of that key. It can keep the key's state in memory (a running total, a cache) without asking anyone. Kafka Streams relies on this, and its joins need both topics keyed the same way and with the same partition count, so that matching keys meet in the same task ([[streams-state-and-windows]]).
- **Compaction.** On a compacted topic the key is what "latest value" is per ([[compaction-and-tables]]).

And it costs one thing: **spread**. All of a key's traffic goes to one partition, one leader and one consumer. [[topics-partitions-and-offsets]] showed the mechanics of the hash; this lesson is about choosing the key and living with its spread.

## Choosing a key

Start from the narrowest order the consumers need, and key by that. For a topic of payment events in a marketplace:

| Candidate key | Order it keeps | Spread | Verdict |
| --- | --- | --- | --- |
| payment id | each payment's events in order | millions of keys: even | the default choice if consumers only care about one payment at a time |
| customer id | all of a customer's payments in order | many keys, a few heavy customers | good if a consumer tracks per-customer state |
| merchant id | all of a merchant's payments in order | dozens of keys, one giant merchant | skewed; the example below |
| country | all of a country's payments | five values on many partitions | badly skewed, and the order it keeps is rarely needed |
| no key (null) | none | even: the sticky partitioner spreads batches | for logs and metrics where order does not matter |

The rule of thumb: **the key is the entity whose events must stay in order**, and no coarser. A coarser key keeps more order than anyone needs and pays for it in spread. If two consumers need different orders (one per payment, one per merchant), key by the finer one and let the merchant consumer re-key what it reads, as a Streams repartition does.

## Two kinds of skew

**Too few keys.** The hash spreads keys, not records. With fewer distinct keys than partitions, some partitions get none; with a few times as many, the counts are still uneven by chance. Twelve shops of equal size over 6 partitions do not give two each.

**A hot key.** One key carries much more traffic than the others. Every record of it lands in one partition, however many partitions there are.

Make a topic with both: 12 shops with 5 payments each, and one giant merchant, `megamart`, with 240:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 6
Created topic payments.

$ for s in $(seq 1 12); do for i in 1 2 3 4 5; do echo "shop-$s:pay-$i"; done; done | kcat -b localhost:9092 -P -t payments -K: -X partitioner=murmur2_random

$ for i in $(seq 1 240); do echo "megamart:pay-$i"; done | kcat -b localhost:9092 -P -t payments -K: -X partitioner=murmur2_random
```

The nested `for` loops print `shop-1:pay-1` to `shop-12:pay-5`, 60 lines; the second loop prints 240 lines for `megamart`. `-K:` makes the text before the first `:` the key, and `-X partitioner=murmur2_random` places keys as the Java producer does, so these placements are the ones a Java service would get.

## Measuring skew

### Per partition: kafka-get-offsets.sh

Nothing was deleted, so each partition's latest offset is its record count:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments
payments:0:5
payments:1:255
payments:2:10
payments:3:5
payments:4:10
payments:5:15

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments | awk -F: '{n++; s+=$3; if ($3>m) m=$3} END {printf "partitions %d records %d max %d mean %.1f skew %.2f\n", n, s, m, s/n, m/(s/n)}'
partitions 6 records 300 max 255 mean 50.0 skew 5.10
```

`awk -F:` splits each `topic:partition:offset` line at the colons; `$3` is the offset. It counts the partitions in `n`, sums the records in `s`, keeps the largest in `m`, and prints the **skew ratio**, the largest partition divided by the mean. A ratio of 1 is a perfect spread. Here 5.10: partition 1 holds 85% of the topic, and the member of a group that owns it does 5 times its share while the others idle. Even without `megamart` the shops alone are 5, 15, 10, 5, 10 and 15: a ratio of 1.5 from twelve equal keys, the too-few-keys kind.

On a topic where retention has deleted old records, subtract the earliest offsets (`--time -2`) first, as [[first-steps]] did. For bytes rather than records, `kafka-log-dirs.sh` gives each partition's size ([[topics-partitions-and-offsets]]).

### Per key: kcat

Offsets say which partition is hot, not why. Read the keys:

```console runnable
$ kcat -b localhost:9092 -C -t payments -o beginning -e -q -f '%k\n' | sort | uniq -c | sort -rn | head -3
    240 megamart
      5 shop-9
      5 shop-8

$ kcat -b localhost:9092 -C -t payments -p 1 -o beginning -e -q -f '%k\n' | sort | uniq -c
    240 megamart
      5 shop-2
      5 shop-5
      5 shop-6
```

- **`-C -o beginning -e -q`**: consume from the start, exit at the end, no informational messages.
- **`-f '%k\n'`**: print only each record's key.
- **`sort | uniq -c | sort -rn | head -3`**: count each key, most frequent first, the top three. One key is 80% of the topic. The twelve shops tie at 5, and `sort -rn` breaks a tie by comparing the whole lines as text, with `-r` reversing that too, so `shop-9` and `shop-8` come next only because they sort last as text; any of the twelve is as big. `uniq -c` pads each count to a fixed width.
- **`-p 1`** reads partition 1 alone: `megamart` and three small shops, which share its partition by chance and wait behind it.

This reads the whole topic, which is fine for a lab and slow for a real one: on a big topic read a sample with `-o -1000` per partition (the last 1,000 records of each), or keep per-key counts in the producer's metrics. The consumer side shows the same skew as **lag** piling up on one partition ([[consumer-groups]]).

## Spreading a hot key

Adding partitions does nothing for a hot key: it still hashes to one partition. The remedies all change the key, or where it goes, and each gives something up.

### A finer key

Often the coarse key was never needed. If consumers need `megamart`'s payments in order per store, not across all stores, key by **`megamart:store-17`**, a composite of the merchant and the store. A composite key keeps exactly the order its parts name, and spreads by the number of stores. This is the first thing to try, because it changes nothing the consumers rely on, as long as the finer order is all they rely on.

### Salting

When there is no natural finer key, append a **salt**, a number from 0 to N-1: `megamart-0` to `megamart-11`. The hot key becomes N keys, which hash to up to N partitions.

How the salt is chosen decides what order is left:

- **A random salt per record** spreads perfectly and keeps no order at all for the merchant: two events of one payment can land in different partitions.
- **A deterministic salt**, computed from something finer in the record, such as `payment number % 12`, sends every event of one payment to the same salt, so per-payment order holds while the merchant's traffic spreads. Use this one.

Salt `megamart` over 12 buckets, by payment number, in a second topic:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments-salted --partitions 6
Created topic payments-salted.

$ for s in $(seq 1 12); do for i in 1 2 3 4 5; do echo "shop-$s:pay-$i"; done; done | kcat -b localhost:9092 -P -t payments-salted -K: -X partitioner=murmur2_random

$ for i in $(seq 1 240); do echo "megamart-$((i % 12)):pay-$i"; done | kcat -b localhost:9092 -P -t payments-salted -K: -X partitioner=murmur2_random

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments-salted
payments-salted:0:45
payments-salted:1:95
payments-salted:2:50
payments-salted:3:45
payments-salted:4:30
payments-salted:5:35

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments-salted | awk -F: '{n++; s+=$3; if ($3>m) m=$3} END {printf "partitions %d records %d max %d mean %.1f skew %.2f\n", n, s, m, s/n, m/(s/n)}'
partitions 6 records 300 max 95 mean 50.0 skew 1.90
```

`$((i % 12))` is the shell's arithmetic, the remainder of `i` divided by 12, so payments 12, 24, ... get salt 0 and each salt gets 20 payments. The skew fell from 5.10 to 1.90, not to 1: the 12 salted keys are hashed like any others, and four of them (`megamart-0`, `-2`, `-8` and `-11`) landed in partition 1, on top of its three shops: 15 + 4 × 20 = 95. Salts spread only as well as the hash spreads a few keys, so take N several times the partition count, or pick salt values you have checked land in different partitions.

What salting breaks, for the salted key:

- **Order across salts.** `megamart`'s payments are now in order per salt, not overall. Anything that needed the merchant's total order is broken; that is the trade.
- **Aggregates.** A consumer that sums `megamart`'s revenue now gets it in 12 pieces, possibly in 6 different consumers. The usual fix is two stages: aggregate per salted key, then strip the salt, re-key by merchant and add up the 12 partial sums, which is small traffic.
- **Compaction.** A compacted topic keeps the latest value per salted key, 12 "latest" values for one merchant.
- **Lookups by key.** Anything that finds a key's partition by hashing it (a Streams interactive query, a join) must know the salt, or ask all N.
- **Every producer must salt the same way**, or the same payment lands under two salts.

So salt only the keys that need it, often a short list of known giants, and leave everyone else's key alone.

### A topic of its own, or a partitioner

- **Give the giant its own topic**, `payments.megamart`, with as many partitions as it needs. Its consumers scale on their own, and the shared topic stays even. It costs a second topic for every consumer that wants everything.
- **A custom partitioner** maps known hot keys to a reserved range of partitions and hashes the rest over the others. In Java it is a class that implements `org.apache.kafka.clients.producer.Partitioner`, named by `partitioner.class`; librdkafka clients cannot load it: they choose among built-in hashes with `partitioner` or register a callback in code, `partitioner_cb` ([librdkafka](https://github.com/confluentinc/librdkafka/blob/master/CONFIGURATION.md)), so every producer in every language must agree on the mapping, or a key's records split. It also changes nothing about order: one key in one partition is still one consumer.

### What does not help

- **More partitions.** One key, one partition. They help the too-few-keys kind a little and the hot key not at all, and they move every other key ([[topics-partitions-and-offsets]]).
- **A null key for the hot traffic only.** It spreads, and it drops all order for that merchant, the random salt in disguise.

```mistakes
- **Keying by something coarser than the order you need.** A country or tenant key keeps order nobody reads and puts a whole country on one consumer.
- **Reading only the topic's total.** Look at counts per partition; a ratio of max to mean shows skew at a glance.
- **Adding partitions to fix a hot key.** The key still maps to one partition; change the key.
- **Salting with a random number.** It drops even per-entity order. Salt from a finer field of the record.
- **Salting every key.** Salt the few giants; everyone else's key, compaction and lookups stay as they were.
- **Salting in one producer only.** Every producer of the topic must compute the same salt.
```

## Practice

```quiz
id: ks-choose
question: Consumers of a ride topic need each ride's events in order and nothing more. Which key fits?
options:
  - The city
  - The driver id
  - text: The ride id
    correct: true
  - No key
explain: Key by the entity whose events must stay in order, and no coarser.
```

```quiz
id: ks-ratio
question: "kafka-get-offsets.sh shows a 4-partition topic with 10, 10, 60 and 20 records. What is the skew ratio, max over mean?"
options:
  - "1.5"
  - text: "2.4"
    correct: true
  - "6"
  - "0.4"
explain: The mean is 100 / 4 = 25, and 60 / 25 = 2.4.
```

```quiz
id: ks-more
question: One customer sends 70% of a topic's records. What does raising the partition count from 6 to 24 do for that customer's partition?
options:
  - It spreads the customer over 24 partitions
  - text: Nothing; the key still hashes to one partition, and other keys move
    correct: true
  - It halves the load on that partition
  - Kafka splits hot keys automatically
explain: A key maps to one partition at any count.
```

```quiz
id: ks-salt
question: A hot merchant key is salted with `payment number % 8`. What order is kept?
options:
  - The merchant's total order
  - text: Each payment's events stay in order, since one payment always gets the same salt
    correct: true
  - No order at all
  - All salt-0 payments before all salt-1 payments, and so on
explain: A deterministic salt from a finer field keeps that field's order; a random salt keeps none.
```

```quiz
id: ks-breaks
question: Which of these does salting a key break? Choose all that apply.
options:
  - text: Compaction keeping one latest value per merchant
    correct: true
  - text: A single consumer seeing all of the merchant's records
    correct: true
  - Per-partition order of the records
  - The producer's batching
explain: Each salted key is a key of its own, for compaction, for assignment and for lookups.
```

```task
id: ks-find
title: Find the skew
goal: |
  The 4-partition topic `rides` is keyed by city. Find where its load is: write the number of the partition holding the most records to `~/lab/skew/hot-partition.txt`, the key with the most records to `~/lab/skew/hot-key.txt`, and the number of the partition that holds no records at all to `~/lab/skew/empty-partition.txt`, each as plain text.
setup: |
  @include shared/reset.sh
  reset_topic rides
  make_topic rides 4
  mkdir -p /home/learner/lab/skew
  rm -f /home/learner/lab/skew/hot-partition.txt /home/learner/lab/skew/hot-key.txt /home/learner/lab/skew/empty-partition.txt
  { for i in $(seq 1 200); do echo "lisbon:r$i"; done; for i in $(seq 1 30); do echo "porto:r$i"; done; for i in $(seq 1 10); do echo "faro:r$i"; done; for i in $(seq 1 20); do echo "braga:r$i"; done; for i in $(seq 1 15); do echo "coimbra:r$i"; done; } | kcat -b localhost:9092 -P -t rides -K: -X partitioner=murmur2_random
folder: /home/learner/lab/skew
hints:
  - "`kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic rides` gives the count per partition."
  - "`kcat -b localhost:9092 -C -t rides -o beginning -e -q -f '%k\\n' | sort | uniq -c | sort -rn` counts keys."
  - "Five cities on four partitions: one partition got none."
checks:
  - name: hot-partition.txt names partition 2
    run: tr -d ' \n' < /home/learner/lab/skew/hot-partition.txt
    expect: "2"
  - name: hot-key.txt names lisbon
    run: tr -d ' \n' < /home/learner/lab/skew/hot-key.txt
    expect: lisbon
  - name: empty-partition.txt names partition 3
    run: tr -d ' \n' < /home/learner/lab/skew/empty-partition.txt
    expect: "3"
solution: |
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic rides
  kcat -b localhost:9092 -C -t rides -o beginning -e -q -f '%k\n' | sort | uniq -c | sort -rn | head -1
  echo 2 > ~/lab/skew/hot-partition.txt
  echo lisbon > ~/lab/skew/hot-key.txt
  echo 3 > ~/lab/skew/empty-partition.txt
```

```task
id: ks-spread
title: Salt a hot key
goal: |
  The 6-partition topic `checkout` is empty. Write 120 payments for the merchant `megamart` to it, values `pay-1` to `pay-120`, salted deterministically by payment number over 12 buckets: payment `i` gets the key `megamart-<i mod 12>`. Place keys as the Java producer does. No partition may end up with more than half of the records.
setup: |
  @include shared/reset.sh
  reset_topic checkout
  make_topic checkout 6
hints:
  - "`for i in $(seq 1 120); do echo \"megamart-$((i % 12)):pay-$i\"; done` prints the lines."
  - "Pipe them to `kcat -b localhost:9092 -P -t checkout -K: -X partitioner=murmur2_random`."
checks:
  - name: checkout holds 120 records
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic checkout 2>/dev/null | awk -F: '{s+=$3} END {print s}'
    expect: "120"
    within: 20
  - name: there are 12 distinct keys
    run: kcat -b localhost:9092 -C -t checkout -o beginning -e -q -f '%k\n' 2>/dev/null | sort -u | wc -l | tr -d ' '
    expect: "12"
  - name: every key is megamart-0 to megamart-11
    run: kcat -b localhost:9092 -C -t checkout -o beginning -e -q -f '%k\n' 2>/dev/null | sort -u | grep -cvE '^megamart-([0-9]|1[01])$'
    expect: "0"
  - name: no partition holds more than half
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic checkout 2>/dev/null | awk -F: '$3>m {m=$3} END {print (m<=60) ? "even enough" : "max " m}'
    expect: even enough
solution: |
  for i in $(seq 1 120); do echo "megamart-$((i % 12)):pay-$i"; done | kcat -b localhost:9092 -P -t checkout -K: -X partitioner=murmur2_random
```
