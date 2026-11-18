---
id: why-groups-rebalance
title: What a rebalance is and why it happens
summary: "A rebalance is the group working out again which member owns which partition. It happens whenever the inputs to that answer change: a member joins, a member leaves on purpose, a member stops heartbeating for session.timeout.ms, a member stops calling poll() for max.poll.interval.ms, a subscribed topic gains partitions, or the subscription itself changes. Watch each one in the broker's log and in kafka-consumer-groups.sh, with a consumer's own log switched on."
minutes: 35
objectives:
  - Say what a rebalance decides and why every group needs one when its inputs change
  - Name the six triggers, and the setting behind each of the timeouts (`session.timeout.ms`, `heartbeat.interval.ms`, `max.poll.interval.ms`)
  - Switch on a console consumer's group log with `KAFKA_LOG4J_OPTS`, and find a group's rebalances in `/var/log/kafka/server.log`
  - See a join, a clean leave, a crash and a partition increase each cause a rebalance, and why a crash takes longer
sources:
  - title: "Consumer configs: session.timeout.ms, heartbeat.interval.ms, max.poll.interval.ms, metadata.max.age.ms"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Broker configs: group.min.session.timeout.ms, group.max.session.timeout.ms, group.initial.rebalance.delay.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "KIP-848: the problems of the classic protocol"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-848%3A+The+Next+Generation+of+the+Consumer+Rebalance+Protocol
  - title: "GroupMetadataManager.java (4.4.0), the group coordinator's log lines"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/group-coordinator/src/main/java/org/apache/kafka/coordinator/group/GroupMetadataManager.java
  - title: "AbstractCoordinator.java (4.4.0), the consumer's join and heartbeat log lines"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/internals/AbstractCoordinator.java
  - title: "tools-log4j2.yaml (4.4.0), the logging config the command-line tools use"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/config/tools-log4j2.yaml
---

## The question a rebalance answers

[[consumer-groups]] ended with a rule: each partition of a subscribed topic belongs to exactly one member of the group. That rule has an answer only for a given set of members and a given set of partitions. Change either set and the old answer is wrong: a new member owns nothing, a departed member's partitions are read by no one, a new partition has no owner. A **rebalance** is the group computing the answer again and handing it out.

It is not an error. Every group rebalances when it starts, and a healthy group rebalances every time you deploy it. What hurts is what a rebalance costs while it runs, and that depends on the protocol: with the classic protocol's default settings every member stops reading until the new answer is in (the next lesson), and with cooperative rebalancing and the consumer protocol only the partitions that move stop (the two lessons after it). Rebalances are also a common sign of trouble: a group that rebalances every few minutes, with no deploy, has a member that keeps dropping out. KIP-848 names the problem directly: in the classic protocol "a single misbehaving consumer can take down or disturb the whole group."

## Six triggers

The coordinator, the broker that keeps the group ([[consumer-groups]]), starts a rebalance when one of these happens:

| Trigger | How the group finds out | How fast |
| --- | --- | --- |
| A member joins | it sends a join request to the coordinator | at once |
| A member leaves cleanly | `close()` sends a leave request | at once |
| A member's process dies or its network goes | its heartbeats stop; after `session.timeout.ms` the coordinator removes it | `session.timeout.ms`, 45 s by default |
| A member stops calling `poll()` | after `max.poll.interval.ms` the consumer itself leaves the group | `max.poll.interval.ms`, 5 min by default |
| A subscribed topic gets more partitions | a member's metadata refresh sees them | up to `metadata.max.age.ms`, 5 min by default |
| The subscription changes | `subscribe()` with a new list, or a new topic matching a pattern | at once, or at the next metadata refresh for a pattern |

The three timeouts are consumer settings. From the consumer configs page:

