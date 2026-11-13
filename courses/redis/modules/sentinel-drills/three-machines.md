---
id: three-machines
title: Sentinel on three machines
summary: "Spread a primary, two replicas and three Sentinels over three real machines, the documentation's basic three-box setup, with every server and Sentinel known by its host name. Then crash the primary, follow the failover from another machine, compare the configuration epoch on every Sentinel, and bring the old primary back as a replica."
minutes: 40
sandbox: { nodes: 3 }
objectives:
  - Lay out a primary, two replicas and three Sentinels over three machines, one server and one Sentinel on each
  - Make every server and Sentinel known by its host name, with replica-announce-ip, resolve-hostnames, announce-hostnames and announce-ip
  - Crash the primary and follow the failover and its configuration epoch from another machine
  - Bring the old primary back and watch Sentinel turn it into a replica
sources:
  - title: "High availability with Redis Sentinel"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "DEBUG"
    url: https://redis.io/docs/latest/commands/debug/
---

## The three-box setup

In the Sentinel module, every server and every Sentinel ran on one machine. That showed how Sentinel works, but a real failure takes a whole machine with it: its Redis server, its Sentinel and every client on it. This module uses three machines, `node1`, `node2` and `node3`. Each one has its own terminal, and each runs the course's Redis server on port 6379.

The documentation calls the layout of this lesson **"basic setup with three boxes"**: one Redis server and one Sentinel on each machine.

| Machine | Redis on 6379 | Sentinel on 26379 |
| --- | --- | --- |
| node1 | the primary | S1 |
| node2 | a replica | S2 |
| node3 | a replica | S3 |

The quorum is 2. If node1 fails, S2 and S3 both see the primary down, which meets the quorum, and two Sentinels of three are a majority, so they can elect a leader and fail over. Any single machine can fail, and the other two carry on.

## Names instead of addresses

Each machine has an IP address on the sandbox network, but you know them by name. By default, Sentinel works only with IP addresses. Since Redis 6.2 it can use **host names**, but that is turned off by default. The documentation gives two conditions for turning it on:

- Names must resolve **quickly and reliably** on every machine. A slow lookup slows Sentinel down.
- Use names **everywhere** and don't mix names with addresses. That takes `replica-announce-ip <name>` on every Redis server and `sentinel announce-ip <name>` on every Sentinel.

Two Sentinel settings then do the rest:

- **`resolve-hostnames yes`** lets Sentinel accept a name in `sentinel monitor`, and as a replica's announced address. It still refers to instances by IP address when it announces them.
- **`announce-hostnames yes`** makes Sentinel use the names instead: in its replies to clients, in its configuration file, and in the `REPLICAOF` commands it sends to servers.

## Open the servers

Start on **node1**. `rlab expose`, from the replication module, sets `bind` and turns off protected mode, so other machines can reach the server. `replica-announce-ip` is the name this server gives when it is a replica. node1 starts as the primary, but after a failover it will be a replica like the others. `CONFIG REWRITE` saves both settings to the configuration file, because later in this lesson the server restarts:

```console runnable node=1
$ rlab expose
6379 answers as node1

$ redis-cli CONFIG SET replica-announce-ip node1
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node2**, do the same, then make it a replica of node1, by name. A `replica-priority` of 10 makes it the replica Sentinel picks first, so you know which machine wins the failover:

```console runnable node=2
$ rlab expose
6379 answers as node2

$ redis-cli CONFIG SET replica-announce-ip node2
OK

$ redis-cli CONFIG SET replica-priority 10
OK

$ redis-cli REPLICAOF node1 6379
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node3**, the same, with the default priority, and wait until its link to node1 is up:

```console runnable node=3
$ rlab expose
6379 answers as node3

$ redis-cli CONFIG SET replica-announce-ip node3
OK

$ redis-cli REPLICAOF node1 6379
OK

$ redis-cli CONFIG REWRITE
OK

$ i=0; until redis-cli INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli INFO replication | grep -E '^(role|master_host|master_link_status):'
role:slave
master_host:node1
master_link_status:up
```

node1 lists its replicas by the names they announced:

```console runnable node=1
$ redis-cli INFO replication | grep -E '^(role|connected_slaves|slave[0-9])'
role:master
connected_slaves:2
slave0:ip=node2,port=6379,state=online,offset=0,lag=0,io-thread=0
slave1:ip=node3,port=6379,state=online,offset=0,lag=0,io-thread=0
```

## A Sentinel on every machine

Each machine gets a Sentinel with the same configuration file. Only `announce-ip` differs, and `$(hostname)` fills in the machine's own name. The files go under /var/lib/rlab, so `rlab stop` stops these Sentinels too. On **node1**:

```console runnable node=1
$ mkdir -p /var/lib/rlab/26379

$ cat > /var/lib/rlab/26379/sentinel.conf <<EOF
port 26379
dir /var/lib/rlab/26379
daemonize yes
pidfile /var/lib/rlab/26379/pid
logfile /var/lib/rlab/26379/log
sentinel resolve-hostnames yes
sentinel announce-hostnames yes
sentinel announce-ip $(hostname)
sentinel monitor mymaster node1 6379 2
sentinel down-after-milliseconds mymaster 5000
sentinel failover-timeout mymaster 10000
EOF

$ redis-sentinel /var/lib/rlab/26379/sentinel.conf
```

The first five lines are the ones `rlab sentinel` wrote in the Sentinel module: the port, the working directory, run in the background, the PID file and the log. The rest:

- **`resolve-hostnames yes`** comes before `sentinel monitor`, because that line names the primary by host name. In the other order, Sentinel can't use the name and refuses to start.
- **`announce-hostnames yes`** and **`announce-ip`** make this Sentinel known as `node1`: the other Sentinels learn that name from its hello messages.
- **`sentinel monitor mymaster node1 6379 2`**: the primary, by name, with a quorum of 2.
- **`down-after-milliseconds`** of 5 seconds and **`failover-timeout`** of 10 seconds keep these drills short. The defaults are 30 seconds and 3 minutes.

On **node2**, the same commands:

```console runnable node=2
$ mkdir -p /var/lib/rlab/26379

$ cat > /var/lib/rlab/26379/sentinel.conf <<EOF
port 26379
dir /var/lib/rlab/26379
daemonize yes
pidfile /var/lib/rlab/26379/pid
logfile /var/lib/rlab/26379/log
sentinel resolve-hostnames yes
sentinel announce-hostnames yes
sentinel announce-ip $(hostname)
sentinel monitor mymaster node1 6379 2
sentinel down-after-milliseconds mymaster 5000
sentinel failover-timeout mymaster 10000
EOF

$ redis-sentinel /var/lib/rlab/26379/sentinel.conf
```

And on **node3**. Then wait until its Sentinel has found both replicas and the two other Sentinels:

```console runnable node=3
$ mkdir -p /var/lib/rlab/26379

$ cat > /var/lib/rlab/26379/sentinel.conf <<EOF
port 26379
dir /var/lib/rlab/26379
daemonize yes
pidfile /var/lib/rlab/26379/pid
logfile /var/lib/rlab/26379/log
sentinel resolve-hostnames yes
sentinel announce-hostnames yes
sentinel announce-ip $(hostname)
sentinel monitor mymaster node1 6379 2
sentinel down-after-milliseconds mymaster 5000
sentinel failover-timeout mymaster 10000
EOF

$ redis-sentinel /var/lib/rlab/26379/sentinel.conf

$ i=0; until [ "$(redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | awk '$1 == "num-slaves" || $1 == "num-other-sentinels" { printf "%s", $2 }')" = 22 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | grep -E '^(name|ip|port|flags|num-slaves|num-other-sentinels|quorum)\s'
name	mymaster
ip	node1
port	6379
flags	master
num-slaves	2
num-other-sentinels	2
quorum	2
```

Everything is a name now: the primary's `ip` is `node1`. The replicas, and the Sentinels by the names they announced:

```console runnable node=3
$ redis-cli -p 26379 SENTINEL REPLICAS mymaster | paste - - | awk '$1 == "name"'
name	node3:6379
name	node2:6379

$ redis-cli -p 26379 SENTINEL SENTINELS mymaster | paste - - | awk '$1 == "ip"'
ip	node1
ip	node2

$ redis-cli -p 26379 SENTINEL CKQUORUM mymaster
OK 3 usable Sentinels. Quorum and failover authorization can be reached
```

