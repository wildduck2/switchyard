---
id: list-queues
title: A reliable job queue on lists
summary: "Build a background job queue in TypeScript on lists: producers push, workers in separate processes block with BLMOVE into a processing list of their own, so a crashed worker's job is never lost and is recovered on restart. Add delayed jobs on a sorted set promoted by a script, and priorities with BLMPOP."
minutes: 45
objectives:
  - Push jobs and run several worker processes that block on the queue
  - Make the queue reliable with `BLMOVE` into a per-worker processing list, and `LREM` on completion
  - Crash a worker mid-job and recover its job on restart
  - Schedule delayed jobs on a sorted set, promoted atomically by a script
  - Serve high-priority jobs first with `BLMPOP` over several lists
sources:
  - title: "Job queue with Redis"
    url: https://redis.io/docs/latest/develop/use-cases/job-queue/
  - title: "Job queue in Node.js"
    url: https://redis.io/docs/latest/develop/use-cases/job-queue/nodejs/
  - title: "BLMOVE"
    url: https://redis.io/docs/latest/commands/blmove/
---

## Setup

```console runnable
$ mkdir -p ~/app/jobs && cd ~/app/jobs && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json

$ redis-cli DEL jobs:queue jobs:seq jobs:done jobs:delayed jobs:high jobs:low > /dev/null; redis-cli --scan --pattern 'jobs:processing:*' | xargs -r redis-cli DEL > /dev/null
```

## Why a queue

Some work should not happen inside a web request: resizing an uploaded image, sending an email, calling a slow partner API. The request puts a **job** on a queue and returns at once; **workers**, separate processes, take jobs off and do them. Redis lists ([[lists]]) make a simple, fast queue: producers push on one end, workers pop from the other, and a blocking pop lets an idle worker wait without polling. The System Design course's queues module discusses when a queue is the right tool; this lesson builds one.

## Producer and workers

The producer pushes JSON jobs on the left of `jobs:queue`, each with an id from a counter:

```console runnable
$ cat > enqueue.ts <<'EOF'
import { createClient } from 'redis'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const count = Number(process.argv[2] ?? 10)
await Promise.all(Array.from({ length: count }, async () => {
  const id = await redis.incr('jobs:seq')
  await redis.lPush('jobs:queue', JSON.stringify({ id, image: `upload-${id}.jpg` }))
}))
console.log(`queued ${count}, queue length ${await redis.lLen('jobs:queue')}`)
await redis.close()
EOF
```

A plain `BRPOP` would hand a job to a worker and forget it; if the worker then crashed, the job would be gone. The reliable pattern moves the job instead: `BLMOVE` atomically takes it from the queue and pushes it onto a **processing list** that belongs to this worker. Only when the job is done does the worker remove it from there with `LREM`. A job is therefore always in exactly one place, the queue or some worker's processing list:

```console runnable
$ cat > worker.ts <<'EOF'
import { createClient } from 'redis'

const name = process.argv[2] ?? 'w1'
const crashAfter = Number(process.argv[3] ?? Infinity)
const processing = `jobs:processing:${name}`

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

let recovered = 0
while ((await redis.lMove(processing, 'jobs:queue', 'RIGHT', 'RIGHT')) !== null) recovered++

let done = 0
while (true) {
  const payload = await redis.blMove('jobs:queue', processing, 'RIGHT', 'LEFT', 1)
  if (payload === null) break
  const job = JSON.parse(payload) as { id: number, image: string }
  if (done === crashAfter) {
    console.log(`${name} crashed while working on job ${job.id}`)
    process.exit(1)
  }
  await new Promise((resolve) => setTimeout(resolve, 50))
  await redis.multi().lRem(processing, 1, payload).hIncrBy('jobs:done', name, 1).exec()
  done++
}
console.log(`${name}: recovered ${recovered}, finished ${done}`)
await redis.close()
EOF
```

