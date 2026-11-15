---
id: offsets-and-shutdown
title: Commits, seeks, pauses and shutdown
summary: "Automatic commits store an offset when eachMessage returns and commit every five seconds, so a crash repeats the records since the last commit. Turn them off and commit with commitOffsets after the work is done, crash a consumer between the work and the commit to see a record processed twice, move a partition with seek(), hold one back with pause() and resume(), and stop on SIGTERM so the member leaves the group at once instead of after its session timeout."
minutes: 40
objectives:
  - Say when the client stores and commits offsets automatically, and what a crash between commits repeats
  - Commit by hand with `enable.auto.commit` false and `commitOffsets`, committing the next offset to read
  - Show a crash between processing and committing, and read the group's position with `kafka-consumer-groups.sh`
  - Move a partition with `seek()`, before or after it is assigned
  - Pause and resume a partition from inside `eachMessage`
  - Shut a consumer down on SIGINT and SIGTERM, and compare a clean leave with a killed member
sources:
  - title: "confluent-kafka-javascript 1.11.0: INTRODUCTION.md, committing, pausing and seeking"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md
  - title: "confluent-kafka-javascript 1.11.0: MIGRATION.md, consumer changes"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md
  - title: "confluent-kafka-javascript 1.11.0: lib/kafkajs/_consumer.js"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_consumer.js
  - title: "confluent-kafka-javascript 1.11.0: CHANGELOG.md"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/CHANGELOG.md
  - title: "librdkafka 2.16.0: CONFIGURATION.md"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md
  - title: "Node.js: process signal events"
    url: https://nodejs.org/api/process.html#signal-events
---

## Automatic commits

By default the client commits for you. What it commits, from the INTRODUCTION: "every 5000ms, the last successfully processed offset (that is, for which `eachMessage` ran to completion) for each partition is committed to the broker. Disconnecting the consumer or a rebalance also causes offsets to be committed" ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#committing-offsets)). So a record is never committed before your function has finished with it, and since 1.10.1 the client also counts a record as the last one consumed "only after processing `eachMessage` or resolving offsets in `eachBatch`, at the same time when it's stored for being committed" ([CHANGELOG.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/CHANGELOG.md)).

That is at-least-once, with a window: a consumer killed four seconds after its last commit has processed four seconds of records that nobody committed, and whoever takes the partition over processes them again. [[consumer-groups]] showed the window with the console consumer. When the work has an effect outside Kafka, a payment or an email, you want to say exactly when a record counts as done. That is a manual commit.

## Committing by hand

With **`enable.auto.commit: false`** the client stores offsets as before but never sends them by itself, and the program calls **`commitOffsets`**:

```sh runnable
mkdir -p ~/lab/clients
```

```sh runnable
cat > ~/lab/clients/careful.mts <<'EOF'
// careful.mts TOPIC GROUP COUNT [CRASH_AT]: read COUNT records of TOPIC in GROUP with
// automatic commits off. Each record is processed (appended to ~/lab/clients/processed.txt)
// and then committed. With CRASH_AT, the program dies right after processing the record at
// that offset, before committing it.
import { appendFileSync } from 'node:fs';
import { homedir } from 'node:os';
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [topic, group, count, crashAt] = process.argv.slice(2);
const want = Number(count);
const out = `${homedir()}/lab/clients/processed.txt`;

const consumer = new Kafka().consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': group,
  'auto.offset.reset': 'earliest',
  'enable.auto.commit': false,
  // short, so that a member that died is dropped from the group after 6 seconds, not 45
  'session.timeout.ms': 6000,
  'log_level': 4,
});

let seen = 0;
let finish = () => {};
const finished = new Promise<void>((resolve) => { finish = resolve; });
const deadline = setTimeout(() => {
  console.error(`gave up after ${seen} of ${want} records`);
  process.exit(1);
}, 30000);

await consumer.connect();
await consumer.subscribe({ topics: [topic] });
await consumer.run({
  eachMessage: async ({ topic, partition, message }) => {
    appendFileSync(out, `${message.value?.toString()}\n`);
    console.log(`processed p${partition} offset ${message.offset}`);
    if (message.offset === crashAt) {
      console.log('crash before the commit');
      process.exit(1);
    }
    // commit the next offset to read, not the one just processed
    await consumer.commitOffsets([{ topic, partition, offset: String(Number(message.offset) + 1) }]);
    seen++;
    if (seen === want) finish();
  },
});
await finished;
clearTimeout(deadline);
await consumer.disconnect();
EOF
```

