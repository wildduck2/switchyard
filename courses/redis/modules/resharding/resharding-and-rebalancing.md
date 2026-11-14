---
id: resharding-and-rebalancing
title: Resharding and rebalancing
summary: "Move a slot with its keys by hand, the six-step way redis-cli did it for years: IMPORTING, MIGRATING, GETKEYSINSLOT, MIGRATE, then NODE on the target first. Then let redis-cli do the work: reshard a range of slots, add a primary and rebalance the slots onto it, add a replica, empty a primary with a zero weight and remove it, and repair a slot left open."
minutes: 45
objectives:
  - Move one slot with its keys by hand with CLUSTER SETSLOT, CLUSTER GETKEYSINSLOT and MIGRATE, in the right order
  - Move a number of slots between primaries with redis-cli --cluster reshard
  - Grow a cluster with add-node and rebalance, and shrink it with a zero weight and del-node
  - Repair a slot left open with redis-cli --cluster fix, or by hand with SETSLOT STABLE
sources:
  - title: "CLUSTER SETSLOT: Redis Cluster live resharding explained"
    url: https://redis.io/docs/latest/commands/cluster-setslot/
  - title: "Scale with Redis Cluster"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/
  - title: "MIGRATE"
    url: https://redis.io/docs/latest/commands/migrate/
---

## One slot, by hand

Resharding moves slots, with their keys, from one primary to another: to give a new primary its share, to take a primary out, or to spread load. The [[redirects-and-clients]] module moved a slot halfway to watch the redirects. Here is the whole procedure, as the `CLUSTER SETSLOT` docs give it. Start a cluster, and put 50 keys tagged `{shop}` in slot 3808, on 7000:

```console runnable
$ rlab stop

$ rlab cluster 3
cluster 7000-7002: 3 primaries, replicas for each: 0

$ redis-cli -p 7000 CLUSTER KEYSLOT '{shop}'
(integer) 3808

$ for i in $(seq 1 50); do echo "SET {shop}:item:$i $i"; done | redis-cli -p 7000 > /dev/null

$ redis-cli -p 7000 CLUSTER COUNTKEYSINSLOT 3808
(integer) 50

$ id0=$(redis-cli -p 7000 CLUSTER MYID); id1=$(redis-cli -p 7001 CLUSTER MYID); id2=$(redis-cli -p 7002 CLUSTER MYID)
```

Steps 1 and 2 open the slot: `IMPORTING` on the target, 7001, naming the source, then `MIGRATING` on the source, naming the target. The order matters: once the source is migrating, it sends clients to the target with `ASK`, so the target has to be ready for them first. Each subcommand checks who owns the slot:

```console runnable
$ redis-cli -p 7001 CLUSTER SETSLOT 3808 IMPORTING $id0
OK

$ redis-cli -p 7000 CLUSTER SETSLOT 3808 MIGRATING $id1
OK

$ redis-cli -p 7001 CLUSTER SETSLOT 3808 MIGRATING $id2
(error) ERR I'm not the owner of hash slot 3808

$ redis-cli -p 7000 CLUSTER SETSLOT 3808 IMPORTING $id1
(error) ERR I'm already the owner of hash slot 3808
```

Only the owner can mark a slot `MIGRATING`, and only a node that doesn't own it can mark it `IMPORTING`. The slot can't be handed over yet, either, since its keys are still on 7000:

```console runnable
$ redis-cli -p 7000 CLUSTER SETSLOT 3808 NODE $id1
(error) ERR Can't assign hashslot 3808 to a different node while I still hold keys for this hash slot.
```

Step 3 moves the keys, in batches: `CLUSTER GETKEYSINSLOT` lists up to a count of them, and `MIGRATE` with `KEYS` moves a whole batch in one command. The empty key argument is how `MIGRATE` says the keys follow `KEYS`. Loop until the slot is empty on 7000:

