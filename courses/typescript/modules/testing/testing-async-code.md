---
id: testing-async-code
title: "Testing async code"
summary: "An async test is a test whose function is `async`. You `await` the work and assert on the result, and Vitest waits for the returned promise before it decides whether the test passed. This lesson tests resolved and rejected promises with the `resolves` and `rejects` matchers, and catches assertions that never run with `expect.assertions`. It turns slow code that uses timers into an instant with fake timers, `vi.useFakeTimers` and `advanceTimersByTime`, and drains an async iterator with `for await`."
minutes: 28
objectives:
  - "Write an `async` test that awaits the work before asserting"
  - "Assert on a promise with `resolves` and on a rejection with `rejects.toThrow`"
  - "Catch an assertion that never runs with `expect.assertions(n)`, and know what Vitest does with a missing `await`"
  - "Replace real time with `vi.useFakeTimers` and drive it with `advanceTimersByTime`"
  - "Restore real timers in `afterEach`, and drain an async iterator with `for await`"
sources:
  - title: "Vitest: Test API (async tests)"
    url: https://vitest.dev/api/
  - title: "Vitest: expect (resolves and rejects)"
    url: https://vitest.dev/api/expect.html#resolves
  - title: "Vitest: vi (fake timers)"
    url: https://vitest.dev/api/vi.html#vi-usefaketimers
resources:
  - title: "Vitest: Fake Timers guide"
    url: https://vitest.dev/guide/mocking.html#timers
    kind: docs
    note: "When and how to fake `setTimeout`, `setInterval` and `Date`, and the methods that move the clock or run every pending timer. It goes deeper than the timer section of this lesson."
  - title: "Vitest: expect.assertions and expect.hasAssertions"
    url: https://vitest.dev/api/expect.html#expect-assertions
    kind: reference
    note: "The guards that count assertions, so that a test whose assertions never ran fails instead of passing."
---

## An async test awaits its work

A test function may be `async`. Then Vitest waits for the promise that it returns before scoring the test, so you `await` the async work and assert on what came back, and the ordinary matchers apply to the resolved value.

```console runnable
$ mkdir -p ~/lab/testing/async

$ cd ~/lab/testing/async

$ cat > api.ts <<'EOF'
export async function fetchUser(id: number): Promise<{ id: number; name: string }> {
  if (id <= 0) throw new Error("bad id")
  return { id, name: `user-${id}` }
}
EOF

$ cat > api.test.ts <<'EOF'
import { test, expect } from "vitest"
import { fetchUser } from "./api.ts"

test("awaits and asserts on the result", async () => {
  const user = await fetchUser(1)
  expect(user).toEqual({ id: 1, name: "user-1" })
})
EOF

$ vitest run api.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The test passes. It is `async`, it awaits `fetchUser`, and `toEqual` checks the resolved object. The test function returns a promise, so Vitest waits until that promise settles, and you never need a callback or a `done` function. Most async tests take this shape, await and then assert.

## `resolves` and `rejects`

Awaiting by hand works, but two matchers read better and handle the error case cleanly. `expect(promise).resolves.<matcher>` asserts on the resolved value, and `expect(promise).rejects.<matcher>` asserts that the promise rejects. Both must be awaited themselves.

```console runnable
$ cat > settle.test.ts <<'EOF'
import { test, expect } from "vitest"
import { fetchUser } from "./api.ts"

test("resolves to a typed user", async () => {
  await expect(fetchUser(1)).resolves.toEqual({ id: 1, name: "user-1" })
})

test("rejects on a bad id", async () => {
  await expect(fetchUser(0)).rejects.toThrow("bad id")
})
EOF

$ vitest run settle.test.ts 2>&1 | grep -E "Tests "
      Tests  2 passed (2)
```

Both tests pass. `rejects.toThrow("bad id")` is the clean way to assert that a promise fails with a particular error, with no `try` and `catch` around a bare `expect`. The `await` in front of `expect(...).resolves` or `.rejects` is not optional, because it makes Vitest wait for the assertion. The next section shows what happens without it.

## Assertions that never run

The worst async test is one whose assertion never runs, because it passes and proves nothing. There are two ways to get there.

The first is a missing `await` in front of `expect(...).rejects` or `.resolves`. Those chains return a promise, so without the `await`, the test function returns before the assertion settles. Vitest 4 catches this one for you. Write a test without the `await`, against a user id that does not fail.

```console runnable
$ cat > noawait.test.ts <<'EOF'
import { test, expect } from "vitest"
import { fetchUser } from "./api.ts"

