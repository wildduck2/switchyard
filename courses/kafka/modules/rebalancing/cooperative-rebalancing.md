---
id: cooperative-rebalancing
title: Cooperative rebalancing
summary: "Cooperative rebalancing (KIP-429) keeps the classic protocol's JoinGroup and SyncGroup but stops members giving up everything: each keeps the partitions it will keep, gives up only the ones that move, and a follow-up rebalance hands those to their new owner. The CooperativeStickyAssignor turns it on. Watch the two rebalances in a member's log, read the callbacks that run in each, and move a running group from eager to cooperative in two rolling restarts."
minutes: 35
objectives:
  - Explain incremental cooperative rebalancing and why it takes two rebalances to move a partition
  - Turn it on with `CooperativeStickyAssignor` and read the "Updating assignment with" block in a member's log
  - Say when `onPartitionsRevoked`, `onPartitionsAssigned` and `onPartitionsLost` run, eager and cooperative
  - Move a group from eager to cooperative safely with two rolling restarts, and say why one is not enough
sources:
  - title: "KIP-429: Kafka Consumer Incremental Rebalance Protocol"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-429%3A+Kafka+Consumer+Incremental+Rebalance+Protocol
  - title: "CooperativeStickyAssignor (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/CooperativeStickyAssignor.html
  - title: "ConsumerRebalanceListener (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/ConsumerRebalanceListener.html
  - title: "ConsumerCoordinator.java (4.4.0): Updating assignment with"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/internals/ConsumerCoordinator.java
  - title: "Consumer configs: partition.assignment.strategy"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
---

## Keep what does not move

The eager rebalance of the last lesson stopped partitions that stayed exactly where they were. KIP-429 set out to fix "the stop-the-world rebalancing protocol" without changing the coordinator: the requests are the same `JoinGroup` and `SyncGroup`, and the change is in what members do around them.

1. A rebalance starts. Each member rejoins **without giving anything up**, and tells the leader in its subscription which partitions it owns now.
2. The leader's assignor, knowing who owns what, computes a balanced assignment that moves as little as it can. Then it removes, from each member's share, every partition that member does not own yet but someone else still does. Those are held back.
3. Each member compares what it got with what it owns. What it owns and did not get, it **revokes**, and only that. If it revoked anything, it asks for another rebalance.
4. In the follow-up rebalance, the revoked partitions belong to no one, and the assignor gives them to their new owners.

KIP-429 calls it "consecutive rebalances where the end of the first rebalance will actually be used as the synchronization barrier". A partition never has two owners at once, because its old owner gives it up in the first rebalance and its new owner gets it in the second. Every partition that does not move is read all the way through both.

`CooperativeStickyAssignor` is the built-in assignor that does this; its Javadoc: "A cooperative version of the AbstractStickyAssignor ... but allows for cooperative rebalancing while the StickyAssignor follows the eager rebalancing protocol". To turn it on, "you must set all your consumers to use this PartitionAssignor".

## Two rebalances in a log