```console runnable
$ while [ "$(redis-cli -p 7000 CLUSTER COUNTKEYSINSLOT 3808)" -gt 0 ]; do redis-cli -p 7000 MIGRATE 127.0.0.1 7001 "" 0 5000 KEYS $(redis-cli -p 7000 CLUSTER GETKEYSINSLOT 3808 20 | tr '\n' ' '); done
OK
OK
OK

$ redis-cli -p 7000 CLUSTER COUNTKEYSINSLOT 3808; printf 'ASKING\nCLUSTER COUNTKEYSINSLOT 3808\n' | redis-cli -p 7001
(integer) 0
OK
(integer) 50
```

Three batches, of 20, 20 and 10 keys. Clients kept working all along: a key still on 7000 was served there, and one already on 7001 was reached through `ASK`. Steps 4 to 6 hand the slot over with `CLUSTER SETSLOT ... NODE`: on the target first, then the source, then the other primaries. On the target, which was importing, `NODE` also gives it a new config epoch, unless it already has the highest, so that its claim wins over older ones. Watch 7001's:

```console runnable
$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep -E '^cluster_(current|my)_epoch' | tr -d '\r' | paste -sd ' ')"; done
7000 cluster_current_epoch:3 cluster_my_epoch:1
7001 cluster_current_epoch:3 cluster_my_epoch:2
7002 cluster_current_epoch:3 cluster_my_epoch:3

$ for p in 7001 7000 7002; do redis-cli -p $p CLUSTER SETSLOT 3808 NODE $id1; done
OK
OK
OK

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep -E '^cluster_(current|my)_epoch' | tr -d '\r' | paste -sd ' ')"; done
7000 cluster_current_epoch:4 cluster_my_epoch:1
7001 cluster_current_epoch:4 cluster_my_epoch:4
7002 cluster_current_epoch:4 cluster_my_epoch:3

$ redis-cli -p 7000 CLUSTER NODES | cut -d ' ' -f 2,9- | sort
127.0.0.1:7000@17000 0-3807 3809-5460
127.0.0.1:7001@17001 3808 5461-10922
127.0.0.1:7002@17002 10923-16383

$ redis-cli -c -p 7002 GET '{shop}:item:7'
"7"
```

7001 went from config epoch 2 to a new highest one. That's the one time a node raises its own epoch without a vote. The other primaries would have learnt of the move from 7001's messages anyway, so step 6 only makes them learn it at once. `CLUSTER NODES` shows slot 3808 cut out of 7000's range and added to 7001's.

If a move has to be abandoned halfway, `CLUSTER SETSLOT <slot> STABLE` clears `MIGRATING` or `IMPORTING` on a node, and the keys already moved have to be moved back.

## redis-cli --cluster reshard

`redis-cli --cluster reshard` moves a number of slots from one or more primaries to another. Give it the target, the sources, `all` for every other primary, and the count. Write some keys first:

```console runnable
$ for i in $(seq 1 300); do echo "SET item:$i $i"; done | redis-cli -c -p 7000 > /dev/null

$ redis-cli --cluster info 127.0.0.1:7000
127.0.0.1:7000 (e2a8416d...) -> 98 keys | 5460 slots | 0 slaves.
127.0.0.1:7001 (8ac794fd...) -> 157 keys | 5463 slots | 0 slaves.
127.0.0.1:7002 (168a8cb2...) -> 95 keys | 5461 slots | 0 slaves.
[OK] 350 keys in 3 masters.
0.02 keys per slot on average.

$ redis-cli --cluster reshard 127.0.0.1:7000 --cluster-from $id0 --cluster-to $id2 --cluster-slots 100 --cluster-yes | grep -v 'Moving slot'
>>> Performing Cluster Check (using node 127.0.0.1:7000)
M: e2a8416db502af7ea76cd94e82dd561d7cf85025 127.0.0.1:7000
   slots:[0-3807],[3809-5460] (5460 slots) master
M: 8ac794fd89a2685f1e7f18deff7543c7683bed8a 127.0.0.1:7001
   slots:[3808],[5461-10922] (5463 slots) master
M: 168a8cb216b148bbaf398289f75c31fda767412e 127.0.0.1:7002
   slots:[10923-16383] (5461 slots) master
[OK] All nodes agree about slots configuration.
>>> Check for open slots...
>>> Check slots coverage...
[OK] All 16384 slots covered.

Ready to move 100 slots.
  Source nodes:
    M: e2a8416db502af7ea76cd94e82dd561d7cf85025 127.0.0.1:7000
       slots:[0-3807],[3809-5460] (5460 slots) master
  Destination node:
    M: 168a8cb216b148bbaf398289f75c31fda767412e 127.0.0.1:7002
       slots:[10923-16383] (5461 slots) master
  Resharding plan:
Moving 100 slots from 127.0.0.1:7000 to 127.0.0.1:7002
Waiting for migration task 74fd538a409ae0c52b149fd6b264373caf2d0dbd to complete.

$ redis-cli --cluster info 127.0.0.1:7000
127.0.0.1:7000 (e2a8416d...) -> 95 keys | 5360 slots | 0 slaves.
127.0.0.1:7001 (8ac794fd...) -> 157 keys | 5463 slots | 0 slaves.
127.0.0.1:7002 (168a8cb2...) -> 98 keys | 5561 slots | 0 slaves.
[OK] 350 keys in 3 masters.
0.02 keys per slot on average.

$ redis-cli -p 7000 CLUSTER NODES | cut -d ' ' -f 2,9- | sort
127.0.0.1:7000@17000 100-3807 3809-5460
127.0.0.1:7001@17001 3808 5461-10922
127.0.0.1:7002@17002 0-99 10923-16383
```

redis-cli checked the cluster, planned the move, one `Moving slot` line per slot, left out here, and took slots 0 to 99 from the start of 7000's range. Without `--cluster-yes` it asks before it starts, and without the other options it asks for each of them. The line `Waiting for migration task` is new: since Redis 8.4, when the servers support it, redis-cli doesn't move the keys itself with `MIGRATE`. It asks the target for an atomic slot migration, which the next lesson takes apart, and waits for the task to end. A redis-cli or a server older than 8.4 moves slots the six-step way above.

## Adding a primary

A new primary starts empty. `redis-cli --cluster add-node` takes the new node, then any node of the cluster:

```console runnable
$ rlab server 7003 --cluster-enabled yes
server 7003

$ redis-cli --cluster add-node 127.0.0.1:7003 127.0.0.1:7000 | tail -6
>>> Getting functions from cluster
>>> Send FUNCTION LIST to 127.0.0.1:7003 to verify there is no functions in it
>>> Send FUNCTION RESTORE to 127.0.0.1:7003
>>> Send CLUSTER MEET to node 127.0.0.1:7003 to make it join the cluster.
[OK] New node added correctly.

$ for i in $(seq 75); do n=0; for p in 7000 7001 7002 7003; do redis-cli -p $p CLUSTER INFO | grep -q cluster_known_nodes:4 && n=$((n + 1)); done; [ $n = 4 ] && break; sleep 0.2; done

$ redis-cli --cluster info 127.0.0.1:7000
127.0.0.1:7000 (e2a8416d...) -> 95 keys | 5360 slots | 0 slaves.
127.0.0.1:7001 (8ac794fd...) -> 157 keys | 5463 slots | 0 slaves.
127.0.0.1:7003 (da1c14d7...) -> 0 keys | 0 slots | 0 slaves.
127.0.0.1:7002 (168a8cb2...) -> 98 keys | 5561 slots | 0 slaves.
[OK] 350 keys in 4 masters.
0.02 keys per slot on average.
```

redis-cli copied the cluster's functions to the new node with `FUNCTION RESTORE`, so `FCALL` works on every primary, and sent it a `CLUSTER MEET`. The wait is for every node to know all four: the others meet 7003 through gossip, a moment later, and until then a rebalance would plan without it, or refuse because the nodes don't agree. 7003 serves no slot. `rebalance` moves slots until every primary has its share, by default the same share for each. `--cluster-use-empty-masters` counts primaries with no slots, which it otherwise leaves alone, and `--cluster-simulate` shows the plan without moving anything:

```console runnable
$ redis-cli --cluster rebalance 127.0.0.1:7000 --cluster-use-empty-masters --cluster-simulate | grep -v '^#'
>>> Performing Cluster Check (using node 127.0.0.1:7000)
[OK] All nodes agree about slots configuration.
>>> Check for open slots...
>>> Check slots coverage...
[OK] All 16384 slots covered.
>>> Rebalancing across 4 nodes. Total weight = 4.00
Moving 1465 slots from 127.0.0.1:7002 to 127.0.0.1:7003
Moving 1367 slots from 127.0.0.1:7001 to 127.0.0.1:7003
Moving 1264 slots from 127.0.0.1:7000 to 127.0.0.1:7003

$ redis-cli --cluster rebalance 127.0.0.1:7000 --cluster-use-empty-masters | grep -v '^#' | grep -v 'Moving slot'
>>> Performing Cluster Check (using node 127.0.0.1:7000)
[OK] All nodes agree about slots configuration.
>>> Check for open slots...
>>> Check slots coverage...
[OK] All 16384 slots covered.
>>> Rebalancing across 4 nodes. Total weight = 4.00
Moving 1465 slots from 127.0.0.1:7002 to 127.0.0.1:7003
Moving 1367 slots from 127.0.0.1:7001 to 127.0.0.1:7003
Moving 1264 slots from 127.0.0.1:7000 to 127.0.0.1:7003

$ redis-cli --cluster info 127.0.0.1:7000
127.0.0.1:7000 (e2a8416d...) -> 76 keys | 4096 slots | 0 slaves.
127.0.0.1:7001 (8ac794fd...) -> 78 keys | 4096 slots | 0 slaves.
127.0.0.1:7003 (da1c14d7...) -> 121 keys | 4096 slots | 0 slaves.
127.0.0.1:7002 (168a8cb2...) -> 75 keys | 4096 slots | 0 slaves.
[OK] 350 keys in 4 masters.
0.02 keys per slot on average.
```

Each primary now has about 4096 slots. Rebalancing only moves slots when a primary is further from its share than a threshold, 2 percent unless `--cluster-threshold` sets another, so a cluster that's nearly balanced is left alone. `--cluster-weight` gives primaries unequal shares: a primary of weight 2 gets twice the slots of one of weight 1.

## Adding a replica

`--cluster-slave` adds the node as a replica, of the primary `--cluster-master-id` names, or of the primary with the fewest replicas when it's left out:

```console runnable
$ rlab server 7004 --cluster-enabled yes
server 7004

$ id3=$(redis-cli -p 7003 CLUSTER MYID)

$ redis-cli --cluster add-node 127.0.0.1:7004 127.0.0.1:7000 --cluster-slave --cluster-master-id $id3 | tail -3
>>> Configure node as replica of 127.0.0.1:7003.
[OK] New node added correctly.

$ for i in $(seq 75); do redis-cli -p 7004 ROLE | sed -n 4p | grep -q connected && break; sleep 0.2; done; redis-cli -p 7004 ROLE | head -4
slave
127.0.0.1
7003
connected
```

## Removing nodes

`del-node` removes a node, given by ID, from the cluster. A primary has to be empty first:

```console runnable
$ redis-cli --cluster del-node 127.0.0.1:7000 $id3
>>> Removing node da1c14d7e525318ff816d549834d1f10ae6a6800 from cluster 127.0.0.1:7000
[ERR] Node 127.0.0.1:7003 is not empty! Reshard data away and try again.

$ redis-cli --cluster rebalance 127.0.0.1:7000 --cluster-weight $id3=0 | grep -v '^#' | grep -v 'Moving slot'
>>> Performing Cluster Check (using node 127.0.0.1:7000)
[OK] All nodes agree about slots configuration.
>>> Check for open slots...
>>> Check slots coverage...
[OK] All 16384 slots covered.
>>> Rebalancing across 4 nodes. Total weight = 3.00
Moving 1366 slots from 127.0.0.1:7003 to 127.0.0.1:7000
Moving 1365 slots from 127.0.0.1:7003 to 127.0.0.1:7001
Moving 1365 slots from 127.0.0.1:7003 to 127.0.0.1:7002

$ redis-cli --cluster info 127.0.0.1:7000
127.0.0.1:7000 (e2a8416d...) -> 148 keys | 5462 slots | 0 slaves.
127.0.0.1:7001 (8ac794fd...) -> 107 keys | 5461 slots | 0 slaves.
127.0.0.1:7002 (168a8cb2...) -> 95 keys | 5461 slots | 2 slaves.
[OK] 350 keys in 3 masters.
0.02 keys per slot on average.
```

