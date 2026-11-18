---
id: the-consumer-protocol
title: The consumer protocol (KIP-848)
summary: "The consumer protocol, GA since Kafka 4.0 and turned on with group.protocol=consumer, moves the rebalance to the broker. Members heartbeat with one request, ConsumerGroupHeartbeat; the coordinator computes a target assignment with a server-side assignor, uniform or range, and moves each member to it on its own, revoking before assigning, with no global barrier. Read the group, assignment and member epochs that track it, the broker settings that replace the client's timeouts, a classic group upgraded online and back, the KIP-1274 timeline that makes this protocol the default in 5.0, and the deprecated group.coordinator.rebalance.protocols."
minutes: 45
objectives:
  - Say what KIP-848 changes and why removing the global synchronization barrier matters
  - Explain the group epoch, the assignment epoch and the member epoch, and how a member reconciles to its target
  - Run consumer-protocol members with `group.protocol=consumer` and `group.remote.assignor`, and read `--state --verbose` and `--members --verbose` for them
  - Name the broker settings that replace `session.timeout.ms` and `heartbeat.interval.ms`, and the client settings that no longer apply
  - Upgrade a classic group online, read the `UPGRADED` column and the conversions in the broker's log, and know the migration policy
  - Give the KIP-1274 timeline and say what replaces `group.coordinator.rebalance.protocols`
sources:
  - title: "Consumer rebalance protocol (operations guide)"
    url: https://kafka.apache.org/44/operations/consumer-rebalance-protocol/
  - title: "KIP-848: The Next Generation of the Consumer Rebalance Protocol"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-848%3A+The+Next+Generation+of+the+Consumer+Rebalance+Protocol
  - title: "KIP-1274: Deprecate and remove support for Classic rebalance protocol in KafkaConsumer"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1274%3A+Deprecate+and+remove+support+for+Classic+rebalance+protocol+in+KafkaConsumer
  - title: "Broker configs: group.consumer.* and group.coordinator.rebalance.protocols"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Group configs (per-group overrides)"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "Consumer configs: group.protocol, group.remote.assignor"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "AbstractMembershipManager.java (4.4.0): the member states and their log lines"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/internals/AbstractMembershipManager.java
  - title: "ConsumerGroupCommand.java (4.4.0): epoch and UPGRADED columns"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ConsumerGroupCommand.java
---

## What KIP-848 changes

The operations guide: "Starting from Apache Kafka 4.0, the Next Generation of the Consumer Rebalance Protocol" is generally available, designed to scale consumer groups, simplify consumers, and shorten rebalances by removing the **global synchronization barrier**. That barrier is the `JoinGroup` round of the last two lessons: every member has to rejoin before anyone gets an assignment, so the slowest member sets the pace, and, as KIP-848 notes, "Even the cooperative rebalancing protocols depend on the barrier", and offsets cannot be committed while waiting on it.

The design goals, from the KIP: "Ideally, a consumer should not be impacted at all by a rebalance if its assignment is not changed", and "The complexity should move away from the consumer to the group coordinator", so that issues can be fixed "without having to wait on consumer adoption". In practice:

| | Classic | Consumer (KIP-848) |
| --- | --- | --- |
| Turned on by | default (`group.protocol=classic`) | `group.protocol=consumer` on the client; on by default on 4.x brokers |
| Requests | `JoinGroup`, `SyncGroup`, `Heartbeat`, `LeaveGroup` | one: `ConsumerGroupHeartbeat` |
| Who assigns | a member, the leader, with a client-side assignor | the coordinator, with a server-side assignor |
| Barrier | every member rejoins in each rebalance | none; each member moves to its target on its own |
| Session and heartbeat timing | client's `session.timeout.ms`, `heartbeat.interval.ms` | broker's `group.consumer.session.timeout.ms`, `group.consumer.heartbeat.interval.ms` |
| Member id | made up by the coordinator | made up by the client (KIP-1082) |
| Regex subscriptions | evaluated on each client | evaluated on the broker, RE2/J syntax |
| Group states | Empty, PreparingRebalance, CompletingRebalance, Stable, Dead | Empty, Assigning, Reconciling, Stable, Dead |

