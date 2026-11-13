---
id: pipelines-and-transactions
title: Pipelines and transactions
summary: "Batch commands from node-redis: concurrent calls are pipelined automatically, multi().exec() runs a transaction, execAsPipeline() sends a batch without one, and watch() with a WatchError retry loop gives optimistic locking on its own connection."
minutes: 30
objectives:
  - See automatic pipelining of concurrent commands
  - Run a transaction with `multi().exec()`, and read its typed reply array
  - Send a batch without atomicity with `execAsPipeline()`
  - Write a WATCH retry loop that catches `WatchError`, on a dedicated connection
sources:
  - title: "Pipelines and transactions with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/transpipe/
---

## Setup

```console runnable
$ mkdir -p ~/app/node-redis && cd ~/app/node-redis && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > tsconfig.json
```

## Automatic pipelining

Commands issued without waiting for each other are written to the connection together, which is pipelining ([[pipelining]]) for free. `Promise.all` is the usual way:

```console runnable
$ cat > auto.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const ids = Array.from({ length: 5000 }, (_, i) => i + 1)
let t = performance.now()
for (const id of ids) await client.set(`app:seq:${id}`, 'x')
console.log(`one by one: ${Math.round(performance.now() - t)} ms`)

t = performance.now()
await Promise.all(ids.map((id) => client.set(`app:par:${id}`, 'x')))
console.log(`concurrent: ${Math.round(performance.now() - t)} ms`)
await client.close()
EOF

$ node auto.ts
one by one: 3460 ms
concurrent: 497 ms
```

The `await` inside the loop forces one round trip per command; `Promise.all` lets the client batch them.

## multi().exec()

`client.multi()` queues commands with the same methods, and `exec()` sends them as `MULTI` ... `EXEC` ([[transactions]]). The reply is an array of each command's reply, typed in order:

```console runnable
$ cat > tx.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

await client.set('app:acct:a', '100')
await client.set('app:acct:b', '0')
const [a, b] = await client.multi()
  .decrBy('app:acct:a', 30)
  .incrBy('app:acct:b', 30)
  .exec()
console.log(a, b)

const results = await client.multi().incr('app:n').set('app:s', 'x').lPush('app:s', 'y').exec().catch((e: Error) => e.message)
console.log(results)
await client.close()
EOF

$ node tx.ts
70 30
1 commands failed, see .replies and .errorIndexes for more information
```

The second transaction hit a runtime error. node-redis rejects the whole `exec()` promise when any reply is an error, though, as on the server, the other commands applied. The error carries `.replies`, every reply in order, and `.errorIndexes`, which ones failed; catch it and inspect them.

## execAsPipeline()

`execAsPipeline()` sends the queued commands in one round trip without `MULTI`, so other clients' commands may run between them, and each reply comes back on its own:

```console runnable
$ cat > pipe.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const replies = await client.multi()
  .hGet('product:1', 'name')
  .hGet('product:2', 'name')
  .zCard('app:scores')
  .execAsPipeline()
console.log(replies)
await client.close()
EOF

$ node pipe.ts
[ 'Tyrell quiet ergonomic chair', 'Globex lightweight monitor arm', 0 ]
```

## WATCH

`client.watch(keys)` marks keys on this connection; a later `multi().exec()` throws `WatchError` if any changed. Because a watch belongs to a connection, and a node-redis client is shared by everything in the program, use a connection of its own, made with `duplicate()`. A second connection plays the rival writer here:

```console runnable
$ cat > watch.ts <<'EOF'
import { createClient, WatchError } from 'redis'

const main = createClient()
main.on('error', (err) => console.error('Redis error:', err.message))
await main.connect()
await main.set('app:bal', '100')

async function withdraw(amount: number, interfere: boolean): Promise<string> {
  const conn = main.duplicate()
  conn.on('error', (err) => console.error('Redis error:', err.message))
  await conn.connect()
  try {
    for (let attempt = 1; attempt <= 5; attempt++) {
      await conn.watch('app:bal')
      const balance = Number(await conn.get('app:bal'))
      if (interfere && attempt === 1) await main.set('app:bal', '40')
      if (balance < amount) { await conn.unwatch(); return `refused at ${balance}` }
      try {
        await conn.multi().decrBy('app:bal', amount).exec()
        return `withdrew ${amount} on attempt ${attempt}`
      } catch (e) {
        if (!(e instanceof WatchError)) throw e
      }
    }
    return 'gave up'
  } finally {
    await conn.close()
  }
}

console.log(await withdraw(30, true))
console.log(await main.get('app:bal'))
await main.close()
EOF

$ node watch.ts
withdrew 30 on attempt 2
10
```

The first attempt read 100, then the rival set 40, so `exec()` threw `WatchError`; the retry read 40 and withdrew from that. For logic this simple a script does the same in one step, next lesson.

```mistakes
- **awaiting inside a loop of independent commands.** It serializes round trips; collect promises and await them together.
- **Treating a rejected exec() as "nothing happened".** Other commands in the transaction may have applied.
- **WATCHing on the shared client.** Other code's commands interleave on the same connection; duplicate() it.
- **Retrying a WatchError forever.** Bound the attempts.
```

## Practice

```quiz
id: pt-auto
question: Why is Promise.all over 1000 SETs faster than awaiting each in a loop?
options:
  - It runs them on many connections
  - text: The client writes them together, paying one round trip instead of 1000
    correct: true
  - It skips replies
  - It uses MULTI
explain: Automatic pipelining.
```

```quiz
id: pt-watch
question: Why give a WATCH transaction its own connection in node-redis?
options:
  - WATCH needs RESP3
  - text: A watch belongs to a connection, and the shared client interleaves everyone's commands
    correct: true
  - It is faster
  - multi() requires it
explain: Use duplicate().
```

```task
id: pt-batch
title: Fetch prices in one round trip
goal: |
  In `~/app/node-redis`, write `prices.ts`: it fetches the `price` field of `product:1` to `product:20` with a single `execAsPipeline()` batch and prints their sum rounded to 2 decimals. `tsc -p .` must pass.
setup: |
  mkdir -p /home/learner/app/node-redis
  cd /home/learner/app/node-redis && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/node-redis/tsconfig.json
  rm -f /home/learner/app/node-redis/prices.ts
  chown -R learner:learner /home/learner/app
hints:
  - "`const m = client.multi(); for (let i = 1; i <= 20; i++) m.hGet(`product:${i}`, 'price')`"
  - "`const replies = await m.execAsPipeline()`, then sum `Number(r)`."
checks:
  - name: the sum is right
    run: cd /home/learner/app/node-redis && expected=$(for i in $(seq 1 20); do redis-cli HGET product:$i price; done | awk '{s += $1} END {printf "%.2f", s}'); test "$(node prices.ts)" = "$expected" && echo match
    expect: match
  - name: it uses execAsPipeline
    run: grep -c execAsPipeline /home/learner/app/node-redis/prices.ts
    expect: "1"
  - name: it type-checks
    run: cd /home/learner/app/node-redis && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/node-redis
  cat > prices.ts <<'EOF'
  import { createClient } from 'redis'

  const client = createClient()
  client.on('error', (err) => console.error('Redis error:', err.message))
  await client.connect()
  const m = client.multi()
  for (let i = 1; i <= 20; i++) m.hGet(`product:${i}`, 'price')
  const replies = await m.execAsPipeline()
  const sum = replies.reduce((s: number, r) => s + Number(r), 0)
  console.log(sum.toFixed(2))
  await client.close()
  EOF
  node prices.ts
```