A weight of 0 gives 7003 no share, so `rebalance` moved all its slots to the others. `info` now shows two replicas under 7002: a primary that gives away its last slot turns itself into a replica of the node that took it, and its own replica follows it. `cluster-allow-replica-migration`, on by default, allows that, and the [[cluster-failures-and-limits]] module comes back to it. Now remove 7004, then 7003:

```console runnable
$ redis-cli --cluster del-node 127.0.0.1:7000 $(redis-cli -p 7004 CLUSTER MYID)
>>> Removing node 01ef7e4b1e7555d43e38ee9e0516136a4ee32c81 from cluster 127.0.0.1:7000
>>> Sending CLUSTER FORGET messages to the cluster...
>>> Sending CLUSTER RESET SOFT to the deleted node.

$ redis-cli --cluster del-node 127.0.0.1:7000 $id3
>>> Removing node da1c14d7e525318ff816d549834d1f10ae6a6800 from cluster 127.0.0.1:7000
>>> Sending CLUSTER FORGET messages to the cluster...
>>> Sending CLUSTER RESET SOFT to the deleted node.

$ redis-cli -p 7000 CLUSTER INFO | grep -E '^cluster_(known_nodes|size)'
cluster_known_nodes:3
cluster_size:3

$ redis-cli -p 7003 PING
PONG
```

`del-node` sent `CLUSTER FORGET` to every other node, then `CLUSTER RESET SOFT` to the removed one. It still runs, alone, and you stop it yourself.

## Commands on every node, and a repair

`--cluster call` runs a command on every node, or only primaries with `--cluster-only-masters`, and `--cluster set-timeout` sets `cluster-node-timeout` on all of them, then saves it with `CONFIG REWRITE`:

```console runnable
$ redis-cli --cluster call 127.0.0.1:7000 DBSIZE
>>> Calling DBSIZE
127.0.0.1:7000: 148
127.0.0.1:7001: 107
127.0.0.1:7002: 95

$ redis-cli --cluster set-timeout 127.0.0.1:7000 5000
>>> Reconfiguring node timeout in every cluster node...
ERR setting node-timeout for 127.0.0.1:7000: ERR The server is running without a config file
ERR setting node-timeout for 127.0.0.1:7001: ERR The server is running without a config file
ERR setting node-timeout for 127.0.0.1:7002: ERR The server is running without a config file
>>> New node timeout set. 0 OK, 3 ERR.
```

The lab's servers run without a config file, so the save failed on every node, and redis-cli counted them as errors, although `CONFIG SET` had already changed the timeout. On servers with a config file, every node reports `OK`.

A move that stopped halfway, because a tool crashed or a node restarted, leaves a slot open: `IMPORTING` or `MIGRATING` on some node. `--cluster check` reports it, and `--cluster fix` closes it. Open one by hand, the first slot 7000 serves, as if a move to 7001 had stopped after its first step:

```console runnable
$ s=$(redis-cli -p 7000 CLUSTER NODES | grep myself | cut -d ' ' -f 9 | cut -d - -f 1); echo $s
0

$ redis-cli -p 7001 CLUSTER SETSLOT $s IMPORTING $id0
OK

$ redis-cli --cluster check 127.0.0.1:7000 | grep -A2 'open slots'
>>> Check for open slots...
[WARNING] Node 127.0.0.1:7001 has slots in importing state 0.
[WARNING] The following slots are open: 0.

$ redis-cli --cluster fix 127.0.0.1:7000 | grep -A4 'Fixing open slot'
>>> Fixing open slot 0
Set as importing in: 127.0.0.1:7001
>>> Case 2: Moving all the 0 slot keys to its owner 127.0.0.1:7000
Moving slot 0 from 127.0.0.1:7001 to 127.0.0.1:7000: 
>>> Setting 0 as STABLE in 127.0.0.1:7001

$ redis-cli --cluster check 127.0.0.1:7000 | tail -3
>>> Check slots coverage...
[OK] All 16384 slots covered.
```

