---
id: write-through
title: Write-through, prefetching and write-behind
summary: "Keep Redis in step with the database on every write instead of loading it lazily. Prefetch the whole product table into hashes so reads never miss, update both stores with write-through, and take database writes off the request path with write-behind through a stream and a consumer group. Compare the consistency each pattern gives."
minutes: 40
objectives:
  - Prefetch a whole table into Redis hashes with pipelined writes, and serve every read from Redis
  - Update the database and the cache together with write-through
  - Explain the ordering problem with concurrent write-through writers, and how to guard against it
  - Build write-behind with a stream and a consumer group that batches database writes
  - Choose between cache-aside, write-through, prefetching and write-behind
sources:
  - title: "Prefetch cache with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/prefetch-cache/
  - title: "Prefetch cache in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/prefetch-cache/nodejs/
---

## Setup

The same shop database as in the previous lesson, in `~/app/caching`:

```console runnable
$ mkdir -p ~/app/caching && cd ~/app/caching && rm -f shop.db && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json

$ cat > db.ts <<'EOF'
import { DatabaseSync } from 'node:sqlite'

export type Product = { id: number, name: string, price: number, stock: number }

const db = new DatabaseSync(new URL('./shop.db', import.meta.url).pathname)
db.exec('CREATE TABLE IF NOT EXISTS products (id INTEGER PRIMARY KEY, name TEXT NOT NULL, price REAL NOT NULL, stock INTEGER NOT NULL)')
const { n } = db.prepare('SELECT COUNT(*) AS n FROM products').get() as { n: number }
if (n === 0) {
  const insert = db.prepare('INSERT INTO products VALUES (?, ?, ?, ?)')
  const kinds = ['lamp', 'desk', 'chair', 'mug', 'pen', 'shelf', 'rug', 'clock']
  db.exec('BEGIN')
  for (let id = 1; id <= 1000; id++) insert.run(id, `${kinds[id % kinds.length]} ${id}`, ((id * 37) % 9000) / 100 + 5, (id * 13) % 50)
  db.exec('COMMIT')
}

export const stats = { queries: 0 }
const latency = () => new Promise((resolve) => setTimeout(resolve, 20))

export async function findProduct(id: number): Promise<Product | undefined> {
  stats.queries++
  await latency()
  const row = db.prepare('SELECT id, name, price, stock FROM products WHERE id = ?').get(id)
  return row ? ({ ...row } as Product) : undefined
}

export async function savePrice(id: number, price: number): Promise<void> {
  stats.queries++
  await latency()
  db.prepare('UPDATE products SET price = ? WHERE id = ?').run(price, id)
}

export async function allProducts(): Promise<Product[]> {
  stats.queries++
  await latency()
  return db.prepare('SELECT id, name, price, stock FROM products ORDER BY id').all().map((row) => ({ ...row }) as Product)
}

export async function savePrices(changes: Array<{ id: number, price: number }>): Promise<void> {
  stats.queries++
  await latency()
  const update = db.prepare('UPDATE products SET price = ? WHERE id = ?')
  db.exec('BEGIN')
  for (const { id, price } of changes) update.run(price, id)
  db.exec('COMMIT')
}
EOF
```

## Prefetching the table

Cache-aside loads data when it is first asked for, so the first read of every key is slow and a cold cache after a restart sends a wave of misses to the database. A **prefetch cache** loads everything in advance: the application, or a pipeline fed by the database's change log, copies the whole dataset into Redis and keeps it there. Reads never go to the database.

Each product becomes a hash ([[hashes]]), so single fields can be read and updated:

```console runnable
$ cat > store.ts <<'EOF'
import { createClient } from 'redis'
import { allProducts, savePrice, type Product } from './db.ts'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const key = (id: number) => `shop:product:${id}`

export async function prefetch(): Promise<number> {
  const products = await allProducts()
  await Promise.all(products.map((p) => redis.hSet(key(p.id), { name: p.name, price: p.price, stock: p.stock })))
  return products.length
}

export async function readProduct(id: number): Promise<Product | null> {
  const h = await redis.hGetAll(key(id))
  if (!h.name) return null
  return { id, name: h.name, price: Number(h.price), stock: Number(h.stock) }
}

export async function writePrice(id: number, price: number): Promise<void> {
  await savePrice(id, price)
  await redis.hSet(key(id), 'price', price)
}
EOF

$ cat > prefetch.ts <<'EOF'
import { stats } from './db.ts'
import { prefetch, readProduct, redis } from './store.ts'

let start = Date.now()
const count = await prefetch()
console.log(`prefetched ${count} products in ${Date.now() - start} ms, ${stats.queries} query`)

stats.queries = 0
start = Date.now()
for (let i = 0; i < 1000; i++) await readProduct(((i * 7) % 1000) + 1)
console.log(`1000 reads in ${Date.now() - start} ms, ${stats.queries} queries`)
await redis.close()
EOF

$ node prefetch.ts
prefetched 1000 products in 123 ms, 1 query
1000 reads in 1184 ms, 0 queries

$ redis-cli --scan --pattern 'shop:product:*' | wc -l
1000

$ redis-cli HGETALL shop:product:42
1) "name"
2) "chair 42"
3) "price"
4) "20.54"
5) "stock"
6) "46"
```

One query read the table, and the 1,000 `HSET`s issued with `Promise.all` went out pipelined ([[pipelining]]), so the whole load took about a tenth of a second. After that, 1,000 reads cost no database queries at all: each is one round trip to Redis, around a millisecond here, against 20 ms for every database query. The entries have no TTL: they are a complete copy, not a sample of recent reads, so they must be kept in step on every change instead of expiring. Rerunning `prefetch()` after a restart, or periodically, repairs any drift.

At larger scale the copy is fed from the database's change stream instead of from application code, so writes made by other systems reach Redis too; Redis Data Integration is Redis's product for that.

## Write-through

With a full copy, deleting a key on update would leave a hole. **Write-through** writes the new value to both stores in the same request, which is what `writePrice` does: the database first, then the hash field.

```console runnable
$ cat > reprice.ts <<'EOF'
import { stats } from './db.ts'
import { readProduct, writePrice, redis } from './store.ts'

await writePrice(42, 19.99)
console.log('read after write:', (await readProduct(42))?.price, `(${stats.queries} query, the write)`)
await redis.close()
EOF

$ node reprice.ts
read after write: 19.99 (1 query, the write)
```

The read straight after the write saw the new price, and the only query was the write itself. The cost moved to writes, which now touch two stores.

Write-through has the ordering problem that made cache-aside delete instead of set. Two requests change the same price; the database applies A then B, but the cache receives B then A and keeps the older value. Guard against it by serialising writes per key (one worker owns each product), or by having the database assign each row a version and updating the cache only with a newer one, a compare in a Lua script or function ([[lua-scripting]]). Without a guard, a periodic re-prefetch bounds how long such a mistake lasts.

## Write-behind

**Write-behind**, or write-back, goes further: the request writes only Redis, and the database is updated later, in batches. Writes become as fast as Redis, and many changes to the database are combined into one transaction. The changes must not be lost on the way, so they go into a stream ([[streams]]) in the same transaction as the cache update, and a worker reads them through a consumer group ([[consumer-groups]]), acknowledging each batch only after the database has committed it:

```console runnable
$ cat > behind.ts <<'EOF'
import { savePrices, findProduct, stats } from './db.ts'
import { readProduct, redis } from './store.ts'

async function writePriceBehind(id: number, price: number): Promise<void> {
  await redis.multi()
    .hSet(`shop:product:${id}`, 'price', price)
    .xAdd('shop:changes', '*', { id: String(id), price: String(price) })
    .exec()
}

type Change = { id: string, message: Record<string, string> }

async function flush(): Promise<number> {
  const batch = await redis.xReadGroup('db-writer', 'worker-1', { key: 'shop:changes', id: '>' }, { COUNT: 1000 })
  const messages = (batch as unknown as Array<{ messages: Change[] }> | null)?.[0]?.messages ?? []
  if (messages.length === 0) return 0
  await savePrices(messages.map((m) => ({ id: Number(m.message.id), price: Number(m.message.price) })))
  await redis.xAck('shop:changes', 'db-writer', messages.map((m) => m.id))
  return messages.length
}

await redis.del('shop:changes')
await redis.xGroupCreate('shop:changes', 'db-writer', '0', { MKSTREAM: true })

const start = Date.now()
for (let id = 1; id <= 50; id++) await writePriceBehind(id, 9.5)
console.log(`50 writes in ${Date.now() - start} ms, ${stats.queries} queries`)
console.log('redis now:', (await readProduct(10))?.price, ' database now:', (await findProduct(10))?.price)

stats.queries = 0
console.log('flushed', await flush(), 'changes in', stats.queries, 'query')
console.log('database now:', (await findProduct(10))?.price)
await redis.close()
EOF

$ node behind.ts
50 writes in 77 ms, 0 queries
redis now: 9.5  database now: 8.7
flushed 50 changes in 1 query
database now: 9.5

$ redis-cli XINFO GROUPS shop:changes | grep -A1 -x 'pending'
pending
0

$ tsc -p . && echo types ok
types ok
```

`xReadGroup`'s reply is loosely typed in node-redis, so `flush` states its shape with the `Change` type: one entry per stream, each with its messages. Fifty price changes took a few tens of milliseconds and no queries; Redis served the new price at once while the database still had the old one. The worker then applied all 50 in one transaction and acknowledged them; nothing is pending. Had the worker crashed between `savePrices` and `xAck`, the 50 entries would still be pending and would be delivered again, and since setting a price is idempotent, applying them twice is harmless.

The price of write-behind is that the database lags, and anything that reads the database directly, such as reports or other services, sees old data until the worker catches up. If Redis loses data before the flush, so does the system, so write-behind needs Redis persistence turned on; the persistence module covers the options.

## Choosing a pattern

| | Reads | Writes | The database is | Fits |
|---|---|---|---|---|
| Cache-aside | First read of a key misses | Database, then delete the key | Always current | Most read-heavy data |
| Prefetch | Never miss | Database and Redis together | Always current | A dataset small enough to copy whole, read constantly |
| Write-through | Never miss for written keys | Database and Redis together | Always current | Data read right after it is written |
| Write-behind | Never miss for written keys | Redis now, database later in batches | Behind by the flush interval | Very high write rates that can tolerate a lagging database |

```mistakes
- **A TTL on a prefetched copy.** Entries vanish and reads miss; a full copy is kept in step instead.
- **Write-through with concurrent writers and no guard.** The cache can keep an older value than the database.
- **Write-behind without a durable queue.** A plain in-memory buffer loses changes when the process dies; use a stream with a consumer group and acknowledge after the commit.
- **Acknowledging before the database commit.** A crash in between loses the batch.
```

## Practice

```quiz
id: wt-prefetch
question: What does a prefetch cache do that cache-aside does not?
options:
  - It uses TTLs
  - text: It loads the whole dataset in advance, so reads never miss
    correct: true
  - It deletes keys on write
  - It reads the database on every request
explain: It must be kept in step on every change instead.
```

```quiz
id: wt-order
question: Two write-through requests update the same key. What can go wrong without a guard?
options:
  - Nothing
  - text: The cache can end up with the older value if the cache writes arrive in the other order
    correct: true
  - The database rejects one
  - Both values are kept
explain: Serialise writes per key, or compare versions.
```

```quiz
id: wt-behind-ack
question: In the write-behind worker, when is XACK sent?
options:
  - Before reading the batch
  - Before the database write
  - text: After the database has committed the batch
    correct: true
  - Never
explain: A crash before the ack leaves the entries pending, so they are delivered again.
```

```quiz
id: wt-behind-cost
question: What does write-behind give up?
options:
  - Fast reads
  - text: An always-current database; it lags until the worker flushes
    correct: true
  - Batching
  - Durability of reads
explain: Readers of the database see old data until then.
```