## One request, three epochs

**`ConsumerGroupHeartbeat`** does everything: a member joins by sending it with member epoch 0, keeps its session by sending it every heartbeat interval, gets its assignment in the answers, acknowledges revocations in the next one, and leaves with epoch -1. Three numbers drive it, all from KIP-848:

- **Group epoch**: the version of the group's metadata. It "is incremented by the group coordinator when a new assignment is required for the group": a member joins or leaves, a subscription or assignor changes, a member is fenced, a subscribed topic's partitions change. The broker watches topic metadata itself, so a new partition no longer waits for a member's `metadata.max.age.ms`.
- **Assignment epoch**: the group epoch the current **target assignment** was computed for. When the group epoch moves past it, the coordinator runs the assignor and computes a new target for every member.
- **Member epoch**: "the assignment epoch of the assignment currently used by this member". A member at the latest epoch has caught up. The epoch also fences: a commit from a member with a stale epoch is refused.

Moving a member to its target is **reconciliation**, and it goes in an order that keeps every partition to one owner:

1. "The group coordinator revokes the partitions which are no longer in the target assignment of the member." The member must acknowledge within the rebalance timeout, its `max.poll.interval.ms`, or it is removed.
2. Once it has, its current assignment moves to the target.
3. Partitions new to it are handed over only once their previous owners have released them.

Each member does this on its own schedule, on its own heartbeats. A member whose target did not change hears nothing at all.

## Two members, then a third

The logging config from the first lesson, if it is not there, and a six-partition topic:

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
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic kp-jobs --partitions 6
Created topic kp-jobs.
```

Two members of `kp`, with `group.protocol=consumer`, the first one logging:

```console runnable
$ KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-jobs --group kp --command-property group.protocol=consumer --timeout-ms 90000 > /dev/null 2> ~/lab/rebalancing/k1.log &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-jobs --group kp --command-property group.protocol=consumer --timeout-ms 90000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kp --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kp --state --verbose

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                GROUP-EPOCH     TARGET-ASSIGNMENT-EPOCH   #MEMBERS
kp              localhost:9092  (1)       uniform              Stable               3               3                         2

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kp --members --verbose

