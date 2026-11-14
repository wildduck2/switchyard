---
id: token-bucket
title: A token bucket in a function
summary: "Allow bursts up to a size while holding a steady average rate, with the token bucket. Write it as a Redis function in a library loaded at startup, keep each client's bucket in a hash refilled lazily from the server's clock, call it from TypeScript and redis-cli, and charge expensive requests more than one token."
minutes: 35
objectives:
  - 'Explain the token bucket: capacity, refill rate, and the burst it allows'
  - Write the bucket as a function in a library, refilled lazily from `TIME`
  - Load the library from TypeScript with `functionLoad` and call it with `fCall`
  - Charge a request several tokens, and see the bucket refill
sources:
  - title: "Rate limiter with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/rate-limiter/
  - title: "Redis functions"
    url: https://redis.io/docs/latest/develop/programmability/functions-intro/
---

## Setup

```console runnable
$ mkdir -p ~/app/limits && cd ~/app/limits && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## The bucket

Windows count requests. A **token bucket** budgets them. Each client has a bucket that holds up to `capacity` tokens and refills at `rate` tokens per second. A request takes a token; with none left it is refused. A client that has been quiet has a full bucket and can burst up to `capacity` requests at once, but over time it cannot exceed `rate`. Many public APIs describe their limits this way: "10 requests per second, bursts of 20".

Nothing needs to refill buckets on a timer. Each bucket stores its token count and the time it was last touched; a request first adds the tokens earned since then, capped at the capacity, and then spends. Read, refill, decide and write must be atomic, so the bucket is a function ([[functions]]): loaded once into the server, callable by name from any client.

```console runnable
$ cat > ratelimit.lua <<'EOF'
#!lua name=ratelimit

-- KEYS[1]: the bucket hash. ARGV: capacity, refill rate per second, tokens this request costs.
-- Replies {1, tokens left} when allowed, {0, milliseconds until enough tokens} when refused.
local function token_bucket(keys, args)
  local capacity, rate, cost = tonumber(args[1]), tonumber(args[2]), tonumber(args[3] or '1')
  local t = redis.call('TIME')
  local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)

  local state = redis.call('HMGET', keys[1], 'tokens', 'ts')
  local tokens = tonumber(state[1]) or capacity
  local last = tonumber(state[2]) or now
  tokens = math.min(capacity, tokens + (now - last) * rate / 1000)

  local allowed = tokens >= cost
  if allowed then tokens = tokens - cost end
  redis.call('HSET', keys[1], 'tokens', tostring(tokens), 'ts', tostring(now))
  redis.call('PEXPIRE', keys[1], math.ceil(capacity / rate * 1000))

  if allowed then return {1, math.floor(tokens)} end
  return {0, math.ceil((cost - tokens) / rate * 1000)}
end

redis.register_function('token_bucket', token_bucket)
EOF
```

A new bucket starts full. The expiry is the time a bucket takes to refill from empty: after that long idle it would be full anyway, so deleting it loses nothing, and idle clients cost no memory.

## Loading and calling it

The application loads the library when it starts, with `REPLACE` so a new version replaces the old one on deploy:

```console runnable
$ cat > bucket.ts <<'EOF'
import { createClient } from 'redis'
import { readFileSync } from 'node:fs'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()
await redis.functionLoad(readFileSync(new URL('./ratelimit.lua', import.meta.url), 'utf8'), { REPLACE: true })

export async function takeToken(id: string, capacity: number, ratePerSec: number, cost = 1) {
  const [allowed, n] = await redis.fCall('token_bucket', {
    keys: [`rl:bucket:${id}`],
    arguments: [String(capacity), String(ratePerSec), String(cost)],
  }) as [number, number]
  return allowed === 1 ? { allowed: true, remaining: n, retryAfterMs: 0 } : { allowed: false, remaining: 0, retryAfterMs: n }
}
EOF