```task
id: wt-index
title: Prefetch a price index
goal: |
  `~/app/caching` holds this lesson's `db.ts`. Write `index.ts` there: it reads every product with a single `allProducts()` call, writes a sorted set `shop:by-price` with each product's id as the member and its price as the score (all writes pipelined), and prints the number of members in the set followed by the number of database queries used, separated by a space. It must print `1000 1`.
setup: |
  mkdir -p /home/learner/app/caching
  cd /home/learner/app/caching
  rm -f shop.db
  echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
  cat > db.ts <<'EOF'
  import { DatabaseSync } from 'node:sqlite'

  export type Product = { id: number, name: string, price: number, stock: number }

  const db = new DatabaseSync(new URL('./shop.db', import.meta.url).pathname)
  db.exec('CREATE TABLE IF NOT EXISTS products (id INTEGER PRIMARY KEY, name TEXT NOT NULL, price REAL NOT NULL, stock INTEGER NOT NULL)')
  const { n } = db.prepare('SELECT COUNT(*) AS n FROM products').get() as { n: number }
  if (n === 0) {
    const insert = db.prepare('INSERT INTO products VALUES (?, ?, ?, ?)')
    const kinds = ['lamp', 'desk', 'chair', 'mug', 'pen', 'shelf', 'rug', 'clock']
    db.exec('BEGIN')
    for (let id = 1; id <= 1000; id++) insert.run(id, `${kinds[id % kinds.length]} ${id}`, ((id * 37) % 9000) / 100 + 5, (id * 13) % 50)
    db.exec('COMMIT')
  }

  export const stats = { queries: 0 }
  const latency = () => new Promise((resolve) => setTimeout(resolve, 20))

  export async function findProduct(id: number): Promise<Product | undefined> {
    stats.queries++
    await latency()
    const row = db.prepare('SELECT id, name, price, stock FROM products WHERE id = ?').get(id)
    return row ? ({ ...row } as Product) : undefined
  }

  export async function savePrice(id: number, price: number): Promise<void> {
    stats.queries++
    await latency()
    db.prepare('UPDATE products SET price = ? WHERE id = ?').run(price, id)
  }

  export async function allProducts(): Promise<Product[]> {
    stats.queries++
    await latency()
    return db.prepare('SELECT id, name, price, stock FROM products ORDER BY id').all().map((row) => ({ ...row }) as Product)
  }

  export async function savePrices(changes: Array<{ id: number, price: number }>): Promise<void> {
    stats.queries++
    await latency()
    const update = db.prepare('UPDATE products SET price = ? WHERE id = ?')
    db.exec('BEGIN')
    for (const { id, price } of changes) update.run(price, id)
    db.exec('COMMIT')
  }
  EOF
  rm -f index.ts
  chown -R learner:learner /home/learner/app
  redis-cli DEL shop:by-price >/dev/null
hints:
  - "`await Promise.all(products.map((p) => redis.zAdd('shop:by-price', { score: p.price, value: String(p.id) })))`"
  - "`import { allProducts, stats } from './db.ts'` and print `stats.queries`."
checks:
  - name: it prints the count and one query
    run: cd /home/learner/app/caching && redis-cli DEL shop:by-price > /dev/null && node index.ts
    expect: 1000 1
  - name: the cheapest product is first
    run: redis-cli ZRANGE shop:by-price 0 0 WITHSCORES
    expect: |
      973
      5.01
  - name: it type-checks
    run: cd /home/learner/app/caching && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/caching
  cat > index.ts <<'EOF'
  import { createClient } from 'redis'
  import { allProducts, stats } from './db.ts'

  const redis = createClient()
  redis.on('error', (err) => console.error('Redis error:', err.message))
  await redis.connect()
  const products = await allProducts()
  await Promise.all(products.map((p) => redis.zAdd('shop:by-price', { score: p.price, value: String(p.id) })))
  console.log(await redis.zCard('shop:by-price'), stats.queries)
  await redis.close()
  EOF
  node index.ts
```