GROUP           CONSUMER-ID            HOST            CLIENT-ID        #PARTITIONS     CURRENT-EPOCH   CURRENT-ASSIGNMENT   TARGET-EPOCH    TARGET-ASSIGNMENT   
kp              ogCVlyijQwePzuZ_40dTHQ /127.0.0.1      console-consumer 3               3               kp-jobs:3,4,5        3               kp-jobs:3,4,5       
kp              YtW41LjtRxy2SYhyR8USnQ /127.0.0.1      console-consumer 3               3               kp-jobs:0,1,2        3               kp-jobs:0,1,2       
```

The state line, with `--verbose`:

- **`ASSIGNMENT-STRATEGY` `uniform`**: the server-side assignor. The broker's `group.consumer.assignors` lists those it offers, `uniform,range` by default, and the operations guide calls uniform "the default one (first assignor in the list of `group.consumer.assignors`)" unless a member asks for another.
- **`GROUP-EPOCH` 3**: the coordinator bumps it whenever the group needs a new assignment. Here the group's first target, computed after the first member joined and before the second did, was already for epoch 2, as the broker's log below shows, and the second member's join took it to 3. The logs here do not show what moved the group past epoch 1 while it had one member.
- **`TARGET-ASSIGNMENT-EPOCH` 3**: the target was computed for the latest group epoch. If it were behind, the group would be in **Assigning**. KIP-848 says groups with a server-side assignor "are not expected to be in this state because the assignment is computed directly by the Group Coordinator"; in 4.4 they can sit there for a few seconds, as the broker's log below shows.

And the members: each is at **`CURRENT-EPOCH`** 3 with a **`CURRENT-ASSIGNMENT`** equal to its **`TARGET-ASSIGNMENT`**, three partitions each, so the group is **Stable**. While any member's current assignment differs from its target, the group is **Reconciling**. The member ids, such as `ogCVlyijQwePzuZ_40dTHQ`, are UUIDs each client made up for itself (KIP-1082), written in 22 characters of URL-safe base64; there is no `console-consumer-` prefix. `ogCVlyijQwePzuZ_40dTHQ` is the member logging to `k1.log`. It was started first, but the broker's log below shows `YtW41LjtRxy2SYhyR8USnQ` joining half a second before it: which member's first heartbeat reaches the coordinator first is a race.

Now a third member, and the logging member's log after it joins:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-jobs --group kp --command-property group.protocol=consumer --timeout-ms 60000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kp --members 2>/dev/null | awk '$1=="kp" {print $NF}' | tr '\n' ' ' | grep -q '^2 2 2 $' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -E 'transitioned|Reconciling|Revoking|Adding|partitions' ~/lab/rebalancing/k1.log
[23:56:01.650] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 0 transitioned from UNSUBSCRIBED to JOINING.
[23:56:03.334] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 2 transitioned from JOINING to RECONCILING.
[23:56:03.347] INFO [Consumer clientId=console-consumer, groupId=kp] Reconciling assignment with local epoch 0
	Assigned partitions:                       []
	Current owned partitions:                  []
	Added partitions (assigned - owned):       []
	Revoked partitions (owned - assigned):     []
[23:56:03.515] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 2 transitioned from RECONCILING to ACKNOWLEDGING.
[23:56:03.616] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 2 transitioned from ACKNOWLEDGING to STABLE.
[23:56:13.627] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 3 transitioned from STABLE to RECONCILING.
[23:56:13.716] INFO [Consumer clientId=console-consumer, groupId=kp] Reconciling assignment with local epoch 1
	Assigned partitions:                       [kp-jobs-3, kp-jobs-4, kp-jobs-5]
	Current owned partitions:                  []
	Added partitions (assigned - owned):       [kp-jobs-3, kp-jobs-4, kp-jobs-5]
	Revoked partitions (owned - assigned):     []
[23:56:13.822] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 3 transitioned from RECONCILING to ACKNOWLEDGING.
[23:56:13.824] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 3 transitioned from ACKNOWLEDGING to STABLE.
[23:56:23.831] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 3 transitioned from STABLE to RECONCILING.
[23:56:23.857] INFO [Consumer clientId=console-consumer, groupId=kp] Reconciling assignment with local epoch 2
	Assigned partitions:                       [kp-jobs-3, kp-jobs-4]
	Current owned partitions:                  [kp-jobs-3, kp-jobs-4, kp-jobs-5]
	Added partitions (assigned - owned):       []
	Revoked partitions (owned - assigned):     [kp-jobs-5]
[23:56:23.862] INFO [Consumer clientId=console-consumer, groupId=kp] Revoking previously assigned partitions [kp-jobs-5]
[23:56:23.872] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 3 transitioned from RECONCILING to ACKNOWLEDGING.
[23:56:23.906] INFO [Consumer clientId=console-consumer, groupId=kp] Member ogCVlyijQwePzuZ_40dTHQ with epoch 3 transitioned from ACKNOWLEDGING to STABLE.
```

The member's own states, from `AbstractMembershipManager`: **`UNSUBSCRIBED`**, **`JOINING`** (its first heartbeat, epoch 0), **`RECONCILING`** (it has a target to move to), **`ACKNOWLEDGING`** (it has finished and says so on its next heartbeat), **`STABLE`**. Others you may see are `FENCED` (the coordinator rejected its epoch; it gives up its partitions and joins again), `PREPARE_LEAVING`, `LEAVING`, `STALE` and `FATAL`. The epoch in each transition line is the member epoch the coordinator last gave it. The **local epoch** in `Reconciling assignment with local epoch N` is something else: the client's own count of the assignments it has received, starting at 0. The block under it is the same layout as the classic member's `Updating assignment with`; the `grep` drops its `Member:` line.

The three reconciliations:

