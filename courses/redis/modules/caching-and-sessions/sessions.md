---
id: sessions
title: Sessions
summary: "Store web sessions in Redis: a random token names a hash that holds the session, a sliding TTL ends it after inactivity, a set per user allows logging out everywhere, and hash field expiry gives a one-time code its own lifetime inside the session, consumed atomically with HGETDEL."
minutes: 35
objectives:
  - Create sessions as hashes named by unguessable tokens
  - Slide the expiry on each request, pipelining the read and the refresh
  - Log out one session, and every session of a user, with a per-user set
  - Give one field its own lifetime with `HSETEX`, read it with `HTTL`, and consume it once with `HGETDEL`
  - Know the security rules for session tokens
sources:
  - title: "Session store with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/session-store/
  - title: "Session store in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/session-store/nodejs/
---

## Setup

```console runnable
$ mkdir -p ~/app/sessions && cd ~/app/sessions && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## Why Redis for sessions

A web application that runs on several servers cannot keep sessions in one server's memory: the next request may land on another server. A shared store fixes that, and sessions suit Redis well. Every request reads its session, so reads must be fast; sessions end by themselves after inactivity, which TTLs do for free; and losing a session costs a user a fresh login, not data.

## The session module

A session is a hash ([[hashes]]) named `session:<token>`, where the token is 32 random bytes: unguessable, and meaningless if it leaks into a log. Every request that uses the session pushes its expiry back, a **sliding** expiry, so a session ends 30 minutes after its last use rather than after its first. A set per user records that user's tokens:

```console runnable
$ cat > sessions.ts <<'EOF'
import { createClient } from 'redis'
import { randomBytes } from 'node:crypto'

export const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const IDLE = 1800
const key = (token: string) => `session:${token}`

export async function createSession(userId: string, data: Record<string, string>): Promise<string> {
  const token = randomBytes(32).toString('base64url')
  await redis.multi()
    .hSet(key(token), { ...data, user: userId, created: new Date().toISOString() })
    .expire(key(token), IDLE)
    .sAdd(`user:${userId}:sessions`, token)
    .exec()
  return token
}

export async function getSession(token: string): Promise<Record<string, string> | null> {
  const [session] = await Promise.all([redis.hGetAll(key(token)), redis.expire(key(token), IDLE)])
  return session.user ? session : null
}

export async function destroySession(token: string): Promise<void> {
  const userId = await redis.hGet(key(token), 'user')
  await redis.del(key(token))
  if (userId) await redis.sRem(`user:${userId}:sessions`, token)
}

export async function destroyAllSessions(userId: string): Promise<number> {
  const tokens = await redis.sMembers(`user:${userId}:sessions`)
  if (tokens.length > 0) await redis.del(tokens.map(key))
  await redis.del(`user:${userId}:sessions`)
  return tokens.length
}
EOF
```

`createSession` runs in a transaction ([[transactions]]), so a session never exists without its expiry or its entry in the user's set. `getSession` sends `HGETALL` and `EXPIRE` together with `Promise.all`, which node-redis pipelines into one round trip ([[node-redis]]); `EXPIRE` on a missing key does nothing, so an expired session stays gone.

## Using it

```console runnable
$ cat > login.ts <<'EOF'
import { writeFileSync } from 'node:fs'
import { createSession, getSession, redis } from './sessions.ts'

const token = await createSession('7', { theme: 'dark', cart: '[]' })
writeFileSync('token.txt', token)
console.log('token:', token.length, 'characters')
console.log(await getSession(token))
console.log(await getSession('no-such-token'))
await redis.close()
EOF

$ node login.ts
token: 43 characters
{
  theme: 'dark',
  cart: '[]',
  user: '7',
  created: '2026-11-13T15:30:06.811Z'
}
null

$ redis-cli HGETALL session:$(cat token.txt)
1) "theme"
2) "dark"
3) "cart"
4) "[]"
5) "user"
6) "7"
7) "created"
8) "2026-11-13T15:30:06.811Z"

$ redis-cli TTL session:$(cat token.txt)
(integer) 1800
```

32 bytes in base64url make a 43-character token, saved to `token.txt` so the next commands can name the session. A wrong token returned `null`, and the session expires 1,800 seconds after its last read.

Keep sessions small: the whole hash is read on every request. Large or rarely needed data, such as an order history, belongs in its own keys, read only when a page needs it.

## Logging out everywhere

`destroySession` ends one session. After a password change or a stolen laptop, a user needs every session ended, which is what the per-user set is for:

```console runnable
$ cat > logout.ts <<'EOF'
import { createSession, destroyAllSessions, getSession, redis } from './sessions.ts'

const phone = await createSession('9', { device: 'phone' })
const laptop = await createSession('9', { device: 'laptop' })
console.log('sessions for user 9:', await redis.sCard('user:9:sessions'))
console.log('ended', await destroyAllSessions('9'))
console.log('phone:', await getSession(phone), ' laptop:', await getSession(laptop))
await redis.close()
EOF

$ node logout.ts
sessions for user 9: 2
ended 2
phone: null  laptop: null
```

Sessions that expire on their own leave their tokens behind in the user's set. They are harmless (deleting a missing key does nothing) and can be pruned when the set is read: an `EXISTS` per token, then `SREM` of the dead ones.

## A field with its own lifetime

A login step often adds something short-lived to the session, such as a one-time code sent by email, valid for 5 minutes. Hash field expiry ([[hashes]]) gives one field its own TTL inside a hash that keeps its longer one. `HSETEX` sets fields and their expiry together, and `HGETDEL` reads a field and deletes it in one step, so a code can be used only once:

```console runnable
$ cat > otp.ts <<'EOF'
import { readFileSync } from 'node:fs'
import { redis } from './sessions.ts'

