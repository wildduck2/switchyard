---
id: redis-streams
title: Redis Streams beside Kafka
summary: "A Redis stream is an append-only log in one key, held in memory, with consumer groups that hand each entry to whichever consumer asks next and track every unacknowledged entry by name. That makes it a queue and a log at once, with no partitions. This lesson runs Redis 8.10 beside Kafka: XADD, a consumer group read with XREADGROUP, the pending entries list, XACK, a crashed consumer's work taken with XAUTOCLAIM, and MAXLEN trimming, each set against the Kafka part that does the same job."
minutes: 40
objectives:
  - Append to a stream with XADD and read its IDs and fields, and say how a stream differs from a partition
  - Create a consumer group with XGROUP CREATE and read as two consumers with XREADGROUP and >
  - Read the pending entries list with XPENDING, acknowledge with XACK, and set both against committed offsets
  - Take a crashed consumer's entries with XAUTOCLAIM and read the delivery count it raises
  - Cap a stream with MAXLEN, exact and with ~, and set it against Kafka's retention by time and size
  - Say what Redis's in-memory storage and asynchronous replication mean for durability
sources:
  - title: "Redis docs: Redis Streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "Redis docs: XREADGROUP"
    url: https://redis.io/docs/latest/commands/xreadgroup/
  - title: "Redis docs: XAUTOCLAIM"
    url: https://redis.io/docs/latest/commands/xautoclaim/
  - title: "Redis docs: XCLAIM"
    url: https://redis.io/docs/latest/commands/xclaim/
  - title: "Redis docs: XADD"
    url: https://redis.io/docs/latest/commands/xadd/
  - title: "Kafka design: the consumer"
    url: https://kafka.apache.org/44/design/design/
---

## Redis beside Kafka

This module's sandbox adds the Redis course's `redis` add-on: Redis Open Source 8.10.3, already running on port 6379, with `redis-cli` working as the learner. The server starts every lesson with the Redis course's lab data loaded, which includes a stream of its own, `stream:orders`; this lesson leaves it alone and uses keys of its own.

```console runnable
$ redis-cli ping
PONG

$ redis-server --version | cut -d' ' -f1-3
Redis server v=8.10.3
```

`cut -d' ' -f1-3` keeps the first three words of the version line; the rest of it describes the build.

The Redis course teaches streams in depth, in its Streams, Consumer groups and Stream retention modules. This lesson takes the parts a Kafka user needs to compare.

## A log in one key

`XADD` appends an entry, a set of field-value pairs, and returns its ID:

```console runnable
$ redis-cli XADD clicks '*' page home user u1
"1794777054949-0"

$ redis-cli XADD clicks '*' page cart user u2
"1794777054951-0"

$ redis-cli XRANGE clicks - +
1) 1) "1794777054949-0"
   2) 1) "page"
      2) "home"
      3) "user"
      4) "u1"
2) 1) "1794777054951-0"
   2) 1) "page"
      2) "cart"
      3) "user"
      4) "u2"
```

- **`'*'`**: let the server choose the ID: the current time in milliseconds, a dash, and a sequence number for entries in the same millisecond. Quoted so the shell does not expand it. Here the two appends came 2 ms apart, each first in its millisecond, so both end in `-0`. Your IDs will differ, since they are the server's clock.
- **`XRANGE clicks - +`**: every entry from the smallest ID (`-`) to the largest (`+`).
- Each entry carries its own fields, where a Kafka record has a key, a value, headers and a timestamp.

The ID is the stream's offset, but a time-based one: `XRANGE` by ID is also a read by time, which Kafka does with `kafka-get-offsets.sh --time` or `offsetsForTimes`. The big difference is the shape. A stream is **one key** on one Redis server, in memory, with no partitions. The Redis docs put it this way: "Kafka partitions are more similar to using N different Redis keys". Spreading a stream over servers means several keys and Redis Cluster's sharding by key.

## A consumer group

A Redis consumer group, like a Kafka one, has a name and a position, and each entry goes to one of its consumers. Create one on a new stream, add four jobs with explicit IDs, so the output below stays the same on every run, and read as two consumers:

```console runnable
$ redis-cli XGROUP CREATE jobs workers 0 MKSTREAM
OK

$ for n in 1 2 3 4; do redis-cli XADD jobs $n-0 task job-$n; done
"1-0"
"2-0"
"3-0"
"4-0"

$ redis-cli XREADGROUP GROUP workers alice COUNT 2 STREAMS jobs '>'
1) 1) "jobs"
   2) 1) 1) "1-0"
         2) 1) "task"
            2) "job-1"
      2) 1) "2-0"
         2) 1) "task"
            2) "job-2"

$ redis-cli XREADGROUP GROUP workers bob COUNT 2 STREAMS jobs '>'
1) 1) "jobs"
   2) 1) 1) "3-0"
         2) 1) "task"
            2) "job-3"
      2) 1) "4-0"
         2) 1) "task"
            2) "job-4"
```

- **`XGROUP CREATE jobs workers 0 MKSTREAM`**: a group `workers` on `jobs` starting from ID `0`, the beginning; `$` would start at the end, like Kafka's `auto.offset.reset=latest`. `MKSTREAM` creates the stream if it does not exist.
- **`XADD jobs $n-0 ...`**: explicit IDs `1-0` to `4-0`. IDs must grow; a smaller one is refused.
- **`GROUP workers alice`**: read as consumer `alice` of `workers`. "Consumers are auto-created the first time they are mentioned", where a Kafka member joins through the group coordinator and a rebalance.
- **`COUNT 2`**: at most two entries.
- **`'>'`**: "only new messages never delivered to other consumers so far". Quoted, or the shell reads `>` as a redirection.

Alice got jobs 1 and 2, Bob 3 and 4, from one stream with no partitions. A Kafka group needs two partitions to give two members work; Redis hands entries to whoever asks. The Redis docs: "the way the different clients are served is based on who is ready to process new messages, and not from which partition clients are reading." The cost is order: with one stream and N consumers, "messages about the same logical item may be consumed out of order". It is Pulsar's shared subscription, or a Kafka share group, not a Kafka consumer group.

## The pending entries list

Every entry read by a group goes into the group's **pending entries list** (PEL), with its owner, until someone acknowledges it:

```console runnable
$ redis-cli XPENDING jobs workers
1) (integer) 4
2) "1-0"
3) "4-0"
4) 1) 1) "alice"
      2) "2"
   2) 1) "bob"
      2) "2"

$ redis-cli XPENDING jobs workers - + 10
1) 1) "1-0"
   2) "alice"
   3) (integer) 7
   4) (integer) 1
2) 1) "2-0"
   2) "alice"
   3) (integer) 7
   4) (integer) 1
3) 1) "3-0"
   2) "bob"
   3) (integer) 4
   4) (integer) 1
4) 1) "4-0"
   2) "bob"
   3) (integer) 4
   4) (integer) 1
```

- **The summary form**: 4 pending entries, the lowest ID `1-0` and the highest `4-0`, then each consumer with its count.
- **`- + 10`**, the extended form: up to 10 pending entries from the lowest ID to the highest. Each has its ID, its owner, its **idle time** in milliseconds, "how many milliseconds have passed since the last time the message was delivered to some consumer", and its **delivery count**, 1 so far.
- **The idle times, 7 and 4**: a few milliseconds, because the reads had only just happened, and Alice's are the larger because she read first. They grow for as long as the entries wait, so yours will be other numbers.

Alice finishes her two jobs and acknowledges them:

```console runnable
$ redis-cli XACK jobs workers 1-0 2-0
(integer) 2

$ redis-cli XPENDING jobs workers
1) (integer) 2
2) "3-0"
3) "4-0"
4) 1) 1) "bob"
      2) "2"
```

`XACK` returns how many entries it removed from the PEL. The entries are still in the stream: acknowledging removes the group's record of the delivery, not the data, as in Kafka.

The difference from Kafka is the bookkeeping. A Kafka group keeps **one offset per partition** and knows nothing of single records: "everything before 42 is done". A Redis group keeps its last-delivered ID **and** every unacknowledged entry by name, with its owner, so it can say "3-0 and 4-0 are with Bob, delivered once, idle for 4 ms". A Kafka share group's per-record state is the closest Kafka has.

## A consumer that crashed

Bob never acknowledges: his process died. In Kafka his partitions would move to another member after a rebalance and the new owner would reread from the committed offset. In Redis nothing moves by itself: Bob's entries stay his until someone claims them. `XAUTOCLAIM` scans the PEL and takes entries idle longer than a threshold. Wait until Bob's entries have been idle two seconds, then claim them for Alice:

