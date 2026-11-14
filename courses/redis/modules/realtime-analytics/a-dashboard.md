---
id: a-dashboard
title: A live dashboard
summary: "Store page views and response times as labelled time series with a compaction rule, keep latency percentiles in t-digests, and serve a dashboard as JSON from a Node HTTP endpoint that answers every panel in one pipelined round trip: requests per minute, views per page, and median and 95th-percentile latency."
minutes: 45
objectives:
  - Record events into labelled time series, summing duplicates within a millisecond
  - Downsample with a compaction rule, and know when its last bucket appears
  - Query many series at once with `TS.MRANGE`, filtering by label and grouping with `REDUCE`
  - Keep latency percentiles in a t-digest per page
  - Serve the dashboard's data from an HTTP endpoint in one round trip
sources:
  - title: "Time series dashboard with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/time-series-dashboard/
  - title: "Time series dashboard in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/time-series-dashboard/nodejs/
---

## Setup

The same 50,000 page views as in the previous lesson, from `events.ts`:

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

## Series per page

Each page gets three structures:

- **`ts:views:<page>`**, a time series ([[time-series]]) with a sample of 1 per view. Views that land in the same millisecond are summed, the `SUM` duplicate policy, instead of rejected.
- **`ts:views:<page>:1m`**, its per-minute sums, filled by a **compaction rule** as samples arrive.
- **`td:latency:<page>`**, a t-digest ([[probabilistic]]) of response times, for percentiles.

The series carry **labels**, `metric` and `page`, so queries can select them by what they are rather than by name:

```console runnable
$ cat > record.ts <<'EOF'
import { createClient, TIME_SERIES_AGGREGATION_TYPE, TIME_SERIES_DUPLICATE_POLICIES } from 'redis'
import { pageViews } from './events.ts'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const PAGES = ['/', '/search', '/product', '/cart', '/checkout', '/help', '/account', '/blog']
for (const page of PAGES) {
  await redis.del([`ts:views:${page}`, `ts:views:${page}:1m`, `td:latency:${page}`])
  await redis.ts.create(`ts:views:${page}`, { DUPLICATE_POLICY: TIME_SERIES_DUPLICATE_POLICIES.SUM, LABELS: { metric: 'views', page } })
  await redis.ts.create(`ts:views:${page}:1m`, { LABELS: { metric: 'views_1m', page } })
  await redis.ts.createRule(`ts:views:${page}`, `ts:views:${page}:1m`, TIME_SERIES_AGGREGATION_TYPE.SUM, 60_000)
  await redis.tDigest.create(`td:latency:${page}`)
}

const latencies = new Map<string, number[]>()
let batch: Promise<unknown>[] = []
const start = Date.now()
for (const v of pageViews(50_000)) {
  batch.push(redis.ts.add(`ts:views:${v.page}`, v.ts, 1))
  const list = latencies.get(v.page) ?? []
  list.push(v.latencyMs)
  latencies.set(v.page, list)
  if (batch.length >= 2000) {
    await Promise.all(batch)
    batch = []
  }
}
await Promise.all(batch)
await Promise.all([...latencies].map(([page, values]) => redis.tDigest.add(`td:latency:${page}`, values)))
console.log(`recorded 50000 views in ${Date.now() - start} ms`)
await redis.close()
EOF

$ node record.ts
recorded 50000 views in 1470 ms

$ redis-cli TS.INFO ts:views:/checkout | grep --no-group-separator -A1 -x 'totalSamples\|duplicatePolicy'
totalSamples
2491
duplicatePolicy
sum

$ redis-cli TS.RANGE ts:views:/checkout:1m - + COUNT 3
1) 1) (integer) 1794567600000
   2) 54
2) 1) (integer) 1794567660000
   2) 43
3) 1) (integer) 1794567720000
   2) 45

$ redis-cli TS.INFO ts:views:/checkout:1m | grep -A1 -x totalSamples
totalSamples
59
```

The raw checkout series holds one sample per view, 2,491. The rule filled `:1m` with one sum per minute as the views streamed in. It holds 59 buckets, not 60: a compaction bucket is written only when the first sample of the **next** bucket arrives, and nothing came after 11:59. A dashboard that needs the current minute too queries the raw series with an aggregation instead, as below.

## The dashboard queries

A dashboard is a handful of panels, each one query:

