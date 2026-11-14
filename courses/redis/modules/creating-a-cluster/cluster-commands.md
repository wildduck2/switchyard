---
id: cluster-commands
title: Building a cluster by hand
summary: "Do what redis-cli --cluster create does, one command at a time: give each node its config epoch, introduce the nodes with CLUSTER MEET, and hand out the slots with ADDSLOTS and ADDSLOTSRANGE. See that DELSLOTS only changes the view of the node you send it to, and that when two primaries claim one slot, the higher config epoch wins, and the loser's keys in that slot are deleted. Then take nodes apart with FORGET, FLUSHSLOTS, SAVECONFIG and RESET."
minutes: 45
objectives:
  - Build a cluster from fresh nodes with SET-CONFIG-EPOCH, MEET, ADDSLOTS and ADDSLOTSRANGE
  - Explain why DELSLOTS and DELSLOTSRANGE change only one node's view
  - Predict who wins a slot claimed by two primaries, from their config epochs, and what BUMPEPOCH changes
  - Remove a node with FORGET, and wipe one with FLUSHSLOTS and RESET SOFT or HARD
sources:
  - title: "Redis cluster specification: configuration epochs and handling conflicts"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "CLUSTER MEET"
    url: https://redis.io/docs/latest/commands/cluster-meet/
  - title: "CLUSTER ADDSLOTSRANGE"
    url: https://redis.io/docs/latest/commands/cluster-addslotsrange/
  - title: "CLUSTER DELSLOTS"
    url: https://redis.io/docs/latest/commands/cluster-delslots/
  - title: "CLUSTER SET-CONFIG-EPOCH"
    url: https://redis.io/docs/latest/commands/cluster-set-config-epoch/
  - title: "CLUSTER BUMPEPOCH"
    url: https://redis.io/docs/latest/commands/cluster-bumpepoch/
  - title: "CLUSTER FORGET"
    url: https://redis.io/docs/latest/commands/cluster-forget/
  - title: "CLUSTER RESET"
    url: https://redis.io/docs/latest/commands/cluster-reset/
---

## Config epochs first

Start four fresh nodes in cluster mode:

```console runnable
$ rlab stop

$ for p in 7000 7001 7002 7003; do rlab server $p --cluster-enabled yes; done
server 7000
server 7001
server 7002
server 7003
```

Every primary claims its slots with a version number, its **config epoch**. When two primaries claim the same slot, the cluster believes the claim with the higher epoch. A fresh node's config epoch is 0. The cluster can sort out nodes that share an epoch on its own, but slowly, so `redis-cli --cluster create` gives each node a different one before the nodes meet. Do the same for the three that will be primaries:

```console runnable
$ redis-cli -p 7000 CLUSTER SET-CONFIG-EPOCH 1
OK

$ redis-cli -p 7001 CLUSTER SET-CONFIG-EPOCH 2
OK

$ redis-cli -p 7002 CLUSTER SET-CONFIG-EPOCH 3
OK

$ redis-cli -p 7000 CLUSTER SET-CONFIG-EPOCH 9
(error) ERR Node config epoch is already non-zero
```

A config epoch can only be set this way once, on a node whose epoch is still 0.

## CLUSTER MEET

Nodes don't trust each other by default. A node only joins a cluster when one of its nodes is told to meet it, or when a node it already trusts mentions it. `CLUSTER MEET` takes the other node's IP address and client port. Introduce 7001 and 7002 to 7000:

```console runnable
$ redis-cli -p 7000 CLUSTER MEET 127.0.0.1 7001
OK

$ redis-cli -p 7000 CLUSTER MEET 127.0.0.1 7002; redis-cli -p 7000 CLUSTER NODES
OK
ac4573708e9877ac48d42fcc1afede003b39a218 :7000@17000 myself,master - 0 0 1 connected
6c9bbe498d21e5e969439987fc4fe574901872a9 127.0.0.1:7001@17001 handshake - 0 0 0 disconnected
76e81f025fa9f594aa13114a039ed7a1ba33157d 127.0.0.1:7002@17002 handshake - 0 0 0 disconnected
```

