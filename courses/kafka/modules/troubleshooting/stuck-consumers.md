---
id: stuck-consumers
title: Stuck and slow consumers
summary: "Lag that only grows is the consumer side's page. Three drills on the single node find three different causes behind the same symptom: a member that froze and still holds its partitions until its session times out, a member that is alive but stopped polling past max.poll.interval.ms and left its group, and a poison record that a worker fails on at the same offset every time. Each is told apart with kafka-consumer-groups.sh --describe, --members --verbose and --state, the client's own log and kcat, and each has its own fix."
minutes: 45
objectives:
  - Tell a stuck consumer from a slow one by two looks at `CURRENT-OFFSET` and `LAG`
  - Find a frozen member with `--members --verbose`, watch the coordinator remove it after `session.timeout.ms`, and read the line it writes in `server.log`
  - "Recognise a member that stopped polling: alive, out of the group, and the client's \"consumer poll timeout has expired\" warning"
  - Explain how such members cause a rebalance loop, and the settings and code changes that end one
  - Find a poison record from the stuck offset, read it with kcat, park it in a dead-letter topic and skip it with `--reset-offsets`
sources:
  - title: "Basic Kafka operations: checking consumer position"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Consumer configs: max.poll.interval.ms, max.poll.records, session.timeout.ms"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Monitoring: consumer fetch and coordinator metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "AbstractCoordinator.java in Kafka 4.4 (the poll-timeout warning)"
    url: https://github.com/apache/kafka/blob/4.4/clients/src/main/java/org/apache/kafka/clients/consumer/internals/AbstractCoordinator.java
---

## One symptom, three causes

Someone says "the billing consumer is behind". [[consumer-groups]] showed what to look at first: `kafka-consumer-groups.sh --describe`, twice, a little apart. Lag that grows and then shrinks is a **slow** consumer: it keeps up on average, or will once traffic drops, and the fix is capacity (more partitions and members, faster processing). Lag that only grows, with a `CURRENT-OFFSET` that does not move, is a **stuck** one, and stuck has several causes that look the same from the table. This lesson works three of them.

| What you see | Likely cause | Where the proof is |
| --- | --- | --- |
| member listed, offsets frozen on all its partitions | the process is frozen (GC pause, paused VM, SIGSTOP, deadlock) | `--members`, then the coordinator removing it after `session.timeout.ms` |
| process alive, but not a member; the group rebalances | it stopped calling `poll()` for longer than `max.poll.interval.ms` | the client log's "consumer poll timeout has expired" |
| group fine, one partition's offset stuck at one value run after run | a record the code cannot handle: a poison record | the application's error, and the record at that offset |

Make the lesson's folder:

```console runnable
$ mkdir -p ~/lab/stuck
```

## Drill 1: a frozen member

A topic with three partitions, and a producer writing one record a second for 90 seconds in the background:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 3
Created topic events.

$ (for i in $(seq 1 90); do echo "e$i"; sleep 1; done | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic events 2>/dev/null) &
```

The parentheses run the loop and the producer in a subshell, and `&` puts it in the background; it ends on its own once the 90 lines are written. Now the consumer, group `billing`, with a 30-second session timeout instead of the default 45: long enough to look at the group twice while the member is frozen, short enough to wait out. Its output and its log go to files, and `B=$!` keeps its process ID:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group billing --command-property session.timeout.ms=30000 --timeout-ms 60000 > ~/lab/stuck/billing.out 2> ~/lab/stuck/billing.log &

$ B=$!

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing --state 2>/dev/null | grep -q Stable || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ head -n 1 ~/lab/stuck/billing.log | cut -c1-90
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer
```

The first line of the client log is a notice, not an error: the console consumer still uses the classic group protocol by default, and points at the new one, KIP-848, which [[rebalancing]] covered. The wait loop asks for the group's state once a second until it is `Stable`, and gives up after 60 tries so a missing state cannot hang the lab.

Now freeze the consumer. `kill -STOP` suspends a process: it keeps its memory and sockets but runs no code at all, no polling and no heartbeats. That is what a long garbage-collection pause, a paused virtual machine or a host that stopped scheduling looks like from outside. First a wait for the consumer's first commit, so that the group has offsets to show: the `awk` test passes once a `billing` row has a number in `CURRENT-OFFSET`, the fourth column, and the loop gives up after 60 tries:

```console runnable
$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" && $4 ~ /^[0-9]+$/ {f=1} END {exit !f}' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kill -STOP $B

$ ps -o pid,stat,comm -p $B
  PID STAT COMMAND
85480 Tl   java
```

`ps -o pid,stat,comm` prints the process ID, its state and its command name. `T` in `STAT` is "stopped" (the `l` after it means the process has several threads, as every JVM does). Look at the group twice, five seconds apart:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk 'NF {print $3, $4, $5, $6}'
PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
0 0 0 0
1 0 0 0
2 21 26 5

$ sleep 5; kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk 'NF {print $3, $4, $5, $6}'
PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
0 0 0 0
1 0 0 0
2 21 35 14

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing --members --verbose

GROUP           CONSUMER-ID                                           HOST            CLIENT-ID        #PARTITIONS     CURRENT-EPOCH   CURRENT-ASSIGNMENT   TARGET-EPOCH    TARGET-ASSIGNMENT   
billing         console-consumer-24f3aaf2-d570-4f4f-90b8-d09d6b542f37 /127.0.0.1      console-consumer 3               -               events:0,1,2         -               -                   
```

The `awk` program keeps the partition, committed offset, log end and lag of each non-empty line (`NF`, the number of fields, is 0 on a blank one). `LOG-END-OFFSET` shows where the producer's records go: all to partition 2 so far, since a producer sends keyless records to one partition until it has sent `batch.size` bytes there. The consumer committed 0 for the two empty partitions and 21 for partition 2, its last commit before the freeze; the console consumer commits every 5 seconds (`auto.commit.interval.ms`).

The second look is the stuck consumer: `CURRENT-OFFSET` is still 21, the log end went from 26 to 35, and the lag from 5 to 14. The looks are more than 5 seconds apart, as each run of the tool starts a JVM and takes a second or two, so the producer wrote nine records in between. And `--members --verbose` still lists the frozen member, with all three partitions, `events:0,1,2`: the coordinator does not know a member is frozen, it only knows heartbeats stopped, and it waits `session.timeout.ms` before acting. Until then the partitions belong to a process that runs no code. The epoch and target columns are for groups on the new consumer protocol; this classic group shows `-` there. The coordinator's log says when it acted:

```console runnable
$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing --state 2>/dev/null | grep -q Empty || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; echo "removed after about $i s more"
removed after about 2 s more

$ grep billing /var/log/kafka/server.log | tail -n 2 | cut -c1-200
[2026-11-15 13:50:24,425] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=9] Preparing to rebalance group billing in state PreparingRebalance with old generation 1 (reason: removing mem
[2026-11-15 13:50:24,426] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=9] Group billing with generation 2 is now empty. (org.apache.kafka.coordinator.group.GroupMetadataManager)

$ grep WARN ~/lab/stuck/billing.log | cut -c1-160
```

The loop found the group `Empty` after two more tries: the looks above had used up most of the 30 seconds. The group coordinator, the broker that owns the group's partition of `__consumer_offsets` (partition 9 here), removed the member "on heartbeat expiration", the end of the reason that `cut` trims, and started a rebalance. With no members left the group is `Empty`, the second line. With several members, the others would now take over the frozen one's partitions, and the lag would drain. This is why a frozen member is a problem for at most `session.timeout.ms`, and why a long session timeout makes the outage longer.

The client's own log has no `WARN` line: a frozen process writes nothing, not even a complaint that it is frozen. The evidence for a freeze comes from outside it, from the group and the coordinator.

Thaw it:

```console runnable
$ kill -CONT $B

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" && $6 != 0 {bad=1} $1=="billing" {seen=1} END {exit !(seen && !bad)}' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; echo "caught up after $i s"
caught up after 7 s

