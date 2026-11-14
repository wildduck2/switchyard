---
id: a-replica-on-another-machine
title: A replica on another machine
summary: "Replication across a real network, between two machines. See a fresh server refuse the other machine twice, once for bind and once for protected mode, open it, and make the second machine's server a replica. Then read where the primary thinks its replica is, fix that with replica-announce-ip, cut the link, and watch the replica serve stale data and resume with a partial resync."
minutes: 40
sandbox: { nodes: 2 }
objectives:
  - Explain why a fresh server refuses other machines, with bind and with protected mode
  - Open a primary to the network, and make a server on another machine its replica
  - Read the address a primary has for its replica, and change it with replica-announce-ip
  - Cut the link between machines and watch the replica serve stale data and resume
sources:
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "Redis security"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/
---

## Two machines

This lesson's sandbox has two machines, **node1** and **node2**, each with its own terminal, and each running its own lab server on port 6379 with the same 3,207 keys. Every command block below names the machine it runs on: type it into that machine's terminal. The machines find each other by name on the sandbox network; the addresses shown here will differ in yours.

## Refused, twice

From node2, ask node1's server for a `PING`:

```console runnable node=2
$ redis-cli -h node1 PING
Could not connect to Redis at node1:6379: Connection refused
```

Nothing listens there. On node1, `bind` is the list of addresses the server listens on:

```console runnable node=1
$ redis-cli CONFIG GET bind
1) "bind"
2) "127.0.0.1 -::1"

$ getent ahostsv4 node1 | head -1
172.19.0.2      STREAM node1
```

`127.0.0.1` and `::1` are the loopback addresses, which only the machine itself can reach; the `-` before `::1` means "skip it if this machine has no IPv6". node1's address on the network, the one its name resolves to (172.19.0.2 here), isn't in the list, so a connection to it is refused. Add it:

```console runnable node=1
$ ip=$(getent ahostsv4 node1 | awk 'NR == 1 { print $1 }'); redis-cli CONFIG SET bind "127.0.0.1 -::1 $ip"
OK
```

```console runnable node=2
$ redis-cli -h node1 PING
(error) DENIED Redis is running in protected mode because protected mode is enabled and no password is set for the default user. In this mode connections are only accepted from the loopback interface. If you want to connect from external computers to Redis you may adopt one of the following solutions: 1) Just disable protected mode sending the command 'CONFIG SET protected-mode no' from the loopback interface by connecting to Redis from the same host the server is running, however MAKE SURE Redis is not publicly accessible from internet if you do so. Use CONFIG REWRITE to make this change permanent. 2) Alternatively you can just disable the protected mode by editing the Redis configuration file, and setting the protected mode option to 'no', and then restarting the server. 3) If you started the server manually just for testing, restart it with the '--protected-mode no' option. 4) Set up an authentication password for the default user. NOTE: You only need to do one of the above things in order for the server to start accepting connections from the outside.
```

Now the connection gets through, and is turned away. **Protected mode** is on, and the `default` user has no password, so the server answers other machines only with this explanation and closes the connection. It exists because a server with no password, listening on a public address, is open to anyone who finds it; such servers are found by scanners within minutes and used to plant keys, files and cron jobs.

The fixes it lists are the two real choices: set a password, or turn protected mode off. On a private network the lab can do the second:

```console runnable node=1
$ redis-cli CONFIG GET protected-mode
1) "protected-mode"
2) "yes"

$ redis-cli CONFIG SET protected-mode no
OK
```

```console runnable node=2
$ redis-cli -h node1 PING
PONG
```

`rlab expose` does both steps, the `bind` and the protected mode, and says which name now reaches the server. Running it again changes nothing:

```console runnable node=1
$ rlab expose
6379 answers as node1
```

On a real network, do it the other way: a password or ACL users (the replica settings lesson showed `masterauth` and `masteruser`), a firewall that lets only the replicas and the applications reach port 6379, and TLS on the link when it crosses a network you don't control.

## The replica on node2

node2's server becomes a replica of node1's, by name:

```console runnable node=2
$ redis-cli REPLICAOF node1 6379
OK

$ i=0; until redis-cli INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli ROLE
1) "slave"
2) "node1"
3) (integer) 6379
4) "connected"
5) (integer) 0
```

