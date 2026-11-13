---
id: locks
title: Locks with SET NX PX
summary: "Make sure only one process at a time runs a piece of work. Take a lock with SET NX PX and a random token, watch three racing processes without and with it, see how a naive DEL unlock frees someone else's lock after a pause, and fix it with DELEX IFEQ. Extend a lease with SET IFEQ while the work runs, and package unlock and extend as functions for servers older than 8.4."
minutes: 40
objectives:
  - Take a lock with `SET key token NX PX ms`, and explain each part
  - Show three processes racing without a lock, and serialised with one
  - Show how `DEL` can release another holder's lock, and release safely with `DELEX ... IFEQ`
  - Extend a lease while working with `SET ... IFEQ ... PX`
  - Write unlock and extend as Redis functions for servers before 8.4
sources:
  - title: "Distributed locks with Redis"
    url: https://redis.io/docs/latest/develop/clients/patterns/distributed-locks/
  - title: "SET"
    url: https://redis.io/docs/latest/commands/set/
  - title: "DELEX"
    url: https://redis.io/docs/latest/commands/delex/
---

## Setup

```console runnable
$ mkdir -p ~/app/locks && cd ~/app/locks && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## Why a lock

Some work must not run twice at once: a nightly report that would send every customer two emails, a token refresh against an API that invalidates the previous token, a read-modify-write on a system with no transactions of its own. When that work can start on any of several servers, they need a shared place to agree who goes. A Redis key can be that place.

## Three processes, no lock

`job.ts` stands in for such work. It logs when it starts and ends, and takes 300 ms:

```console runnable
$ cat > job.ts <<'EOF'
import { createClient } from 'redis'
import { randomBytes } from 'node:crypto'

const name = process.argv[2] ?? 'a'
const useLock = process.argv[3] === 'lock'
const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const token = randomBytes(16).toString('hex')
if (useLock) {
  const got = await redis.set('lock:report', token, { condition: 'NX', expiration: { type: 'PX', value: 5000 } })
  if (got === null) {
    await redis.rPush('log:report', `${name} skipped: lock held`)
    await redis.close()
    process.exit(0)
  }
}
await redis.rPush('log:report', `${name} start`)
await sleep(300)
await redis.rPush('log:report', `${name} end`)
if (useLock) await redis.delEx('lock:report', { condition: 'IFEQ', matchValue: token })
await redis.close()
EOF

$ redis-cli DEL log:report lock:report > /dev/null; (node job.ts a & node job.ts b & node job.ts c & wait); redis-cli LRANGE log:report 0 -1
1) "b start"
2) "a start"
3) "c start"
4) "b end"
5) "a end"
6) "c end"
```

All three ran at once: three reports.

## SET NX PX

The lock is one command:

```text
SET lock:report <token> NX PX 5000
```

- **`NX`**: set only if the key does not exist. Of several processes racing, exactly one gets `OK`; the others get nil. Redis runs commands one at a time, so there is no tie.
- **`PX 5000`**: the lock expires after 5 seconds by itself. If the holder crashes, the lock frees itself instead of blocking everyone forever. This makes it a **lease**: held for a bounded time, not owned.
- **`<token>`**: a random value unique to this holder, so the holder can later prove the lock is still its own.

```console runnable
$ redis-cli DEL log:report > /dev/null; (node job.ts a lock & node job.ts b lock & node job.ts c lock & wait); redis-cli LRANGE log:report 0 -1
1) "b start"
2) "c skipped: lock held"
3) "a skipped: lock held"
4) "b end"

$ redis-cli EXISTS lock:report
(integer) 0
```

One process won; the other two found the lock held and skipped the run, which suits a nightly job. Work that must happen eventually would instead retry after a short, randomised wait. After the work, the winner released the lock, so the key is gone.

## The unlock that frees someone else's lock

Releasing with a plain `DEL` looks fine until a holder runs past its lease, through a long garbage-collection pause, a slow network, or simply slow work:

```console runnable
$ cat > pause.ts <<'EOF'
import { createClient } from 'redis'

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))
const connect = async () => {
  const c = createClient()
  c.on('error', (err) => console.error('Redis error:', err.message))
  await c.connect()
  return c
}
const [a, b, c] = await Promise.all([connect(), connect(), connect()])
const take = (r: typeof a, token: string) => r.set('lock:pause', token, { condition: 'NX', expiration: { type: 'PX', value: 500 } })

