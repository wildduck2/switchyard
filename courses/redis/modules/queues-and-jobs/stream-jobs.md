---
id: stream-jobs
title: Jobs on streams, with retries and dead letters
summary: "Build an email job system on a stream and a consumer group: workers read with XREADGROUP, acknowledge and delete with XACKDEL, take over a crashed worker's jobs with XAUTOCLAIM as a visibility timeout, retry failures, and move a job that keeps failing to a dead-letter stream after three deliveries."
minutes: 45
objectives:
  - Produce jobs into a stream with a length cap, and consume them with a consumer group
  - Acknowledge and delete finished jobs in one step with `XACKDEL`
  - Use `XAUTOCLAIM` as a visibility timeout, so a crashed worker's jobs are taken over
  - Retry failed jobs, and move a job to a dead-letter stream after a number of deliveries
  - Inspect the system with `XPENDING`, `XINFO` and `XRANGE`
sources:
  - title: "Streaming with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/streaming/
  - title: "Streaming in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/streaming/nodejs/
  - title: "XAUTOCLAIM"
    url: https://redis.io/docs/latest/commands/xautoclaim/
---

## Setup

```console runnable
$ mkdir -p ~/app/jobs && cd ~/app/jobs && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

## Why a stream

The list queue of the last lesson works, but each guarantee had to be built by hand: processing lists, recovery on restart, a supervisor for dead workers. A stream with a consumer group ([[consumer-groups]]) has them built in. The group hands each entry to one consumer, remembers it as **pending** until acknowledged, records how many times it was delivered, and lets any consumer claim entries that have been pending too long. A queue with retries and dead letters is a small amount of code on top.

## Producing

```console runnable
$ redis-cli DEL jobs:email jobs:email:dead > /dev/null; redis-cli XGROUP CREATE jobs:email mailers 0 MKSTREAM
OK

$ cat > produce.ts <<'EOF'
import { createClient } from 'redis'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const recipients = ['ana', 'bo', 'cy', 'dee', 'eli', 'bounce@invalid', 'fay', 'gus', 'hal', 'ivy']
for (const to of recipients) {
  await redis.xAdd('jobs:email', '*', { to: to.includes('@') ? to : `${to}@example.com`, template: 'welcome' }, {
    TRIM: { strategy: 'MAXLEN', strategyModifier: '~', threshold: 100000 },
  })
}
console.log('stream length:', await redis.xLen('jobs:email'))
await redis.close()
EOF

$ node produce.ts
stream length: 10
```

Ten welcome emails, one of them to an address that will never accept mail. `MAXLEN ~ 100000` caps the stream in case consumers fall far behind; the `~` lets Redis trim in whole blocks, which is cheaper ([[stream-retention]]).

## The worker

```console runnable
$ cat > mailer.ts <<'EOF'
import { createClient } from 'redis'

const name = process.argv[2] ?? 'm1'
const crashAfter = Number(process.argv[3] ?? Infinity)
const STREAM = 'jobs:email'
const GROUP = 'mailers'
const DEAD = 'jobs:email:dead'
const VISIBILITY_MS = 500
const MAX_DELIVERIES = 3

type Entry = { id: string, message: Record<string, string> }
const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

async function send(job: Record<string, string>): Promise<void> {
  await sleep(20)
  if (job.to.endsWith('@invalid')) throw new Error('mailbox does not exist')
}

let sent = 0, reclaimed = 0, failures = 0, dead = 0

async function handle(entry: Entry): Promise<void> {
  if (sent === crashAfter) {
    console.log(`${name} crashed while sending to ${entry.message.to}`)
    process.exit(1)
  }
  try {
    await send(entry.message)
    await redis.xAckDel(STREAM, GROUP, entry.id)
    sent++
  } catch (err) {
    failures++
    const [pending] = await redis.xPendingRange(STREAM, GROUP, entry.id, entry.id, 1)
    if (pending && pending.deliveriesCounter >= MAX_DELIVERIES) {
      await redis.multi()
        .xAdd(DEAD, '*', { ...entry.message, error: (err as Error).message, attempts: String(pending.deliveriesCounter) })
        .xAckDel(STREAM, GROUP, entry.id)
        .exec()
      dead++
    }
  }
}

