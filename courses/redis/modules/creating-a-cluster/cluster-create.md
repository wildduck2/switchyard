---
id: cluster-create
title: Creating a cluster
summary: "Start six servers in cluster mode and read what a fresh node knows: nothing but itself, with no slots, so it refuses every key. Join them into three primaries with a replica each with redis-cli --cluster create, and read its plan line by line. Check the result with --cluster check and --cluster info, read the nodes.conf file each node keeps, and restart a node to see it rejoin from that file."
minutes: 35
objectives:
  - Start a server in cluster mode, and say what cluster-enabled, cluster-config-file, cluster-node-timeout and cluster-port set
  - Create a cluster with redis-cli --cluster create, and explain each step of its output
  - Check a cluster's slot coverage and agreement with --cluster check and --cluster info
  - Read nodes.conf, and explain why a restarted node rejoins with the same ID
sources:
  - title: "Scale with Redis Cluster"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/
  - title: "Redis cluster specification"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "CLUSTER INFO"
    url: https://redis.io/docs/latest/commands/cluster-info/
---

## A server in cluster mode

A cluster is made of ordinary Redis servers, each started with `cluster-enabled yes`. Start six of them, on ports 7000 to 7005, each in a folder of its own under `/var/lib/rlab`:

```console runnable
$ rlab stop

$ for p in 7000 7001 7002 7003 7004 7005; do rlab server $p --cluster-enabled yes; done
server 7000
server 7001
server 7002
server 7003
server 7004
server 7005

$ redis-cli -p 7000 CONFIG GET cluster-enabled cluster-config-file cluster-node-timeout cluster-port
1) "cluster-port"
2) "0"
3) "cluster-node-timeout"
4) "15000"
5) "cluster-config-file"
6) "nodes.conf"
7) "cluster-enabled"
8) "yes"
```

- `cluster-enabled yes` turns on cluster mode. It can only be set when the server starts.
- `cluster-config-file` names the file where the node keeps its view of the cluster: the other nodes, their roles and their slots. A relative name is inside the server's `dir`.
- `cluster-node-timeout` is how long, in milliseconds, another node can stay unreachable before this one reports it as failing. The default is 15 seconds. The [[cluster-failures-and-limits]] module shortens it, to see failovers sooner.
- `cluster-port` is the port of the cluster bus, which the nodes use to talk to each other. 0 means the client port plus 10000, so 17000 here. The lesson on the cluster bus, later in this module, looks at what travels on it.

A node in cluster mode starts out alone:

```console runnable
$ redis-cli -p 7000 CLUSTER INFO | head -8
cluster_state:fail
cluster_slots_assigned:0
cluster_slots_ok:0
cluster_slots_pfail:0
cluster_slots_fail:0
cluster_known_nodes:1
cluster_size:0
cluster_current_epoch:0

$ redis-cli -p 7000 CLUSTER NODES
e61e398dff6fe76153c98c8edfcd836ea2ad11ab :7000@17000 myself,master - 0 0 0 connected

$ ls /var/lib/rlab/7000
log  nodes.conf  pid

$ cat /var/lib/rlab/7000/nodes.conf
e61e398dff6fe76153c98c8edfcd836ea2ad11ab :0@0,,tls-port=0,shard-id=6c622ff1748e66f273b0825690a6ac30243c67d5 myself,master - 0 0 0 connected
vars currentEpoch 0 lastVoteEpoch 0

$ redis-cli -p 7000 SET a 1
(error) CLUSTERDOWN Hash slot not served
```

`cluster_known_nodes:1` means it knows only itself, and `cluster_slots_assigned:0` means no node serves any slot yet, so its state is `fail`. It already has a node ID, the 40 hexadecimal digits that start its `CLUSTER NODES` line, picked at random the first time it started. That ID is how the other nodes will know it, whatever its address. The server wrote `nodes.conf` itself, and it rewrites the file whenever its view changes. You never edit it. Without slots, the node refuses every key with `CLUSTERDOWN Hash slot not served`.

