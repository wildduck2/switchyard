---
id: testing-async-code
title: "Testing async code"
summary: "An async test is just a test whose function is `async` — you `await` the work and assert on the result, and Vitest waits for the returned promise before deciding pass or fail. This lesson tests resolved and rejected promises with the `resolves` and `rejects` matchers, guards against the silent trap of a forgotten `await` with `expect.assertions`, collapses slow timer-based code to an instant with fake timers (`vi.useFakeTimers` and `advanceTimersByTime`), and drains an async iterator with `for await`."
minutes: 28
objectives:
  - "Write an `async` test that awaits the work before asserting"
  - "Assert on a promise with `resolves` and on a rejection with `rejects.toThrow`"
  - "Catch a forgotten `await` with `expect.assertions(n)`"
  - "Replace real time with `vi.useFakeTimers` and drive it with `advanceTimersByTime`"
  - "Restore real timers in `afterEach`, and drain an async iterator with `for await`"
sources:
  - title: "Vitest: Test API — async tests"
    url: https://vitest.dev/api/
  - title: "Vitest: expect — resolves and rejects"
    url: https://vitest.dev/api/expect.html#resolves
  - title: "Vitest: vi — fake timers"
    url: https://vitest.dev/api/vi.html#vi-usefaketimers
resources:
  - title: "Vitest: Fake Timers guide"
    url: https://vitest.dev/guide/mocking.html#timers
    kind: docs
    note: "When and how to fake time — `setTimeout`, `setInterval`, `Date` — and the methods that advance or flush it. The companion to this lesson's timer section."
  - title: "Vitest: expect.assertions and expect.hasAssertions"
    url: https://vitest.dev/api/expect.html#expect-assertions
    kind: reference
    note: "The assertion-count guards that make a forgotten `await` fail loudly instead of passing silently."
---

## An async test awaits its work

A test function may be `async`. When it is, Vitest waits for the promise it returns before scoring the test — so you `await` the asynchronous work, then assert on what came back, and the ordinary matchers apply to the resolved value:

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

The test is `async`, it `await`s `fetchUser`, and `toEqual` checks the resolved object. Because the test function returns a promise, Vitest holds the result open until that promise settles — you never need a callback or a `done` function. This is the shape most async tests take: await, then assert.

## `resolves` and `rejects`

Awaiting by hand works, but two matchers read better and handle the error case cleanly. `expect(promise).resolves.<matcher>` asserts on the resolved value; `expect(promise).rejects.<matcher>` asserts the promise rejects. Both must themselves be awaited:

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

`rejects.toThrow("bad id")` is the clean way to assert a promise fails with a particular error — no `try/catch` with a bare `expect` inside. The `await` in front of `expect(...).resolves` / `.rejects` is not optional: it is what makes Vitest wait for the assertion. Drop it and the test can finish before the promise settles, which is the trap the next section guards against.

## The forgotten-`await` trap

The most common async-test bug is an assertion that never runs. If you forget the `await` in front of `expect(...).rejects`, the test function returns before the assertion resolves, Vitest sees no failure, and the test passes — green, but proving nothing. `expect.assertions(n)` closes that gap: it tells Vitest exactly how many assertions must run, and fails the test if fewer did.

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

`expect.assertions(1)` at the top declares "exactly one assertion will run in this test." If the `await` were missing, the assertion would not complete before the test ended, the count would be zero, and Vitest would fail the test with `expected one assertion to be called but received zero`. For any test that asserts a rejection or asserts inside a `.then`, `expect.assertions(n)` turns a silent false-pass into a loud failure. (`expect.hasAssertions()` is the looser form: it only requires that *at least one* assertion ran.)

```quiz
id: tac-forgotten-await
question: "Why can `expect(promise).rejects.toThrow(...)` pass without actually checking anything?"
options:
  - text: "Without `await`, the test function returns before the assertion settles, so Vitest never sees it run"
    correct: true
  - "`rejects` is not a real matcher"
  - "Promises cannot be tested at all"
  - "`toThrow` only works on synchronous functions"
explain: "`expect(...).rejects.<matcher>` returns a promise. If you do not await it, the test ends first and the assertion resolves into the void. `expect.assertions(1)` catches this by requiring the assertion to have run."
```

## Fake timers

Code that waits — a debounce, a retry with a delay, a timeout — should not make a test wait with it. **Fake timers** replace `setTimeout`, `setInterval` and the clock with versions you control, so a 200-millisecond delay becomes instant: you call `advanceTimersByTime(200)` and the timer fires immediately.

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