Make the logging config if it is not there (the first lesson has it), and a topic with four partitions:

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
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic co-jobs --partitions 4
Created topic co-jobs.
```

One member of `coop` alone, then a second, both with only the cooperative assignor:

```console runnable
$ KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic co-jobs --group coop --command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.CooperativeStickyAssignor --timeout-ms 60000 > /dev/null 2> ~/lab/rebalancing/c1.log &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group coop --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic co-jobs --group coop --command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.CooperativeStickyAssignor --timeout-ms 60000 > /dev/null 2> ~/lab/rebalancing/c2.log &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group coop --members 2>/dev/null | awk '$1=="coop" {print $NF}' | sort | tr '\n' ' ' | grep -q '^2 2 $' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group coop --state

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
coop            localhost:9092  (1)       cooperative-sticky   Stable               2
```

The second `until` waits for the split itself, both members on 2 partitions, rather than for `Stable`: the group is `Stable` for a moment between its two rebalances. Like every wait loop here, it gives up after 60 tries, so a split that never comes cannot hang the terminal. The strategy is **`cooperative-sticky`**. Now the first member's log, from the moment the second arrived:

```console runnable
$ sed -n '/group is already rebalancing/,$p' ~/lab/rebalancing/c1.log
[18:41:12.032] INFO [Consumer clientId=console-consumer, groupId=coop] Request joining group due to: group is already rebalancing
[18:41:12.052] INFO [Consumer clientId=console-consumer, groupId=coop] (Re-)joining group
[18:41:12.054] INFO [Consumer clientId=console-consumer, groupId=coop] Successfully joined group with generation Generation{generationId=2, memberId='console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4', protocol='cooperative-sticky'}
[18:41:12.055] INFO Final assignment of partitions to consumers: 
{console-consumer-f529612c-648b-444c-9177-b104112210c0=[co-jobs-2, co-jobs-3], console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4=[co-jobs-0, co-jobs-1]}
[18:41:12.055] INFO [Consumer clientId=console-consumer, groupId=coop] Finished assignment for group at generation 2: {console-consumer-f529612c-648b-444c-9177-b104112210c0=Assignment(partitions=[]), console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4=Assignment(partitions=[co-jobs-0, co-jobs-1])}
[18:41:12.059] INFO [Consumer clientId=console-consumer, groupId=coop] Successfully synced group in generation Generation{generationId=2, memberId='console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4', protocol='cooperative-sticky'}
[18:41:12.059] INFO [Consumer clientId=console-consumer, groupId=coop] Updating assignment with
	Assigned partitions:                       [co-jobs-0, co-jobs-1]
	Current owned partitions:                  [co-jobs-0, co-jobs-1, co-jobs-2, co-jobs-3]
	Added partitions (assigned - owned):       []
	Revoked partitions (owned - assigned):     [co-jobs-2, co-jobs-3]

[18:41:12.059] INFO [Consumer clientId=console-consumer, groupId=coop] Revoke previously assigned partitions [co-jobs-2, co-jobs-3]
[18:41:12.098] INFO [Consumer clientId=console-consumer, groupId=coop] Request joining group due to: need to revoke partitions [co-jobs-2, co-jobs-3] as indicated by the current assignment and re-join
[18:41:12.099] INFO [Consumer clientId=console-consumer, groupId=coop] Notifying assignor about the new Assignment(partitions=[co-jobs-0, co-jobs-1])
[18:41:12.099] INFO [Consumer clientId=console-consumer, groupId=coop] Adding newly assigned partitions: []
[18:41:12.104] INFO [Consumer clientId=console-consumer, groupId=coop] (Re-)joining group
[18:41:15.073] INFO [Consumer clientId=console-consumer, groupId=coop] Successfully joined group with generation Generation{generationId=3, memberId='console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4', protocol='cooperative-sticky'}
[18:41:15.075] INFO Final assignment of partitions to consumers: 
{console-consumer-f529612c-648b-444c-9177-b104112210c0=[co-jobs-2, co-jobs-3], console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4=[co-jobs-0, co-jobs-1]}
[18:41:15.076] INFO [Consumer clientId=console-consumer, groupId=coop] Finished assignment for group at generation 3: {console-consumer-f529612c-648b-444c-9177-b104112210c0=Assignment(partitions=[co-jobs-2, co-jobs-3]), console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4=Assignment(partitions=[co-jobs-0, co-jobs-1])}
[18:41:15.079] INFO [Consumer clientId=console-consumer, groupId=coop] Successfully synced group in generation Generation{generationId=3, memberId='console-consumer-cfb5db7b-5b79-4bb3-bcbc-430b285340b4', protocol='cooperative-sticky'}
[18:41:15.080] INFO [Consumer clientId=console-consumer, groupId=coop] Updating assignment with
	Assigned partitions:                       [co-jobs-0, co-jobs-1]
	Current owned partitions:                  [co-jobs-0, co-jobs-1]
	Added partitions (assigned - owned):       []
	Revoked partitions (owned - assigned):     []