```console runnable
$ redis-cli TS.MRANGE 1794570600000 1794571200000 AGGREGATION sum 60000 FILTER metric=views GROUPBY metric REDUCE sum
1) 1) "metric=views"
   2) (empty array)
   3)  1) 1) (integer) 1794570600000
          2) 833
       2) 1) (integer) 1794570660000
          2) 834
       3) 1) (integer) 1794570720000
          2) 833
       4) 1) (integer) 1794570780000
          2) 833
       5) 1) (integer) 1794570840000
          2) 834
       6) 1) (integer) 1794570900000
          2) 833
       7) 1) (integer) 1794570960000
          2) 833
       8) 1) (integer) 1794571020000
          2) 834
       9) 1) (integer) 1794571080000
          2) 833
      10) 1) (integer) 1794571140000
          2) 833
```

The two timestamps are 11:50 and 12:00 UTC on 13 November 2026 in milliseconds. `TS.MRANGE` reads every series whose labels match `FILTER metric=views`, the eight raw view series, buckets each into minutes with `AGGREGATION sum 60000`, then `GROUPBY metric REDUCE sum` adds the eight together: total requests per minute for the last ten minutes, about 833 a minute. The empty array is the group's labels, which `WITHLABELS` would fill in, along with the list of source series. New pages appear on the dashboard without any change to the query, as long as their series carry the label.

## The endpoint

The dashboard's browser code would call an API. This server answers `/api/dashboard` with all the panels, issuing every query at once so they travel in one pipelined round trip:

```console runnable
$ cat > dashboard.ts <<'EOF'
import { createServer } from 'node:http'
import { writeFileSync } from 'node:fs'
import { createClient, TIME_SERIES_AGGREGATION_TYPE, TIME_SERIES_REDUCERS } from 'redis'
import { END } from './events.ts'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()
const PAGES = ['/', '/search', '/product', '/cart', '/checkout', '/help', '/account', '/blog']

async function dashboard() {
  const [perMinute, perPage, ...quantiles] = await Promise.all([
    redis.ts.mRangeGroupBy(END - 10 * 60_000, END, 'metric=views', { label: 'metric', REDUCE: TIME_SERIES_REDUCERS.SUM },
      { AGGREGATION: { type: TIME_SERIES_AGGREGATION_TYPE.SUM, timeBucket: 60_000 } }),
    redis.ts.mRange(END - 3_600_000, END, 'metric=views', { AGGREGATION: { type: TIME_SERIES_AGGREGATION_TYPE.SUM, timeBucket: 3_600_000 } }),
    ...PAGES.map((page) => redis.tDigest.quantile(`td:latency:${page}`, [0.5, 0.95])),
  ])
  return {
    requestsPerMinute: Object.values(perMinute)[0]?.samples.map((s) => ({ minute: new Date(s.timestamp).toISOString().slice(11, 16), requests: s.value })),
    views: Object.fromEntries(Object.entries(perPage).map(([key, samples]) => [key.replace('ts:views:', ''), samples.reduce((n, s) => n + s.value, 0)])),
    latencyMs: Object.fromEntries(PAGES.map((page, i) => [page, { p50: Math.round(quantiles[i][0]), p95: Math.round(quantiles[i][1]) }])),
  }
}

const server = createServer(async (req, res) => {
  if (req.url !== '/api/dashboard') return res.writeHead(404).end()
  const t = performance.now()
  const body = await dashboard()
  res.setHeader('Content-Type', 'application/json')
  res.setHeader('Server-Timing', `redis;dur=${(performance.now() - t).toFixed(1)}`)
  res.end(JSON.stringify(body))
})
server.listen(3001, () => writeFileSync('dashboard.pid', String(process.pid)))
EOF

$ (node dashboard.ts > dashboard.log 2>&1 &); until curl -s -o /dev/null localhost:3001/api/dashboard; do sleep 0.1; done

$ curl -s localhost:3001/api/dashboard | jq -c '.requestsPerMinute[-3:]'
[{"minute":"11:57","requests":834},{"minute":"11:58","requests":833},{"minute":"11:59","requests":833}]

$ curl -s localhost:3001/api/dashboard | jq -c '.views'
{"/":15195,"/account":1506,"/blog":1501,"/cart":4954,"/checkout":2491,"/help":2026,"/product":9986,"/search":12341}

$ curl -s localhost:3001/api/dashboard | jq -c '.latencyMs | {"/", "/checkout"}'
{"/":{"p50":59,"p95":276},"/checkout":{"p50":139,"p95":787}}

$ curl -s -D - -o /dev/null localhost:3001/api/dashboard | grep -i server-timing
Server-Timing: redis;dur=4.3

$ kill $(cat dashboard.pid)

$ tsc -p . && echo types ok
types ok
```