The names went into the file Sentinel rewrites, too:

```console runnable node=3
$ grep -E '^sentinel (monitor|known-replica|known-sentinel)' /var/lib/rlab/26379/sentinel.conf
sentinel monitor mymaster node1 6379 2
sentinel known-replica mymaster node3 6379
sentinel known-replica mymaster node2 6379
sentinel known-sentinel mymaster node1 26379 56a66d142d3cbee56cf479a51689fffbc34bfec2
sentinel known-sentinel mymaster node2 26379 a46f2b9860e4a206f18213469d646f1f9d06ae73
```

## Crash the primary

`DEBUG SEGFAULT` makes the server crash on purpose, the way a bug would: the process dies at once, without saving anything. On **node1**:

```console runnable node=1
$ redis-cli DEBUG SEGFAULT
Error: Server closed the connection

$ grep -m 1 'crashed by signal' /var/log/redis/redis-server.log | cut -d ' ' -f 5,7-
21:54:51.226 Redis 8.10.3 crashed by signal: 11, si_code: 2
```

Signal 11 is `SIGSEGV`, a segmentation fault, which is what `DEBUG SEGFAULT` causes; the log goes on with a full crash report. node1's Redis is gone, but its Sentinel isn't: this machine lost a process, not its power. Watch from **node2**, and time how long it takes until its Sentinel names another primary:

```console runnable node=2
$ s=$(date +%s); i=0; until [ "$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | head -1)" != node1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; echo "a new primary after $(( $(date +%s) - s )) s"; redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
a new primary after 7 s
1) "node2"
2) "6379"

$ grep -E '\+(sdown master|odown|new-epoch|vote-for-leader|switch-master)' /var/lib/rlab/26379/log | cut -d ' ' -f 5,7-
21:54:56.790 +sdown master mymaster node1 6379
21:54:56.873 +new-epoch 1
21:54:56.876 +vote-for-leader 560de6bc6570775aeab816276eba35278fc3d045 1
21:54:57.914 +odown master mymaster node1 6379 #quorum 3/2
21:54:58.038 +switch-master mymaster node1 6379 node2 6379
```

node2, the replica with the lowest priority, is the new primary, seven seconds after the crash: five seconds of `down-after-milliseconds`, and the rest for agreeing, voting and promoting. S2's log, in its own words:

- **`+sdown master`**: S2 itself got no valid reply from node1 for 5 seconds.
- **`+odown`**: enough Sentinels agree. `#quorum` gives how many said so against the quorum of 2.
- **`+new-epoch 1`**: a failover attempt opens a new **epoch**, a number every Sentinel agrees on. This is the first one.
- **`+vote-for-leader`**: who S2 voted for to run this failover, by Sentinel ID, with the epoch. Each Sentinel votes once per epoch.
- **`+switch-master`**: the result, the old address and the new one, by name.

These lines can come in a different order on your machines. Here S2 voted before it logged its own `+odown`: another Sentinel reached ODOWN first and asked for its vote, and a Sentinel gives its vote to the first one that asks in a new epoch. On another run, the vote can come before S2's own `+sdown`. Which Sentinel led the failover is yours to find out. The ID it voted for is either S2's own, or one of the others:

```console runnable node=2
$ redis-cli -p 26379 SENTINEL MYID
"a46f2b9860e4a206f18213469d646f1f9d06ae73"

$ redis-cli -p 26379 SENTINEL SENTINELS mymaster | paste - - | awk '$1 == "name" { id = $2 } $1 == "ip" { print id, $2 }'
560de6bc6570775aeab816276eba35278fc3d045 node3
56a66d142d3cbee56cf479a51689fffbc34bfec2 node1
```

In the run shown here, S2 voted for `560de6bc…`, and the list says that ID is the Sentinel on node3: S3 led this failover. Any Sentinel can lead, including S1 on node1: its Redis server died, but the Sentinel was still running and still voted.

## Every Sentinel agrees: the epoch

A Sentinel answers other machines, so you can ask all three from one terminal. On **node3**, ask each for the primary and for the **configuration epoch** of `mymaster`:

```console runnable node=3
$ for n in node1 node2 node3; do echo "$n says $(redis-cli -h $n -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | head -1), config-epoch $(redis-cli -h $n -p 26379 SENTINEL MASTER mymaster | awk 'p { print; exit } $0 == "config-epoch" { p = 1 }')"; done
node1 says node2, config-epoch 1
node2 says node2, config-epoch 1
node3 says node2, config-epoch 1
```

The configuration epoch is the version of the configuration for `mymaster`. Before the failover it was 0. The leader won epoch 1, promoted node2, and announced "the primary is node2, as of epoch 1" in its hello messages. Every Sentinel that hears a configuration with a higher epoch than its own takes it, and that is how the result reached all three, S1 included. The documentation calls this **configuration propagation**: the Sentinel with the highest epoch wins.

## The old primary comes back

Start node1's server again, with the course's own start command: as the user `redis`, from its configuration file. On **node1**:

```console runnable node=1
$ sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid
```

Its configuration file has no `replicaof` line, so it starts as a **primary**, with whatever its last snapshot held. For a moment there are two primaries, and a client that still has node1's address could write to the wrong one. Sentinel sees node1 report itself as a primary while its configuration says node1 is a replica of node2. It waits a few seconds, to be sure the report isn't stale, and then sends it `REPLICAOF`. Wait for that, and for the link to come up:

```console runnable node=1
$ s=$(date +%s); i=0; until [ "$(redis-cli ROLE 2> /dev/null | sed -n 4p)" = connected ] || [ $i -ge 400 ]; do sleep 0.1; i=$((i+1)); done; echo "a replica after $(( $(date +%s) - s )) s"; redis-cli ROLE
a replica after 16 s
1) "slave"
2) "node2"
3) (integer) 6379
4) "connected"
5) (integer) 3546

$ grep '^replicaof' /etc/redis/redis.conf
replicaof node2 6379
```

Most of those 16 seconds is Sentinel waiting before it reconfigures a server that has come back. node1 follows node2, by name, because the Sentinels announce names. One of them sent `REPLICAOF node2 6379` and `CONFIG REWRITE`, so the `replicaof` line is in the file and node1 stays a replica if it restarts again. The data it loaded from its snapshot was thrown away in a full sync from node2.

## Putting the machines back

Stop each Sentinel with `rlab stop`, make each server a primary again, and save that. On **node1**:

```console runnable node=1
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node2**:

```console runnable node=2
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node3**:

```console runnable node=3
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG REWRITE
OK
```

## Practice

```quiz
id: tm-why-three
question: "Three machines each run a Redis server and a Sentinel, with a quorum of 2. The primary's machine loses power. Can the other two fail over?"
options:
  - "No: the quorum counts the Sentinel that went down with the primary"
  - text: "Yes: two Sentinels see the primary down, which meets the quorum, and two of three are a majority, so they can elect a leader"
    correct: true
  - "Only if the quorum is 1"
  - "Only if the replicas vote too"
explain: The quorum decides that the primary is down; the majority of all Sentinels authorizes the failover. Two of three meets both.
```

```quiz
id: tm-announce-everywhere
question: "Why does node1, which starts as the primary, also get replica-announce-ip node1?"
options:
  - "A primary sends its announced name to every client"
  - text: "After a failover it becomes a replica, and Sentinel learns replicas' addresses from the primary's INFO. Without it, node1 would show up as an IP address, mixing addresses with names"
    correct: true
  - "Sentinel refuses to monitor a primary without it"
  - "It sets the name the primary's own Sentinel announces"
explain: The documentation's advice is names everywhere, with replica-announce-ip on every server and sentinel announce-ip on every Sentinel.
```

```quiz
id: tm-resolve-announce
question: "What is the difference between resolve-hostnames and announce-hostnames?"
options:
  - "They are two names for the same setting"
  - text: "resolve-hostnames lets Sentinel accept names as input; announce-hostnames makes it use names in its replies, its file and the REPLICAOF it sends"
    correct: true
  - "resolve-hostnames is for replicas, announce-hostnames for Sentinels"
  - "announce-hostnames makes Sentinel resolve names faster"
explain: With resolve-hostnames alone, Sentinel accepts node1 but still refers to it by IP address when it announces it.
```