for (const safe of [false, true]) {
  await a.del('lock:pause')
  console.log(safe ? '-- with DELEX IFEQ' : '-- with DEL')
  console.log('A takes the lock:', await take(a, 'token-A'))
  await sleep(700)
  console.log('A paused 700 ms; B takes it:', await take(b, 'token-B'))
  const released = safe ? await a.delEx('lock:pause', { condition: 'IFEQ', matchValue: 'token-A' }) : await a.del('lock:pause')
  console.log('A wakes and releases:', released)
  console.log('C tries while B still works:', await take(c, 'token-C'))
}
await Promise.all([a.close(), b.close(), c.close()])
EOF

$ node pause.ts
-- with DEL
A takes the lock: OK
A paused 700 ms; B takes it: OK
A wakes and releases: 1
C tries while B still works: OK
-- with DELEX IFEQ
A takes the lock: OK
A paused 700 ms; B takes it: OK
A wakes and releases: 0
C tries while B still works: null
```

With `DEL`, A's late release deleted **B's** lock, and C walked in while B was still working: two holders at once. `DELEX key IFEQ token` (8.4, from [[strings]]) deletes the key only if its value is still the caller's token. A's release did nothing, and B's lock held.

## Extending a lease

Work that may outlast the lease should extend it while it runs, again only if the lock is still its own. `SET ... IFEQ token PX` resets the expiry only when the value matches:

```console runnable
$ redis-cli SET lock:long token-A NX PX 1000
OK

$ redis-cli SET lock:long token-A IFEQ token-A PX 30000
OK

$ redis-cli PTTL lock:long
(integer) 29995

$ redis-cli SET lock:long token-B IFEQ token-A PX 30000
OK

$ redis-cli SET lock:long token-A IFEQ token-A PX 30000
(nil)
```

The first `IFEQ` extended A's lease to 30 seconds. The next two lines show the condition at work: a set with `IFEQ token-A` and the value `token-B` stands in for a handover, after which A's attempt to extend fails with nil, telling A it has lost the lock and must stop. A holder typically extends every third of its lease in a timer, and aborts its work when an extension fails.

## Before 8.4: unlock and extend as functions

`DELEX` and `SET IFEQ` are new in 8.4. On older servers, the compare-and-delete must be a script, so that no other client can change the key between the comparison and the delete. As a function library ([[functions]]), loaded once:

```console runnable
$ cat > locks.lua <<'EOF'
#!lua name=locks

redis.register_function('unlock', function(keys, args)
  if redis.call('GET', keys[1]) == args[1] then return redis.call('DEL', keys[1]) end
  return 0
end)

redis.register_function('extend', function(keys, args)
  if redis.call('GET', keys[1]) == args[1] then return redis.call('PEXPIRE', keys[1], args[2]) end
  return 0
end)
EOF

$ redis-cli -x FUNCTION LOAD REPLACE < locks.lua
"locks"

$ redis-cli SET lock:fn token-X NX PX 5000
OK

$ redis-cli FCALL unlock 1 lock:fn token-Y
(integer) 0

$ redis-cli FCALL extend 1 lock:fn token-X 20000
(integer) 1

$ redis-cli FCALL unlock 1 lock:fn token-X
(integer) 1

