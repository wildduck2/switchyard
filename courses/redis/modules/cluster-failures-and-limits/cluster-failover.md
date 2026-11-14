---
id: cluster-failover
title: Failover in a cluster
summary: "A cluster replaces a failed primary by itself: its replicas wait a ranked delay, ask the primaries for votes, and the winner takes the slots under a new config epoch. Watch one, then fail over by hand with CLUSTER FAILOVER and its FORCE and TAKEOVER options, move replicas with CLUSTER REPLICATE, see replica migration hand a spare replica to an orphaned primary, and stop a replica from ever taking over."
minutes: 45
objectives:
  - Explain how a replica wins a failover election, and why the cluster refuses commands until it does
  - Follow an automatic failover in the logs, and see the old primary come back as a replica
  - Fail over by hand with CLUSTER FAILOVER, and choose between the default, FORCE and TAKEOVER
  - Move replicas with CLUSTER REPLICATE, and explain replica migration and nofailover
sources:
  - title: "Redis cluster specification: replica election and promotion"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "CLUSTER FAILOVER"
    url: https://redis.io/docs/latest/commands/cluster-failover/
  - title: "CLUSTER COUNT-FAILURE-REPORTS"
    url: https://redis.io/docs/latest/commands/cluster-count-failure-reports/
  - title: "CLUSTER REPLICATE"
    url: https://redis.io/docs/latest/commands/cluster-replicate/
---

## A primary fails

Start a cluster of three primaries with a replica each, with a node timeout of 3 seconds, and write a key. `user:1` is in slot 10778, on 7001:

```console runnable
$ rlab stop

$ rlab cluster 3 1 --cluster-node-timeout 3000
cluster 7000-7005: 3 primaries, replicas for each: 1

$ redis-cli -c -p 7000 SET user:1 Tara
OK

$ r=$(redis-cli -p 7001 CLUSTER REPLICAS $(redis-cli -p 7001 CLUSTER MYID) | cut -d ' ' -f 2 | cut -c 11-14); echo "7001's replica: $r"
7001's replica: 7003

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep -E '^cluster_(current|my)_epoch' | tr -d '\r' | paste -sd ' ')"; done
7000 cluster_current_epoch:6 cluster_my_epoch:1
7001 cluster_current_epoch:6 cluster_my_epoch:2
7002 cluster_current_epoch:6 cluster_my_epoch:3
```

`DEBUG SLEEP` makes 7001 stop answering for 15 seconds, as if its machine had hung. Run it in the background, and wait for its replica to become a primary:

```console runnable
$ (redis-cli -p 7001 DEBUG SLEEP 15 > /dev/null &); s=$(date +%s)

$ for i in $(seq 150); do redis-cli -p $r ROLE | head -1 | grep -q master && break; sleep 0.1; done; echo "promoted after $(( $(date +%s) - s )) s"
promoted after 6 s

$ redis-cli -p 7000 CLUSTER NODES | awk '{ print $2, $3, $7 }' | sort
127.0.0.1:7000@17000 myself,master 1
127.0.0.1:7001@17001 master,fail 2
127.0.0.1:7002@17002 master 3
127.0.0.1:7003@17003 slave 2
127.0.0.1:7004@17004 slave 3
127.0.0.1:7005@17005 slave 1

$ grep -E 'FAIL message|election|configEpoch' /var/lib/rlab/$r/log | cut -d ' ' -f 5-
00:57:08.360 * configEpoch set to 4 via CLUSTER SET-CONFIG-EPOCH
00:57:20.107 * FAIL message received from 5fbd0d056cc9a603e9826b6a2adaa61649539586 () about a1dc5de354358452d8632b94d5456388276e4e0f ()
00:57:20.123 * Start of election delayed for 980 milliseconds (rank #0, offset 58).
00:57:21.140 * Starting a failover election for epoch 7.
00:57:21.145 * Failover election won: I'm the new master.
00:57:21.145 * configEpoch set to 7 after successful failover

$ grep 'Failover auth granted' /var/lib/rlab/7000/log | cut -d ' ' -f 5-
00:57:21.143 * Failover auth granted to 363bf46115a3f8991b116852c78495b199b021f1 () for epoch 7
```

