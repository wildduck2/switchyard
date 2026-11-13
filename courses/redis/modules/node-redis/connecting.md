---
id: connecting
title: Connecting from TypeScript
summary: "Set up a TypeScript project that talks to Redis with node-redis, the official Node.js client: create a client from a connection URL, connect, run a first command, name the connection, choose RESP3, and close cleanly. Learn why every client needs an error listener, and how node-redis multiplexes one connection where other clients pool many."
minutes: 30
objectives:
  - Set up `~/app` with a `package.json` and `tsconfig.json` for node-redis
  - Create a client with `createClient` and a connection URL, connect and close it
  - Read the parts of a Redis URL, including user, password, database and TLS
  - Name the connection, choose RESP3, and see the client in `CLIENT LIST`
  - Explain multiplexing against pooling, and when node-redis needs a pool
sources:
  - title: "Connect with node-redis"
    url: https://redis.io/docs/latest/develop/clients/nodejs/connect/
  - title: "Redis client libraries"
    url: https://redis.io/docs/latest/develop/clients/
  - title: "node-redis guide"
    url: https://redis.io/docs/latest/develop/clients/nodejs/
  - title: "Connection URLs"
    url: https://redis.io/docs/latest/develop/clients/connection-urls/
  - title: "Connection pools and multiplexing"
    url: https://redis.io/docs/latest/develop/clients/pools-and-muxing/
resources:
  - title: "ioredis"
    url: https://redis.io/docs/latest/develop/clients/ioredis/
    kind: docs
    note: "The other popular Node.js client; node-redis is the one Redis recommends for new code."
---

## The project

The rest of this course builds applications in TypeScript with **node-redis**, the official Node.js client, at the level of the TypeScript course. The sandbox has Node 24, which runs `.ts` files directly, the TypeScript compiler `tsc` for type checking, and node-redis 6 already installed. A project needs two small files: `package.json` to make files ES modules (so `await` works at the top level), and `tsconfig.json` for `tsc`:

```console runnable
$ mkdir -p ~/app/node-redis && cd ~/app/node-redis

$ echo '{ "type": "module" }' > package.json

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }
EOF
```

## A first client

`createClient` takes options, usually a `url`; `connect()` opens the connection, and `close()` closes it after pending commands finish:

```console runnable
$ cat > hello.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient({ url: 'redis://localhost:6379' })
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

console.log(await client.ping())
await client.set('app:greeting', 'hello from TypeScript')
console.log(await client.get('app:greeting'))

await client.close()
EOF

$ node hello.ts
PONG
hello from TypeScript

$ tsc -p . && echo types ok
named.ts:8:40 - error TS2551: Property 'lib-name' does not exist on type '{ id: number; addr: string; laddr?: string | undefined; fd: number; name: string; age: number; idle: number; flags: string; db: number; sub: number; psub: number; ssub?: number | undefined; multi: number; ... 17 more ...; libVer?: string | undefined; }'. Did you mean 'libName'?

8 console.log(info.name, info.resp, info['lib-name'])
                                         ~~~~~~~~~~


Found 1 error in named.ts:8
```

Every command is a method: `client.set`, `client.get`, `client.hGetAll`, in camel case, returning a promise. `tsc -p .` checked the file against node-redis's types; the next lesson relies on that.

The `error` listener is not optional. A client emits `error` when the connection drops or a reconnect fails, and Node stops the process on an `error` event that nobody listens to. Register it before `connect()`.

## Connection URLs

A URL carries everything needed to connect:

```text
redis://[[user]:password@]host[:port][/database]
rediss://...        TLS
```

`redis://localhost:6379/2` selects database 2; `redis://app:s3cret@cache.internal:6380` logs in as the ACL user `app`. Passwords with special characters must be URL-encoded. Keep the URL in an environment variable, not in code. The docs' [connection URLs](https://redis.io/docs/latest/develop/clients/connection-urls/) page lists every form.