`vi.useFakeTimers()` swaps in the fake clock. Three rapid `run()` calls each reset the debounce timer, and before any time passes `fn` has not fired — `not.toHaveBeenCalled()` proves it. Then `advanceTimersByTime(200)` jumps the clock forward by 200ms; the pending timer fires, and `fn` has been called exactly once. No real waiting happened — the test runs in microseconds.

Two companions are worth knowing: `vi.runAllTimers()` fires every pending timer regardless of its delay, and `vi.advanceTimersByTimeAsync(ms)` is the form to use when the timer callback is itself async. And the discipline that matters: **restore the real clock in `afterEach` with `vi.useRealTimers()`**. Fake timers are global — leave them installed and every test after this one runs under a frozen clock, which breaks anything that genuinely waits.

```quiz
id: tac-fake-timers
question: "After a test calls `vi.useFakeTimers()`, why restore real timers in `afterEach`?"
options:
  - text: "Fake timers are global; left installed, they freeze the clock for every later test"
    correct: true
  - "`afterEach` is the only place fake timers can be created"
  - "Real timers run faster in tests"
  - "Vitest forbids fake timers outside a hook"
explain: "`useFakeTimers` replaces the global timer functions for the whole process. Without `useRealTimers` in `afterEach`, a later test that relies on real `setTimeout` would hang or behave strangely under the frozen clock."
```

## Draining an async iterator

An `async` generator yields values over time, and `for await` consumes them. Testing one is the same await-then-assert shape: collect the values, then compare the collection:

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

`for await (const n of countTo(3))` drives the generator to completion, awaiting each step, and `seen` ends up holding every yielded value in order. The assertion is an ordinary `toEqual` on the collected array. Whenever you test something that produces a stream — an async generator, a readable turned async-iterable — collect into an array under `for await` and assert on the whole sequence at once.

## Mistakes

```mistakes
- **A non-`async` test that returns a promise it does not await.** If the test body starts async work but the function is not `async` and does not return the promise, Vitest scores the test before the work finishes. Make the test `async` and `await` the work.
- **Forgetting `await` before `expect(...).rejects` / `.resolves`.** The assertion becomes a floating promise and the test passes without checking. Await it, and add `expect.assertions(n)` to any rejection test as a backstop.
- **Leaving fake timers installed.** `useFakeTimers` is global. Without `useRealTimers()` in `afterEach`, every later test runs under a frozen clock. Restore real timers after each test that fakes them.
- **Advancing time with a real delay.** Under fake timers, `await new Promise(r => setTimeout(r, 200))` never resolves, because the fake `setTimeout` will not fire on its own. Drive the fake clock with `advanceTimersByTime` (or `runAllTimers`) instead.
- **Asserting on timing durations.** The point of fake timers is that no real time passes. Assert on *what happened* (the callback fired once), never on how many milliseconds a test took.
```

## Practice

```task
id: tac-resolves-rejects
title: Assert a resolution and a rejection
goal: |
  Work in `~/lab/testing/settle`. Create `account.ts` exporting `async function balance(id: number): Promise<number>` that throws `new Error("unknown account")` when `id <= 0`, and otherwise resolves to `id * 100`.

  Write `account.test.ts` with two `async` tests: one asserts `balance(2)` resolves to `200` using `resolves`, and one asserts `balance(0)` rejects with `"unknown account"` using `rejects.toThrow`. Add `expect.assertions(1)` to the rejection test.

  `vitest run` must report both passing.
setup: |
  mkdir -p /home/learner/lab/testing/settle
hints:
  - 'Both matcher chains must be awaited: `await expect(balance(2)).resolves.toBe(200)`.'
  - 'The rejection: `await expect(balance(0)).rejects.toThrow("unknown account")`.'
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
  Work in `~/lab/testing/timers`. Create `delay.ts` exporting `function once(fn: () => void, ms: number): void` that schedules `fn` to run after `ms` milliseconds with `setTimeout`.

  Write `delay.test.ts` that uses `vi.useFakeTimers()`, schedules a `vi.fn()` with `once(fn, 500)`, asserts it has NOT been called yet, then advances the clock by 500ms and asserts it HAS been called once. Restore real timers in `afterEach`.

  `vitest run` must report the test passing, and it must finish effectively instantly (no real half-second wait).
setup: |
  mkdir -p /home/learner/lab/testing/timers
hints:
  - 'Install fake timers at the start of the test: `vi.useFakeTimers()`.'
  - 'Advance with `vi.advanceTimersByTime(500)` between the two assertions.'
  - 'Restore with `afterEach(() => vi.useRealTimers())` so later tests are unaffected.'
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