test("forgets the await", async () => {
  expect(fetchUser(1)).rejects.toThrow("bad id")
})
EOF

$ vitest run noawait.test.ts 2>&1 | grep -E "^(Promise returned|AssertionError| ✓|      Tests|     Errors)"
Promise returned by `expect(actual).rejects.toThrow(expected)` was not awaited. Vitest currently auto-awaits hanging assertions at the end of the test, but this will cause the test to fail in the next Vitest major. Please remember to await the assertion.
 ✓ noawait.test.ts (1 test) 3ms
AssertionError: promise resolved "{ id: 1, name: 'user-1' }" instead of rejecting
      Tests  1 passed (1)
     Errors  1 error
```

The `grep` keeps five lines of a longer report. The first is a warning that names the chain that was not awaited and says that Vitest waited for it at the end of the test. The test line still has a check mark, and `Tests  1 passed (1)` agrees. The assertion did fail, because `fetchUser(1)` resolved, but by then the test was over, so Vitest reports it as an unhandled error, `promise resolved ... instead of rejecting`. `Errors  1 error` marks the run as failed, and `vitest run` exits with code `1`. The warning says that the next major version fails the test itself. Do not rely on either behavior, and write the `await`.

The second way is silent. An assertion inside a callback that never runs is never counted, so the test passes. Here a test means to check the error from a bad id, but it passes a good id, so `.catch` never calls its callback.

```console runnable
$ cat > catch.test.ts <<'EOF'
import { test, expect } from "vitest"
import { fetchUser } from "./api.ts"

test("checks the error from a bad id", async () => {
  await fetchUser(1).catch((e: Error) => {
    expect(e.message).toBe("bad id")
  })
})
EOF

$ vitest run catch.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The test passes, and no warning appears, because no assertion was left hanging. `expect.assertions(n)` closes this gap. It tells Vitest how many assertions must run, and fails the test when the count is different. Add it as the first line of the test.

```console runnable
$ cat > catch.test.ts <<'EOF'
import { test, expect } from "vitest"
import { fetchUser } from "./api.ts"

test("checks the error from a bad id", async () => {
  expect.assertions(1)
  await fetchUser(1).catch((e: Error) => {
    expect(e.message).toBe("bad id")
  })
})
EOF

$ vitest run catch.test.ts

 RUN  v4.1.12 /home/learner/lab/testing/async

 ❯ catch.test.ts (1 test | 1 failed) 2ms
   × checks the error from a bad id 1ms

⎯⎯⎯⎯⎯⎯⎯ Failed Tests 1 ⎯⎯⎯⎯⎯⎯⎯

 FAIL  catch.test.ts > checks the error from a bad id
Error: expected number of assertions to be 1, but got 0
⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯[1/1]⎯


 Test Files  1 failed (1)
      Tests  1 failed (1)
   Start at  15:42:04
   Duration  76ms (transform 9ms, setup 0ms, import 13ms, tests 2ms, environment 0ms)
```

Now the test fails with `expected number of assertions to be 1, but got 0`. The report has no source excerpt, because the failure is the count at the end of the test, not one line of it. `expect.hasAssertions()` is the looser form, which only requires that at least one assertion ran. For a test that checks a rejection, the clearest shape uses both habits, the `await` and the count.

```console runnable
$ cat > guard.test.ts <<'EOF'
import { test, expect } from "vitest"
import { fetchUser } from "./api.ts"

test("the rejection assertion really runs", async () => {
  expect.assertions(1)
  await expect(fetchUser(0)).rejects.toThrow("bad id")
})
EOF

$ vitest run guard.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The test passes. The `await` makes Vitest wait for the `rejects` chain, and `expect.assertions(1)` makes sure that the assertion ran.

```quiz
id: tac-forgotten-await
question: "A test checks an error inside `.catch((e) => expect(e.message).toBe(\"bad id\"))`, but the promise resolves. What happens?"
options:
  - text: "The test passes without checking anything, because the callback never runs and no assertion is counted, unless `expect.assertions(1)` asks for one"
    correct: true
  - "The test fails, because Vitest notices the assertion that did not run"
  - "Vitest prints a warning, because the assertion was not awaited"
  - "The test fails to compile, because `.catch` needs a typed error"
