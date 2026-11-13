---
id: cache-aside
title: Cache-aside
summary: "Put Redis in front of a slow database with the cache-aside pattern: read the cache, fall back to the database on a miss, and store the result with a TTL. Measure the queries it saves, add TTL jitter and negative caching, invalidate on writes in the right order, and stop a cache stampede with a short Redis lock."
minutes: 45
objectives:
  - Build a cache-aside read path in TypeScript over a SQLite database
  - Measure hits, misses and database queries saved
  - Add TTL jitter, and cache "not found" with a short TTL
  - Invalidate on writes by deleting the key after the database commit, and explain why that order
  - Stop a stampede on a cold key with a `SET NX PX` lock
sources:
  - title: "Redis use cases"
    url: https://redis.io/docs/latest/develop/use-cases/
  - title: "Cache-aside with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/cache-aside/
  - title: "Cache-aside in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/cache-aside/nodejs/
---

## The application

This module puts Redis in front of a real database. `~/app/caching/db.ts` keeps a shop's 1,000 products in SQLite, through Node's built-in `node:sqlite`, and makes every call wait 20 ms, standing in for a database on another machine under load. It counts its calls in `stats.queries`. `findProduct` and `savePrice` work on one product, `allProducts` reads them all, and `savePrices` applies a batch of price changes in one transaction:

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

`rm -f shop.db` starts from a fresh database each time this setup runs; `db.ts` creates and fills it on first use. Imports between local files name the `.ts` file, which Node needs to run TypeScript directly; `allowImportingTsExtensions` lets `tsc` accept that.

## The pattern

**Cache-aside**, or lazy loading, keeps the application in charge. On a read it asks Redis first; on a **hit** it returns the cached copy; on a **miss** it queries the database, stores the result in Redis with a TTL, and returns it. The database stays the source of truth, and Redis holds only what has been read recently:

```console runnable
$ cat > cache.ts <<'EOF'
import { createClient } from 'redis'
import { findProduct, savePrice, type Product } from './db.ts'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const TTL = 300

export async function getProduct(id: number): Promise<Product | null> {
  const key = `cache:product:${id}`
  const cached = await redis.get(key)
  if (cached !== null) return JSON.parse(cached) as Product | null

  const product = (await findProduct(id)) ?? null
  const ttl = product ? TTL + Math.floor(Math.random() * 60) : 30
  await redis.set(key, JSON.stringify(product), { expiration: { type: 'EX', value: ttl } })
  return product
}

export async function updatePrice(id: number, price: number): Promise<void> {
  await savePrice(id, price)
  await redis.del(`cache:product:${id}`)
}
EOF
```

Three details in `getProduct` matter in production:

- **TTL jitter.** Each entry lives 300 seconds plus up to a minute at random. Without it, keys loaded together, such as after a deploy, expire together and send a burst of misses to the database.
- **Negative caching.** A missing product is cached too, as the JSON `null`, but only for 30 seconds. Otherwise every request for a product that does not exist, say from a crawler, reaches the database.
- **A key prefix of its own,** `cache:product:`, so cached copies are never mistaken for data that lives only in Redis, and can be found and cleared with `SCAN`.

## Measuring it

Read 20 popular products ten times each, first straight from the database, then through the cache:

```console runnable
$ cat > bench.ts <<'EOF'
import { findProduct, stats } from './db.ts'
import { getProduct, redis } from './cache.ts'

const ids = Array.from({ length: 200 }, (_, i) => (i % 20) + 1)

let start = Date.now()
for (const id of ids) await findProduct(id)
console.log(`database only: ${ids.length} reads, ${stats.queries} queries, ${Date.now() - start} ms`)

stats.queries = 0
start = Date.now()
for (const id of ids) await getProduct(id)
console.log(`cache-aside:   ${ids.length} reads, ${stats.queries} queries, ${Date.now() - start} ms`)
await redis.close()
EOF

$ redis-cli --scan --pattern 'cache:product:*' | xargs -r redis-cli UNLINK > /dev/null; node bench.ts
database only: 200 reads, 200 queries, 4387 ms
cache-aside:   200 reads, 20 queries, 563 ms

$ redis-cli GET cache:product:7
"{\"id\":7,\"name\":\"clock 7\",\"price\":7.59,\"stock\":41}"

$ redis-cli TTL cache:product:7
(integer) 356
```

