---
id: the-application
title: The application
summary: "Write the shop's backend in TypeScript against the platform, through node-redis's Sentinel client, logged in as the shop user: catalog search with the query engine, a cache-aside page cache, sessions that expire, a rate limiter, a job queue on a stream with a consumer group, and a best-seller leaderboard, each the pattern a module of this course taught, now side by side in one program."
minutes: 45
objectives:
  - Connect an application through Sentinel with its own ACL user
  - Combine search, caching, sessions, rate limiting, a stream job queue and a leaderboard in one program
  - Check each feature's keys and TTLs on the server, and the user's rights in practice
sources:
  - title: "Connect to Redis with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/connect/
  - title: "Redis use cases"
    url: https://redis.io/docs/latest/develop/use-cases/
---

## The platform

Build the platform from the last lesson. If it's still running, the script rebuilds it from scratch:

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
```

## The connection

Make a project, as in the other TypeScript lessons. `redis.ts` creates one Sentinel client, as in the [[sentinel]] module, logged in on every server as `shop`, for every file of the application to share:

```console runnable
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

`nodeClientOptions` go to every connection to a Redis server, so the client logs in as `shop` on whichever server is the primary. In production, the password comes from the environment or a secret store, not the source.

## The shop

Six features, each a pattern from earlier in the course, in one program:

```console runnable
$ cat > shop.ts <<'EOF'
import { redis } from './redis.ts'
await redis.connect()

// 1. search: the index first, so each product is indexed as it's written
await redis.ft.create('shop:idx', {
  name: 'TEXT',
  price: { type: 'NUMERIC', SORTABLE: true },
}, { ON: 'HASH', PREFIX: 'shop:product:' })
const catalog = [
  { id: 1, name: 'Oak desk', price: 240 },
  { id: 2, name: 'Desk lamp', price: 35 },
  { id: 3, name: 'Office chair', price: 180 },
  { id: 4, name: 'Lamp shade', price: 15 },
]
for (const p of catalog) await redis.hSet(`shop:product:${p.id}`, { name: p.name, price: p.price })
const desks = await redis.ft.search('shop:idx', 'desk', { SORTBY: 'price' })
console.log('search "desk":', desks.documents.map((d) => `${d.value.name} ${d.value.price}`).join(', '))

// 2. cache-aside: a slow page build, cached for 60 seconds
async function productPage(id: number) {
  const cached = await redis.get(`shop:cache:page:${id}`)
  if (cached) return { page: cached, from: 'cache' }
  await new Promise((r) => setTimeout(r, 50))
  const p = await redis.hGetAll(`shop:product:${id}`)
  const page = `<h1>${p.name}</h1><p>${p.price} EUR</p>`
  await redis.set(`shop:cache:page:${id}`, page, { EX: 60 })
  return { page, from: 'database' }
}
for (let i = 0; i < 2; i++) console.log('page 2 from', (await productPage(2)).from)

// 3. sessions: a hash per session, expiring after 30 minutes
await redis.hSet('shop:session:tok42', { user: 'tara', cart: '2' })
await redis.expire('shop:session:tok42', 1800)
console.log('session:', await redis.hGetAll('shop:session:tok42'))

// 4. rate limiter: 5 requests per user per minute, fixed window
async function allow(user: string) {
  const key = `shop:rate:${user}:${Math.floor(Date.now() / 60000)}`
  const n = await redis.incr(key)
  if (n === 1) await redis.expire(key, 60)
  return n <= 5
}
const answers = []
for (let i = 0; i < 7; i++) answers.push((await allow('tara')) ? 'ok' : 'limited')
console.log('rate:', answers.join(' '))

// 5. job queue: a stream with a consumer group
await redis.xGroupCreate('shop:jobs', 'mailers', '0', { MKSTREAM: true })
await redis.xAdd('shop:jobs', '*', { type: 'receipt', order: '1001' })
await redis.xAdd('shop:jobs', '*', { type: 'receipt', order: '1002' })
const batch = await redis.xReadGroup('mailers', 'mailer-1', { key: 'shop:jobs', id: '>' }, { COUNT: 10 })
for (const stream of batch ?? []) {
  for (const job of stream.messages) {
    console.log('job:', job.message.type, job.message.order)
    await redis.xAck('shop:jobs', 'mailers', job.id)
  }
}
console.log('pending jobs:', (await redis.xPending('shop:jobs', 'mailers')).pending)

// 6. leaderboard: best-selling products
for (const [id, sold] of [[1, 3], [2, 9], [3, 5], [2, 2]]) await redis.zIncrBy('shop:bestsellers', sold, `product:${id}`)
console.log('top 2:', await redis.zRangeWithScores('shop:bestsellers', 0, 1, { REV: true }))

await redis.close()
EOF

$ node shop.ts
search "desk": Desk lamp 35, Oak desk 240
page 2 from database
page 2 from cache
session: { user: 'tara', cart: '2' }
rate: ok ok ok ok ok limited limited
job: receipt 1001
job: receipt 1002
pending jobs: 0
top 2: [ { value: 'product:2', score: 11 }, { value: 'product:3', score: 5 } ]

$ tsc -p . && echo types ok
types ok
```

What each part does, and where the course covered it:

1. **Search**, from the [[search-indexes]] and [[search-queries]] modules. The index is created before the products, so each `HSET` is indexed as it happens; an index created over existing keys scans them in the background, and a search right after would miss some. `SORTBY price` sorts the two matches.
2. **Cache-aside**, from the [[caching-and-sessions]] module: the first request builds the page slowly and caches it with a TTL, the second is served from Redis.
3. **Sessions**: a hash per session, with a TTL that a real application renews on each request.
4. **Rate limiting**, from the [[rate-limiters]] module: a counter per user per minute, with a TTL so old windows vanish. The sixth and seventh requests were refused.
5. **A job queue**, from the [[streams]] module: `XREADGROUP` hands each job to one consumer of the group, and `XACK` marks it done, so none is left pending.
6. **A leaderboard**, from the [[sorted-sets]] module: `ZINCRBY` adds each sale, and `ZRANGE ... REV` reads the top.

## What's on the server

Every key the program wrote starts with `shop:`, the only keys the user may touch:

```console runnable
$ redis-cli --scan --pattern 'shop:*' | sort | paste -sd ' '
shop:bestsellers shop:cache:page:2 shop:jobs shop:product:1 shop:product:2 shop:product:3 shop:product:4 shop:rate:tara:29910355 shop:session:tok42

$ redis-cli TTL shop:cache:page:2; redis-cli TTL shop:session:tok42
(integer) 60
(integer) 1800

$ redis-cli -p 6380 ZRANGE shop:bestsellers 0 -1 REV WITHSCORES | paste -sd ' '
product:2 11 product:3 5 product:1 3
```

The rate-limiter key is named after its minute, the TTLs count down, and the replica already has the leaderboard: every write reached it. The user's limits hold in practice, too:

```console runnable
$ redis-cli --user shop --pass shop-Pw-2026 --no-auth-warning GET user:1
(error) NOPERM No permissions to access a key

$ redis-cli --user shop --pass shop-Pw-2026 --no-auth-warning FLUSHALL
(error) NOPERM User shop has no permissions to run the 'flushall' command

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

```quiz
id: ap-node-options
question: "Why do the credentials go in nodeClientOptions of createSentinel?"
options:
  - text: "They're used for every connection to a Redis server, so the client logs in as shop on whichever server is the primary"
    correct: true
  - "They log in to the Sentinels"
  - "They encrypt the connection"
  - "They're only used for replicas"
explain: "sentinelClientOptions do the same for the Sentinels."
```

```quiz
id: ap-index-first
question: "Why does the shop create its search index before writing the products?"
options:
  - text: "Writes to indexed keys are indexed at once; an index created over existing keys scans them in the background, and an early search could miss some"
    correct: true
  - "FT.CREATE fails if keys exist"
  - "To save memory"
  - "Search needs an empty database"
explain: "FT.INFO's percent_indexed shows a background scan's progress."
```

```quiz
id: ap-prefix
question: "Every key the shop writes starts with shop:. Why does that matter here?"
options:
  - text: "The shop user may only touch keys matching ~shop:*, so any other key would be refused"
    correct: true
  - "Search needs it"
  - "Sentinel needs it"
  - "It doesn't"
explain: "It also keeps the application's data easy to find, scan and delete."
```

```quiz
id: ap-ratelimit
question: "Why does the rate limiter put the minute in the key name, and set a TTL?"
options:
  - text: "Each minute gets a fresh counter, and the TTL deletes old ones"
    correct: true
  - "To sort the keys"
  - "Because INCR needs a TTL"
  - "For replication"
explain: "That's a fixed window; the rate-limiters module also built sliding ones."
```

```quiz
id: ap-xack
question: "In the job queue, what does XACK change?"
options:
  - text: "The job leaves the group's pending list, marked done"
    correct: true
  - "It deletes the stream"
  - "It sends the job to another consumer"
  - "Nothing"
explain: "Unacknowledged jobs stay pending, to be claimed if a consumer dies."
```

```task
id: ap-top
title: The top seller
goal: |
  The shop's platform runs, with sales recorded in the sorted set `shop:bestsellers`. In `~/app/shop/top.ts`, write a program that connects with the shop's Sentinel client from `redis.ts` and prints the single best-selling member and its score, separated by a space, such as `product:9 40`. It must pass `tsc -p .`.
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
  mkdir -p /home/learner/app/shop
  cd /home/learner/app/shop && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
  printf "import { createSentinel } from 'redis'\\n\\nexport const redis = createSentinel({\\n  name: 'mymaster',\\n  sentinelRootNodes: [{ host: '127.0.0.1', port: 26379 }, { host: '127.0.0.1', port: 26380 }, { host: '127.0.0.1', port: 26381 }],\\n  nodeClientOptions: { username: 'shop', password: 'shop-Pw-2026' },\\n})\\nredis.on('error', (err: Error) => console.log('redis error:', err.message))\\n" > redis.ts
  for s in 'product:1 3' 'product:2 11' 'product:3 5'; do redis-cli ZADD shop:bestsellers $(echo $s | cut -d ' ' -f 2) $(echo $s | cut -d ' ' -f 1) > /dev/null; done
  rm -f /home/learner/app/shop/top.ts
hints:
  - "`redis.zRangeWithScores('shop:bestsellers', 0, 0, { REV: true })` returns the top member."
checks:
  - name: the program prints the top seller
    run: cd /home/learner/app/shop && node top.ts
    expect: product:2 11
  - name: it type-checks
    run: cd /home/learner/app/shop && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/shop
  cat > top.ts <<'EOF'
  import { redis } from './redis.ts'
  await redis.connect()
  const [top] = await redis.zRangeWithScores('shop:bestsellers', 0, 0, { REV: true })
  console.log(`${top.value} ${top.score}`)
  await redis.close()
  EOF
```