$ grep -c 'WARN' ~/lab/stuck/billing.log
1
```

`kill -CONT` resumes it. Its next heartbeat is refused, because the coordinator no longer knows the member; the client rejoins as a new member and gets its partitions back. It starts again from the group's committed offsets, 21 on partition 2, and reads the records written while it was frozen, so nothing is lost; any it had read after its last commit and before the freeze are read a second time. The `awk` test passes once every row of `billing` has a lag of 0, here after 7 seconds, and the loop gives up after 60 tries. The client's log now holds one `WARN` line, written after it woke up; `grep WARN ~/lab/stuck/billing.log` prints it. Stop it and wait for it to exit:

```console runnable
$ kill $B; wait $B
```

`kill` without a signal sends SIGTERM, which the console consumer handles by closing cleanly, committing and leaving the group.

## Drill 2: alive, but not polling

The second cause looks like the first from the group's side but is the opposite on the machine: the process runs, its heartbeat thread runs, but the code that calls `poll()` is stuck in something slow, a database call with no timeout, a lock, a full output pipe. The Java consumer guards against this with **`max.poll.interval.ms`** (5 minutes by default): if `poll()` is not called again within it, the consumer itself gives up its membership so its partitions go to someone who is working.

Making a console consumer stop polling takes a pipe nobody reads. `sleep 30` never reads its standard input, so once the pipe's buffer (64 KB on Linux) is full, the consumer's next write blocks, and with it the loop that calls `poll()`. A topic with more than 64 KB of records makes sure of that, written by the perf-test tool ([[performance-testing]]):

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic reports --partitions 1
Created topic reports.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic reports --num-records 3000 --record-size 200 --throughput -1 | tail -n 1 | cut -d, -f1
3000 records sent

$ (kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic reports --group reports --from-beginning --command-property max.poll.interval.ms=10000 --timeout-ms 10000 2> ~/lab/stuck/reports.log | sleep 30) &

$ i=0; until grep -q 'poll timeout has expired' ~/lab/stuck/reports.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 1; done; echo "after $i s"
after 17 s
```

3,000 records of 200 bytes are about 600 KB, far more than the pipe holds. `max.poll.interval.ms=10000` shortens the guard to 10 seconds. The loop waits up to 40 seconds for the warning; it came after 17, the 10 seconds plus the consumer's start and its first join (a new group waits `group.initial.rebalance.delay.ms`, 3 seconds, for more members). Now gather the evidence:

```console runnable
$ pgrep -fc '[C]onsoleConsumer.*--group reports'
1

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group reports --state

Consumer group 'reports' has no active members.

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
reports         localhost:9092  (1)       -                    Empty                0

$ grep -o 'consumer poll timeout has expired.*max.poll.records.' ~/lab/stuck/reports.log | head -n 1
consumer poll timeout has expired. This means the time between subsequent calls to poll() was longer than the configured max.poll.interval.ms, which typically implies that the poll loop is spending too much time processing messages. You can address this either by increasing max.poll.interval.ms or by reducing the maximum size of batches returned in poll() with max.poll.records.
```

That is the signature: **one process running, zero members.** `pgrep -fc` counts processes whose command line matches; the `[C]` keeps the pattern from matching `pgrep`'s own shell. `--state` prints `-` for the assignment strategy of a group with no members. The client's log says exactly what happened, in the words of the 4.4 client: its heartbeat thread saw that `poll()` had not been called for longer than `max.poll.interval.ms`, logged this warning, and sent the coordinator a LeaveGroup request.

When the `sleep` ends, the pipe closes, and the console consumer notices that it can no longer write and exits. Wait for it:

```console runnable
$ wait

$ tail -n 1 ~/lab/stuck/reports.log | cut -c1-80
Processed a total of 321 messages
```

When its write fails, the console consumer prints `Unable to write to standard out, closing consumer.` and then the count, its last line. 321 records of about 200 bytes and a newline is the 64 KB the pipe held. `wait` with no argument waits for every background job of this shell, the drill-1 producer too if it is still writing.

### The rebalance loop

