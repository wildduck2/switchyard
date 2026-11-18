---
id: under-replicated-and-offline
title: Under-replicated and offline partitions
summary: "The most common Kafka page at night: a broker is gone, some partitions are under-replicated and one is offline. Work it as a drill on the three-node cluster: crash a node, read the symptoms a producer sees, gather the evidence with the describe filters, kcat -L, the quorum tool and the controller and state-change logs, find the cause, bring the node back, put leadership back on the preferred replicas, and verify."
minutes: 40
objectives:
  - Work an incident in five steps, symptoms, evidence, cause, fix and verification, and keep notes as you go
  - Tell an under-replicated partition from an under-min-ISR one and an offline one, from `kafka-topics.sh --describe` and its filters
  - Find a dead broker with `klab status`, `kcat -L` and `kafka-metadata-quorum.sh describe --replication`, and its fencing in the active controller's `controller.log`
  - Read leader and ISR changes in `state-change.log`, and tell a crash from a clean stop by the dead node's own `server.log`
  - Restore leadership with `kafka-leader-election.sh --election-type preferred`, and say what `auto.leader.rebalance.enable` does on its own
sources:
  - title: "Basic Kafka operations: graceful shutdown, balancing leadership"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Monitoring: UnderReplicatedPartitions, OfflinePartitionsCount, FencedBrokerCount"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "Broker configs: auto.leader.rebalance.enable, leader.imbalance.check.interval.seconds, broker.session.timeout.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "config/log4j2.yaml in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/config/log4j2.yaml
resources:
  - title: "Google SRE book: Effective troubleshooting"
    url: https://sre.google/sre-book/effective-troubleshooting/
    kind: book
    note: The method this module follows, triage, examine, diagnose, test and treat, written for any system.
---

## How this module works

Each lesson in this module is one kind of incident, and each is a drill: something is broken on purpose, and you work it the way you would at work, in five steps.

1. **Symptoms.** What someone noticed: a producer that errors, a dashboard that turned red, lag that grows. A symptom tells you where to start, not what is wrong.
2. **Evidence.** What the tools and logs say, collected before you change anything. Write down what you ran and what it printed, with the time.
3. **Cause.** The one fact that explains every symptom. If it explains only some of them, keep looking.
4. **Fix.** The smallest change that removes the cause. One change at a time, so you know which one worked.
5. **Verification.** The same evidence again, now healthy, and the symptom gone.

The modules before this one taught each tool on its own. This one uses them together: [[replication-and-isr]] for the ISR and the describe filters, [[a-three-node-cluster]] for elections, [[consumer-groups]] and [[rebalancing]] for groups, [[monitoring]] for the metrics that page you, and [[configuration-and-tuning]] for the settings behind each failure.

Most lessons build their own scratch notes in `~/lab`. Start this one:

```console runnable
$ mkdir -p ~/lab/incident
```

## The drill

The three-node cluster, two topics. `orders` has three partitions with three replicas each and needs two in sync; `--replica-assignment 1:2:3,2:3:1,3:1:2` places them by hand, one partition per comma-separated group, its replicas separated by colons, the preferred leader first. So partition 0 lives on nodes 1, 2 and 3 and prefers node 1, partition 1 prefers node 2, partition 2 node 3, and the drill comes out the same on every run. `audit` has one partition and **one** replica, placed on node 3 with `--replica-assignment 3`, the way a topic ends up when someone creates it with the defaults on a cluster whose `default.replication.factor` is 1:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --replica-assignment 1:2:3,2:3:1,3:1:2 --config min.insync.replicas=2
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic audit --replica-assignment 3
Created topic audit.

$ seq 1 5 | kcat -b localhost:9092 -P -t audit

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders,audit | grep Partition:
	Topic: audit	Partition: 0	Leader: 3	Replicas: 3	Isr: 3	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 2,3,1	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 3	Replicas: 3,1,2	Isr: 3,1,2	Elr: 	LastKnownElr: 