The first line clears old cache entries, so the run starts cold. Through the cache, only the first read of each of the 20 products reached the database: 20 queries instead of 200, in a small fraction of the time, most of it spent on those 20 misses. The cached copy is the product as JSON, with a TTL between 300 and 360 seconds.

A string of JSON is the simplest cache entry. A hash ([[hashes]]) lets a reader fetch single fields, and a JSON document ([[json]]) can be updated in place; for an entry that is always read and replaced whole, a string is enough.

## Writes: delete after the commit

When a price changes, the cached copy is wrong. `updatePrice` writes the database first and then **deletes** the cache key; the next read misses and loads the new value:

```console runnable
$ cat > update.ts <<'EOF'
import { savePrice } from './db.ts'
import { getProduct, updatePrice, redis } from './cache.ts'

console.log('cached     ', (await getProduct(7))?.price)
await savePrice(7, 8.49)
console.log('db changed ', (await getProduct(7))?.price, '(stale: the cache was not told)')
await updatePrice(7, 8.99)
console.log('invalidated', (await getProduct(7))?.price)
await redis.close()
EOF

$ node update.ts
cached      7.59
db changed  7.59 (stale: the cache was not told)
invalidated 8.99
```

Changing the database behind the cache's back left a stale price until the TTL ran out; `updatePrice` fixed it. Two choices in `updatePrice` are deliberate:

- **Delete rather than set.** Writing the new value into the cache risks two concurrent updates leaving the older one in Redis. A delete is idempotent; the next reader loads whatever the database holds.
- **Database first, then delete.** Deleting first leaves a gap: a reader can miss, load the old row and put it back in the cache before the database write lands, and that stale copy stays for a full TTL.

Even in that order a rare race remains (a reader loads the old row just before the commit and writes it back just after the delete), which is why the TTL stays as a bound on staleness. The System Design course's cache patterns module covers these trade-offs at length; [[client-side-caching]] adds a second, in-process tier with server-driven invalidation.

## The stampede

When a popular key expires, every request that arrives before it is reloaded misses at once and runs the same query. Here 100 concurrent requests hit a cold product:

```console runnable
$ cat > stampede.ts <<'EOF'
import { findProduct, stats, type Product } from './db.ts'
import { getProduct, redis } from './cache.ts'

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

async function getProductLocked(id: number): Promise<Product | null> {
  const key = `cache:product:${id}`
  for (let attempt = 0; attempt < 40; attempt++) {
    const cached = await redis.get(key)
    if (cached !== null) return JSON.parse(cached) as Product | null
    const lock = await redis.set(`lock:${key}`, '1', { condition: 'NX', expiration: { type: 'PX', value: 2000 } })
    if (lock === 'OK') {
      try {
        const product = (await findProduct(id)) ?? null
        await redis.set(key, JSON.stringify(product), { expiration: { type: 'EX', value: 300 } })
        return product
      } finally {
        await redis.del(`lock:${key}`)
      }
    }
    await sleep(25)
  }
  return (await findProduct(id)) ?? null
}

await redis.del('cache:product:77')
await Promise.all(Array.from({ length: 100 }, () => getProduct(77)))
console.log('plain cache-aside, database queries:', stats.queries)

await redis.del('cache:product:77')
stats.queries = 0
await Promise.all(Array.from({ length: 100 }, () => getProductLocked(77)))
console.log('with a lock, database queries:      ', stats.queries)
await redis.close()
EOF

$ node stampede.ts
plain cache-aside, database queries: 100
with a lock, database queries:       1

$ tsc -p . && echo types ok
types ok
```

`getProductLocked` lets one caller rebuild the entry. Whoever wins `SET lock:... NX PX 2000` queries the database; the others wait 25 ms and look in the cache again. The lock expires by itself after 2 seconds in case its holder crashes, and a caller that waits too long goes to the database rather than fail. One query instead of 100.

The lock lives in Redis, so it works across every application server, not just within one process. Other fixes for the same problem: refresh hot keys shortly before they expire, or serve the stale value while one caller reloads it. The System Design course's module on the stampede compares them.

```mistakes
- **Deleting the cache before writing the database.** A concurrent reader can put the old value back for a whole TTL.
- **Updating the cache with the new value on writes.** Concurrent writers can leave the older value cached; delete instead.
- **Every key with the same TTL.** Keys loaded together expire together; add jitter.
- **Not caching misses.** Requests for missing rows all reach the database.
- **No TTL as a backstop.** Any missed invalidation then lasts forever.
```

