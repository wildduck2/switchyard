---
id: reading-lag
title: Reading lag with kafka-consumer-groups.sh
summary: "kafka-consumer-groups.sh asks the cluster about consumer groups: --list names them, with their state and type; --describe prints, per partition, the committed offset, the end of the log and the lag between them, plus who owns the partition; --members and --state describe the members and the group. Lag is counted from the last commit, so a healthy running group shows a little, and a stuck one shows lag that only grows. kafka-groups.sh lists every kind of group, consumer, share and streams."
minutes: 35
objectives:
  - List consumer groups with `--list`, and filter them by `--state` and `--type`
  - Read every column of `--describe`, and the lines it prints on stderr
  - Watch lag appear when records arrive and drain as a consumer commits
  - Tell lag from a stuck consumer, and know why a running group shows some lag
  - Use `--members`, `--state`, `--verbose` and `--all-groups`, and list all group types with `kafka-groups.sh`
sources:
  - title: "Basic Kafka operations: managing groups and consumer groups"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "ConsumerGroupCommand.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ConsumerGroupCommand.java
  - title: "ConsumerGroupCommandOptions.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ConsumerGroupCommandOptions.java
  - title: "GroupsCommand.java (4.4.0), the tool behind kafka-groups.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/GroupsCommand.java
---

## The tool

`kafka-consumer-groups.sh` "helps to list, describe, delete and manage the offsets of consumer groups". Every run takes `--bootstrap-server` and exactly one action: `--list`, `--describe`, `--delete`, `--reset-offsets`, `--delete-offsets` or `--validate-regex`. Give two, or none, and it stops with "Command must include exactly one action". This lesson is `--list` and `--describe`; the next one moves and deletes offsets.

Make a topic and two groups to look at. `payments` gets four records in each of its three partitions; `ledger` reads them all, and `reports` reads only five:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 3
Created topic payments.

$ for p in 0 1 2; do printf "p$p-1\np$p-2\np$p-3\np$p-4\n" | kcat -b localhost:9092 -P -t payments -p $p; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments --group ledger --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
12

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments --group reports --from-beginning --max-messages 5 --timeout-ms 10000 2>/dev/null | wc -l
5
```

`reports` stopped after five records, and the console consumer committed exactly those five.

## --list

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list
ledger
reports

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list --state
GROUP                     STATE               
ledger                    Empty               
reports                   Empty               

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list --type
GROUP                     TYPE                
ledger                    Classic             
reports                   Classic             
```


Only this lesson's two groups appear: the reset before each lesson removes every group along with the topics.

- **Plain `--list`**: one group id per line, every consumer group the cluster has, active or not. Easy to loop over in a script.
- **`--list --state`**: adds the state. `Empty` means no members right now but committed offsets kept. Others are `Stable`, the rebalancing states (`PreparingRebalance` and `CompletingRebalance` for the classic protocol, `Assigning` and `Reconciling` for the consumer protocol) and `Dead`. A value filters: `--list --state stable,empty` lists only those.
- **`--list --type`**: adds the group's type. `Classic` groups use the classic protocol; `Consumer` groups use KIP-848's. `--type consumer` lists only those.

## --describe: offsets and lag

`--describe` needs `--group NAME` (or `--all-groups`):

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group reports

Consumer group 'reports' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
reports         payments        0          4               4               0               -               -               -
reports         payments        1          0               4               4               -               -               -
reports         payments        2          1               4               3               -               -               -
```


The five records `reports` read were all four of partition 0 and the first of partition 2: the consumer printed records in the order its fetches returned them, and stopped at five. It also held partition 1, read nothing there, and committed its position, 0.

The first line, `Consumer group 'reports' has no active members.`, goes to **stderr**: a warning, not data. So does `Warning: Consumer group 'X' is rebalancing.` while members come and go. With `2>/dev/null` only the table is left, which is what scripts use. Both blocks start with a blank line.

Then one row per partition the group has offsets for, sorted by topic and partition:

- **`GROUP`**: the group, repeated on every row, which makes `awk '$1=="reports"'` a simple way to keep only data rows.
- **`TOPIC`, `PARTITION`**: which partition the row is about.
- **`CURRENT-OFFSET`**: the group's **committed** offset for that partition, the next record it will read. Not the position of a running consumer: what the coordinator has stored.
- **`LOG-END-OFFSET`**: the end of the partition, the offset the next record will get. As [[topics-partitions-and-offsets]] showed, it is the high watermark, the end of what a consumer may read.
- **`LAG`**: `LOG-END-OFFSET` minus `CURRENT-OFFSET`, the records the group has not read yet. The tool's own description of `--describe` calls it the "offset lag (number of messages not yet processed)". The group's total lag is the sum: 0 + 4 + 3 = 7, which is the 12 records minus the 5 read.
- **`CONSUMER-ID`, `HOST`, `CLIENT-ID`**: which member owns the partition now. `-` here because the group is empty.

A `-` in `CURRENT-OFFSET` and `LAG` means the group has no commit for that partition: no member ever committed for it, or its offset expired. Lag cannot be computed without a starting point. Partition 1 above shows `0`, not `-`: a member that holds a partition commits its position there even when it read nothing.

`ledger` read everything, so its lag is 0. Write five records to partition 1 and look again:

```console runnable
$ printf 'late-1\nlate-2\nlate-3\nlate-4\nlate-5\n' | kcat -b localhost:9092 -P -t payments -p 1

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger 2>/dev/null | awk 'NF {print $2, $3, $4, $5, $6}'
TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
payments 0 4 4 0
payments 1 4 9 5
payments 2 4 4 0
```

Nothing about the group changed; the log grew. Lag is a race between the producer moving `LOG-END-OFFSET` and the group moving `CURRENT-OFFSET`, and a group with no members running loses it.

## Lag with a member running

Now give `ledger` a member, in the background, and look while it runs:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments --group ledger --timeout-ms 30000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger 2>/dev/null | awk '$1=="ledger" && $3==1 && $6==0 {ok=1} END {exit !ok}' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID                                           HOST            CLIENT-ID
ledger          payments        0          4               4               0               console-consumer-8b02c481-3f3a-48c3-872a-68d057f53aaf /127.0.0.1      console-consumer
ledger          payments        1          9               9               0               console-consumer-8b02c481-3f3a-48c3-872a-68d057f53aaf /127.0.0.1      console-consumer
ledger          payments        2          4               4               0               console-consumer-8b02c481-3f3a-48c3-872a-68d057f53aaf /127.0.0.1      console-consumer
```