```

This is the healthy picture to compare against later: every ISR as long as its replica list, and each partition led by the first replica in its list, its **preferred** leader. Node 3 holds `audit-0`'s only copy and leads `orders-2`. `Elr` and `LastKnownElr` are empty while all is well; they come up below. Note the time, as you would in a real incident:

```console runnable
$ date -u +%T | tee ~/lab/incident/notes.txt
13:47:42
```

Now the incident. Node 3 dies without warning. `pkill -9` sends SIGKILL, which no process can catch: no controlled shutdown, nothing written on the way out, as a power cut, a kernel panic or the out-of-memory killer would leave it:

```console runnable
$ pkill -9 -f 'kafka[.]Kafka /var/lib/klab/n3/server.properties'
```

`[.]` in the pattern matches a dot, as `\.` would, and also keeps `pkill` from matching a shell whose own command line holds the pattern.

## Symptoms

A producer writing to `audit` is the first to notice. kcat gives up after 5 seconds here, with `-X message.timeout.ms=5000`, instead of the default 300 seconds:

```console runnable
$ echo a6 | kcat -b localhost:9092 -P -t audit -X message.timeout.ms=5000
%3|1794750462.620|FAIL|rdkafka#producer-1| [thrd:localhost:9292/3]: localhost:9292/3: Connect to ipv4#127.0.0.1:9292 failed: Connection refused (after 0ms in state CONNECT)
% ERROR: Local: Broker transport failure: localhost:9292/3: Connect to ipv4#127.0.0.1:9292 failed: Connection refused (after 0ms in state CONNECT)
%3|1794750462.829|FAIL|rdkafka#producer-1| [thrd:localhost:9292/3]: localhost:9292/3: Connect to ipv4#127.0.0.1:9292 failed: Connection refused (after 0ms in state CONNECT, 1 identical error(s) suppressed)
% ERROR: Local: Broker transport failure: localhost:9292/3: Connect to ipv4#127.0.0.1:9292 failed: Connection refused (after 0ms in state CONNECT, 1 identical error(s) suppressed)
% Delivery failed for message: Local: Message timed out
```

The lines starting `%3|` are librdkafka's own log, the library under kcat, with the syslog level after the `%` (3 an error) and the time in seconds since 1970, `1794750462.620`, the same second as the note; the `% ERROR:` lines are kcat's error callback, and the last line is the delivery report. Every one names `localhost:9292/3`: kcat's metadata named node 3 as the leader of `audit-0`, so it kept trying to connect there, and nothing listens on port 9292 any more, so every try was refused. `1 identical error(s) suppressed` is librdkafka logging a repeated error once and counting the repeats. The record never reached a broker: the client could not find a live leader for `audit-0` in 5 seconds. Writes to `orders` keep working, after a pause of a few seconds while the cluster notices, because every `orders` partition has other copies:

```console runnable
$ echo o1 | kcat -b localhost:9092 -P -t orders -X message.timeout.ms=30000 && echo delivered
delivered
```

Two symptoms, then: one topic down completely, another fine. That shape already points at something one topic depends on and the other does not.

## Evidence

**Which partitions.** Three of the describe filters from [[replication-and-isr]] answer it in one look each:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-replicated-partitions
	Topic: audit	Partition: 0	Leader: none	Replicas: 3	Isr: 	Elr: 3	LastKnownElr: 3
	Topic: orders	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 2,1	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 1	Replicas: 3,1,2	Isr: 1,2	Elr: 	LastKnownElr: 

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-min-isr-partitions
	Topic: audit	Partition: 0	Leader: none	Replicas: 3	Isr: 	Elr: 3	LastKnownElr: 3

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --unavailable-partitions
	Topic: audit	Partition: 0	Leader: none	Replicas: 3	Isr: 	Elr: 3	LastKnownElr: 3
```