- **Member epoch 2, local epoch 0: nothing.** This member joined after the coordinator had computed the target for epoch 2, which held only the other member, so it got epoch 2 and an empty assignment.
- **Member epoch 3, local epoch 1: `kp-jobs-3, kp-jobs-4, kp-jobs-5` added, from nothing.** Its join took the group to epoch 3, and the target for that epoch split the six partitions three and three. The three were the other member's, which revoked them on its own heartbeats and kept `kp-jobs-0` to `kp-jobs-2` without a pause. They reached this member at 23:56:13.627, five seconds after the target was computed (23:56:08,527 in the broker's log below): the coordinator hands a partition over only once its previous owner has released it, and this member's heartbeat just after the new target most likely came before the other member's acknowledgement, so the three waited for its next heartbeat.
- **The third member joins** (local epoch 2, member epoch 3): one partition revoked, `kp-jobs-5`. `kp-jobs-3` and `kp-jobs-4` stay. The member revokes while still at epoch 3, and moves to epoch 4 only once the coordinator has its acknowledgement; the revoked partition goes to the third member only after that. Epoch 4 never shows in the log: the move to `STABLE` is logged when the acknowledging heartbeat is sent, and its answer, with the new epoch, changes nothing else. The other member gave up one of its three on its own heartbeat, and the third got its two partitions as each was released.

No member waited for another to rejoin, and no member that kept a partition stopped reading it. The broker logged its side:

```console runnable
$ grep -w kp /var/log/kafka/server.log | grep -E 'joins|Computed'
[2026-11-14 23:56:02,658] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=29] [GroupId kp] Member YtW41LjtRxy2SYhyR8USnQ joins the consumer group using the consumer protocol. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 23:56:02,817] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=29] [GroupId kp] Computed a new target assignment for epoch 2 with 'uniform' assignor in 83ms. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 23:56:03,123] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=29] [GroupId kp] Member ogCVlyijQwePzuZ_40dTHQ joins the consumer group using the consumer protocol. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 23:56:08,527] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=29] [GroupId kp] Computed a new target assignment for epoch 3 with 'uniform' assignor in 1ms. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 23:56:22,218] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=29] [GroupId kp] Member dE56_ukNTeSX4c_kJOstdQ joins the consumer group using the consumer protocol. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 23:56:22,224] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=29] [GroupId kp] Computed a new target assignment for epoch 4 with 'uniform' assignor in 1ms. (org.apache.kafka.coordinator.group.GroupMetadataManager)
```

**`joins the consumer group using the consumer protocol`** is a member's first heartbeat, and **`Computed a new target assignment for epoch N with 'uniform' assignor in Nms`** the coordinator running the assignor for the new group epoch. There is no "Preparing to rebalance" and no "Stabilized": the consumer protocol has no rebalance round to start or end, only targets and members moving towards them.

The target epochs are 2, 3 and 4, one for each join. The first target came about 160 ms after the first join, 83 ms of it spent in the assignor, and the third 6 ms after the third, but the second came more than five seconds after its join. The broker computes a new target at most once per **`group.consumer.assignment.interval.ms`**, 1000 ms by default, and only when a heartbeat arrives. The second member joined about 300 ms after the first target, inside that interval, so the new target waited for the next heartbeat, which came at the heartbeat interval, about 5 seconds later. For those seconds the group was **Assigning**, its group epoch ahead of its target.

Wait for all three to end:

```console runnable
$ wait
```

## Assignors and settings

**On the client**, two settings matter:

- **`group.protocol`**: `classic` (default) or `consumer`.
- **`group.remote.assignor`**: the server-side assignor to ask for by name; "If not specified, the group coordinator will pick the first assignor defined in the broker config group.consumer.assignors." Setting it with `group.protocol=classic` is refused.

The two server-side assignors, from KIP-848: **`uniform`**, "An assignor which uniformly assign partitions amongst the members. This is somewhat similar to the existing 'sticky' assignor", and **`range`**, "An assignor which co-partitions topics", as the classic range does. Both are sticky. The operations guide maps the classic assignors onto them: `RangeAssignor` to `range`, and `CooperativeStickyAssignor`, `StickyAssignor` and `RoundRobinAssignor` to `uniform`. Custom server-side assignors implement `ConsumerGroupPartitionAssignor` and are listed by class name in `group.consumer.assignors`. The guide's limitations: "Client-side assignors are not supported and not in scope at the moment", and "Rack-aware assignment strategies are not fully supported yet."

