---
id: async-patterns
title: "Async patterns"
summary: "A few small patterns cover most real async needs. A timeout races the work against a timer that rejects, with `Promise.race`. A retry loops over an operation, catches each failure and throws again only on the last attempt. A concurrency limit runs a fixed number of workers that pull from a shared queue, so that no more than N jobs are ever running. This lesson builds all three as short, typed, generic helpers and runs them, proving the retry count and the concurrency limit from real output."
minutes: 26
objectives:
  - "Put a deadline on any promise with `Promise.race` and a timer that rejects"
  - "Retry a failing operation a limited number of times and throw again on the last"
  - "Limit concurrency with a fixed pool of workers over a shared queue"
  - "Write these as generic helpers, so that they work for any result type"
  - "Prove the retry count and the concurrency limit from captured output"
sources:
  - title: "MDN: Promise.race()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/race
  - title: "MDN: Window setTimeout() Method"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/setTimeout
resources:
  - title: "MDN: Promise.any()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/any
    kind: reference
    note: "The combinator that fulfills with the first success and skips rejections. It suits a different job from the timeout here, such as asking several servers and taking the first answer."
  - title: "MDN: Array.from()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/from
    kind: docs
    note: "The method that `mapLimit` uses to start its workers. `Array.from({ length: size }, () => worker())` calls `worker` once for each slot and collects the promises."
---

## A timeout races the work against a timer

There is no built-in way to give up on an arbitrary promise after N milliseconds, but `Promise.race` makes one in two lines. `race` settles as soon as the first of its inputs settles. Race your work against a timer that rejects, and whichever finishes first wins:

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

The first call races a 100 ms job against a 10 ms timeout. The timeout wins, so the race rejects and the `catch` prints `timed out after 10ms`. The second races a 5 ms job against a 50 ms timeout. The work wins, so `fast` is `"fast result"`. The helper is generic, and `withTimeout<T>` returns `Promise<T>`, so the timed value keeps its type. `timeout` returns `Promise<never>` because it only ever rejects, and the union of `T` and `never` is `T`, so the race keeps the type of the work.

## A retry loops and throws again on the last attempt

An operation that sometimes fails deserves a few attempts before you give up. Loop up to `attempts` times, return on the first success, log each failure and throw again only when the last attempt fails:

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

`flaky` throws on its first two calls and succeeds on the third. `retry` catches attempts 1 and 2, logs them and loops, and on attempt 3 the call returns and `retry` returns the value. It stopped at 3 calls, not 5, because `return await fn()` leaves the loop as soon as `fn` succeeds. The `throw err` on the last attempt makes an operation that never succeeds report its error instead of losing it. The `await` in `return await fn()` matters too. Without it, a rejection would skip the `catch`, as the error-handling-in-async lesson showed. Real retries usually add a growing delay between attempts, and this is the minimal shape.

```quiz
id: ap-timeout-race
question: "How does `Promise.race([work, timeout(ms)])` impose a deadline?"
options:
  - text: "`race` settles as soon as the first input settles, so if the timer rejects first, the race rejects"
    correct: true
  - "`race` waits for both and returns the faster value, because it compares the times"
  - "`race` cancels the slow promise after `ms`, because the timer stops the work"
  - "`race` runs the timer only if `work` has not started, because it checks the work first"
explain: "`Promise.race` follows the first input to settle. If the work is slower than a timer that rejects after `ms`, the rejection from the timer wins and you get a timeout error. The slow work keeps running in the background, because `race` does not cancel it. Use an `AbortSignal` for that."
```

## Limiting concurrency

Sending a thousand requests at once with `Promise.all` can overload a server or your own machine. A concurrency limit runs at most `N` jobs at a time. In this pattern, a small number of workers each run a loop that takes the next index from a shared counter until the list is used up. `Promise.all` over the workers waits until they have all finished:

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

There are five items and a limit of 2, so two workers run. Each worker takes an index with `next++`, awaits the job and loops for the next free index until all five are done. Two workers never claim the same index, because JavaScript runs one piece of code at a time and `next++` reads and changes the counter in one step. `results` is filled by index, so it stays in input order, `[ 2, 4, 6, 8, 10 ]`. `active` goes up as each job starts and down as it finishes, and `peak` records its highest value, which never goes above `2`. That proves the limit held. Raise `limit` to run more at once, and set it to `items.length` to get the behavior of `Promise.all`.

```quiz
id: ap-concurrency-cap
question: "In the `mapLimit` pool, what enforces that no more than `limit` jobs run at once?"
options:
  - text: "Exactly `limit` workers are started, and each runs one job at a time before taking the next index"
    correct: true
  - "`Promise.all` limits itself to `limit` jobs, because it receives the limit"
  - "`setTimeout` spaces the jobs out, because each job sleeps first"
  - "The results array has `limit` slots, because each slot holds one running job"
explain: "The concurrency equals the number of workers, because each worker awaits one job before taking another. Start `limit` workers and at most `limit` jobs are ever running. The shared `next` counter gives each worker the next unclaimed index."
```

```mistakes
- **Thinking a `Promise.race` timeout cancels the slow work.** It does not, and the losing promise keeps running in the background. Pair the timeout with an `AbortSignal` if the work must stop.
- **Retrying without a limit.** A retry with no limit on an operation that always fails loops forever. Always limit the attempts and throw again on the last.
- **Retrying work that is not idempotent without a check.** Retrying a request that already had an effect, such as a payment or an insert, can repeat it. Make the operation idempotent, so that repeating it is safe, or track completion before retrying.
- **Using `Promise.all` on a huge list.** It starts everything at once. Use a concurrency limit when the number of jobs is large or the target limits its request rate.
```

## Practice

```task
id: ap-retry-count
title: Retry until success
goal: |
  Work in `~/lab/async-await-and-concurrency/patterns`. Write `attempt.ts` with three parts:

  - A generic `retry<T>(fn: () => Promise<T>, attempts: number): Promise<T>` that returns on the first success and throws again on the last failure.
  - An async function `main` that counts calls to an operation that fails on call 1 and returns `"ok"` on call 2, runs it through `retry`, and prints the result and then `calls:` followed by the count.
  - A call to `main()`.

  The output of `node attempt.ts` must be exactly:

  ```
  ok
  calls: 2
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/patterns
hints:
  - 'Loop with `for (let i = 1; i <= attempts; i++)` and write `return await fn()` inside a `try`.'
  - 'In the `catch`, write `throw err` only when `i === attempts`.'
  - 'Count calls in a `calls` variable inside the operation and print it at the end.'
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
  Work in `~/lab/async-await-and-concurrency/patterns`. Write `cap.ts` with three parts:

  - A generic pool `mapLimit<T, R>(items: T[], limit: number, fn: (item: T) => Promise<R>): Promise<R[]>`.
  - An async function `main` that runs `mapLimit` over `[1, 2, 3, 4]` with a limit of `2` and a job that sleeps briefly and returns the item times `10`. The job tracks the highest number of jobs that run at once, and `main` prints the results and then `peak:` followed by that number.
  - A call to `main()`.

  The output of `node cap.ts` must be exactly:

  ```
  [ 10, 20, 30, 40 ]
  peak: 2
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/patterns
hints:
  - 'Start `Math.min(limit, items.length)` workers, and have each one loop and take `next++`.'
  - 'Add one to a shared `active` counter when a job starts and subtract one when it ends, and keep the highest value in `peak`.'
  - 'Multiply each item by `10` in the job.'
checks:
  - name: The results are in order and the limit held at 2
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
