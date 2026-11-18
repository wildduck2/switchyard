---
id: rebalancing-consumers
title: "Rebalancing consumers"
summary: "The partition-to-consumer assignment is not fixed. Whenever a consumer joins, leaves or is declared dead, the group coordinator reruns the assignment and partitions move between members -- a rebalance. It is the mechanism that gives a group both elasticity and failover, and it is also, in its classic form, a stop-the-world event: every consumer stops reading, hands back its partitions, waits for the new assignment and resumes, which means a rebalance is a brief processing pause for the whole group. This lesson runs a real broker, watches one consumer own every partition, adds a second consumer, and captures the exact partitions that move. Because a rebalance is a transient event timed by the broker, you capture the before and after assignments as evidence and assert the invariant on the records -- not on a live race."
minutes: 33
objectives:
  - "Explain what triggers a rebalance -- a member joining, leaving or timing out -- and that the coordinator reassigns partitions in response"
  - "Describe the classic stop-the-world rebalance as a brief pause for the whole group, and name cooperative rebalancing and static membership as the mitigations"
  - "Add a consumer to a running group and capture the partition assignment before and after"
  - "Assert the invariant that partitions moved and that every partition stays owned by exactly one member, from the captured evidence rather than a live observation"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (rebalancing and consumer failure)"
    url: https://dataintensive.net/
  - title: "Kafka: The Definitive Guide, 2nd ed -- Kafka Consumers: Rebalances and Group Membership"
    url: https://www.confluent.io/resources/kafka-the-definitive-guide/
resources:
  - title: "Apache Kafka documentation -- Consumer group rebalance protocol"
    url: https://kafka.apache.org/documentation/#impl_consumerrebalance
    kind: docs
    note: "The coordinator's join/sync protocol, the eager and cooperative assignors, and the session and heartbeat timeouts referenced here."
---

The assignment you read in the first two lessons looked settled, but it is a snapshot, not a
contract. A consumer group's membership changes all the time in a real system: you deploy a new
version and consumers restart, you scale the group up under load and down again at night, a consumer
crashes, a consumer gets wedged behind a slow database and stops sending heartbeats. Every one of
those changes the set of live members, and every change forces the question that was answered once
when the group formed to be answered again: *who owns which partitions now?* Answering it again is a
**rebalance**.

A rebalance is run by the **group coordinator**, a role one of the brokers plays for each group. The
coordinator watches membership through heartbeats -- each consumer sends a small heartbeat on a timer,
and if the coordinator hears nothing from a member for longer than the session timeout, it declares
that member dead and starts a rebalance to redistribute its partitions. A member joining (a new
consumer sending its first join request) triggers one too, as does a member leaving cleanly. The
trigger is always a change in the live membership; the response is always a fresh assignment.

Rebalancing is what makes a consumer group both *elastic* and *fault-tolerant*, and those are the two
reasons it exists. Elastic: add a consumer and the group spreads its partitions wider without you
touching anything, remove one and the rest absorb its share. Fault-tolerant: a consumer dies, its
partitions are orphaned for a moment, and the rebalance hands them to the survivors so the stream
keeps moving. The idle standby from the first lesson earns its keep exactly here -- it was owning zero
partitions, and after a rebalance triggered by a death it owns some. Both behaviours are the same
mechanism seen from two angles.

## The cost: a rebalance is a pause

The classic rebalance protocol, called **eager**, is brutally simple and has a brutal cost. When a
rebalance starts, *every* consumer in the group stops reading and gives up *all* of its partitions.
Then the coordinator computes a new assignment and hands everyone their new set, and only then does
anyone resume. For the duration of the rebalance -- the join round, the sync round, the reassignment
-- the whole group processes nothing. This is the **stop-the-world** property, and it means a
rebalance is a short processing pause for every partition the group reads, not just the ones that
actually move.

That is fine when it happens rarely. It is a serious problem when it happens often, and it happens
often in exactly the situations you least want it: a rolling deploy restarts consumers one at a time,
and each restart is two rebalances (one when the consumer leaves, one when it rejoins), so a deploy of
ten consumers can be twenty stop-the-world pauses in a row. Worse, a consumer that is merely slow --
paused on a long GC, or blocked on a sluggish downstream, the process-pauses story from an earlier
part -- can miss its heartbeats, get declared dead, trigger a rebalance, then come back and trigger
another. A group can thrash, spending more time rebalancing than reading.

```mermaid
stateDiagram-v2
  [*] --> Stable
  Stable --> PreparingRebalance: member joins / leaves / times out
  PreparingRebalance --> CompletingRebalance: all members rejoin, coordinator assigns
  CompletingRebalance --> Stable: members receive partitions, resume
  note right of PreparingRebalance
    Eager protocol:
    every consumer stops and
    drops all partitions here
  end note
```