- **`session.timeout.ms`** (45000): "If no heartbeats are received by the broker before the expiration of this session timeout, then the broker will remove this client from the group and initiate a rebalance." The broker bounds it with `group.min.session.timeout.ms` (6000) and `group.max.session.timeout.ms` (1800000); a consumer asking for a value outside them is refused when it joins.
- **`heartbeat.interval.ms`** (3000): how often the consumer heartbeats. The docs ask for it to be lower than `session.timeout.ms`, and say it "typically should be set no higher than 1/3 of that value", so that a couple of lost heartbeats do not end a session.
- **`max.poll.interval.ms`** (300000): the longest the application may go between two `poll()` calls. "If poll() is not called before expiration of this timeout, then the consumer is considered failed and the group will rebalance in order to reassign the partitions to another member."

Two timeouts, because there are two ways to fail. Heartbeats come from a background thread, so they prove the **process** is alive: a crash, a kill or a network cut stops them. They do not prove the **application** is making progress: a poll loop stuck on a slow database call keeps heartbeating happily. `max.poll.interval.ms` catches that one. When it runs out, the consumer logs a warning that begins "consumer poll timeout has expired. This means the time between subsequent calls to poll() was longer than the configured max.poll.interval.ms" and leaves the group, so its partitions go to a member that is polling. A console consumer polls in a tight loop and never trips it, so this lesson shows the other five.

The session and heartbeat settings, and the broker's bounds on them, are for the classic protocol. Under the consumer protocol the broker sets the session timeout and heartbeat interval for the whole group, and notices new partitions itself (the fourth lesson); `max.poll.interval.ms` still applies on the client.

## Seeing the group's log

Two places record a rebalance. The broker's log, `/var/log/kafka/server.log`, has a line for every change the coordinator makes. The broker starts a new `server.log` every hour, on the hour, and keeps the old one as `server.log.` and the date and hour, so a `grep` just after the hour may need `server.log*`. The consumer logs its side too, but the command-line tools print only warnings: their logging config, `/opt/kafka/config/tools-log4j2.yaml`, sends everything to stderr at level `WARN`. A config of your own turns the consumer's group messages on. Make a folder and write one:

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

It is the tools' own config with two changes:

- **`Appenders`** defines one output, named `STDERR`, writing to standard error. **`pattern`** formats each line as the time to the millisecond, the level (`%p`) and the message (`%m`), then a newline (`%n`). The tools' own pattern, `[%d] %p %m (%c)%n`, also prints the date and ends each line with the logger's class name; this one leaves both out to keep the lines short.
- **`Loggers`**: the root logger stays at `WARN`, as in the tools' config. One named logger, **`org.apache.kafka.clients.consumer.internals`**, goes down to `INFO`. That package holds the consumer's group code: joining, heartbeats, assignments, revocations. A logger with no appender of its own writes through the root's, so its lines go to the same stderr.

A tool reads its logging config from the `KAFKA_LOG4J_OPTS` environment variable when it is set, and falls back to `tools-log4j2.yaml` when it is not. Setting the variable at the front of one command line sets it for that command only:

```text
KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh ...
```

## A member joins

A topic with three partitions:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rb-orders --partitions 3
Created topic rb-orders.
```

Start the first member of the group `rb-demo` in the background, with its log in `a.log`. Two settings are given with `--command-property`, which passes a consumer property to the console consumer (Kafka 4.2 and later; older releases called it `--consumer-property`):

```console runnable
$ KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rb-orders --group rb-demo --command-property session.timeout.ms=10000 --command-property metadata.max.age.ms=5000 --timeout-ms 600000 > /dev/null 2> ~/lab/rebalancing/a.log &