node2 threw away its own 3,207 keys and copied node1's, as every new replica does. A write on node1 crosses the network:

```console runnable node=1
$ redis-cli SET from:node1 hello
OK
```

```console runnable node=2
$ redis-cli GET from:node1
"hello"
```

## Where the primary thinks its replica is

```console runnable node=1
$ redis-cli INFO replication | grep -E '^(connected_slaves|slave0):'
connected_slaves:1
slave0:ip=172.19.0.3,port=6379,state=online,offset=64,lag=1,io-thread=0
```

The `ip` is the address the replica's connection came from; the `port` is the one the replica announced in its handshake with `REPLCONF listening-port`. Here both are right. Behind NAT, or in containers with mapped ports, they are not: the primary sees the address of a router or a bridge, and a port only reachable inside the container. That matters to whoever reads the list: Sentinel finds a primary's replicas there and tells clients about them.

`replica-announce-ip` and `replica-announce-port` make the replica announce an address of your choosing. The replica sends them in the handshake, so it has to reconnect; `CLIENT KILL TYPE master` makes it:

```console runnable node=2
$ redis-cli CONFIG SET replica-announce-ip 10.20.30.40
OK

$ redis-cli CLIENT KILL TYPE master; i=0; until redis-cli INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
(integer) 1
```

```console runnable node=1
$ redis-cli INFO replication | grep -E '^slave0:'
slave0:ip=10.20.30.40,port=6379,state=online,offset=0,lag=0,io-thread=0
```

node1 lists the address the replica announced. Here it's made up; on a real network it's the address others can reach. Put it back:

```console runnable node=2
$ redis-cli CONFIG SET replica-announce-ip ''; redis-cli CLIENT KILL TYPE master; i=0; until redis-cli INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
OK
(integer) 1
```

## The link drops

A network cut, played on node1: stop listening on the network address, and close the replica's open connection, which closing the listener alone leaves in place:

```console runnable node=1
$ redis-cli CONFIG SET bind "127.0.0.1 -::1"; redis-cli CLIENT KILL TYPE replica
OK
(integer) 1
```

From node2's side, node1 has gone. node1 keeps taking writes, with no replica connected now:

```console runnable node=1
$ for i in $(seq 1 50); do redis-cli SET outage:$i x > /dev/null; done; redis-cli INFO replication | grep -E '^(connected_slaves|master_repl_offset):'
connected_slaves:0
master_repl_offset:1805
```

On node2:

```console runnable node=2
$ redis-cli INFO replication | grep -E '^master_link_(status|down_since_seconds):'
master_link_status:down
master_link_down_since_seconds:0

$ tail -3 /var/log/redis/redis-server.log | cut -d ' ' -f 1,5-
3840:S 20:10:20.030 * Reconnecting to MASTER node1:6379
3840:S 20:10:20.030 * MASTER <-> REPLICA sync started
3840:S 20:10:20.030 # Error condition on socket for SYNC: Connection refused

$ redis-cli GET from:node1; redis-cli EXISTS outage:50
"hello"
(integer) 0
```

The link is down, and the log shows the replica trying to reconnect, once a second, and being refused. It still answers reads from what it has (`replica-serve-stale-data yes`): `from:node1` is there, the 50 writes made since the cut are not. A client reading from node2 now gets old data without any sign of it, unless it checks `master_link_status`.

Heal the network:

```console runnable node=1
$ rlab expose
6379 answers as node1
```

```console runnable node=2
$ i=0; until redis-cli INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli EXISTS outage:50
(integer) 1

$ grep -E 'partial resync' /var/log/redis/redis-server.log | tail -1 | cut -d ' ' -f 1,5-
3840:S 20:10:20.892 * Successful partial resynchronization with master.
```

```console runnable node=1
$ grep 'Partial resynchronization request' /var/log/redis/redis-server.log | tail -1 | cut -d ' ' -f 1,5-
14060:M 20:10:20.892 * Partial resynchronization request from 172.19.0.3:6379 accepted. Sending 1741 bytes of backlog starting from offset 65.
```

The replica reconnected with its replication ID and offset, and node1 sent from its backlog just the 1,741 bytes it had missed, the 50 writes, as in the full and partial sync lesson. Leaving the lesson resets both machines: the replica, the `bind` and protected mode go back to their defaults.

