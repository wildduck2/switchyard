---
id: sliding-window
title: Sliding windows
summary: "Close the fixed window's boundary burst. Build an exact sliding-log limiter on a sorted set, run atomically as a typed node-redis script that reads the server's clock, then the sliding-counter approximation that needs two counters instead of one entry per request, and compare their memory."
minutes: 35
objectives:
  - Build a sliding-log limiter on a sorted set, atomic in one script
  - Use the server's clock with `TIME` so every application server agrees
  - Build the sliding-counter approximation from two fixed windows
  - Compare the accuracy and memory of the two
sources:
  - title: "Rate limiter with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/rate-limiter/
  - title: "Sorted sets"
    url: https://redis.io/docs/latest/develop/data-types/sorted-sets/
---

## Setup

```console runnable
$ mkdir -p ~/app/limits && cd ~/app/limits && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## The sliding log

A **sliding window** asks, at every request, "how many requests in the last 10 seconds?", not "in the current 10-second period?". There is no boundary to burst across.

The exact version keeps a **log**: a sorted set ([[sorted-sets]]) per client whose members are its requests, scored by their time in milliseconds. Each request:

1. removes the entries older than the window, with `ZREMRANGEBYSCORE`,
2. counts what is left, with `ZCARD`,
3. if under the limit, adds itself with `ZADD`, and refreshes the key's expiry so an idle client's log disappears.

The steps must run as one unit, or two concurrent requests could both count 4 and both add themselves. A Lua script ([[lua-scripting]]) makes them atomic, and it reads the time from the server with `TIME`, so application servers with slightly different clocks still agree:

```console runnable
$ cat > sliding.ts <<'EOF'
import { createClient, defineScript } from 'redis'
import { randomUUID } from 'node:crypto'

const slidingLog = defineScript({
  SCRIPT: `
    local t = redis.call('TIME')
    local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
    local window, limit = tonumber(ARGV[1]), tonumber(ARGV[2])
    redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now - window)
    local count = redis.call('ZCARD', KEYS[1])
    if count < limit then
      redis.call('ZADD', KEYS[1], now, ARGV[3])
      redis.call('PEXPIRE', KEYS[1], window)
      return {1, limit - count - 1}
    end
    local oldest = redis.call('ZRANGE', KEYS[1], 0, 0, 'WITHSCORES')
    return {0, tonumber(oldest[2]) + window - now}`,
  NUMBER_OF_KEYS: 1,
  parseCommand(parser, key: string, windowMs: number, limit: number) {
    parser.pushKey(key)
    parser.push(String(windowMs), String(limit), randomUUID())
  },
  transformReply: undefined as unknown as () => [number, number],
})

export const redis = createClient({ scripts: { slidingLog } })
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

export async function slidingWindow(id: string, limit: number, windowMs: number) {
  const [allowed, n] = await redis.slidingLog(`rl:log:${id}`, windowMs, limit)
  return allowed === 1 ? { allowed: true, remaining: n, retryAfterMs: 0 } : { allowed: false, remaining: 0, retryAfterMs: n }
}
EOF
```

`defineScript` ([[node-redis]]) turns the script into a typed method, `redis.slidingLog`, that calls it by its SHA1 hash. Each request's member is a random UUID, so two requests in the same millisecond are still two entries. When the log is full, the script returns how long until its oldest entry leaves the window, the exact retry time.

## The burst, refused

The same pattern that slipped 9 requests past the fixed window:

```console runnable
$ cat > burst-log.ts <<'EOF'
import { slidingWindow, redis } from './sliding.ts'

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))
await redis.del('rl:log:burst')
let allowed = 0
await slidingWindow('burst', 5, 1000)
await sleep(900)
for (let i = 0; i < 4; i++) if ((await slidingWindow('burst', 5, 1000)).allowed) allowed++
await sleep(200)
const verdicts = []
for (let i = 0; i < 5; i++) verdicts.push(await slidingWindow('burst', 5, 1000))
allowed += verdicts.filter((v) => v.allowed).length
console.log(`${allowed} of 9 burst requests allowed`)
console.log('retry after (ms):', verdicts.map((v) => v.retryAfterMs).join(' '))
console.log('log entries:', await redis.zCard('rl:log:burst'))
await redis.close()
EOF