Right after `MEET`, 7000 lists the two nodes with the flag `handshake`, and IDs it made up for them. It doesn't know their real IDs yet. Its own address is still empty, because a node learns which of its addresses the others reach it on from the first node that talks to it. The handshake takes a moment. Wait for it, with a loop that gives up after ten seconds, then look again:

```console runnable
$ for i in $(seq 50); do redis-cli -p 7002 CLUSTER INFO | grep -q cluster_known_nodes:3 && break; sleep 0.2; done

$ redis-cli -p 7000 CLUSTER NODES
1245dd5f4841a9c23ca7c9c58348d3078543fab2 127.0.0.1:7002@17002 master - 0 1794614635033 3 connected
ac4573708e9877ac48d42fcc1afede003b39a218 127.0.0.1:7000@17000 myself,master - 0 0 1 connected
b1cd680262b32eb36d79e42cf1a200c8cabf4611 127.0.0.1:7001@17001 master - 0 1794614635032 2 connected

$ redis-cli -p 7002 CLUSTER NODES
1245dd5f4841a9c23ca7c9c58348d3078543fab2 127.0.0.1:7002@17002 myself,master - 0 0 3 connected
b1cd680262b32eb36d79e42cf1a200c8cabf4611 127.0.0.1:7001@17001 master - 0 1794614635562 2 connected
ac4573708e9877ac48d42fcc1afede003b39a218 127.0.0.1:7000@17000 master - 0 1794614635459 1 connected

$ redis-cli -p 7000 CLUSTER SET-CONFIG-EPOCH 9
(error) ERR The user can assign a config epoch only when the node does not know any other node.
```

7000 now lists the nodes under their own IDs, with the epochs they were given, in the seventh field. 7002 knows 7001 too, although nobody introduced them: 7000 mentioned each to the other in its messages, and they met on their own. One `MEET` per new node is enough, as long as every node can be reached through a chain of nodes that know each other. Now that 7000 knows other nodes, it refuses `SET-CONFIG-EPOCH` for good.

## Handing out slots

The nodes form a cluster, but no node serves any slot. `CLUSTER ADDSLOTSRANGE`, from Redis 7.0, gives the node it's sent to one or more ranges of slots. `CLUSTER ADDSLOTS` gives it slots one by one:

```console runnable
$ redis-cli -p 7000 CLUSTER ADDSLOTSRANGE 0 5460
OK

$ redis-cli -p 7001 CLUSTER ADDSLOTSRANGE 5461 10922
OK

$ redis-cli -p 7002 CLUSTER ADDSLOTSRANGE 10923 16382
OK

$ redis-cli -p 7002 CLUSTER INFO | head -2
cluster_state:fail
cluster_slots_assigned:5460

$ redis-cli -p 7002 CLUSTER ADDSLOTS 16383
OK

$ redis-cli -p 7002 CLUSTER ADDSLOTS 16383
(error) ERR Slot 16383 is already busy
```

7002 counted only its own slots: the claims of 7000 and 7001 hadn't reached it yet. Each primary's claim spreads in its messages to the others, but even with all of them, slot 16383 had no primary, so the cluster was `fail`. A node refuses a slot it already knows a primary for, even itself. Wait for every node to report the cluster ok:

```console runnable
$ for i in $(seq 50); do n=0; for p in 7000 7001 7002; do redis-cli -p $p CLUSTER INFO | grep -q cluster_state:ok && n=$((n + 1)); done; [ $n = 3 ] && break; sleep 0.2; done

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep -E '^cluster_(state|slots_assigned)' | tr -d '\r' | paste -sd ' ')"; done
7000 cluster_state:ok cluster_slots_assigned:16384
7001 cluster_state:ok cluster_slots_assigned:16384
7002 cluster_state:ok cluster_slots_assigned:16384
```

