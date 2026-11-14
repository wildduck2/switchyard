---
id: node-redis-cache
title: Client-side caching in node-redis
summary: "Turn on node-redis's built-in client-side cache with the clientSideCache option over RESP3, see repeated reads served from memory and an invalidation drop a stale entry, size the cache with maxEntries, ttl and an eviction policy, read its hit statistics, and know which commands it caches."
minutes: 30
objectives:
  - 'Enable the cache with `clientSideCache` and `RESP: 3`'
  - Show with `INFO commandstats` that cached reads never reach the server
  - Watch an invalidation remove an entry, and the next read fetch the new value
  - Size the cache with `maxEntries`, `ttl` and `evictPolicy`, and read `stats()`
  - Know what the cache stores and what it never stores
sources:
  - title: "Client-side caching introduction"
    url: https://redis.io/docs/latest/develop/clients/client-side-caching/
  - title: "node-redis guide"
    url: https://redis.io/docs/latest/develop/clients/nodejs/
---

## Setup

```console runnable
$ mkdir -p ~/app/node-redis && cd ~/app/node-redis && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > tsconfig.json
```

## The built-in cache

node-redis ([[node-redis]]) implements the whole protocol from the last two lessons: it turns on `CLIENT TRACKING`, keeps replies in a local map, and drops entries as `invalidate` pushes arrive. It needs RESP3, since the pushes come on the same connection. A `BasicClientSideCache` object holds the cache and exposes its statistics:

```console runnable
$ cat > cached.ts <<'EOF'
import { createClient, BasicClientSideCache } from 'redis'

const cache = new BasicClientSideCache({ maxEntries: 1000, ttl: 0, evictPolicy: 'LRU' })
const client = createClient({ RESP: 3, clientSideCache: cache })
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const writer = createClient()
writer.on('error', (err) => console.error('Redis error:', err.message))
await writer.connect()
await writer.set('app:price', '10')
await writer.configResetStat()

for (let i = 0; i < 5; i++) console.log('read', await client.get('app:price'))
console.log('entries', cache.size())

await writer.set('app:price', '12')
await new Promise((resolve) => setTimeout(resolve, 50))
console.log('entries after the write', cache.size())
console.log('read', await client.get('app:price'))

const stats = cache.stats()
console.log('hits', stats.hitCount, 'misses', stats.missCount)
const commandstats = await writer.info('commandstats')
console.log(commandstats.split('\r\n').find((line) => line.startsWith('cmdstat_get:')))

const me = await client.sendCommand(['CLIENT', 'INFO']) as string
console.log(me.match(/flags=\S+/)?.[0], me.match(/redir=\S+/)?.[0])
await client.close()
await writer.close()
EOF

$ node cached.ts
read 10
read 10
read 10
read 10
read 10
entries 1
entries after the write 0
read 12
hits 4 misses 2
cmdstat_get:calls=2,usec=16,usec_per_call=8.00,rejected_calls=0,failed_calls=0
flags=t redir=0

$ tsc -p . && echo types ok
types ok
```

Six reads, but the server counted two `GET` calls: the first read missed and fetched, the next four were **hits** served from memory, and after the writer changed the key the invalidation removed the entry (`entries after the write 0`), so the sixth read missed and fetched `12`. `CONFIG RESETSTAT` zeroed the counters first, so the `commandstats` line counts only this run. The short wait gives the push time to arrive; a real application has no need for it, since the next read after the push simply misses.

The last line is the client's own `CLIENT INFO`: flag `t`, tracking in the default mode, with `redir=0`, no redirect, since the pushes come on the connection itself. `CLIENT INFO` has no key, so it was not cached.

## Sizing the cache

The options of `BasicClientSideCache` (or a plain object passed as `clientSideCache`) bound the cache:

| Option | Meaning |
|---|---|
| `maxEntries` | Most entries kept; 0 means no limit |
| `ttl` | Milliseconds an entry lives, as a safety net; 0 means until invalidated |
| `evictPolicy` | `'LRU'` drops the least recently used entry when full, `'FIFO'` the oldest |
| `recordStats` | Whether to count hits, misses and evictions (default true) |

```console runnable
$ cat > bounded.ts <<'EOF'
import { createClient, BasicClientSideCache } from 'redis'

const cache = new BasicClientSideCache({ maxEntries: 3, ttl: 200, evictPolicy: 'LRU' })
const client = createClient({ RESP: 3, clientSideCache: cache })
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

for (const id of [1, 2, 3, 4, 5]) await client.hGetAll(`user:${id}`)
console.log('entries', cache.size(), 'evictions', cache.stats().evictionCount)

await client.hGetAll('user:5')
await new Promise((resolve) => setTimeout(resolve, 300))
await client.hGetAll('user:5')
const stats = cache.stats()
console.log('hits', stats.hitCount, 'misses', stats.missCount)
await client.close()
EOF

$ node bounded.ts
entries 3 evictions 2
hits 1 misses 6
```

