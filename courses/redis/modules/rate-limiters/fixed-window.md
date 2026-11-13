---
id: fixed-window
title: A fixed-window limiter
summary: "Limit how often a client may call an API. Build a fixed-window limiter on one INCREX per request, put it in front of a Node HTTP server that answers 429 with RateLimit and Retry-After headers, and watch the weakness of fixed windows: a client can fit twice the limit into a short burst across a window boundary."
minutes: 35
objectives:
  - Explain what a rate limiter protects, and what to key it on
  - Build a fixed-window limiter with one `INCREX ... UBOUND ... EX ... ENX` per request
  - Serve 429 responses with `RateLimit-*` and `Retry-After` headers from a Node HTTP server
  - Show the boundary burst that fixed windows allow
sources:
  - title: "Rate limiter with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/rate-limiter/
  - title: "Rate limiter in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/rate-limiter/nodejs/
  - title: "INCREX"
    url: https://redis.io/docs/latest/commands/increx/
---

## Setup

```console runnable
$ mkdir -p ~/app/limits && cd ~/app/limits && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## What a limiter is for

A **rate limiter** caps how many requests a client may make in a period: 100 API calls a minute per key, 5 login attempts per minute per account. It protects the service from overload and abuse, keeps one noisy customer from starving the others, and slows down password guessing. Redis suits it because every application server must see the same counts, and the check runs on every request, so it must take one fast round trip.

The limit is keyed on whatever identifies the caller: an API key, a user id, or, for anonymous traffic, the IP address. The System Design course's rate-limiting module compares the algorithms; this module builds three of them on Redis.

## Fixed window

The simplest algorithm counts requests in fixed periods: at most 5 per 10 seconds. The window opens with the client's first request, and the count resets when it ends.

[[strings]] introduced `INCREX`, which does the whole job in one command: increment by 1, refuse if that would pass the limit, and set the expiry, but only if the key has none yet (`ENX`), so the first request of a window starts the clock and later ones do not move it:

```console runnable
$ redis-cli DEL rl:fixed:demo
(integer) 0

$ for i in 1 2 3 4 5 6; do redis-cli INCREX rl:fixed:demo BYINT 1 UBOUND 5 EX 10 ENX | tr '\n' ' '; echo; done
1 1 
2 1 
3 1 
4 1 
5 1 
5 0 

$ redis-cli TTL rl:fixed:demo
(integer) 10
```

Each reply is the count and the increment applied. The first five applied 1; the sixth would have made 6, past `UBOUND 5`, so it was refused: applied 0, count unchanged. The key expires 10 seconds after the first request, and the next request after that starts a new window.

One atomic command matters here. A `GET` followed by an `INCR` would let two concurrent requests both see 4 and both pass.

## The limiter in TypeScript

node-redis exposes the command as `increx`, with the options as an object. The limiter returns whether to allow the request, how many remain, and how long until the window resets:

```console runnable
$ cat > fixed.ts <<'EOF'
import { createClient } from 'redis'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

export type Verdict = { allowed: boolean, remaining: number, retryAfterMs: number }

export async function fixedWindow(id: string, limit: number, windowSec: number): Promise<Verdict> {
  const key = `rl:fixed:${id}`
  const [count, applied] = await redis.increx(key, {
    by: 1,
    upperBound: limit,
    expiration: { type: 'EX', value: windowSec, ENX: true },
  })
  if (applied === 1) return { allowed: true, remaining: limit - count, retryAfterMs: 0 }
  return { allowed: false, remaining: 0, retryAfterMs: Math.max(await redis.pTTL(key), 0) }
}
EOF
```

An allowed request costs one round trip; only a refused one makes a second, `PTTL`, to say when to retry.

## In front of an HTTP server

A real limiter sits in the request path. This server limits each API key, from the `x-api-key` header, to 5 requests per 10 seconds, and answers over the limit with **429 Too Many Requests**. It sends the `RateLimit-Limit` and `RateLimit-Remaining` headers on every response, and `Retry-After` in seconds on a 429, so a well-behaved client knows when to try again. `/health` is not limited, so the shell can wait for the server to start:

```console runnable
$ cat > server.ts <<'EOF'
import { createServer } from 'node:http'
import { writeFileSync } from 'node:fs'
import { fixedWindow } from './fixed.ts'

const LIMIT = 5

const server = createServer(async (req, res) => {
  if (req.url === '/health') return res.end('ok\n')
  const id = req.headers['x-api-key']?.toString() ?? req.socket.remoteAddress ?? 'anonymous'
  const verdict = await fixedWindow(id, LIMIT, 10)
  res.setHeader('RateLimit-Limit', LIMIT)
  res.setHeader('RateLimit-Remaining', verdict.remaining)
  if (!verdict.allowed) {
    res.statusCode = 429
    res.setHeader('Retry-After', Math.ceil(verdict.retryAfterMs / 1000))
    return res.end('too many requests\n')
  }
  res.end('ok\n')
})
server.listen(3000, () => writeFileSync('server.pid', String(process.pid)))
EOF

$ redis-cli --scan --pattern 'rl:fixed:*' | xargs -r redis-cli DEL > /dev/null; (node server.ts > server.log 2>&1 &); until curl -sf localhost:3000/health > /dev/null; do sleep 0.1; done

$ for i in 1 2 3 4 5 6 7; do curl -s -o /dev/null -w '%{http_code} ' -H 'x-api-key: ana' localhost:3000/; done; echo
200 200 200 200 200 429 429 

$ curl -si -H 'x-api-key: ana' localhost:3000/ | grep -i '^HTTP\|^ratelimit\|^retry-after'
HTTP/1.1 429 Too Many Requests
RateLimit-Limit: 5
RateLimit-Remaining: 0
Retry-After: 10