## A replica

7003 becomes a replica. It has to join the cluster first, and then `CLUSTER REPLICATE` names the primary, by node ID:

```console runnable
$ redis-cli -p 7003 CLUSTER MEET 127.0.0.1 7000
OK

$ for i in $(seq 50); do redis-cli -p 7003 CLUSTER INFO | grep -q cluster_known_nodes:4 && break; sleep 0.2; done

$ redis-cli -p 7003 CLUSTER REPLICATE $(redis-cli -p 7000 CLUSTER MYID)
OK

$ redis-cli -p 7000 CLUSTER NODES | awk '{print $2, $3, $4}' | sort
127.0.0.1:7000@17000 myself,master -
127.0.0.1:7001@17001 master -
127.0.0.1:7002@17002 master -
127.0.0.1:7003@17003 slave ac4573708e9877ac48d42fcc1afede003b39a218
```

7003's line shows the flag `slave` and, in the fourth field, 7000's ID. The [[cluster-failures-and-limits]] module uses `CLUSTER REPLICATE` to move replicas between primaries. That's all `redis-cli --cluster create` does: epochs, meetings, slots and replicas. Write some keys, for later:

```console runnable
$ for k in a b c; do redis-cli -c -p 7000 SET $k 1; done
OK
OK
OK
```

## Each node's own view

Every node keeps its own table of which primary serves which slot. `CLUSTER DELSLOTSRANGE`, like `CLUSTER DELSLOTS` for single slots, takes slots out of the table of the node you send it to, and no other. Remove ten slots from 7001's table, all of them its own:

```console runnable
$ redis-cli -p 7001 CLUSTER DELSLOTSRANGE 6000 6009
OK

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep -E '^cluster_(state|slots_assigned)' | tr -d '\r' | paste -sd ' ')"; done
7000 cluster_state:ok cluster_slots_assigned:16384
7001 cluster_state:fail cluster_slots_assigned:16374
7002 cluster_state:ok cluster_slots_assigned:16384

$ redis-cli -p 7001 GET c
(error) CLUSTERDOWN The cluster is down

$ redis-cli -p 7001 CLUSTER DELSLOTSRANGE 6000 6009
(error) ERR Slot 6000 is already unassigned
```

Only 7001 changed its mind. It thinks ten slots have no primary, so its own view of the cluster is `fail`, and it refuses every command, even for the slots it still serves: `c` is in slot 7365, one of them. Asked a second time, it refuses, since those slots are already unassigned in its table. 7000 and 7002 still believe 7001 serves slots 6000 to 6009. A node doesn't drop a slot from its table just because the primary that served it stopped claiming it. The slot only changes primary when another node claims it with a higher config epoch. `DELSLOTS` and `DELSLOTSRANGE` are for repairs and tests, and redis-cli doesn't use them. Give the slots back:

```console runnable
$ redis-cli -p 7001 CLUSTER ADDSLOTSRANGE 6000 6009
OK

$ for i in $(seq 50); do redis-cli -p 7001 CLUSTER INFO | grep -q cluster_state:ok && break; sleep 0.2; done

$ redis-cli -p 7001 GET c
"1"
```

## Two primaries claim one slot

Who serves a slot is a question each node answers from its own table. This function asks one node, given by its port, which primary serves a slot. It reads the slot ranges from the ninth field on, and prints the port of the node whose range holds the slot:

```console runnable
$ owner() { redis-cli -p $1 CLUSTER NODES | awk -v s=$2 '{ for (i = 9; i <= NF; i++) { n = split($i, r, "-"); if (s >= r[1] && s <= r[n]) print substr($2, 11, 4) } }'; }

$ owner 7000 6001
7001
```

