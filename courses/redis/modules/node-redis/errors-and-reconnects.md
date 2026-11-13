---
id: errors-and-reconnects
title: Errors, reconnects and pools
summary: "Make a node-redis application survive real conditions: tell server errors from connection errors, decide what to retry, shape reconnection with reconnectStrategy, fail fast with disableOfflineQueue and timeouts, run blocking commands on a client pool, and watch the client from the server's side."
minutes: 35
objectives:
  - Tell a server error reply from a connection failure, and decide what to retry
  - Shape reconnection with `reconnectStrategy`, and watch the `reconnecting` and `ready` events
  - Fail fast with `disableOfflineQueue` and `connectTimeout`
  - Run blocking commands on a pool made with `createClientPool`
  - Observe clients from the server, and know the patterns for failover
sources:
  - title: "Error handling"
    url: https://redis.io/docs/latest/develop/clients/error-handling/
  - title: "node-redis error handling"
    url: https://redis.io/docs/latest/develop/clients/nodejs/error-handling/
  - title: "Client failover"
    url: https://redis.io/docs/latest/develop/clients/failover/
  - title: "Client observability"
    url: https://redis.io/docs/latest/develop/clients/observability/
  - title: "Client patterns"
    url: https://redis.io/docs/latest/develop/clients/patterns/
resources:
  - title: "Production usage with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/produsage/
    kind: guide
    note: "The docs' checklist for running node-redis in production: timeouts, retries, health checks."
---

## Setup

```console runnable
$ mkdir -p ~/app/node-redis && cd ~/app/node-redis && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > tsconfig.json
```

## Two kinds of failure

A command can fail because the server said no, a **reply error** such as `WRONGTYPE`, or because the connection did, a **network error**. They need opposite handling: a reply error is a bug or bad input and will fail again if retried; a network error is often transient and worth retrying, if the command is safe to repeat:

```console runnable
$ cat > errors.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('connection error:', err.message))
await client.connect()

try {
  await client.incr('product:1')
} catch (e) {
  console.log('reply error:', (e as Error).constructor.name, (e as Error).message)
}
await client.close()

const offline = createClient({ url: 'redis://localhost:6390', socket: { reconnectStrategy: false, connectTimeout: 500 } })
offline.on('error', () => {})
await offline.connect().catch((e: Error) => console.log('network error:', e.message))
EOF

$ node errors.ts
reply error: SimpleError WRONGTYPE Operation against a key holding the wrong kind of value
network error: connect ECONNREFUSED 127.0.0.1:6390
```

Reply errors arrive as `SimpleError` (or `ErrorReply` subclasses) whose message starts with the server's code. Retry only what is idempotent: `SET` with a value is safe to resend; `INCR` is not, since the first attempt may have applied before the connection dropped.

## Reconnecting

When a connection drops, node-redis reconnects by itself. `socket.reconnectStrategy` decides how: a function of the attempt number returning a delay in milliseconds, or an `Error` to stop. Events report each stage:

```console runnable
$ cat > reconnect.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient({
  url: 'redis://localhost:6390',
  socket: {
    reconnectStrategy: (retries: number) => (retries > 3 ? new Error('giving up') : Math.min(100 * 2 ** retries, 2000)),
  },
})
client.on('error', (err) => console.log('error:', err.message))
client.on('reconnecting', () => console.log('reconnecting'))
client.on('ready', () => console.log('ready'))
await client.connect().catch((e: Error) => console.log('connect failed:', e.message))
EOF

$ node reconnect.ts
error: connect ECONNREFUSED 127.0.0.1:6390
reconnecting
error: connect ECONNREFUSED 127.0.0.1:6390
reconnecting
error: connect ECONNREFUSED 127.0.0.1:6390
reconnecting
error: connect ECONNREFUSED 127.0.0.1:6390
reconnecting
error: connect ECONNREFUSED 127.0.0.1:6390
connect failed: giving up
```

Nothing listens on port 6390, so each attempt failed and the delays doubled until the strategy gave up. Against a real server that restarts, the client reconnects and emits `ready`. Add some random jitter to the delay in production, so a thousand clients do not reconnect in the same millisecond.

## Failing fast

While disconnected, node-redis queues commands and sends them after reconnecting, the **offline queue**. That hides short blips, but under a long outage requests pile up and wait. `disableOfflineQueue: true` makes commands fail at once instead, and `connectTimeout` bounds each connection attempt; with them a request can fall back to the database or return an error quickly:

```text
createClient({ disableOfflineQueue: true, socket: { connectTimeout: 1000 } })
```

The docs' [error handling](https://redis.io/docs/latest/develop/clients/error-handling/) page sets out the choices; for a cache, failing fast and serving from the database is usually right.

## A pool for blocking commands

A blocking command such as `BLPOP` occupies its connection until it returns, and every other command multiplexed on that connection waits behind it. `createClientPool` makes a pool of connections that hands each command one of its own:

```console runnable
$ cat > pool.ts <<'EOF'
import { createClient, createClientPool } from 'redis'

const pool = createClientPool({}, { minimum: 1, maximum: 4 })
pool.on('error', (err) => console.error('pool error:', err.message))
await pool.connect()

const waits = ['app:q1', 'app:q2', 'app:q3'].map((q) => pool.blPop(q, 2))
const pusher = createClient()
pusher.on('error', () => {})
await pusher.connect()
await pusher.rPush('app:q2', 'job-7')
console.log(await Promise.all(waits))
await pusher.close()
await pool.close()
EOF

$ node pool.ts
[ null, { key: 'app:q2', element: 'job-7' }, null ]
```

Three blocking pops ran at once on three pooled connections; the one on `app:q2` got its job, and the others timed out after 2 seconds with `null`. On one shared client they would have run one after another.

## Watching from the server

The server side of a client is visible with the commands from [[resp-protocol]]: named connections in `CLIENT LIST`, their library from `CLIENT SETINFO`, their buffers and idle times. node-redis also emits events (`connect`, `ready`, `end`, `error`, `reconnecting`) that an application should log and count. For several Redis endpoints and switching between them, see the docs' [failover](https://redis.io/docs/latest/develop/clients/failover/) page; Sentinel and cluster clients are covered in the replication and cluster modules.

```mistakes
- **Retrying INCR after a network error.** It may have applied; retry only idempotent commands.
- **Retrying a WRONGTYPE.** A reply error will fail again; fix the bug.
- **Reconnecting with no backoff or jitter.** Many clients hammering a recovering server slow its recovery.
- **Running BLPOP on the shared client.** It stalls every other command on that connection.
```

## Practice

```quiz
id: er-retry
question: A network error interrupts INCR order:seq. Should you retry it blindly?
options:
  - Yes, always
  - text: No; the first attempt may have applied, so a retry could increment twice
    correct: true
  - Only in RESP3
  - Only with MULTI
explain: Retry only idempotent commands.
```

```quiz
id: er-offline
question: What does disableOfflineQueue change?
options:
  - It disables reconnects
  - text: Commands sent while disconnected fail at once instead of waiting
    correct: true
  - It drops the error listener
  - It disables pipelining
explain: Fail fast and fall back.
```

```task
id: er-backoff
title: A bounded reconnect
goal: |
  In `~/app/node-redis`, write `backoff.ts`: it creates a client for `redis://localhost:6390` (nothing listens there) whose reconnect strategy gives up after 2 retries with an `Error('stop')`, prints `reconnecting` on each reconnect event, and prints `failed: ` followed by the error message when `connect()` rejects. Its output must end with `failed: stop`.
setup: |
  mkdir -p /home/learner/app/node-redis
  cd /home/learner/app/node-redis && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/node-redis/tsconfig.json
  rm -f /home/learner/app/node-redis/backoff.ts
  chown -R learner:learner /home/learner/app
hints:
  - "`socket: { reconnectStrategy: (n: number) => (n >= 2 ? new Error('stop') : 50) }`"
  - "`await client.connect().catch((e: Error) => console.log('failed: ' + e.message))`"
checks:
  - name: it gives up with stop
    run: cd /home/learner/app/node-redis && timeout 20 node backoff.ts 2>/dev/null | tail -1
    expect: "failed: stop"
  - name: it reconnected twice
    run: cd /home/learner/app/node-redis && timeout 20 node backoff.ts 2>/dev/null | grep -c -x reconnecting
    expect: "2"
  - name: it type-checks
    run: cd /home/learner/app/node-redis && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/node-redis
  cat > backoff.ts <<'EOF'
  import { createClient } from 'redis'

  const client = createClient({
    url: 'redis://localhost:6390',
    socket: { reconnectStrategy: (n: number) => (n >= 2 ? new Error('stop') : 50) },
  })
  client.on('error', () => {})
  client.on('reconnecting', () => console.log('reconnecting'))
  await client.connect().catch((e: Error) => console.log('failed: ' + e.message))
  EOF
  node backoff.ts
```
