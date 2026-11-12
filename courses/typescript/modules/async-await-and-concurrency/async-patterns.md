---
id: async-patterns
title: "Async patterns"
summary: "A few small patterns cover most real async needs: a timeout races the work against a rejecting timer with `Promise.race`; a retry loops over an operation, catching each failure and re-throwing only on the last attempt; and a concurrency limit runs a fixed number of workers that pull from a shared queue so you never have more than N jobs in flight. This lesson builds all three as short, typed, generic helpers and runs them, proving the retry count and the concurrency cap from real output."
minutes: 26
objectives:
  - "Put a deadline on any promise with `Promise.race` against a rejecting timer"
  - "Retry a failing operation a bounded number of times, re-throwing on the last"
  - "Limit concurrency with a fixed pool of workers over a shared queue"
  - "Write these as generic helpers so they work for any result type"
  - "Prove the retry count and concurrency cap from captured output"
sources:
  - title: "MDN: Promise.race()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/race
  - title: "MDN: setTimeout()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/setTimeout
resources:
  - title: "MDN: Promise.any()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/any
    kind: reference
    note: "The combinator that resolves on the first success and ignores rejections — a close cousin of the `Promise.race` timeout pattern here."
  - title: "MDN: Array.prototype.map()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
    kind: docs
    note: "The method that turns a list of inputs into a list of promises — the shape the concurrency-limit helper consumes."
---

## Timeout: race the work against a timer

There is no built-in "give up after N milliseconds" for an arbitrary promise, but `Promise.race` makes one in two lines. `race` settles as soon as the *first* of its inputs settles. Race your work against a timer that rejects, and whichever happens first wins:

```console runnable
$ mkdir -p ~/lab/async-await-and-concurrency/patterns

$ cd ~/lab/async-await-and-concurrency/patterns

$ cat > timeout.ts <<'EOF'
function after(ms: number, value: string): Promise<string> {
  return new Promise((resolve) => setTimeout(() => resolve(value), ms))
}

function timeout(ms: number): Promise<never> {
  return new Promise((_, reject) =>
    setTimeout(() => reject(new Error(`timed out after ${ms}ms`)), ms),
  )
}

function withTimeout<T>(work: Promise<T>, ms: number): Promise<T> {
  return Promise.race([work, timeout(ms)])
}

async function main() {
  try {
    const slow = await withTimeout(after(100, "slow result"), 10)
    console.log("got:", slow)
  } catch (err) {
    console.log("error:", (err as Error).message)
  }

  const fast = await withTimeout(after(5, "fast result"), 50)
  console.log("got:", fast)
}

main()
EOF

$ node timeout.ts
error: timed out after 10ms
got: fast result
```

The first call races a 100ms job against a 10ms timeout — the timeout wins, so the race rejects and the `catch` prints `timed out after 10ms`. The second races a 5ms job against a 50ms timeout — the work wins, so `fast` is `"fast result"`. The helper is generic: `withTimeout<T>` returns `Promise<T>`, so the timed value keeps its type. `timeout` returns `Promise<never>` because it only ever rejects, and `never` is absorbed by the `T` in the race.

## Retry: loop, catch, re-throw on the last

A flaky operation that sometimes fails deserves a few attempts before you give up. Loop up to `attempts` times; return on the first success, log each failure, and re-throw only when the last attempt fails:

```console runnable
$ cat > retry.ts <<'EOF'
async function retry<T>(fn: () => Promise<T>, attempts: number): Promise<T> {
  for (let i = 1; i <= attempts; i++) {
    try {
      return await fn()
    } catch (err) {
      console.log(`attempt ${i} failed: ${(err as Error).message}`)
      if (i === attempts) throw err
    }
  }
  throw new Error("unreachable")
}

async function main() {
  let calls = 0
  const flaky = async () => {
    calls++
    if (calls < 3) throw new Error(`not ready (call ${calls})`)
    return "success"
  }

  const result = await retry(flaky, 5)
  console.log("result:", result)
  console.log("total calls:", calls)
}

main()
EOF

$ node retry.ts
attempt 1 failed: not ready (call 1)
attempt 2 failed: not ready (call 2)
result: success
total calls: 3
```