$ node burst-log.ts
5 of 9 burst requests allowed
retry after (ms): 0 791 791 790 789
log entries: 5

$ redis-cli --scan --pattern 'rl:log:*'
"rl:log:burst"
```

At 1.1 s the first request, from time 0, had left the window, so one more fitted; the four after it were refused, each told to wait until the requests from 0.9 s age out, about 0.8 s later. Over any one-second span, at most 5 got through, and the log holds exactly those 5.

## The cost: one entry per request

The log is exact, but it stores every request in the window. For a limit of 1,000 per minute that is up to 1,000 members per client:

```console runnable
$ cat > memory.ts <<'EOF'
import { slidingWindow, redis } from './sliding.ts'

await redis.del('rl:log:busy')
await Promise.all(Array.from({ length: 1000 }, () => slidingWindow('busy', 1000, 60000)))
console.log('entries:', await redis.zCard('rl:log:busy'), ' bytes:', await redis.memoryUsage('rl:log:busy'))
await redis.close()
EOF

$ node memory.ts
entries: 1000  bytes: 110086
```

Over 100 KB for one busy client. Multiplied by a hundred thousand clients, that is gigabytes for bookkeeping.

## The sliding counter

The **sliding counter** approximates the sliding window with two fixed-window counters: the current window's and the previous one's. It assumes the previous window's requests were spread evenly, and counts the part of it that still overlaps the sliding window:

```text
estimate = current + previous × (1 − elapsed / window)
```

25% of the way into a window, three-quarters of the previous window still counts. Both counts live in one hash per client, a field per window number, and hash field expiry ([[hashes]]) removes each window's field once it can no longer count. Under a hundred bytes per client, however high the limit:

```console runnable
$ cat > counter.ts <<'EOF'
import { createClient, defineScript } from 'redis'

const slidingCounter = defineScript({
  SCRIPT: `
    local t = redis.call('TIME')
    local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
    local window, limit = tonumber(ARGV[1]), tonumber(ARGV[2])
    local current = tostring(math.floor(now / window))
    local previous = tostring(math.floor(now / window) - 1)
    local elapsed = (now % window) / window
    local counts = redis.call('HMGET', KEYS[1], current, previous)
    local cur, prev = tonumber(counts[1] or '0'), tonumber(counts[2] or '0')
    if cur + prev * (1 - elapsed) >= limit then return 0 end
    redis.call('HINCRBY', KEYS[1], current, 1)
    redis.call('HPEXPIRE', KEYS[1], window * 2, 'FIELDS', 1, current)
    redis.call('PEXPIRE', KEYS[1], window * 2)
    return 1`,
  NUMBER_OF_KEYS: 1,
  parseCommand(parser, key: string, windowMs: number, limit: number) {
    parser.pushKey(key)
    parser.push(String(windowMs), String(limit))
  },
  transformReply: undefined as unknown as () => number,
})

const redis = createClient({ scripts: { slidingCounter } })
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

await redis.del('rl:ctr:busy')
let allowed = 0
for (let i = 0; i < 1200; i++) allowed += await redis.slidingCounter('rl:ctr:busy', 60000, 1000)
console.log(`allowed ${allowed} of 1200, bytes: ${await redis.memoryUsage('rl:ctr:busy')}`)
await redis.close()
EOF

$ node counter.ts
allowed 1000 of 1200, bytes: 88

