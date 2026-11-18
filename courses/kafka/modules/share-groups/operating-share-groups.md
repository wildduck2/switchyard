---
id: operating-share-groups
title: Operating share groups
summary: "kafka-share-groups.sh is to share groups what kafka-consumer-groups.sh is to consumer groups: it lists them, describes their share-partitions, members and state, resets and deletes their offsets, and deletes whole groups. This lesson runs every action and option on a small two-partition topic, reads START-OFFSET and LAG, starts a share group from a consumer group's committed offsets (new in 4.4), finds share groups with kafka-groups.sh, and names the metrics that show a share group's health."
minutes: 40
objectives:
  - List share groups with and without their state, and filter them by state
  - Read every column of --describe, --members, --state and their --verbose forms
  - Reset a share group's offsets with --dry-run, --execute and --export, and every reset scenario
  - Start a share group from a consumer group's offsets with --export and --from-file (KIP-1323, Kafka 4.4)
  - Delete a share group's offsets for a topic and delete whole groups, and know why both need an empty group
  - Find share groups with kafka-groups.sh, and name the broker, coordinator and client metrics for share groups
sources:
  - title: "Basic Kafka operations: managing share groups"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "ShareGroupCommand.java (4.4.0), the kafka-share-groups.sh tool"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ShareGroupCommand.java
  - title: "ShareGroupCommandOptions.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ShareGroupCommandOptions.java
  - title: "KIP-1226: Introducing Share Partition Lag Persistence and Retrieval"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1226%3A+Introducing+Share+Partition+Lag+Persistence+and+Retrieval
  - title: "Monitoring: share group monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "Apache Kafka 4.4.0 release announcement"
    url: https://kafka.apache.org/blog/2026/10/22/apache-kafka-4.4.0-release-announcement/
---

## A topic and two groups

The tool "helps to list, describe, delete and manage the offsets of share groups". It needs something to look at: a topic with two partitions and three records in each, read to the end by the share group `reader`, and a second group `idle` that joined and left without reading anything.

```console runnable
$ mkdir -p ~/lab/share-groups

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 2
Created topic events.

$ printf 'e0-a\ne0-b\ne0-c\n' | kcat -b localhost:9092 -P -t events -p 0

$ printf 'e1-a\ne1-b\ne1-c\n' | kcat -b localhost:9092 -P -t events -p 1

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name reader --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group reader.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic events --group reader --timeout-ms 10000 2>/dev/null | wc -l
6

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic events --group idle --timeout-ms 5000 2>/dev/null | wc -l
0
```

`idle` started at the end, by default, and found nothing new.

## Listing

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --list
idle
reader

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --list --state
GROUP           STATE
idle            Empty
reader          Empty

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --list --state Stable
GROUP           STATE
```

- **`--list`**: one share group per line, in the order the broker returns them. Consumer groups do not appear; `kafka-groups.sh` lists every kind (below).
- **`--list --state`**: with each group's state. A share group has three: **`Empty`** (no members), **`Stable`** (members) and **`Dead`** (gone). There are no rebalancing states, because nothing is revoked from anyone.
- **`--list --state Stable`**: only groups in the listed states, comma-separated. Here none.

KIP-932 adds that "Share groups are intentionally more durable than consumer groups": a group becomes Dead only after it has stayed Empty for a configured period and has no persistent state left.

## Describing

`--describe` takes `--group G` (repeatable) or `--all-groups`, and one of three views. **Offsets** is the default (`--offsets` names it):

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
reader          events          0          0             0
reader          events          1          0             0

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader --verbose

GROUP           TOPIC           PARTITION  LEADER-EPOCH  START-OFFSET  LAG
reader          events          0          0             0             0
reader          events          1          0             0             0
```

- **`GROUP`**, **`TOPIC`**, **`PARTITION`**: one row per share-partition, sorted by topic and partition.
- **`START-OFFSET`**: the share-partition start offset. The operations guide: "The start offset is the earliest offset for in-flight records being evaluated for delivery to share consumers. Some records after the start offset may already have completed delivery." Here it says 0 although `reader` finished all three records of each partition: the tool reads the state as last written to `__share_group_state`, and the broker moves the start offset past finished records only after a write, so the written value lags until the next one.
- **`LAG`**: from Kafka 4.2 (KIP-1226): "share-partition lag = (highest offset in the underlying partition log) - (share-partition start offset) + 1 - (in-flight records that are already processed)". It counts records not finished yet, whether waiting or in flight: 0 here, so `reader` is done. "The value is displayed as `-` if the lag is not available."
- **`LEADER-EPOCH`** (`--verbose`): the partition leader's epoch the state was written under, 0 on this single node where the leader never changed.