$ a=$!
```

- **`session.timeout.ms=10000`**: 10 seconds instead of 45, so a crash shows up quickly below. It is above the broker's minimum of 6000.
- **`metadata.max.age.ms=5000`**: refresh the topic metadata every 5 seconds instead of every 5 minutes, so a new partition shows up quickly.
- **`--timeout-ms 600000`**: the hard stop. With no records arriving, the consumer ends 10 minutes after it starts, which is longer than this lesson needs; you stop it yourself at the end.
- **`> /dev/null 2> ~/lab/rebalancing/a.log`**: records are thrown away, the log goes to the file.
- **`a=$!`**: `$!` is the process id of the last background command. Keeping it in `a` lets you stop this member later.

Wait for the group to settle, then read the broker's account of it. The `until` loop asks for the group's state once a second until it is `Stable` with 1 member, and gives up after 60 tries so a group that never settles cannot hang the terminal; the lessons wait this way throughout. `grep -w rb-demo` keeps the lines that mention the group's name as a whole word:

```console runnable
$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group rb-demo --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -w rb-demo /var/log/kafka/server.log
[2026-11-14 18:38:27,428] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Dynamic member with unknown member id joins group rb-demo in Empty state. Created a new member id console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572 and requesting the member to rejoin with this id. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:27,437] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Pending dynamic member with id console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572 joins group rb-demo in Empty state. Adding to the group now. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:27,439] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Preparing to rebalance group rb-demo in state PreparingRebalance with old generation 0 (reason: Adding new member console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572 with group instance id null; client reason: need to re-join with the given member-id: console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572). (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:30,443] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Stabilized group rb-demo generation 1 with 1 members. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:30,459] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Assignment received from leader console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572 for group rb-demo for generation 1. The group has 1 members, 0 of which are static. (org.apache.kafka.coordinator.group.GroupMetadataManager)
```

Each line is a timestamp, the level, the logger's context in brackets, the message, and the Java class that logged it in parentheses. The context **`[GroupCoordinator id=1 topic=__consumer_offsets partition=24]`** says which coordinator handled it: broker 1, for the partition of `__consumer_offsets` that this group's id hashes to, 24 of its 50. That partition's leader is the group's coordinator. The messages, in order:

1. **Dynamic member with unknown member id joins**: the consumer's first join carries no member id. The coordinator makes one up, `console-consumer-` and a UUID, and sends it back asking the consumer to join again with it. A **dynamic** member is one without a `group.instance.id`; the last lesson is about the other kind.
2. **Pending dynamic member ... Adding to the group now**: the second join, with the id.
3. **Preparing to rebalance group rb-demo in state PreparingRebalance with old generation 0**: the rebalance starts. The **generation** is the group's version number: every completed rebalance adds one. The **reason** says why, in the coordinator's words and the client's.
4. **Stabilized group rb-demo generation 1 with 1 members**: three seconds later, the first rebalance is done. The wait is `group.initial.rebalance.delay.ms` (3000), the coordinator holding a new group's first rebalance open so that members started together join in one round.
5. **Assignment received from leader**: the member computed the assignment and sent it in. With the classic protocol a member, the leader, does that; the next lesson follows it step by step.

Now a second member. Its log goes to `b.log`, and its process id into `b`:

```console runnable
$ KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rb-orders --group rb-demo --command-property session.timeout.ms=10000 --timeout-ms 600000 > /dev/null 2> ~/lab/rebalancing/b.log &

$ b=$!

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group rb-demo --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -w rb-demo /var/log/kafka/server.log | grep -E 'Preparing|Stabilized'
[2026-11-14 18:38:27,439] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Preparing to rebalance group rb-demo in state PreparingRebalance with old generation 0 (reason: Adding new member console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572 with group instance id null; client reason: need to re-join with the given member-id: console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572). (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:30,443] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Stabilized group rb-demo generation 1 with 1 members. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:33,197] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Preparing to rebalance group rb-demo in state PreparingRebalance with old generation 1 (reason: Adding new member console-consumer-f4aaeb5e-9917-4d54-b1b2-dd0e7d35a589 with group instance id null; client reason: need to re-join with the given member-id: console-consumer-f4aaeb5e-9917-4d54-b1b2-dd0e7d35a589). (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:33,480] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Stabilized group rb-demo generation 2 with 2 members. (org.apache.kafka.coordinator.group.GroupMetadataManager)
```

Generation 2, two members, under 0.3 seconds after it began. No three-second wait this time: the initial delay applies only to a group's first rebalance, when it is empty. This one took the time it took the first member to notice and rejoin, which it does on its next heartbeat.

## A member leaves cleanly

A consumer that closes tells the coordinator it is going. This one's `--timeout-ms 5000` ends it 5 seconds after it starts, since no records arrive:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rb-orders --group rb-demo --timeout-ms 5000 > /dev/null 2>&1

$ grep -w rb-demo /var/log/kafka/server.log | grep -E 'left|Preparing|Stabilized' | tail -n 4
[2026-11-14 18:38:37,043] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Preparing to rebalance group rb-demo in state PreparingRebalance with old generation 2 (reason: Adding new member console-consumer-b31f40e5-5e31-48ec-97bc-86c6d6555925 with group instance id null; client reason: need to re-join with the given member-id: console-consumer-b31f40e5-5e31-48ec-97bc-86c6d6555925). (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:39,509] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Stabilized group rb-demo generation 3 with 3 members. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:41,854] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] [Group rb-demo] Member console-consumer-b31f40e5-5e31-48ec-97bc-86c6d6555925 has left group through explicit `LeaveGroup` request; client reason: the consumer is being closed (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:41,855] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Preparing to rebalance group rb-demo in state PreparingRebalance with old generation 3 (reason: explicit `LeaveGroup` request for (console-consumer-b31f40e5-5e31-48ec-97bc-86c6d6555925) members.). (org.apache.kafka.coordinator.group.GroupMetadataManager)
```