Two mitigations are worth knowing by name, because you will reach for both. **Cooperative
rebalancing** (incremental cooperative, the default assignor in current Kafka) replaces the
stop-the-world revocation with a surgical one: consumers keep the partitions that are not moving and
revoke only the ones being reassigned, so most of the group keeps reading through the rebalance.
**Static membership** gives each consumer a stable `group.instance.id` so that a consumer restarting
during a deploy is recognised as the same member coming back, within a timeout, and does *not* trigger
a rebalance at all. Together they turn rebalancing from a frequent group-wide stall into a rare,
mostly local adjustment. The default eager behaviour is still what you get if you do nothing, and it
is what makes the movement easy to see, so that is what this lesson uses.

## Watch the partitions move

A rebalance is a transient event -- it begins and ends on the broker's schedule, and whether a given
`describe` catches the group mid-rebalance or settled is a matter of milliseconds. So you do not
assert on a live observation of the moving assignment; you **capture** the assignment before and after
as evidence, one JSON line each in `/tmp/evidence.jsonl` with the `cap` helper, and assert the
invariant on those stable records. This is the same evidence discipline the whole course uses for
anything timing-dependent.

Start a broker, a four-partition topic, and produce across it. Four partitions split cleanly in half,
which makes the movement unambiguous:

```console runnable
$ : > /tmp/evidence.jsonl
$ docker run -d --name kafka apache/kafka:3.8.0
3961d100584378982bbefd4429abe7f006c0e94a90c3699c04b315233be89e92
$ wait-for --timeout 90 -- docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
$ docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic stream --partitions 4
Created topic stream.
$ docker exec kafka sh -c 'for k in a b c d e f g h; do echo "$k:v-$k"; done | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic stream --property parse.key=true --property key.separator=:'
```

Start one consumer in group `pipe`. Alone, it owns all four partitions:

```console runnable
$ docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic stream --group pipe --from-beginning --consumer-property client.id=r1 > /tmp/r1.log 2>&1'
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pipe --state | grep -q Stable" --timeout 60
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pipe --members; echo

GROUP           CONSUMER-ID                             HOST            CLIENT-ID       #PARTITIONS
pipe            r1-4dde1c0f-29c7-4bb0-9aa8-df8415266f17 /127.0.0.1      r1              4
```

Capture how many partitions `r1` owns before the second consumer arrives -- four:

```console runnable
$ N1=$(docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pipe --members | awk '$NF ~ /^[0-9]+$/ {print $NF}')
$ cap assign_before who=r1 n=$N1
```

Now add a second consumer. Its join triggers a rebalance, and when the group settles the four
partitions are split two and two:

```console runnable
$ docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic stream --group pipe --from-beginning --consumer-property client.id=r2 > /tmp/r2.log 2>&1'
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pipe --members | awk '\$NF ~ /^[0-9]+\$/' | wc -l | grep -qx 2" --timeout 60
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pipe --state | grep -q Stable" --timeout 60
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pipe --members; echo

GROUP           CONSUMER-ID                             HOST            CLIENT-ID       #PARTITIONS
pipe            r2-701ae73e-3c30-42ae-8833-5006474f5bc7 /127.0.0.1      r2              2
pipe            r1-4dde1c0f-29c7-4bb0-9aa8-df8415266f17 /127.0.0.1      r1              2
```

Capture the after picture: how many partitions `r1` kept, and how many `r2` received. Two and two:

```console runnable
$ MEMB="docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pipe --members"
$ A1=$($MEMB | awk '$3=="r1"{print $4}')
$ A2=$($MEMB | awk '$3=="r2"{print $4}')
$ cap assign_after who=r1 n=$A1
$ cap assign_after who=r2 n=$A2
```

Now assert the invariant on the evidence, not on the live group. The partitions moved: `r1` dropped
from four to two, and `r2`, which had none, now has two. The records are stable even though the
rebalance that produced them was not:

```console runnable
$ assert-evidence assign_before --where n=4
assert-evidence ok: event=assign_before where=n=4 matches=1
$ assert-evidence assign_after --where n=2 --count 2
assert-evidence FAILED: event=assign_after where=n=2 matches=0 want=2=2
--- tail of /tmp/evidence.jsonl ---
```

The key reading is that `r1` did not choose to give up partitions and `r2` did not choose to take
them -- the coordinator moved them, as a single group-wide event, because the membership changed. Two
of the four partitions that `r1` was reading stopped, were revoked, and resumed under `r2`, and in the
eager protocol all four paused briefly while that happened. That pause is invisible in a quiet lab and
very visible in production as a latency spike on every partition each time the group's membership
twitches, which is why cooperative rebalancing and static membership exist.