With the consumer protocol these client settings and APIs "are no longer usable": `heartbeat.interval.ms`, `session.timeout.ms`, `partition.assignment.strategy`, and `enforceRebalance()`. They are not quietly ignored: a 4.4 consumer with `group.protocol=consumer` and any of the three settings set refuses to start, with a `ConfigException` such as "session.timeout.ms cannot be set when group.protocol=CONSUMER". `max.poll.interval.ms` still applies, as the rebalance timeout and to catch a stuck poll loop.

**On the broker**, from the broker configs page:

| Setting | Default | What it does |
| --- | --- | --- |
| `group.consumer.session.timeout.ms` | 45000 | the session timeout for every member |
| `group.consumer.min.session.timeout.ms` / `max` | 45000 / 60000 | the range a per-group override may take |
| `group.consumer.heartbeat.interval.ms` | 5000 | the interval members are told to heartbeat at |
| `group.consumer.min.heartbeat.interval.ms` / `max` | 5000 / 15000 | the range for a per-group override |
| `group.consumer.assignors` | `uniform,range` | the server-side assignors; the first is the default |
| `group.consumer.assignment.interval.ms` | 1000 | the shortest time between two target computations for a group |
| `group.consumer.max.size` | 2147483647 | the most members a consumer group may have |
| `group.consumer.migration.policy` | `bidirectional` | whether groups convert between the protocols (below) |

**Per group**, a few of these can be overridden without restarting brokers. The group configs page lists `consumer.session.timeout.ms`, `consumer.heartbeat.interval.ms` and `consumer.assignment.interval.ms`, set with `kafka-configs.sh` on the `groups` entity type:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name kp --alter --add-config consumer.session.timeout.ms=50000
Completed updating config for group kp.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name kp --describe
Dynamic configs for group kp are:
  consumer.session.timeout.ms=50000 sensitive=false synonyms={DYNAMIC_GROUP_CONFIG:consumer.session.timeout.ms=50000, DEFAULT_CONFIG:group.consumer.session.timeout.ms=45000}
```

- **`--entity-type groups --entity-name kp`**: the target is the group `kp`, which need not have members right now.
- **`--alter --add-config consumer.session.timeout.ms=50000`**: members of `kp` now get a 50-second session, within the broker's 45000 to 60000; a value outside that range is refused.
- **`--describe`**: lists only the group's dynamic configs, here the one just set. **`synonyms`** shows where a value can come from, in order: **`DYNAMIC_GROUP_CONFIG`**, this override, then **`DEFAULT_CONFIG`**, the broker setting it overrides, `group.consumer.session.timeout.ms` at its default of 45000. Remove the override with `--delete-config consumer.session.timeout.ms`.

## Upgrading a group online

A running classic group moves to the new protocol without stopping. The operations guide: "When the first consumer using the new Consumer rebalance protocol joins the group, the group is converted from Classic to Consumer", so a rolling restart that adds `group.protocol=consumer` to one instance at a time is the whole upgrade. While it runs, the coordinator speaks both: it translates the classic members' `JoinGroup`, `SyncGroup` and `Heartbeat` into the new model, and tells them to rejoin when their assignment changes. Going back is the same in reverse: "the group is converted from Consumer to Classic when the last consumer using the new Consumer rebalance protocol leaves the group." The online path "is only possible when the classic group uses an assignor that does not embed custom metadata": a custom client-side assignor that passes data of its own in the members' subscriptions has nothing on the broker to read it.

See it with one member of each kind in the group `mixed`, the classic one first:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-jobs --group mixed --timeout-ms 60000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mixed --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-jobs --group mixed --command-property group.protocol=consumer --timeout-ms 20000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mixed --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mixed --members --verbose

GROUP           CONSUMER-ID                                           HOST            CLIENT-ID        #PARTITIONS     CURRENT-EPOCH   CURRENT-ASSIGNMENT   TARGET-EPOCH    TARGET-ASSIGNMENT    UPGRADED
mixed           O3e1kR6JTwyd87y4V4ROyg                                /127.0.0.1      console-consumer 3               2               kp-jobs:3,4,5        2               kp-jobs:3,4,5        true
mixed           console-consumer-de0a8240-eab1-4c78-b01c-ad65cb29a928 /127.0.0.1      console-consumer 3               2               kp-jobs:0,1,2        2               kp-jobs:0,1,2        false

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list --type 2>/dev/null | grep -w mixed
mixed                     Consumer            
```