- **Under-replicated**: all three `orders` partitions, each missing replica 3 from its ISR, and `audit-0`, whose one replica is out of its ISR too. Partition 2, which node 3 led, has a new leader, node 1, the next in its replica list `3,1,2` that was in sync.
- **Under min ISR**: `audit-0` only. `kafka-topics.sh` counts a partition with no leader as under its minimum, and its empty ISR is below the default minimum of 1 as well. Each `orders` partition still has two in sync, its minimum, so `acks=all` writes are accepted. (They are at min ISR now: one more loss and they would stop.)
- **Unavailable**: `audit-0`, with **`Leader: none`**. Its only replica is on node 3, so there is nobody to elect. Its ISR is empty, and node 3 has moved to **`Elr: 3`**: with eligible leader replicas on ([[replication-and-isr]]), a replica whose leaving takes the ISR below its minimum, 1 here, is kept as eligible, since it still holds every committed record. **`LastKnownElr: 3`** records node 3 as the partition's last known leader. When node 3 returns, the controller elects it from there; no other broker has a copy to offer.

Every line names node 3. **Which broker, and is it down or just slow?**

```console runnable
$ klab status
cluster node 1: localhost:9092
cluster node 2: localhost:9192

$ kcat -b localhost:9092 -L -m 5 | sed -n '2,4p'
 2 brokers:
  broker 1 at localhost:9092 (controller)
  broker 2 at localhost:9192

$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093,localhost:9193 describe --replication --human-readable
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status  	
2     	AAAAAAAAAAAAAAAAAAAAAA	145         	0  	47 ms ago         	48 ms ago            	Leader  	
1     	AAAAAAAAAAAAAAAAAAAAAA	145         	0  	183 ms ago        	183 ms ago           	Follower	
3     	AAAAAAAAAAAAAAAAAAAAAA	92          	53 	23866 ms ago      	24313 ms ago         	Follower	
```

`klab status` is the lab's view: no process for node 3. On a real cluster that is `systemctl status kafka`, `kubectl get pods`, or your host monitoring. `kcat -L` (list metadata) prints what the cluster itself tells clients, `-m 5` capping the wait at 5 seconds and `sed -n '2,4p'` keeping lines 2 to 4: two brokers. A fenced broker is left out of the metadata clients get, so this is the cluster agreeing node 3 is gone. kcat's `(controller)` mark is not the active controller: in KRaft the metadata answer names a random live broker there, since clients send their admin requests to any broker, which forwards them. And the quorum tool shows the controller side: node 3 is a voter whose last fetch is about 24 seconds old and whose log has stopped at offset 92, 53 behind the leader's 145, as [[kraft-and-the-controller]] showed. The quorum leader, the active controller, is node 2 here. `DirectoryId` is all `A`s, the zero ID, because klab's cluster is a static quorum, which does not track directories. Two voters of three remain, a majority, so the cluster can still change its metadata. `--bootstrap-controller` lists only the two live controllers, to keep the admin client from warning about the dead one.

**What the controller decided, and when.** The active controller is the quorum leader, node 2 here; on your run it may be another node, which is why the first command asks. It writes its decisions to `controller.log`:

```console runnable
$ L=$(kafka-metadata-quorum.sh --bootstrap-controller localhost:9093,localhost:9193 describe --status | awk '/^LeaderId:/ {print $2}'); echo $L
2

$ grep -E 'Fencing broker 3|broker 3' /var/lib/klab/n$L/logs/controller.log | tail -3 | cut -c1-200
[2026-11-15 13:47:17,124] INFO [QuorumController id=2] Replayed BrokerRegistrationChangeRecord modifying the registration for broker 3: BrokerRegistrationChangeRecord(brokerId=3, brokerEpoch=29, fence
[2026-11-15 13:47:51,434] INFO [QuorumController id=2] Fencing broker 3 at epoch 29 because its session has timed out. (org.apache.kafka.controller.ReplicationControlManager)
[2026-11-15 13:47:51,456] INFO [QuorumController id=2] Replayed BrokerRegistrationChangeRecord modifying the registration for broker 3: BrokerRegistrationChangeRecord(brokerId=3, brokerEpoch=29, fence
```