- **`commitOffsets([{ topic, partition, offset }])`** commits the given offsets and resolves when the coordinator has stored them. **The offset is the next record to read**, one more than the record just processed: "Kafka expects the offsets as 'the next offset to read', not 'the last offset processed'" ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#committing-offsets)). Offsets are strings. If the commit fails, the promise rejects, `eachMessage` throws, and the record comes again.
- **`commitOffsets()`** with no argument commits every offset processed so far, for all assigned partitions: the cheaper way to commit every few records or seconds instead of after each one.
- The order in `eachMessage` is the point: **work first, then commit**. A crash between the two repeats the record; the other order would lose it.
- **`'session.timeout.ms': 6000`**, the lowest the broker allows by default (`group.min.session.timeout.ms`), so that a crashed member is dropped from the group quickly in this lesson.
- **`process.exit(1)`** at `CRASH_AT` ends the program at once: no commit, no `disconnect()`, no goodbye to the coordinator, like a crash.

Five records on a one-partition topic, and a run that crashes after processing offset 2:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic ledger --partitions 1
Created topic ledger.

$ printf 'a\nb\nc\nd\ne\n' | kcat -b localhost:9092 -P -t ledger

$ node ~/lab/clients/careful.mts ledger accounting 5 2
processed p0 offset 0
processed p0 offset 1
processed p0 offset 2
crash before the commit

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group accounting --state 2>/dev/null | grep -Eq 'Empty +0$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group accounting 2>/dev/null

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
accounting      ledger          0          2               5               3               -               -               -
```

The crashed member stayed in the group until its 6-second session ran out; the `until` loop waits for the group to be `Empty`, and gives up after 60 tries so a missing state cannot hang the lab. Then the position: **2**, the commit made after offset 1. Offset 2 was processed, its line is in the file, but it was never committed. Run the consumer again, without a crash:

```console runnable
$ node ~/lab/clients/careful.mts ledger accounting 3
processed p0 offset 2
processed p0 offset 3
processed p0 offset 4

$ cat ~/lab/clients/processed.txt
a
b
c
c
d
e

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group accounting 2>/dev/null

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
accounting      ledger          0          5               5               0               -               -               -
```

`c` was processed twice. Nothing was lost and the group finished at 5, but the work behind offset 2 ran twice: at-least-once, exactly as promised. Manual commits shrink the window to one record; they do not close it. The work itself has to tolerate a repeat, which the last lesson of this module builds.

Two more facts about manual offsets in this client:

- **Rebalances.** With automatic commits, the client commits before giving partitions up. With manual commits it does not: "If you are manually handling offsets, make sure to set up a `rebalance_cb` and commit offsets in case of `ERR__REVOKE_PARTITIONS`" ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#committing-offsets)). Committing after every record, as here, leaves nothing to commit at that point.
- **`consumer.committed()`** reads the group's committed offsets for the assigned partitions, the same numbers as `CURRENT-OFFSET`.

## Seeking

**`seek({ topic, partition, offset })`** moves the consumer's position in one partition. The offset is a string: a number, or `'-2'` for the earliest offset still stored. 1.11.0 refuses other negative values, `'-1'` among them, with `Offset must be >= 0, or a special value.` If the partition is assigned the move is immediate; if not, "the seek is persisted in the library, and if that partition is assigned to the consumer at a later point through a rebalance, it's seeked then". And "If `enable.auto.commit` is `true` (it is by default), then seeking to an offset also causes a commit to the broker with that offset" ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#pausing-and-seeking)).

```sh runnable
cat > ~/lab/clients/replay.mts <<'EOF'
// replay.mts TOPIC GROUP OFFSET COUNT: join GROUP, move partition 0 of TOPIC to OFFSET
// with seek(), and print COUNT records from there
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [topic, group, offset, count] = process.argv.slice(2);
const want = Number(count);