`fix` found the slot importing on 7001 with no node migrating it, moved any keys 7001 held for it back to its owner with `MIGRATE`, and set it `STABLE`. Run `check` before and after any change to a cluster.

```console runnable
$ rlab stop
```

```quiz
id: rr-order-open
question: "Why is the target set IMPORTING before the source is set MIGRATING?"
options:
  - "MIGRATING needs the target's task ID"
  - text: "Once the source is migrating, it sends clients to the target with ASK, so the target must accept them first"
    correct: true
  - "IMPORTING copies the keys"
  - "The order doesn't matter"
explain: "Only the owner can set MIGRATING, and only a non-owner IMPORTING."
```

```quiz
id: rr-batches
question: "How are a slot's keys moved in the classic procedure?"
options:
  - "CLUSTER SETSLOT copies them"
  - text: "In batches: CLUSTER GETKEYSINSLOT lists some, MIGRATE ... KEYS moves them, until the slot is empty on the source"
    correct: true
  - "With DUMP and RESTORE on every key, by the client"
  - "With BGSAVE"
explain: "MIGRATE with an empty key argument takes the keys after KEYS."
```

```quiz
id: rr-node-order
question: "In which order does CLUSTER SETSLOT ... NODE go out at the end of a move?"
options:
  - "Source, then target"
  - text: "Target first, then source, then the other primaries"
    correct: true
  - "Only to the source"
  - "Any order"
explain: "On the source, NODE also refuses while the slot still holds keys there."
```

```quiz
id: rr-epoch
question: "What else does CLUSTER SETSLOT ... NODE do on the importing target?"
options:
  - "Deletes the source's keys"
  - text: "Gives the target a new config epoch, unless it already has the highest, so its claim wins"
    correct: true
  - "Starts a failover"
  - "Copies the keys again"
explain: "It's the one case where a node raises its own epoch without a vote."
```

```quiz
id: rr-reshard-84
question: "What does redis-cli --cluster reshard do on Redis 8.4 and later servers?"
options:
  - "Moves keys with MIGRATE, one slot at a time"
  - text: "Asks the target for an atomic slot migration, and waits for the task"
    correct: true
  - "Restarts the nodes"
  - "Refuses: use CLUSTER MIGRATION"
explain: "Older servers or redis-cli versions use the six-step procedure."
```

```quiz
id: rr-empty-masters
question: "A new primary with no slots was added. What makes rebalance give it a share?"
options:
  - "Nothing: rebalance always does"
  - text: "--cluster-use-empty-masters"
    correct: true
  - "--cluster-replace"
  - "--cluster-threshold 0"
explain: "Without it, rebalance leaves primaries with no slots alone."
```

```quiz
id: rr-weight-zero
question: "How do you empty a primary before removing it?"
options:
  - "del-node moves its slots"
  - text: "rebalance with --cluster-weight <its ID>=0, or reshard its slots away"
    correct: true
  - "FLUSHALL on it"
  - "CLUSTER RESET HARD"
explain: "del-node refuses a primary that still serves slots."
```

```quiz
id: rr-del-node
question: "What does del-node do to the node it removes?"
options:
  - "Deletes its data directory"
  - text: "Sends CLUSTER FORGET to every other node, then CLUSTER RESET SOFT to it; it keeps running, alone"
    correct: true
  - "Turns it into a replica"
  - "Nothing: the other nodes just stop pinging it"
explain: "Stop the server yourself afterwards."
```