What happened, step by step:

1. After the 3 second timeout, the nodes flagged 7001 `fail?`, then one of them, with reports from a majority of primaries, marked it `fail` and told everyone, as the [[creating-a-cluster]] module showed for a replica.
2. The replica didn't ask for votes at once. The spec sets its delay to 500 ms, plus a random 0 to 500 ms, plus 1000 ms for each replica of the same primary that has more of the replication stream than it: its **rank**. The best-informed replica goes first, and the random part keeps two replicas from asking at the same moment. Its log gives the delay and rank #0, the only replica.
3. It started an election for a new epoch, one above the highest it knew, and asked every primary for its vote. A primary votes once per epoch, and only for a replica of a primary it also sees as failed. 7000's log shows the vote it granted.
4. With votes from a majority of the primaries, two of three here, it won, took 7001's slots under the new config epoch, and told everyone. That epoch is higher than 7001's, so every node believes the new claim, as the config epoch rules of the creating-a-cluster module say.

`CLUSTER NODES` shows the old primary `master,fail` with no slots, and the new primary with the new epoch in the seventh field.

## The cost of the gap

Between the failure and the promotion, slot 10778 had no working primary. By default, a cluster refuses every command, for every slot, when any slot is in that state. Wait for every node to see the cluster ok again, then read:

```console runnable
$ for i in $(seq 75); do n=0; for p in 7000 7002 $r; do redis-cli -p $p CLUSTER INFO | grep -q cluster_state:ok && n=$((n + 1)); done; [ $n = 3 ] && break; sleep 0.2; done

$ redis-cli -c -p 7000 GET user:1
"Tara"
```

The time to recover is the node timeout, plus the time to gather the failure reports, plus the election delay: a few seconds here, and well over 15 with the default timeout. A shorter timeout fails over sooner, but also takes a slow network or a long command for a failure. The next lesson shows how to keep the other slots serving during the gap.

`CLUSTER COUNT-FAILURE-REPORTS` gives the number of failure reports a node holds about another node, which is how you see a `fail?` heading for `fail`. Reports older than twice the node timeout, 6 seconds here, are dropped, so by the time this runs it may well answer 0. Run it while a node is only `fail?` to see the count:

```console runnable
$ redis-cli -p 7000 CLUSTER COUNT-FAILURE-REPORTS $(redis-cli -p 7000 CLUSTER NODES | grep ':7001@' | cut -d ' ' -f 1)
(integer) 1
```

## The old primary comes back

When 7001 wakes, it finds its slots claimed by a node with a higher epoch, and becomes a replica of it:

```console runnable
$ for i in $(seq 150); do redis-cli -p 7001 ROLE | head -1 | grep -q slave && break; sleep 0.2; done; redis-cli -p 7001 ROLE | head -3
slave
127.0.0.1
7003

$ grep 'Reconfiguring myself' /var/lib/rlab/7001/log | cut -d ' ' -f 5-
00:57:30.731 * Configuration change detected. Reconfiguring myself as a replica of 363bf46115a3f8991b116852c78495b199b021f1 ()
```

Writes 7001 took before it hung, but hadn't sent to its replica, are lost: replication is asynchronous, as with Sentinel in the [[sentinel]] module.

## CLUSTER FAILOVER

`CLUSTER FAILOVER`, sent to a replica, makes it take over from its primary, for maintenance or to put a primary back where it was. Move 7001 back:

```console runnable
$ redis-cli -p 7001 CLUSTER FAILOVER
OK

$ for i in $(seq 100); do redis-cli -p 7001 ROLE | head -1 | grep -q master && break; sleep 0.1; done; redis-cli -p 7001 ROLE | head -1
master

$ grep -E 'Manual failover|replication stream processed|election delayed' /var/lib/rlab/7001/log | cut -d ' ' -f 5- | tail -4
00:57:30.746 * Manual failover user request accepted.
00:57:30.776 * All master replication stream processed, manual failover can start.
00:57:30.776 * Start of election delayed for 0 milliseconds (rank #0, offset 58).

$ redis-cli -p 7000 CLUSTER FAILOVER
(error) ERR You should send CLUSTER FAILOVER to a replica
```