The group's type is now **`Consumer`**, and `--members --verbose` grows an **`UPGRADED`** column, printed only for a group that has members of both kinds: **`false`** for the classic member, still speaking `JoinGroup` and `SyncGroup` and kept in the consumer group's model by translation, **`true`** for the consumer-protocol one. Each holds three of the six partitions. The classic member keeps its classic id, `console-consumer-` and a UUID, and even has epochs now, `2` like the other, since the coordinator tracks it as it tracks the others. Wait for the second member to end, then look at the broker's log:

```console runnable
$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mixed --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -w mixed /var/log/kafka/server.log | grep Converted
[2026-11-14 23:57:48,638] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] [GroupId mixed] Converted the classic group to a consumer group. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 23:58:08,567] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] [GroupId mixed] Converted the consumer group to a classic group. (org.apache.kafka.coordinator.group.GroupMetadataManager)

$ wait
```

Up when the first new member joined, down about 20 seconds later, when the last one left on its `--timeout-ms 20000`; the classic member carried on in a classic group again. Whether a group may convert at all is the broker's **`group.consumer.migration.policy`**: `bidirectional` (default), `upgrade`, `downgrade` or `disabled`. With `disabled`, a consumer-protocol member cannot join a non-empty classic group, and the broker logs "Cannot upgrade classic group ... because online upgrade is disabled." An **empty** group converts either way whatever the policy: stopping every instance and starting them with the new setting is the offline upgrade, with downtime.

## The road to 5.0 and 6.0

Every classic console consumer in this course has printed "The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out." That is KIP-1274's first phase, in Kafka 4.3: a message, no deprecation. A consumer with `INFO` logging on logs a boxed version of it instead, as the second lesson's log showed. The KIP's timeline; the operations guide's "Evolution Timeline" gives the same releases without the 4.3 step:

| Release | `KafkaConsumer` |
| --- | --- |
| 3.7 | consumer protocol in early access |
| 4.0 | consumer protocol GA; classic still the default |
| 4.3 | logs the recommendation when a consumer uses classic |
| 5.0 | defaults to the consumer protocol; classic deprecated, still available, explicitly choosing it logs a deprecation warning |
| 6.0 | consumer protocol only; `group.protocol=classic` or a classic-only setting fails with a `ConfigException` |

The broker keeps the classic protocol after 6.0: KIP-1274 notes it "is used as a more general-purpose group protocol by other components like Connect", and the operations guide says the broker "still supports Classic for backward compatibility". Kafka Streams has a protocol of its own, KIP-1071, GA in 4.2 ([[kafka-streams-basics]]).

