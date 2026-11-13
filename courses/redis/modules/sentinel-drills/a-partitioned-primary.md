---
id: a-partitioned-primary
title: Cutting off the primary
summary: "Cut the primary's machine off from the other two with blackhole routes, the failure that hurts Sentinel most. Watch the majority fail over while a client beside the old primary keeps writing to it, see those writes vanish when the network heals, then set min-replicas-to-write and watch a cut-off primary refuse writes after ten seconds."
minutes: 40
sandbox: { nodes: 3 }
objectives:
  - Cut one machine off from the others with blackhole routes, and tell its errors from theirs
  - Follow both sides of a partition, the majority that fails over and the minority that keeps the old primary
  - Explain why the old primary's writes are lost when the partition heals, with configuration epochs
  - Bound that loss with min-replicas-to-write and min-replicas-max-lag, and name its cost
sources:
  - title: "High availability with Redis Sentinel"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
---

## Where a partition leaves the primary

A crashed primary is the easy case: it's gone, and a failover replaces it. A **network partition** is harder. The primary is still running, but it can't reach the other machines and they can't reach it.

The documentation's three-box example shows what goes wrong. A partition cuts off M1, the primary, with its Sentinel S1 and a client C1 on the same side. S2 and S3 are a majority, so they fail over and promote R2. But C1 can still reach M1, and M1 still accepts its writes. When the partition heals, M1 is turned into a replica of R2, and everything C1 wrote to it in the meantime is gone.

This lesson does exactly that on the three machines. Then it bounds the loss.

## The three machines again

The same set as the last lesson: a server and a Sentinel on each machine, everything known by name. This time node2 gets a priority of 10 and node3 a priority of 20, so you know which machine wins each of the two failovers ahead. The Sentinel's file is written by one `printf`, with the same lines as before. On **node1**:

```console runnable node=1
$ rlab expose
6379 answers as node1

$ redis-cli CONFIG SET replica-announce-ip node1
OK

$ redis-cli CONFIG REWRITE
OK

$ mkdir -p /var/lib/rlab/26379 && printf '%s\n' 'port 26379' 'dir /var/lib/rlab/26379' 'daemonize yes' 'pidfile /var/lib/rlab/26379/pid' 'logfile /var/lib/rlab/26379/log' 'sentinel resolve-hostnames yes' 'sentinel announce-hostnames yes' "sentinel announce-ip $(hostname)" 'sentinel monitor mymaster node1 6379 2' 'sentinel down-after-milliseconds mymaster 5000' 'sentinel failover-timeout mymaster 10000' > /var/lib/rlab/26379/sentinel.conf && redis-sentinel /var/lib/rlab/26379/sentinel.conf
```

On **node2**:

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

$ mkdir -p /var/lib/rlab/26379 && printf '%s\n' 'port 26379' 'dir /var/lib/rlab/26379' 'daemonize yes' 'pidfile /var/lib/rlab/26379/pid' 'logfile /var/lib/rlab/26379/log' 'sentinel resolve-hostnames yes' 'sentinel announce-hostnames yes' "sentinel announce-ip $(hostname)" 'sentinel monitor mymaster node1 6379 2' 'sentinel down-after-milliseconds mymaster 5000' 'sentinel failover-timeout mymaster 10000' > /var/lib/rlab/26379/sentinel.conf && redis-sentinel /var/lib/rlab/26379/sentinel.conf
```

On **node3**, and wait until its Sentinel knows everything:

```console runnable node=3
$ rlab expose
6379 answers as node3

$ redis-cli CONFIG SET replica-announce-ip node3
OK

$ redis-cli CONFIG SET replica-priority 20
OK

$ redis-cli REPLICAOF node1 6379
OK

$ redis-cli CONFIG REWRITE
OK

$ mkdir -p /var/lib/rlab/26379 && printf '%s\n' 'port 26379' 'dir /var/lib/rlab/26379' 'daemonize yes' 'pidfile /var/lib/rlab/26379/pid' 'logfile /var/lib/rlab/26379/log' 'sentinel resolve-hostnames yes' 'sentinel announce-hostnames yes' "sentinel announce-ip $(hostname)" 'sentinel monitor mymaster node1 6379 2' 'sentinel down-after-milliseconds mymaster 5000' 'sentinel failover-timeout mymaster 10000' > /var/lib/rlab/26379/sentinel.conf && redis-sentinel /var/lib/rlab/26379/sentinel.conf