`flaky` throws on its first two calls and succeeds on the third. `retry` catches attempts 1 and 2, logs them, and loops; on attempt 3 the call returns and `retry` returns the value. It stopped at 3 calls, not 5 — once `fn` succeeds, `return await fn()` leaves the loop. The `throw err` guard on the last attempt is what makes a genuinely dead operation surface its error instead of vanishing. (Real retries usually add a growing delay between attempts; this is the bare shape.)

```quiz
id: ap-timeout-race
question: "How does `Promise.race([work, timeout(ms)])` impose a deadline?"
options:
  - text: "`race` settles as soon as the first input settles; if the rejecting timer settles first, the race rejects"
    correct: true
  - "`race` waits for both and returns the faster value"
  - "`race` cancels the slow promise after `ms`"
  - "`race` runs the timer only if `work` has not started"
explain: "`Promise.race` adopts the first settlement among its inputs. Racing real work against a timer that rejects after `ms` means: if the work is slower than the timer, the timer's rejection wins and you get a timeout error. Note the slow work keeps running in the background — `race` does not cancel it (use an AbortSignal for that)."
```

## Limiting concurrency

Firing a thousand requests at once with `Promise.all` can overwhelm a server or your own machine. A concurrency limit runs at most `N` jobs at a time. The pattern: a small number of "workers" each loop, pulling the next index from a shared counter until the list is exhausted. `Promise.all` over the workers waits for them all to drain:

```console runnable
$ cat > pool.ts <<'EOF'
function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

async function mapLimit<T, R>(
  items: T[],
  limit: number,
  fn: (item: T) => Promise<R>,
): Promise<R[]> {
  const results: R[] = new Array(items.length)
  let next = 0
  async function worker() {
    while (next < items.length) {
      const index = next++
      results[index] = await fn(items[index])
    }
  }
  const size = Math.min(limit, items.length)
  await Promise.all(Array.from({ length: size }, () => worker()))
  return results
}

async function main() {
  let active = 0
  let peak = 0
  const double = async (n: number) => {
    active++
    peak = Math.max(peak, active)
    await sleep(10)
    active--
    return n * 2
  }

  const results = await mapLimit([1, 2, 3, 4, 5], 2, double)
  console.log("results:", results)
  console.log("peak concurrency:", peak)
}

main()
EOF

$ node pool.ts
results: [ 2, 4, 6, 8, 10 ]
peak concurrency: 2
```

Five items, limit 2, so two workers run. Each worker grabs an index (`next++`), awaits the job, and loops for the next free index until all five are done. `results` is filled by index, so it stays in input order: `[ 2, 4, 6, 8, 10 ]`. The `peak` counter — incremented as each job starts, decremented as it finishes — never exceeds **2**, proving the cap held. Raise `limit` to run more at once; set it to `items.length` and you have `Promise.all`.

```quiz
id: ap-concurrency-cap
question: "In the `mapLimit` pool, what enforces that no more than `limit` jobs run at once?"
options:
  - text: "Exactly `limit` workers are started, and each runs one job at a time before pulling the next index"
    correct: true
  - "`Promise.all` automatically throttles to `limit`"
  - "`setTimeout` spaces the jobs out"
  - "The results array has `limit` slots"
explain: "Concurrency equals the number of workers, because each worker awaits one job before taking another. Start `limit` workers and at most `limit` jobs are ever in flight. The shared `next` counter hands each worker the next unclaimed index."
```