The third member cost the group two rebalances in five seconds: one to let it in, generation 3, and one to let it out, started the moment its **`LeaveGroup` request** arrived, with the client's reason, **the consumer is being closed**, and the coordinator's, **explicit `LeaveGroup` request for (...) members**. That second rebalance has no "Stabilized" line yet: the two members left still have to rejoin, which each does on its next heartbeat. A short-lived consumer in a busy group is expensive for everyone else, which is worth remembering before you point a script's console consumer at a production group.

The `ERROR Error processing message, terminating consumer process` and `Processed a total of 0 messages` it printed went to `/dev/null` with `2>&1`: that is how every console consumer ends on `--timeout-ms`, not a failure.

## A member crashes

A crash sends no leave request. Kill the second member with `SIGKILL`, which a process cannot catch, so it has no chance to close, and look at the group straight away, while the rebalance the leave started is still running:

```console runnable
$ kill -9 $b

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group rb-demo --members

Warning: Consumer group 'rb-demo' is rebalancing.

GROUP           CONSUMER-ID                                           HOST            CLIENT-ID        #PARTITIONS     
rb-demo         console-consumer-f4aaeb5e-9917-4d54-b1b2-dd0e7d35a589 /127.0.0.1      console-consumer 1               
rb-demo         console-consumer-1e59d0f1-68d5-4da9-822c-e95b707f7572 /127.0.0.1      console-consumer 1               
[2]+  Killed                  KAFKA_LOG4J_OPTS=-Dlog4j2.configurationFile=$HOME/lab/rebalancing/client-log4j2.yaml kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rb-orders --group rb-demo --command-property session.timeout.ms=10000 --timeout-ms 600000 > /dev/null 2> ~/lab/rebalancing/b.log
```

**`Warning: Consumer group 'rb-demo' is rebalancing.`** is the tool saying the group is mid-rebalance, here the one the leave started. The listing is still the assignment of generation 3, one partition each for three members; the third partition was the departed member's, and nobody owns it now. The coordinator still lists the dead member, `f4aaeb5e...`, with its partition. Nothing has told it otherwise: as far as it knows, a heartbeat may be on its way. The last line is the shell reporting the background job that `kill -9` ended: job 2, the second one started in this terminal, `Killed`, and the command it ran.

Wait for the group to settle with one member:

```console runnable
$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group rb-demo --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -w rb-demo /var/log/kafka/server.log | grep -E 'failed|Preparing|Stabilized' | tail -n 3
[2026-11-14 18:38:41,855] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Preparing to rebalance group rb-demo in state PreparingRebalance with old generation 3 (reason: explicit `LeaveGroup` request for (console-consumer-b31f40e5-5e31-48ec-97bc-86c6d6555925) members.). (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:49,522] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Member console-consumer-f4aaeb5e-9917-4d54-b1b2-dd0e7d35a589 in group rb-demo has failed, removing it from the group. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:38:49,523] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=24] Stabilized group rb-demo generation 4 with 1 members. (org.apache.kafka.coordinator.group.GroupMetadataManager)
```

