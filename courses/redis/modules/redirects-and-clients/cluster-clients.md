---
id: cluster-clients
title: Cluster clients
summary: "A cluster client keeps its own copy of the slot table, so it sends each command to the right primary the first time. Read from replicas with READONLY and READWRITE, then use node-redis's cluster client: discover the cluster from a few root nodes, see a multi-key command split across primaries and DBSIZE summed over them, spread reads onto replicas, and watch the client follow a slot that moves while it runs."
minutes: 45
objectives:
  - 'Explain what a cluster client does: discovery, the slot table, and its answers to MOVED, ASK and TRYAGAIN'
  - Read from a replica with READONLY, and say what READWRITE and the redirects that remain mean
  - Connect to a cluster with node-redis's createCluster, and run single-key, multi-key and all-node commands through it
  - Spread reads onto replicas with useReplicas, and see the client follow a slot that moved
sources:
  - title: "Redis cluster specification: client redirection, scaling reads using replica nodes"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "READONLY"
    url: https://redis.io/docs/latest/commands/readonly/
  - title: "READWRITE"
    url: https://redis.io/docs/latest/commands/readwrite/
  - title: "Connect to a Redis cluster with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/connect/
---

## What a cluster client does

The last lesson followed redirects by hand. A cluster client does it in code, and does better, by keeping a table of which node serves which slot:

1. At startup it connects to one of a few nodes you give it, the root nodes, and asks for the table with `CLUSTER SLOTS` or `CLUSTER SHARDS`. Then it opens a connection to every primary.
2. For each command, it computes the key's slot, CRC16 modulo 16384 as in the [[hash-slots]] module, and sends the command to the primary the table names.
3. On `MOVED`, it reloads the table, since slots usually move many at a time, and sends the command again.
4. On `ASK`, it sends `ASKING` and the command to the node in the reply, and leaves its table alone.
5. On `TRYAGAIN`, it waits and retries, or returns the error to your code.

With a correct table, every command reaches the right node the first time, so a cluster costs no extra round trip.

## Reading from a replica

Start a cluster and write a key:

```console runnable
$ rlab stop

$ rlab cluster 3 1
cluster 7000-7005: 3 primaries, replicas for each: 1

$ redis-cli -c -p 7000 SET user:1 Tara
OK

$ r=$(redis-cli -p 7001 CLUSTER REPLICAS $(redis-cli -p 7001 CLUSTER MYID) | awk '{ print substr($2, 11, 4) }'); echo "7001's replica: $r"
7001's replica: 7003
```

`user:1` is in slot 10778, on 7001. Its replica holds a copy, but by default it doesn't serve it:

```console runnable
$ redis-cli -p $r GET user:1
(error) MOVED 10778 127.0.0.1:7001
```

A replica answers every key command with a `MOVED` to its primary, so that a client only gets possibly stale data when it asks for it. `READONLY` is that request. It changes the connection it's sent on, so pipe the commands through one redis-cli:

```console runnable
$ printf 'READONLY\nGET user:1\nGET user:3\nSET user:1 Ana\nREADWRITE\nGET user:1\n' | redis-cli -p $r
OK
"Tara"
(error) MOVED 2648 127.0.0.1:7000
(error) MOVED 10778 127.0.0.1:7001
OK
(error) MOVED 10778 127.0.0.1:7001
```

- After `READONLY`, the replica served `GET user:1`.
- `GET user:3` is in slot 2648, which its primary doesn't serve, so it still answered `MOVED`.
- `SET` is a write, and a replica never takes one: `MOVED` to the primary.
- `READWRITE` turned the connection back to normal, and the next `GET` was redirected again.

A read from a replica can be stale: replication is asynchronous, so a write acknowledged by the primary may not have reached the replica yet. The [[replication]] module showed the lag. Read from replicas only what can be a moment old. A connection in `READONLY` mode shows the flag `r` in `CLIENT INFO`:

```console runnable
$ printf 'READONLY\nCLIENT INFO\n' | redis-cli -p $r | tr ' ' '\n' | grep '^flags'
flags=r

$ redis-cli -p 7000 READONLY
OK
```

On a primary, `READONLY` is accepted and changes nothing. On a server that's not in a cluster, `READONLY`, `READWRITE` and `ASKING` are refused.

## node-redis's cluster client

node-redis ([[node-redis]]) has a cluster client, `createCluster`. Make a folder for this lesson's programs:

```console runnable
$ mkdir -p ~/app/cluster && cd ~/app/cluster && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > tsconfig.json
```

`rootNodes` lists the nodes to discover the cluster from. One is enough to work, but list several, so the client can start while one of them is down:

```console runnable
$ cat > connect.ts <<'EOF'
import { createCluster } from 'redis'

const cluster = createCluster({
  rootNodes: [
    { url: 'redis://127.0.0.1:7000' },
    { url: 'redis://127.0.0.1:7001' },
    { url: 'redis://127.0.0.1:7002' },
  ],
})
cluster.on('error', (err) => console.error('Redis error:', err.message))
await cluster.connect()

console.log('primaries', cluster.masters.map((node) => node.port))
console.log('slot 10778 is on', cluster.slots[10778].master.port)

for (let i = 1; i <= 6; i++) await cluster.set(`user:${i}`, `name ${i}`)
console.log('user:1', await cluster.get('user:1'))
console.log('mGet', await cluster.mGet(['user:1', 'user:3', 'user:4']))
console.log('dbSize', await cluster.dbSize())

const cart = await cluster.multi('{cart:7}')
  .set('{cart:7}:a', 'lamp')
  .incr('{cart:7}:count')
  .exec()
console.log('multi', cart)

await cluster.close()
EOF

$ redis-cli -p 7000 CONFIG RESETSTAT; redis-cli -p 7001 CONFIG RESETSTAT; redis-cli -p 7002 CONFIG RESETSTAT
OK
OK
OK

$ node connect.ts
primaries [ 7000, 7001, 7002 ]
slot 10778 is on 7001
user:1 name 1
mGet [ 'name 1', 'name 3', 'name 4' ]
dbSize 6
multi [ 'OK', 1 ]

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p INFO commandstats | tr -d '\r' | grep -E '^cmdstat_(set|get|mget|dbsize|cluster\|slots):' | cut -d , -f 1 | paste -sd ' ')"; done
7000 cmdstat_mget:calls=1 cmdstat_dbsize:calls=1 cmdstat_set:calls=1
7001 cmdstat_dbsize:calls=1 cmdstat_get:calls=1 cmdstat_set:calls=5 cmdstat_mget:calls=1
7002 cmdstat_mget:calls=1 cmdstat_set:calls=1 cmdstat_cluster|slots:calls=1 cmdstat_dbsize:calls=1

$ tsc -p . && echo types ok
types ok
```

- `cluster.masters` lists the primaries it found, and `cluster.slots` is its table, one entry per slot.
- Every `set` went straight to its slot's primary: the three counted seven between them, the six from the loop and the one in the transaction.
- `mGet` named keys in three slots on three primaries. A single `MGET` would get `CROSSSLOT`, so node-redis split it, one `MGET` per primary, and put the replies back in order.
- `dbSize` has no key, so node-redis sent `DBSIZE` to every primary and added the answers up. node-redis follows the request and response tips Redis publishes for each command, which say which commands go to every primary and how to combine the replies.
- `multi('{cart:7}')` takes a key to route the transaction by. Every key in it must share that slot.
- `cluster|slots` was counted once, on 7002: the client read the table from one of its three root nodes. node-redis reads it with `CLUSTER SLOTS`, not `SHARDS`.

## Reads on replicas

`useReplicas: true` makes node-redis send read-only commands to the replicas as well as the primary. It sends each replica `READONLY` once, when it connects. The table comes from `CLUSTER SLOTS`, which leaves out replicas that aren't ready, as the cluster bus lesson showed, so wait for all three first:

```console runnable
$ for i in $(seq 75); do [ "$(redis-cli -p 7000 CLUSTER SLOTS | grep -c '^700[0-9]$')" -ge 6 ] && break; sleep 0.2; done; redis-cli -p 7000 CLUSTER SLOTS | grep -c '^700[0-9]$'
6

$ cat > replicas.ts <<'EOF'
import { createCluster } from 'redis'

const cluster = createCluster({
  rootNodes: [{ url: 'redis://127.0.0.1:7000' }],
  useReplicas: true,
})
cluster.on('error', (err) => console.error('Redis error:', err.message))
await cluster.connect()

console.log('replicas', cluster.replicas.map((node) => node.port).sort())
for (let i = 0; i < 40; i++) await cluster.get('user:1')
await cluster.close()
EOF

$ for p in 7001 $r; do redis-cli -p $p CONFIG RESETSTAT > /dev/null; done

$ node replicas.ts
replicas [ 7003, 7004, 7005 ]

$ for p in 7001 $r; do echo "$p $(redis-cli -p $p INFO commandstats | tr -d '\r' | grep -E '^cmdstat_(get|readonly):' | cut -d , -f 1 | paste -sd ' ')"; done
7001 cmdstat_get:calls=20
7003 cmdstat_get:calls=20 cmdstat_readonly:calls=1
```

The 40 reads of `user:1` were shared between 7001 and its replica. Writes still go to the primary. Reads on replicas spread the load, at the price of staleness, and of more connections: one to every node.