On the broker, the protocols a coordinator serves used to be set with **`group.coordinator.rebalance.protocols`** (default `classic,consumer,streams`). It is deprecated, and the broker configs page says it "will be removed in Kafka 5.0": the protocols are now turned on by **feature versions**, which `kafka-features.sh` manages cluster-wide ([[upgrades-and-features]]). The consumer protocol's is `group.version`:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 describe | grep group.version
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 413
```

**`FinalizedVersionLevel: 1`** means the cluster has the consumer protocol on, as a cluster formatted by a 4.x release at its default metadata version does. Level 0 would turn it off. `SupportedMinVersion` and `SupportedMaxVersion` are what this broker's software can run, and `Epoch` is the offset in the metadata log at which the broker read these levels, so it rises as the log grows and differs from run to run.

```mistakes
- **Setting session.timeout.ms or partition.assignment.strategy with group.protocol=consumer.** The consumer refuses to start with a ConfigException; use the broker's group.consumer.* settings, a per-group config, or group.remote.assignor.
- **Expecting "Preparing to rebalance" in the broker log for a consumer-protocol group.** It logs joins and new target assignments instead.
- **Stopping every instance to change protocols.** A rolling restart upgrades a classic group online, if the migration policy allows it.
- **Relying on a custom client-side assignor.** The consumer protocol does not support them; such groups stay classic until the assignor is rewritten as a server-side `ConsumerGroupPartitionAssignor`, the path KIP-1274 recommends.
- **Still setting group.coordinator.rebalance.protocols.** It is deprecated and goes in 5.0; the group.version feature controls the consumer protocol.
```

## Practice

```quiz
id: kp-barrier
question: What does the consumer protocol remove that the classic protocol, even with cooperative rebalancing, still has?
options:
  - Heartbeats
  - Committed offsets
  - text: The global synchronization barrier, every member having to rejoin before anyone gets an assignment
    correct: true
  - The group coordinator
explain: Each member reconciles to its own target on its own heartbeats.
```

```quiz
id: kp-epochs
question: A group's GROUP-EPOCH is 7 and its TARGET-ASSIGNMENT-EPOCH is 7. One member shows CURRENT-EPOCH 6 and TARGET-EPOCH 7. What is going on?
options:
  - The group is Empty
  - text: That member is still reconciling towards the target computed for epoch 7
    correct: true
  - The coordinator has not yet computed a target
  - The member has been fenced for good
explain: While a member's current assignment differs from its target, the group is Reconciling.
```

```quiz
id: kp-order
question: In reconciliation, partition 3 moves from member A to member B. In what order does it happen?
options:
  - B gets it, then A gives it up
  - Both read it for one heartbeat interval
  - text: A is told to revoke it and acknowledges; only then is it given to B
    correct: true
  - The coordinator pauses the whole group, then moves it
explain: Revoking first keeps every partition to one owner.
```

```quiz
id: kp-session
question: A consumer with group.protocol=consumer also sets session.timeout.ms=10000. What happens?
options:
  - It gets a 10-second session
  - It gets the broker's group.consumer.session.timeout.ms, and the client setting is ignored
  - text: It refuses to start with a ConfigException, since session.timeout.ms cannot be set with this protocol
    correct: true
  - It gets 6000, the broker minimum
explain: Session and heartbeat timing are the broker's under the consumer protocol, from group.consumer.session.timeout.ms or the group's consumer.session.timeout.ms; the client must leave session.timeout.ms unset.
```

```quiz
id: kp-assignor
question: Which assignor does a consumer-protocol member get if it sets no group.remote.assignor and the broker has the defaults?
options:
  - range
  - cooperative-sticky
  - text: uniform, the first in group.consumer.assignors
    correct: true
  - roundrobin
explain: group.consumer.assignors defaults to uniform,range.
```

```quiz
id: kp-upgrade
question: A classic group runs with 6 instances. You restart one of them with group.protocol=consumer. What happens, with the default broker settings?
options:
  - The new instance is refused until all are restarted
  - text: The group converts to a consumer group at once; the five classic members keep working through translation, shown as UPGRADED false
    correct: true
  - Two groups with the same name exist side by side
  - The classic members are fenced
explain: group.consumer.migration.policy defaults to bidirectional.
```

```quiz
id: kp-timeline
question: Following KIP-1274, which release makes the consumer protocol the default for KafkaConsumer?
options:
  - 4.0
  - 4.3
  - text: 5.0
    correct: true
  - 6.0
explain: 4.3 only recommends it; 6.0 removes the classic protocol from KafkaConsumer.
```

```command
id: kp-remote
question: Start a console consumer on the topic t in the group g that uses the consumer protocol with the range server-side assignor and ends 10 seconds after its last record.
accept:
  - kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic t --group g --command-property group.protocol=consumer --command-property group.remote.assignor=range --timeout-ms 10000