```mistakes
- **Thinking a `Promise.race` timeout cancels the slow work.** It does not — the losing promise keeps running in the background. Pair the timeout with an `AbortSignal` if the work must actually stop.
- **Retrying without a cap.** An unbounded retry on a permanently failing operation loops forever. Always bound the attempts and re-throw on the last.
- **Retrying non-idempotent work blindly.** Retrying a request that already had an effect (a payment, an insert) can repeat it. Make the operation idempotent or track completion before retrying.
- **Reaching for `Promise.all` on a huge list.** It starts everything at once. Use a concurrency limit when the number of jobs is large or the target is rate-limited.
```

## Practice

```task
id: ap-retry-count
title: Retry until success
goal: |
  Work in `~/lab/async-await-and-concurrency/patterns`. Write `attempt.ts` with a generic `retry<T>(fn, attempts)` that returns on the first success and re-throws on the last failure. Drive it with an operation that fails once then succeeds, and print the result and the number of calls it took.

  The operation should fail on call 1 and succeed on call 2. The output must be exactly:

  ```
  ok
  calls: 2
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/patterns
hints:
  - 'Loop `for (let i = 1; i <= attempts; i++)` and `return await fn()` inside a `try`.'
  - 'In the `catch`, `throw err` only when `i === attempts`.'
  - 'Track a `calls` counter in the operation and print it after.'
checks:
  - name: It succeeds on the second call
    run: cd /home/learner/lab/async-await-and-concurrency/patterns && node attempt.ts
    expect: |
      ok
      calls: 2
solution: |
  cd ~/lab/async-await-and-concurrency/patterns
  cat > attempt.ts <<'EOF'
  async function retry<T>(fn: () => Promise<T>, attempts: number): Promise<T> {
    for (let i = 1; i <= attempts; i++) {
      try {
        return await fn()
      } catch (err) {
        if (i === attempts) throw err
      }
    }
    throw new Error("unreachable")
  }

  async function main() {
    let calls = 0
    const op = async () => {
      calls++
      if (calls < 2) throw new Error("retry me")
      return "ok"
    }
    const result = await retry(op, 5)
    console.log(result)
    console.log("calls:", calls)
  }

  main()
  EOF
  node attempt.ts
```

```task
id: ap-limit-cap
title: Cap concurrency at two
goal: |
  Still in `~/lab/async-await-and-concurrency/patterns`, write `cap.ts` with a `mapLimit(items, limit, fn)` pool. Run it over `[1, 2, 3, 4]` with `limit` 2 and a job that sleeps briefly, tracking the peak number of jobs running at once. Print the results and the peak.

  The output must be exactly:

  ```
  [ 10, 20, 30, 40 ]
  peak: 2
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/patterns
hints:
  - 'Start `Math.min(limit, items.length)` workers; each loops pulling `next++`.'
  - 'Increment a shared `active` counter when a job starts, decrement when it ends, track `peak`.'
  - 'Multiply each item by 10 in the job.'
checks:
  - name: The results are in order and the cap held at 2
    run: cd /home/learner/lab/async-await-and-concurrency/patterns && node cap.ts
    expect: |
      [ 10, 20, 30, 40 ]
      peak: 2
solution: |
  cd ~/lab/async-await-and-concurrency/patterns
  cat > cap.ts <<'EOF'
  function sleep(ms: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, ms))
  }

  async function mapLimit<T, R>(
    items: T[],
    limit: number,
    fn: (item: T) => Promise<R>,
  ): Promise<R[]> {
    const results: R[] = new Array(items.length)
    let next = 0
    async function worker() {
      while (next < items.length) {
        const index = next++
        results[index] = await fn(items[index])
      }
    }
    const size = Math.min(limit, items.length)
    await Promise.all(Array.from({ length: size }, () => worker()))
    return results
  }

  async function main() {
    let active = 0
    let peak = 0
    const job = async (n: number) => {
      active++
      peak = Math.max(peak, active)
      await sleep(10)
      active--
      return n * 10
    }
    const results = await mapLimit([1, 2, 3, 4], 2, job)
    console.log(results)
    console.log("peak:", peak)
  }

  main()
  EOF
  node cap.ts
```
