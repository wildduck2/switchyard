---
id: the-classic-protocol
title: The classic protocol and eager rebalances
summary: "In the classic protocol a rebalance is two round trips through the coordinator: every member sends JoinGroup, one of them, the leader, computes the assignment with a client-side assignor, and every member collects its share with SyncGroup. With the default range assignor the protocol is eager: each member gives up all its partitions before it joins, so the whole group stops reading until the new assignment is in. Follow one rebalance in a member's own log, read the group states it passes through, and compare the range, round-robin and sticky assignors on two topics."
minutes: 40
objectives:
  - Walk through FindCoordinator, JoinGroup, SyncGroup, Heartbeat and LeaveGroup, and say what the group leader does
  - Read a classic member's log through a rebalance, from "Revoke previously assigned partitions" to "Adding newly assigned partitions"
  - Name the classic group states, Empty, PreparingRebalance, CompletingRebalance, Stable and Dead
  - Explain why an eager rebalance stops the whole group
  - Choose an assignor with `partition.assignment.strategy` and compare range and round-robin on two topics
sources:
  - title: "KIP-848: how the classic protocol works and where it hurts"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-848%3A+The+Next+Generation+of+the+Consumer+Rebalance+Protocol
  - title: "Consumer configs: partition.assignment.strategy"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "ConsumerRebalanceListener (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/ConsumerRebalanceListener.html
  - title: "AbstractCoordinator.java (4.4.0): join, sync and heartbeat"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/internals/AbstractCoordinator.java
  - title: "ConsumerCoordinator.java (4.4.0): the eager and cooperative branches"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/internals/ConsumerCoordinator.java
  - title: "ConsumerRebalanceListenerInvoker.java (4.4.0): the revoke and assign log lines"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/internals/ConsumerRebalanceListenerInvoker.java
---

## Five requests

The classic protocol is the one every Kafka consumer has spoken since 0.9, and still the default in 4.4 (`group.protocol=classic`). A member uses five requests to the coordinator:

| Request | When | What it carries |
| --- | --- | --- |
| `FindCoordinator` | at start, and after losing the coordinator | the group id; the answer is the broker that coordinates it |
| `JoinGroup` | to enter the group, and at the start of every rebalance | the member id, the session and rebalance timeouts, and for each assignor it supports, its subscription |
| `SyncGroup` | right after `JoinGroup` returns | from the leader, the whole assignment; from the others, nothing |
| `Heartbeat` | every `heartbeat.interval.ms` | the member id and generation; the answer says whether a rebalance has started |
| `LeaveGroup` | on `close()` | the member id and a reason |

A rebalance is the `JoinGroup` and `SyncGroup` round trips, run by every member:

1. Something changes (the last lesson's triggers). The coordinator moves the group to **PreparingRebalance** and answers each member's next heartbeat with `REBALANCE_IN_PROGRESS`.
2. Each member sends **`JoinGroup`**. The coordinator waits until every known member has joined, or until the rebalance timeout runs out; a member that does not join in time is dropped. The rebalance timeout is the member's `max.poll.interval.ms`, because a member can only rejoin from inside `poll()`.
3. The coordinator picks one member as the **leader** and answers everyone. The leader's answer holds every member's id and subscription; the others get only their own id and the generation. The group is now in **CompletingRebalance**.
4. The leader runs the **assignor** on that list, on the client, and sends the whole assignment in its **`SyncGroup`**. The other members send `SyncGroup` with nothing and wait.
5. The coordinator answers each `SyncGroup` with that member's partitions. The group is **Stable** at the new generation.

The coordinator never looks inside the subscriptions or the assignment: to it they are bytes of an embedded protocol that only the clients understand. That is what KIP-848 calls a "thick client", and why a fix to assignment needs every client upgraded.

The group states that `--describe --state` prints for a classic group follow these steps: **Empty** (no members, offsets kept), **PreparingRebalance**, **CompletingRebalance**, **Stable**, and **Dead** (the group is being removed).

## Eager: everyone stops

What a member does with its partitions while this runs depends on the assignor. Every assignor declares which rebalance protocols it supports, and a member uses one that all its configured assignors support. `RangeAssignor`, `RoundRobinAssignor` and `StickyAssignor` support only **eager**. In eager rebalancing, the `ConsumerRebalanceListener` Javadoc says, "onPartitionsRevoked will be called with the full set of assigned partitions as a parameter": before it sends `JoinGroup`, a member gives up every partition it has, commits if auto-commit is on, and reads nothing until `SyncGroup` hands it partitions again. All members do this at the same moment, so for the length of the rebalance the whole group reads nothing. This is the **stop-the-world** rebalance.

The default `partition.assignment.strategy` is `RangeAssignor, CooperativeStickyAssignor`. `RangeAssignor` supports only eager, so a default consumer is eager. Seeing it takes a member's log. Make the logging config from the last lesson if it is not there, a topic, and a folder:

```sh runnable
mkdir -p ~/lab/rebalancing
cat > ~/lab/rebalancing/client-log4j2.yaml <<'YAML'
Configuration:
  Appenders:
    Console:
      name: STDERR
      target: SYSTEM_ERR
      PatternLayout:
        pattern: "[%d{HH:mm:ss.SSS}] %p %m%n"
  Loggers:
    Logger:
      - name: org.apache.kafka.clients.consumer.internals
        level: INFO
    Root:
      level: WARN
      AppenderRef:
        - ref: STDERR
YAML
```

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic cl-jobs --partitions 3
Created topic cl-jobs.
```

Start the first member of `eager` with its log in `e1.log`, wait until it has the group to itself, then start a second:

```console runnable
$ KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic cl-jobs --group eager --timeout-ms 60000 > /dev/null 2> ~/lab/rebalancing/e1.log &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group eager --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic cl-jobs --group eager --timeout-ms 60000 > /dev/null 2> ~/lab/rebalancing/e2.log &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group eager --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

Now the first member's log, which holds both rebalances:

```console runnable
$ cat ~/lab/rebalancing/e1.log
[23:54:00.230] INFO [Consumer clientId=console-consumer, groupId=eager] 
****************************************************************
* The consumer rebalance protocol (KIP-848) is production-ready!
* Set the consumer configuration group.protocol=consumer to try it out.
* See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
****************************************************************
[23:54:00.259] INFO [Consumer clientId=console-consumer, groupId=eager] Subscribed to topic(s): cl-jobs
[23:54:00.726] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:00.737] INFO [Consumer clientId=console-consumer, groupId=eager] (Re-)joining group
[23:54:00.762] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: error response NOT_COORDINATOR. isDisconnected: false. Rediscovery will be attempted.
[23:54:00.762] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:00.805] INFO [Consumer clientId=console-consumer, groupId=eager] JoinGroup failed: This is not the correct coordinator. Marking coordinator unknown. Sent generation was Generation{generationId=-1, memberId='', protocol='null'}
[23:54:00.819] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:00.820] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: coordinator unavailable. isDisconnected: false. Rediscovery will be attempted.
[23:54:00.821] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:00.921] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:00.923] INFO [Consumer clientId=console-consumer, groupId=eager] Request joining group due to: rebalance failed due to 'This is not the correct coordinator.' (NotCoordinatorException)
[23:54:00.924] INFO [Consumer clientId=console-consumer, groupId=eager] (Re-)joining group
[23:54:00.930] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: error response NOT_COORDINATOR. isDisconnected: false. Rediscovery will be attempted.
[23:54:00.930] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:00.930] INFO [Consumer clientId=console-consumer, groupId=eager] JoinGroup failed: This is not the correct coordinator. Marking coordinator unknown. Sent generation was Generation{generationId=-1, memberId='', protocol='null'}
[23:54:00.934] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:00.934] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: coordinator unavailable. isDisconnected: false. Rediscovery will be attempted.
[23:54:00.934] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.019] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.022] INFO [Consumer clientId=console-consumer, groupId=eager] Request joining group due to: rebalance failed due to 'This is not the correct coordinator.' (NotCoordinatorException)
[23:54:01.023] INFO [Consumer clientId=console-consumer, groupId=eager] (Re-)joining group
[23:54:01.029] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: error response NOT_COORDINATOR. isDisconnected: false. Rediscovery will be attempted.
[23:54:01.029] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.029] INFO [Consumer clientId=console-consumer, groupId=eager] JoinGroup failed: This is not the correct coordinator. Marking coordinator unknown. Sent generation was Generation{generationId=-1, memberId='', protocol='null'}
[23:54:01.032] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.032] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: coordinator unavailable. isDisconnected: false. Rediscovery will be attempted.
[23:54:01.032] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.120] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.121] INFO [Consumer clientId=console-consumer, groupId=eager] Request joining group due to: rebalance failed due to 'This is not the correct coordinator.' (NotCoordinatorException)
[23:54:01.123] INFO [Consumer clientId=console-consumer, groupId=eager] (Re-)joining group
[23:54:01.125] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: error response NOT_COORDINATOR. isDisconnected: false. Rediscovery will be attempted.
[23:54:01.125] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.125] INFO [Consumer clientId=console-consumer, groupId=eager] JoinGroup failed: This is not the correct coordinator. Marking coordinator unknown. Sent generation was Generation{generationId=-1, memberId='', protocol='null'}
[23:54:01.129] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.129] INFO [Consumer clientId=console-consumer, groupId=eager] Group coordinator localhost:9092 (id: +1 rack: null isFenced: false) is unavailable or invalid due to cause: coordinator unavailable. isDisconnected: false. Rediscovery will be attempted.
[23:54:01.129] INFO [Consumer clientId=console-consumer, groupId=eager] Requesting disconnect from last known coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.213] INFO [Consumer clientId=console-consumer, groupId=eager] Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)
[23:54:01.213] INFO [Consumer clientId=console-consumer, groupId=eager] Request joining group due to: rebalance failed due to 'This is not the correct coordinator.' (NotCoordinatorException)
[23:54:01.214] INFO [Consumer clientId=console-consumer, groupId=eager] (Re-)joining group
[23:54:01.221] INFO [Consumer clientId=console-consumer, groupId=eager] Request joining group due to: need to re-join with the given member-id: console-consumer-ca437236-03dd-4c36-b84d-f555470c7ca9
[23:54:01.221] INFO [Consumer clientId=console-consumer, groupId=eager] (Re-)joining group
[23:54:04.242] INFO [Consumer clientId=console-consumer, groupId=eager] Successfully joined group with generation Generation{generationId=1, memberId='console-consumer-ca437236-03dd-4c36-b84d-f555470c7ca9', protocol='range'}
[23:54:04.253] INFO [Consumer clientId=console-consumer, groupId=eager] Finished assignment for group at generation 1: {console-consumer-ca437236-03dd-4c36-b84d-f555470c7ca9=Assignment(partitions=[cl-jobs-0, cl-jobs-1, cl-jobs-2])}
[23:54:04.264] INFO [Consumer clientId=console-consumer, groupId=eager] Successfully synced group in generation Generation{generationId=1, memberId='console-consumer-ca437236-03dd-4c36-b84d-f555470c7ca9', protocol='range'}
[23:54:04.264] INFO [Consumer clientId=console-consumer, groupId=eager] Notifying assignor about the new Assignment(partitions=[cl-jobs-0, cl-jobs-1, cl-jobs-2])
[23:54:04.266] INFO [Consumer clientId=console-consumer, groupId=eager] Adding newly assigned partitions: [cl-jobs-0, cl-jobs-1, cl-jobs-2]
[23:54:04.279] INFO [Consumer clientId=console-consumer, groupId=eager] Found no committed offset for partition cl-jobs-2
[23:54:04.279] INFO [Consumer clientId=console-consumer, groupId=eager] Found no committed offset for partition cl-jobs-1
[23:54:04.279] INFO [Consumer clientId=console-consumer, groupId=eager] Found no committed offset for partition cl-jobs-0
[23:54:04.339] INFO [Consumer clientId=console-consumer, groupId=eager] Resetting offset for partition cl-jobs-2 to position FetchPosition{offset=0, offsetEpoch=Optional.empty, currentLeader=LeaderAndEpoch{leader=Optional[localhost:9092 (id: 1 rack: null isFenced: false)], epoch=0}}.
[23:54:04.341] INFO [Consumer clientId=console-consumer, groupId=eager] Resetting offset for partition cl-jobs-1 to position FetchPosition{offset=0, offsetEpoch=Optional.empty, currentLeader=LeaderAndEpoch{leader=Optional[localhost:9092 (id: 1 rack: null isFenced: false)], epoch=0}}.
[23:54:04.341] INFO [Consumer clientId=console-consumer, groupId=eager] Resetting offset for partition cl-jobs-0 to position FetchPosition{offset=0, offsetEpoch=Optional.empty, currentLeader=LeaderAndEpoch{leader=Optional[localhost:9092 (id: 1 rack: null isFenced: false)], epoch=0}}.
[23:54:10.247] INFO [Consumer clientId=console-consumer, groupId=eager] Request joining group due to: group is already rebalancing
[23:54:10.250] INFO [Consumer clientId=console-consumer, groupId=eager] Revoke previously assigned partitions [cl-jobs-0, cl-jobs-1, cl-jobs-2]
[23:54:10.250] INFO [Consumer clientId=console-consumer, groupId=eager] (Re-)joining group
[23:54:10.255] INFO [Consumer clientId=console-consumer, groupId=eager] Successfully joined group with generation Generation{generationId=2, memberId='console-consumer-ca437236-03dd-4c36-b84d-f555470c7ca9', protocol='range'}
[23:54:10.257] INFO [Consumer clientId=console-consumer, groupId=eager] Finished assignment for group at generation 2: {console-consumer-9caa2dd8-033f-46b9-92a8-712d36a743bf=Assignment(partitions=[cl-jobs-0, cl-jobs-1]), console-consumer-ca437236-03dd-4c36-b84d-f555470c7ca9=Assignment(partitions=[cl-jobs-2])}
[23:54:10.262] INFO [Consumer clientId=console-consumer, groupId=eager] Successfully synced group in generation Generation{generationId=2, memberId='console-consumer-ca437236-03dd-4c36-b84d-f555470c7ca9', protocol='range'}
[23:54:10.262] INFO [Consumer clientId=console-consumer, groupId=eager] Notifying assignor about the new Assignment(partitions=[cl-jobs-2])
[23:54:10.262] INFO [Consumer clientId=console-consumer, groupId=eager] Adding newly assigned partitions: [cl-jobs-2]
[23:54:10.268] INFO Setting offset for partition cl-jobs-2 to the committed offset FetchPosition{offset=0, offsetEpoch=Optional.empty, currentLeader=LeaderAndEpoch{leader=Optional[localhost:9092 (id: 1 rack: null isFenced: false)], epoch=0}}
```

The log runs up to generation 2, the second member's arrival. The first part is the first rebalance, generation 1, with this member alone:

- **The banner**, `The consumer rebalance protocol (KIP-848) is production-ready!`, is the notice every classic consumer has logged at startup since Kafka 4.3 (KIP-1274): the console consumer still uses the classic group protocol unless you set `group.protocol=consumer`, and the fourth lesson covers the consumer protocol. With `INFO` on, as here, the consumer logs this boxed version itself; with the tools' default config, the console consumer prints a one-line version instead, "The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out."
- **`Subscribed to topic(s): cl-jobs`**: `subscribe()`, the group's input.
- **`Discovered group coordinator localhost:9092 (id: +1 rack: null isFenced: false)`**: the `FindCoordinator` answer. The `+` in front of the node id marks the client's separate connection to the broker in its coordinator role, apart from the connection it fetches on.
- **`JoinGroup failed: This is not the correct coordinator`**, with `NOT_COORDINATOR` and `coordinator unavailable` around it: the node was just reset, so this is the first group on it. The broker creates `__consumer_offsets` for it, and until the partition that holds this group has loaded, its coordinator refuses joins. The client marks the coordinator unknown, finds it again and retries; here the first four `JoinGroup`s were refused and the fifth got in, about half a second after the first. A broker that has served groups before skips this part.
- **`(Re-)joining group`**, then **`Request joining group due to: need to re-join with the given member-id`**: the first `JoinGroup` that reached the coordinator, without a member id, and the second with the id the coordinator made up, as the broker's log showed in the last lesson. The three seconds before the next line are the initial rebalance delay.
- **`Successfully joined group with generation Generation{generationId=1, memberId=..., protocol='range'}`**: the `JoinGroup` answer: generation 1, its member id, and the assignor the group chose.
- **`Finished assignment for group at generation 1: {...}`**: only the leader logs this. This member is the leader, and here is the assignment it computed with `range`: everything to itself.
- **`Successfully synced group`**, **`Notifying assignor about the new Assignment(...)`** and **`Adding newly assigned partitions: [cl-jobs-0, cl-jobs-1, cl-jobs-2]`**: the `SyncGroup` answer, then the `onPartitionsAssigned` callback.
- **`Found no committed offset for partition cl-jobs-0`**, then **`Resetting offset for partition cl-jobs-0 to position FetchPosition{offset=0, ...}`**: the group has no commits yet, so `auto.offset.reset` decides where to start ([[consumer-groups]]), here offset 0 of an empty partition.

The second part is the second member arriving:

- **`Request joining group due to: group is already rebalancing`**: a heartbeat came back with `REBALANCE_IN_PROGRESS`.
- **`Revoke previously assigned partitions [cl-jobs-0, cl-jobs-1, cl-jobs-2]`**: the eager step. All three partitions are given up, including `cl-jobs-2`, the one it is about to get back. From here until `Adding newly assigned partitions`, this member reads nothing, and the new member has nothing yet either.
- Generation 2: the leader, still this member, computes `cl-jobs-0, cl-jobs-1` for the newcomer and `cl-jobs-2` for itself, and takes that one back. Range sorts the members by id and gives the first one the bigger range, and the newcomer's id, `console-consumer-9caa2dd8-...`, sorts before this member's `console-consumer-ca437236-...`.
- **`Setting offset for partition cl-jobs-2 to the committed offset FetchPosition{offset=0, ...}`**: this time the group has a commit for the partition, offset 0, which auto-commit wrote while the member owned it, so it starts there instead of asking `auto.offset.reset`. It is the one line without the `[Consumer clientId=..., groupId=...]` prefix, because the helper class that logs it, `ConsumerUtils`, uses a plain logger without the consumer's context.

Count the cost: `cl-jobs-2` stayed with the same member and was stopped anyway, and `cl-jobs-0` and `cl-jobs-1` had no reader at all from the revoke until the newcomer took them. Here the pause lasted milliseconds, because nothing was being processed. In a real application each member first finishes its current batch and runs its revoke callback, which commits, so the pause lasts as long as the slowest member takes to get back to `poll()`, up to `max.poll.interval.ms`. One slow member holds up all of them.

Wait for both to end, about a minute after they started:

```console runnable
$ wait
```

## Assignors

`partition.assignment.strategy` lists assignor classes in order of preference. Each member sends all of its list in `JoinGroup`, and the coordinator picks one that every member supports, favouring the members' first choices. The four built in, from the consumer configs page and their Javadoc:

| Assignor | Name in `--state` | Rebalance protocol | How it splits |
| --- | --- | --- | --- |
| `org.apache.kafka.clients.consumer.RangeAssignor` | `range` | eager | per topic: partitions in order, cut into contiguous ranges, members sorted by id |
| `org.apache.kafka.clients.consumer.RoundRobinAssignor` | `roundrobin` | eager | all partitions of all topics, dealt to members in turn |
| `org.apache.kafka.clients.consumer.StickyAssignor` | `sticky` | eager | balanced, and keeps as many existing assignments as it can |
| `org.apache.kafka.clients.consumer.CooperativeStickyAssignor` | `cooperative-sticky` | cooperative | as sticky, rebalancing cooperatively (next lesson) |

Range works per topic, which keeps the same partition number of different topics on the same member, useful when two topics are keyed alike and a member joins them. The price shows on several topics with partitions that do not divide evenly. Two topics with three partitions each:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic cl-a --partitions 3
Created topic cl-a.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic cl-b --partitions 3
Created topic cl-b.
```

Two members subscribed to both with `--include`, a regular expression for topic names, first with the default assignor:

```console runnable
$ for i in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --include 'cl-[ab]' --group by-range --timeout-ms 20000 > /dev/null 2>&1 & done

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group by-range --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group by-range --members --verbose 2>/dev/null | awk '{print $5, $7}'
 
#PARTITIONS CURRENT-ASSIGNMENT
2 cl-a:2;cl-b:2
4 cl-a:0,1;cl-b:0,1
```

`awk '{print $5, $7}'` keeps the fifth and seventh columns, `#PARTITIONS` and `CURRENT-ASSIGNMENT`, and skips the sixth, `CURRENT-EPOCH`, which a classic group fills with `-`; the blank line the tool prints first comes out as a single space. In `CURRENT-ASSIGNMENT` each topic is written `topic:partitions`, the partitions separated by commas and the topics by `;`. Range split each topic 2 and 1, and gave the 2 to the same member both times, because it sorts members the same way for every topic. One member has twice the work of the other. With more topics the gap grows: ten such topics give 20 partitions to one member and 10 to the other.

The same with round-robin. A class name is given in full:

```console runnable
$ for i in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --include 'cl-[ab]' --group by-rr --command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.RoundRobinAssignor --timeout-ms 20000 > /dev/null 2>&1 & done

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group by-rr --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group by-rr --state

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
by-rr           localhost:9092  (1)       roundrobin           Stable               2

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group by-rr --members --verbose 2>/dev/null | awk '{print $5, $7}'
 
#PARTITIONS CURRENT-ASSIGNMENT
3 cl-a:1;cl-b:0,2
3 cl-a:0,2;cl-b:1

$ wait
```

The strategy is **`roundrobin`**, and the split three and three. Round-robin lays all six partitions in one list and deals them out, so the counts never differ by more than one, but a member's partitions of `cl-a` and `cl-b` no longer line up by number.

Round-robin and range share a weakness that sticky fixes: they compute every assignment from scratch. When a member joins, round-robin may move partitions that did not need to move, and each move is a partition whose reader changes, with its in-memory state, caches and in-flight work. `StickyAssignor` balances like round-robin and, given the previous assignment, moves as few partitions as it can. It is still eager, though: every member still gives up everything at the start. Keeping the partitions that do not move is the next lesson.

```mistakes
- **Thinking a member keeps reading the partitions it will keep.** In an eager rebalance every member revokes everything first.
- **Using range for many topics that are not co-partitioned.** It can load one member with far more partitions than the others; round-robin or a sticky assignor balance across topics.
- **Expecting the coordinator to compute the assignment in the classic protocol.** The leader, a member, does; the coordinator passes bytes.
- **Long work in onPartitionsRevoked.** Every member waits for the slowest one before the group can continue.
```

## Practice

```quiz
id: cp-leader
question: In a classic rebalance, what does the group leader do?
options:
  - It coordinates the group's heartbeats
  - text: It receives every member's subscription in its JoinGroup answer, runs the assignor, and sends the whole assignment in its SyncGroup
    correct: true
  - It stores the group's committed offsets
  - It is the broker that leads __consumer_offsets
explain: The leader is a member chosen by the coordinator; the coordinator is a broker.
```

```quiz
id: cp-eager
question: A group of three members uses the default assignor. A fourth member joins. What do the first three do with their partitions?
options:
  - They keep them all, and the newcomer waits
  - Each gives up one partition
  - text: Each gives up all of its partitions before rejoining, and gets its new share after SyncGroup
    correct: true
  - Nothing, the coordinator moves partitions without telling them
explain: The default list starts with RangeAssignor, which is eager.
```

```quiz
id: cp-states
question: Which states does a classic group pass through in a rebalance, in order?
options:
  - Assigning, Reconciling, Stable
  - text: PreparingRebalance, CompletingRebalance, Stable
    correct: true
  - Empty, Dead, Stable
  - Joining, Syncing, Stable
explain: Assigning and Reconciling are the consumer protocol's states.
```

```quiz
id: cp-range
question: Two members subscribe to five topics with 3 partitions each, using RangeAssignor. How many partitions does each get?
options:
  - 7 and 8, as evenly as possible
  - text: 10 and 5, because range splits each topic 2 and 1 and gives the 2 to the same member each time
    correct: true
  - 15 each
  - 3 each, one topic per member
explain: Range assigns per topic, with members in the same order every time.
```

```quiz
id: cp-timeout
question: What is the rebalance timeout of a classic member, the time the coordinator waits for it to rejoin?
options:
  - session.timeout.ms
  - heartbeat.interval.ms
  - text: max.poll.interval.ms
    correct: true
  - group.initial.rebalance.delay.ms
explain: A member can only rejoin from inside poll(), so the coordinator waits as long as a poll may take.
```

```command
id: cp-rr
question: Start a console consumer in the group g on the topic t that uses the round-robin assignor and ends 10 seconds after its last record.
accept:
  - kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic t --group g --command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.RoundRobinAssignor --timeout-ms 10000
pattern: '^kafka-console-consumer\.sh( --bootstrap-server localhost:9092| --topic t| --group g| --command-property partition\.assignment\.strategy=org\.apache\.kafka\.clients\.consumer\.RoundRobinAssignor| --timeout-ms 10000)+$'
placeholder: kafka-console-consumer.sh …
```

```task
id: cp-balance
title: Balance a group across two topics
goal: |
  The topics `cl-left` and `cl-right` have 3 partitions each. With the default assignor, two members of a group subscribed to both get 4 and 2 partitions. Run two console consumers in the group `balanced`, subscribed to both topics with `--include`, in the background and bounded with `--timeout-ms`, using an assignor that gives each member 3 partitions. While both are members, save `kafka-consumer-groups.sh --describe --group balanced --members` to `~/lab/rebalancing/balanced.txt` and `--describe --group balanced --state` to `~/lab/rebalancing/balanced-state.txt`.
setup: |
  @include shared/reset.sh
  stop_consumers
  mkdir -p /home/learner/lab/rebalancing
  rm -f /home/learner/lab/rebalancing/balanced.txt /home/learner/lab/rebalancing/balanced-state.txt
  drop_group balanced
  fresh_topic cl-left 3
  fresh_topic cl-right 3
hints:
  - "`--include 'cl-(left|right)'` subscribes to both."
  - "`--command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.RoundRobinAssignor`; a sticky assignor balances too."
  - "Wait for `Stable` with 2 members before saving the two files."
checks:
  - name: balanced.txt shows two members with 3 partitions each
    run: awk '$1=="balanced" {print $NF}' /home/learner/lab/rebalancing/balanced.txt
    expect: |
      3
      3
  - name: the group did not use range
    run: awk '$1=="balanced" {print $4}' /home/learner/lab/rebalancing/balanced-state.txt
    match: '(roundrobin|sticky|cooperative-sticky)'
solution: |
  for i in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --include 'cl-(left|right)' --group balanced --command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.RoundRobinAssignor --timeout-ms 20000 > /dev/null 2>&1 & done
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group balanced --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group balanced --members > ~/lab/rebalancing/balanced.txt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group balanced --state > ~/lab/rebalancing/balanced-state.txt
  wait
```
