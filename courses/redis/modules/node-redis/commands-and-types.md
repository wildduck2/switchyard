---
id: commands-and-types
title: Commands and their types
summary: "Call any Redis command from node-redis with typed arguments and replies: method names, option objects instead of flag words, replies typed as string or null, records for hashes, numbers for scores; let tsc catch the null you forgot; read binary values as Buffers with withTypeMapping; and fall back to sendCommand for anything without a method."
minutes: 30
objectives:
  - Map a Redis command to its node-redis method and option object
  - Read reply types, and handle `string | null` replies
  - Let `tsc` catch a missing null check or a wrong type
  - Read binary values as `Buffer` with `withTypeMapping`
  - Send any command with `sendCommand`
sources:
  - title: "node-redis guide"
    url: https://redis.io/docs/latest/develop/clients/nodejs/
  - title: "node-redis on GitHub"
    url: https://github.com/redis/node-redis
---

## Setup

```console runnable
$ mkdir -p ~/app/node-redis && cd ~/app/node-redis && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > tsconfig.json
```

## Methods and options

Each command is a method named in camel case: `HGETALL` is `hGetAll`, `ZRANGE` is `zRange`, `JSON.GET` is `json.get`. Flag words become option objects, so `SET k v EX 60 NX` is written with named fields that `tsc` checks:

```console runnable
$ cat > commands.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

console.log(await client.set('app:token', 'abc', { expiration: { type: 'EX', value: 60 }, condition: 'NX' }))
console.log(await client.set('app:token', 'xyz', { condition: 'NX' }))
console.log(await client.ttl('app:token'))

const product = await client.hGetAll('product:1')
console.log(product.name, Number(product.price) * 2)

await client.zAdd('app:scores', [{ score: 12.5, value: 'ada' }, { score: 9, value: 'bob' }])
console.log(await client.zRangeWithScores('app:scores', 0, -1))
console.log(await client.zScore('app:scores', 'ada'), typeof (await client.zScore('app:scores', 'ada')))

await client.close()
EOF

$ node commands.ts
OK
null
60
Tyrell quiet ergonomic chair 1782.66
[ { value: 'bob', score: 9 }, { value: 'ada', score: 12.5 } ]
12.5 number
```

The second `SET ... NX` returned `null`: the key existed. A hash comes back as a plain object of strings, a sorted set's members with their scores as objects, and a score as a JavaScript number, already converted from the string RESP2 sends. Values are strings unless the command returns a number: Redis stores strings, so `Number(...)` is your job.

## Types catch mistakes

The methods' types say what each reply can be. `GET` returns `string | null`, because the key may not exist, and `tsc` refuses code that forgets it:

```console runnable
$ cat > typed.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const stock: number = await client.get('stock:widget')
console.log(stock + 1)
await client.close()
EOF

$ tsc -p . 2>&1 | grep typed.ts
typed.ts(7,7): error TS2322: Type 'string | null' is not assignable to type 'number'.
```

The fix makes the missing case explicit:

```console runnable
$ sed -i "s/const stock: number = await client.get('stock:widget')/const stock = Number((await client.get('stock:widget')) ?? 0)/" typed.ts

$ tsc -p . && node typed.ts
1
```

## Binary values

Replies decode bulk strings as UTF-8 text by default, which corrupts binary data such as the lab's packed vectors. `withTypeMapping` returns a view of the client that maps a reply type to another JavaScript type, here `Buffer`:

```console runnable
$ cat > binary.ts <<'EOF'
import { createClient, RESP_TYPES } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const raw = client.withTypeMapping({ [RESP_TYPES.BLOB_STRING]: Buffer })
const bytes = await raw.hGet('doc:9', 'embedding') as unknown as Buffer
const floats = new Float32Array(new Uint8Array(bytes).buffer)
console.log(bytes.length, floats.length, floats[0].toFixed(4))
await client.close()
EOF

$ node binary.ts
1536 384 0.0209
```

Arguments may be `Buffer`s too, so writing a vector is `client.hSet(key, 'embedding', Buffer.from(floats.buffer))`.

## sendCommand

A command without a method, a module command or one newer than the client, goes through `sendCommand` with the arguments as strings. The reply is untyped, so give it a type yourself:

```console runnable
$ cat > raw.ts <<'EOF'
import { createClient } from 'redis'

const client = createClient()
client.on('error', (err) => console.error('Redis error:', err.message))
await client.connect()

const reply = await client.sendCommand(['OBJECT', 'ENCODING', 'product:1']) as string
console.log(reply)
await client.close()
EOF

$ node raw.ts
listpack
```

```mistakes
- **Assuming GET returns a string.** It returns string | null; handle the null.
- **Reading binary values as text.** Use withTypeMapping with Buffer.
- **Expecting numbers from hash fields.** Hash values are strings; convert them.
- **Building flag words by hand.** Use the option objects so tsc checks them.
```

## Practice

```quiz
id: ct-null
question: What type does client.get return?
options:
  - string
  - text: string | null
    correct: true
  - unknown
  - Buffer
explain: The key may not exist.
```

```quiz
id: ct-hash
question: What does client.hGetAll('product:1') return?
options:
  - An array of pairs
  - text: An object whose values are strings
    correct: true
  - A Map of numbers
  - JSON text
explain: Convert numeric fields yourself.
```

```task
id: ct-cart
title: A typed cart total
goal: |
  In `~/app/node-redis`, write `total.ts`: it reads the hash `app:cart` (fields are product ids, values are quantities) and each product's `price` from its `product:<id>` hash, and prints the cart total rounded to 2 decimals. `tsc -p .` must pass. The cart holds 2 of product 1 and 1 of product 2.
setup: |
  mkdir -p /home/learner/app/node-redis
  cd /home/learner/app/node-redis && echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true } }\n' > /home/learner/app/node-redis/tsconfig.json
  rm -f /home/learner/app/node-redis/total.ts
  chown -R learner:learner /home/learner/app
  redis-cli DEL app:cart >/dev/null
  redis-cli HSET app:cart 1 2 2 1 >/dev/null
hints:
  - "`const cart = await client.hGetAll('app:cart')` gives `{ '1': '2', '2': '1' }`."
  - "`Number(await client.hGet(`product:${id}`, 'price'))` for each id."
checks:
  - name: the total is right
    run: cd /home/learner/app/node-redis && expected=$(awk -v a="$(redis-cli HGET product:1 price)" -v b="$(redis-cli HGET product:2 price)" 'BEGIN {printf "%.2f", 2 * a + b}'); test "$(node total.ts)" = "$expected" && echo match
    expect: match
  - name: it type-checks
    run: cd /home/learner/app/node-redis && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/node-redis
  cat > total.ts <<'EOF'
  import { createClient } from 'redis'

  const client = createClient()
  client.on('error', (err) => console.error('Redis error:', err.message))
  await client.connect()
  const cart = await client.hGetAll('app:cart')
  let total = 0
  for (const [id, qty] of Object.entries(cart)) {
    total += Number(qty) * Number(await client.hGet(`product:${id}`, 'price'))
  }
  console.log(total.toFixed(2))
  await client.close()
  EOF
  node total.ts
```
