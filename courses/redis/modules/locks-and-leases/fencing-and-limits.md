---
id: fencing-and-limits
title: Fencing tokens, lease pools, and the limits of Redis locks
summary: "Close the gap a lease leaves open: a holder that wakes after its lease expired can still write. Hand out fencing tokens with INCR and make the store reject stale ones. Allow up to N holders at once with a lease pool on a sorted set. Then see why a single Redis lock can be lost in a failover, what WAIT and Redlock do about it, and when to reach for a consensus system instead."
minutes: 35
objectives:
  - Explain why a safe unlock still leaves a paused holder able to write
  - Issue fencing tokens with `INCR`, and reject stale writes in the store
  - Allow up to N concurrent holders with a lease pool on a sorted set
  - Explain how a failover can lose a lock, what `WAIT` changes, and why Redlock is out of scope
  - Choose between an efficiency lock and a correctness lock
sources:
  - title: "Distributed locks with Redis"
    url: https://redis.io/docs/latest/develop/clients/patterns/distributed-locks/
  - title: "INCR"
    url: https://redis.io/docs/latest/commands/incr/
---

## Setup

```console runnable
$ mkdir -p ~/app/locks && cd ~/app/locks && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## The gap a lease leaves

`DELEX IFEQ` stopped a late holder from deleting the next holder's lock. It does not stop the late holder from doing the work. Holder A takes the lock, pauses for longer than its lease, and wakes believing it still holds it; meanwhile B took the lock and wrote. A now writes too, over B's newer result. Checking the lock just before writing does not help, because A can pause between the check and the write.

The fix is to make the **resource** reject the late write. Each acquisition also takes a **fencing token**, a number that only grows, from `INCR`. Every write carries the token, and the store refuses a write whose token is lower than the highest it has accepted. The System Design course covers the argument; here it is in code.

## Fencing in Redis

The store here is a Redis hash holding a value and the highest fence it has seen. A function ([[functions]]) makes check-and-write atomic:

```console runnable
$ cat > fencing.lua <<'EOF'
#!lua name=fencing

redis.register_function('fenced_set', function(keys, args)
  local token = tonumber(args[1])
  local seen = tonumber(redis.call('HGET', keys[1], 'fence') or '0')
  if token < seen then return 0 end
  redis.call('HSET', keys[1], 'value', args[2], 'fence', token)
  return 1
end)
EOF

$ redis-cli -x FUNCTION LOAD REPLACE < fencing.lua
"fencing"

$ cat > fence.ts <<'EOF'
import { createClient } from 'redis'
import { randomBytes } from 'node:crypto'

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))
const connect = async () => {
  const c = createClient()
  c.on('error', (err) => console.error('Redis error:', err.message))
  await c.connect()
  return c
}
type Client = Awaited<ReturnType<typeof connect>>

async function acquire(r: Client): Promise<{ token: string, fence: number } | null> {
  const token = randomBytes(16).toString('hex')
  const got = await r.set('lock:inventory', token, { condition: 'NX', expiration: { type: 'PX', value: 500 } })
  return got === null ? null : { token, fence: await r.incr('fence:inventory') }
}
const write = (r: Client, fence: number, value: string) =>
  r.fCall('fenced_set', { keys: ['store:inventory'], arguments: [String(fence), value] })

const [a, b] = await Promise.all([connect(), connect()])
await a.del(['lock:inventory', 'fence:inventory', 'store:inventory'])

const lockA = await acquire(a)
console.log('A acquired with fence', lockA?.fence)
await sleep(700)
const lockB = await acquire(b)
console.log('A paused 700 ms; B acquired with fence', lockB?.fence)
console.log('B writes "stock=40":', await write(b, lockB!.fence, 'stock=40'))
console.log('A wakes and writes "stock=55":', await write(a, lockA!.fence, 'stock=55'))
console.log('store:', await a.hGetAll('store:inventory'))
await Promise.all([a.close(), b.close()])
EOF

$ node fence.ts
A acquired with fence 1
A paused 700 ms; B acquired with fence 2
B writes "stock=40": 1
A wakes and writes "stock=55": 0
store: { value: 'stock=40', fence: '2' }
```

A's lease ran out while it paused, B took the lock with fence 2 and wrote, and A's late write with fence 1 was refused. The store kept B's value.

Fencing needs the resource's cooperation. Here the resource is Redis itself, so a function does it. With a database it is a conditional update, such as `UPDATE inventory SET stock = ?, fence = ? WHERE id = ? AND fence <= ?`; with an external API it needs the API to accept and compare such a number. A resource that cannot check a token cannot be protected this way.

## A lease pool

Sometimes up to N holders are fine, but not more: at most 3 exports running at once against a slow reporting database. A **lease pool**, a counting semaphore, keeps the holders in a sorted set scored by when each lease expires. Acquiring drops expired leases first, so crashed holders free their slots, then adds a lease only if fewer than N remain. One script does it atomically, with the server's clock:

```console runnable
$ cat > pool.ts <<'EOF'
import { createClient } from 'redis'
import { randomBytes } from 'node:crypto'

const ACQUIRE = `
  local t = redis.call('TIME')
  local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
  redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now)
  if redis.call('ZCARD', KEYS[1]) < tonumber(ARGV[1]) then
    redis.call('ZADD', KEYS[1], now + tonumber(ARGV[2]), ARGV[3])
    return 1
  end
  return 0`

const name = process.argv[2] ?? 'x'
const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const lease = randomBytes(8).toString('hex')
const got = await redis.eval(ACQUIRE, { keys: ['pool:exports'], arguments: ['3', '10000', lease] })
if (got === 1) {
  await redis.rPush('log:exports', `${name} running`)
  await new Promise((resolve) => setTimeout(resolve, 2000))
  await redis.zRem('pool:exports', lease)
} else {
  await redis.rPush('log:exports', `${name} refused: pool full`)
}
await redis.close()
EOF