const consumer = new Kafka().consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': group,
  'auto.offset.reset': 'earliest',
  'log_level': 4,
});

let seen = 0;
let finish = () => {};
const finished = new Promise<void>((resolve) => { finish = resolve; });
const deadline = setTimeout(() => {
  console.error(`gave up after ${seen} of ${want} records`);
  process.exit(1);
}, 30000);

await consumer.connect();
await consumer.subscribe({ topics: [topic] });
// partition 0 is not assigned yet: the client keeps the seek and applies it on assignment
consumer.seek({ topic, partition: 0, offset });
await consumer.run({
  eachMessage: async ({ partition, message }) => {
    console.log(`p${partition} offset ${message.offset} ${message.value?.toString()}`);
    seen++;
    if (seen === want) finish();
  },
});
await finished;
clearTimeout(deadline);
await consumer.disconnect();
EOF
```

The seek is called before `run()`, when nothing is assigned yet, so the client keeps it and applies it once the group gives the program partition 0. KafkaJS required `run()` first; this client lifted that restriction.

```console runnable
$ node ~/lab/clients/replay.mts ledger auditors 1 2
p0 offset 1 b
p0 offset 2 c

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group auditors 2>/dev/null | awk '$1=="auditors" {print $3, $4, $5, $6}'
0 3 5 2
```

The new group `auditors` would have started at 0 (`auto.offset.reset` is `earliest`); the seek started it at 1 instead. It read two records and committed 3 on the way out. `awk` keeps the partition, current offset, end and lag. To move a group's offsets while it is stopped, `kafka-consumer-groups.sh --reset-offsets` from [[consumer-groups]] does it without code; `seek()` is for a running program that decides for itself, for instance to reprocess from a known good offset.

## Pausing a partition

**`pause([{ topic, partitions }])`** stops fetching for those partitions until **`resume()`**; it returns a function that resumes exactly what it paused. Inside `eachMessage`, the payload's own **`pause()`** pauses the partition of the current record. Partitions must be assigned to be paused, so it is called when `consumer.assignment()` is not empty or from inside the callback ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#consumer)). The use is back-pressure: a downstream service is slow or down, so stop taking its partition's records rather than fail them, and keep the others flowing.

The worker below pauses its partition for three seconds when it reads a record whose value is `pause`, and shuts down cleanly on a signal:

```sh runnable
cat > ~/lab/clients/worker.mts <<'EOF'
// worker.mts TOPIC GROUP: print the records of TOPIC as a member of GROUP until SIGINT or
// SIGTERM, then leave the group cleanly. A record whose value is "pause" pauses its
// partition for 3 seconds. The worker also stops by itself after 120 seconds.
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [topic, group] = process.argv.slice(2);
const t0 = Date.now();
const at = () => `${((Date.now() - t0) / 1000).toFixed(1)}s`;

const consumer = new Kafka().consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': group,
  'auto.offset.reset': 'earliest',
  'log_level': 4,
});

let stopping = false;
async function shutdown(reason: string) {
  if (stopping) return;
  stopping = true;
  console.log(`${at()} ${reason}: leaving the group`);
  await consumer.disconnect();
  console.log(`${at()} disconnected`);
  process.exit(0);
}
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
setTimeout(() => shutdown('time limit'), 120000);