## A slot that moves under the client

Start a program that reads `user:1` twice, three seconds apart, and in the meantime move slot 10778 from 7001 to 7002, the way the last lesson did:

```console runnable
$ cat > follow.ts <<'EOF'
import { createCluster } from 'redis'

const cluster = createCluster({ rootNodes: [{ url: 'redis://127.0.0.1:7000' }] })
cluster.on('error', (err) => console.error('Redis error:', err.message))
await cluster.connect()

console.log('before:', await cluster.get('user:1'), 'from', cluster.slots[10778].master.port)
await new Promise((resolve) => setTimeout(resolve, 3000))
console.log('after:', await cluster.get('user:1'), 'from', cluster.slots[10778].master.port)
await cluster.close()
EOF

$ (node follow.ts > follow.log 2>&1 &); sleep 1

$ src=$(redis-cli -p 7001 CLUSTER MYID); dst=$(redis-cli -p 7002 CLUSTER MYID)

$ redis-cli -p 7002 CLUSTER SETSLOT 10778 IMPORTING $src; redis-cli -p 7001 CLUSTER SETSLOT 10778 MIGRATING $dst
OK
OK

$ redis-cli -p 7001 MIGRATE 127.0.0.1 7002 user:1 0 5000
OK

$ for p in 7000 7001 7002; do redis-cli -p $p CLUSTER SETSLOT 10778 NODE $dst; done
OK
OK
OK

$ for i in $(seq 50); do grep -q after follow.log && break; sleep 0.2; done; cat follow.log
before: name 1 from 7001
after: name 1 from 7002
```

The second `get` went to 7001, as the table said, and got `MOVED`. node-redis reloaded the table, sent the `get` again to 7002, and returned the value: the program never saw the redirect. Its table now says 7002. Had the client read during the move, it would have got `ASK`, and followed it without changing the table. After 16 redirects for one command, node-redis gives up with an error, a limit `maxCommandRedirections` changes.

## Other options

- `defaults` holds the settings for every connection: user name and password, TLS, timeouts. Settings in `rootNodes` only apply to the discovery connections.
- `nodeAddressMap` maps the addresses the cluster announces to the ones the client should dial. It's the client's side of the NAT problem in the first lesson of the creating-a-cluster module ([[creating-a-cluster]]).
- `minimizeConnections: true` makes `connect()` discover the table without connecting to every node at once.
- `cluster.getSlotRandomNode(slot)` gives a node that serves a slot, and `cluster.getNodeClientForKey(key)` the connection to its primary, for commands such as `WATCH` that must stay on one connection.

```console runnable
$ cd ~ && rlab stop
```

```quiz
id: cl-table
question: "What does a cluster client keep, so that its commands reach the right node the first time?"
options:
  - "A copy of every key"
  - text: "A table of which primary serves each slot, read with CLUSTER SLOTS or CLUSTER SHARDS"
    correct: true
  - "A list of the replicas only"
  - "Nothing: it always asks node 7000 first"
explain: "It computes each key's slot itself, and looks the primary up in the table."
```

```quiz
id: cl-moved-ask
question: "How does node-redis answer MOVED and ASK?"
options:
  - "The same way: it updates its table"
  - text: "On MOVED it reloads the slot table and retries; on ASK it sends ASKING and the command to that node, and leaves the table alone"
    correct: true
  - "It returns both to your code"
  - "On ASK it reloads the table; on MOVED it retries once"
explain: "After 16 redirects for one command, maxCommandRedirections, it gives up with an error."
```

```quiz
id: cl-replica-moved
question: "Without READONLY, a replica gets GET user:1 for a slot its primary serves. What does it answer?"
options:
  - "The value"
  - text: "MOVED, to its primary"
    correct: true
  - "ASK, to its primary"
  - "READONLY You can't write against a read only replica"
explain: "A client only reads possibly stale data when it asks to, with READONLY."
```

```quiz
id: cl-readonly-limits
question: "On a connection to a replica in READONLY mode, which commands still get MOVED?"
options:
  - "None"
  - text: "Writes, and keys in slots the replica's primary doesn't serve"
    correct: true
  - "Only multi-key commands"
  - "Every command after the first"
explain: "READWRITE turns the connection back to normal, where reads get MOVED too."
```

```quiz
id: cl-stale
question: "Why can a read from a replica return an old value?"
options:
  - "Replicas cache values for a second"
  - text: "Replication is asynchronous: a write the primary acknowledged may not have reached the replica yet"
    correct: true
  - "READONLY turns off replication"
  - "It can't: replicas always agree with their primary"
explain: "Read from replicas only what may be a moment old."
```