[18:41:15.080] INFO [Consumer clientId=console-consumer, groupId=coop] Notifying assignor about the new Assignment(partitions=[co-jobs-0, co-jobs-1])
[18:41:15.080] INFO [Consumer clientId=console-consumer, groupId=coop] Adding newly assigned partitions: []
```

`sed -n '/group is already rebalancing/,$p'` prints from the first line matching the pattern to the end of the file. Generation 2 first:

- **`Final assignment of partitions to consumers:`**, on two lines and without the `[Consumer ...]` prefix, comes from the sticky assignor itself: its balanced target, `co-jobs-2, co-jobs-3` for the newcomer and `co-jobs-0, co-jobs-1` for this member.
- **`Finished assignment for group at generation 2`**: this member is the leader, and this is what it actually hands out. `co-jobs-2` and `co-jobs-3` are still owned by this member, so the newcomer's share is held back: **`Assignment(partitions=[])`**.
- **`Updating assignment with`**: the cooperative block. **`Assigned partitions`** is what this generation gives the member, **`Current owned partitions`** what it holds, and the two differences: **`Added`**, assigned and not owned, and **`Revoked`**, owned and not assigned.
- **`Revoke previously assigned partitions [co-jobs-2, co-jobs-3]`**: only those two. `co-jobs-0` and `co-jobs-1` were read all through.
- **`Request joining group due to: need to revoke partitions [co-jobs-2, co-jobs-3] as indicated by the current assignment and re-join`**: having revoked something, the member asks for the follow-up rebalance.
- **`Adding newly assigned partitions: []`**: the assign callback runs even with nothing new, with an empty list.

Generation 3, the follow-up, three seconds later: the newcomer learns of the second rebalance on its next heartbeat, so for those seconds `co-jobs-2` and `co-jobs-3` have no owner. Then the sticky target goes out unchanged, nobody revokes anything, and this member's **`Added`** and **`Revoked`** are both empty. The new member's log, `c2.log`, shows the other side:

```console runnable
$ grep -E 'Adding newly|Revoke' ~/lab/rebalancing/c2.log
	Revoked partitions (owned - assigned):     []
[18:41:12.060] INFO [Consumer clientId=console-consumer, groupId=coop] Adding newly assigned partitions: []
	Revoked partitions (owned - assigned):     []
[18:41:15.083] INFO [Consumer clientId=console-consumer, groupId=coop] Adding newly assigned partitions: [co-jobs-2, co-jobs-3]