await consumer.connect();
await consumer.subscribe({ topics: [topic] });
await consumer.run({
  eachMessage: async ({ partition, message, pause }) => {
    const value = message.value?.toString();
    console.log(`${at()} p${partition} offset ${message.offset}: ${value}`);
    if (value === 'pause') {
      const resume = pause();
      console.log(`${at()} paused p${partition}`);
      setTimeout(() => {
        console.log(`${at()} resuming p${partition}`);
        resume();
      }, 3000);
    }
  },
});
console.log(`${at()} running`);
EOF
```

- **`pause()`** from the payload returns **`resume`**; a timer calls it three seconds later. The `pause` record itself was processed: the pause applies to the records after it.
- **`process.on('SIGINT', ...)`** and **`'SIGTERM'`** replace Node's default, which is to die at once ([process signal events](https://nodejs.org/api/process.html#signal-events)). SIGINT is Ctrl-C in a terminal; SIGTERM is what `kill`, systemd, Docker and Kubernetes send to stop a process. Handle both.
- **`shutdown`** calls **`disconnect()`**, which waits for the current `eachMessage` to finish, commits, and leaves the group, then exits. The `stopping` flag makes a second signal harmless.
- **`at()`** prints the seconds since the start, so the pause shows in the log.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic jobs --partitions 1
Created topic jobs.

$ node ~/lab/clients/worker.mts jobs workers > ~/lab/clients/worker.log &

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ printf 'j1\npause\nj2\nj3\n' | kcat -b localhost:9092 -P -t jobs

$ i=0; until grep -q ': j3' ~/lab/clients/worker.log || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/clients/worker.log
0.1s running
3.7s p0 offset 0: j1
3.7s p0 offset 1: pause
3.7s paused p0
6.7s resuming p0
6.7s p0 offset 2: j2
6.7s p0 offset 3: j3
```

The first loop waits for the worker to be the group's one member, the second for `j3` to show in `worker.log`; they give up after 60 and 30 tries, so neither can hang the lab. `running` comes first because `run()` resolves once the loop has started, before any record. Then `j1` and `pause`, and three seconds of nothing for partition 0, though `j2` and `j3` were already on the broker. Now stop it the way a supervisor would:

```console runnable
$ kill -TERM $!; wait; tail -2 ~/lab/clients/worker.log
7.7s SIGTERM: leaving the group
7.7s disconnected

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers --state 2>/dev/null

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
workers         localhost:9092  (1)       -                    Empty                0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers 2>/dev/null | awk '$1=="workers" {print $3, $4, $5, $6}'
0 4 4 0
```

`$!` is the process id of the last background command, the worker; `wait` waits for it to end. **The group was `Empty` at once**, and the commit covered all four records. An empty group has no assignment, so `ASSIGNMENT-STRATEGY` shows `-`. Compare the crash above: a member that dies holds its partitions until `session.timeout.ms` has passed, 45 seconds by default, and during that time nobody reads them. A clean shutdown hands them over immediately, which is why every consumer that runs as a service handles SIGTERM.

```mistakes
- **Committing the offset of the record just processed.** The committed offset is the next one to read: commit `offset + 1`.
- **Committing before the work.** A crash after the commit loses the record; work first, then commit.
- **Turning off automatic commits and never committing.** The group never moves, and a restart reprocesses everything.
- **Expecting manual commits to give exactly-once.** A crash between the work and the commit repeats the record; make the work idempotent.
- **Stopping consumers with SIGKILL, or not handling SIGTERM.** The member keeps its partitions until its session times out.
- **Forgetting that `seek()` commits when auto commit is on.** A seek backwards moves the group's committed position too.
```

## Practice

```quiz
id: os-next
question: "A program has processed the record at offset 41 of partition 2 and commits by hand. Which offset does it commit?"
options:
  - "'41'"
  - text: "'42'"
    correct: true
  - "'40'"
  - "'-1'"
explain: The committed offset is the next one to read.
```

```quiz
id: os-crash
question: "With automatic commits, a consumer is killed with SIGKILL 3 seconds after the last commit. What happens to the records it processed in those 3 seconds?"
options:
  - They are lost
  - text: The member that takes the partition processes them again
    correct: true
  - They were committed on exit
  - The broker marks them as processed
explain: No commit covered them, so the group's position is still before them.
```