```quiz
id: tm-order
question: "In a sentinel.conf, why does sentinel resolve-hostnames yes come before sentinel monitor mymaster node1 6379 2?"
options:
  - text: "The monitor line names the primary by host name, which Sentinel only accepts once resolve-hostnames is on"
    correct: true
  - "Sentinel reads its file from the bottom up"
  - "The order doesn't matter in a Sentinel file"
  - "announce-ip must come last"
explain: Sentinel applies the lines in order. Without resolve-hostnames, it can't use the name, and it refuses to start.
```

```quiz
id: tm-leader
question: "node1's Redis server crashed, but S1, the Sentinel on node1, is still running. Can S1 lead the failover?"
options:
  - "No: a Sentinel on the failed primary's machine is excluded"
  - text: "Yes: any Sentinel that reaches the majority of votes can lead, whatever machine it runs on"
    correct: true
  - "Only if it has the lowest Sentinel ID"
  - "Only if the quorum is 1"
explain: The leader is whichever Sentinel collects a majority of votes for the epoch. A Sentinel beside a dead server is as good as any.
```

```quiz
id: tm-epoch
question: "After the failover, all three Sentinels report config-epoch 1. What does that number mean?"
options:
  - "The number of replicas that were promoted"
  - text: "The version of the configuration for mymaster: the failover that promoted node2 won epoch 1, and every Sentinel took the configuration with the highest epoch it heard"
    correct: true
  - "How many seconds the failover took"
  - "The number of Sentinels that voted"
explain: A Sentinel that hears a configuration with a higher epoch than its own replaces its own with it. That is how S1 learned the new primary too.
```

```quiz
id: tm-returning
question: "The crashed primary restarts from its configuration file, which has no replicaof line. What happens?"
options:
  - "It refuses to start until a Sentinel lets it"
  - "It stays a second primary until someone runs REPLICAOF by hand"
  - text: "It starts as a primary with its old snapshot, and after a few seconds a Sentinel sends it REPLICAOF and CONFIG REWRITE; its data is replaced by the new primary's"
    correct: true
  - "The new primary steps down and node1 takes over again"
explain: Sentinel waits a little to be sure the report isn't stale, then reconfigures it. Until then, a client that writes to it is writing to a server about to be wiped.
```

```quiz
id: tm-rewrite
question: "Why does each server run CONFIG REWRITE after rlab expose and CONFIG SET replica-announce-ip?"
options:
  - "Sentinel only reads settings from the file"
  - text: "So a restarted server keeps answering other machines and announcing its name; CONFIG SET alone is lost at a restart"
    correct: true
  - "CONFIG SET needs a rewrite before it applies"
  - "So that the replicas copy the settings"
explain: In this lesson node1 restarts after its crash. Without the rewrite, it would come back answering only on 127.0.0.1, out of reach of the other Sentinels.
```