$ wait
```

An empty assignment at generation 2, and **`Adding newly assigned partitions: [co-jobs-2, co-jobs-3]`** at 3. `Revoke` also matches the **`Revoked partitions`** line of each `Updating assignment with` block, both empty; there is no `Revoke previously assigned partitions` line at all, because a cooperative member with nothing to give up does not run the revoke callback.

Two rebalances instead of one, each still a full `JoinGroup` and `SyncGroup` round for every member, but nothing stopped except the two partitions that moved. In a group of fifty members where one joins, eager stops all fifty; cooperative stops the handful of partitions the newcomer takes.

## The callbacks

An application sees a rebalance through a `ConsumerRebalanceListener`, three methods the consumer calls from inside `poll()`: "This callback will only execute in the user thread as part of the poll(long) call whenever partition assignment changes."

| Method | Called when | Eager | Cooperative |
| --- | --- | --- | --- |
| `onPartitionsRevoked` | the member gives partitions up cleanly | at the start of every rebalance, with all its partitions | only with the partitions that move, and only if there are some |
| `onPartitionsAssigned` | the new assignment is in | with all its partitions | with the added ones only, possibly none |
| `onPartitionsLost` | the member finds its partitions were taken without a clean revoke, as after its session expired | only if some were lost | only if some were lost |

The listener's Javadoc puts the duty on `onPartitionsRevoked`: "It is recommended that offsets should be committed in this callback to either Kafka or a custom offset store to prevent duplicate data", so the next owner starts where this one stopped. `onPartitionsLost` is different: the partitions "may already be owned by some other members in the group", and a commit there can fail. By default `onPartitionsLost` just calls `onPartitionsRevoked`, so a listener that commits on revoke should override it. Under cooperative rebalancing the revoke list is short, so committing in the callback is cheap; under eager it is every partition, every time.

The console consumer has no listener of its own; its log lines are where the callbacks would run.

## From eager to cooperative

The default `partition.assignment.strategy` is `RangeAssignor, CooperativeStickyAssignor`. That list is there for this move, and the move needs two rolling restarts. A member's rebalance protocol is the one **all** its assignors support. With `range` in its list, a member is eager, however the group decides. So:

1. **First rolling restart**: every member gets a list with both, `CooperativeStickyAssignor` included. Members restarted so far support both assignors, the rest only range, so the group keeps choosing `range` and everyone stays eager. That is the default list, so a 4.x consumer that never set the property is already here.
2. **Second rolling restart**: remove `RangeAssignor`, leaving only `CooperativeStickyAssignor`. From the first member restarted this way, cooperative-sticky is the one assignor every member still shares, so the group picks it. Restarted members rebalance cooperatively; the others are still eager and revoke everything, which the assignor handles safely. Once the last member restarts, the whole group is cooperative.

The consumer configs page says the same of the default list: it "will use the RangeAssignor by default, but allows upgrading to the CooperativeStickyAssignor with just a single rolling bounce that removes the RangeAssignor from the list." KIP-429 spells out both bounces: in the first, assignors set to "cooperative-sticky, range", each member "will still choose EAGER as the protocol since it's still configured with the 'range' assignor"; in the second, range is removed. The Javadoc's warning, "if upgrading from 2.3 or earlier, you must follow a specific upgrade path", is this.

Why not in one go? Suppose half the members run only `CooperativeStickyAssignor` and the other half only `RangeAssignor`. They share no assignor, and the coordinator refuses the newcomers' join with `INCONSISTENT_GROUP_PROTOCOL`. The order of the two in the first step does not matter for safety: KIP-429's own example lists cooperative-sticky first, and a member with range anywhere in its list stays eager whichever assignor the group picks, so nothing changes until range is gone.

The fourth lesson's consumer protocol makes this moot: it does not support client-side assignors at all, and every member is incremental.

```mistakes
- **Using StickyAssignor and expecting cooperative rebalancing.** StickyAssignor is eager; only CooperativeStickyAssignor (or a custom assignor that supports COOPERATIVE) is cooperative.
- **Switching every member to cooperative-sticky in one rolling restart from a range-only list.** Old and new members share no assignor and the newcomers cannot join.
- **Expecting one rebalance.** A partition that moves takes two: one to revoke it, one to assign it.
- **Committing in onPartitionsLost.** Another member may own the partitions already; commit in onPartitionsRevoked.
```

## Practice

```quiz
id: co-two
question: With CooperativeStickyAssignor, a new member joins a group whose two members own 4 partitions. Why are there two rebalances?
options:
  - The first one fails and is retried
  - text: In the first, the old owners revoke only the partitions that move; in the second, those unowned partitions go to the new member
    correct: true
  - One rebalance is for each topic
  - The coordinator always runs two
explain: The end of the first rebalance is the barrier that makes sure no partition has two owners.
```

```quiz
id: co-keep
question: During a cooperative rebalance, what happens to a partition that stays with its owner?
options:
  - text: It is read throughout; the owner never gives it up
    correct: true
  - It is paused for both rebalances
  - It is revoked and assigned again in the same generation
  - It is read by both the old and the new member