$ tsc -p . && echo types ok
types ok
```

The same limit of 1,000 per minute, enforced with one small hash where the log needed over 100 KB. The script touches only the key it was given in `KEYS`, so it also works on a cluster, where a script must declare every key it uses.

| | Fixed window | Sliding log | Sliding counter |
|---|---|---|---|
| Accuracy | Up to 2× in a boundary burst | Exact | Close; assumes an even spread |
| Memory per client | One counter | One entry per request in the window | Two counters |
| Work per request | One command | A script, O(log n) | A script, O(1) |

```mistakes
- **Running the log's steps as separate commands.** Two requests can both count under the limit and both add themselves; use a script.
- **Reading the clock in each application server.** Skewed clocks disagree on the window; read TIME in the script.
- **Using the request time as the sorted-set member.** Two requests in the same millisecond collapse into one entry; add a unique id.
- **A sliding log for very high limits.** Memory grows with the limit; use the sliding counter.
```

## Practice

```quiz
id: sw-atomic
question: Why does the sliding log run in one Lua script?
options:
  - Lua is faster than commands
  - text: So no other request can run between counting the log and adding to it
    correct: true
  - Sorted sets need Lua
  - To read TIME
explain: Otherwise two requests can both see room for one.
```

```quiz
id: sw-time
question: Why does the script read the time with TIME instead of taking it from the application?
options:
  - Lua cannot receive arguments
  - text: Every application server then uses the same clock, the server's
    correct: true
  - It is more precise
  - TIME is required in scripts
explain: Application clocks can drift apart.
```

```quiz
id: sw-member
question: Why does each log entry get a random UUID as its member?
options:
  - For security
  - text: Two requests in the same millisecond would otherwise be one member
    correct: true
  - Sorted sets need strings
  - To sort them
explain: The score is the time; the member must be unique.
```

```quiz
id: sw-estimate
question: Limit 100 per minute. 30 s into the current window, the previous window had 80 requests and the current one 55. What is the sliding counter's estimate?
options:
  - "55"
  - "135"
  - text: "95"
    correct: true
  - "80"
explain: 55 + 80 × (1 − 0.5) = 95, so one more request is allowed.
```

```task
id: sw-log
title: A sliding log for uploads
goal: |
  In `~/app/limits`, write `uploads.ts`: it allows at most 4 uploads in any 2-second span for the user `ivo`, with a sliding log in the sorted set `rl:uploads:ivo` checked and updated atomically in one script. It tries 6 uploads in a row and prints `1` for each allowed and `0` for each refused, on one line, separated by spaces. It must print `1 1 1 1 0 0`, and the sorted set must hold 4 entries afterwards.
setup: |
  mkdir -p /home/learner/app/limits
  cd /home/learner/app/limits
  echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
  rm -f uploads.ts
  chown -R learner:learner /home/learner/app
  redis-cli DEL rl:uploads:ivo >/dev/null
hints:
  - "Reuse the `slidingLog` script from the lesson with a window of 2000 and a limit of 4."
  - "Print `results.join(' ')` where each result is the script's first reply element."
checks:
  - name: four allowed, two refused
    run: cd /home/learner/app/limits && redis-cli DEL rl:uploads:ivo > /dev/null && node uploads.ts
    expect: 1 1 1 1 0 0
  - name: the log holds four entries
    run: redis-cli ZCARD rl:uploads:ivo
    expect: "4"
  - name: it type-checks
    run: cd /home/learner/app/limits && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/limits
  cat > uploads.ts <<'EOF'
  import { createClient } from 'redis'
  import { randomUUID } from 'node:crypto'

  const SCRIPT = `
    local t = redis.call('TIME')
    local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
    local window, limit = tonumber(ARGV[1]), tonumber(ARGV[2])
    redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now - window)
    if redis.call('ZCARD', KEYS[1]) < limit then
      redis.call('ZADD', KEYS[1], now, ARGV[3])
      redis.call('PEXPIRE', KEYS[1], window)
      return 1
    end
    return 0`

  const redis = createClient()
  redis.on('error', (err) => console.error('Redis error:', err.message))
  await redis.connect()
  const results: unknown[] = []
  for (let i = 0; i < 6; i++) results.push(await redis.eval(SCRIPT, { keys: ['rl:uploads:ivo'], arguments: ['2000', '4', randomUUID()] }))
  console.log(results.join(' '))
  await redis.close()
  EOF
  node uploads.ts
```