`awk '/^LeaderId:/ {print $2}'` keeps the second word of the `LeaderId:` line, and `$L` then picks that node's log directory. The middle line, from `ReplicationControlManager`, is the cause in the controller's words: node 3 stopped heartbeating, and after `broker.session.timeout.ms` (9 seconds) the controller **fenced** it, took it out of every ISR and moved its leaderships. The two `Replayed BrokerRegistrationChangeRecord` lines are the records the controller applies to the metadata: the first, from before the note, unfenced node 3 when the cluster started; the last is the fencing itself. Compare the fencing's timestamp, 13:47:51, with your note, 13:47:42: about 9 seconds after it. The session runs from the last heartbeat the controller received, and a broker heartbeats every `broker.heartbeat.interval.ms` (2 seconds), so a crash is fenced 7 to 9 seconds after it happens, and a moment more while the controller gets to it. Had node 3 been the active controller itself, the two others would first have elected a new one, and the fencing would come a few seconds later in the new leader's log.

**What each broker applied.** Every broker records the leader and ISR changes it acts on in `state-change.log`, a file of its own (the `state.change.logger` in `log4j2.yaml`):

```console runnable
$ grep -E 'orders-2|audit-0' /var/lib/klab/n1/logs/state-change.log | tail -3 | cut -c1-200
[2026-11-15 13:47:25,258] INFO [Broker id=1] Creating new partition orders-2 with topic id E1AwRYzdQHyS1hKJLitIGA. (state.change.logger)
[2026-11-15 13:47:25,387] INFO [Broker id=1] Follower orders-2 starts at leader epoch 0 from offset 0 with partition epoch 0 and high watermark 0. Current leader is 3. Previous leader None and previou
[2026-11-15 13:47:51,523] INFO [Broker id=1] Leader orders-2 with topic id Some(E1AwRYzdQHyS1hKJLitIGA) starts at leader epoch 1 from offset 0 with partition epoch 1, high watermark 0, ISR [1,2], addi
```

Node 1 created `orders-2` as a follower, at leader epoch 0, with node 3 as its leader (`Current leader is 3`). At 13:47:51, a few tens of milliseconds after the fencing, it became the leader, at leader epoch 1, with the ISR `[1,2]`: node 3 is out. That is the `Leader: 1` of `orders-2` in the describe above; the leader epoch goes up by one with every new leader. No line mentions `audit-0`: node 1 holds no replica of it, and nobody was given its leadership.

**What the dead node says.** Last, the node itself. A clean stop ends its `server.log` with a shutdown message; a crash ends it mid-work:

```console runnable
$ grep -c 'shut down completed' /var/lib/klab/n3/logs/server.log
0

$ tail -n 1 /var/lib/klab/n3/logs/server.log | cut -c1-120
[2026-11-15 13:47:32,897] INFO [Partition audit-0 broker=3] Log loaded for partition audit-0 with initial high watermark
```

No shutdown line: the process was killed from outside. On a real machine the next places to look are `kafkaServer.out` for a `java.lang.OutOfMemoryError` (the JVM dying of its heap), the kernel log for the OOM killer (`sudo dmesg -T | grep -i oom`, `journalctl -k`), and the host's own health: a machine that rebooted shows it in `uptime` and `last reboot`.

## Cause

One broker, node 3, crashed. That explains every symptom: three partitions lost one copy each and stayed writable; one partition had its only copy there and went offline. Write it down:

```console runnable
$ echo "$(date -u +%R) node 3 crashed (SIGKILL, no shutdown line); orders under-replicated, audit-0 offline (RF 1)" >> ~/lab/incident/notes.txt
```