There is no CURRENT-OFFSET or LOG-END-OFFSET column, as there is for consumer groups: a share group has no single position, only a start offset and per-record state above it. The operations guide adds: "The admin client needs DESCRIBE access to all the topics used in the group." A group with no share-partitions at all, such as `reader` once its offsets are deleted below, prints `Share group 'NAME' has no offset information.` A share-partition that exists but has no start offset written yet still gets a row, with `-` under START-OFFSET and LAG, as `first` showed in the first lesson.

The **members** and **state** views need a live member. Start one in the background, and wait until the group is Stable with it (the loop gives up after 60 tries, so a missing state cannot hang the lab). `reader` has no records left to give it, and `--timeout-ms 60000` keeps it in the group for a minute, long enough for these views and the first reset below:

```console runnable
$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic events --group reader --timeout-ms 60000 > /dev/null 2>&1 &

$ i=0; until kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader --state

GROUP           COORDINATOR (ID)          STATE           #MEMBERS
reader          localhost:9092  (1)       Stable          1

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader --state --verbose

GROUP           COORDINATOR (ID)          STATE           GROUP-EPOCH  ASSIGNMENT-EPOCH  #MEMBERS
reader          localhost:9092  (1)       Stable          5            5                 1

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader --members --verbose

GROUP           CONSUMER-ID            HOST            CLIENT-ID              #PARTITIONS  MEMBER-EPOCH  ASSIGNMENT
reader          KAlvZ7p7QwCxj_rSvEveTA /127.0.0.1      console-share-consumer 2            5             events:0,1
```

- **`COORDINATOR (ID)`**: the broker that is this group's coordinator, and its node id.
- **`GROUP-EPOCH`**: goes up on every change of membership or subscription. **`ASSIGNMENT-EPOCH`**: the epoch of the assignment the coordinator computed last. Equal means the assignment is up to date.
- **`MEMBER-EPOCH`**: the epoch this member's assignment is at.
- **`#PARTITIONS 2`**, **`ASSIGNMENT events:0,1`**: the only member has both partitions; a second member would have them too.

`--members`, `--offsets` and `--state` cannot be combined. `--timeout` (default 30000 ms) bounds each call to the brokers.

## Resetting offsets

`--reset-offsets` moves a group's start offset. The tool's help: "Supports one share group at a time, and instances must be inactive." The member started above is still in the group:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group reader --topic events --to-earliest --dry-run
Share group 'reader' is not empty.

$ wait
```

It refuses, with `Share group 'reader' is not empty.`, and changes nothing: the tool checks the group's state before it plans anything, even for `--dry-run`, and exits. `wait` then returns once the background consumer's minute is up and it has left the group. A running share consumer would go on acknowledging records against the state the reset replaces, and KIP-932 adds that a reset "discards all of the in-flight record state and delivery counts". Once the group is Empty:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group reader --topic events --to-earliest --dry-run

GROUP           TOPIC           PARTITION  NEW-OFFSET
reader          events          0          0
reader          events          1          0

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group reader --topic events --to-earliest --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
reader          events          0          0
reader          events          1          0

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic events --group reader --timeout-ms 10000 2>/dev/null | wc -l
6
```

- **`--dry-run`**: print the plan, change nothing. **`--execute`**: apply it. One of the two is required; the tool refuses without either.
- **`--topic events`**: the scope; `events:0` or `events:0,1` limits it to partitions, and `--all-topics` takes every topic the group has state for.
- **`NEW-OFFSET`**: the start offset each share-partition will have. All six records were delivered again.

The scenarios, one per command:

| Scenario | Sets the start offset to |
| --- | --- |
| `--to-earliest` | the first offset still in the partition |
| `--to-latest` | the end of the partition: skip everything there now |
| `--to-offset N` | N |
| `--to-datetime 'YYYY-MM-DDThh:mm:ss.sss'` | the first record at or after that time |
| `--to-current` | where it is now (useful with `--export`) |
| `--from-file FILE` | the offsets in a CSV file of `topic,partition,offset` lines |