const key = `session:${readFileSync('token.txt', 'utf8')}`
await redis.hSetEx(key, { otp: '482913' }, { expiration: { type: 'EX', value: 300 } })
console.log('code ttl:', await redis.hTTL(key, 'otp'), ' session ttl:', await redis.ttl(key))

const [first] = await redis.hGetDel(key, 'otp')
const [second] = await redis.hGetDel(key, 'otp')
console.log('first use:', first === '482913', ' second use:', second === '482913')
await redis.close()
EOF

$ node otp.ts
code ttl: [ 300 ]  session ttl: 1798
first use: true  second use: false

$ tsc -p . && echo types ok
types ok
```

The code lives 300 seconds while the session keeps its own TTL of about 1,800. The first `HGETDEL` returned the code and removed it; the second found nothing, so replaying the code fails, even if two requests race, since `HGETDEL` is a single atomic command.

## Rules for session tokens

- **Random and long.** 128 bits at the very least; 32 bytes from `randomBytes` give 256. Never build a token from the user id or a timestamp.
- **A new token at login.** Issuing a fresh token when a user logs in stops an attacker who planted a token in the victim's browser beforehand, a session fixation attack.
- **Cookies flagged `HttpOnly`, `Secure` and `SameSite`,** so scripts cannot read the token and it travels only over HTTPS.
- **Server-side expiry.** The TTL in Redis is what ends a session; a cookie's own expiry is only a hint to the browser.

```mistakes
- **A fixed TTL set only at login.** Active users are logged out mid-task; slide it on each request.
- **Putting the user id in the key.** Anyone who can guess an id can hijack the session.
- **Keeping large data in the session hash.** It is read on every request.
- **Checking a one-time code with HGET and deleting it after.** Two racing requests can both pass; use HGETDEL.
```

## Practice

```quiz
id: ss-slide
question: What does a sliding expiry do?
options:
  - Ends every session 30 minutes after login
  - text: Pushes the expiry back on each use, so a session ends after 30 idle minutes
    correct: true
  - Expires fields one by one
  - Moves sessions between servers
explain: getSession refreshes the TTL with EXPIRE.
```

```quiz
id: ss-all
question: How does the module end every session of user 9?
options:
  - SCAN for session:* and check each user field
  - text: Read the set user:9:sessions and delete each session key
    correct: true
  - FLUSHDB
  - Wait for the TTLs
explain: The per-user set is the index from user to tokens.
```

```quiz
id: ss-otp
question: Why consume a one-time code with HGETDEL instead of HGET and HDEL?
options:
  - It is shorter
  - text: It is atomic, so two racing requests cannot both read the code
    correct: true
  - HDEL does not exist
  - HGET ignores field TTLs
explain: The first caller gets the code; the second gets nil.
```

```quiz
id: ss-field-ttl
question: A session hash has a TTL of 1800 s, and its otp field was set with HSETEX ... EX 300. What happens after 300 s?
options:
  - The whole session expires
  - text: Only the otp field disappears; the session lives on
    correct: true
  - Nothing; field TTLs need a module
  - The session TTL drops to 300
explain: Field expiry is independent of the key's own TTL.
```

```task
id: ss-trust
title: Remember this device
goal: |
  The session `session:lab-token` exists, with a TTL of 1800 seconds. In `~/app/sessions`, write `trust.ts`: it sets the field `trusted` to `1` in that session with a field TTL of 600 seconds, without changing the session's own TTL, and prints the field's remaining TTL as a number. `node trust.ts` must print `600`.
setup: |
  mkdir -p /home/learner/app/sessions
  cd /home/learner/app/sessions
  echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
  rm -f trust.ts
  chown -R learner:learner /home/learner/app
  redis-cli DEL session:lab-token >/dev/null
  redis-cli HSET session:lab-token user 4 theme light >/dev/null
  redis-cli EXPIRE session:lab-token 1800 >/dev/null
hints:
  - "`await redis.hSetEx('session:lab-token', { trusted: '1' }, { expiration: { type: 'EX', value: 600 } })`"
  - "`const [ttl] = await redis.hTTL('session:lab-token', 'trusted') ?? []`: the reply is an array with one number, or null if the key is missing."
checks:
  - name: it prints the field TTL
    run: cd /home/learner/app/sessions && node trust.ts
    expect: "600"
  - name: the field is set with its own TTL
    run: t=$(redis-cli HTTL session:lab-token FIELDS 1 trusted); [ "$t" -gt 0 ] && [ "$t" -le 600 ] && redis-cli HGET session:lab-token trusted
    expect: "1"
  - name: the session keeps its longer TTL
    run: t=$(redis-cli TTL session:lab-token); [ "$t" -gt 600 ] && echo ok
    expect: ok
solution: |
  cd ~/app/sessions
  cat > trust.ts <<'EOF'
  import { createClient } from 'redis'

  const redis = createClient()
  redis.on('error', (err) => console.error('Redis error:', err.message))
  await redis.connect()
  await redis.hSetEx('session:lab-token', { trusted: '1' }, { expiration: { type: 'EX', value: 600 } })
  const [ttl] = await redis.hTTL('session:lab-token', 'trusted') ?? []
  console.log(ttl)
  await redis.close()
  EOF
  node trust.ts
```