explain: "An assertion inside a callback that never runs is never counted, so nothing fails. `expect.assertions(1)` makes Vitest count the assertions and fail the test when none ran. The warning about a missing `await` is a different case, a `rejects` or `resolves` chain that was left hanging."
```

## Fake timers

Code that waits, such as a debounce, a retry with a delay or a timeout, should not make a test wait with it. *Fake timers* replace `setTimeout`, `setInterval`, `Date` and the other timer functions with versions that you control, so a delay of 200 milliseconds becomes instant. You call `vi.advanceTimersByTime(200)`, and the timer fires at once.

```console runnable
$ cat > debounce.ts <<'EOF'
export function debounce(fn: () => void, ms: number): () => void {
  let timer: ReturnType<typeof setTimeout> | undefined
  return () => {
    clearTimeout(timer)
    timer = setTimeout(fn, ms)
  }
}
EOF

$ cat > debounce.test.ts <<'EOF'
import { test, expect, vi, afterEach } from "vitest"
import { debounce } from "./debounce.ts"

afterEach(() => {
  vi.useRealTimers()
})

test("debounce fires once, after the delay", () => {
  vi.useFakeTimers()
  const fn = vi.fn()
  const run = debounce(fn, 200)

  run()
  run()
  run()
  expect(fn).not.toHaveBeenCalled()  // nothing has fired yet

  vi.advanceTimersByTime(200)
  expect(fn).toHaveBeenCalledTimes(1) // exactly one call, after the wait
})
EOF

$ vitest run debounce.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

`vi.useFakeTimers()` swaps in the fake clock. The three quick `run()` calls each reset the debounce timer, and before any time passes, `fn` has not fired, which `not.toHaveBeenCalled()` proves. Then `vi.advanceTimersByTime(200)` moves the clock forward by 200 milliseconds, the pending timer fires, and `fn` has been called exactly once. No real waiting happened, and the test takes about a millisecond.

Two companions are worth knowing. `vi.runAllTimers()` fires every pending timer whatever its delay, and `vi.advanceTimersByTimeAsync(ms)` is the form to use when the timer callback is itself async, because it lets promises settle between timers. The habit that matters is to restore the real clock in `afterEach` with `vi.useRealTimers()`. Fake timers stay installed until you undo them, so without the restore, every later test in the same file runs under the fake clock, and a test that waits for a real timer fails with `Test timed out in 5000ms`. Each test file starts with real timers, so the leak stays inside one file.

```quiz
id: tac-fake-timers
question: "After a test calls `vi.useFakeTimers()`, why restore real timers in `afterEach`?"
options:
  - text: "So that later tests get the real clock, because fake timers stay installed for the rest of the file"
    correct: true
  - "So that the fake timers are removed at all, because only a hook can remove them"
  - "So that the tests run faster, because real timers are quicker than fake ones"
  - "So that Vitest accepts the file, because it forbids fake timers outside a hook"
explain: "`useFakeTimers` replaces the timer functions until something undoes it. Without `useRealTimers` in `afterEach`, a later test in the same file that waits for a real `setTimeout` times out under the fake clock."
```

## Draining an async iterator

An `async` generator yields values over time, and `for await` consumes them. Testing one has the same shape, await and then assert. Collect the values, then compare the collection.

```console runnable
$ cat > stream.ts <<'EOF'
export async function* countTo(n: number): AsyncGenerator<number> {
  for (let i = 1; i <= n; i++) {
    await Promise.resolve()
    yield i
  }
}
EOF

$ cat > stream.test.ts <<'EOF'
import { test, expect } from "vitest"
import { countTo } from "./stream.ts"

test("collects an async iterator with for-await", async () => {
  const seen: number[] = []
  for await (const n of countTo(3)) {
    seen.push(n)
  }
  expect(seen).toEqual([1, 2, 3])
})
EOF

$ vitest run stream.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The test passes. `for await (const n of countTo(3))` drives the generator to the end, awaiting each step, and `seen` ends up holding every yielded value in order. The assertion is an ordinary `toEqual` on the collected array. Whenever you test something that produces a stream, such as an async generator or a readable stream, which is also async-iterable, collect it into an array with `for await` and assert on the whole sequence at once.

## Mistakes

```mistakes
- **A test that starts async work and does not wait for it.** If the test body starts async work, but the function is not `async` and does not return the promise, Vitest scores the test before the work finishes. Make the test `async` and `await` the work.
- **Forgetting `await` before `expect(...).rejects` or `.resolves`.** Vitest 4 warns, waits for the chain at the end of the test and reports a failure as an unhandled error, but the test itself still shows as passed. Write the `await` every time.
- **Asserting inside a callback without `expect.assertions`.** If the callback never runs, the test passes without checking anything. Add `expect.assertions(n)` to any test whose assertions sit in a `.catch`, a `.then` or another callback.
- **Leaving fake timers installed.** `useFakeTimers` lasts until you undo it. Without `useRealTimers()` in `afterEach`, every later test in the same file runs under the fake clock, and a test that waits for a real timer times out. Restore real timers after each test that fakes them.
- **Waiting for a real delay under fake timers.** Under fake timers, `await new Promise(r => setTimeout(r, 200))` never resolves on its own, because the fake `setTimeout` fires only when you move the clock, so the test times out. Drive the fake clock with `advanceTimersByTime` or `runAllTimers` instead.
- **Asserting on timing durations.** The point of fake timers is that no real time passes. Assert on what happened, such as the callback firing once, never on how many milliseconds a test took.
```

## Practice

```task
id: tac-resolves-rejects
title: Assert a resolution and a rejection
goal: |
  Work in `~/lab/testing/settle`. Create `account.ts`, which exports `async function balance(id: number): Promise<number>` that throws `new Error("unknown account")` when `id <= 0` and otherwise resolves to `id * 100`.

  Write `account.test.ts` with two `async` tests. One asserts with `resolves` that `balance(2)` resolves to `200`, and the other asserts with `rejects.toThrow` that `balance(0)` rejects with `"unknown account"`. Add `expect.assertions(1)` to the rejection test.

  One check runs `vitest run`, looks for `Tests  2 passed` and prints `ok`. The last looks for `rejects` in `account.test.ts`, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/testing/settle