$ cat > burst-bucket.ts <<'EOF'
import { takeToken, redis } from './bucket.ts'

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))
await redis.del('rl:bucket:ana')
const line = async () => {
  const out: string[] = []
  for (let i = 0; i < 7; i++) {
    const v = await takeToken('ana', 5, 2)
    out.push(v.allowed ? `ok(${v.remaining})` : `wait ${v.retryAfterMs}ms`)
  }
  return out.join(' ')
}
console.log('burst:     ', await line())
await sleep(1000)
console.log('after 1 s: ', await line())
await redis.close()
EOF

$ node burst-bucket.ts
burst:      ok(4) ok(3) ok(2) ok(1) ok(0) wait 478ms wait 475ms
after 1 s:  ok(1) ok(0) wait 465ms wait 465ms wait 464ms wait 464ms wait 463ms

$ redis-cli HGETALL rl:bucket:ana
1) "tokens"
2) "0.074"
3) "ts"
4) "1794584369320"
```

A bucket of 5 refilling at 2 per second. A burst of 7 got 5 through, the full bucket; the rest were told to wait about half a second, the time to earn one token, less the fraction already earned. After a second's pause the bucket had earned 2 tokens, so exactly 2 more passed. Over the long run Ana gets 2 requests a second, with bursts of up to 5. The hash shows the fractional token count the refill arithmetic leaves, and the last time in milliseconds.

The function is callable from any client, including `redis-cli`, with `FCALL`:

```console runnable
$ redis-cli DEL rl:bucket:cli > /dev/null; for i in 1 2 3 4; do redis-cli FCALL token_bucket 1 rl:bucket:cli 3 1 | tr '\n' ' '; echo; done
1 2 
1 1 
1 0 
0 974 

$ redis-cli FUNCTION LIST LIBRARYNAME ratelimit | head -6
library_name
ratelimit
engine
LUA
functions
name
```

## Expensive requests cost more

Not every request is equal. An export that scans a whole account can cost 10 tokens while a lookup costs 1, so a client's budget reflects the load it puts on the service:

```console runnable
$ cat > costs.ts <<'EOF'
import { takeToken, redis } from './bucket.ts'

await redis.del('rl:bucket:bo')
console.log('export (10):', await takeToken('bo', 20, 5, 10))
console.log('export (10):', await takeToken('bo', 20, 5, 10))
console.log('export (10):', await takeToken('bo', 20, 5, 10))
console.log('lookup (1): ', await takeToken('bo', 20, 5, 1))
await redis.close()
EOF

$ node costs.ts
export (10): { allowed: true, remaining: 10, retryAfterMs: 0 }
export (10): { allowed: true, remaining: 0, retryAfterMs: 0 }
export (10): { allowed: false, remaining: 0, retryAfterMs: 1989 }
lookup (1):  { allowed: false, remaining: 0, retryAfterMs: 183 }

$ tsc -p . && echo types ok
types ok
```

Two exports emptied Bo's 20-token bucket; a third needs 10 tokens, 2 seconds of refill at 5 per second. The lookup was refused too, but told to wait only about 0.2 s: it needs 1 token, not 10, and a fraction of one had already been earned.

## Choosing an algorithm

| | Bursts | Memory per client | Notes |
|---|---|---|---|
| Fixed window | Up to 2× at a boundary | One counter | One command; simplest |
| Sliding log | None beyond the limit | One entry per request | Exact |
| Sliding counter | Close to none | Two counters | A good default for high limits |
| Token bucket | Up to the capacity, by design | One small hash | Steady rate plus allowed bursts; weighted costs |

A variant of the token bucket, the generic cell rate algorithm (GCRA), stores a single timestamp instead of a count and a time; it gives the same behaviour in even less space.

```mistakes
- **Refilling buckets with a timer.** Refill lazily on each request from the elapsed time; idle buckets then cost nothing.
- **Using each application server's clock.** Read TIME in the function.
- **No expiry on buckets.** Every client that ever called keeps a hash forever; expire it after a full refill time.
- **Loading the library by hand on one server.** Load it with REPLACE at application startup, so a new version deploys with the code.
```

## Practice

```quiz
id: tb-burst
question: A bucket has capacity 20 and refills 5 tokens per second. A client has been idle for a minute. How many requests can it make at once?
options:
  - "5"
  - text: "20"
    correct: true
  - "300"
  - "1"