A manual failover loses nothing. The replica told its primary, which stopped taking writes from clients and sent its replication offset; the replica waited until it had processed the stream up to that offset, then held an election at once, with no delay, and took over. Sent to a primary, `CLUSTER FAILOVER` is refused. Two options skip steps, for when the default can't work:

- `FORCE` doesn't talk to the primary, which may be down: no pause, no catching up, so recent writes may be lost. The election still needs a majority of primaries.
- `TAKEOVER` doesn't hold an election either. The replica raises its own config epoch and takes the slots. It's for when no majority of primaries can be reached, for example to move a cluster to its other data center after the first one is gone. Two nodes that both take over can end up claiming the same slots.

```console runnable
$ redis-cli -p $r CLUSTER FAILOVER FORCE
OK

$ for i in $(seq 100); do redis-cli -p $r ROLE | head -1 | grep -q master && break; sleep 0.1; done; redis-cli -p $r ROLE | head -1
master

$ redis-cli -p 7001 CLUSTER FAILOVER TAKEOVER
OK

$ for i in $(seq 100); do redis-cli -p 7001 ROLE | head -1 | grep -q master && break; sleep 0.1; done; redis-cli -p 7001 ROLE | head -1
master

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep -E '^cluster_(current|my)_epoch' | tr -d '\r' | paste -sd ' ')"; done
7000 cluster_current_epoch:10 cluster_my_epoch:1
7001 cluster_current_epoch:10 cluster_my_epoch:10
7002 cluster_current_epoch:10 cluster_my_epoch:3
```

Every failover took a new epoch, and 7001 now holds the highest. `CLUSTER FAILOVER` only answers that the request was accepted: the switch happens after, which is why each is followed by a wait.

## Moving replicas

`CLUSTER REPLICATE`, sent to a replica, makes it replicate another primary. A primary that serves slots can't be turned into a replica this way:

```console runnable
$ r0=$(redis-cli -p 7000 CLUSTER REPLICAS $(redis-cli -p 7000 CLUSTER MYID) | cut -d ' ' -f 2 | cut -c 11-14); echo "7000's replica: $r0"
7000's replica: 7005

$ redis-cli -p $r0 CLUSTER REPLICATE $(redis-cli -p 7002 CLUSTER MYID)
OK

$ for m in 7000 7001 7002; do echo "$m: $(redis-cli -p $m CLUSTER REPLICAS $(redis-cli -p $m CLUSTER MYID) | cut -d ' ' -f 2 | cut -c 11-14 | sort | paste -sd ' ')"; done
7000: 
7001: 7003
7002: 7004 7005

$ redis-cli -p 7000 CLUSTER REPLICATE $(redis-cli -p 7001 CLUSTER MYID)
(error) ERR To set a master the node must be empty and without assigned slots.
```

7000 has no replica now, and 7002 has two. A primary with no replica can't be replaced: if it fails, its slots stay down until it comes back.

## Replica migration

7000 stays without a replica: nothing gives it one back. A cluster does fix a primary that lost its last replica to a failure, an **orphaned primary**: a replica of a primary that has more than `cluster-migration-barrier` working replicas, 1 by default, moves over to it. A primary whose replicas were moved away on purpose, like 7000, doesn't count. Stop 7001's replica, and watch one of 7002's two move:

```console runnable
$ redis-cli -p $r SHUTDOWN NOSAVE

$ s=$(date +%s); for i in $(seq 300); do redis-cli -p 7001 CLUSTER REPLICAS $(redis-cli -p 7001 CLUSTER MYID) | grep -v ":$r@" | grep -q slave && break; sleep 0.1; done; echo "after $(( $(date +%s) - s )) s"
after 9 s

$ for m in 7000 7001 7002; do echo "$m: $(redis-cli -p $m CLUSTER REPLICAS $(redis-cli -p $m CLUSTER MYID) | awk '{ print substr($2, 11, 4) ($3 ~ /fail/ ? "(failed)" : "") }' | sort | paste -sd ' ')"; done
7000: 
7001: 7003(failed) 7005
7002: 7004

$ grep -h 'orphaned' /var/lib/rlab/70*/log | cut -d ' ' -f 5- | tail -1
00:57:42.439 * Migrating to orphaned master a1dc5de354358452d8632b94d5456388276e4e0f

$ redis-cli -p 7000 CONFIG GET cluster-migration-barrier
1) "cluster-migration-barrier"
2) "1"

$ redis-cli -p 7000 CONFIG GET cluster-allow-replica-migration
1) "cluster-allow-replica-migration"
2) "yes"
```

Once 7001's replica was marked failed, one of 7002's replicas moved to 7001 several seconds later, and logged `Migrating to orphaned master`. 7000 was left alone. With replica migration, a few spare replicas protect every primary: put them under any primaries, and they move to wherever a replica fails. `cluster-allow-replica-migration no` turns it off; the same setting also lets a primary that lost all its slots become a replica, as the [[resharding]] module saw.

## Settings

- `cluster-replica-no-failover yes` stops a replica from ever starting a failover, for example one in a remote data center you only use for backups. `CLUSTER NODES` flags it `nofailover`. A manual `CLUSTER FAILOVER` still works on it.
- `cluster-replica-validity-factor`, 10 by default: a replica that lost its link to the primary for longer than the node timeout times this factor, plus the replication ping period, won't try to take over, since its data is too old. 0 lets any replica try.

```console runnable
$ n=$(redis-cli -p 7002 CLUSTER REPLICAS $(redis-cli -p 7002 CLUSTER MYID) | head -1 | cut -d ' ' -f 2 | cut -c 11-14); echo $n
7004

$ redis-cli -p $n CONFIG SET cluster-replica-no-failover yes
OK

$ sleep 1.5; redis-cli -p 7000 CLUSTER NODES | grep ":$n@" | cut -d ' ' -f 3
slave,nofailover

$ redis-cli -p 7000 CONFIG GET cluster-replica-validity-factor
1) "cluster-replica-validity-factor"
2) "10"

$ rlab stop
```

```quiz
id: cf-delay
question: "Why does a replica wait before asking for votes, and how long?"
options:
  - "It doesn't: it asks at once"
  - text: "500 ms plus a random 0 to 500 ms plus 1000 ms per better-informed replica, so the most up-to-date replica goes first"
    correct: true
  - "Exactly the node timeout"
  - "Until its primary answers"
explain: "Its rank counts the replicas of the same primary that have processed more of the stream."
```

```quiz
id: cf-votes
question: "What does a replica need to win a failover election?"
options:
  - "Votes from every node"
  - text: "Votes from a majority of the primaries, each of which votes once per epoch"
    correct: true
  - "Its primary's vote"
  - "A vote from each replica"
explain: "It then takes the slots under the new, higher config epoch."
```

```quiz
id: cf-gap
question: "With default settings, what do clients get for slots on healthy primaries between a primary's failure and its replica's promotion?"
options:
  - "Normal replies"
  - text: "CLUSTERDOWN: the cluster refuses every command while a slot has no working primary"
    correct: true
  - "ASK"
  - "Stale values"
explain: "cluster-require-full-coverage yes is the default."
```

```quiz
id: cf-old-primary
question: "The failed primary comes back after its replica took over. What does it become?"
options:
  - "A primary again, with its old slots"
  - text: "A replica of the node that took its slots, which has a higher config epoch"
    correct: true
  - "A node with no role, until CLUSTER RESET"
  - "It refuses to start"
explain: "Writes it took but never replicated are lost."
```