There are two causes, in fact, and the second matters more. The crash is the trigger, and machines will always crash. That a crash took data offline is the topic's design: `audit` has one replica. The lasting fix for that is a replication factor of 3 ([[reassignment-and-scaling]] raises one with a reassignment).

## Fix

Bring node 3 back. Its data is intact, so it rejoins as a follower, catches up and rejoins the ISRs:

```console runnable
$ klab start 3
node 3 started

$ i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-replicated-partitions | grep -q . && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done; echo "waited $i s"
waited 0 s
```

The loop runs the under-replicated filter once a second until it prints nothing (`grep -q .` is true while any line is left), and gives up after 60 tries so a missing state cannot hang the lab. Here it found nothing on the first look: `klab start` returns once node 3 logs `Kafka Server started`, and with one record to copy, `o1`, it was back in every ISR by then.

```tip If the node cannot come back
If node 3's disk were gone, `audit-0` would stay offline: its data existed nowhere else. The choices then are to wait for the disk, or to accept the loss and let another broker lead an empty partition with an **unclean** election, which [[replication-and-isr]] ran. Kafka never does that by itself while `unclean.leader.election.enable` is false, the default.
```

## Leadership after the return

Everything is in sync again, but look at the leaders:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders,audit | grep Partition: | cut -f3-5
Partition: 0	Leader: 3	Replicas: 3
Partition: 0	Leader: 1	Replicas: 1,2,3
Partition: 1	Leader: 2	Replicas: 2,3,1
Partition: 2	Leader: 1	Replicas: 3,1,2
```

`cut -f3-5` keeps the third to fifth tab-separated fields (each line starts with a tab, so the first field is empty and the second is the topic); the first line is `audit-0`, then the three `orders` partitions. `orders-2` is still led by node 1, though its preferred leader, node 3, is back. A restarted broker comes back as a follower for all its partitions, as the operations guide says, and serves no client reads or writes until it leads again: node 1 now carries two leaderships and node 3 none of `orders`, so node 1 takes more of the produce and fetch load. `audit-0` came back with node 3, its only possible leader.

The controller fixes this by itself. With **`auto.leader.rebalance.enable=true`**, the default, it checks every `leader.imbalance.check.interval.seconds` (300) and moves the leadership of every partition led by someone other than its preferred replica back to that replica, where it is in sync. Five minutes is long during an incident, so run the election yourself, as the guide shows:

```console runnable
$ kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
Successfully completed leader election (PREFERRED) for partitions orders-2
```

`--election-type preferred` asks the controller to make the first replica of each partition its leader, where that replica is in the ISR; `--all-topic-partitions` covers every partition. The tool names only the partition whose leader changed, `orders-2`; every other one was led by its preferred replica already. For one partition, `--topic orders --partition 2` instead. A partition already led by its preferred replica is left alone, and one whose preferred replica is not in sync is refused, so this is always safe to run.

## Verification

The same evidence as before, now healthy:

```console runnable
$ for f in --under-replicated-partitions --under-min-isr-partitions --unavailable-partitions; do printf '%s: ' $f; kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal $f | grep -c Partition; done
--under-replicated-partitions: 0
--under-min-isr-partitions: 0
--unavailable-partitions: 0

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders | awk '/Partition:/ {split($8, r, ","); print $4, ($6 == r[1] ? "preferred" : "NOT preferred")}'
0 preferred
1 preferred
2 preferred