explain: Only partitions that change owner are revoked.
```

```quiz
id: co-sticky
question: Which assignor gives balanced, sticky assignments but still rebalances eagerly?
options:
  - CooperativeStickyAssignor
  - text: StickyAssignor
    correct: true
  - RangeAssignor
  - uniform
explain: StickyAssignor keeps partitions in place but every member still revokes everything first.
```

```quiz
id: co-default
question: A consumer leaves partition.assignment.strategy at its default, RangeAssignor then CooperativeStickyAssignor, and every member does too. Which protocol does the group use?
options:
  - Cooperative, because the list includes cooperative-sticky
  - text: Eager with range, because range is every member's first choice and a list containing range is eager
    correct: true
  - The consumer protocol
  - It alternates
explain: The default list is the first step of the migration; removing range is the second.
```

```quiz
id: co-revoked
question: In which callback should a consumer commit the offsets of partitions it is about to lose in a rebalance?
options:
  - onPartitionsAssigned
  - text: onPartitionsRevoked
    correct: true
  - onPartitionsLost
  - None; the coordinator commits them
explain: onPartitionsLost runs when the partitions may already belong to someone else.
```

```quiz
id: co-upgrade
question: A group uses only RangeAssignor. What is the safe way to move it to cooperative rebalancing?
options:
  - One rolling restart with only CooperativeStickyAssignor
  - text: A rolling restart to RangeAssignor plus CooperativeStickyAssignor, then a second rolling restart with only CooperativeStickyAssignor
    correct: true
  - Delete the group and start it again
  - Change group.protocol to consumer on half of the members
explain: Every member must share an assignor at each step, and range must be gone from every list before the group goes cooperative.
```

```task
id: co-revoke-only
title: Move only what has to move
goal: |
  The topic `co-orders` has 4 partitions. Start one console consumer in the group `cashiers`, with the cooperative-sticky assignor and its log written with the logging config `~/lab/rebalancing/client-log4j2.yaml` to `~/lab/rebalancing/cashier1.log`. Once it owns all 4 partitions, start a second member of the group with the same assignor. Both run in the background and are bounded with `--timeout-ms`, long enough to check while both still run. Wait until each owns 2 partitions.
setup: |
  @include shared/reset.sh
  stop_consumers
  client_log
  rm -f /home/learner/lab/rebalancing/cashier1.log
  drop_group cashiers
  fresh_topic co-orders 4
hints:
  - "`KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh ... 2> ~/lab/rebalancing/cashier1.log &`"
  - "`--command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.CooperativeStickyAssignor` on both."
  - "Wait for `Stable +1$` before starting the second, then until `--members` shows 2 and 2."
checks:
  - name: the group uses cooperative-sticky
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group cashiers --state 2>/dev/null | awk '$1=="cashiers" {print $4}'
    expect: cooperative-sticky
  - name: each member owns 2 partitions
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group cashiers --members 2>/dev/null | awk '$1=="cashiers" {print $NF}' | sort | tr '\n' ' '
    expect: "2 2"
    within: 60
  - name: the first member revoked exactly two partitions in a rebalance
    run: grep 'Revoked partitions (owned - assigned):' /home/learner/lab/rebalancing/cashier1.log | grep -o 'co-orders-[0-9]' | sort -u | wc -l
    expect: "2"
    within: 30
solution: |
  KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic co-orders --group cashiers --command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.CooperativeStickyAssignor --timeout-ms 120000 > /dev/null 2> ~/lab/rebalancing/cashier1.log &
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group cashiers --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic co-orders --group cashiers --command-property partition.assignment.strategy=org.apache.kafka.clients.consumer.CooperativeStickyAssignor --timeout-ms 120000 > /dev/null 2>&1 &
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group cashiers --members 2>/dev/null | awk '$1=="cashiers" {print $NF}' | sort | tr '\n' ' ' | grep -q '^2 2 $' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```