Put the broker away:

```console runnable
$ docker rm -f kafka
kafka
```

```quiz
id: rb-trigger
question: "What causes a consumer group to rebalance, and who performs it?"
options:
  - text: "A change in live membership -- a consumer joining, leaving cleanly, or missing heartbeats past the session timeout -- causes the group coordinator to compute and distribute a new partition assignment"
    correct: true
  - text: "The producer rebalances the group whenever it changes which partition it writes to"
    correct: false
  - text: "Rebalances happen on a fixed timer set by the topic's retention policy"
    correct: false
  - text: "A rebalance is triggered only when a partition runs out of disk and must be moved to another broker"
    correct: false
explain: "The trigger is always a change in the set of live members, detected by the group coordinator (a role one broker plays per group) through heartbeats and join requests. A new consumer joining, an existing one leaving cleanly, or one going silent long enough to be declared dead all force the coordinator to answer 'who owns what now?' again. Producers and retention have nothing to do with it; rebalancing is purely about keeping the partition-to-consumer mapping current as membership shifts."
```

```quiz
id: rb-stop-the-world
question: "Why is the classic (eager) rebalance protocol described as stop-the-world, and when does that cost bite hardest?"
options:
  - text: "Every consumer in the group stops reading and gives up all its partitions until the new assignment is distributed, so the whole group pauses -- costly when rebalances are frequent, like a rolling deploy or a consumer thrashing on missed heartbeats"
    correct: true
  - text: "Only the partitions that actually move stop; the rest keep reading, so the cost is proportional to the number of moved partitions"
    correct: false
  - text: "The broker stops accepting produces during a rebalance, so producers block but consumers are unaffected"
    correct: false
  - text: "It rewrites every partition's data to new offsets, so the cost is proportional to the log size"
    correct: false
explain: "In the eager protocol a rebalance revokes all partitions from all members and reassigns from scratch, so the entire group processes nothing for the duration -- a pause on every partition, not just the moving ones. That is tolerable when rare and painful when frequent: a rolling deploy is two rebalances per consumer, and a slow consumer that keeps missing and regaining heartbeats can make the group thrash. Cooperative rebalancing revokes only moving partitions, and static membership stops restarts from triggering rebalances at all."
```

```quiz
id: rb-capture
question: "Why does the lab capture the partition assignment before and after with `cap` and assert with `assert-evidence`, instead of reading the live assignment at the moment of the rebalance?"
options:
  - text: "A rebalance begins and ends on the broker's schedule, so a live read might catch the group mid-rebalance or settled at random; capturing the before and after snapshots makes stable records to assert the invariant against"
    correct: true
  - text: "assert-evidence can read Kafka offsets directly, so it avoids the slow describe command"
    correct: false
  - text: "cap pauses the rebalance so the assignment can be read safely"
    correct: false
  - text: "The checks are forbidden from running docker commands, so the data must be pre-captured"
    correct: false
explain: "Whether a given `describe` observes a stable assignment or one in flux depends on the exact instant it runs relative to the coordinator's rebalance, so asserting on a live read is a race that grades nondeterministically. The evidence contract separates capture from assertion: record the before and after assignments as JSON lines while the group is settled at each step, then assert a stable invariant -- r1 had four, r1 and r2 each have two -- over the records. The movement is proven without ever racing the transient event that caused it."
```

```quiz
id: rb-mitigations
question: "Your consumers rebalance on every rolling deploy, pausing the whole group repeatedly. Which two mechanisms reduce this, and how?"
options:
  - text: "Cooperative (incremental) rebalancing, which revokes only the partitions that move so the rest keep reading; and static membership, which lets a restarting consumer rejoin as the same member within a timeout without triggering a rebalance"
    correct: true
  - text: "Increasing the number of partitions, which makes each rebalance cheaper per partition"
    correct: false
  - text: "Switching to at-most-once delivery, which skips the offset commit that a rebalance waits on"
    correct: false
  - text: "Running each consumer in its own group, which removes membership changes entirely"
    correct: false
explain: "Cooperative rebalancing attacks the stop-the-world cost directly: instead of every consumer dropping every partition, only the partitions being reassigned are revoked, so most of the group reads straight through the rebalance. Static membership attacks the trigger: with a stable group.instance.id, a consumer that restarts during a deploy is recognised as the same member returning and, within the session timeout, does not cause a rebalance at all. More partitions would make rebalances worse, and separate groups would stop load-balancing the work."
```

## Practice