Slot 6001 belongs to 7001, at config epoch 2. Make 7000, at epoch 1, forget that, and claim the slot for itself:

```console runnable
$ redis-cli -p 7000 CLUSTER DELSLOTS 6001
OK

$ redis-cli -p 7000 CLUSTER ADDSLOTS 6001; owner 7000 6001
OK
7000

$ for i in $(seq 50); do [ "$(owner 7000 6001)" = 7001 ] && break; sleep 0.2; done

$ for p in 7000 7001 7002; do echo "$p says 6001 is on $(owner $p 6001)"; done
7000 says 6001 is on 7001
7001 says 6001 is on 7001
7002 says 6001 is on 7001
```

For a moment, 7000 served the slot itself. Then 7001's claim reached it, with epoch 2 against its own 1, and 7000 gave the slot back. The other nodes never changed their view. Now the other way round. 7001, at epoch 2, takes slot 100 from 7000, which holds a key in it:

```console runnable
$ redis-cli -p 7000 CLUSTER KEYSLOT k2136
(integer) 100

$ redis-cli -p 7000 SET k2136 hello
OK

$ redis-cli -p 7001 CLUSTER DELSLOTS 100
OK

$ redis-cli -p 7001 CLUSTER ADDSLOTS 100
OK

$ for i in $(seq 50); do [ "$(owner 7000 100)" = 7001 ] && break; sleep 0.2; done

$ for p in 7000 7001 7002; do echo "$p says 100 is on $(owner $p 100)"; done
7000 says 100 is on 7001
7001 says 100 is on 7001
7002 says 100 is on 7000

$ redis-cli -p 7000 CLUSTER COUNTKEYSINSLOT 100
(integer) 0

$ redis-cli -c -p 7000 GET k2136
(nil)
```

7001 won, because its epoch is higher. 7000 deleted its keys in the slot it lost, and 7001 never had them, so `k2136` is gone. Never claim a slot another primary serves. To move a slot with its keys, use the resharding tools, which the [[resharding]] module, later in this part, covers.

`CLUSTER BUMPEPOCH` raises the node's config epoch, without asking any other node, to one above the highest epoch in the cluster:

```console runnable
$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep -E '^cluster_(current|my)_epoch' | tr -d '\r' | paste -sd ' ')"; done
7000 cluster_current_epoch:3 cluster_my_epoch:1
7001 cluster_current_epoch:3 cluster_my_epoch:2
7002 cluster_current_epoch:3 cluster_my_epoch:3

$ redis-cli -p 7000 CLUSTER BUMPEPOCH
BUMPED 4

$ redis-cli -p 7000 CLUSTER BUMPEPOCH
STILL 4
```

`cluster_my_epoch` is the node's own config epoch, and `cluster_current_epoch` the highest epoch it has seen. `BUMPED` gives 7000's new epoch, now the highest in the cluster. The second call answered `STILL`, since 7000 was already the highest. From now on, 7000 would win any slot it claimed against 7001 or 7002. A failover normally creates a new epoch only after a majority of primaries vote for it. `BUMPEPOCH` skips that vote, which the docs warn can break the rule that the last failover wins. Use it with care.

## Taking nodes apart

A node writes `nodes.conf` whenever its view changes. `CLUSTER SAVECONFIG` writes it now, for example after the file was lost:

```console runnable
$ rm /var/lib/rlab/7000/nodes.conf

$ redis-cli -p 7000 CLUSTER SAVECONFIG
OK

$ tail -1 /var/lib/rlab/7000/nodes.conf
vars currentEpoch 4 lastVoteEpoch 0
```

`CLUSTER FORGET` takes a node out of the table of the node you send it to. It refuses some nodes:

```console runnable
$ redis-cli -p 7000 CLUSTER FORGET $(redis-cli -p 7000 CLUSTER MYID)
(error) ERR I tried hard but I can't forget myself...

$ redis-cli -p 7003 CLUSTER FORGET $(redis-cli -p 7000 CLUSTER MYID)
(error) ERR Can't forget my master!
```