$ echo a6 | kcat -b localhost:9092 -P -t audit && kcat -b localhost:9092 -C -t audit -e -q | tail -n 2
5
a6
```

The `for` loop runs each filter and counts its partition lines. The `awk` program splits each partition line into words: `$4` is the partition number, `$6` the leader and `$8` the replica list, which `split` cuts at the commas into `r`, so `r[1]` is the preferred replica. And the producer that failed at the start now delivers: `tail -n 2` shows the last of the five old records and the new one.

```console runnable
$ echo "$(date -u +%R) node 3 restarted, ISRs full, preferred election run; follow-up: audit to RF 3" >> ~/lab/incident/notes.txt; cat ~/lab/incident/notes.txt
13:47:42
13:48 node 3 crashed (SIGKILL, no shutdown line); orders under-replicated, audit-0 offline (RF 1)
13:48 node 3 restarted, ISRs full, preferred election run; follow-up: audit to RF 3
```

The first line is `date -u +%T`, the time to the second. The two `echo` lines put `$(date -u +%R)`, the hour and minute in UTC, in front of their text, so every note carries the clock's time. That is the time the note was written, not the time of the event: the crash itself was at 13:47:42, right after the first line was written. Those notes are the start of the incident review: what happened, when, what fixed it, and what should change so it cannot happen the same way again.

## What the dashboards would have shown

The same evidence, as metrics ([monitoring](https://kafka.apache.org/44/operations/monitoring/)), which is how this incident pages someone in production:

| Metric | During the incident | Normal |
| --- | --- | --- |
| `kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions` | above 0 on nodes 1 and 2 | 0 |
| `kafka.controller:type=KafkaController,name=OfflinePartitionsCount` | 1, on the active controller | 0 |
| `kafka.controller:type=KafkaController,name=FencedBrokerCount` | 1 | 0 |
| `kafka.server:type=ReplicaManager,name=IsrShrinksPerSec` | a burst, then 0 | 0 |
| `kafka.controller:type=ControllerStats,name=LeaderElectionRateAndTimeMs` | non-zero | 0 except during failures |

[[monitoring]] covers reading and alerting on them. An `OfflinePartitionsCount` above zero is a page at any hour; `UnderReplicatedPartitions` above zero for more than a few minutes is one in the morning.

```mistakes
- **Restarting brokers before collecting evidence.** A restart can clear the very state that explained the failure, and the logs roll every hour. Note the time and run the filters first.
- **Reading under-replicated as "down".** Under-replicated partitions still serve reads and writes; unavailable ones do not, and under-min-ISR ones refuse `acks=all` writes. Triage by the worst filter that prints something.
- **Looking for the fencing in every controller's log.** Only the active controller decides; find it with `describe --status` first.
- **Stopping at the trigger.** The crash explains the under-replicated partitions; only the replication factor of 1 explains the offline one.
- **Forgetting leadership after a restart.** A restarted broker leads nothing until a preferred election, manual or the controller's automatic one every 5 minutes.
- **Running an unclean election to end an outage quickly.** It brings the partition back by throwing away whatever the dead replica had that the new leader lacks.
```

## Practice

```quiz
id: uo-filters
question: Node 2 of three is down. `--under-replicated-partitions` lists five partitions, and `--unavailable-partitions` one, which `--under-min-isr-partitions` lists too. Which partition needs you first?
options:
  - The five under-replicated ones, since there are more of them
  - text: The unavailable one, since nobody can read or write it
    correct: true
  - None; the cluster heals itself
  - The under-replicated ones that still have a leader
explain: Unavailable beats under-min-ISR, which beats under-replicated. Under-replicated partitions still work, and kafka-topics.sh counts every partition without a leader as under min ISR as well.
```

```quiz
id: uo-leader-none
question: 'In Kafka 4.4, a partition whose only replica is on a fenced broker shows `Leader: none`, an empty `Isr`, `Elr: 3` and `LastKnownElr: 3`. What do the last two say?'
options:
  - The controller has not noticed the failure yet
  - text: Node 3 left the ISR still holding every committed record, so the controller keeps it as eligible and as the last known leader, to elect when it returns
    correct: true
  - Node 3's data is lost and must be restored from a backup
  - They are left over from before the crash and mean nothing
