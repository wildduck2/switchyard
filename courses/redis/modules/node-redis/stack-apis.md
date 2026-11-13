---
id: stack-apis
title: JSON, search, vectors and time series from TypeScript
summary: "Use the data types and the query engine from node-redis: client.json for documents, client.ft to create indexes and search and aggregate with typed results, KNN vector search with a Buffer parameter, client.ts for time series, and client.bf and friends for the probabilistic types."
minutes: 35
objectives:
  - Read and write JSON documents with `client.json`
  - Create an index and search it with `client.ft`, reading the typed result
  - Run a KNN vector query with a binary parameter
  - Add and query time series with `client.ts`
  - Use the probabilistic types through `client.bf`, `client.cms`, `client.topK` and `client.tDigest`
sources:
  - title: "Index and query JSON with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/queryjson/
  - title: "Vector search with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/vecsearch/
  - title: "Vector sets with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/vecsets/
  - title: "Probabilistic types with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/prob/
---

## Setup

```console runnable
$ mkdir -p ~/app/node-redis && cd ~/app/node-redis && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > tsconfig.json
```

The `redis` package bundles the JSON, search, time-series and probabilistic APIs, each under a property of the client.

## JSON

`client.json` mirrors the `JSON.*` commands ([[json]]); values go in and come out as JavaScript values:

```console runnable
$ cat > json.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

await client.json.set('app:user:1', '$', { name: 'Ada', tags: ['admin'], visits: 0 })
await client.json.arrAppend('app:user:1', '$.tags', 'beta')
await client.json.numIncrBy('app:user:1', '$.visits', 1)
console.log(await client.json.get('app:user:1'))
console.log(await client.json.get('catalog:1', { path: '$.specs' }))
await client.close()
EOF

$ node json.ts
{ name: 'Ada', tags: [ 'admin', 'beta' ], visits: 1 }
[ { weight_kg: 12.8, warranty_years: 5 } ]
```

## Search

`client.ft.create` takes a schema object with `SCHEMA_FIELD_TYPE` constants ([[search-indexes]]), and `client.ft.search` returns `{ total, documents }` with each document's id and fields:

```console runnable
$ cat > search.ts <<'EOF'
import { createClient, SCHEMA_FIELD_TYPE } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

await client.ft.dropIndex('app:products').catch(() => {})
await client.ft.create('app:products', {
  name: SCHEMA_FIELD_TYPE.TEXT,
  category: SCHEMA_FIELD_TYPE.TAG,
  price: { type: SCHEMA_FIELD_TYPE.NUMERIC, SORTABLE: true },
}, { ON: 'HASH', PREFIX: 'product:' })

while ((await client.ft.info('app:products')).percent_indexed < 1) await new Promise((r) => setTimeout(r, 100))

const result = await client.ft.search('app:products', '@category:{office} @price:[0 100]', {
  SORTBY: { BY: 'price', DIRECTION: 'ASC' },
  RETURN: ['name', 'price'],
  LIMIT: { from: 0, size: 3 },
  DIALECT: 2,
})
console.log(result.total)
for (const doc of result.documents) console.log(doc.id, doc.value.name, doc.value.price)
await client.close()
EOF

$ node search.ts
3
product:365 Initech compact standing desk 12.93
product:154 Initech adjustable monitor arm 24.62
product:291 Initech compact standing desk 75.78
```

The wait loop reads `percent_indexed` from `ft.info`, the same check the search modules wrote in shell. `ft.aggregate`, `ft.explain`, `ft.spellcheck` and the rest follow the same pattern.

## Vector search

A KNN query passes the vector as a `Buffer` parameter ([[vector-search]]). The lab's own `doc:9` embedding is the query here, read raw with `withTypeMapping` from the commands lesson:

```console runnable
$ cat > knn.ts <<'EOF'
import { createClient, SCHEMA_FIELD_TYPE, SCHEMA_VECTOR_FIELD_ALGORITHM, RESP_TYPES } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

await client.ft.dropIndex('app:docs').catch(() => {})
await client.ft.create('app:docs', {
  title: SCHEMA_FIELD_TYPE.TEXT,
  embedding: { type: SCHEMA_FIELD_TYPE.VECTOR, ALGORITHM: SCHEMA_VECTOR_FIELD_ALGORITHM.HNSW, TYPE: 'FLOAT32', DIM: 384, DISTANCE_METRIC: 'COSINE' },
}, { ON: 'HASH', PREFIX: 'doc:' })
while ((await client.ft.info('app:docs')).percent_indexed < 1) await new Promise((r) => setTimeout(r, 100))

const raw = client.withTypeMapping({ [RESP_TYPES.BLOB_STRING]: Buffer })
const vector = await raw.hGet('doc:9', 'embedding') as unknown as Buffer

const result = await client.ft.search('app:docs', '*=>[KNN 3 @embedding $vec AS dist]', {
  PARAMS: { vec: vector },
  SORTBY: 'dist',
  RETURN: ['title', 'dist'],
  DIALECT: 2,
})
for (const doc of result.documents) console.log(doc.id, Number(doc.value.dist).toFixed(4), doc.value.title)
await client.close()
EOF

$ node knn.ts
doc:9 0.0000 How to bake fresh pasta for a weeknight dinner
doc:897 0.0061 How to bake fresh pasta for a weeknight dinner
doc:1729 0.0964 How to ferment fresh pasta for a weeknight dinner
```