```console runnable
$ w=0; until [ "$(redis-cli XPENDING jobs workers - + 1 bob | sed -n 3p)" -ge 2000 ] 2>/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 0.5; done

$ redis-cli XAUTOCLAIM jobs workers alice 2000 0-0
1) "0-0"
2) 1) 1) "3-0"
      2) 1) "task"
         2) "job-3"
   2) 1) "4-0"
      2) 1) "task"
         2) "job-4"
3) (empty array)

$ redis-cli XPENDING jobs workers - + 10
1) 1) "3-0"
   2) "alice"
   3) (integer) 3
   4) (integer) 2
2) 1) "4-0"
   2) "alice"
   3) (integer) 3
   4) (integer) 2
```

- **The bounded `until`**: `XPENDING ... - + 1 bob` lists Bob's first pending entry. Run inside `$( )` its output is not a terminal, so `redis-cli` prints it raw, one value per line: ID, consumer, idle time, count. `sed -n 3p` takes the idle time. The loop gives up after 60 tries half a second apart, 30 seconds, so a missing entry cannot hang the lab. It prints nothing.
- **`XAUTOCLAIM jobs workers alice 2000 0-0`**: give `alice` every entry idle for at least 2000 ms, scanning the PEL from `0-0`. `COUNT` defaults to 100.
- **`1) "0-0"`**: the cursor for the next call; `0-0` means the scan reached the end of the PEL.
- **`2)`**: the claimed entries, in `XRANGE` form.
- **`3) (empty array)`**: entries that were in the PEL but no longer in the stream (trimmed or deleted); `XAUTOCLAIM` drops them from the PEL and lists them here.

The claim reset the idle time, to 3 ms here, the time since the claim, and raised the delivery count to **2**. That count is how Redis spots a poison message: "once the deliveries counter reaches a given large number that you chose, it is probably wiser to put such messages in another stream". Redis has no dead-letter stream of its own; the consumer that sees a high count moves the entry, like a Kafka dead-letter topic you build ([[consumer-patterns]]). Redis 8.4 added a `CLAIM min-idle-time` option to `XREADGROUP` itself, and 8.8 added `XNACK` to hand an entry back on purpose, both taught in the Redis course.

## Several groups, one stream

Two groups on one stream each get every entry, as two Kafka groups on one topic do:

```console runnable
$ redis-cli XGROUP CREATE jobs audit 0
OK

$ redis-cli XREADGROUP GROUP audit reader COUNT 10 STREAMS jobs '>' | grep -c 'job-'
4
```

`audit` read all four jobs although `workers` had them already. Each group has its own last-delivered ID and its own PEL.

## Trimming: by count, not by time

A Kafka topic keeps records by time or size and deletes whole segments ([[the-log-on-disk]]). A Redis stream lives in memory and keeps everything until it is trimmed, most often on the way in, with `MAXLEN` on `XADD`:

```console runnable
$ for n in 1 2 3 4 5; do redis-cli XADD temps MAXLEN 3 '*' c $n > /dev/null; done

$ redis-cli XLEN temps
(integer) 3

$ redis-cli XRANGE temps - + | awk 'NR%3==0'
3
4
5
```

- **`MAXLEN 3`**: after appending, remove the oldest entries until 3 are left. Written plainly it is exact, the same as `MAXLEN = 3`.
- **`XLEN`**: the number of entries, 3: the newest three, `c` 3, 4 and 5.
- **`| awk 'NR%3==0'`**: into a pipe, `redis-cli` prints raw, one value per line: an ID, a field name, a value for each entry. Every third line is a value.

Exact trimming costs work on every append. `~` lets Redis trim only whole internal nodes, "more efficient, may leave slightly more entries than the threshold":

```console runnable
$ for n in $(seq 1 1000); do echo "XADD sensor MAXLEN ~ 100 * v $n"; done | redis-cli > /dev/null

$ redis-cli XLEN sensor
(integer) 100
```