while (true) {
  const claim = await redis.xAutoClaim(STREAM, GROUP, name, VISIBILITY_MS, '0-0', { COUNT: 10 })
  const old = claim.messages.filter((m) => m !== null) as Entry[]
  reclaimed += old.length
  for (const entry of old) await handle(entry)

  const reply = await redis.xReadGroup(GROUP, name, { key: STREAM, id: '>' }, { COUNT: 10, BLOCK: 200 })
  const fresh = (reply as unknown as Array<{ messages: Entry[] }> | null)?.[0]?.messages ?? []
  for (const entry of fresh) await handle(entry)

  if (old.length === 0 && fresh.length === 0 && (await redis.xPending(STREAM, GROUP)).pending === 0) break
}
console.log(`${name}: sent ${sent}, reclaimed ${reclaimed}, failed attempts ${failures}, dead-lettered ${dead}`)
await redis.close()
EOF
```

Each pass of the loop does two things:

1. **`XAUTOCLAIM`** takes over entries that have been pending, delivered to some consumer but not acknowledged, for at least `VISIBILITY_MS`. That is the **visibility timeout**: a job a worker took and did not finish in time becomes available again, whether the worker crashed, hung, or failed the job. Claiming also counts as a delivery.
2. **`XREADGROUP ... >`** reads new entries, blocking up to 200 ms.

A sent email is acknowledged and deleted in one step with **`XACKDEL`** (8.2), so the stream holds only unfinished work. A failure is simply not acknowledged: the entry stays pending and comes back through `XAUTOCLAIM` after the timeout, a retry with a built-in delay. Once an entry has been delivered `MAX_DELIVERIES` times, read from `XPENDING`'s delivery counter, it is copied to the **dead-letter stream** with the error and removed from the work stream, in one transaction, for a person to look at. The worker stops when nothing is new and nothing is pending; a real one would keep running.

`xReadGroup`'s reply is loosely typed, so `Entry` states the shape, as in [[caching-and-sessions]]'s write-behind worker.

## A crash, a takeover, and a poison job

```console runnable
$ node mailer.ts m1 3
m1 crashed while sending to dee@example.com

$ redis-cli XPENDING jobs:email mailers
1) (integer) 7
2) "1794585245344-0"
3) "1794585245354-0"
4) 1) 1) "m1"
      2) "7"

$ node mailer.ts m2
m2: sent 6, reclaimed 8, failed attempts 2, dead-lettered 1
```

Worker `m1` read ten entries at once, sent three, and died. The other seven stayed pending against `m1`: `XPENDING` shows 7 entries, the first and last ids, and the consumer holding them. `m2` started, found nothing new to read, and after half a second claimed `m1`'s seven with `XAUTOCLAIM`. It sent six. The seventh, to `bounce@invalid`, was on its second delivery, since `m1`'s read was its first; it failed, was claimed once more after the timeout and failed again. That third delivery reached the limit, so it went to the dead letters: 8 claims and 2 failed attempts in all.

```console runnable
$ redis-cli XLEN jobs:email
(integer) 0

$ redis-cli XRANGE jobs:email:dead - +
1) 1) "1794585248136-0"
   2) 1) "to"
      2) "bounce@invalid"
      3) "template"
      4) "welcome"
      5) "error"
      6) "mailbox does not exist"
      7) "attempts"
      8) "3"

$ redis-cli XINFO GROUPS jobs:email | grep --no-group-separator -A1 -x 'pending\|entries-read\|lag'
pending
0
entries-read
10
lag
0