## redis-cli --cluster create

`redis-cli --cluster create` takes a list of nodes, and joins them into a cluster. A cluster needs at least three primaries:

```console runnable
$ redis-cli --cluster create 127.0.0.1:7000 127.0.0.1:7001 --cluster-yes
*** ERROR: Invalid configuration for cluster creation.
*** Redis Cluster requires at least 3 master nodes.
*** This is not possible with 2 nodes and 0 replicas per node.
*** At least 3 nodes are required.
```

With fewer, a majority of the primaries can't agree that one of them has failed, so the cluster could never replace it. The Sentinels of the [[sentinel]] module needed a majority for the same reason. The docs recommend six nodes for a start: three primaries with a replica each. `--cluster-replicas 1` asks for that:

```console runnable
$ redis-cli --cluster create 127.0.0.1:7000 127.0.0.1:7001 127.0.0.1:7002 127.0.0.1:7003 127.0.0.1:7004 127.0.0.1:7005 --cluster-replicas 1 --cluster-yes
>>> Performing hash slots allocation on 6 nodes...
Master[0] -> Slots 0 - 5460
Master[1] -> Slots 5461 - 10922
Master[2] -> Slots 10923 - 16383
Adding replica 127.0.0.1:7004 to 127.0.0.1:7000
Adding replica 127.0.0.1:7005 to 127.0.0.1:7001
Adding replica 127.0.0.1:7003 to 127.0.0.1:7002
>>> Trying to optimize slaves allocation for anti-affinity
[WARNING] Some slaves are in the same host as their master
M: e61e398dff6fe76153c98c8edfcd836ea2ad11ab 127.0.0.1:7000
   slots:[0-5460] (5461 slots) master
M: 1f4f49aa623d245781700c7675c80b37251fb887 127.0.0.1:7001
   slots:[5461-10922] (5462 slots) master
M: 22c43ae7ec4813447ab0352e8f2af13a6c16e50d 127.0.0.1:7002
   slots:[10923-16383] (5461 slots) master
S: 23b95fbb27dbbb3d943b3cb489f486a9b09ceb4b 127.0.0.1:7003
   replicates 1f4f49aa623d245781700c7675c80b37251fb887
S: 15107b2764844064bbac9dc4f9e3775f9749cfef 127.0.0.1:7004
   replicates 22c43ae7ec4813447ab0352e8f2af13a6c16e50d
S: 4a340168ca42e6093a9e19c603cd016d548e3081 127.0.0.1:7005
   replicates e61e398dff6fe76153c98c8edfcd836ea2ad11ab
>>> Nodes configuration updated
>>> Assign a different config epoch to each node
>>> Sending CLUSTER MEET messages to join the cluster
Waiting for the cluster to join
....
>>> Performing Cluster Check (using node 127.0.0.1:7000)
M: e61e398dff6fe76153c98c8edfcd836ea2ad11ab 127.0.0.1:7000
   slots:[0-5460] (5461 slots) master
   1 additional replica(s)
M: 22c43ae7ec4813447ab0352e8f2af13a6c16e50d 127.0.0.1:7002
   slots:[10923-16383] (5461 slots) master
   1 additional replica(s)
S: 4a340168ca42e6093a9e19c603cd016d548e3081 127.0.0.1:7005
   slots: (0 slots) slave
   replicates e61e398dff6fe76153c98c8edfcd836ea2ad11ab
S: 23b95fbb27dbbb3d943b3cb489f486a9b09ceb4b 127.0.0.1:7003
   slots: (0 slots) slave
   replicates 1f4f49aa623d245781700c7675c80b37251fb887
M: 1f4f49aa623d245781700c7675c80b37251fb887 127.0.0.1:7001
   slots:[5461-10922] (5462 slots) master
   1 additional replica(s)
S: 15107b2764844064bbac9dc4f9e3775f9749cfef 127.0.0.1:7004
   slots: (0 slots) slave
   replicates 22c43ae7ec4813447ab0352e8f2af13a6c16e50d
[OK] All nodes agree about slots configuration.
>>> Check for open slots...
>>> Check slots coverage...
[OK] All 16384 slots covered.
```