The second loop keeps describing until partition 1's lag is 0: `awk` sets `ok` only on the row for partition 1 whose column 6, `LAG`, is 0, and exits with status 0 only if it saw that row. It took a few seconds after the member had read the five records, because **lag is counted from the commit**: the consumer read them at once, but its automatic commit comes only every `auto.commit.interval.ms`, 5 seconds. So:

- **A healthy running group shows some lag** most of the time: up to a commit interval's worth of records. That is normal.
- **A stuck consumer shows lag that only grows**, and a `CURRENT-OFFSET` that does not move between two looks. That is the one to alert on. A slow consumer shows lag that grows while traffic is high and shrinks when it falls.
- **A dead member** keeps its partitions, and shows its `CONSUMER-ID`, until its session times out. After that the partitions move or, with no members left, the group goes `Empty`.

Lag in records also hides how old the oldest unread record is: 1,000 records behind is a second on a busy topic and a day on a quiet one. [[monitoring]] covers the client's `records-lag-max` metric and turning lag into time.

Wait for the member to finish before going on:

```console runnable
$ wait
```

## --members, --state, --verbose

Three more views of the same group, each chosen with one option after `--describe` (only one at a time; `--offsets` is the default you have been using):

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger --offsets --verbose 2>/dev/null

GROUP           TOPIC           PARTITION  LEADER-EPOCH    CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
ledger          payments        0          0               4               4               0               -               -               -
ledger          payments        1          0               9               9               0               -               -               -
ledger          payments        2          0               4               4               0               -               -               -

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger --state --verbose

Consumer group 'ledger' has no active members.

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                GROUP-EPOCH     TARGET-ASSIGNMENT-EPOCH   #MEMBERS
ledger          localhost:9092  (1)       -                    Empty                -               -                         0
```


- **`--offsets --verbose`** adds **`LEADER-EPOCH`**, the leader epoch stored with each commit, 0 here since this partition has only ever had one leader. The consumer uses it to notice that the log was cut back under it after a leader change ([[replication-and-isr]]).
- **`--state --verbose`** adds **`GROUP-EPOCH`** and **`TARGET-ASSIGNMENT-EPOCH`**, the epochs of the consumer protocol from the last lesson; a classic group prints `-`. An empty group has no members, so no assignment strategy either.
- **`--members`** lists members with `CONSUMER-ID`, `HOST`, `CLIENT-ID` and `#PARTITIONS`; `--members --verbose` adds the assignment, as you saw. A member started with `group.instance.id` also gets a `GROUP-INSTANCE-ID` column ([[rebalancing]]).

`--all-groups` in place of `--group` describes every group, one block each, with any of these views. `--timeout-ms` sets how long the tool waits for a group that is still forming.

## kafka-groups.sh: every kind of group

Consumer groups are not the only groups a 4.x cluster has. Share groups ([[share-groups]]) and Kafka Streams groups use the same coordinator. `kafka-groups.sh` lists them all:

```console runnable
$ kafka-groups.sh --bootstrap-server localhost:9092 --list
GROUP                TYPE                 PROTOCOL            
ledger               Classic              consumer             
reports              Classic              consumer             
```


- **`TYPE`**: `Classic`, `Consumer`, `Share` or `Streams`. The operations guide's example shows a KIP-848 consumer group as `Consumer` and a share group as `Share`.
- **`PROTOCOL`**: the protocol type the group was formed with: `consumer` for groups of consumers of either kind, `share` for share groups.

Its filters: `--consumer` (all consumer groups, classic and new), `--share`, `--streams`, `--group-type classic|consumer|share|streams` and `--protocol NAME`. It only lists. Each kind has its own tool for the rest: `kafka-consumer-groups.sh`, `kafka-share-groups.sh` and `kafka-streams-groups.sh`.

