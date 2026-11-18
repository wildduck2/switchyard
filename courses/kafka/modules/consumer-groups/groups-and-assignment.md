---
id: groups-and-assignment
title: Groups and partition assignment
summary: "Every consumer that shares a group.id is one member of a consumer group, and the group gives each partition of the topic to exactly one member. Members split the work; extra members beyond the partition count sit idle; and any number of groups read the same topic, each getting every record. Who decides the split depends on the protocol: the group's leader with the classic protocol's client-side assignors, or the broker with the consumer protocol (KIP-848)."
minutes: 40
objectives:
  - Say what a consumer group is, and how it gives both queue and publish-subscribe behaviour
  - Run several bounded console consumers in one group in the background and see each partition go to one member
  - Show that members beyond the partition count get nothing
  - Read one topic from two groups and see each get every record
  - Name the assignors of the classic protocol and of the consumer protocol, and switch a consumer to `group.protocol=consumer`
sources:
  - title: "KafkaConsumer (Javadoc): consumer groups and topic subscriptions"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html
  - title: "Design: the consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Broker configs (group coordinator settings)"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Basic Kafka operations: managing consumer groups"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "ConsumerGroupCommand.java (4.4.0), the output of kafka-consumer-groups.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ConsumerGroupCommand.java
---

## One logical subscriber, many processes

The Javadoc's definition: "Kafka uses the concept of consumer groups to allow a pool of processes to divide the work of consuming and processing records. ... All consumer instances sharing the same group.id will be part of the same consumer group." The rule that makes it work: "each partition is assigned to exactly one consumer in the group. So if there is a topic with four partitions, and a consumer group with two processes, each process would consume from two partitions."

The Javadoc's way to think of it: "a consumer group as being a single logical subscriber that happens to be made up of multiple processes". From that one idea come both classic messaging patterns:

- **A queue**: all workers in one group. Each record goes to one of them.
- **Publish-subscribe**: each subscriber in its own group. Each group gets every record, and "additional consumers are actually quite cheap", since a group is only a few numbers on the broker, not a copy of the data.

One broker in the cluster, the group's **coordinator**, keeps the group's members and its committed offsets. Members talk to it to join, heartbeat and commit. Which broker that is comes up in the next lesson.

## Two members, three partitions

Make a three-partition topic and a folder for the output:

```console runnable
$ mkdir -p ~/lab/consumer-groups

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic jobs --partitions 3
Created topic jobs.
```

Start two console consumers in the group `workers`, each in the background with `&`, each writing what it reads, with the partition, to its own file. `--timeout-ms 20000` ends each one 20 seconds after its last record, so nothing is left running:

```console runnable
$ for i in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group workers --timeout-ms 20000 --formatter-property print.partition=true > ~/lab/consumer-groups/w$i.txt 2>/dev/null & done
```


The loop gives the prompt back at once. An interactive shell may also print a job number and a process id for each background command, such as `[1] 4242`; the numbers vary. Joining takes a few seconds: the coordinator waits `group.initial.rebalance.delay.ms` (3000) after the first member of a new group arrives, so that members starting together are assigned in one go. Wait until the group is settled with both members. `--describe --state` prints one line about the group, ending with its state and member count:

```console runnable
$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers --state

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
workers         localhost:9092  (1)       range                Stable               2
```


The `until` loop runs the check every second until `grep -q` finds `Stable` followed by `2` at the end of the line. Then the line itself:

- **`COORDINATOR (ID)`**: the broker that coordinates this group, `localhost:9092`, node 1. With one broker it is always this one.
- **`ASSIGNMENT-STRATEGY`**: `range`, the assignor the members agreed on (below).
- **`STATE`**: `Stable`, every member has its partitions. A group passes through rebalancing states while members join and leave, and is `Empty` once it has no members but still has committed offsets.
- **`#MEMBERS`**: 2.

Now which member has what. `--members --verbose` lists each member with its assignment:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers --members --verbose