The output is the plan, and then each step that carries it out:

- `Performing hash slots allocation on 6 nodes`: with one replica per primary, the first three nodes become primaries, and the 16384 slots are split between them as evenly as they go, 5461 or 5462 each. The other three become replicas.
- `Adding replica ...` lines pair each replica with a primary. `Trying to optimize slaves allocation for anti-affinity` then swaps replicas around, so that no replica sits on the same host as its primary, where one machine failing would take both. Here every node is on 127.0.0.1, which the warning says, so the final pairing can differ from the first one, and from one run to the next.
- The `M:` and `S:` lines are the final plan. Each node shows its ID and address, a primary its slots, and a replica the ID of the primary it replicates.
- redis-cli then asks `Can I set the above configuration? (type 'yes' to accept)`. `--cluster-yes` answers yes for you. Without it, redis-cli waits for you to type `yes`.
- `Nodes configuration updated`: each primary got its slots, with `CLUSTER ADDSLOTS`.
- `Assign a different config epoch to each node`: each node got its own configuration epoch, a version number for its claim on its slots, with `CLUSTER SET-CONFIG-EPOCH`.
- `Sending CLUSTER MEET messages to join the cluster`: one node was introduced to each of the others, with `CLUSTER MEET`. The nodes then told each other about the rest, until each one knew all six.
- Once the nodes had joined, each replica was told which primary to replicate, with `CLUSTER REPLICATE`, and redis-cli checked the result.

The next lesson runs each of those commands by hand.

## Checking a cluster

`--cluster check` asks every node for its view, and compares them. `--cluster info` sums up each primary:

```console runnable
$ redis-cli --cluster check 127.0.0.1:7000
127.0.0.1:7000 (e61e398d...) -> 0 keys | 5461 slots | 1 slaves.
127.0.0.1:7002 (22c43ae7...) -> 0 keys | 5461 slots | 1 slaves.
127.0.0.1:7001 (1f4f49aa...) -> 0 keys | 5462 slots | 1 slaves.
[OK] 0 keys in 3 masters.
0.00 keys per slot on average.
>>> Performing Cluster Check (using node 127.0.0.1:7000)
M: e61e398dff6fe76153c98c8edfcd836ea2ad11ab 127.0.0.1:7000
   slots:[0-5460] (5461 slots) master
   1 additional replica(s)
M: 22c43ae7ec4813447ab0352e8f2af13a6c16e50d 127.0.0.1:7002
   slots:[10923-16383] (5461 slots) master
   1 additional replica(s)
S: 4a340168ca42e6093a9e19c603cd016d548e3081 127.0.0.1:7005
   slots: (0 slots) slave
   replicates e61e398dff6fe76153c98c8edfcd836ea2ad11ab
S: 23b95fbb27dbbb3d943b3cb489f486a9b09ceb4b 127.0.0.1:7003
   slots: (0 slots) slave
   replicates 1f4f49aa623d245781700c7675c80b37251fb887
M: 1f4f49aa623d245781700c7675c80b37251fb887 127.0.0.1:7001
   slots:[5461-10922] (5462 slots) master
   1 additional replica(s)
S: 15107b2764844064bbac9dc4f9e3775f9749cfef 127.0.0.1:7004
   slots: (0 slots) slave
   replicates 22c43ae7ec4813447ab0352e8f2af13a6c16e50d
[OK] All nodes agree about slots configuration.
>>> Check for open slots...
>>> Check slots coverage...
[OK] All 16384 slots covered.

$ redis-cli --cluster info 127.0.0.1:7000
127.0.0.1:7000 (e61e398d...) -> 0 keys | 5461 slots | 1 slaves.
127.0.0.1:7002 (22c43ae7...) -> 0 keys | 5461 slots | 1 slaves.
127.0.0.1:7001 (1f4f49aa...) -> 0 keys | 5462 slots | 1 slaves.
[OK] 0 keys in 3 masters.
0.00 keys per slot on average.
```