```mistakes
- **`protected-mode no` with no password on a reachable address.** Anyone who can reach the port owns the server. Use a password or ACL users, and a firewall.
- **Adding the address to `bind` and forgetting protected mode, or the other way round.** The first gives `DENIED`; the second still gives "Connection refused".
- **Trusting the address in `slave0:` behind NAT or mapped ports.** It is where the connection came from, not where others can reach the replica. Set `replica-announce-ip` and `replica-announce-port`.
- **Reading from a replica without watching its link.** With stale data served, a cut link is invisible to clients. Alert on `master_link_status:down`.
```

## Practice

```quiz
id: am-refused
question: From another machine, `redis-cli -h node1 PING` answers "Connection refused". What is the first thing to check on node1?
options:
  - The password
  - text: "`bind`: whether the server listens on the address node1's name resolves to"
    correct: true
  - The replication backlog
  - replica-serve-stale-data
explain: Refused means nothing listens on that address and port.
```

```quiz
id: am-denied
question: After adding node1's address to `bind`, the other machine gets a `DENIED Redis is running in protected mode` answer. Why?
options:
  - The address is wrong
  - text: Protected mode is on and the default user has no password, so only loopback connections are served
    correct: true
  - The replica must be in the same subnet
  - Protected mode refuses every connection
explain: Set a password, or turn protected mode off on a private network.
```

```quiz
id: am-announce
question: A replica runs in a container with a mapped port. Its primary lists it as `slave0:ip=172.17.0.1,port=6379`, an address nobody outside can use. What fixes the listing?
options:
  - Changing bind on the primary
  - text: replica-announce-ip and replica-announce-port on the replica, then a reconnect
    correct: true
  - REPLICAOF NO ONE
  - protected-mode no on the replica
explain: The replica announces them in the handshake.
```

```quiz
id: am-stale
question: The network between a primary and its replica is cut. What does a client reading from the replica see, with the default settings?
options:
  - An error for every read
  - text: The data as of the cut, with no sign that it is old
    correct: true
  - The latest data, fetched from the primary
  - Nothing, the replica stops
explain: Watch master_link_status, or set replica-serve-stale-data no.
```

```quiz
id: am-heal
question: The cut lasted a few seconds and the primary's backlog held every write made during it. How does the replica catch up?
options:
  - A full sync
  - text: A partial resync with only the missing bytes from the backlog
    correct: true
  - It asks the client to retry
  - It doesn't; a REPLICAOF is needed again
explain: It reconnects on its own, with its ID and offset.
```

```task
id: am-expose
title: Open node1
node: 1
goal: |
  On node1, make the lab server on 6379 answer node2, without setting a password. Keep it answering on node1 itself too.
setup: |
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET bind "127.0.0.1 -::1" > /dev/null
  redis-cli CONFIG SET protected-mode yes > /dev/null
hints:
  - "Two things refuse node2: the addresses in `bind`, and protected mode."
  - "`rlab expose` does both."
checks:
  - name: node2 reaches node1's server
    node: 2
    run: redis-cli -h node1 PING
    expect: PONG
  - name: node1 still answers locally
    run: redis-cli PING
    expect: PONG
solution: |
  rlab expose
```

```task
id: am-replica
title: The replica on node2
node: 2
goal: |
  On node2, make node2's lab server a replica of node1's, by name, so a write on node1 reaches node2. Do the previous task first.
setup: |
  redis-cli REPLICAOF NO ONE > /dev/null
hints:
  - "`redis-cli REPLICAOF node1 6379`"
checks:
  - name: node2's server follows node1
    run: redis-cli INFO replication | tr -d '\r' | grep -E '^(role|master_port|master_link_status):'
    expect: |
      role:slave
      master_port:6379
      master_link_status:up
    within: 20
  - name: a write on node1 reaches node2
    run: v=node-$$; redis-cli -h node1 SET handoff:probe $v > /dev/null; i=0; until [ "$(redis-cli GET handoff:probe)" = "$v" ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; [ $i -lt 150 ] && echo arrived
    expect: arrived
solution: |
  redis-cli REPLICAOF node1 6379
  i=0; until redis-cli INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli ROLE
```
