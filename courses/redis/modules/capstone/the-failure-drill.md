---
id: the-failure-drill
title: The failure drill
summary: "Fail the shop's primary while orders come in, and prove that no order the application confirmed is lost. Each order is written, then confirmed only once WAIT says both replicas have it. Freeze the primary mid-run, watch Sentinel promote a replica and the client follow it, then check every confirmed order on the new primary. Read the numbers: what was confirmed, what wasn't, and why the gap is the price of the guarantee."
minutes: 45
objectives:
  - Confirm writes only after WAIT reports enough replicas, on one leased connection
  - Run a failover under load, and follow it from the application's side
  - Prove that every acknowledged write survived, and explain the unacknowledged ones
sources:
  - title: "WAIT"
    url: https://redis.io/docs/latest/commands/wait/
  - title: "High availability with Redis Sentinel"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/
---

## The guarantee

Replication is asynchronous: a primary acknowledges a write before its replicas have it, so a failover can lose the last writes, as the [[replication-guarantees]] module showed. `WAIT numreplicas timeout` closes that gap for the writes that matter: it blocks until that many replicas have acknowledged every write the connection made so far, or the timeout runs out, and returns how many did.

The shop's rule: **an order is confirmed to the customer only when `WAIT` says both replicas have it.** Sentinel always promotes one of the replicas, so whichever it picks has every confirmed order. Orders that `WAIT` couldn't confirm in time are kept, but not promised: the customer is told to check again.

## The platform and the client

```console runnable
$ cat > ~/platform.sh <<'EOF'
#!/bin/sh
# the shop's Redis: a primary on 6379 with AOF, two replicas, three Sentinels,
# and the application's user on every server
rlab stop > /dev/null 2>&1
redis-cli REPLICAOF NO ONE > /dev/null
redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
redis-cli FLUSHALL > /dev/null
redis-cli CONFIG SET appendonly yes appendfsync everysec min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null
rlab replicas 2
for p in 6379 6380 6381; do
  redis-cli -p $p CONFIG SET appendonly yes min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null
  redis-cli -p $p ACL SETUSER shop reset on '>shop-Pw-2026' '~shop:*' resetchannels \
    +@read +@write +@search +@connection -@dangerous +role +wait > /dev/null
done
rlab sentinel 3
EOF

$ sh ~/platform.sh
replica 6380
replica 6381
sentinel 26379
sentinel 26380
sentinel 26381

$ mkdir -p ~/app/shop && cd ~/app/shop && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json

$ cat > redis.ts <<'EOF'
import { createSentinel } from 'redis'

export const redis = createSentinel({
  name: 'mymaster',
  sentinelRootNodes: [
    { host: '127.0.0.1', port: 26379 },
    { host: '127.0.0.1', port: 26380 },
    { host: '127.0.0.1', port: 26381 },
  ],
  nodeClientOptions: { username: 'shop', password: 'shop-Pw-2026' },
})
redis.on('error', (err: Error) => console.log('redis error:', err.message))
EOF
```

## The order writer

`WAIT` counts the writes of the connection it's sent on. A Sentinel client spreads commands over its connections, so `acquire()` leases one connection for the `SET` and its `WAIT`, as the [[sentinel]] module showed for transactions. The program writes 80 orders, 100 ms apart, records which were confirmed, and prints a line every 20 orders, and whenever the primary changes:

```console runnable
$ cat > orders.ts <<'EOF'
import { writeFileSync } from 'node:fs'
import { redis } from './redis.ts'

const start = Date.now()
const seconds = () => ((Date.now() - start) / 1000).toFixed(1)
redis.on('topology-change', (event) => {
  if (event.type === 'MASTER_CHANGE') console.log(`${seconds()}s new primary: ${event.node.host}:${event.node.port}`)
})
await redis.connect()

const confirmed: number[] = []
let unconfirmed = 0
for (let id = 1; id <= 80; id++) {
  const lease = await redis.acquire()
  try {
    await lease.set(`shop:order:${id}`, 'paid')
    const replicas = await lease.wait(2, 500)
    if (replicas >= 2) confirmed.push(id)
    else unconfirmed++
  } catch (err) {
    unconfirmed++
    console.log(`${seconds()}s order ${id} failed: ${(err as Error).message}`)
  } finally {
    lease.release()
  }
  if (id % 20 === 0) console.log(`${seconds()}s order ${id}: ${confirmed.length} confirmed`)
  await new Promise((r) => setTimeout(r, 100))
}
writeFileSync('confirmed.txt', confirmed.join('\n') + '\n')
console.log(`confirmed ${confirmed.length}, not confirmed ${unconfirmed}`)
await redis.close()
EOF

$ tsc -p . && echo types ok
types ok
```

## The drill

Run it, and three seconds in, freeze the primary, 6379, for 12 seconds, as a hung machine would:

```console runnable
$ ( (sleep 3; redis-cli -p 6379 DEBUG SLEEP 12 > /dev/null) & ); node orders.ts
0.0s new primary: 127.0.0.1:6379
2.5s order 20: 20 confirmed
11.8s new primary: 127.0.0.1:6380
24.0s order 40: 22 confirmed
31.0s order 60: 35 confirmed
33.5s order 80: 55 confirmed
confirmed 55, not confirmed 25
```

Read it from the top:

- The first `new primary` line is the client finding the primary as it connects: 6379. The first orders were confirmed, about one every tenth of a second. Then the primary froze, and the next `SET` waited.
- After the Sentinels' 5-second `down-after-milliseconds`, the failover, and the client hearing of it, a new primary took over, and the client sent the waiting order there. Nothing failed: commands wait while node-redis finds the primary.
- For a while after, orders were written but not confirmed: the new primary had one replica left, and `WAIT 2` timed out. When the frozen 6379 woke, Sentinel made it a replica of the new primary, and confirmations resumed once it caught up.

## The proof

Ask Sentinel for the primary, and check every confirmed order on it:

```console runnable
$ p=$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1); echo "primary: $p"
primary: 6380

$ missing=0; for id in $(cat confirmed.txt); do [ "$(redis-cli -p $p EXISTS shop:order:$id)" = 1 ] || missing=$((missing + 1)); done; echo "confirmed orders missing: $missing"
confirmed orders missing: 0

$ redis-cli -p $p --scan --pattern 'shop:order:*' | wc -l
80

$ redis-cli -p $p ROLE | head -1; redis-cli -p 6379 ROLE | head -3
master
slave
127.0.0.1
6380
```

No confirmed order is missing. Every order is there in fact, confirmed or not, because this failover was clean; in a worse one, such as a partition where the old primary kept writing, the unconfirmed ones are the ones at risk, which is exactly what the shop didn't promise. The old primary, 6379, is now a replica of the new one.

The gap is the price of the guarantee. While a replica is missing, `WAIT 2` can't confirm anything, so the shop must choose: wait, tell the customer to check later, or accept a weaker `WAIT 1`. With `WAIT 1`, the confirmation holds only if Sentinel promotes the replica that had the write; it picks the one with the most data, which usually, not always, does.

## Back to the start

```console runnable
$ cd ~ && rlab stop

$ redis-cli REPLICAOF NO ONE; redis-cli CONFIG SET appendonly no min-replicas-to-write 0
OK
OK

$ redis-cli FLUSHALL; redis-cli ACL DELUSER shop
OK
(integer) 1

$ redis-cli CONFIG REWRITE
OK
```

That's the course: data types and commands, the patterns built on them, persistence, replication, Sentinel and cluster, security, operations, and an application that survives losing its primary without breaking a promise.

```quiz
id: fd-wait
question: "What does WAIT 2 500 return, and when?"
options:
  - text: "The number of replicas that acknowledged the connection's earlier writes, once 2 have or 500 ms have passed"
    correct: true
  - "OK after 500 ms"
  - "The number of keys written"
  - "An error without 2 replicas"
explain: "It counts the writes of the connection it's sent on."
```

```quiz
id: fd-lease
question: "Why does the order writer lease a connection with acquire() for the SET and its WAIT?"
options:
  - text: "WAIT only covers its own connection's writes, and a Sentinel client may spread commands over several connections"
    correct: true
  - "To make it faster"
  - "Leases survive failovers"
  - "WAIT needs a transaction"
explain: "release() returns the connection, in a finally."
```

```quiz
id: fd-why-2
question: "Why confirm orders only when both replicas have them?"
options:
  - text: "Sentinel promotes one of the replicas, so whichever it picks has every confirmed order"
    correct: true
  - "Two is the quorum"
  - "WAIT 1 doesn't work"
  - "For speed"
explain: "With WAIT 1, it holds only if the promoted replica is the one that had the write."
```

```quiz
id: fd-gap
question: "After the failover, why were orders written but not confirmed for a while?"
options:
  - text: "The new primary had one replica until the old primary rejoined and caught up, so WAIT 2 timed out"
    correct: true
  - "The writes failed"
  - "Sentinel blocked writes"
  - "The ACL user was missing"
explain: "That gap is the price of the guarantee."
```

```quiz
id: fd-retry
question: "The primary froze while an order's SET was in flight. What did the application see?"
options:
  - text: "The command waited, then went to the new primary once node-redis learned of it, with no error"
    correct: true
  - "An error for every order during the outage"
  - "Lost orders"
  - "A crash"
explain: "Commands wait while the client finds the primary."
```

```task
id: fd-find
title: After the failover
goal: |
  The shop's platform runs, and a failover just happened: 6379 is no longer the primary. Write the port of the current primary, as Sentinel reports it, into `~/primary.txt`, and confirm that 6379 now replicates it.
setup: |
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET appendonly no min-replicas-to-write 0 > /dev/null
  redis-cli FLUSHALL > /dev/null
  redis-cli ACL DELUSER shop > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
  redis-cli CONFIG SET appendonly yes appendfsync everysec min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null
  rlab replicas 2 > /dev/null
  for p in 6379 6380 6381; do redis-cli -p $p CONFIG SET appendonly yes min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null; redis-cli -p $p ACL SETUSER shop reset on '>shop-Pw-2026' '~shop:*' resetchannels +@read +@write +@search +@connection -@dangerous +role +wait > /dev/null; done
  rlab sentinel 3 > /dev/null
  redis-cli -p 26379 SENTINEL FAILOVER mymaster > /dev/null
  i=0; until [ "$(redis-cli ROLE | head -1)" = slave ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
  rm -f /home/learner/primary.txt
hints:
  - "`SENTINEL GET-MASTER-ADDR-BY-NAME mymaster` on any Sentinel."
checks:
  - name: the file names the primary, and 6379 replicates it
    run: '[ "$(tr -d " \n" < ~/primary.txt)" = "$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)" ] && [ "$(redis-cli ROLE | sed -n 3p)" = "$(tr -d " \n" < ~/primary.txt)" ] && echo right'
    expect: right
    within: 10
solution: |
  redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1 > ~/primary.txt
```