`check` starts with the same summary as `info`, then lists every node and runs three checks:

- `All nodes agree about slots configuration`: every node maps every slot to the same primary.
- `Check for open slots`: no slot is halfway through a move from one primary to another. The [[resharding]] module, later in this part, opens some.
- `All 16384 slots covered`: every slot has a primary. By default, a cluster refuses all commands while any slot has none.

When a check fails, `redis-cli --cluster fix` tries to repair it, for example by closing a slot left open by a move that stopped halfway.

## nodes.conf

Read 7000's file again, now that it's in a cluster:

```console runnable
$ cat /var/lib/rlab/7000/nodes.conf
22c43ae7ec4813447ab0352e8f2af13a6c16e50d 127.0.0.1:7002@17002,,tls-port=0,shard-id=35efbd4c2ccac917ce8984f8bc0938547cbf68b4 master - 0 1794614399000 3 connected 10923-16383
4a340168ca42e6093a9e19c603cd016d548e3081 127.0.0.1:7005@17005,,tls-port=0,shard-id=6c622ff1748e66f273b0825690a6ac30243c67d5 slave e61e398dff6fe76153c98c8edfcd836ea2ad11ab 0 1794614401000 1 connected
23b95fbb27dbbb3d943b3cb489f486a9b09ceb4b 127.0.0.1:7003@17003,,tls-port=0,shard-id=1e946644ed6448e77adb0f5b8fdc7a1264d8c637 slave 1f4f49aa623d245781700c7675c80b37251fb887 0 1794614401232 2 connected
1f4f49aa623d245781700c7675c80b37251fb887 127.0.0.1:7001@17001,,tls-port=0,shard-id=1e946644ed6448e77adb0f5b8fdc7a1264d8c637 master - 0 1794614400207 2 connected 5461-10922
e61e398dff6fe76153c98c8edfcd836ea2ad11ab 127.0.0.1:7000@17000,,tls-port=0,shard-id=6c622ff1748e66f273b0825690a6ac30243c67d5 myself,master - 0 0 1 connected 0-5460
15107b2764844064bbac9dc4f9e3775f9749cfef 127.0.0.1:7004@17004,,tls-port=0,shard-id=35efbd4c2ccac917ce8984f8bc0938547cbf68b4 slave 22c43ae7ec4813447ab0352e8f2af13a6c16e50d 0 1794614400000 3 connected
vars currentEpoch 6 lastVoteEpoch 0
```

Each line is one node, with the same fields as `CLUSTER NODES`, followed by a last line of `vars`. The address field carries more than `CLUSTER NODES` shows: after the bus port come the node's hostname, empty here, its TLS port, and its shard ID, which a primary shares with its replicas. The lesson on the cluster bus reads the fields one by one. `currentEpoch` is the highest epoch this node has seen, and `lastVoteEpoch` the last epoch in which it voted for a replica to replace a failed primary.

## A node that restarts

Restart a replica, and compare its ID before and after:

```console runnable
$ redis-cli -p 7003 CLUSTER MYID
"23b95fbb27dbbb3d943b3cb489f486a9b09ceb4b"

$ redis-cli -p 7003 SHUTDOWN NOSAVE

$ rlab server 7003 --cluster-enabled yes
server 7003

$ redis-cli -p 7003 CLUSTER MYID
"23b95fbb27dbbb3d943b3cb489f486a9b09ceb4b"

$ redis-cli -p 7003 CLUSTER NODES | grep myself
23b95fbb27dbbb3d943b3cb489f486a9b09ceb4b 127.0.0.1:7003@17003 myself,slave 1f4f49aa623d245781700c7675c80b37251fb887 0 0 2 connected
```