```mistakes
- **Reading CURRENT-OFFSET as the running consumer's position.** It is the last commit; a running consumer is usually a little ahead.
- **Alerting on any lag above zero.** A healthy group shows up to a commit interval of lag; alert on lag that keeps growing.
- **Summing lag and missing the partition.** One partition can hold all of it; look row by row.
- **Treating "has no active members" as an error.** It is a warning on stderr; the group and its offsets are fine.
- **Expecting lag for a partition the group never committed.** It shows `-`.
- **Combining --members, --offsets and --state.** --describe takes one of them at a time.
```

## Practice

```quiz
id: rl-lag
question: A row of --describe shows CURRENT-OFFSET 340 and LOG-END-OFFSET 400. What is the lag, and what does it mean?
options:
  - 740; the total records read and unread
  - text: 60; that many records of the partition lie past the group's last commit
    correct: true
  - 340; the records the group has read
  - 60; the producer has 60 records waiting to send
explain: LAG is LOG-END-OFFSET minus the committed offset.
```

```quiz
id: rl-running
question: A consumer keeps up with its topic, yet --describe shows a lag of a few hundred that goes up and down. Why?
options:
  - The consumer is losing records
  - text: Lag is counted from the last commit, which comes every auto.commit.interval.ms, while the consumer is already ahead
    correct: true
  - The broker reports lag only every 30 seconds
  - The tool is reading a stale replica
explain: Lag that drains between looks is healthy; lag that only grows is not.
```

```quiz
id: rl-stuck
question: Two looks a minute apart show partition 3 of a group with CURRENT-OFFSET 1200 both times, and lag rising from 50 to 900. The other partitions are fine. What is the likeliest cause?
options:
  - The topic has too few partitions
  - text: The member that owns partition 3 is stuck, for example on one record, and is not committing
    correct: true
  - The group is empty
  - The producer stopped writing to partition 3
explain: A committed offset that does not move while the log grows is the sign of a stuck consumer.
```

```quiz
id: rl-dash
question: In --describe, a row has - in CURRENT-OFFSET and LAG. What does it mean?
options:
  - The partition is empty
  - text: The group has no committed offset for that partition
    correct: true
  - The partition has no leader
  - The consumer crashed
explain: Without a commit there is no starting point to count lag from.
```

```command
id: rl-list-state
question: List every consumer group on localhost:9092 together with its state.
accept:
  - kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list --state
  - kafka-consumer-groups.sh --list --state --bootstrap-server localhost:9092
pattern: '^kafka-consumer-groups\.sh( --bootstrap-server localhost:9092| --list| --state)+$'
placeholder: kafka-consumer-groups.sh …
```

```task
id: rl-catch-up
title: Measure a group's lag, then clear it
goal: |
  The group `mailer` is behind on the topic `mail`. Write its total lag, summed over all partitions, as a bare number to `~/lab/consumer-groups/lag.txt`. Then run one member of `mailer` that reads exactly what it has not read yet, writing the values to `~/lab/consumer-groups/caught-up.txt`, and stops by itself, so that the group ends with no lag.
setup: |
  mkdir -p /home/learner/lab/consumer-groups
  rm -f /home/learner/lab/consumer-groups/lag.txt /home/learner/lab/consumer-groups/caught-up.txt
  @include shared/reset.sh
  stop_consumers
  drop_group mailer
  fresh_topic mail 3
  seq 1 10 | sed 's/^/a/' | kcat -b localhost:9092 -P -t mail -p 0
  seq 1 10 | sed 's/^/b/' | kcat -b localhost:9092 -P -t mail -p 1
  seq 1 10 | sed 's/^/c/' | kcat -b localhost:9092 -P -t mail -p 2
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group mailer --reset-offsets --topic mail:0 --to-offset 10 --execute >/dev/null 2>&1
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group mailer --reset-offsets --topic mail:1 --to-offset 4 --execute >/dev/null 2>&1
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group mailer --reset-offsets --topic mail:2 --to-offset 7 --execute >/dev/null 2>&1
hints:
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mailer 2>/dev/null | awk '$1==\"mailer\" {s += $6} END {print s}'`"
  - "A member of the group starts at the group's commits: `--group mailer --timeout-ms 10000`, no `--from-beginning`."
checks:
  - name: lag.txt holds the total lag
    run: cat /home/learner/lab/consumer-groups/lag.txt
    expect: "9"
  - name: caught-up.txt holds exactly the nine unread records
    run: sort /home/learner/lab/consumer-groups/caught-up.txt | tr '\n' ' '
    expect: "b10 b5 b6 b7 b8 b9 c10 c8 c9"
  - name: mailer has no lag left on any partition
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mailer 2>/dev/null | awk '$1=="mailer" {print $3, $6}' | sort
    expect: |
      0 0
      1 0
      2 0
    within: 30
solution: |
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mailer 2>/dev/null | awk '$1=="mailer" {s += $6} END {print s}' > ~/lab/consumer-groups/lag.txt
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic mail --group mailer --timeout-ms 10000 2>/dev/null > ~/lab/consumer-groups/caught-up.txt
```
