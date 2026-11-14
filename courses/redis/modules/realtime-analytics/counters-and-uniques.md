---
id: counters-and-uniques
title: Counters, uniques, top pages and features
summary: "Ingest a stream of page views into Redis as they happen: per-minute counters in hashes, unique visitors in HyperLogLogs, the most visited pages in a Top-K, and per-user features for a model to read at request time. Query them, and compare the estimates with exact answers."
minutes: 45
objectives:
  - Ingest events at speed with pipelined counter, HyperLogLog and Top-K updates
  - Count views per minute and page with hashes that expire
  - Count unique visitors with `PFADD` and `PFCOUNT`, and the union of several sets
  - Track the top pages with a Top-K, and compare its counts with the exact ones
  - Keep per-user features in hashes for a model to read at inference time, an online feature store
sources:
  - title: "Feature store with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/feature-store/
  - title: "Feature store in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/feature-store/nodejs/
---

## Setup

The events are page views on a shop: a user, a page, a country and the page's response time. `events.ts` generates 50,000 of them over one hour ending at noon UTC on 13 November 2026, with a fixed seed so every run is the same. A few pages get most of the traffic, and a small share of the users make most of the visits, as on real sites:

```console runnable
$ mkdir -p ~/app/analytics && cd ~/app/analytics && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json

$ cat > events.ts <<'EOF'
export type PageView = { ts: number, user: string, page: string, country: string, latencyMs: number }

export const END = Date.UTC(2026, 10, 13, 12, 0, 0)
const PAGES = ['/', '/search', '/product', '/cart', '/checkout', '/help', '/account', '/blog']
const WEIGHTS = [30, 25, 20, 10, 5, 4, 3, 3]
const COUNTRIES = ['DE', 'PT', 'US', 'BR', 'JP', 'NG']

export function* pageViews(count: number, spanMs = 3_600_000): Generator<PageView> {
  let seed = 42
  const random = () => (seed = (seed * 48271) % 2147483647) / 2147483647
  for (let i = 0; i < count; i++) {
    let r = random() * 100
    let page = PAGES[0]
    for (let p = 0; p < PAGES.length; p++) {
      r -= WEIGHTS[p]
      if (r < 0) { page = PAGES[p]; break }
    }
    yield {
      ts: END - spanMs + Math.floor((i * spanMs) / count),
      user: `u${1 + Math.floor(random() ** 2 * 5000)}`,
      page,
      country: COUNTRIES[Math.floor(random() * COUNTRIES.length)],
      latencyMs: Math.round(20 + random() ** 3 * (page === '/checkout' ? 900 : 300)),
    }
  }
}
EOF
```

## Ingesting

Every view updates several structures at once. node-redis pipelines the commands issued together with `Promise.all` ([[node-redis]]), so the script sends them in batches of a few thousand and waits only once per batch:

```console runnable
$ cat > ingest.ts <<'EOF'
import { createClient } from 'redis'
import { pageViews } from './events.ts'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const minute = (ts: number) => new Date(ts).toISOString().slice(0, 16)
const day = (ts: number) => new Date(ts).toISOString().slice(0, 10)
await redis.topK.reserve('top:pages', 5, { width: 100, depth: 5, decay: 0.9 })

const exactUsers = new Set<string>()
const exactPages = new Map<string, number>()
let batch: Promise<unknown>[] = []
const start = Date.now()
for (const v of pageViews(50_000)) {
  const perMinute = `stats:views:${minute(v.ts)}`
  batch.push(
    redis.hIncrBy(perMinute, v.page, 1),
    redis.expire(perMinute, 2 * 86400),
    redis.pfAdd(`uniq:users:${day(v.ts)}`, v.user),
    redis.pfAdd(`uniq:page:${v.page}:${day(v.ts)}`, v.user),
    redis.topK.add('top:pages', v.page),
    redis.hSet(`features:${v.user}`, { last_page: v.page, country: v.country, last_seen: String(v.ts) }),
    redis.hIncrBy(`features:${v.user}`, 'views', 1),
  )
  exactUsers.add(v.user)
  exactPages.set(v.page, (exactPages.get(v.page) ?? 0) + 1)
  if (batch.length >= 3500) {
    await Promise.all(batch)
    batch = []
  }
}
await Promise.all(batch)
console.log(`ingested 50000 views (350000 commands) in ${Date.now() - start} ms`)
console.log('exact unique users:', exactUsers.size)
console.log('exact views per page:', [...exactPages].sort((a, b) => b[1] - a[1]).slice(0, 5).map(([p, n]) => `${p}=${n}`).join(' '))
await redis.close()
EOF

$ redis-cli --scan --pattern 'stats:*' | xargs -r redis-cli DEL > /dev/null; redis-cli --scan --pattern 'uniq:*' | xargs -r redis-cli DEL > /dev/null; redis-cli --scan --pattern 'features:*' | xargs -r redis-cli DEL > /dev/null; redis-cli DEL top:pages > /dev/null

$ node ingest.ts
ingested 50000 views (350000 commands) in 10277 ms
exact unique users: 4994
exact views per page: /=15195 /search=12341 /product=9986 /cart=4954 /checkout=2491
```