```quiz
id: cl-mget
question: "With node-redis's cluster client, you call mGet on three keys in three slots served by three primaries. What happens?"
options:
  - "CROSSSLOT error"
  - text: "It sends one MGET per primary, and puts the replies back in the order of the keys"
    correct: true
  - "It sends the MGET to 7000, which forwards it"
  - "It reads only the first key"
explain: "It follows the request and response tips Redis publishes for each command. dbSize goes to every primary and is summed the same way."
```

```quiz
id: cl-root-nodes
question: "Why list several rootNodes in createCluster?"
options:
  - "The client only uses the nodes listed"
  - text: "They're only for discovery, and the client can still start while one of them is down"
    correct: true
  - "Each needs its own password"
  - "To pin each slot to a node"
explain: "Settings for every connection, such as credentials and TLS, go in defaults, not rootNodes."
```

```quiz
id: cl-use-replicas
question: "What does useReplicas: true change?"
options:
  - "Writes go to the replicas too"
  - text: "Read-only commands are spread over each slot's primary and its replicas, which the client sends READONLY once"
    correct: true
  - "The client connects only to replicas"
  - "Replicas are promoted when the primary is slow"
explain: "Replicas that CLUSTER SLOTS doesn't list yet, because they're not ready, aren't used."
```

```quiz
id: cl-node-address-map
question: "Clients run outside the network the cluster's nodes announce addresses in. Which node-redis option helps?"
options:
  - "minimizeConnections"
  - text: "nodeAddressMap, which maps each announced address to one the client can dial"
    correct: true
  - "useReplicas"
  - "maxCommandRedirections"
explain: "The server side of the same problem is the cluster-announce settings."
```

```task
id: cl-replica-read
title: A read from a replica
goal: |
  A cluster of three primaries with a replica each runs on 7000 to 7005, and `user:1` is set. Read `user:1` from the replica of 7001, the primary that serves it, and write the value into `~/name.txt`. The read must be served by the replica.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 1 > /dev/null
  redis-cli -c -p 7000 SET user:1 Tara > /dev/null
  for p in 7003 7004 7005; do redis-cli -p $p CONFIG RESETSTAT > /dev/null; done
  rm -f ~/name.txt
hints:
  - "`CLUSTER REPLICAS <7001's ID>` names the replica's port."
  - "Pipe `READONLY` and the `GET` into one redis-cli, so they share a connection."
checks:
  - name: the file holds the value
    run: cat ~/name.txt
    expect: Tara
  - name: the replica served a GET
    run: 'r=$(redis-cli -p 7001 CLUSTER REPLICAS $(redis-cli -p 7001 CLUSTER MYID) | cut -d " " -f 2 | cut -c 11-14); redis-cli -p $r INFO commandstats | grep -c "^cmdstat_get:calls=[1-9]"'
    expect: "1"
solution: |
  r=$(redis-cli -p 7001 CLUSTER REPLICAS $(redis-cli -p 7001 CLUSTER MYID) | cut -d ' ' -f 2 | cut -c 11-14)
  printf 'READONLY\nGET user:1\n' | redis-cli -p $r | tail -1 > ~/name.txt
```

```task
id: cl-totals
title: Keys across the cluster
goal: |
  A cluster of three primaries runs on 7000 to 7002, with keys spread over it. In `~/app/cluster/totals.ts`, write a program that connects with node-redis's `createCluster`, from 7000, and prints two lines: the total number of keys in the cluster, then the values of `user:1`, `user:3` and `user:4` joined by spaces. It must pass `tsc -p .`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  for i in $(seq 1 6); do redis-cli -c -p 7000 SET user:$i name$i > /dev/null; done
  for i in $(seq 1 20); do redis-cli -c -p 7000 SET item:$i x > /dev/null; done
  mkdir -p /home/learner/app/cluster
  cd /home/learner/app/cluster && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/cluster/tsconfig.json
  rm -f /home/learner/app/cluster/totals.ts
hints:
  - "`cluster.dbSize()` asks every primary and adds the answers."
  - "`cluster.mGet([...])` takes keys from any slots, and returns their values in order."
checks:
  - name: the program prints the totals
    run: cd /home/learner/app/cluster && node totals.ts
    expect: |
      26
      name1 name3 name4
  - name: it type-checks
    run: cd /home/learner/app/cluster && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/cluster
  cat > totals.ts <<'EOF'
  import { createCluster } from 'redis'

  const cluster = createCluster({ rootNodes: [{ url: 'redis://127.0.0.1:7000' }] })
  cluster.on('error', (err) => console.error('Redis error:', err.message))
  await cluster.connect()
  console.log(await cluster.dbSize())
  console.log((await cluster.mGet(['user:1', 'user:3', 'user:4'])).join(' '))
  await cluster.close()
  EOF
```