- On start, the worker moves anything left in its own processing list back to the queue: jobs it was working on when it last died.
- `blMove(..., 1)` waits up to 1 second for a job. A real worker would wait forever (timeout 0); this one stops after a second with nothing to do, so the demo ends by itself.
- The work is a 50 ms sleep, standing in for the image resize.
- Completion removes the job from the processing list and counts it, in one transaction.

Each worker is a separate Node process with its own connection, so a blocking `BLMOVE` holds up nobody else.

## Three workers

```console runnable
$ node enqueue.ts 60
queued 60, queue length 60

$ time (node worker.ts w1 > w1.log & node worker.ts w2 > w2.log & node worker.ts w3 > w3.log & wait)

real	0m4.765s
user	0m4.021s
sys	0m1.172s

$ cat w1.log w2.log w3.log
w1: recovered 0, finished 21
w2: recovered 0, finished 20
w3: recovered 0, finished 19

$ redis-cli HGETALL jobs:done
1) "w1"
2) "21"
3) "w2"
4) "20"
5) "w3"
6) "19"
```

Sixty 50 ms jobs are three seconds of work. The three workers shared the queue, about 20 jobs each, so each spent about one second working; the rest of the wall time is Node starting three processes and each worker's final one-second wait for more jobs. `BLMOVE` gives each job to exactly one worker, so none was done twice.

## A crash, and the recovery

Now a worker crashes in the middle of its third job:

```console runnable
$ node enqueue.ts 5
queued 5, queue length 5

$ node worker.ts w9 2
w9 crashed while working on job 63

$ redis-cli LRANGE jobs:processing:w9 0 -1
1) "{\"id\":63,\"image\":\"upload-63.jpg\"}"

$ redis-cli LLEN jobs:queue
(integer) 2

$ node worker.ts w9
w9: recovered 1, finished 3
```

The crashed process left job 63 in `jobs:processing:w9`, not lost. When `w9` started again, it moved the job back to the queue and finished it with the other two. If a worker never comes back, say its machine is gone, a supervisor process does the same: it notices the worker is dead, typically because a heartbeat key the worker refreshes with a TTL has expired, and moves that worker's processing list back with `LMOVE`.

A recovered job runs a second time, so jobs must be **idempotent**: resizing an image twice is harmless; charging a card twice is not, which is why payment jobs carry an id the payment service deduplicates on. A queue that hands every job to a worker **at least once** is the best a crash-prone system can promise.

## Delayed jobs

"Send a reminder in 24 hours" needs a job that waits. Delayed jobs go into a sorted set ([[sorted-sets]]) scored by the time they are due. A promoter moves due jobs to the queue; a script makes the move atomic, so two promoters running at once cannot both move the same job:

```console runnable
$ cat > delayed.ts <<'EOF'
import { createClient } from 'redis'

const redis = createClient()
redis.on('error', (err) => console.error('Redis error:', err.message))
await redis.connect()

const PROMOTE = `
  local due = redis.call('ZRANGE', KEYS[1], '-inf', ARGV[1], 'BYSCORE', 'LIMIT', 0, 100)
  for _, job in ipairs(due) do
    redis.call('ZREM', KEYS[1], job)
    redis.call('LPUSH', KEYS[2], job)
  end
  return #due`

const schedule = (job: object, delayMs: number) =>
  redis.zAdd('jobs:delayed', { score: Date.now() + delayMs, value: JSON.stringify(job) })
const promote = () => redis.eval(PROMOTE, { keys: ['jobs:delayed', 'jobs:queue'], arguments: [String(Date.now())] })

await redis.del(['jobs:delayed', 'jobs:queue'])
await schedule({ id: 'reminder-1' }, 500)
await schedule({ id: 'reminder-2' }, 1000)
await schedule({ id: 'reminder-3' }, 60000)
console.log('promoted now:', await promote())
await new Promise((resolve) => setTimeout(resolve, 1200))
console.log('promoted after 1.2 s:', await promote())
console.log('queue:', await redis.lRange('jobs:queue', 0, -1))
console.log('still waiting:', await redis.zCard('jobs:delayed'))
await redis.close()
EOF