- **`| redis-cli`**: `redis-cli` reads commands from its input, one per line, and sends them all on one connection, much faster than a thousand `redis-cli` processes.
- **`MAXLEN ~ 100`**: keep at least 100, trimming whole nodes. A node holds up to 100 entries by default (`stream-node-max-entries`), or 4096 bytes (`stream-node-max-bytes`), and entries this small reach the count first. Redis drops the oldest node only when at least 100 entries would be left without it, so the length is anywhere from 100 to just under 200.
- **`(integer) 100`**: exact this time, because 1000 appends fill exactly ten nodes and the trim kept the newest one whole. After 1050 appends the same command would leave 150: the last full node plus the 50 in the new one.

`XTRIM` trims without adding, with the same options, and `MINID` trims by ID, so by time, which is the nearest Redis comes to `retention.ms`. Since Redis 8.2, `ACKED` trims only entries every group has acknowledged; by default (`KEEPREF`) trimming does not care, and a pending entry can be trimmed from under its consumer.

## Durability

The Redis docs are plain about it: a stream is "asynchronously replicated to replicas and persisted into AOF and RDB files", like any key. So:

- "AOF must be used with a strong fsync policy if persistence of messages is important".
- "after a failover something can be missing", and `WAIT` makes loss "very unlikely" but Sentinel and Cluster failover is *best effort*.

Kafka writes every record to disk on each replica and, with `acks=all` and `min.insync.replicas` ([[delivery-guarantees]]), does not acknowledge a write until the in-sync replicas have it. Redis acknowledges an `XADD` from memory on one server.

## Side by side

| | Redis stream with a consumer group | Kafka topic with a consumer group |
| --- | --- | --- |
| Unit | one key on one server | partitions spread over brokers |
| Where it lives | memory, saved by RDB or AOF | disk, replicated to followers |
| Who gets an entry | whichever consumer asks next | the member that owns its partition |
| Consumers per stream or partition | any number | one per partition |
| Order across consumers | none | per partition, so per key |
| Progress | last-delivered ID plus a PEL of every unacked entry | one committed offset per partition |
| Acknowledge | `XACK` per entry | commit an offset |
| A dead consumer | its entries wait until claimed (`XAUTOCLAIM`) | its partitions move in a rebalance |
| Retries counted | delivery count per entry | no (a share group counts) |
| Retention | `MAXLEN`, `MINID`, `XTRIM`, by count or ID | `retention.ms`, `retention.bytes`, compaction |
| Replay | `XRANGE`, or a new group from `0` | seek, or a new group from earliest |

**Pick Redis Streams** when the application already runs Redis, the stream fits in memory, latency matters more than durability, and a small worker pool should share jobs with per-entry acks and claims. **Pick Kafka** when the log must survive a broker's loss without trusting an fsync policy, grows past memory, needs order per key at scale, or feeds many systems through Connect and Streams.

## Clean up

```console runnable
$ redis-cli DEL clicks jobs temps sensor
(integer) 4
```

```mistakes
- **Leaving `>` unquoted.** The shell takes it as a redirection and writes a file named after the next word.
- **Expecting a dead consumer's entries to move by themselves.** They stay in its PEL until XCLAIM, XAUTOCLAIM or XREADGROUP CLAIM takes them.
- **Expecting order with several consumers in one group.** Entries go to whoever asks; use one stream per consumer, or one key per shard, for order.
- **Reading XACK as delete.** The entry stays in the stream until it is trimmed or deleted.
- **Using MAXLEN ~ and expecting the exact length.** It keeps at least the threshold and trims whole nodes.
- **Trimming without ACKED and assuming pending work survives.** By default trimming ignores the PEL.
- **Treating a stream as durable as a Kafka topic.** It is in memory, saved by RDB or AOF, and replicated asynchronously.
```

## Practice

```quiz
id: rs-gt
question: What does the ID > mean in XREADGROUP?
options:
  - Every entry in the stream
  - text: Entries never delivered to any consumer of this group
    correct: true
  - This consumer's pending entries
  - The newest entry only
explain: Any other ID, such as 0, reads this consumer's own pending entries instead.
```

```quiz
id: rs-scale
question: One Redis stream has a consumer group with five consumers. How many get work?
options:
  - One, as with a one-partition Kafka topic
  - text: All five; each entry goes to whichever consumer asks next
    correct: true
  - Five, but only if the stream has five partitions
  - Only those created with XGROUP CREATECONSUMER
explain: Redis groups do not split by partition. The cost is order across consumers.
```