A node can't forget itself, and a replica can't forget its primary. Make the primaries forget 7003:

```console runnable
$ redis-cli -p 7000 CLUSTER FORGET $(redis-cli -p 7003 CLUSTER MYID)
OK

$ for i in $(seq 75); do n=0; for p in 7001 7002; do redis-cli -p $p CLUSTER INFO | grep -q cluster_known_nodes:3 && n=$((n + 1)); done; [ $n = 2 ] && break; sleep 0.2; done

$ for p in 7000 7001 7002 7003; do echo "$p $(redis-cli -p $p CLUSTER INFO | grep known | tr -d '\r')"; done
7000 cluster_known_nodes:3
7001 cluster_known_nodes:3
7002 cluster_known_nodes:3
7003 cluster_known_nodes:4
```

`FORGET` went only to 7000, yet 7001 and 7002 forgot 7003 too, a moment later. A forgotten node also goes on a ban list for 60 seconds, so that gossip from other nodes can't bring it back, and since Redis 7.2 the nodes pass that list on in their messages. Before 7.2, `FORGET` had to be sent to every node within the minute. 7003 itself still knows all four nodes: nobody told it it was out.

`CLUSTER RESET` makes a node forget its cluster. `SOFT`, the default, forgets every other node and every slot, and turns a replica into an empty primary, but keeps the node's ID:

```console runnable
$ redis-cli -p 7003 CLUSTER MYID
"8e765718c6b2f00ac1ba04a1ba4558d5ae902cd2"

$ redis-cli -p 7003 CLUSTER RESET
OK

$ redis-cli -p 7003 CLUSTER MYID
"8e765718c6b2f00ac1ba04a1ba4558d5ae902cd2"

$ redis-cli -p 7003 CLUSTER NODES
8e765718c6b2f00ac1ba04a1ba4558d5ae902cd2 127.0.0.1:7003@17003 myself,master - 0 0 0 connected
```

A primary that holds keys can't be reset, and `CLUSTER FLUSHSLOTS`, which empties the node's slot table, needs an empty database too:

```console runnable
$ redis-cli -p 7000 CLUSTER RESET
(error) ERR CLUSTER RESET can't be called with master nodes containing keys

$ redis-cli -p 7000 CLUSTER FLUSHSLOTS
(error) ERR DB must be empty to perform CLUSTER FLUSHSLOTS.

$ redis-cli -p 7000 FLUSHALL
OK

$ redis-cli -p 7000 CLUSTER FLUSHSLOTS
OK

$ redis-cli -p 7000 CLUSTER NODES | grep myself
ac4573708e9877ac48d42fcc1afede003b39a218 127.0.0.1:7000@17000 myself,master - 0 0 4 connected

$ redis-cli -p 7000 CLUSTER RESET HARD
OK

$ redis-cli -p 7000 CLUSTER MYID
"a78bb8708d201954bad7ea2e01ebd354b49b212a"

$ redis-cli -p 7000 CLUSTER INFO | grep -E '^cluster_(state|known_nodes|current_epoch|my_epoch)'
cluster_state:fail
cluster_known_nodes:1
cluster_current_epoch:0
cluster_my_epoch:0
```

`FLUSHSLOTS` left 7000 a primary with no slots. `RESET HARD` did everything `SOFT` does, and also gave the node a new ID and set both its epochs back to 0: it's now indistinguishable from a node that never was in a cluster.

```console runnable
$ rlab stop
```

```quiz
id: ch-epoch-once
question: "When does CLUSTER SET-CONFIG-EPOCH work?"
options:
  - "At any time, on a primary"
  - text: "Only on a node that knows no other node and whose config epoch is still 0"
    correct: true
  - "Only on a replica"
  - "Only after CLUSTER MEET"
explain: "It's for new clusters, where it saves the slow resolution of nodes that share an epoch."
```