GROUP           CONSUMER-ID                                           HOST            CLIENT-ID        #PARTITIONS     CURRENT-EPOCH   CURRENT-ASSIGNMENT   TARGET-EPOCH    TARGET-ASSIGNMENT   
workers         console-consumer-e95fead7-2817-4e02-8875-9e4a2727c8e9 /127.0.0.1      console-consumer 1               -               jobs:2               -               -                   
workers         console-consumer-6dcf2268-42c2-4b0a-b3b6-3bbc24f4afe0 /127.0.0.1      console-consumer 2               -               jobs:0,1             -               -                   
```


The blank line before the header is the tool's own, as in every `--describe`.

- **`CONSUMER-ID`**: the member id the coordinator gave this consumer when it joined: its client id, a dash and a random UUID. It changes every time the consumer restarts.
- **`HOST`**: the address the member connected from, here the node itself. The leading `/` is how Java prints an address with no host name.
- **`CLIENT-ID`**: the consumer's `client.id`, which the console consumer sets to `console-consumer` unless told otherwise. Two members can share a client id; the consumer id is what tells them apart.
- **`#PARTITIONS`**: how many partitions the member owns: 2 and 1, all three covered, none twice.
- **`CURRENT-ASSIGNMENT`**: which ones, as `topic:partitions`. One member reads 0 and 1, the other 2.
- **`CURRENT-EPOCH`, `TARGET-EPOCH`, `TARGET-ASSIGNMENT`**: used by the consumer protocol (below), where the broker moves members towards a target assignment step by step. These members use the classic protocol, so the columns are `-`.

Produce three records into each partition and see where they go:

```console runnable
$ printf 'p0-a\np0-b\np0-c\n' | kcat -b localhost:9092 -P -t jobs -p 0

$ printf 'p1-a\np1-b\np1-c\n' | kcat -b localhost:9092 -P -t jobs -p 1

$ printf 'p2-a\np2-b\np2-c\n' | kcat -b localhost:9092 -P -t jobs -p 2

$ wait

$ cat ~/lab/consumer-groups/w1.txt
Partition:2	p2-a
Partition:2	p2-b
Partition:2	p2-c

$ cat ~/lab/consumer-groups/w2.txt
Partition:0	p0-a
Partition:0	p0-b
Partition:0	p0-c
Partition:1	p1-a
Partition:1	p1-b
Partition:1	p1-c
```


`wait` blocks until both background consumers have ended, 20 seconds after their last record. Each record went to exactly one member, and each member got whole partitions: all of partition 0, in order, went to one consumer. That is why per-key order survives a group: one key is in one partition, and one partition is read by one member at a time.

## More members than partitions

A partition is never split between members, so a group cannot use more members than its topic has partitions. Start four on the same three partitions, in a new group `crowd`:

```console runnable
$ for i in 1 2 3 4; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group crowd --timeout-ms 15000 > /dev/null 2>&1 & done

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crowd --state 2>/dev/null | grep -Eq 'Stable +4$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crowd --members

GROUP           CONSUMER-ID                                           HOST            CLIENT-ID        #PARTITIONS     
crowd           console-consumer-b398de97-afa8-4d3a-90de-15efdaf52610 /127.0.0.1      console-consumer 1               
crowd           console-consumer-e46e95d5-89e1-4815-8377-e6645569541c /127.0.0.1      console-consumer 0               
crowd           console-consumer-60a23645-c415-4bf5-8943-78a8d8a46a28 /127.0.0.1      console-consumer 1               
crowd           console-consumer-6874dcf9-2c0a-477c-9db0-ee6ef18edb30 /127.0.0.1      console-consumer 1               

$ wait
```


Without `--verbose`, `--members` stops at `#PARTITIONS`. Four members, three with one partition each and one with **0**. The fourth is a member in good standing, heartbeating and ready, but idle. It is not wasted: if another member leaves, the group gives its partition to the idle one ([[rebalancing]]). But it adds no throughput. To read faster with more consumers, a topic needs more partitions, which is the sizing argument of [[topics-partitions-and-offsets]].

This also gives the other direction: a group of one reads every partition. The first console consumers in this course were groups of one.

## Several groups, one topic