$ redis-cli DEL pool:exports log:exports > /dev/null; (for n in 1 2 3 4 5; do node pool.ts export-$n & done; wait); redis-cli LRANGE log:exports 0 -1 | sort
export-1 running
export-2 running
export-3 running
export-4 refused: pool full
export-5 refused: pool full

$ redis-cli ZCARD pool:exports
(integer) 0

$ tsc -p . && echo types ok
types ok
```

Five exports started together, each working for 2 seconds; three ran and two were refused (which ones depends on who reached Redis first). Each removed its lease when done, so the pool is empty again. A holder that crashed would leave its lease behind only until its score, 10 seconds on, passed.

## When a Redis lock is not enough

Everything so far assumed one Redis server that keeps running. Two more failure modes matter:

- **Failover.** Replication is asynchronous ([[what-redis-is]]). A primary can grant a lock and fail before the `SET` reaches its replica; the replica is promoted without the key, and a second client takes the same lock. Running `WAIT 1 100` after taking the lock, which waits until at least one replica has the write, makes this much less likely, at the cost of a round trip; the replication module covers `WAIT`.
- **Redlock**, an algorithm described in the Redis docs, takes the lock on a majority of several independent primaries to survive one failing. Its safety depends on assumptions about clocks and pauses that have been publicly disputed, and it still needs fencing to protect the resource. This course does not teach it.

The practical rule is to decide what the lock is for:

- An **efficiency lock** avoids doing work twice, such as sending a report or warming a cache. A rare double run costs a little. A single Redis lock with a lease and a safe release is the right tool.
- A **correctness lock** guards something that breaks if two holders ever act at once, such as money or inventory. Use fencing tokens checked by the resource itself, and take the lock from a system built on consensus, such as etcd or ZooKeeper, or use the database's own transactions and row locks.

```mistakes
- **Trusting the lease to stop a paused holder.** It stops the release, not the write; fence the resource.
- **A fencing token the resource never checks.** It protects nothing.
- **A semaphore counter without expiry.** A crashed holder's slot is lost forever; score leases by their expiry.
- **Using a single Redis lock for correctness across failover.** A promoted replica may not have the lock.
```

## Practice

```quiz
id: fl-gap
question: Holder A's lease expired during a pause, and B now holds the lock. What stops A's late write?
options:
  - DELEX IFEQ
  - The lease's PX
  - text: A fencing token the resource checks, rejecting A's lower number
    correct: true
  - Nothing can
explain: The release check does not stop the write itself.
```

```quiz
id: fl-incr
question: Why are fencing tokens taken with INCR?
options:
  - INCR is fast
  - text: Each acquisition gets a strictly larger number, so newer holders always outrank older ones
    correct: true
  - INCR expires
  - To count holders
explain: The store keeps the highest it has seen.
```

```quiz
id: fl-pool
question: How does the lease pool free the slot of a holder that crashed?
options:
  - It never does
  - text: Each acquire first removes leases whose expiry score has passed
    correct: true
  - A keyspace notification
  - The holder's connection closing
explain: ZREMRANGEBYSCORE -inf now.
```

```quiz
id: fl-failover
question: How can a Redis lock be held by two clients after a failover?
options:
  - NX fails on replicas
  - text: The primary granted it but failed before replicating it, and the promoted replica never had the key
    correct: true
  - PX resets on promotion
  - Replicas grant locks
explain: Replication is asynchronous; WAIT narrows the window.
```

```quiz
id: fl-kind
question: Which lock is a single Redis lock suited to?
options:
  - Moving money between accounts
  - text: Avoiding sending the nightly report twice
    correct: true
  - Assigning unique seats on a plane
  - Writing to a ledger
explain: An efficiency lock, where a rare double run costs little.
```

```task
id: fl-write
title: A fenced write
goal: |
  The `fencing` library from this lesson is loaded, and `store:lab` was last written with fence 5; the counter `fence:lab` is at 5. Take a new fencing token from `fence:lab`, and use it to write the value `restocked` to `store:lab` with `FCALL fenced_set`. Then try to write `stale` with the old token 5, which must be refused.
setup: |
  cat > /tmp/fencing.lua <<'EOF'
  #!lua name=fencing
  redis.register_function('fenced_set', function(keys, args)
    local token = tonumber(args[1])
    local seen = tonumber(redis.call('HGET', keys[1], 'fence') or '0')
    if token < seen then return 0 end
    redis.call('HSET', keys[1], 'value', args[2], 'fence', token)
    return 1
  end)
  EOF
  redis-cli -x FUNCTION LOAD REPLACE < /tmp/fencing.lua >/dev/null
  rm -f /tmp/fencing.lua
  redis-cli DEL store:lab fence:lab >/dev/null
  redis-cli HSET store:lab value old fence 5 >/dev/null
  redis-cli SET fence:lab 5 >/dev/null
hints:
  - "`t=$(redis-cli INCR fence:lab)` gives 6."
  - "`redis-cli FCALL fenced_set 1 store:lab $t restocked`, then the same with 5 and `stale`."
checks:
  - name: the new value is stored with the new fence
    run: redis-cli HMGET store:lab value fence
    expect: |
      restocked
      6
  - name: the counter moved on
    run: redis-cli GET fence:lab
    expect: "6"
solution: |
  t=$(redis-cli INCR fence:lab)
  redis-cli FCALL fenced_set 1 store:lab $t restocked
  redis-cli FCALL fenced_set 1 store:lab 5 stale
```