`--export` prints the plan as CSV instead of a table, for a file:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group reader --topic events:1 --to-offset 1 --dry-run --export
events,1,1

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group reader --topic events:1 --to-offset 1 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
reader          events          1          1

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
reader          events          0          0             0
reader          events          1          1             2
```

Partition 1 now starts at offset 1, and LAG says two records there are waiting. Partition 0 still shows 0 and 0 from the reread before.

## Starting from a consumer group

New in 4.4 (KIP-1323): "The `kafka-share-groups.sh` tool can now be used to initialize share group offsets from a file", so a share group can take over where a consumer group stopped. The consumer group exports its committed offsets as CSV; the share group reads the file. Make a consumer group `legacy` that has committed offset 2 on both partitions, without running a consumer ([[consumer-groups]] did this with `--reset-offsets`), then export it:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group legacy --topic events --to-offset 2 --execute > /dev/null

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group legacy --all-topics --to-current --dry-run --export > ~/lab/share-groups/legacy.csv

$ cat ~/lab/share-groups/legacy.csv
events,0,2
events,1,2

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group migrated --from-file ~/lab/share-groups/legacy.csv --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
migrated        events          0          2
migrated        events          1          2

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic events --group migrated --timeout-ms 10000 2>/dev/null | sort
e0-c
e1-c
```

- **`--to-current --dry-run --export`** on the consumer group: its committed offsets as `topic,partition,offset`, changing nothing.
- **`--from-file`** on the share group: no `--topic` needed, the file names them. `migrated` did not exist; the reset created it with those start offsets.

The share group read only what the consumer group had not: offset 2 of each partition. During a cut-over, stop the consumer group's instances, export, import, then start the share consumers.

## Deleting offsets and groups

`--delete-offsets` removes a group's state for whole topics, so its next read of them starts per `share.auto.offset.reset`:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --delete-offsets --group reader --topic events

TOPIC           STATUS
events          Successful

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group reader

Share group 'reader' has no offset information.
```

`reader` has no share-partition state left, so `--describe` prints the no-offset line instead of a table.

`--delete` removes whole groups, by `--group` (repeatable) or `--all-groups`. "Only share groups without any active members can be deleted":

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group idle
Deletion of requested share groups ('idle') was successful.

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group legacy

Error: Deletion of some share groups failed:
* Group 'legacy' could not be deleted due to: org.apache.kafka.common.errors.GroupIdNotFoundException: Group 'legacy' is not a share group.
```

The tool checks the type first: `legacy` is not in its list of share groups, so `kafka-share-groups.sh` will not touch it. A group id that does not exist at all gets the same `is not a share group` line, and a Stable share group fails the same way with `Share group 'NAME' is not EMPTY.`

## Every kind of group at once

`kafka-groups.sh` lists all groups with their type; `--share` keeps only share groups:

```console runnable
$ kafka-groups.sh --bootstrap-server localhost:9092 --list
GROUP                TYPE                 PROTOCOL            
legacy               Classic                                   
reader               Share                share                
migrated             Share                share                

$ kafka-groups.sh --bootstrap-server localhost:9092 --list --share
GROUP                TYPE                 PROTOCOL            
reader               Share                share                
migrated             Share                share                
```

- **`legacy  Classic`**, with no PROTOCOL: offsets committed by the admin tool make a classic group, and no consumer has ever joined it to give it a protocol.
- **`idle`** is gone, deleted above. The groups come in the order the broker returns them, not sorted.

## What to watch

The monitoring page lists share-group metrics under "Share Group Monitoring". [[monitoring]] collects them with a JMX exporter; the names to know:

| Metric (MBean) | What it shows |
| --- | --- |
| `kafka.server:type=ShareGroupMetrics,name=RecordAcknowledgementsPerSec,ackType={Accept,Release,Reject,Renew}` | "The rate per second of records acknowledged per acknowledgement type": a rising Release or Reject rate is failing work |
| `kafka.server:type=SharePartitionMetrics,name=AcquisitionLockTimeoutPerSec,group=...,topic=...,partition=...` | "The rate of acquisition locks for records which are not acknowledged within the timeout": consumers too slow for the lock, or crashing |
| `kafka.server:type=SharePartitionMetrics,name=InFlightMessageCount,...` | "The number of in-flight messages for the share partition", against `share.partition.max.record.locks` |
| `kafka.server:type=group-coordinator-metrics,name=group-count,protocol=share` | "The total number of share groups managed by group coordinator" |
| `kafka.server:type=share-coordinator-metrics,name=write-latency-avg` | the time to write share-group state, "including the time to write to the share-group state topic" |
| `kafka.consumer:type=consumer-share-fetch-manager-metrics,name=acknowledgements-error-rate,client-id=...` | on the client: "record acknowledgements that resulted in errors per second", such as acknowledgements after the lock expired |

Lag is not a broker metric: read it with `--describe`, or `Admin.listShareGroupOffsets()`, which KIP-1226 extended with it.