## Naming, RESP3, and what the server sees

Options also set the connection's name and protocol. node-redis records its own name and version with `CLIENT SETINFO` ([[resp-protocol]]) on connect, so an operator can tell clients apart:

```console runnable
$ cat > named.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient({ url: 'redis://localhost:6379', name: 'orders-api', RESP: 3 })
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const info = await client.clientInfo()
const raw = await client.sendCommand(['CLIENT', 'INFO']) as string
console.log(info.name, info.resp, raw.match(/lib-name=(\S*)/)?.[1])
await client.close()
EOF

$ node named.ts
orders-api 3 node-redis
```

RESP3 lets the server send typed replies and push messages; node-redis turns both protocols' replies into the same JavaScript values for most commands, so switching rarely changes your code.

## One connection, many requests

A node-redis client is one TCP connection. Commands issued concurrently from many parts of the program are written to it in order and their replies matched back up, which is **multiplexing**: there is no pool of connections to configure, and concurrent requests are pipelined automatically. Many other clients, such as Jedis or redis-py, use a **pool** instead, borrowing a connection per request.

Multiplexing breaks down only for commands that occupy a connection: blocking commands like `BLPOP`, transactions with `WATCH`, and subscriptions. For those node-redis provides `client.duplicate()` for a second connection and `createClientPool` for a pool, shown in the errors lesson. The docs compare the models in [connection pools and multiplexing](https://redis.io/docs/latest/develop/clients/pools-and-muxing/).

```mistakes
- **Leaving out the error listener.** An unhandled error event ends the process.
- **Putting the password in source code.** Read the URL from the environment.
- **Running blocking commands on the shared client.** They stall everything multiplexed on it; use a duplicate or a pool.
- **Forgetting "type": "module".** Top-level await then fails to compile.
```

## Practice

```quiz
id: cn-error
question: Why must a node-redis client have an error listener?
options:
  - It logs commands
  - text: Node ends the process on an error event with no listener
    correct: true
  - Connect fails without it
  - It enables reconnects
explain: Register it before connect().
```

```quiz
id: cn-mux
question: How does node-redis handle 50 concurrent commands from one client?
options:
  - It opens 50 connections
  - text: It writes them all on its one connection and matches the replies
    correct: true
  - It runs them one at a time, waiting for each reply
  - It refuses after 10
explain: Multiplexing pipelines them automatically.
```

```task
id: cn-hello
title: Connect and count
goal: |
  In `~/app/node-redis`, write `count.ts`: it connects to the local server as a connection named `counter`, increments `app:visits`, prints the new value, and closes. Running `node count.ts` twice must print `1` and then `2`, and `tsc -p .` must pass.
setup: |
  mkdir -p /home/learner/app/node-redis
  cd /home/learner/app/node-redis && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/node-redis/tsconfig.json
  rm -f /home/learner/app/node-redis/count.ts
  chown -R learner:learner /home/learner/app
  redis-cli DEL app:visits >/dev/null
hints:
  - "`const client = createClient({ name: 'counter' })` connects to localhost by default."
  - "`console.log(await client.incr('app:visits'))`"
checks:
  - name: two runs print 1 then 2
    run: cd /home/learner/app/node-redis && redis-cli DEL app:visits > /dev/null && node count.ts && node count.ts
    expect: |
      1
      2
  - name: it type-checks
    run: cd /home/learner/app/node-redis && tsc -p . && echo ok
    expect: ok
  - name: it names its connection
    run: grep -c counter /home/learner/app/node-redis/count.ts
    expect: "1"
solution: |
  cd ~/app/node-redis
  cat > count.ts <<'EOF'
  import { createClient } from 'redis'

  const client = createClient({ name: 'counter' })
  client.on('error', (err) => console.error('Redis error:', err.message))
  await client.connect()
  console.log(await client.incr('app:visits'))
  await client.close()
  EOF
  node count.ts
```