```quiz
id: ch-meet-chain
question: "You send CLUSTER MEET to A for B, and to A for C. Do B and C get to know each other?"
options:
  - "No: send MEET from B to C as well"
  - text: "Yes: A mentions each to the other in its messages, and they meet on their own"
    correct: true
  - "Only if they're both replicas"
  - "Only after redis-cli --cluster fix"
explain: "Every node needs a chain of known nodes to every other. Gossip completes the full mesh."
```

```quiz
id: ch-handshake
question: "Right after CLUSTER MEET, what does the node that got the command show for the new node?"
options:
  - "Its real ID, as a master"
  - text: "The flag handshake, under an ID it made up, until the two have talked"
    correct: true
  - "Nothing until the next restart"
  - "The flag fail"
explain: "The real ID arrives with the new node's first reply."
```

```quiz
id: ch-addslots-busy
question: "7002 serves slot 16383. What does CLUSTER ADDSLOTS 16383 sent to 7002 answer?"
options:
  - "OK"
  - text: "ERR Slot 16383 is already busy"
    correct: true
  - "MOVED"
  - "CROSSSLOT"
explain: "A node refuses a slot it already knows a primary for, itself included."
```

```quiz
id: ch-delslots
question: "You send CLUSTER DELSLOTSRANGE 6000 6009 to 7001, which serves those slots. What happens?"
options:
  - "The ten slots have no primary anywhere, and the whole cluster goes down"
  - text: "Only 7001 forgets them: it reports the cluster fail and refuses commands, while the other nodes still send those slots to it"
    correct: true
  - "7001 moves its keys to a neighbour"
  - "The other nodes take the slots over"
explain: "DELSLOTS changes one node's table. Other nodes only move a slot when a node claims it with a higher config epoch."
```

```quiz
id: ch-conflict
question: "Primary A, at config epoch 1, claims a slot that primary B serves at epoch 2. What happens?"
options:
  - "A serves it, since its claim is the newest"
  - text: "B keeps it: the other nodes believe the higher epoch, and A gives the slot up"
    correct: true
  - "Both serve it"
  - "The slot has no primary until an operator decides"
explain: "The config epoch is a version number: the higher one wins."
```

```quiz
id: ch-lost-keys
question: "A primary loses a slot that holds its keys to a primary with a higher config epoch. What becomes of the keys?"
options:
  - "They move to the winner"
  - text: "The loser deletes them, and the winner never had them, so they're gone"
    correct: true
  - "They stay on the loser, unreachable"
  - "The loser becomes the winner's replica and keeps them"
explain: "Never claim a slot that another primary serves. Move slots with the resharding tools, which carry the keys."
```

```quiz
id: ch-bumpepoch
question: "Why do the docs warn against CLUSTER BUMPEPOCH?"
options:
  - "It restarts the node"
  - text: "It gives the node the highest config epoch without a vote, so its claims would win over newer ones"
    correct: true
  - "It deletes nodes.conf"
  - "It resets every other node's epoch"
explain: "A failover creates a new epoch only after a majority votes. BUMPEPOCH skips the vote."
```

```quiz
id: ch-forget
question: "Since Redis 7.2, you send CLUSTER FORGET for node D to node A only. What happens on nodes B and C?"
options:
  - "Nothing: FORGET must reach every node within 60 seconds"
  - text: "They forget D too, because A passes its ban list on in its messages"
    correct: true
  - "They remove A instead"
  - "D is banned for good"
explain: "Before 7.2, the 60 second ban list stayed on the node that got FORGET, so it had to reach every node."
```

```quiz
id: ch-reset
question: "What does CLUSTER RESET HARD do that CLUSTER RESET SOFT doesn't?"
options:
  - "It flushes the keys of a primary"
  - text: "It gives the node a new ID and sets its epochs back to 0"
    correct: true
  - "It forgets the other nodes"
  - "It turns a replica into a primary"
explain: "Both forget the other nodes and the slots, and both turn a replica into an empty primary. A primary with keys refuses either."
```