Five different users into a cache of three evicted two. Reading `user:5` again was a hit; 300 ms later its 200 ms TTL had passed, so the last read missed. Hit rate is the number to watch in production: `stats.hitRate()` gives it directly. A low one means the cache holds the wrong keys or is too small.

## What gets cached

The cache keys entries by the command and its arguments, so `client.get('k')` and `client.hGetAll('k')` are separate entries, and each records the keys it read so an invalidation of any of them removes it. node-redis decides from the metadata the server reports for each command in `COMMAND DOCS`: a command is cached when it is flagged `readonly`, has keys, does not block, is not a script runner like `FCALL_RO`, and has no `nondeterministic_output` tip. So `GET`, `HGETALL`, `SMEMBERS` and `JSON.GET` are cached; writes, keyless commands, `BLPOP`, and `TTL`, whose answer changes with time, always go to the server. Commands in a `multi()` bypass the cache, and so does a client view from `withTypeMapping`, since its replies have a different shape.

Some things to keep in mind:

- A pool made with `createClientPool` takes a `BasicPooledClientSideCache` instead, shared by its connections.
- When the connection drops, node-redis empties the cache, as the previous lesson requires.
- `cache.clear()` empties it by hand, for instance after a deploy that changed how values are encoded.

```mistakes
- **Turning on clientSideCache without RESP: 3.** The cache needs push messages.
- **Caching keys that change on every request.** Every read becomes a miss plus an invalidation; the cache only adds work.
- **Leaving maxEntries at 0 for an unbounded keyspace.** The cache grows with every distinct key read.
- **Never looking at stats().** Without the hit rate there is no telling whether the cache helps.
```

## Practice

```quiz
id: nc-resp
question: Why does node-redis's client-side cache require RESP3?
options:
  - For typed replies
  - text: Invalidations arrive as push messages on the same connection
    correct: true
  - For HELLO authentication
  - It does not
explain: RESP2 would need a separate redirect connection.
```

```quiz
id: nc-calls
question: A cached client reads one unchanged key 100 times. About how many GET calls does the server see?
options:
  - "100"
  - "50"
  - text: "1"
    correct: true
  - "0"
explain: The first read misses and fetches; the rest are hits.
```

```quiz
id: nc-multi
question: Which of these does the cache serve from memory?
options:
  - A SET
  - A TTL
  - text: A repeated HGETALL of an unchanged key
    correct: true
  - A GET inside multi()
explain: Only read-only keyed commands outside transactions are cached.
```

```task
id: nc-profile
title: A cached profile reader
goal: |
  In `~/app/node-redis`, write `profiles.ts`: it creates a node-redis client with a `BasicClientSideCache` of at most 100 entries over RESP3, reads the hash `user:7` with `hGetAll` 10 times, then prints the cache's hit count and miss count separated by a space. It must print `9 1`, and `tsc -p .` must pass.
setup: |
  mkdir -p /home/learner/app/node-redis
  cd /home/learner/app/node-redis && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/node-redis/tsconfig.json
  rm -f /home/learner/app/node-redis/profiles.ts
  chown -R learner:learner /home/learner/app
hints:
  - "`const cache = new BasicClientSideCache({ maxEntries: 100 })` and `createClient({ RESP: 3, clientSideCache: cache })`"
  - "`const s = cache.stats(); console.log(s.hitCount, s.missCount)`"
checks:
  - name: nine hits and one miss
    run: cd /home/learner/app/node-redis && node profiles.ts
    expect: "9 1"
  - name: it uses the built-in cache
    run: grep -c 'clientSideCache' /home/learner/app/node-redis/profiles.ts
    expect: "1"
  - name: it type-checks
    run: cd /home/learner/app/node-redis && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/node-redis
  cat > profiles.ts <<'EOF'
  import { createClient, BasicClientSideCache } from 'redis'

  const cache = new BasicClientSideCache({ maxEntries: 100 })
  const client = createClient({ RESP: 3, clientSideCache: cache })
  client.on('error', (err) => console.error('Redis error:', err.message))
  await client.connect()
  for (let i = 0; i < 10; i++) await client.hGetAll('user:7')
  const s = cache.stats()
  console.log(s.hitCount, s.missCount)
  await client.close()
  EOF
  node profiles.ts
```