explain: With eligible leader replicas, the controller lets the ISR empty and remembers which replica can still lead without losing data; here only node 3 can.
```

```quiz
id: uo-crash-or-stop
question: How do you tell from the dead broker's own server.log that it crashed rather than being stopped?
options:
  - The log is deleted after a crash
  - text: A clean stop ends with the shutdown-completed message; a crash ends on an ordinary line with no shutdown at all
    correct: true
  - A crash writes CRASH at the end
  - The two cannot be told apart
explain: A process killed with SIGKILL writes nothing on the way out; look at kafkaServer.out and the kernel log next.
```

```quiz
id: uo-preferred
question: A broker came back an hour ago and leads none of its partitions, although auto.leader.rebalance.enable is true. What is the likeliest reason?
options:
  - text: The broker is still out of the ISR of its partitions
    correct: true
    why: A preferred replica that is not in sync cannot be elected, by hand or by the controller.
  - The controller only rebalances leaders once a day
  - Preferred elections are disabled in KRaft
  - The broker must be restarted twice
explain: Check --under-replicated-partitions; once it is in sync, the next check (every 300 s) or kafka-leader-election.sh moves leadership back.
```

```command
id: uo-cmd-preferred
question: Move the leadership of every partition back to its preferred replica, on the cluster at localhost:9092.
accept:
  - kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
pattern: '^kafka-leader-election\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--election-type (preferred|PREFERRED))(?=.*--all-topic-partitions)(?:--bootstrap-server localhost:9092|--election-type (preferred|PREFERRED)|--all-topic-partitions| )+$'
placeholder: kafka-leader-election.sh …
```

```task
id: uo-heal
title: Work the outage
goal: |
  The three-node cluster has had an incident: producers to `ledger` time out, and the dashboards show under-replicated partitions. Find the broker that is gone and write its node id to `~/lab/incident/down.txt`. Write the name of the topic that is fully offline to `~/lab/incident/offline.txt`. Then bring the broker back, wait until nothing is under-replicated, and make every partition of `payments` and `ledger` led by its preferred replica again.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir incident
  rm -f /home/learner/lab/incident/down.txt /home/learner/lab/incident/offline.txt
  ctopic payments --partitions 3 --replication-factor 3 --config min.insync.replicas=2
  ctopic ledger --replica-assignment 2
  seq 1 3 | kcat -b $B3 -P -t ledger
  crash 2
  i=0
  until kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic ledger --unavailable-partitions 2>/dev/null | grep -q Partition || [ "$i" -ge 30 ]; do i=$((i + 1)); sleep 1; done
folder: /home/learner/lab/incident
hints:
  - "`klab status` lists the nodes that run; `--unavailable-partitions` prints the offline partition with its topic in the second field."
  - "`klab start N`, then repeat `--under-replicated-partitions` until it prints nothing."
  - "`kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions`"
checks:
  - name: down.txt says 2
    run: cat /home/learner/lab/incident/down.txt
    expect: "2"
  - name: offline.txt says ledger
    run: cat /home/learner/lab/incident/offline.txt
    expect: ledger
  - name: all three nodes run
    run: klab status | grep -c '^cluster node'
    expect: "3"
  - name: nothing is under-replicated or unavailable
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --exclude-internal --under-replicated-partitions 2>/dev/null | grep -c Partition; kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --exclude-internal --unavailable-partitions 2>/dev/null | grep -c Partition
    expect: |
      0
      0
    within: 60
  - name: every partition of payments and ledger has its preferred leader
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic payments,ledger 2>/dev/null | awk '/Partition:/ {split($8, r, ","); if ($6 != r[1]) bad++} END {print bad + 0}'
    expect: "0"
    within: 30
solution: |
  klab status
  kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --unavailable-partitions
  echo 2 > ~/lab/incident/down.txt
  echo ledger > ~/lab/incident/offline.txt
  klab start 2
  i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-replicated-partitions | grep -q . && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
```

## Back to one node

```console runnable
$ klab stop
stopped
```

The cluster is stopped and its data deleted, and the single node is back on localhost:9092 for the next lesson.