Ten seconds after the dead member's last heartbeat, its `session.timeout.ms`, and a little less after the kill, the coordinator gave up on it: **has failed, removing it from the group**. No new rebalance starts here. The group was still in the one the leave began, waiting for every member to rejoin, and the dead member was the one it was waiting for; with it removed, **generation 4** stabilized at once with one member. So the whole group sat in that rebalance for almost eight seconds, held up by a member that would never answer, and once the survivor had rejoined, giving up its partition first as the default eager assignor does (the next lesson), it read nothing either. Had the group been `Stable`, the removal would have started a rebalance of its own, with the reason "removing member ... on heartbeat expiration."

With the default 45 seconds, a crashed member's partitions sit unread for 45 seconds. That is the trade-off in the setting: shorter finds crashes sooner, but a member on a slow network or in a long garbage-collection pause loses its session for nothing, and the group pays a rebalance for it.

## The topic grows

Add a partition to `rb-orders` while the first member, which refreshes its metadata every 5 seconds, is running:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic rb-orders --partitions 4

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group rb-demo --members 2>/dev/null | awk '$1=="rb-demo" {print $NF}' | grep -qx 4 || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -E 'Request joining group due to|Adding newly assigned' ~/lab/rebalancing/a.log | tail -n 2
[18:38:53.078] INFO [Consumer clientId=console-consumer, groupId=rb-demo] Request joining group due to: cached metadata has changed from (version6: {rb-orders=[NO_RACKS, NO_RACKS, NO_RACKS]}) at the beginning of the rebalance to (version7: {rb-orders=[NO_RACKS, NO_RACKS, NO_RACKS, NO_RACKS]})
[18:38:53.095] INFO [Consumer clientId=console-consumer, groupId=rb-demo] Adding newly assigned partitions: [rb-orders-0, rb-orders-1, rb-orders-2, rb-orders-3]
```

`kafka-topics.sh --alter --partitions 4` prints nothing when it succeeds. The `until` loop waits for the member to own 4 partitions, or 60 tries. Its own log says why it rejoined: **`cached metadata has changed`** from what it saw at the beginning of the last rebalance. Each snapshot is the client's metadata version and, for each subscribed topic, one entry per partition giving the racks of its replicas, **`NO_RACKS`** here because the broker sets no `broker.rack`: three entries in `version6`, four in `version7`. It then got all four, **`Adding newly assigned partitions: [rb-orders-0, rb-orders-1, rb-orders-2, rb-orders-3]`**: alone in the group, and having given up the old three first, as an eager member does. Each line of a consumer's log starts with **`[Consumer clientId=console-consumer, groupId=rb-demo]`**, the client and group it is about. A topic gaining partitions is the one trigger the broker does not act on by itself under the classic protocol: a member has to notice, and with the default `metadata.max.age.ms` that can take 5 minutes, during which the new partition is not read.

The last trigger, a change of subscription, works the same way: a consumer subscribed by pattern (`--include` on the console consumer) rejoins when its metadata shows a new topic that matches.

Stop the first member. A plain `kill` sends `SIGTERM`, which the console consumer catches and closes cleanly, leaving the group:

```console runnable
$ kill $a

$ wait
```

```mistakes
- **Treating a rebalance as an error.** Every group start and every deploy rebalances; worry about rebalances nobody can explain.
- **Lowering session.timeout.ms a lot to fail over faster.** A long garbage-collection pause or a slow network then ends sessions of healthy members, and each costs a rebalance.
- **Raising session.timeout.ms to stop "poll timeout" rebalances.** Heartbeats come from a background thread; a slow poll loop is max.poll.interval.ms's business, or smaller batches with max.poll.records.
- **Expecting new partitions to be read at once.** Under the classic protocol a member has to see them in its metadata first, up to metadata.max.age.ms.
- **Running short-lived consumers in a busy group.** Each one costs the group a rebalance to join and another to leave.
```

## Practice

```quiz
id: wr-what
question: What does a rebalance decide?
options:
  - Which broker leads each partition
  - text: Which member of the group owns each partition of the subscribed topics
    correct: true
  - Which committed offsets to keep
  - Which consumers may join the group