$ curl -s -w '%{http_code}\n' -H 'x-api-key: bo' localhost:3000/
ok
200

$ redis-cli --scan --pattern 'rl:fixed:*'
"rl:fixed:ana"
"rl:fixed:bo"

$ kill $(cat server.pid)
```

The server starts in the background and writes its process id to `server.pid`; the `until` loop waits for `/health` to answer. Ana's first five requests passed and the next ones got 429, with a `Retry-After` of the seconds left in her window. Bo has a counter of his own, so Ana's limit did not touch him. `kill` stops the server.

## The boundary burst

Fixed windows have a known flaw. The limit holds within each window, but a client that sends one request, waits until the window is almost over, then sends the rest just before and just after the reset, fits almost twice the limit into a moment:

```console runnable
$ cat > burst.ts <<'EOF'
import { fixedWindow, redis } from './fixed.ts'

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))
await redis.del('rl:fixed:burst')
let allowed = 0
const t0 = Date.now()
await fixedWindow('burst', 5, 1)
await sleep(900)
const start = Date.now()
for (let i = 0; i < 4; i++) if ((await fixedWindow('burst', 5, 1)).allowed) allowed++
await sleep(200)
for (let i = 0; i < 5; i++) if ((await fixedWindow('burst', 5, 1)).allowed) allowed++
console.log(`${allowed} requests allowed in ${Date.now() - start} ms, with a limit of 5 per second (${Date.now() - t0} ms in all)`)
await redis.close()
EOF

$ node burst.ts
9 requests allowed in 216 ms, with a limit of 5 per second (1121 ms in all)

$ tsc -p . && echo types ok
types ok
```

The window opened with the first request at time 0. The next four came at 0.9 s, filling the window's 5; the window ended at 1.0 s; the next five came at 1.1 s into a fresh window. Nine requests in about 200 ms, against a limit of 5 per second. For many APIs that is acceptable, and the fixed window's one command and one small key per client are hard to beat. When bursts matter, the next lesson's sliding windows close the gap.

```mistakes
- **GET, compare, then INCR.** Two concurrent requests both pass; the check and the increment must be one atomic step.
- **Setting the expiry on every request.** The window would never end for a busy client; ENX sets it only once.
- **Keying anonymous traffic on nothing.** Every anonymous user then shares one limit; key on the IP address.
- **No Retry-After on a 429.** Clients retry at once and make the overload worse.
```

## Practice

```quiz
id: fw-applied
question: INCREX rl:x BYINT 1 UBOUND 5 EX 10 ENX replies 5 0. What does that mean?
options:
  - The request was allowed and 0 remain
  - text: The request was refused; the count stays 5
    correct: true
  - The key expired
  - The window was reset
explain: The applied increment is 0 when the bound refuses it.
```

```quiz
id: fw-enx
question: Why ENX on the limiter's expiry?
options:
  - It makes the increment atomic
  - text: Only the first request of a window sets the expiry, so later requests do not push the reset back
    correct: true
  - It deletes the key when full
  - It is required by UBOUND
explain: Without it the window would slide with every request and never reset for a busy client.
```

```quiz
id: fw-burst
question: Limit 5 per second, fixed windows. What is the most a client can fit into a short burst across a window boundary?
options:
  - "5"
  - text: Almost 10
    correct: true
  - "6"
  - Unlimited
explain: Up to 5 at the end of one window and 5 at the start of the next.
```

```quiz
id: fw-429
question: Which status code and header tell a client it is over the limit and when to retry?
options:
  - 503 and Expires
  - text: 429 and Retry-After
    correct: true
  - 403 and Location
  - 200 and RateLimit-Remaining 0
explain: RateLimit-Remaining helps clients slow down before they hit it.
```

```task
id: fw-login
title: Limit login attempts
goal: |
  In `~/app/limits`, write `login.ts`: it allows at most 3 login attempts per 60 seconds for the account given as its first command-line argument, counting in the key `rl:login:<account>` with one `increx` call per attempt. It makes 5 attempts and prints `allow` or `deny` for each, separated by spaces, on one line. `node login.ts ines` must print `allow allow allow deny deny`.
setup: |
  mkdir -p /home/learner/app/limits
  cd /home/learner/app/limits
  echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
  rm -f login.ts
  chown -R learner:learner /home/learner/app
  redis-cli --scan --pattern 'rl:login:*' | xargs -r redis-cli DEL >/dev/null
hints:
  - "`const [, applied] = await redis.increx(`rl:login:${account}`, { by: 1, upperBound: 3, expiration: { type: 'EX', value: 60, ENX: true } })`"
checks:
  - name: three allowed, then denied
    run: cd /home/learner/app/limits && redis-cli DEL rl:login:ines > /dev/null && node login.ts ines
    expect: allow allow allow deny deny
  - name: the window lasts 60 seconds
    run: t=$(redis-cli TTL rl:login:ines); [ "$t" -gt 50 ] && [ "$t" -le 60 ] && redis-cli GET rl:login:ines
    expect: "3"
  - name: it type-checks
    run: cd /home/learner/app/limits && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/limits
  cat > login.ts <<'EOF'
  import { createClient } from 'redis'

  const redis = createClient()
  redis.on('error', (err) => console.error('Redis error:', err.message))
  await redis.connect()
  const account = process.argv[2]
  const results: string[] = []
  for (let i = 0; i < 5; i++) {
    const [, applied] = await redis.increx(`rl:login:${account}`, { by: 1, upperBound: 3, expiration: { type: 'EX', value: 60, ENX: true } })
    results.push(applied === 1 ? 'allow' : 'deny')
  }
  console.log(results.join(' '))
  await redis.close()
  EOF
  node login.ts ines
```