```quiz
id: cf-manual
question: "How does a plain CLUSTER FAILOVER lose no writes?"
options:
  - "It copies the primary's RDB file"
  - text: "The primary stops taking writes, the replica catches up to its offset, then takes over"
    correct: true
  - "Clients retry their writes"
  - "It doesn't: it's the same as FORCE"
explain: "Send it to the replica. A primary refuses it."
```

```quiz
id: cf-force-takeover
question: "The primary is down, and so is a majority of the primaries. Which CLUSTER FAILOVER option can still promote a replica?"
options:
  - "The default"
  - "FORCE"
  - text: "TAKEOVER, which skips the election and raises the replica's epoch itself"
    correct: true
  - "None"
explain: "FORCE skips the primary but still needs a majority of votes."
```

```quiz
id: cf-replicate
question: "What does CLUSTER REPLICATE <ID> do, sent to a replica?"
options:
  - text: "Makes it replicate the primary with that ID instead"
    correct: true
  - "Promotes it"
  - "Copies one key"
  - "Adds a new node"
explain: "A primary that serves slots refuses it."
```

```quiz
id: cf-migration
question: "Primary A has two replicas; primary B's only replica fails. What does replica migration do?"
options:
  - "Nothing until an operator acts"
  - text: "One of A's replicas moves to B, since A has more than cluster-migration-barrier replicas"
    correct: true
  - "B fails over to A"
  - "A gives B some slots"
explain: "A primary whose replicas were moved away on purpose, or that never had one, isn't an orphan."
```

```quiz
id: cf-nofailover
question: "What does cluster-replica-no-failover yes do?"
options:
  - text: "The replica never starts an automatic failover; a manual CLUSTER FAILOVER still works"
    correct: true
  - "The replica stops replicating"
  - "Its primary can never fail over"
  - "It disables CLUSTER FAILOVER"
explain: "CLUSTER NODES flags it nofailover."
```

```task
id: cf-move-back
title: Put a primary back
goal: |
  A cluster of three primaries with a replica each runs on 7000 to 7005, but 7001 is a replica: its replica took over from it. Make 7001 a primary again without losing a write.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 1 > /dev/null
  r=$(redis-cli -p 7001 CLUSTER REPLICAS $(redis-cli -p 7001 CLUSTER MYID) | cut -d ' ' -f 2 | cut -c 11-14)
  redis-cli -p $r CLUSTER FAILOVER > /dev/null
  i=0; until redis-cli -p 7001 ROLE | head -1 | grep -q slave || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "Send `CLUSTER FAILOVER` to 7001, with no option."
checks:
  - name: 7001 is a primary with its slots
    run: "echo \"$(redis-cli -p 7001 ROLE | head -1) $(redis-cli -p 7001 CLUSTER NODES | grep myself | cut -d ' ' -f 9)\""
    expect: master 5461-10922
    within: 10
solution: |
  redis-cli -p 7001 CLUSTER FAILOVER
```

```task
id: cf-spare
title: A spare replica
goal: |
  A three-primary cluster runs on 7000 to 7002, 7003 replicates 7000, and a fresh server in cluster mode runs on 7004. Add 7004 to the cluster as a second replica of 7002.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  rlab server 7003 --cluster-enabled yes > /dev/null
  rlab server 7004 --cluster-enabled yes > /dev/null
  redis-cli --cluster add-node 127.0.0.1:7003 127.0.0.1:7000 --cluster-slave --cluster-master-id $(redis-cli -p 7000 CLUSTER MYID) > /dev/null
hints:
  - "`redis-cli --cluster add-node ... --cluster-slave --cluster-master-id <7002's ID>`, or `CLUSTER MEET` then `CLUSTER REPLICATE`."
checks:
  - name: 7004 replicates 7002
    run: "redis-cli -p 7004 ROLE | sed -n '1p;3p;4p' | paste -sd ' '"
    expect: slave 7002 connected
    within: 20
solution: |
  redis-cli --cluster add-node 127.0.0.1:7004 127.0.0.1:7000 --cluster-slave --cluster-master-id $(redis-cli -p 7002 CLUSTER MYID)
```