One member doing this once costs a rebalance. A group where **every** member does it is a loop: each member's batch takes longer than `max.poll.interval.ms`, so each leaves; the group rebalances; the members rejoin, are handed partitions, poll a batch, take too long again, and leave again. The group spends its time rebalancing, `--describe --state` shows it in `PreparingRebalance` or `CompletingRebalance` whenever you look, lag only grows, and the client logs repeat the warning above. The consumer's `failed-rebalance-rate-per-hour` and `time-between-poll-max` metrics show it from the client side ([monitoring](https://kafka.apache.org/44/operations/monitoring/)).

The fixes, in the order to try them:

1. **Hand `poll()` less work.** `max.poll.records` (500 by default) caps the records one `poll()` returns. Fewer records per batch, less time between polls. The warning itself says so.
2. **Give slow work a timeout.** A call to another service with no timeout is the usual reason a batch takes for ever.
3. **Raise `max.poll.interval.ms`** to what one batch really needs, plus a margin. It costs nothing while things work, and slows the detection of a truly hung consumer.
4. **Move slow work off the polling thread**, pausing partitions (`pause()`/`resume()`) while it runs, so `poll()` keeps being called.

The new consumer protocol (`group.protocol=consumer`, [[rebalancing]]) keeps `max.poll.interval.ms` and its rule, but a member leaving no longer stops the other members' work while the group settles, so a slow member hurts less. Share groups ([[share-groups]]) remove the per-partition ownership altogether.

## Drill 3: a poison record

The third cause is in the data. A worker handles each record and commits after it; one record it cannot handle makes it fail, and because it does not commit past that record, every restart reads the same record and fails again. Here is a small worker, a shell program like the ones in [[consumer-patterns]]: it reads partition 0 of a topic from the group's committed offset with kcat, expects every value to be a whole number, and commits after the last one it handled:

```sh runnable
cat > ~/lab/stuck/worker <<'PROG'
#!/bin/sh
# worker TOPIC GROUP: one pass over partition 0 of TOPIC as the consumer group GROUP.
# Each value must be a whole number; handled values are appended to handled.txt next to
# this program. The pass starts at the group's committed offset and commits the offset
# after the last record it handled. A value that is not a number stops the pass there.
t=$1 g=$2 b=localhost:9092
d=$(dirname "$0")
from=$(kafka-consumer-groups.sh --bootstrap-server $b --describe --group "$g" 2>/dev/null |
  awk -v t="$t" '$2 == t && $3 == 0 && $4 ~ /^[0-9]+$/ {print $4}')
from=${from:-0}
next=$from
kcat -b $b -C -t "$t" -p 0 -o "$from" -e -q -f '%o %s\n' > "$d/batch.txt"
status=0
while read -r o v; do
  case $v in
    ''|*[!0-9]*) echo "worker: cannot parse value '$v' at $t-0 offset $o" >&2; status=1; break ;;
  esac
  echo "$v" >> "$d/handled.txt"
  next=$((o + 1))
done < "$d/batch.txt"
kafka-consumer-groups.sh --bootstrap-server $b --reset-offsets --group "$g" --topic "$t:0" --to-offset "$next" --execute > /dev/null
echo "worker: committed $t-0 at offset $next"
exit $status
PROG
chmod +x ~/lab/stuck/worker
```

Line by line:

- **`t=$1 g=$2`**: the topic and the group, from the command line. `d=$(dirname "$0")` is the folder the program is in, where it keeps its files.
- **`from=...`**: the group's committed offset for partition 0, the fourth column of `--describe`, where the topic is the second and the partition the third. `$4 ~ /^[0-9]+$/` skips a `-` (no commit yet), and `${from:-0}` then starts at 0.
- **`kcat ... -o "$from" -e -q -f '%o %s\n'`**: read from that offset to the current end (`-e`, then exit), quietly (`-q`), printing each record's offset and value.
- **The `while` loop**: for each record, `case` checks the value. `''|*[!0-9]*` matches an empty value or one with any character that is not a digit; then the worker prints an error to stderr, remembers to exit with status 1, and stops. Otherwise it handles the value (appends it to `handled.txt`) and moves `next` past it.
- **`--reset-offsets ... --to-offset "$next" --execute`**: commit, for the group, the offset after the last handled record. A consumer program would call `commitSync()`; the tool writes the same commit for a group with no running members.

Some amounts, one of them written by a buggy producer:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic amounts --partitions 1
Created topic amounts.

$ printf '10\n20\n30\ntwenty\n40\n50\n' | kcat -b localhost:9092 -P -t amounts

$ ~/lab/stuck/worker amounts summer; echo "exit status $?"
worker: cannot parse value 'twenty' at amounts-0 offset 3
worker: committed amounts-0 at offset 3
exit status 1
```

The worker handled three values, failed on the fourth, and committed 3. A supervisor (systemd, Kubernetes) restarts a failed worker, so run it again, as one would:

```console runnable
$ ~/lab/stuck/worker amounts summer; echo "exit status $?"
worker: cannot parse value 'twenty' at amounts-0 offset 3
worker: committed amounts-0 at offset 3
exit status 1

$ echo 60 | kcat -b localhost:9092 -P -t amounts

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group summer 2>/dev/null | awk 'NF {print $2, $3, $4, $5, $6}'
TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
amounts 0 3 7 4
```

**Evidence**: `CURRENT-OFFSET` is 3 run after run while the log grows; the lag climbs with every new record. The group's members come and go normally, so `--state` and `--members` look fine, which is how a poison record differs from the two drills above. The offset says exactly where to look:

```console runnable
$ kcat -b localhost:9092 -C -t amounts -p 0 -o 3 -c 1 -e -q -f 'offset %o, key %k, value %s, timestamp %T\n'
%4|1794750757.328|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
offset 3, key , value twenty, timestamp 1794750722535
```

The `%4|...|CONFWARN|` line is a warning from librdkafka, the library under kcat (level 4): kcat turns on `api.version.request` itself whenever its format prints timestamps or headers (`%T`, `%h`), and the librdkafka it is built on now marks that property deprecated. It changes nothing. `-o 3 -c 1` reads one record starting at offset 3; `-f` prints its offset, key (none here), value and timestamp in milliseconds. **Cause**: a value the worker cannot parse. The timestamp tells you when it was written, which leads to the producer that wrote it.

**Fix**, in two parts. Keep the record, so nothing is lost and someone can deal with it later, in a dead-letter topic with a header saying where it came from; then move the group past it:

```console runnable
$ kcat -b localhost:9092 -C -t amounts -p 0 -o 3 -c 1 -e -q | kcat -b localhost:9092 -P -t amounts.dlt -H orig-topic=amounts -H orig-offset=3

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group summer --topic amounts:0 --to-offset 4 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
summer          amounts         0          4
```

The first kcat reads the bad value; the second writes it to `amounts.dlt` (created on first use, since `auto.create.topics.enable` is on by default) with two headers, `-H name=value`. `--reset-offsets --to-offset 4` sets the group's offset for `amounts:0` to the record after the poison one. It only works while the group has no running members, which is the case between worker runs; with a live group, stop the consumers first or the tool refuses.

**Verification**:

```console runnable
$ ~/lab/stuck/worker amounts summer; echo "exit status $?"
worker: committed amounts-0 at offset 7
exit status 0

$ cat ~/lab/stuck/handled.txt | tr '\n' ' '; echo
10 20 30 40 50 60 

$ kcat -b localhost:9092 -C -t amounts.dlt -e -q -f '%s %h\n'
%4|1794750773.069|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
twenty orig-topic=amounts,orig-offset=3
```

Everything but the poison record handled once, the poison record parked with its origin, and the lag 0. The lasting fix is in code: a consumer should catch a record it cannot handle and send it to the dead-letter topic itself, as [[consumer-patterns]] builds, so that one bad record never stops a partition again.

```mistakes
- **Raising max.poll.interval.ms for a frozen process.** A frozen process sends no heartbeats either; it is the session timeout that removes it. Find out why it froze (GC log, the host).
- **Restarting a worker that fails on a poison record, again and again.** It reads the same record each time; look at the offset it stops at.
- **Skipping a poison record without keeping it.** Copy it to a dead-letter topic or a file first; it is data someone sent.
- **Resetting offsets while the group has running members.** The tool refuses; and a member would overwrite the new offset with its own commit.
- **Calling a long `session.timeout.ms` "safer".** It only delays the moment a dead member's partitions move to a live one.
- **Reading "has no active members" as the cause.** In drill 2 the process was alive; check for it with `pgrep` or your process list.
```

## Practice

```quiz
id: sc-frozen
question: A member is listed in --members with all its partitions, the committed offsets have not moved for a minute, and its process is in state T. What removes it from the group?
options:
  - max.poll.interval.ms
  - text: session.timeout.ms, since a stopped process sends no heartbeats
    correct: true
  - Nothing; it must be killed by hand
  - replica.lag.time.max.ms
explain: The heartbeat thread is stopped too, so the coordinator removes it on heartbeat expiration.
```

```quiz
id: sc-poll
question: A consumer process is running and its log shows "consumer poll timeout has expired". What happened?
options:
  - The broker was slow to answer a fetch
  - text: The code did not call poll() within max.poll.interval.ms, so the client left the group
    correct: true
  - The session timed out because of a network problem
  - The consumer read past the end of the log
explain: The heartbeat thread noticed the stalled poll loop and sent LeaveGroup.
```

```quiz
id: sc-loop
question: Every member of a group takes 7 minutes per batch, max.poll.interval.ms is the default 5 minutes, and the group is always rebalancing. Which change addresses the cause first?
options:
  - Add more members
  - text: Lower max.poll.records, so each poll returns less work
    correct: true
  - Raise session.timeout.ms
  - Add partitions
explain: Fewer records per poll means less time between polls; raising max.poll.interval.ms is the next lever. More members would also time out.
```

```quiz
id: sc-poison
question: One partition's committed offset is 812 on every look, lag grows, and the group's members join and leave normally. What do you read next?
options:
  - The broker's controller.log
  - text: The record at offset 812 of that partition, and the worker's error
    correct: true
  - The topic's retention settings
  - The ISR of the partition
explain: A worker that fails on the same record stops at the same offset every time.
```

```command
id: sc-cmd-members
question: Show the members of the group billing on localhost:9092, with the partitions assigned to each.
accept:
  - kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing --members --verbose
pattern: '^kafka-consumer-groups\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--describe)(?=.*--group billing)(?=.*--members)(?=.*--verbose)(?:--bootstrap-server localhost:9092|--describe|--group billing|--members|--verbose| )+$'
placeholder: kafka-consumer-groups.sh …
```

```task
id: sc-poison-task
title: Unstick the invoices
goal: |
  The worker `~/lab/stuck/worker` handles the topic `invoices` as the group `billing` (run it as `~/lab/stuck/worker invoices billing`), and it has stopped making progress. Find the offset of the record it fails on and write it, as a bare number, to `~/lab/stuck/poison.txt`. Copy that record's value to the topic `invoices.dlt`, move the group past it, and run the worker until `billing` has no lag on `invoices`.
setup: |
  @include shared/node.sh
  @include shared/worker.sh
  default_node
  install_worker /home/learner/lab/stuck
  rm -f /home/learner/lab/stuck/poison.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic invoices.dlt >/dev/null 2>&1 || true
  drop_group billing
  fresh_topic invoices 1
  printf '100\n200\n2OO\n400\n500\n' | kcat -b localhost:9092 -P -t invoices
  /home/learner/lab/stuck/worker invoices billing >/dev/null 2>&1 || true
folder: /home/learner/lab/stuck
hints:
  - "Run the worker once and read its error, or read `CURRENT-OFFSET` in `kafka-consumer-groups.sh --describe --group billing`."
  - "`kcat -b localhost:9092 -C -t invoices -p 0 -o N -c 1 -e -q | kcat -b localhost:9092 -P -t invoices.dlt`"
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group billing --topic invoices:0 --to-offset N --execute`, with N one past the poison record."
checks:
  - name: poison.txt holds the poison record's offset
    run: cat /home/learner/lab/stuck/poison.txt
    expect: "2"
  - name: invoices.dlt holds the poison value
    run: timeout 20 kcat -b localhost:9092 -C -t invoices.dlt -e -q
    expect: 2OO
  - name: billing has no lag on invoices
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" && $2=="invoices" {print $3, $6}'
    expect: "0 0"
    within: 30
  - name: every good invoice was handled once
    run: sort -n /home/learner/lab/stuck/handled.txt | tr '\n' ' '
    expect: "100 200 400 500"
solution: |
  ~/lab/stuck/worker invoices billing
  echo 2 > ~/lab/stuck/poison.txt
  kcat -b localhost:9092 -C -t invoices -p 0 -o 2 -c 1 -e -q | kcat -b localhost:9092 -P -t invoices.dlt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group billing --topic invoices:0 --to-offset 3 --execute
  ~/lab/stuck/worker invoices billing
```