pattern: '^kafka-console-consumer\.sh( --bootstrap-server localhost:9092| --topic t| --group g| --command-property group\.protocol=consumer| --command-property group\.remote\.assignor=range| --timeout-ms 10000)+$'
placeholder: kafka-console-consumer.sh …
```

```task
id: kp-range-task
title: A consumer-protocol group with the range assignor
goal: |
  The topic `kp-ledger` has 4 partitions. Run two console consumers in the group `ledgers` with the consumer protocol and the server-side `range` assignor, in the background and bounded with `--timeout-ms`. Once the group is `Stable` with 2 members, save `kafka-consumer-groups.sh --describe --group ledgers --state --verbose` to `~/lab/rebalancing/ledgers-state.txt` and `--describe --group ledgers --members --verbose` to `~/lab/rebalancing/ledgers-members.txt`.
setup: |
  @include shared/reset.sh
  stop_consumers
  mkdir -p /home/learner/lab/rebalancing
  rm -f /home/learner/lab/rebalancing/ledgers-state.txt /home/learner/lab/rebalancing/ledgers-members.txt
  drop_group ledgers
  fresh_topic kp-ledger 4
hints:
  - "`--command-property group.protocol=consumer --command-property group.remote.assignor=range`"
  - "Start both in one line with `for i in 1 2; do ... & done`, then wait for `Stable +2$` in `--describe --state`."
checks:
  - name: the state file shows the range assignor and a Stable group
    run: awk '$1=="ledgers" {print $4, $5}' /home/learner/lab/rebalancing/ledgers-state.txt
    expect: range Stable
  - name: the group's epoch matches its target assignment epoch
    run: awk '$1=="ledgers" {if ($6 == $7) print "caught up"; else print "behind"}' /home/learner/lab/rebalancing/ledgers-state.txt
    expect: caught up
  - name: both members own 2 partitions and are at their target
    run: awk '$1=="ledgers" {if ($6 == $8 && $7 == $9) print $5, "at-target"; else print $5, "moving"}' /home/learner/lab/rebalancing/ledgers-members.txt
    expect: |
      2 at-target
      2 at-target
solution: |
  for i in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-ledger --group ledgers --command-property group.protocol=consumer --command-property group.remote.assignor=range --timeout-ms 20000 > /dev/null 2>&1 & done
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledgers --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledgers --state --verbose > ~/lab/rebalancing/ledgers-state.txt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledgers --members --verbose > ~/lab/rebalancing/ledgers-members.txt
  wait
```

```task
id: kp-upgrade-task
title: Upgrade a classic group online
optional: true
goal: |
  The topic `kp-mail` has 2 partitions. Start one classic console consumer in the group `mailers`, in the background with `--timeout-ms 60000`. Once it is `Stable` alone, start a second member with the consumer protocol, also in the background and bounded. While both are members, save `kafka-consumer-groups.sh --describe --group mailers --members --verbose` to `~/lab/rebalancing/mailers.txt`.
setup: |
  @include shared/reset.sh
  stop_consumers
  mkdir -p /home/learner/lab/rebalancing
  rm -f /home/learner/lab/rebalancing/mailers.txt
  drop_group mailers
  fresh_topic kp-mail 2
hints:
  - "The first has no group.protocol; the second has `--command-property group.protocol=consumer`."
  - "Wait for `Stable +2$` before saving the members."
checks:
  - name: mailers.txt shows one classic and one upgraded member
    run: awk '$1=="mailers" {print $NF}' /home/learner/lab/rebalancing/mailers.txt | sort | tr '\n' ' '
    expect: "false true"
  - name: the broker converted mailers to a consumer group
    run: cat /var/log/kafka/server.log* 2>/dev/null | grep -q '\[GroupId mailers\] Converted the classic group to a consumer group' && echo yes || echo no
    expect: "yes"
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-mail --group mailers --timeout-ms 60000 > /dev/null 2>&1 &
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mailers --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic kp-mail --group mailers --command-property group.protocol=consumer --timeout-ms 30000 > /dev/null 2>&1 &
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mailers --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group mailers --members --verbose > ~/lab/rebalancing/mailers.txt
```
