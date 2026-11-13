---
id: scripts-and-functions
title: Scripts and functions from TypeScript
summary: "Run server-side logic from node-redis: eval with keys and arguments, typed scripts registered with defineScript that the client loads and calls by hash for you, and function libraries loaded with functionLoad and called with fCall and fCallRo."
minutes: 25
objectives:
  - Run a Lua script with `client.eval`, passing keys and arguments
  - Register a typed script with `defineScript`, and see it call `EVALSHA` with an `EVAL` fallback
  - Load a function library with `functionLoad` and call it with `fCall` and `fCallRo`
sources:
  - title: "node-redis guide"
    url: https://redis.io/docs/latest/develop/clients/nodejs/
  - title: "Redis functions"
    url: https://redis.io/docs/latest/develop/programmability/functions-intro/
---

## Setup

```console runnable
$ mkdir -p ~/app/node-redis && cd ~/app/node-redis && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > tsconfig.json
```

## eval

`client.eval(script, { keys, arguments })` runs a script ([[lua-scripting]]); arguments are strings:

```console runnable
$ cat > eval.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const script = "local n = redis.call('INCR', KEYS[1]) if n == 1 then redis.call('EXPIRE', KEYS[1], ARGV[1]) end return n"
for (let i = 0; i < 3; i++) {
  console.log(await client.eval(script, { keys: ['app:rl:ana'], arguments: ['60'] }))
}
await client.close()
EOF

$ node eval.ts
1
2
3
```

`eval` sends the whole script every call. For a script called often, register it.

## defineScript

`defineScript` declares a script once, with the number of keys, how to turn TypeScript arguments into Redis arguments, and its reply type. Registered in `createClient`'s `scripts`, it becomes a typed method; node-redis calls it with `EVALSHA` and falls back to `EVAL` on `NOSCRIPT`, the cache dance from [[lua-scripting]]:

```console runnable
$ cat > script.ts <<'EOF'
import { createClient, defineScript } from 'redis'

const incrCapped = defineScript({
  SCRIPT: "local n = redis.call('INCR', KEYS[1]) if n > tonumber(ARGV[1]) then redis.call('SET', KEYS[1], ARGV[1]) return tonumber(ARGV[1]) end return n",
  NUMBER_OF_KEYS: 1,
  parseCommand(parser, key: string, cap: number) {
    parser.pushKey(key)
    parser.push(cap.toString())
  },
  transformReply: undefined as unknown as () => number,
})

const client = createClient({ scripts: { incrCapped } })
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

await client.del('app:capped')
for (let i = 0; i < 4; i++) console.log(await client.incrCapped('app:capped', 3))
await client.close()
EOF

$ node script.ts
1
2
3
3

$ redis-cli SCRIPT EXISTS $(echo -n "local n = redis.call('INCR', KEYS[1]) if n > tonumber(ARGV[1]) then redis.call('SET', KEYS[1], ARGV[1]) return tonumber(ARGV[1]) end return n" | sha1sum | cut -d' ' -f1)
1) (integer) 1
```

`client.incrCapped('app:capped', 3)` is typed: a string key and a number cap, returning a number. The script is now in the server's cache under its SHA1.

## Functions

Functions ([[functions]]) are loaded once, and any client calls them by name. `functionLoad` loads a library, `fCall` calls a function, and `fCallRo` a `no-writes` one:

```console runnable
$ cat > functions.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const library = `#!lua name=appcounters
redis.register_function('bump', function(keys, args) return redis.call('INCRBY', keys[1], args[1]) end)
redis.register_function{function_name='peek', callback=function(keys) return redis.call('GET', keys[1]) end, flags={'no-writes'}}`

console.log(await client.functionLoad(library, { REPLACE: true }))
console.log(await client.fCall('bump', { keys: ['app:fn'], arguments: ['5'] }))
console.log(await client.fCallRo('peek', { keys: ['app:fn'], arguments: [] }))
await client.close()
EOF

$ node functions.ts
appcounters
5
5
```

Loading at startup with `REPLACE` makes deploying a new library version part of deploying the application. Calls return untyped replies; wrap them in small typed functions of your own.

```mistakes
- **Calling eval in a hot path.** It sends the script text every time; use defineScript or a function.
- **Passing key names as arguments.** Pass them in keys so a cluster can route them.
- **Forgetting the reply type of fCall.** It is untyped; wrap it.
```

## Practice

```quiz
id: sf-define
question: What does a script registered with defineScript send on each call?
options:
  - The full script text
  - text: EVALSHA with its hash, and EVAL only after NOSCRIPT
    correct: true
  - FCALL
  - Nothing until exec()
explain: node-redis manages the script cache.
```

```quiz
id: sf-ro
question: Which call can run a function flagged no-writes on a replica?
options:
  - fCall
  - text: fCallRo
    correct: true
  - eval
  - functionLoad
explain: It sends FCALL_RO.
```

```task
id: sf-limit
title: A rate limiter function
goal: |
  In `~/app/node-redis`, write `limit.ts`: it loads (with REPLACE) a library `applimits` with a function `hit` that increments `KEYS[1]`, sets a 60 second expiry on the first hit, and returns 1 while the count is at most `ARGV[1]` and 0 after. Then it calls `hit` 4 times on `app:rl:test` with a limit of 3, printing each reply on its own line.
setup: |
  mkdir -p /home/learner/app/node-redis
  cd /home/learner/app/node-redis && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/node-redis/tsconfig.json
  rm -f /home/learner/app/node-redis/limit.ts
  redis-cli FUNCTION DELETE applimits >/dev/null 2>&1 || true
  chown -R learner:learner /home/learner/app
  redis-cli DEL app:rl:test >/dev/null
hints:
  - "Lua: `local n = redis.call('INCR', keys[1]) if n == 1 then redis.call('EXPIRE', keys[1], 60) end if n <= tonumber(args[1]) then return 1 end return 0`"
  - "`await client.fCall('hit', { keys: ['app:rl:test'], arguments: ['3'] })`"
checks:
  - name: three allowed, one refused
    run: cd /home/learner/app/node-redis && redis-cli DEL app:rl:test > /dev/null && node limit.ts | tr '\n' ' '
    expect: "1 1 1 0 "
  - name: the library is loaded
    run: redis-cli FUNCTION LIST LIBRARYNAME applimits | sed -n 2p
    expect: applimits
  - name: the counter expires
    run: t=$(redis-cli TTL app:rl:test); [ "$t" -gt 0 ] && [ "$t" -le 60 ] && echo ok
    expect: ok
solution: |
  cd ~/app/node-redis
  cat > limit.ts <<'EOF'
  import { createClient } from 'redis'

  const client = createClient()
  client.on('error', (err) => console.error('Redis error:', err.message))
  await client.connect()
  await client.functionLoad(`#!lua name=applimits
  redis.register_function('hit', function(keys, args)
    local n = redis.call('INCR', keys[1])
    if n == 1 then redis.call('EXPIRE', keys[1], 60) end
    if n <= tonumber(args[1]) then return 1 end
    return 0
  end)`, { REPLACE: true })
  for (let i = 0; i < 4; i++) console.log(await client.fCall('hit', { keys: ['app:rl:test'], arguments: ['3'] }))
  await client.close()
  EOF
  node limit.ts
```