The script also kept exact answers in its own memory, a `Set` of users and a `Map` of page counts, to compare with what Redis estimates. A real ingester would not; that is the point of the structures below. The first line clears earlier runs.

## Counts per minute

Each minute has a hash, `stats:views:2026-11-13T11:30`, with a field per page. `HINCRBY` creates both as needed; the key expires after two days, so old minutes clean themselves up:

```console runnable
$ redis-cli HGETALL stats:views:2026-11-13T11:30
 1) "/checkout"
 2) "51"
 3) "/"
 4) "251"
 5) "/account"
 6) "27"
 7) "/blog"
 8) "28"
 9) "/product"
10) "161"
11) "/search"
12) "185"
13) "/cart"
14) "81"
15) "/help"
16) "50"

$ for m in 55 56 57 58 59; do printf '11:%s %s\n' $m "$(redis-cli HGET stats:views:2026-11-13T11:$m /checkout)"; done
11:55 36
11:56 51
11:57 44
11:58 41
11:59 32
```

A counter per page per minute answers "how busy was checkout in the last five minutes" with five `HGET`s, or one pipelined batch. Keeping minutes in separate keys is what lets them expire; the next lesson stores the same idea in time series, which do the bucketing for you.

## Unique visitors

Counting distinct users exactly needs a set of every user id, which grows with the audience. A HyperLogLog ([[hyperloglog]]) estimates the count in a fixed 12 KB of registers, whatever the number:

```console runnable
$ redis-cli PFCOUNT uniq:users:2026-11-13
(integer) 4965

$ redis-cli PFCOUNT uniq:page:/cart:2026-11-13 uniq:page:/checkout:2026-11-13
(integer) 3439

$ redis-cli MEMORY USAGE uniq:users:2026-11-13
(integer) 14376
```

4,965 against the exact 4,994, an error of 0.6%, within the documented 0.81% standard error. `MEMORY USAGE` reports about 14 KB, the registers plus the key's overhead, and it stays there however many users are added. Given several keys, `PFCOUNT` counts the **union**: users who visited the cart or checkout, with nobody counted twice. A week's uniques would be `PFMERGE` of seven daily keys, which per-day counts cannot give, since many users visit on several days.

## The top pages

A Top-K ([[probabilistic]]) keeps the k most frequent items of a stream in fixed memory, without a counter for every item ever seen:

```console runnable
$ redis-cli TOPK.LIST top:pages WITHCOUNT
 1) "/"
 2) (integer) 15195
 3) "/search"
 4) (integer) 12341
 5) "/product"
 6) (integer) 9986
 7) "/cart"
 8) (integer) 4954
 9) "/checkout"
10) (integer) 2491
```

With only 8 distinct pages and a width of 100, every page had its own counter, so the counts are exact here. With millions of distinct items, such as product ids or search terms, the counts become estimates, though the heavy hitters still come out on top; the probabilistic module showed that.

## An online feature store

A recommendation or fraud model, called while a request is served, needs fresh facts about the user: how many pages they viewed, what they looked at last, where they are. Computing those from raw events at request time is too slow. An **online feature store** keeps them precomputed, here a hash per user updated by the ingester, and serves them in one round trip:

```console runnable
$ cat > features.ts <<'EOF'
import { createClient } from 'redis'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const users = ['u1', 'u2', 'u17', 'u4999', 'u9999']
const start = performance.now()
const rows = await Promise.all(users.map((u) => redis.hmGet(`features:${u}`, ['views', 'last_page', 'country'])))
const ms = (performance.now() - start).toFixed(2)
users.forEach((u, i) => console.log(u.padEnd(6), JSON.stringify(rows[i])))
console.log(`features for ${users.length} users in ${ms} ms`)
await redis.close()
EOF

$ node features.ts
u1     ["676","/","DE"]
u2     ["276","/product","PT"]
u17    ["77","/product","DE"]
u4999  ["3","/","BR"]
u9999  [null,null,null]
features for 5 users in 10.05 ms

$ tsc -p . && echo types ok
types ok
```

The heavy user `u1` has 676 views, the rare `u4999` three; `u9999` never visited, so its features are null and the model must use defaults. Feature stores built for machine learning add a registry of feature definitions and an offline store for training on top, but the online part, the one in the request path, is often exactly this: hashes keyed by entity, written by a pipeline, read with `HMGET`.

```mistakes
- **One INCR round trip per event.** Pipeline the updates, or ingestion is limited by latency, not by Redis.
- **Counting uniques in a set for a large audience.** Memory grows with every user; use a HyperLogLog.
- **Adding per-day unique counts to get a weekly count.** Users who visit on several days are counted repeatedly; PFMERGE the days.
- **Per-minute keys without an expiry.** They pile up forever.
- **Computing model features from raw events at request time.** Precompute them into hashes.
```

## Practice

```quiz
id: cu-pipeline
question: Why does the ingester send commands in batches with Promise.all?
options:
  - Redis requires batches
  - text: Pipelining removes a round trip per command, which would otherwise limit throughput
    correct: true
  - To make the updates atomic
  - To save memory
explain: 350,000 commands in seconds rather than minutes.
```

```quiz
id: cu-union
question: What does PFCOUNT uniq:a uniq:b return?
options:
  - The sum of the two counts
  - text: An estimate of the distinct elements in the union of both
    correct: true
  - The count of uniq:a only
  - The intersection
explain: Users in both are counted once.
```

```quiz
id: cu-weekly
question: How do you get a week's unique visitors from seven daily HyperLogLogs?
options:
  - Add the seven PFCOUNTs
  - text: PFMERGE the seven keys, or PFCOUNT them together
    correct: true
  - Average the counts
  - It cannot be done
explain: Adding counts double-counts repeat visitors.
```

```quiz
id: cu-feature
question: What does an online feature store serve?
options:
  - Training data
  - text: Precomputed per-entity features, read quickly while a request is being served
    correct: true
  - Model weights
  - Raw events
explain: Here, a hash per user read with HMGET.
```

```task
id: cu-active
title: Count active users
goal: |
  The HyperLogLogs `uniq:lab:mon` and `uniq:lab:tue` hold the users seen on two days. Create `uniq:lab:week` holding the users of both days, without counting anyone twice, then save its count to `/home/learner/lab/week.txt`.
setup: |
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
  rm -f /home/learner/lab/week.txt
  redis-cli DEL uniq:lab:mon uniq:lab:tue uniq:lab:week >/dev/null
  redis-cli PFADD uniq:lab:mon ana bo cy dee >/dev/null
  redis-cli PFADD uniq:lab:tue cy dee eli fay gus >/dev/null
hints:
  - "`redis-cli PFMERGE uniq:lab:week uniq:lab:mon uniq:lab:tue`"
  - "`redis-cli PFCOUNT uniq:lab:week > ~/lab/week.txt`"
checks:
  - name: the weekly key holds both days
    run: redis-cli PFCOUNT uniq:lab:week
    expect: "7"
  - name: the count is saved
    run: cat /home/learner/lab/week.txt
    expect: "7"
solution: |
  redis-cli PFMERGE uniq:lab:week uniq:lab:mon uniq:lab:tue
  redis-cli PFCOUNT uniq:lab:week > ~/lab/week.txt
```