The node came back with the same ID and the same role, because it read both from `nodes.conf`. It reconnected to the other nodes from the addresses in the file, and they took it back as the node they knew. A node whose `nodes.conf` is lost starts as a stranger with a new ID, and has to be added to the cluster again.

`rlab cluster` does everything in this lesson in one command. `rlab cluster 3 1` starts six nodes and creates three primaries with a replica each, and the rest of this part uses it.

## Clusters behind NAT and in containers

Every node tells the others its address, and the others pass that address on to clients in `MOVED` replies. That breaks where addresses are translated. Under Docker's port mapping, for example, a node inside a container believes it listens on 6379, while other machines reach it on a different port. The scaling docs say Redis Cluster doesn't support environments where addresses or ports are remapped, and recommend Docker's host networking.

`redis.conf` describes the other way out: set each node's public address by hand. `cluster-announce-ip`, `cluster-announce-port`, `cluster-announce-tls-port` and `cluster-announce-bus-port` tell a node which address, client ports and bus port to announce, in place of the ones it sees itself. `cluster-announce-hostname`, with `cluster-preferred-endpoint-type hostname`, makes the cluster hand clients a hostname instead of an IP address.

```console runnable
$ rlab stop
```

```quiz
id: cc-enabled
question: "How do you turn a running Redis server into a cluster node?"
options:
  - "CONFIG SET cluster-enabled yes"
  - text: "You can't: cluster-enabled is only read when the server starts"
    correct: true
  - "CLUSTER MEET it from a cluster node"
  - "CLUSTER RESET HARD"
explain: "Start it with cluster-enabled yes. Then CLUSTER MEET can add it to a cluster."
```

```quiz
id: cc-bus-port
question: "A node listens for clients on 7000, with cluster-port left at 0. Where does it listen for the other nodes?"
options:
  - "On 7000 too"
  - "On 7001"
  - text: "On 17000"
    correct: true
  - "On 16379"
explain: "The bus port is the client port plus 10000 unless cluster-port sets another."
```

```quiz
id: cc-fresh
question: "What does a node in cluster mode answer to SET a 1 before it joins a cluster?"
options:
  - "OK, since it's the only node"
  - text: "CLUSTERDOWN Hash slot not served"
    correct: true
  - "MOVED"
  - "ERR This instance has cluster support disabled"
explain: "No node serves any slot yet, so no key can be written."
```

```quiz
id: cc-three
question: "Why does redis-cli --cluster create refuse two primaries?"
options:
  - "16384 slots don't split evenly in two"
  - text: "A cluster needs a majority of its primaries to agree that one has failed, which two can't give once one is down"
    correct: true
  - "Each primary needs two replicas"
  - "The cluster bus needs at least three links"
explain: "With three primaries, the two left can still agree. The docs recommend three primaries and three replicas to start."
```

```quiz
id: cc-anti-affinity
question: "What does the anti-affinity step of --cluster create do?"
options:
  - "Spreads the slots so that hot keys land on different primaries"
  - text: "Swaps replicas around so that no replica runs on the same host as its primary"
    correct: true
  - "Stops two clusters from sharing a host"
  - "Gives each primary a different config epoch"
explain: "A replica on its primary's host fails along with it. On one host, as here, it can only warn."
```

```quiz
id: cc-yes
question: "Why does a typed --cluster create need --cluster-yes?"
options:
  - "To create replicas"
  - text: "Without it, redis-cli shows its plan and waits for you to type yes"
    correct: true
  - "To skip the slot check"
  - "To overwrite nodes.conf"
explain: "The plan is a chance to check the pairing before anything changes."
```

```quiz
id: cc-check
question: "redis-cli --cluster check reports [OK] All 16384 slots covered. What does that tell you?"
options:
  - "Every slot holds at least one key"
  - text: "Every slot has a primary that serves it"
    correct: true
  - "Every primary serves the same number of slots"
  - "Every primary has a replica"
explain: "By default, a cluster refuses every command while any slot has no primary."
```