Groups do not see each other. Two new groups read `jobs` from the beginning:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group billing --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
9

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group analytics --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
9

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list
analytics
crowd
workers
billing
```


Both got all nine. Each group keeps its own committed offsets per partition, so `billing` and `analytics` move through the same log at their own pace, and neither removes anything: the records stay until retention removes them, however many groups read them. This is where Kafka differs most from a queue that deletes a message once it is acknowledged ([[what-event-streaming-is]] put the two side by side).

`--list` prints every consumer group the cluster knows, members or not, one name per line and in no particular order. `crowd` and `workers` are still there after their members left, because they still hold committed offsets.

## Who decides the split

Kafka 4.x has two group protocols, chosen by the consumer's `group.protocol`: `classic` (the default) or `consumer`. Both give each partition to one member; they differ in who computes the assignment.

**Classic.** The members join through the coordinator, one of them is chosen as the group's leader, and the leader runs an **assignor** on the client and sends the result back through the coordinator. Every member lists the assignors it supports in `partition.assignment.strategy`, and the group uses the first one they all share. The default is `RangeAssignor, CooperativeStickyAssignor`, which is why `--state` said `range`. The four built in:

| Assignor | How it splits |
| --- | --- |
| `RangeAssignor` (`range`) | "Assigns partitions on a per-topic basis": each topic's partitions in contiguous ranges, members in order, so 3 partitions over 2 members give 0-1 and 2 |
| `RoundRobinAssignor` | "Assigns partitions to consumers in a round-robin fashion", across all topics |
| `StickyAssignor` | "maximally balanced while preserving as many existing partition assignments as possible" |
| `CooperativeStickyAssignor` | the same, but members give up only the partitions that move, rather than all of them, during a rebalance |

**Consumer (KIP-848).** The coordinator itself computes the assignment, with a server-side assignor from the broker's `group.consumer.assignors` (default `uniform,range`), and pushes it to members on their heartbeats. A consumer can ask for one by name with `group.remote.assignor`; there is no client-side assignor and no group leader. The broker, not the client, sets the session timeout and heartbeat interval (`group.consumer.session.timeout.ms`, `group.consumer.heartbeat.interval.ms`), and `session.timeout.ms` on the client is "not supported" with this protocol.

The notice every console consumer prints first points at this protocol: it is production-ready, and the console consumer still defaults to the classic one. Try it: two members of a new group, with one property added:

```console runnable
$ for i in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group workers-848 --command-property group.protocol=consumer --timeout-ms 30000 > /dev/null 2>&1 & done

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers-848 --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers-848 --state

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
workers-848     localhost:9092  (1)       uniform              Stable               2

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers-848 --members --verbose

GROUP           CONSUMER-ID            HOST            CLIENT-ID        #PARTITIONS     CURRENT-EPOCH   CURRENT-ASSIGNMENT   TARGET-EPOCH    TARGET-ASSIGNMENT   
workers-848     NCR7u1BvTueK7SPFzoq_Uw /127.0.0.1      console-consumer 1               3               jobs:2               3               jobs:2              
workers-848     BIOvtTVtQReXwdhL92jBpg /127.0.0.1      console-consumer 2               3               jobs:0,1             3               jobs:0,1            

$ wait
```


What changed:

- **`ASSIGNMENT-STRATEGY` `uniform`**: the broker's default server-side assignor, which spreads partitions evenly. Nothing on the client chose it.
- **The member list came back empty.** These two consumers read nothing (there are no new records in `jobs`, and without `--from-beginning` a new group starts at the end), so each stopped 15 seconds after it started polling. Joining and the two checks took about that long, so by the time `--members --verbose` ran both had left, and the tool says `Consumer group 'workers-848' has no active members.` above an empty header. A consumer group under either protocol keeps existing without members.
- **What the columns hold while members are there.** Under the new protocol the member makes up its own id, a random string rather than `client-id-UUID`. The epochs are numbers: the group has an epoch that goes up on every change of membership, each member is at some epoch with its current assignment, and the coordinator gives it a target. When `CURRENT` and `TARGET` agree, the member has caught up.

Same rule, different machinery: each partition still goes to one member. [[rebalancing]] is about what happens between those epochs, and why the new protocol stops the whole group less often. Throughout this module the console consumers keep the default classic protocol, so the outputs match what most clusters still run.

```mistakes
- **Adding consumers past the partition count to go faster.** The extra members sit idle; add partitions instead.
- **Giving two unrelated applications the same group.id.** They split the records between them, and each sees only part of the topic.
- **Expecting one group's reads to hide records from another group.** Groups are independent; each gets every record.
- **Treating the member id as stable.** It changes on every restart; static membership (`group.instance.id`) is the fix, in [[rebalancing]].
- **Setting session.timeout.ms with group.protocol=consumer.** The broker's group.consumer.session.timeout.ms applies instead.
```

## Practice

```quiz
id: ga-rule
question: A topic has 6 partitions and a group has 4 members. How are the partitions shared?
options:
  - Each member reads all 6
  - text: Each partition goes to one member, so some members get 2 and some get 1
    correct: true
  - Each member gets 1.5 partitions
  - Four partitions are read and two wait for a fifth member