```task
id: tm-node1
title: node1, ready for the others
node: 1
goal: |
  On node1, make the server on 6379 answer the other machines and announce itself as `node1`, and keep both over a restart. Then start a Sentinel on port 26379, with its files in /var/lib/rlab/26379, that monitors node1's server by name as `mymaster` with a quorum of 2, accepts and announces host names, and announces itself as `node1`.
setup: |
  [ "$(redis-cli PING 2> /dev/null)" = PONG ] || sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid
  i=0; until [ "$(redis-cli PING 2> /dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET bind "127.0.0.1 -::1" > /dev/null
  redis-cli CONFIG SET protected-mode yes > /dev/null
  redis-cli CONFIG SET replica-announce-ip "" > /dev/null
  redis-cli CONFIG SET replica-priority 100 > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
hints:
  - "`rlab expose`, `CONFIG SET replica-announce-ip node1`, then `CONFIG REWRITE`."
  - "The Sentinel's file: port, dir, daemonize, pidfile, logfile, then `sentinel resolve-hostnames yes`, `sentinel announce-hostnames yes`, `sentinel announce-ip node1`, and `sentinel monitor mymaster node1 6379 2` after them."
checks:
  - name: node2 reaches node1's server
    node: 2
    run: redis-cli -t 2 -h node1 PING
    expect: PONG
  - name: the server announces node1, also after a restart
    run: 'redis-cli CONFIG GET replica-announce-ip | tail -1; grep -E "^(protected-mode|replica-announce-ip) " /etc/redis/redis.conf | LC_ALL=C sort'
    expect: |
      node1
      protected-mode no
      replica-announce-ip "node1"
  - name: the Sentinel watches node1 as mymaster with a quorum of 2
    run: redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | grep -E '^(ip|port|quorum)\s'
    expect: |
      ip	node1
      port	6379
      quorum	2
    within: 5
  - name: it accepts and announces names, as node1
    run: 'for k in resolve-hostnames announce-hostnames announce-ip; do redis-cli -p 26379 SENTINEL CONFIG GET $k | tail -1; done'
    expect: |
      yes
      yes
      node1
  - name: its PID file is where rlab stop looks
    run: 'p=$(cat /var/lib/rlab/26379/pid) && [ -n "$p" ] && [ "$p" = "$(redis-cli -p 26379 INFO server | tr -d "\r" | awk -F: "/^process_id:/ { print \$2 }")" ] && echo same'
    expect: same
solution: |
  rlab expose
  redis-cli CONFIG SET replica-announce-ip node1
  redis-cli CONFIG REWRITE
  mkdir -p /var/lib/rlab/26379
  printf '%s\n' 'port 26379' 'dir /var/lib/rlab/26379' 'daemonize yes' 'pidfile /var/lib/rlab/26379/pid' 'logfile /var/lib/rlab/26379/log' 'sentinel resolve-hostnames yes' 'sentinel announce-hostnames yes' 'sentinel announce-ip node1' 'sentinel monitor mymaster node1 6379 2' 'sentinel down-after-milliseconds mymaster 5000' 'sentinel failover-timeout mymaster 10000' > /var/lib/rlab/26379/sentinel.conf
  redis-sentinel /var/lib/rlab/26379/sentinel.conf
```

```task
id: tm-node2
title: node2 joins
node: 2
goal: |
  Do the previous task first. On node2, make the server on 6379 answer the other machines, announce itself as `node2`, and replicate node1's server by name, all kept over a restart. Then start a Sentinel on node2 like node1's, with its files in /var/lib/rlab/26379, announcing itself as `node2`.
setup: |
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET bind "127.0.0.1 -::1" > /dev/null
  redis-cli CONFIG SET protected-mode yes > /dev/null
  redis-cli CONFIG SET replica-announce-ip "" > /dev/null
  redis-cli CONFIG SET replica-priority 100 > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
hints:
  - "`rlab expose`, `CONFIG SET replica-announce-ip node2`, `REPLICAOF node1 6379`, `CONFIG REWRITE`."
  - "The Sentinel's file is node1's with `sentinel announce-ip node2`. The monitor line still names node1."
checks:
  - name: node1 lists node2 as an online replica, by name
    node: 1
    run: redis-cli INFO replication | tr -d '\r' | grep -o 'ip=node2,port=6379,state=online'
    expect: ip=node2,port=6379,state=online
    within: 20
  - name: the replica settings are in node2's file
    run: grep -E '^(replica-announce-ip|replicaof) ' /etc/redis/redis.conf | LC_ALL=C sort
    expect: |
      replica-announce-ip "node2"
      replicaof node1 6379
  - name: node3 reaches node2's server
    node: 3
    run: redis-cli -t 2 -h node2 PING
    expect: PONG
  - name: node1's Sentinel knows node2's Sentinel by name
    node: 1
    run: redis-cli -p 26379 SENTINEL SENTINELS mymaster | paste - - | awk '$1 == "ip" { print $2 }' | grep -x node2
    expect: node2
    within: 15
solution: |
  rlab expose
  redis-cli CONFIG SET replica-announce-ip node2
  redis-cli REPLICAOF node1 6379
  redis-cli CONFIG REWRITE
  mkdir -p /var/lib/rlab/26379
  printf '%s\n' 'port 26379' 'dir /var/lib/rlab/26379' 'daemonize yes' 'pidfile /var/lib/rlab/26379/pid' 'logfile /var/lib/rlab/26379/log' 'sentinel resolve-hostnames yes' 'sentinel announce-hostnames yes' 'sentinel announce-ip node2' 'sentinel monitor mymaster node1 6379 2' 'sentinel down-after-milliseconds mymaster 5000' 'sentinel failover-timeout mymaster 10000' > /var/lib/rlab/26379/sentinel.conf
  redis-sentinel /var/lib/rlab/26379/sentinel.conf
```