```quiz
id: os-order
question: Which order in `eachMessage` gives at-least-once delivery with manual commits?
options:
  - text: Do the work, then commit offset + 1
    correct: true
  - Commit offset + 1, then do the work
  - Commit, work, commit again
  - The order does not matter
explain: Committing first means a crash in the work loses the record.
```

```quiz
id: os-sigterm
question: Why handle SIGTERM in a consumer service?
options:
  - SIGTERM cannot be ignored otherwise
  - text: So `disconnect()` commits and leaves the group at once, instead of the partitions waiting out the session timeout
    correct: true
  - So librdkafka can flush the producer
  - It is required by the KIP-848 protocol
explain: Supervisors such as systemd, Docker and Kubernetes stop a process with SIGTERM.
```

```quiz
id: os-seek-unassigned
question: "A program calls `seek()` for a partition before `run()`, while nothing is assigned. What happens?"
options:
  - It throws, because the partition is not assigned
  - text: The client keeps the seek and applies it when the partition is assigned
    correct: true
  - The seek is ignored
  - It seeks every partition of the topic
explain: KafkaJS required run() first; this client does not.
```

```task
id: os-four
title: Commit four, by hand
goal: |
  The topic `refunds` holds six records, `r1` to `r6`. With `~/lab/clients/careful.mts`, process exactly the first four in the group `refunds-app`, so that the group's committed offset is 4 and `~/lab/clients/processed.txt` lists `r1` to `r4`, once each.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  @include shared/consumers.sh
  stop_programs
  drop_group refunds-app
  fresh_topic refunds 1
  rm -f /home/learner/lab/clients/processed.txt
  printf 'r1\nr2\nr3\nr4\nr5\nr6\n' | kcat -b localhost:9092 -P -t refunds
hints:
  - "`careful.mts TOPIC GROUP COUNT` commits after each record and stops after COUNT."
checks:
  - name: refunds-app committed offset 4, with 2 records left
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group refunds-app 2>/dev/null | awk '$1=="refunds-app" {print $4, $6}'
    expect: "4 2"
    within: 30
  - name: processed.txt lists r1 to r4
    run: cat /home/learner/lab/clients/processed.txt
    expect: |
      r1
      r2
      r3
      r4
solution: |
  node ~/lab/clients/careful.mts refunds refunds-app 4
```

```task
id: os-clean-stop
title: Stop a worker cleanly
goal: |
  Run `~/lab/clients/worker.mts` in the background on the topic `alerts` in the group `pagers`, writing its output to `~/lab/clients/pagers.log`. Once it is a member, send three records to `alerts`, wait until the worker has printed all three, then stop it with SIGTERM and wait for it to exit.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  @include shared/consumers.sh
  stop_programs
  drop_group pagers
  fresh_topic alerts 1
  rm -f /home/learner/lab/clients/pagers.log
hints:
  - "`node ~/lab/clients/worker.mts alerts pagers > ~/lab/clients/pagers.log &`, then wait for the group to be `Stable` with a bounded `until` loop."
  - "`kill -TERM $!` sends SIGTERM to the last background job; `wait` waits for it."
checks:
  - name: the worker left on SIGTERM and disconnected
    run: |
      grep -c 'SIGTERM: leaving the group\|disconnected' /home/learner/lab/clients/pagers.log
    expect: "2"
  - name: the group is empty, with nothing left to read
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pagers 2>/dev/null | awk '$1=="pagers" {print $4, $6, $7}'
    expect: "3 0 -"
    within: 15
solution: |
  node ~/lab/clients/worker.mts alerts pagers > ~/lab/clients/pagers.log &
  i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pagers --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  printf 'a1\na2\na3\n' | kcat -b localhost:9092 -P -t alerts
  i=0; until grep -q 'offset 2:' ~/lab/clients/pagers.log || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
  kill -TERM $!; wait
```