```mistakes
- **Resetting a share group while its consumers run.** The tool refuses; stop every instance, check the group is Empty, then reset.
- **Reading START-OFFSET as "everything below is done, everything above is not".** Records above it may be finished already; LAG counts what is left.
- **Using kafka-consumer-groups.sh on a share group, or kafka-share-groups.sh on a consumer group.** Each tool handles its own kind; kafka-groups.sh lists both.
- **Forgetting --execute.** Without it, or with --dry-run, a reset only prints the plan.
- **Deleting offsets to "start again from the beginning".** The next read starts per share.auto.offset.reset, which is latest unless set; reset with --to-earliest instead.
```

## Practice

```quiz
id: op-columns
question: kafka-share-groups.sh --describe shows START-OFFSET 100 and LAG 0 on a partition whose log ends at offset 100. What does that mean?
options:
  - The group has never read the partition
  - text: Every record below 100 is finished, and none are waiting or in flight
    correct: true
  - 100 records are waiting
  - The consumer's position is 100, and it has not committed
explain: Lag is the end of the log minus the start offset minus the records already finished above it.
```

```quiz
id: op-states
question: Which states can a share group be in?
options:
  - Empty, PreparingRebalance, CompletingRebalance, Stable, Dead
  - text: Empty, Stable and Dead
    correct: true
  - Active and Inactive
  - Assigning, Reconciling, Stable
explain: Nothing is revoked in a share group, so it has no rebalancing states.
```

```quiz
id: op-reset-running
question: You run kafka-share-groups.sh --reset-offsets --group jobs --topic t --to-earliest --execute while two share consumers are in jobs. What happens?
options:
  - The offsets move, and the consumers reread from 0
  - text: It refuses with "Share group 'jobs' is not empty."
    correct: true
  - It waits until the consumers stop
  - It resets only the partitions no consumer is reading
explain: Like consumer-group resets, it needs an inactive group.
```

```quiz
id: op-migrate
question: How do you start a share group where an existing consumer group stopped, in Kafka 4.4?
options:
  - Rename the consumer group with kafka-groups.sh
  - Set share.auto.offset.reset=committed
  - text: Export the consumer group's offsets with kafka-consumer-groups.sh --reset-offsets --to-current --dry-run --export, then kafka-share-groups.sh --reset-offsets --from-file FILE --execute
    correct: true
  - Point the share consumers at the consumer group's id
explain: KIP-1323 made --from-file initialize share group offsets; group ids cannot be shared between kinds.
```

```command
id: op-list-state
question: List every share group with its state.
accept:
  - kafka-share-groups.sh --bootstrap-server localhost:9092 --list --state
  - kafka-share-groups.sh --list --state --bootstrap-server localhost:9092
pattern: '^kafka-share-groups\.sh (--bootstrap-server localhost:9092 --list --state|--list --state --bootstrap-server localhost:9092)$'
placeholder: kafka-share-groups.sh …
```

```task
id: op-replay
title: Replay a share group and remove another
goal: |
  The share group `nightly` has finished all five records of the topic `exports` (one partition) and has no members. Make it process all five again from the start, by reading `exports` once more in `nightly` with a bounded console share consumer that writes the records to `~/lab/share-groups/replay.txt`. The share group `stale` is no longer needed: delete it.
setup: |
  mkdir -p /home/learner/lab/share-groups
  rm -f /home/learner/lab/share-groups/replay.txt
  @include shared/reset.sh
  stop_share_consumers
  drop_share_group nightly share.auto.offset.reset
  drop_share_group stale
  fresh_topic exports 1
  seq 1 5 | sed 's/^/export-/' | kcat -b localhost:9092 -P -t exports
  group_config nightly share.auto.offset.reset=earliest
  $kbin/kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic exports --group nightly --timeout-ms 15000 >/dev/null 2>&1
  $kbin/kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic exports --group stale --timeout-ms 15000 >/dev/null 2>&1
  wait_lag nightly exports 0 0
hints:
  - "`kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group nightly --topic exports --to-earliest --execute`"
  - "Then `kafka-console-share-consumer.sh ... --group nightly --timeout-ms 20000 > ~/lab/share-groups/replay.txt 2>/dev/null`."
  - "`kafka-share-groups.sh ... --delete --group stale`"
checks:
  - name: replay.txt holds all five records again
    run: cat /home/learner/lab/share-groups/replay.txt
    expect: |
      export-1
      export-2
      export-3
      export-4
      export-5
  - name: nightly has finished them (LAG 0 on partition 0)
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group nightly 2>/dev/null | awk '$1=="nightly" {print $3, $5}'
    expect: "0 0"
    within: 30
  - name: stale is gone
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -cx stale
    expect: "0"
    within: 30
solution: |
  kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group nightly --topic exports --to-earliest --execute
  kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic exports --group nightly --timeout-ms 20000 > ~/lab/share-groups/replay.txt 2>/dev/null
  kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group stale
```