```task
id: tm-node3
title: node3, configured at runtime
node: 3
goal: |
  Do the previous two tasks first. On node3, set up the server as you did on node2, announcing `node3`. Then start a Sentinel on 26379, with its files in /var/lib/rlab/26379, from a file with only the port, dir, daemonize, pidfile and logfile lines. Give it everything else at runtime: accept and announce names, announce `node3`, and monitor node1's server as `mymaster` with a quorum of 2. When you're done, all three Sentinels can authorize a failover.
setup: |
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET bind "127.0.0.1 -::1" > /dev/null
  redis-cli CONFIG SET protected-mode yes > /dev/null
  redis-cli CONFIG SET replica-announce-ip "" > /dev/null
  redis-cli CONFIG SET replica-priority 100 > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
hints:
  - "`SENTINEL CONFIG SET resolve-hostnames yes`, the same for `announce-hostnames` and `announce-ip`."
  - "Then `SENTINEL MONITOR mymaster node1 6379 2`, and `SENTINEL SET mymaster down-after-milliseconds 5000 failover-timeout 10000` to match the others."
checks:
  - name: node1 lists node3 as an online replica, by name
    node: 1
    run: redis-cli INFO replication | tr -d '\r' | grep -o 'ip=node3,port=6379,state=online'
    expect: ip=node3,port=6379,state=online
    within: 20
  - name: the Sentinel wrote the runtime settings to its file
    run: grep -E '^sentinel (announce-ip|monitor) ' /var/lib/rlab/26379/sentinel.conf | LC_ALL=C sort
    expect: |
      sentinel announce-ip "node3"
      sentinel monitor mymaster node1 6379 2
  - name: three Sentinels can authorize a failover
    run: redis-cli -p 26379 SENTINEL CKQUORUM mymaster
    expect: OK 3 usable Sentinels. Quorum and failover authorization can be reached
    within: 20
solution: |
  rlab expose
  redis-cli CONFIG SET replica-announce-ip node3
  redis-cli REPLICAOF node1 6379
  redis-cli CONFIG REWRITE
  mkdir -p /var/lib/rlab/26379
  printf '%s\n' 'port 26379' 'dir /var/lib/rlab/26379' 'daemonize yes' 'pidfile /var/lib/rlab/26379/pid' 'logfile /var/lib/rlab/26379/log' > /var/lib/rlab/26379/sentinel.conf
  redis-sentinel /var/lib/rlab/26379/sentinel.conf
  i=0; until [ "$(redis-cli -p 26379 PING 2> /dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 26379 SENTINEL CONFIG SET resolve-hostnames yes
  redis-cli -p 26379 SENTINEL CONFIG SET announce-hostnames yes
  redis-cli -p 26379 SENTINEL CONFIG SET announce-ip node3
  redis-cli -p 26379 SENTINEL MONITOR mymaster node1 6379 2
  redis-cli -p 26379 SENTINEL SET mymaster down-after-milliseconds 5000 failover-timeout 10000
```

```task
id: tm-crash
title: Crash node1 and bring it back
node: 1
goal: |
  Do the previous three tasks first. Crash node1's Redis server, wait until the Sentinels have moved the primary to another machine, then start node1's server again so that it comes back as a replica of the new primary.
hints:
  - "`redis-cli DEBUG SEGFAULT` crashes it."
  - "Wait until a Sentinel stops naming node1, for example `redis-cli -h node2 -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster`."
  - "Start it the way the lesson did: `sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid`."
checks:
  - name: all three Sentinels name the same new primary
    node: 3
    run: 'for n in node1 node2 node3; do redis-cli -t 2 -h $n -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | head -1; done | sort -u'
    match: node[23]
    within: 30
  - name: node1's server is a replica again, in sync
    run: redis-cli ROLE | sed -n '1p;4p'
    expect: |
      slave
      connected
    within: 40
solution: |
  redis-cli DEBUG SEGFAULT
  i=0; until [ "$(redis-cli -h node2 -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | head -1)" != node1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
  sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid
```