explain: Leaders are elected by the controller; a rebalance is about the group's own assignment.
```

```quiz
id: wr-crash
question: A consumer's process is killed with kill -9. With the default settings, when does the group give its partitions to another member?
options:
  - At once, when the TCP connection drops
  - text: After session.timeout.ms (45 s) without a heartbeat, when the coordinator removes it
    correct: true
  - After max.poll.interval.ms (5 minutes)
  - Never, until it restarts
explain: A killed process sends no leave request; only the missing heartbeats tell the coordinator.
```

```quiz
id: wr-poll
question: A consumer's process is alive, but its poll loop has been stuck for ten minutes on a slow call. Which setting gets its partitions to another member?
options:
  - session.timeout.ms
  - heartbeat.interval.ms
  - text: max.poll.interval.ms
    correct: true
  - group.initial.rebalance.delay.ms
explain: The heartbeat thread keeps the session alive; max.poll.interval.ms checks the application is still polling.
```

```quiz
id: wr-heartbeat
question: session.timeout.ms is 30000. What does the documentation suggest for heartbeat.interval.ms?
options:
  - text: No more than 10000, a third of the session timeout
    correct: true
  - 30000, the same value
  - 60000, twice the session timeout
  - It does not matter
explain: Several heartbeats per session mean one or two lost ones do not end it.
```

```quiz
id: wr-generation
question: In the broker's log, "Stabilized group g generation 5 with 2 members". What is the generation?
options:
  - The number of members that ever joined
  - text: The group's version number, one more for every completed rebalance
    correct: true
  - The leader epoch of the coordinator's partition
  - The number of partitions assigned
explain: Members send their generation with commits, so a member from an old generation can be refused.
```

```quiz
id: wr-delay
question: Why did the group's first rebalance take three seconds and the next one a fraction of a second?
options:
  - The first member was slower to start
  - text: group.initial.rebalance.delay.ms holds the first rebalance of an empty group open, so members starting together join in one round
    correct: true
  - The coordinator had to be elected first
  - The topic was still being created
explain: The delay (3000 ms by default) applies only when the group is empty.
```

```task
id: wr-crash-task
title: Watch a crashed member leave the group
goal: |
  The topic `rb-pickers` has 2 partitions. Start two console consumers in the group `pickers` in the background, both with `session.timeout.ms=10000` and bounded with `--timeout-ms`. Once the group is `Stable` with 2 members, kill one of them with `kill -9`. When the group is `Stable` again with 1 member, save the output of `kafka-consumer-groups.sh --describe --group pickers --members` to `~/lab/rebalancing/pickers.txt`.
setup: |
  @include shared/reset.sh
  stop_consumers
  mkdir -p /home/learner/lab/rebalancing
  rm -f /home/learner/lab/rebalancing/pickers.txt
  drop_group pickers
  fresh_topic rb-pickers 2
hints:
  - "Start one with `&`, then the other with `&` and `p=$!` to keep its process id. Use `--command-property session.timeout.ms=10000 --timeout-ms 120000`."
  - "Wait with `w=0; until kafka-consumer-groups.sh ... --describe --group pickers --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done`, then `kill -9 $p`."
  - "Then the same loop for `'Stable +1$'`, and `--describe --group pickers --members > ~/lab/rebalancing/pickers.txt`."
checks:
  - name: pickers.txt shows one member, owning both partitions
    run: awk '$1=="pickers" {print $NF}' /home/learner/lab/rebalancing/pickers.txt
    expect: "2"
  - name: the coordinator removed a failed member of pickers
    run: cat /var/log/kafka/server.log* 2>/dev/null | grep -q 'in group pickers has failed, removing it from the group' && echo yes || echo no
    expect: "yes"
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rb-pickers --group pickers --command-property session.timeout.ms=10000 --timeout-ms 120000 > /dev/null 2>&1 &
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rb-pickers --group pickers --command-property session.timeout.ms=10000 --timeout-ms 120000 > /dev/null 2>&1 &
  p=$!
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pickers --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kill -9 $p
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pickers --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pickers --members > ~/lab/rebalancing/pickers.txt
```