$ tsc -p . && echo types ok
types ok
```

The work stream is empty: every entry was sent and deleted, or dead-lettered. The dead letter keeps the job's fields plus the error and the number of attempts. The group read all 10 entries, has nothing pending, and has no lag behind the stream. Every email except the bad one was sent exactly once, although a worker died halfway.

## Choosing the timeout and the attempts

- **The visibility timeout** must be longer than a job normally takes, or a slow but healthy worker loses its job to another and the job runs twice. Half a second suits a demo; real email jobs might use 30 seconds or more.
- **Retries** are spaced by the timeout. For backoff that grows, put the failed job on a delayed sorted set, as in the list lesson, instead of leaving it pending.
- **Dead letters** need an owner: an alert when the stream grows, and a way to replay an entry after the cause is fixed, by `XADD`ing its fields back to the work stream.

Libraries such as BullMQ for Node.js package these patterns, on lists, sorted sets and streams, into a full job system; knowing the commands underneath helps when one misbehaves.

```mistakes
- **Never acknowledging.** Entries stay pending forever and the pending list grows without bound.
- **A visibility timeout shorter than the job.** Healthy workers lose jobs to others, and jobs run twice.
- **Retrying a poison job forever.** It blocks workers and floods logs; cap the deliveries and dead-letter it.
- **XACK without deleting, on a stream that is not trimmed.** Finished jobs pile up; use XACKDEL or a MAXLEN cap.
```

## Practice

```quiz
id: sj-visibility
question: What does XAUTOCLAIM with a min-idle-time of 30000 do in a job system?
options:
  - Deletes jobs older than 30 s
  - text: Takes over jobs another consumer has held unacknowledged for at least 30 s
    correct: true
  - Blocks for 30 s
  - Acknowledges old jobs
explain: That is the visibility timeout.
```

```quiz
id: sj-counter
question: Where does the worker learn how many times a job has been delivered?
options:
  - From the entry's fields
  - text: From XPENDING's delivery counter for that entry
    correct: true
  - From XLEN
  - From a separate hash
explain: Every delivery and claim increments it.
```

```quiz
id: sj-ackdel
question: What does XACKDEL do that XACK does not?
options:
  - It retries the entry
  - text: It also deletes the entry from the stream
    correct: true
  - It moves the entry to another group
  - It blocks
explain: The stream then holds only unfinished work.
```

```quiz
id: sj-dead
question: Why move a job that failed three times to a dead-letter stream?
options:
  - To delete it quietly
  - text: So it stops consuming retries, and a person can inspect and replay it
    correct: true
  - Redis requires it
  - To speed up XLEN
explain: The dead letter keeps the fields and the error.
```

```task
id: sj-claim
title: Take over a stuck job
goal: |
  In the stream `jobs:lab` with the group `workers`, consumer `crashed` holds one pending job and will never come back. As consumer `rescuer`, claim every job that has been pending for at least 1000 ms, then acknowledge and delete each one you claimed. The group must end with nothing pending and the stream must be empty.
setup: |
  redis-cli DEL jobs:lab >/dev/null
  redis-cli XGROUP CREATE jobs:lab workers 0 MKSTREAM >/dev/null
  redis-cli XADD jobs:lab '*' task resize >/dev/null
  redis-cli XREADGROUP GROUP workers crashed COUNT 1 STREAMS jobs:lab '>' >/dev/null
  i=0; until [ "$(redis-cli XPENDING jobs:lab workers - + 1 | sed -n 3p)" -ge 1100 ] 2>/dev/null || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli XAUTOCLAIM jobs:lab workers rescuer 1000 0-0` prints the next cursor, then the claimed entries; piped, the first entry id is on the second line."
  - "`redis-cli XACKDEL jobs:lab workers IDS 1 <id>`"
checks:
  - name: nothing pending
    run: redis-cli XPENDING jobs:lab workers | head -1
    expect: "0"
  - name: the stream is empty
    run: redis-cli XLEN jobs:lab
    expect: "0"
  - name: the rescuer claimed it
    run: redis-cli XINFO CONSUMERS jobs:lab workers | grep -c -x rescuer
    expect: "1"
solution: |
  id=$(redis-cli XAUTOCLAIM jobs:lab workers rescuer 1000 0-0 | sed -n 2p)
  redis-cli XACKDEL jobs:lab workers IDS 1 $id
```