hints:
  - 'Both matcher chains must be awaited, as in `await expect(balance(2)).resolves.toBe(200)`.'
  - 'Assert the rejection with `await expect(balance(0)).rejects.toThrow("unknown account")`.'
  - 'Put `expect.assertions(1)` as the first line of the rejection test.'
checks:
  - name: Both async tests pass
    run: 'cd /home/learner/lab/testing/settle && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +2 passed" && echo ok'
    expect: ok
  - name: The suite uses the rejects matcher
    run: 'cd /home/learner/lab/testing/settle && grep -qF "rejects" account.test.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/testing/settle
  cat > account.ts <<'EOF'
  export async function balance(id: number): Promise<number> {
    if (id <= 0) throw new Error("unknown account")
    return id * 100
  }
  EOF
  cat > account.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { balance } from "./account.ts"

  test("resolves to the balance", async () => {
    await expect(balance(2)).resolves.toBe(200)
  })

  test("rejects an unknown account", async () => {
    expect.assertions(1)
    await expect(balance(0)).rejects.toThrow("unknown account")
  })
  EOF
  vitest run
```

```task
id: tac-fake-timers-task
title: Collapse a delay with fake timers
goal: |
  Work in `~/lab/testing/timers`. Create `delay.ts`, which exports `function once(fn: () => void, ms: number): void` that schedules `fn` to run after `ms` milliseconds with `setTimeout`.

  Write `delay.test.ts`, which calls `vi.useFakeTimers()` and schedules a `vi.fn()` with `once(fn, 500)`. It asserts that the mock has not been called yet, then moves the clock forward by 500 milliseconds and asserts that the mock has been called once. Restore real timers in `afterEach`. With fake timers, the run does not wait the half second.

  One check runs `vitest run`, looks for `Tests  1 passed` and prints `ok`. The last looks for `advanceTimersByTime` or `runAllTimers` in `delay.test.ts`, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/testing/timers
hints:
  - 'Install fake timers at the start of the test with `vi.useFakeTimers()`.'
  - 'Advance with `vi.advanceTimersByTime(500)` between the two assertions.'
  - 'Restore with `afterEach(() => vi.useRealTimers())`, so that later tests get the real clock.'
checks:
  - name: The fake-timer test passes
    run: 'cd /home/learner/lab/testing/timers && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +1 passed" && echo ok'
    expect: ok
  - name: The test drives the fake clock
    run: 'cd /home/learner/lab/testing/timers && grep -qE "advanceTimersByTime|runAllTimers" delay.test.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/testing/timers
  cat > delay.ts <<'EOF'
  export function once(fn: () => void, ms: number): void {
    setTimeout(fn, ms)
  }
  EOF
  cat > delay.test.ts <<'EOF'
  import { test, expect, vi, afterEach } from "vitest"
  import { once } from "./delay.ts"

  afterEach(() => {
    vi.useRealTimers()
  })

  test("fires after the delay, not before", () => {
    vi.useFakeTimers()
    const fn = vi.fn()
    once(fn, 500)
    expect(fn).not.toHaveBeenCalled()
    vi.advanceTimersByTime(500)
    expect(fn).toHaveBeenCalledTimes(1)
  })
  EOF
  vitest run
```