$ tsc -p . && echo types ok
types ok
```

The wrong token unlocked nothing; the right one extended and then released. These two functions are exactly what `DELEX IFEQ` and `SET IFEQ PX` do natively.

```mistakes
- **SET NX without PX.** A holder that crashes leaves the lock forever.
- **SETNX then EXPIRE.** A crash between them leaves a lock with no expiry; use SET with NX and PX together.
- **The same token for every holder.** Any holder can then release any other's lock; generate a random token per acquisition.
- **Unlocking with DEL.** A holder past its lease deletes the next holder's lock; compare the token.
- **A lease shorter than the work, never extended.** The lock expires mid-work and a second holder starts.
```

## Practice

```quiz
id: lk-nx
question: Three processes run SET lock t NX PX 5000 at the same moment. What happens?
options:
  - All three get OK
  - text: Exactly one gets OK; the others get nil
    correct: true
  - The last one wins
  - They all get an error
explain: Redis runs commands one at a time.
```

```quiz
id: lk-px
question: Why does the lock need PX?
options:
  - For speed
  - text: So a holder that crashes cannot block everyone forever
    correct: true
  - To make NX work
  - To store the token
explain: The lock becomes a lease.
```

```quiz
id: lk-token
question: Why must each holder use its own random token?
options:
  - For logging
  - text: So a release or extension can check that the lock is still its own
    correct: true
  - NX requires it
  - To make the key unique
explain: DELEX IFEQ compares it.
```

```quiz
id: lk-del
question: A holder pauses past its lease, another process takes the lock, then the first runs DEL. What is the result?
options:
  - Nothing; DEL checks ownership
  - text: The second holder's lock is deleted, and a third process can take it while the second still works
    correct: true
  - Redis refuses the DEL
  - The first holder gets its lock back
explain: Release with DELEX IFEQ instead.
```

```quiz
id: lk-extend
question: A holder's SET lock token IFEQ token PX 30000 returns nil. What should it do?
options:
  - Retry until OK
  - text: Stop the work; it no longer holds the lock
    correct: true
  - DEL the lock and retake it
  - Ignore it
explain: Someone else's value is in the key.
```

```task
id: lk-nightly
title: A nightly job behind a lock
goal: |
  In `~/app/locks`, write `nightly.ts`: it takes the lock `lock:nightly` with a random token, `NX`, and a 10-second expiry. If it gets the lock, it increments `nightly:runs`, releases the lock only if it still holds it, and prints `ran`. If the lock is held, it prints `skipped` and changes nothing.
setup: |
  mkdir -p /home/learner/app/locks
  cd /home/learner/app/locks
  echo '{ "type": "module" }' > package.json
  printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
  rm -f nightly.ts
  chown -R learner:learner /home/learner/app
  redis-cli DEL lock:nightly nightly:runs >/dev/null
hints:
  - "`await redis.set('lock:nightly', token, { condition: 'NX', expiration: { type: 'PX', value: 10000 } })` returns `null` when the lock is held."
  - "`await redis.delEx('lock:nightly', { condition: 'IFEQ', matchValue: token })`"
checks:
  - name: it runs and releases the lock
    run: cd /home/learner/app/locks && redis-cli DEL lock:nightly nightly:runs > /dev/null && node nightly.ts && redis-cli EXISTS lock:nightly && redis-cli GET nightly:runs
    expect: |
      ran
      0
      1
  - name: it skips while someone else holds the lock
    run: cd /home/learner/app/locks && redis-cli SET lock:nightly other PX 10000 > /dev/null && node nightly.ts && redis-cli GET lock:nightly && redis-cli GET nightly:runs
    expect: |
      skipped
      other
      1
  - name: it type-checks
    run: cd /home/learner/app/locks && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/app/locks
  cat > nightly.ts <<'EOF'
  import { createClient } from 'redis'
  import { randomBytes } from 'node:crypto'

  const redis = createClient()
  redis.on('error', (err) => console.error('Redis error:', err.message))
  await redis.connect()
  const token = randomBytes(16).toString('hex')
  const got = await redis.set('lock:nightly', token, { condition: 'NX', expiration: { type: 'PX', value: 10000 } })
  if (got === null) {
    console.log('skipped')
  } else {
    await redis.incr('nightly:runs')
    await redis.delEx('lock:nightly', { condition: 'IFEQ', matchValue: token })
    console.log('ran')
  }
  await redis.close()
  EOF
  node nightly.ts
```