```task
id: ch-build
title: A cluster by hand
goal: |
  Three fresh servers in cluster mode run on 7000, 7001 and 7002. Without `redis-cli --cluster`, make them one cluster with no replicas: 7000 serving slots 0 to 5460, 7001 slots 5461 to 10922, and 7002 slots 10923 to 16383. Every node must report the cluster ok.
setup: |
  rlab stop > /dev/null 2>&1
  for p in 7000 7001 7002; do rlab server $p --cluster-enabled yes > /dev/null; done
hints:
  - "`CLUSTER MEET 127.0.0.1 <port>` on 7000, once for 7001 and once for 7002."
  - "`CLUSTER ADDSLOTSRANGE <first> <last>` on each node, for its own range."
checks:
  - name: every node says the cluster is ok
    run: 'n=0; for p in 7000 7001 7002; do redis-cli -p $p CLUSTER INFO | grep -q cluster_state:ok && n=$((n + 1)); done; echo "$n ok"'
    expect: 3 ok
    within: 20
  - name: each node serves its range
    run: "redis-cli -p 7000 CLUSTER NODES | awk '{ print substr($2, 11, 4), $9 }' | sort"
    expect: |
      7000 0-5460
      7001 5461-10922
      7002 10923-16383
solution: |
  redis-cli -p 7000 CLUSTER MEET 127.0.0.1 7001
  redis-cli -p 7000 CLUSTER MEET 127.0.0.1 7002
  redis-cli -p 7000 CLUSTER ADDSLOTSRANGE 0 5460
  redis-cli -p 7001 CLUSTER ADDSLOTSRANGE 5461 10922
  redis-cli -p 7002 CLUSTER ADDSLOTSRANGE 10923 16383
```

```task
id: ch-forget-replica
title: Take a replica out
goal: |
  A cluster of three primaries runs on 7000 to 7002, and 7003 is a replica of 7000. Take 7003 out: every primary must forget it, and 7003 must end up an empty primary that knows no other node, keeping its node ID.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  rlab server 7003 --cluster-enabled yes > /dev/null
  redis-cli -p 7003 CLUSTER MEET 127.0.0.1 7000 > /dev/null
  i=0; until redis-cli -p 7003 CLUSTER INFO | grep -q cluster_known_nodes:4 || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 7003 CLUSTER REPLICATE $(redis-cli -p 7000 CLUSTER MYID) > /dev/null
  redis-cli -p 7003 CLUSTER MYID > /tmp/ch-7003-id
  i=0; until redis-cli -p 7002 CLUSTER NODES | grep -q '7003@17003 slave' || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`CLUSTER FORGET <7003's ID>` on one primary is enough since Redis 7.2."
  - "Then `CLUSTER RESET` on 7003: the soft reset keeps its ID."
checks:
  - name: no primary knows 7003
    run: 'for p in 7000 7001 7002; do redis-cli -p $p CLUSTER INFO | tr -d "\r" | grep known; done'
    expect: |
      cluster_known_nodes:3
      cluster_known_nodes:3
      cluster_known_nodes:3
    within: 10
  - name: 7003 is alone, a primary, with its old ID
    run: 'echo "$(redis-cli -p 7003 CLUSTER INFO | tr -d "\r" | grep known) $(redis-cli -p 7003 ROLE | head -1) $([ "$(redis-cli -p 7003 CLUSTER MYID)" = "$(cat /tmp/ch-7003-id)" ] && echo same-id)"'
    expect: cluster_known_nodes:1 master same-id
solution: |
  redis-cli -p 7000 CLUSTER FORGET $(redis-cli -p 7003 CLUSTER MYID)
  redis-cli -p 7003 CLUSTER RESET
```