## Time series

`client.ts` mirrors `TS.*` ([[time-series]]); ranges come back as `{ timestamp, value }` objects:

```console runnable
$ cat > series.ts <<'EOF'
import { createClient, TIME_SERIES_AGGREGATION_TYPE } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const hourly = await client.ts.range('ts:sensor:1', '-', '+', {
  AGGREGATION: { type: TIME_SERIES_AGGREGATION_TYPE.AVG, timeBucket: 6 * 3600 * 1000 },
})
for (const { timestamp, value } of hourly) console.log(new Date(timestamp).toISOString(), value.toFixed(2))
console.log(await client.ts.get('ts:sensor:3'))
await client.close()
EOF

$ node series.ts
2026-01-01T00:00:00.000Z 22.92
2026-01-01T06:00:00.000Z 22.94
2026-01-01T12:00:00.000Z 19.08
2026-01-01T18:00:00.000Z 19.06
{ timestamp: 1767311940000, value: 23.02 }
```

## Probabilistic types

`client.bf`, `client.cf`, `client.cms`, `client.topK` and `client.tDigest` mirror [[probabilistic]]:

```console runnable
$ cat > prob.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

await client.del(['app:seen', 'app:lat'])
await client.bf.reserve('app:seen', 0.01, 1000)
await client.bf.mAdd('app:seen', ['a', 'b', 'c'])
console.log(await client.bf.mExists('app:seen', ['a', 'z']))

await client.tDigest.create('app:lat')
await client.tDigest.add('app:lat', [12, 15, 11, 90, 14, 13, 200])
console.log(await client.tDigest.quantile('app:lat', [0.5, 0.9]))
await client.close()
EOF

$ node prob.ts
[ true, false ]
[ 14, 200 ]
```

```mistakes
- **Searching right after ft.create.** Wait for percent_indexed in ft.info, as in the shell.
- **Passing a vector as a number array to search.** It must be the packed bytes, a Buffer.
- **Forgetting DIALECT 2 for vector queries.** Pass it in the options.
```

## Practice

```quiz
id: sa-search
question: What does client.ft.search return?
options:
  - A flat array as in redis-cli
  - text: An object with total and documents, each with id and value
    correct: true
  - Only keys
  - A JSON string
explain: node-redis shapes the reply.
```

```quiz
id: sa-vector
question: How is the query vector passed to a KNN search in node-redis?
options:
  - As a number array
  - text: As a Buffer in PARAMS
    correct: true
  - Inside the query string
  - As a JSON string
explain: Packed float32 bytes.
```

```task
id: sa-cheapest
title: The cheapest in a category
goal: |
  In `~/app/node-redis`, write `cheapest.ts`: it creates (dropping any old one) an index `app:shop` over the `product:` hashes with `category` as TAG and `price` as sortable NUMERIC, waits for it, and prints the id of the cheapest `garden` product.
setup: |
  mkdir -p /home/learner/app/node-redis
  cd /home/learner/app/node-redis && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/node-redis/tsconfig.json
  rm -f /home/learner/app/node-redis/cheapest.ts
  redis-cli FT.DROPINDEX app:shop >/dev/null 2>&1 || true
  chown -R learner:learner /home/learner/app
hints:
  - "`await client.ft.search('app:shop', '@category:{garden}', { SORTBY: { BY: 'price', DIRECTION: 'ASC' }, LIMIT: { from: 0, size: 1 } })`"
checks:
  - name: it prints the cheapest garden product
    run: cd /home/learner/app/node-redis && got=$(node cheapest.ts); expected=$(redis-cli FT.SEARCH app:shop '@category:{garden}' SORTBY price ASC LIMIT 0 1 NOCONTENT | tail -1); test -n "$got" && test "$got" = "$expected" && echo match
    expect: match
  - name: it type-checks
    run: cd /home/learner/app/node-redis && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/node-redis
  cat > cheapest.ts <<'EOF'
  import { createClient, SCHEMA_FIELD_TYPE } from 'redis'

  const client = createClient()
  client.on('error', (err) => console.error('Redis error:', err.message))
  await client.connect()
  await client.ft.dropIndex('app:shop').catch(() => {})
  await client.ft.create('app:shop', {
    category: SCHEMA_FIELD_TYPE.TAG,
    price: { type: SCHEMA_FIELD_TYPE.NUMERIC, SORTABLE: true },
  }, { ON: 'HASH', PREFIX: 'product:' })
  while ((await client.ft.info('app:shop')).percent_indexed < 1) await new Promise((r) => setTimeout(r, 100))
  const r = await client.ft.search('app:shop', '@category:{garden}', { SORTBY: { BY: 'price', DIRECTION: 'ASC' }, LIMIT: { from: 0, size: 1 } })
  console.log(r.documents[0].id)
  await client.close()
  EOF
  node cheapest.ts
```