```quiz
id: rr-fix
question: "A move stopped halfway, and --cluster check reports an open slot. What closes it?"
options:
  - "Restarting the cluster"
  - text: "redis-cli --cluster fix, or CLUSTER SETSLOT <slot> STABLE by hand once the keys are back where they belong"
    correct: true
  - "CLUSTER FLUSHSLOTS"
  - "Nothing: it closes on its own"
explain: "fix moves the keys with MIGRATE and clears the state."
```

```task
id: rr-move-slot
title: Move one slot by hand
goal: |
  A three-primary cluster runs on 7000 to 7002, and slot 3808 on 7000 holds 30 keys tagged `{shop}`. Move the slot, with its keys, to 7002 the classic way, with `CLUSTER SETSLOT` and `MIGRATE`: every primary must end up saying 7002 serves it.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  for i in $(seq 1 30); do echo "SET {shop}:item:$i $i"; done | redis-cli -p 7000 > /dev/null
hints:
  - "IMPORTING on 7002 naming 7000's ID, then MIGRATING on 7000 naming 7002's."
  - "`MIGRATE 127.0.0.1 7002 \"\" 0 5000 KEYS $(redis-cli -p 7000 CLUSTER GETKEYSINSLOT 3808 100)` moves them all, then `CLUSTER SETSLOT 3808 NODE <7002's ID>` on 7002, 7000 and 7001."
checks:
  - name: 7002 holds the keys
    run: redis-cli -p 7002 CLUSTER COUNTKEYSINSLOT 3808
    expect: "30"
  - name: every primary says 7002 serves the slot
    run: "for p in 7000 7001 7002; do redis-cli -p $p CLUSTER NODES | awk '{ for (i = 9; i <= NF; i++) { n = split($i, r, \"-\"); if (3808 >= r[1] && 3808 <= r[n]) print substr($2, 11, 4) } }'; done | paste -sd ' '"
    expect: 7002 7002 7002
    within: 10
solution: |
  id0=$(redis-cli -p 7000 CLUSTER MYID); id2=$(redis-cli -p 7002 CLUSTER MYID)
  redis-cli -p 7002 CLUSTER SETSLOT 3808 IMPORTING $id0
  redis-cli -p 7000 CLUSTER SETSLOT 3808 MIGRATING $id2
  redis-cli -p 7000 MIGRATE 127.0.0.1 7002 "" 0 5000 KEYS $(redis-cli -p 7000 CLUSTER GETKEYSINSLOT 3808 100 | tr '\n' ' ')
  for p in 7002 7000 7001; do redis-cli -p $p CLUSTER SETSLOT 3808 NODE $id2; done
```

```task
id: rr-grow
title: Grow the cluster
goal: |
  A three-primary cluster runs on 7000 to 7002, and a fresh server in cluster mode on 7003. Add 7003 as a primary, and rebalance so it gets its share of the slots: at least 4000 of them.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  rlab server 7003 --cluster-enabled yes > /dev/null
hints:
  - "`redis-cli --cluster add-node 127.0.0.1:7003 127.0.0.1:7000`, then wait until every node's `CLUSTER INFO` shows `cluster_known_nodes:4`."
  - "`rebalance` with `--cluster-use-empty-masters`."
checks:
  - name: 7003 serves at least 4000 slots
    run: "redis-cli -p 7003 CLUSTER NODES | grep myself | awk '{ t = 0; for (i = 9; i <= NF; i++) { n = split($i, r, \"-\"); t += r[n] - r[1] + 1 } print (t >= 4000 ? \"share\" : t) }'"
    expect: share
    within: 15
  - name: the cluster is whole
    run: "redis-cli --cluster check 127.0.0.1:7000 | grep -c -e 'All nodes agree' -e 'All 16384 slots covered'"
    expect: "2"
    within: 15
solution: |
  redis-cli --cluster add-node 127.0.0.1:7003 127.0.0.1:7000
  for i in $(seq 75); do n=0; for p in 7000 7001 7002 7003; do redis-cli -p $p CLUSTER INFO | grep -q cluster_known_nodes:4 && n=$((n + 1)); done; [ $n = 4 ] && break; sleep 0.2; done
  redis-cli --cluster rebalance 127.0.0.1:7000 --cluster-use-empty-masters
```