explain: The bucket is capped at its capacity.
```

```quiz
id: tb-lazy
question: How do the buckets refill without a timer?
options:
  - A background job adds tokens every second
  - text: Each call adds the tokens earned since the bucket's stored time, capped at the capacity
    correct: true
  - Keyspace notifications
  - They do not refill
explain: Lazy refill from the elapsed time.
```

```quiz
id: tb-expire
question: Why does the function expire a bucket after capacity / rate seconds?
options:
  - To reset abusive clients
  - text: By then the bucket would be full anyway, so deleting it changes nothing and frees memory
    correct: true
  - Functions require it
  - To save CPU
explain: A missing bucket starts full.
```

```quiz
id: tb-retry
question: A request costing 10 tokens finds 4 in a bucket refilling at 2 per second. What retry time does the function return?
options:
  - 2000 ms
  - text: 3000 ms
    correct: true
  - 5000 ms
  - 500 ms
explain: It needs 6 more tokens, at 2 per second.
```

```task
id: tb-cli
title: Load and use the library
goal: |
  `~/app/limits/ratelimit.lua` holds this lesson's library, but it is not loaded. Load it into the server with `redis-cli`, then call `token_bucket` 5 times on the key `rl:bucket:eve` with a capacity of 3 and a rate of 1 per second, and save the first element of each reply, one per line, to `~/app/limits/eve.txt`. The file must hold `1`, `1`, `1`, `0`, `0`.
setup: |
  mkdir -p /home/learner/app/limits
  cd /home/learner/app/limits
  cat > ratelimit.lua <<'EOF'
  #!lua name=ratelimit
  local function token_bucket(keys, args)
    local capacity, rate, cost = tonumber(args[1]), tonumber(args[2]), tonumber(args[3] or '1')
    local t = redis.call('TIME')
    local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
    local state = redis.call('HMGET', keys[1], 'tokens', 'ts')
    local tokens = tonumber(state[1]) or capacity
    local last = tonumber(state[2]) or now
    tokens = math.min(capacity, tokens + (now - last) * rate / 1000)
    local allowed = tokens >= cost
    if allowed then tokens = tokens - cost end
    redis.call('HSET', keys[1], 'tokens', tostring(tokens), 'ts', tostring(now))
    redis.call('PEXPIRE', keys[1], math.ceil(capacity / rate * 1000))
    if allowed then return {1, math.floor(tokens)} end
    return {0, math.ceil((cost - tokens) / rate * 1000)}
  end
  redis.register_function('token_bucket', token_bucket)
  EOF
  rm -f eve.txt
  chown -R learner:learner /home/learner/app
  redis-cli FUNCTION DELETE ratelimit >/dev/null 2>&1 || true
  redis-cli DEL rl:bucket:eve >/dev/null
hints:
  - "`redis-cli -x FUNCTION LOAD REPLACE < ratelimit.lua` sends the file as the last argument."
  - "`for i in 1 2 3 4 5; do redis-cli FCALL token_bucket 1 rl:bucket:eve 3 1 | head -1; done > eve.txt`"
checks:
  - name: the library is loaded
    run: redis-cli FUNCTION LIST LIBRARYNAME ratelimit | sed -n 2p
    expect: ratelimit
  - name: three allowed, two refused
    run: cat /home/learner/app/limits/eve.txt
    expect: |
      1
      1
      1
      0
      0
  - name: the function works
    run: redis-cli DEL rl:bucket:check > /dev/null; redis-cli FCALL token_bucket 1 rl:bucket:check 2 1 | head -1
    expect: "1"
solution: |
  cd ~/app/limits
  redis-cli -x FUNCTION LOAD REPLACE < ratelimit.lua
  for i in 1 2 3 4 5; do redis-cli FCALL token_bucket 1 rl:bucket:eve 3 1 | head -1; done > eve.txt
  cat eve.txt
```