$ node delayed.ts
promoted now: 0
promoted after 1.2 s: 2
queue: [ '{"id":"reminder-2"}', '{"id":"reminder-1"}' ]
still waiting: 1
```

The promoter runs every second or so in some process. Due jobs come out lowest score first, so reminder 1 reached the queue first; it sits at the right end, where workers take from. `LIMIT 0 100` bounds the work per run, keeping the script short even if thousands of jobs fall due at once.

## Priorities

Urgent jobs should jump the line. With one list per priority, `BLMPOP` takes from the **first non-empty** list of those named, and waits if all are empty:

```console runnable
$ redis-cli RPUSH jobs:low report-1 report-2 > /dev/null; redis-cli RPUSH jobs:high password-reset > /dev/null

$ for i in 1 2 3; do redis-cli BLMPOP 1 2 jobs:high jobs:low LEFT | tr '\n' ' '; echo; done
jobs:high password-reset 
jobs:low report-1 
jobs:low report-2 

$ tsc -p . && echo types ok
types ok
```

The password reset went first though it was pushed last. Each reply names the list it came from. Strict priority can starve the low list if high-priority jobs never stop coming; a worker can check the low list every so often anyway.

```mistakes
- **BRPOP for jobs that must not be lost.** A crash between the pop and the work loses the job; move it to a processing list.
- **Non-idempotent jobs.** Recovery runs a job again; make running it twice harmless.
- **Promoting delayed jobs with separate ZRANGE and ZREM calls.** Two promoters can move the same job twice; use a script.
- **Running blocking pops on a shared client.** Give each worker its own connection.
```

## Practice

```quiz
id: lq-reliable
question: Why does the worker use BLMOVE into a processing list rather than BRPOP?
options:
  - It is faster
  - text: The job stays in Redis until the worker finishes it, so a crash does not lose it
    correct: true
  - BRPOP cannot block
  - To sort jobs
explain: The job is always in the queue or in a processing list.
```

```quiz
id: lq-idempotent
question: Why must jobs be idempotent with this queue?
options:
  - Lists may reorder jobs
  - text: A job recovered after a crash runs again
    correct: true
  - Workers run jobs twice on purpose
  - LREM can fail
explain: At-least-once delivery.
```

```quiz
id: lq-delayed
question: Where do delayed jobs wait?
options:
  - In the queue with a TTL
  - text: In a sorted set scored by their due time, moved to the queue by a promoter
    correct: true
  - In a stream
  - In the worker's memory
explain: ZRANGE BYSCORE finds the due ones.
```

```quiz
id: lq-blmpop
question: BLMPOP 1 2 jobs:high jobs:low LEFT. Both lists have jobs. Which does it take?
options:
  - The oldest of both
  - text: The first job of jobs:high
    correct: true
  - One from each
  - Random
explain: The first non-empty list in the order named wins.
```

```task
id: lq-recover
title: Recover a dead worker's jobs
goal: |
  Worker `w4` died for good, leaving two jobs in `jobs:processing:w4`. Move both back to the right end of `jobs:lab`, the queue, where workers take from, without losing either. The queue already holds one job, `{"id":3}`, which must stay.
setup: |
  redis-cli DEL jobs:lab jobs:processing:w4 >/dev/null
  redis-cli LPUSH jobs:lab '{"id":3}' >/dev/null
  redis-cli LPUSH jobs:processing:w4 '{"id":1}' '{"id":2}' >/dev/null
hints:
  - "`redis-cli LMOVE jobs:processing:w4 jobs:lab RIGHT RIGHT`, once per job."
checks:
  - name: the processing list is empty
    run: redis-cli LLEN jobs:processing:w4
    expect: "0"
  - name: all three jobs are queued
    run: redis-cli LRANGE jobs:lab 0 -1 | sort
    expect: |
      {"id":1}
      {"id":2}
      {"id":3}
solution: |
  redis-cli LMOVE jobs:processing:w4 jobs:lab RIGHT RIGHT
  redis-cli LMOVE jobs:processing:w4 jobs:lab RIGHT RIGHT
```