explain: Every partition is covered once; how evenly depends on the assignor.
```

```quiz
id: ga-pubsub
question: Three services each need every record of the topic orders. How should they consume?
options:
  - One group, three members
  - text: Three groups, one per service
    correct: true
  - One group with three times the partitions
  - Each service reads with --partition
explain: Members of one group split the records; separate groups each get all of them.
```

```quiz
id: ga-idle
question: A group has 5 members on a 3-partition topic. What do the two extra members do?
options:
  - They read the same partitions as two others, for redundancy
  - text: They own no partitions and sit idle until a member leaves
    correct: true
  - The coordinator rejects them
  - They read the records of partitions that are behind
explain: A partition is never split between members of a group.
```

```quiz
id: ga-assignor
question: Under the classic protocol, where is a group's assignment computed?
options:
  - On the coordinator broker
  - On the controller
  - text: On one member, the group leader, using an assignor from partition.assignment.strategy
    correct: true
  - Each member computes its own share
explain: Under group.protocol=consumer the coordinator computes it with a server-side assignor such as uniform.
```

```quiz
id: ga-state
question: kafka-consumer-groups.sh --describe --state shows a group as Empty. What does that mean?
options:
  - The group has been deleted
  - The topic has no records
  - text: The group has no active members, but it still exists, with its committed offsets
    correct: true
  - Its members have no partitions assigned
explain: An Empty group keeps its offsets until they expire or the group is deleted.
```

```task
id: ga-split
title: Split a topic between two workers
goal: |
  The topic `parcels` has 4 partitions and 8 records. Read it with two console consumers in the group `sorters`, started in the background and bounded with `--timeout-ms`, from the beginning, each writing the values it reads to its own file: `~/lab/consumer-groups/s1.txt` and `~/lab/consumer-groups/s2.txt`. While both are members, save the output of `kafka-consumer-groups.sh --describe --group sorters --members` to `~/lab/consumer-groups/members.txt`.
setup: |
  mkdir -p /home/learner/lab/consumer-groups
  rm -f /home/learner/lab/consumer-groups/s1.txt /home/learner/lab/consumer-groups/s2.txt /home/learner/lab/consumer-groups/members.txt
  @include shared/reset.sh
  stop_consumers
  drop_group sorters
  fresh_topic parcels 4
  printf 'a1\na2\n' | kcat -b localhost:9092 -P -t parcels -p 0
  printf 'b1\nb2\n' | kcat -b localhost:9092 -P -t parcels -p 1
  printf 'c1\nc2\n' | kcat -b localhost:9092 -P -t parcels -p 2
  printf 'd1\nd2\n' | kcat -b localhost:9092 -P -t parcels -p 3
hints:
  - "`for i in 1 2; do kafka-console-consumer.sh ... --group sorters --from-beginning --timeout-ms 20000 > ~/lab/consumer-groups/s$i.txt 2>/dev/null & done`"
  - "Wait for `Stable` and 2 members: `until kafka-consumer-groups.sh ... --describe --group sorters --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done`, after `w=0`"
  - "Then `kafka-consumer-groups.sh ... --describe --group sorters --members > ~/lab/consumer-groups/members.txt`"
checks:
  - name: members.txt shows two members with 2 partitions each
    run: awk '$1=="sorters" {print $NF}' /home/learner/lab/consumer-groups/members.txt
    expect: |
      2
      2
  - name: the group has read every partition to the end
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group sorters 2>/dev/null | awk '$1=="sorters" {print $3, $6}' | sort
    expect: |
      0 0
      1 0
      2 0
      3 0
    within: 60
  - name: together the two files hold each record exactly once
    run: cat /home/learner/lab/consumer-groups/s1.txt /home/learner/lab/consumer-groups/s2.txt | sort | paste -sd' ' -
    expect: "a1 a2 b1 b2 c1 c2 d1 d2"
    within: 60
solution: |
  for i in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic parcels --group sorters --from-beginning --timeout-ms 20000 > ~/lab/consumer-groups/s$i.txt 2>/dev/null & done
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group sorters --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group sorters --members > ~/lab/consumer-groups/members.txt
  wait
```