Three panels: requests per minute for the last ten minutes, views per page over the hour, and median and 95th-percentile response times. The checkout page is the slow one, 787 ms at the 95th percentile against 276 ms for the home page, which is exactly what such a dashboard is for. All ten queries, two multi-series ranges and eight quantile lookups, went out together and came back in one round trip; their time is reported in the `Server-Timing` header that browsers' developer tools display.

Percentiles cannot be added up like counts: the 95th percentile of a day is not the average of each hour's. That is why latency goes into a t-digest, which can be merged across pages or periods with `TDIGEST.MERGE`, rather than into a series of per-minute percentiles.

```mistakes
- **One series name per query.** Label the series and select them with FILTER; new series join the query automatically.
- **Expecting a compaction bucket for the current minute.** It appears only when the next bucket's first sample arrives; aggregate the raw series for live data.
- **The default duplicate policy for event counts.** Two events in the same millisecond are then rejected; use SUM.
- **Averaging percentiles.** Keep a t-digest and compute the percentile over the whole range.
- **Querying panels one after another.** Issue them together so they share a round trip.
```

## Practice

```quiz
id: db-dup
question: Why does the views series use the SUM duplicate policy?
options:
  - To save memory
  - text: Several views in the same millisecond add up instead of being rejected
    correct: true
  - To enable compaction
  - It is the default
explain: The default policy rejects a second sample with the same timestamp.
```

```quiz
id: db-rule
question: Why does the per-minute series hold 59 buckets for a 60-minute stream?
options:
  - A bug
  - text: The last bucket is written only when a sample for the next minute arrives
    correct: true
  - Retention dropped one
  - The first minute was empty
explain: Aggregate the raw series for the live minute.
```

```quiz
id: db-groupby
question: What does GROUPBY metric REDUCE sum add to a TS.MRANGE over eight page series labelled metric=views?
options:
  - It sorts the series
  - text: It combines the eight series into one, summing their values per bucket
    correct: true
  - It filters by page
  - It renames the series
explain: Total requests per minute across all pages.
```

```quiz
id: db-percentile
question: Why keep latency in a t-digest rather than storing each minute's p95 in a series?
options:
  - T-digests are smaller
  - text: Percentiles of parts cannot be combined into the percentile of the whole; a t-digest can be queried over the whole
    correct: true
  - Series cannot hold decimals
  - For speed
explain: TDIGEST.MERGE combines digests.
```

```task
id: db-signup
title: Signups per minute
goal: |
  Create a time series `ts:lab:signups` with the label `metric=signups` that sums duplicate timestamps, and a series `ts:lab:signups:1m` filled from it by a compaction rule that sums per 60000 ms. Then add these samples to `ts:lab:signups`: three at timestamp 1000, one at 30000, two at 61000, and one at 125000. The per-minute series must then hold 3 + 1 for the first minute and 2 for the second.
setup: |
  redis-cli DEL ts:lab:signups ts:lab:signups:1m >/dev/null
hints:
  - "`TS.CREATE ts:lab:signups DUPLICATE_POLICY SUM LABELS metric signups`"
  - "`TS.CREATE ts:lab:signups:1m` then `TS.CREATERULE ts:lab:signups ts:lab:signups:1m AGGREGATION sum 60000`"
  - "Add each sample with `TS.ADD ts:lab:signups 1000 1` and so on; the sample at 125000 closes the second minute."
checks:
  - name: the per-minute sums
    run: redis-cli TS.RANGE ts:lab:signups:1m - +
    expect: |
      0
      4
      60000
      2
  - name: duplicates were summed
    run: redis-cli TS.GET ts:lab:signups | head -1; redis-cli TS.RANGE ts:lab:signups 1000 1000 | tail -1
    expect: |
      125000
      3
solution: |
  redis-cli TS.CREATE ts:lab:signups DUPLICATE_POLICY SUM LABELS metric signups
  redis-cli TS.CREATE ts:lab:signups:1m
  redis-cli TS.CREATERULE ts:lab:signups ts:lab:signups:1m AGGREGATION sum 60000
  for t in 1000 1000 1000 30000 61000 61000 125000; do redis-cli TS.ADD ts:lab:signups $t 1; done
```