```quiz
id: rs-pel
question: What does a Redis consumer group track that a Kafka consumer group does not?
options:
  - The group's position
  - text: Every delivered but unacknowledged entry, with its owner, idle time and delivery count
    correct: true
  - The number of consumers
  - The stream's length
explain: A Kafka group keeps one committed offset per partition.
```

```quiz
id: rs-claim
question: A consumer crashed holding three entries. What makes another consumer process them?
options:
  - A rebalance, after the session timeout
  - They are redelivered when the consumer's connection closes
  - text: Another consumer claims them, with XAUTOCLAIM, XCLAIM or XREADGROUP CLAIM
    correct: true
  - XACK from the crashed consumer's name
explain: Redis never moves pending entries on its own; claiming also raises their delivery count.
```

```quiz
id: rs-maxlen
question: Which XADD keeps the stream at exactly 1000 entries?
options:
  - text: XADD s MAXLEN 1000 * f v
    correct: true
  - XADD s MAXLEN ~ 1000 * f v
  - XADD s MINID 1000 * f v
  - XADD s LIMIT 1000 * f v
explain: Without an operator MAXLEN is exact (=); ~ trims whole nodes and may leave more.
```

```quiz
id: rs-durable
question: Which is true of a Redis stream's durability by default?
options:
  - Each XADD is on disk on a majority of replicas before it is acknowledged
  - text: It is replicated asynchronously and saved by RDB or AOF, so a failover can lose recent entries
    correct: true
  - Streams are never persisted
  - It is as durable as acks=all in Kafka
explain: The Redis docs recommend AOF with a strong fsync policy, and WAIT for replicas.
```

```task
id: rs-rescue
title: Rescue a crashed consumer's work
goal: |
  The stream `uploads` has a consumer group `scanners`. The consumer `crashed` holds three pending entries, `1-0`, `2-0` and `3-0`, idle for ten minutes. As the consumer **`rescuer`**, claim every entry of `scanners` idle for at least **60000** ms with `XAUTOCLAIM`, then acknowledge `2-0` and `3-0`. Leave `1-0` pending with `rescuer`: it is the one that keeps failing.
setup: |
  redis-cli DEL uploads >/dev/null
  for n in 1 2 3; do redis-cli XADD uploads $n-0 file f$n.png >/dev/null; done
  redis-cli XGROUP CREATE uploads scanners 0 >/dev/null
  redis-cli XREADGROUP GROUP scanners crashed STREAMS uploads '>' >/dev/null
  redis-cli XCLAIM uploads scanners crashed 0 1-0 2-0 3-0 IDLE 600000 RETRYCOUNT 1 JUSTID >/dev/null
hints:
  - "`redis-cli XAUTOCLAIM uploads scanners rescuer 60000 0-0`"
  - "`redis-cli XACK uploads scanners 2-0 3-0`"
checks:
  - name: only 1-0 is pending, with rescuer, delivered twice
    run: redis-cli XPENDING uploads scanners - + 10 | awk 'NR%4==1 {id=$0} NR%4==2 {c=$0} NR%4==0 {print id, c, $0}'
    expect: 1-0 rescuer 2
  - name: the stream still holds all three entries
    run: redis-cli XLEN uploads
    expect: "3"
solution: |
  redis-cli XAUTOCLAIM uploads scanners rescuer 60000 0-0
  redis-cli XACK uploads scanners 2-0 3-0
```

```task
id: rs-cap
title: A capped stream
goal: |
  Append the readings `r` = 1 to 20, in order, one `XADD` each with a server-chosen ID, to the stream `readings`, so that it ends holding **exactly** the newest 5 of them.
setup: |
  redis-cli DEL readings >/dev/null
hints:
  - "`MAXLEN 5` on each `XADD` is exact; `MAXLEN ~ 5` is not."
  - "`for n in $(seq 1 20); do redis-cli XADD readings MAXLEN 5 '*' r $n > /dev/null; done`"
checks:
  - name: readings holds 5 entries
    run: redis-cli XLEN readings
    expect: "5"
  - name: they are readings 16 to 20
    run: redis-cli XRANGE readings - + | awk 'NR%3==0' | tr '\n' ' '
    expect: 16 17 18 19 20
solution: |
  for n in $(seq 1 20); do redis-cli XADD readings MAXLEN 5 '*' r $n > /dev/null; done
```