## Practice

```quiz
id: ca-miss
question: In cache-aside, who loads the database row into Redis on a miss?
options:
  - Redis, automatically
  - text: The application, after querying the database
    correct: true
  - A background job
  - The database
explain: The application is in charge of both stores.
```

```quiz
id: ca-order
question: Why delete the cache key after the database write, not before?
options:
  - It is faster
  - text: Deleting first lets a concurrent reader cache the old row again before the write lands
    correct: true
  - Redis requires it
  - To keep the TTL
explain: The stale copy would then live a full TTL.
```

```quiz
id: ca-jitter
question: Why add random jitter to cache TTLs?
options:
  - To save memory
  - text: So entries loaded together do not all expire together and hit the database at once
    correct: true
  - Redis needs unique TTLs
  - To defeat client-side caching
explain: Synchronised expiry creates bursts of misses.
```

```quiz
id: ca-stampede
question: 100 requests miss the same cold key at once. What does a SET NX PX lock change?
options:
  - Nothing
  - text: Only the lock holder queries the database; the rest wait and read the cache
    correct: true
  - All 100 query, but faster
  - The key never expires
explain: The PX bound frees the lock if its holder dies.
```

```quiz
id: ca-negative
question: Why cache a "not found" result for a short time?
options:
  - It is required
  - text: So repeated requests for a missing row stop reaching the database
    correct: true
  - To delete the row later
  - To count misses
explain: A short TTL lets a newly created row appear soon.
```

```task
id: ca-users
title: Cache-aside for one more read
goal: |
  `~/app/caching` holds `db.ts` from this lesson. Write `cached-price.ts` there, exporting `async function cachedPrice(id: number): Promise<number | null>`: it reads `cache:price:<id>` from Redis; on a miss it calls `findProduct(id)` from `./db.ts`, stores the price (or the string `null` for a missing product) with a TTL between 60 and 120 seconds, and returns it. It must also export the connected client as `redis`. The provided `check-price.ts` must print `200 reads, 10 queries`.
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
  cat > check-price.ts <<'EOF'
  import { stats } from './db.ts'
  import { cachedPrice, redis } from './cached-price.ts'

  const pool = [1, 2, 3, 4, 5, 2001, 2002, 2003, 2004, 2005]
  const ids = Array.from({ length: 200 }, (_, i) => pool[i % pool.length])
  for (const id of ids) await cachedPrice(id)
  console.log(`${ids.length} reads, ${stats.queries} queries`)
  await redis.close()
  EOF
  rm -f cached-price.ts
  chown -R learner:learner /home/learner/app
  redis-cli --scan --pattern 'cache:price:*' | xargs -r redis-cli UNLINK >/dev/null
hints:
  - "Copy the shape of `getProduct`: `GET`, then on `null` call `findProduct` and `SET ... EX`."
  - "Store `String(product?.price ?? null)` and parse it back with `cached === 'null' ? null : Number(cached)`."
checks:
  - name: ten queries for 200 reads
    run: cd /home/learner/app/caching && redis-cli --scan --pattern 'cache:price:*' | xargs -r redis-cli UNLINK > /dev/null && node check-price.ts
    expect: 200 reads, 10 queries
  - name: a price is cached with a TTL
    run: t=$(redis-cli TTL cache:price:1); [ "$t" -ge 50 ] && [ "$t" -le 120 ] && redis-cli GET cache:price:1
    expect: "5.37"
  - name: a missing product is cached as null
    run: redis-cli GET cache:price:2001
    expect: "null"
  - name: it type-checks
    run: cd /home/learner/app/caching && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/caching
  cat > cached-price.ts <<'EOF'
  import { createClient } from 'redis'
  import { findProduct } from './db.ts'

  export const redis = createClient()
  redis.on('error', (err) => console.error('Redis error:', err.message))
  await redis.connect()

  export async function cachedPrice(id: number): Promise<number | null> {
    const key = `cache:price:${id}`
    const cached = await redis.get(key)
    if (cached !== null) return cached === 'null' ? null : Number(cached)
    const price = (await findProduct(id))?.price ?? null
    await redis.set(key, String(price), { expiration: { type: 'EX', value: 60 + Math.floor(Math.random() * 60) } })
    return price
  }
  EOF
  node check-price.ts
```