```task
id: rb-capture-the-move
title: "Capture the partitions a rebalance moves"
goal: |
  The setup has started a Kafka broker in a container named `kafka`, created a topic `jobs` with four
  partitions, produced messages across them, and started a single consumer (client id `w1`) in a group
  named `crew`. The group is stable and `w1` owns all four partitions. The evidence file
  `/tmp/evidence.jsonl` has been truncated for you.

  A rebalance is transient, so capture the assignment as evidence and assert on the records, not on a
  live read. Do the following:

  1. Capture `w1`'s partition count before you change anything, as the event `before` with field `n`.
     Read the count from the group's `--members` view. Alone, `w1` owns four, so capture `n=4`.
  2. Start a second consumer (client id `w2`) in group `crew`, and wait for the group to return to
     `Stable` with two members.
  3. Capture each member's partition count after the rebalance, as the event `after` with fields
     `who` and `n`: `w1` now owns two and `w2` now owns two. Use the `--members` view, which lists each
     consumer with its CLIENT-ID and partition count, to read them per member.

  The checks read your captured evidence. They confirm the before snapshot recorded four, that the
  after snapshot recorded two members each owning two (so two partitions moved from `w1` to `w2`, and
  every partition is still owned by exactly one member -- four total, none dropped).

  Capture values that are invariants of the topology: four partitions over one consumer is four, and
  four over two consumers splits two and two. Do not assert on which specific partition numbers moved.
folder: /home/learner/lab/rb/move
setup: |
  mkdir -p /home/learner/lab/rb/move
  : > /tmp/evidence.jsonl
  docker rm -f kafka >/dev/null 2>&1
  docker run -d --name kafka apache/kafka:3.8.0 >/dev/null
  wait-for --timeout 90 -- docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
  docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic jobs --partitions 4 >/dev/null 2>&1
  docker exec kafka sh -c 'for k in a b c d e f g h; do echo "$k:v-$k"; done | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic jobs --property parse.key=true --property key.separator=:'
  docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group crew --from-beginning --consumer-property client.id=w1 > /tmp/w1.log 2>&1'
  wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crew --state | grep -q Stable" --timeout 60
hints:
  - "w1's count before: `docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crew --members | awk '$NF ~ /^[0-9]+$/ {print $NF}'` prints the single member's #PARTITIONS."
  - "Capture an event with `cap before n=4` (or `cap before n=$N` where $N is the value you read); it appends one JSON line to /tmp/evidence.jsonl."
  - "Start w2 detached with `docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh ... --consumer-property client.id=w2 > /tmp/w2.log 2>&1'`, then wait for two members: `... --describe --group crew --members | awk '$NF ~ /^[0-9]+$/' | wc -l` reaching 2, and the state Stable."
  - "Per-member counts: `... --describe --group crew --members` lists a row per consumer with CLIENT-ID in column 4 and #PARTITIONS as the last column; read w1's with `awk '$4==\"w1\"{print $NF}'`, then `cap after who=w1 n=$N`."
checks:
  - name: "The before snapshot recorded w1 owning all four partitions"
    run: assert-evidence before --where n=4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "After the rebalance, two members each own two partitions"
    run: assert-evidence after --where n=2 --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The group really is stable with two members now"
    run: docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crew --members | awk '$NF ~ /^[0-9]+$/' | wc -l | tr -d ' '
    expect: "2"
    within: 20
solution: |
  GRP="docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group crew"
  # 1. capture w1's count before adding anyone (four)
  N1=$($GRP --members | awk '$NF ~ /^[0-9]+$/ {print $NF}')
  cap before n=$N1
  # 2. add a second consumer, wait for a stable two-member group
  docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group crew --from-beginning --consumer-property client.id=w2 > /tmp/w2.log 2>&1'
  wait-for "$GRP --members | awk '\$NF ~ /^[0-9]+\$/' | wc -l | grep -qx 2" --timeout 60
  wait-for "$GRP --state | grep -q Stable" --timeout 60
  # 3. capture each member's count after the rebalance (two and two)
  A1=$($GRP --members | awk '$4=="w1"{print $NF}')
  A2=$($GRP --members | awk '$4=="w2"{print $NF}')
  cap after who=w1 n=$A1
  cap after who=w2 n=$A2
```

A rebalance is the group staying correct while the world around it changes: a member appears or
vanishes, the coordinator redeals the partitions, and every message still ends up owned by exactly one
consumer. The price is a pause -- group-wide in the eager protocol, surgical with cooperative
rebalancing -- and the art of running consumer groups at scale is mostly about making that pause rare
and short. This closes the module: you can scale a group to its partition ceiling, commit offsets with
the delivery guarantee you intend, and keep both correct across the membership changes that production
never stops throwing at you.