$ i=0; until [ "$(redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | awk '$1 == "num-slaves" || $1 == "num-other-sentinels" { printf "%s", $2 }')" = 22 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL CKQUORUM mymaster
OK 3 usable Sentinels. Quorum and failover authorization can be reached
```

## Cut node1 off

A **blackhole route** tells the kernel to drop every packet for an address. `ip route add blackhole 192.0.2.3` means nothing this machine sends to 192.0.2.3 leaves it. Routes belong to the machine's own network, and changing them needs root.

A route takes an address, not a name. On **node1**, look up the other two machines' addresses into two shell variables: `getent ahostsv4` resolves a name the way every program on the machine does, and `awk` keeps the first address. Then add a blackhole route for each, with one `sudo`:

```console runnable node=1
$ n2=$(getent ahostsv4 node2 | awk 'NR == 1 { print $1 }'); n3=$(getent ahostsv4 node3 | awk 'NR == 1 { print $1 }')

$ sudo sh -c "ip route add blackhole $n2 && ip route add blackhole $n3"

$ ip route show type blackhole | wc -l
2

$ redis-cli -h node2 PING
Could not connect to Redis at node2:6379: Invalid argument

$ redis-cli SET order:1001 paid
OK
```

`ip route show type blackhole` lists one line per blackhole route, with its address: two. From node1, a connection to node2 fails at once: the kernel refuses to send the first packet, and `connect` returns "Invalid argument". node1's own server still takes the write: the client is on node1, next to it. On **node2**, the other side looks different:

```console runnable node=2
$ redis-cli -t 2 -h node1 PING
Could not connect to Redis at node1:6379: Connection timed out
```

node2's packets do reach node1, but node1's answers go into the blackhole. node2 sees what it would see if node1 had lost its power: nothing comes back, and the connection times out. `-t 2` makes `redis-cli` give up after 2 seconds instead of waiting for the kernel's own timeout, which is minutes.

Connections that were open before the cut, such as the replicas' links to node1 and the Sentinels' links, go quiet as well. TCP needs answers: once node2's first packets go unacknowledged, it stops sending new data on that connection and only retries the old packets. So although the routes are only on node1, the Sentinels on node2 and node3 see the same silence in both directions.

## Two primaries

On **node2**, wait for the failover, then read what S2 logged:

```console runnable node=2
$ s=$(date +%s); i=0; until [ "$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | head -1)" = node2 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; echo "node2 is the primary after $(( $(date +%s) - s )) s"
node2 is the primary after 3 s

$ grep -E '\+(sdown|odown|new-epoch|vote-for-leader|switch-master)' /var/lib/rlab/26379/log | grep -v '+sdown slave' | cut -d ' ' -f 5,7-
22:34:31.936 +sdown sentinel 6cf5c03a0d2bc2322dbdfefb036438804004bedb node1 26379 @ mymaster node1 6379
22:34:32.246 +sdown master mymaster node1 6379
22:34:32.821 +new-epoch 1
22:34:32.827 +vote-for-leader 6e0127d595124d4b121092bcc70fafe7f735eb2b 1
22:34:33.168 +switch-master mymaster node1 6379 node2 6379

$ redis-cli SET order:1002 paid
OK

$ redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | grep -E '^(ip|config-epoch)\s'
ip	node2
config-epoch	1
```

The timer started a few seconds after the cut, so it shows less than the failover took. The log has the full timeline: node1 went silent five seconds before the first `+sdown`, and the switch came a second or so after it. S2 saw both node1's server and S1 go down: `+sdown master` and `+sdown sentinel`. S2 and S3 are two of three Sentinels, so they could agree, vote and promote node2, in epoch 1. In this run, S3 asked for S2's vote before S2 had counted its own `+odown`, so S2's log has no `+odown` line; the leader's has. node2 takes writes now.

Back on **node1**, nothing has changed:

```console runnable node=1
$ redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | grep -E '^(ip|flags|config-epoch)\s'
ip	node1
flags	master
config-epoch	0

$ redis-cli -p 26379 SENTINEL SENTINELS mymaster | paste - - | awk '$1 == "ip" || $1 == "flags"'
ip	node3
flags	s_down,sentinel
ip	node2
flags	s_down,sentinel

$ redis-cli ROLE | head -1
master

$ redis-cli SET order:1003 paid
OK
```

S1 reaches node1's server over the loopback, so to S1 the primary is fine: no `s_down`, and nothing to fail over. It has lost the other two Sentinels, which it flags `s_down`, and its configuration is still epoch 0 with node1 as the primary. Even if it saw the primary down, one Sentinel of three isn't a majority, so it could never fail over on its own.

That is a **split brain**: two primaries, each taking writes. `order:1001` and `order:1003` are on node1 only, `order:1002` on node2 only, and every client got `OK`.

## The partition heals

On **node1**, delete the blackhole routes. `ip route flush type blackhole` removes every route of that type at once:

```console runnable node=1
$ sudo ip route flush type blackhole

$ s=$(date +%s); i=0; until [ "$(redis-cli ROLE | sed -n 4p)" = connected ] || [ $i -ge 400 ]; do sleep 0.1; i=$((i+1)); done; echo "node1 is a replica after $(( $(date +%s) - s )) s"; redis-cli ROLE | head -3
node1 is a replica after 15 s
slave
node2
6379

$ redis-cli GET order:1001
(nil)

$ redis-cli GET order:1003
(nil)

$ redis-cli GET order:1002
"paid"

$ grep -E 'new-epoch|config-update-from|switch-master' /var/lib/rlab/26379/log | cut -d ' ' -f 5,7-
22:34:33.707 +new-epoch 1
22:34:33.710 +config-update-from sentinel 6e0127d595124d4b121092bcc70fafe7f735eb2b node3 26379 @ mymaster node1 6379
22:34:33.710 +switch-master mymaster node1 6379 node2 6379
```

As soon as S1 could hear the others again, their hello messages carried a configuration for `mymaster` with epoch 1, newer than its own epoch 0. S1 took it: `+config-update-from` names the Sentinel it came from, S3 on node3 in this run, and `+switch-master` the change. node1's server was then turned into a replica of node2, and the full sync replaced its data with node2's: `order:1001` and `order:1003` are gone, and `order:1002` is there.

The documentation puts it in one sentence: Redis with Sentinel is an **eventually consistent** system where **the last failover wins**, and the data of an old primary is thrown away to replicate the current one. With asynchronous replication there's always a window for losing acknowledged writes. A partition makes that window as long as the partition lasts.

## Bounding the loss

A primary can refuse writes when it can't reach its replicas. Two settings, the ones the documentation suggests for this layout:

- **`min-replicas-to-write 1`**: accept writes only while at least one replica is "good".
- **`min-replicas-max-lag 10`**: a replica is good if it acknowledged within the last 10 seconds. Replicas send an acknowledgment every second.

Any server can be the primary after a failover, so set them on all three, and save them. On **node1**:

```console runnable node=1
$ redis-cli CONFIG SET min-replicas-to-write 1
OK

$ redis-cli CONFIG SET min-replicas-max-lag 10
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node2**:

```console runnable node=2
$ redis-cli CONFIG SET min-replicas-to-write 1
OK

$ redis-cli CONFIG SET min-replicas-max-lag 10
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node3**:

```console runnable node=3
$ redis-cli CONFIG SET min-replicas-to-write 1
OK

$ redis-cli CONFIG SET min-replicas-max-lag 10
OK

$ redis-cli CONFIG REWRITE
OK
```

node2 is the primary now, so cut node2 off this time. On **node2**, add the routes, then write twice a second until the server refuses:

```console runnable node=2
$ n1=$(getent ahostsv4 node1 | awk 'NR == 1 { print $1 }'); n3=$(getent ahostsv4 node3 | awk 'NR == 1 { print $1 }'); sudo sh -c "ip route add blackhole $n1 && ip route add blackhole $n3"

$ s=$(date +%s); n=0; while [ "$(redis-cli SET bounded:$n paid 2>&1)" = OK ] && [ $n -lt 100 ]; do n=$((n+1)); sleep 0.5; done; echo "$n writes accepted in $(( $(date +%s) - s )) s"
23 writes accepted in 11 s

$ redis-cli SET bounded:last paid
(error) NOREPLICAS Not enough good replicas to write.

$ redis-cli INFO replication | grep -E '^(role|min_slaves_good_slaves|slave[0-9])'
role:master
min_slaves_good_slaves:0
slave0:ip=node3,port=6379,state=online,offset=2984,lag=11,io-thread=0
slave1:ip=node1,port=6379,state=online,offset=2984,lag=11,io-thread=0
```

For the first seconds, node2 took every write, two a second: its replicas' last acknowledgments were still recent. Once the newest was more than 10 seconds old, it had no good replica left, and every write fails with `NOREPLICAS`. `lag=11` is the age of each replica's last acknowledgment, in seconds, and `min_slaves_good_slaves` counts the replicas that still qualify: none. Both replicas are still listed as `online`, because node2 hasn't dropped their connections. Their acknowledgments just stopped coming. Meanwhile, on the other side, S1 and S3 failed over to node3, the next lowest priority. On **node3**:

```console runnable node=3
$ i=0; until [ "$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | head -1)" = node3 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "node3"
2) "6379"

$ redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | grep -E '^config-epoch\s'
config-epoch	2
```

Epoch 2: the second failover. Heal node2's side, and count what's left of its writes. On **node2**:

```console runnable node=2
$ sudo ip route flush type blackhole

$ i=0; until [ "$(redis-cli ROLE | sed -n 4p)" = connected ] || [ $i -ge 400 ]; do sleep 0.1; i=$((i+1)); done; redis-cli ROLE | head -3
slave
node3
6379

$ redis-cli --scan --pattern 'bounded:*' | wc -l
0
```

All of them are gone again: the replicas never received any. The difference is how many. Without the setting, node2 would have taken writes for as long as the partition lasted, minutes or hours. With it, the loss stopped after about 10 seconds, and a client got an error it could act on instead of an `OK` that meant nothing.

The setting bounds the loss; it doesn't prevent it. And it has a price, which the documentation calls "no free lunch": if both replicas really are down, the primary stops accepting writes too, although it's healthy. With `min-replicas-to-write 1` and two replicas, one replica can fail without the primary noticing.

## Putting the machines back

On each machine: stop the Sentinel, make the server a primary, turn the setting off, since a primary with no replica would refuse every write, and save. On **node1**:

```console runnable node=1
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG SET min-replicas-to-write 0
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node2**:

```console runnable node=2
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG SET min-replicas-to-write 0
OK

$ redis-cli CONFIG REWRITE
OK
```

On **node3**:

```console runnable node=3
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG SET min-replicas-to-write 0
OK

$ redis-cli CONFIG REWRITE
OK
```

## Practice

```quiz
id: pp-errors
question: "node1 has blackhole routes for node2 and node3. What does redis-cli report on each side?"
options:
  - "Connection refused on both sides"
  - text: "On node1, an immediate Invalid argument, since the kernel won't send the packet; on node2, a timeout, since node1's answers never come back"
    correct: true
  - "Invalid argument on both sides"
  - "node2 still reaches node1, because the routes are only on node1"
explain: The route drops what node1 sends, including its replies to node2. From node2, node1 looks like a machine that lost its power.
```

```quiz
id: pp-minority-sentinel
question: "During the partition, what does S1, the Sentinel on the cut-off node1, report for mymaster?"
options:
  - "It flags the primary s_down and waits for votes"
  - text: "node1 is still the primary, at epoch 0: it reaches node1's server over the loopback, and it flags the other two Sentinels s_down"
    correct: true
  - "node2, because it hears the others' hello messages"
  - "Nothing, since a Sentinel cut off from the others stops answering"
explain: S1's view of the primary is fine. It couldn't fail over anyway, alone it isn't a majority, but it has no reason to try.
```

```quiz
id: pp-split-brain
question: "A client beside node1 wrote order:1001 during the partition and got OK. What happens to it when the partition heals?"
options:
  - "It is copied to node2, the new primary"
  - "Sentinel merges both primaries' keys"
  - text: "It is lost: node1 becomes a replica of node2, and the full sync replaces node1's data with node2's"
    correct: true
  - "It stays on node1, and node1 stays a primary"
explain: The last failover wins. Every write the old primary took after the cut is thrown away.
```

```quiz
id: pp-heal-epoch
question: "How does S1 learn that the primary changed, once the network heals?"
options:
  - "An operator runs SENTINEL RESET on it"
  - text: "The others' hello messages carry mymaster's configuration at epoch 1, newer than its epoch 0, and it takes it: +config-update-from, then +switch-master"
    correct: true
  - "It runs a failover of its own and finds the same result"
  - "node2's server tells it with REPLICAOF"
explain: 'Configuration propagation needs no vote: a Sentinel always takes the configuration with the higher epoch.'
```

```quiz
id: pp-min-replicas
question: "A primary has min-replicas-to-write 1 and min-replicas-max-lag 10, and a partition cuts it off from both replicas. What do its clients see?"
options:
  - "Every write fails at once"
  - text: "Writes keep succeeding until the last replica acknowledgment is more than 10 seconds old, then fail with NOREPLICAS"
    correct: true
  - "Writes succeed until Sentinel promotes another server"
  - "Writes block until a replica comes back"
explain: Replicas acknowledge every second. The primary counts a replica as good while its last acknowledgment is at most max-lag seconds old.
```

```quiz
id: pp-bounded
question: "With min-replicas-to-write 1, are the cut-off primary's writes safe?"
options:
  - "Yes: it refuses every write it can't replicate"
  - text: "No: the writes it took before it started refusing, up to max-lag seconds of them, are still lost when it becomes a replica"
    correct: true
  - "Yes, if the replicas are on the same machine"
  - "No: min-replicas-to-write only applies to replicas"
explain: The setting bounds the loss to about max-lag seconds of writes, instead of the whole length of the partition.
```

```quiz
id: pp-no-free-lunch
question: "What is the cost of min-replicas-to-write 1 on a primary with two replicas?"
options:
  - "Every write waits for a replica's acknowledgment"
  - "Reads become slower"
  - text: "If both replicas are down, the primary refuses writes although it is healthy"
    correct: true
  - "The primary can't be failed over"
explain: Writes stay asynchronous; the primary only checks how recent its replicas' acknowledgments are. The documentation calls the trade-off "no free lunch".
```

```quiz
id: pp-every-server
question: "Why set min-replicas-to-write on the replicas too, not only on the primary?"
options:
  - "Replicas refuse to sync from a primary that has it set"
  - text: "After a failover a replica is the primary, and it needs the same protection"
    correct: true
  - "Replicas use it to decide when to disconnect"
  - "Sentinel copies it from the replicas"
explain: In this lesson the second partition cut off node2, which had started as a replica.
```

```task
id: pp-cut
title: Cut node1 off from node3 only
node: 1
goal: |
  On node1, drop every packet node1 sends to node3, and only those, so that node3 can no longer reach node1's server while node2 still can. node1's server already answers the other machines.
setup: |
  sudo ip route flush type blackhole
  rlab expose > /dev/null
hints:
  - "`getent ahostsv4 node3` gives node3's address."
  - "`sudo ip route add blackhole <address>`"
checks:
  - name: node1 has one blackhole route, for node3
    run: '[ "$(ip route show type blackhole | awk "{ print \$2 }")" = "$(getent ahostsv4 node3 | awk "NR == 1 { print \$1 }")" ] && echo node3'
    expect: node3
  - name: node3 can't reach node1's server
    node: 3
    run: redis-cli -t 1 -h node1 PING 2>&1
    expect: "Could not connect to Redis at node1:6379: Connection timed out"
  - name: node2 still can
    node: 2
    run: redis-cli -t 1 -h node1 PING
    expect: PONG
solution: |
  sudo ip route add blackhole $(getent ahostsv4 node3 | awk 'NR == 1 { print $1 }')
```

```task
id: pp-bound
title: No writes without a replica
node: 1
goal: |
  On node1, make the server refuse writes whenever it has no replica that acknowledged within the last 5 seconds, and keep that over a restart. node1 has no replicas now, so a write should fail right away.
setup: |
  sudo ip route flush type blackhole
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG SET min-replicas-max-lag 10 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
hints:
  - "Two settings: `min-replicas-to-write` and `min-replicas-max-lag`."
  - "`CONFIG REWRITE` keeps them over a restart."
checks:
  - name: a write is refused
    run: redis-cli SET pp:probe 1 2>&1
    expect: "NOREPLICAS Not enough good replicas to write."
  - name: the settings are 1 replica and 5 seconds
    run: 'redis-cli CONFIG GET min-replicas-to-write | tail -1; redis-cli CONFIG GET min-replicas-max-lag | tail -1'
    expect: |
      1
      5
  - name: they are in the configuration file
    run: grep -E '^min-replicas-(to-write|max-lag) ' /etc/redis/redis.conf | LC_ALL=C sort
    expect: |
      min-replicas-max-lag 5
      min-replicas-to-write 1
solution: |
  redis-cli CONFIG SET min-replicas-to-write 1
  redis-cli CONFIG SET min-replicas-max-lag 5
  redis-cli CONFIG REWRITE
```