```quiz
id: cc-nodes-conf
question: "A replica restarts, and its nodes.conf is still there. What happens?"
options:
  - "It starts as a stranger with a new ID, and must be added again with CLUSTER MEET"
  - text: "It reads its ID, role and the other nodes from nodes.conf, and rejoins as the node they knew"
    correct: true
  - "It becomes a primary with no slots"
  - "redis-cli --cluster fix has to add it back"
explain: "The server writes nodes.conf whenever its view changes, so it can rejoin after a restart. Losing the file loses the node's identity."
```

```quiz
id: cc-nat
question: "Nodes run in containers whose ports are mapped to other ports on the host. Without other settings, what goes wrong?"
options:
  - "Nothing: the cluster bus uses its own port"
  - text: "Each node announces the address it sees inside its container, so other nodes and clients are sent to addresses they can't reach"
    correct: true
  - "The cluster refuses to start"
  - "Slots are assigned twice"
explain: "Use host networking, or set cluster-announce-ip, cluster-announce-port and cluster-announce-bus-port on each node."
```

```task
id: cc-create
title: Six nodes into one cluster
goal: |
  Six servers in cluster mode run on 7000 to 7005, not yet joined. Make them one cluster of three primaries, each with one replica.
setup: |
  rlab stop > /dev/null 2>&1
  for p in 7000 7001 7002 7003 7004 7005; do rlab server $p --cluster-enabled yes > /dev/null; done
hints:
  - "`redis-cli --cluster create` takes every node's address, and `--cluster-replicas 1` makes half of them replicas."
  - "Add `--cluster-yes`, or redis-cli waits for you to type `yes`."
checks:
  - name: every node says the cluster is ok
    run: 'n=0; for p in 7000 7001 7002 7003 7004 7005; do redis-cli -p $p CLUSTER INFO | grep -q cluster_state:ok && n=$((n + 1)); done; echo "$n ok"'
    expect: 6 ok
    within: 15
  - name: three primaries and three replicas
    run: "redis-cli -p 7000 CLUSTER NODES | awk '{ sub(\"myself,\", \"\", $3); print $3 }' | sort | uniq -c | awk '{ print $2, $1 }'"
    expect: |
      master 3
      slave 3
solution: |
  redis-cli --cluster create 127.0.0.1:7000 127.0.0.1:7001 127.0.0.1:7002 127.0.0.1:7003 127.0.0.1:7004 127.0.0.1:7005 --cluster-replicas 1 --cluster-yes
```

```task
id: cc-timeout
title: A cluster with a shorter timeout
goal: |
  Start three servers in cluster mode on ports 7100, 7101 and 7102, each with a node timeout of 5 seconds, and join them into a cluster of three primaries with no replicas.
setup: |
  rlab stop > /dev/null 2>&1
hints:
  - "`rlab server <port>` passes the rest of its arguments to `redis-server`, such as `--cluster-enabled yes --cluster-node-timeout 5000`."
  - "Then `redis-cli --cluster create` with the three addresses and `--cluster-yes`."
checks:
  - name: each node has a 5 second timeout
    run: 'for p in 7100 7101 7102; do redis-cli -p $p CONFIG GET cluster-node-timeout | tail -1; done'
    expect: |
      5000
      5000
      5000
  - name: the three form one cluster
    run: "redis-cli -p 7100 CLUSTER INFO | tr -d '\\r' | grep -E '^cluster_(state|known_nodes|size):'"
    expect: |
      cluster_state:ok
      cluster_known_nodes:3
      cluster_size:3
    within: 15
solution: |
  for p in 7100 7101 7102; do rlab server $p --cluster-enabled yes --cluster-node-timeout 5000; done
  redis-cli --cluster create 127.0.0.1:7100 127.0.0.1:7101 127.0.0.1:7102 --cluster-yes
```
