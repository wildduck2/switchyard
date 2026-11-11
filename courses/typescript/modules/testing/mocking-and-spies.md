---
id: mocking-and-spies
title: "Mocking and spies"
summary: "A mock is a stand-in you control — `vi.fn()` gives you a fake function you can program and interrogate, and the typed form `vi.fn<Signature>()` keeps the fake honest, so passing a wrong argument to it is a compile error. This lesson builds typed mocks for a function's dependencies, watches a real method with `vi.spyOn`, asserts on calls with `toHaveBeenCalledWith` and `toHaveBeenCalledTimes`, programs return values with `mockReturnValue` and `mockResolvedValue`, and resets state between tests so a mock from one test never bleeds into the next."
minutes: 28
objectives:
  - "Create a typed fake with `vi.fn<Signature>()` and program its return value"
  - "Assert on calls with `toHaveBeenCalledTimes` and `toHaveBeenCalledWith`"
  - "Watch and optionally replace a real method with `vi.spyOn`"
  - "Keep mocks typed so a wrong call argument fails to compile"
  - "Reset mock state between tests with `mockRestore` / `restoreAllMocks` and know what each reset clears"
sources:
  - title: "Vitest: vi utility (mocking)"
    url: https://vitest.dev/api/vi.html
  - title: "Vitest: MockInstance and mock functions"
    url: https://vitest.dev/api/mock.html
  - title: "Vitest: expect — call matchers"
    url: https://vitest.dev/api/expect.html
resources:
  - title: "Vitest: Mocking guide"
    url: https://vitest.dev/guide/mocking.html
    kind: docs
    note: "The wider picture — mocking modules, timers, the filesystem and the network — with the trade-offs of each. Read it when a mock grows beyond a single function."
  - title: "Vitest: vi.fn and vi.spyOn reference"
    url: https://vitest.dev/api/vi.html#vi-fn
    kind: reference
    note: "The exact signatures of `vi.fn`, `vi.spyOn` and the mock methods (`mockReturnValue`, `mockResolvedValue`, `mockRestore`). The lookup for this lesson's API."
---

## Why a mock

Some code depends on something you do not want to run in a test: a clock, a network call, a logger that writes to disk. A **mock** is a fake you put in its place — a function you control completely. You program what it returns, you let the code under test call it, and then you ask the mock what it was called with. That last part is what makes mocks more than stubs: they *record* their calls, so you can assert that your code invoked a dependency correctly, not just that it returned the right value.

Vitest's mock is `vi.fn()`. On its own it is a function that returns `undefined` and remembers every call. The interesting version is the **typed** one, `vi.fn<Signature>()`, which gives the fake a type — so the compiler holds it to the same contract as the real thing.

## A typed fake for a dependency

Take a function whose only dependency is a clock, injected as a parameter. In a test you replace the real clock with a mock whose return value you choose:

```console runnable
$ mkdir -p ~/lab/testing/mocks

$ cd ~/lab/testing/mocks

$ cat > stamp.test.ts <<'EOF'
import { test, expect, vi } from "vitest"

type Clock = () => number

function stampedGreeting(name: string, now: Clock): string {
  return `${name}@${now()}`
}

test("a typed mock stands in for a dependency", () => {
  const now = vi.fn<Clock>().mockReturnValue(42)
  expect(stampedGreeting("Sam", now)).toBe("Sam@42")
  expect(now).toHaveBeenCalledTimes(1)
})
EOF

$ vitest run stamp.test.ts --reporter=verbose

 ✓ stamp.test.ts > a typed mock stands in for a dependency 3ms

 Test Files  1 passed (1)
      Tests  1 passed (1)
```

`vi.fn<Clock>()` types the mock as a `Clock` — a function taking nothing and returning `number`. `.mockReturnValue(42)` programs it to return `42` every time it is called. Because the mock is typed, `.mockReturnValue("42")` would be a compile error — the fake cannot return a string where a `Clock` returns a number. The test then runs the real `stampedGreeting` with the fake clock, gets `"Sam@42"`, and finally asks the mock how many times it was called.

That last assertion is the point of a mock. `toHaveBeenCalledTimes(1)` checks the call count; `toHaveBeenCalledWith(...)` checks the arguments of a call. Together they let you verify the *interaction* between your code and its dependency, which a plain return-value check cannot see.

## Asserting on arguments

When the code passes data to a dependency, assert on what it passed. Here a function writes a formatted line to a sink; the test mocks the sink and checks the exact line:

```console runnable
$ cat > notify.ts <<'EOF'
export type Sink = { write: (line: string) => void }

export function greet(name: string, sink: Sink): void {
  sink.write(`hello, ${name}`)
}
EOF

$ cat > notify.test.ts <<'EOF'
import { test, expect, vi } from "vitest"
import { greet, type Sink } from "./notify.ts"

test("greet writes one formatted line", () => {
  const sink: Sink = { write: vi.fn() }
  greet("Sam", sink)
  expect(sink.write).toHaveBeenCalledTimes(1)
  expect(sink.write).toHaveBeenCalledWith("hello, Sam")
})
EOF

$ vitest run notify.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The mock is `vi.fn()` assigned to the `write` field of a `Sink` object. Because `Sink.write` has type `(line: string) => void`, the mock is checked against that signature in context — a mock that returned a number would not satisfy the field. `toHaveBeenCalledWith("hello, Sam")` asserts the argument of the one call, so the test pins the exact string the function built. If `greet` ever formatted the line differently, this test would catch it with a readable diff.

```quiz
id: ms-why-mock
question: "What does a mock let you assert that a plain return-value check cannot?"
options:
  - text: "That your code called a dependency the right number of times and with the right arguments"
    correct: true
  - "That the code compiles without type errors"
  - "That the test file is named correctly"
  - "That the function is faster than a threshold"
explain: "A mock records every call, so you can verify the interaction — how your code used a dependency — not just the value it ultimately returned. `toHaveBeenCalledWith` and `toHaveBeenCalledTimes` read that record."
```

## Spying on a real method

Sometimes you do not want to replace a dependency, only to *watch* it — let the real method run and record its calls. `vi.spyOn(object, "method")` wraps an existing method in a mock that, by default, still calls through to the original:

```console runnable
$ cat > spy.test.ts <<'EOF'
import { test, expect, vi } from "vitest"
import { greet } from "./notify.ts"

test("spyOn watches a real method, then restores it", () => {
  const logger = {
    lines: [] as string[],
    write(line: string) {
      this.lines.push(line)
    },
  }

  const spy = vi.spyOn(logger, "write")
  greet("Ada", logger)

  expect(spy).toHaveBeenCalledWith("hello, Ada")  // the call was recorded
  expect(logger.lines).toEqual(["hello, Ada"])     // AND the real method ran

  spy.mockRestore()                                // put the original method back
})
EOF

$ vitest run spy.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The spy records the call *and* the real `write` still pushed to `logger.lines` — both assertions pass, which is the difference between a spy and a full replacement. `vi.spyOn` returns a mock handle with the same `toHaveBeenCalledWith` surface as `vi.fn()`, plus `mockRestore()`, which un-wraps the method and restores the original. If you want the spy to *replace* the method instead of calling through, chain `.mockReturnValue(...)` or `.mockImplementation(...)` onto it — then the original never runs.

Restoring matters because `spyOn` mutates a real object. Leave the spy in place and the next test sees a wrapped method; `mockRestore` returns the object to how it was.

## Programming async returns

A dependency that returns a promise is mocked the same way, with `mockResolvedValue` (resolve with a value) or `mockRejectedValue` (reject with an error):

```console runnable
$ cat > repo.test.ts <<'EOF'
import { test, expect, vi } from "vitest"

type UserRepo = { find: (id: number) => Promise<string> }

async function displayName(id: number, repo: UserRepo): Promise<string> {
  return (await repo.find(id)).toUpperCase()
}

test("mockResolvedValue programs an async dependency", async () => {
  const repo: UserRepo = { find: vi.fn<UserRepo["find"]>().mockResolvedValue("ada") }
  expect(await displayName(1, repo)).toBe("ADA")
  expect(repo.find).toHaveBeenCalledWith(1)
})
EOF

$ vitest run repo.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

`vi.fn<UserRepo["find"]>()` types the mock from the field's own signature with an indexed access — so the fake is exactly `(id: number) => Promise<string>`, and `mockResolvedValue("ada")` is checked to resolve a string. Reusing the real type this way is the habit to build: the mock tracks the dependency's contract automatically, so when the contract changes, the mock stops compiling until you fix it.

## Resetting between tests

Mocks accumulate state — their call records and their programmed behaviour persist until you clear them. Three resets do different amounts of work, and confusing them is a common source of flaky tests:

| Reset | Clears call history | Clears programmed return/impl | Restores a `spyOn` original |
|-------|:---:|:---:|:---:|
| `mockClear()` | yes | no | no |
| `mockReset()` | yes | yes | no |
| `mockRestore()` | yes | yes | yes |

The whole-suite forms — `vi.clearAllMocks()`, `vi.resetAllMocks()`, `vi.restoreAllMocks()` — apply the same three levels to every mock at once, and go in an `afterEach` so each test starts clean. For a `spyOn` that mutated a real object, you want `restoreAllMocks`, because only it puts the original method back:

```console runnable
$ cat > reset.test.ts <<'EOF'
import { test, expect, vi, afterEach } from "vitest"

const log = vi.fn()

afterEach(() => {
  vi.restoreAllMocks()
  log.mockClear()
})

test("first test records one call", () => {
  log("a")
  expect(log).toHaveBeenCalledTimes(1)
})

test("second test starts from a clean record", () => {
  expect(log).toHaveBeenCalledTimes(0)
  log("b")
  expect(log).toHaveBeenCalledTimes(1)
})
EOF

$ vitest run reset.test.ts 2>&1 | grep -E "Tests "
      Tests  2 passed (2)
```

The second test sees a call count of zero because `afterEach` cleared `log` after the first test ran. Without that reset, the second test would start at a count of one and its first assertion would fail — a failure that depends on the order the tests ran in, which is exactly the kind of bug a reset prevents. (Vitest can do this for you with `mockReset: true` in the config; doing it by hand first makes the mechanism clear.)

```quiz
id: ms-reset
question: "A test uses `vi.spyOn(fs, \"readFileSync\")`. Which reset, in `afterEach`, puts the real `readFileSync` back?"
options:
  - text: "`mockRestore()` / `vi.restoreAllMocks()` — only restore un-wraps a spied method"
    correct: true
  - "`mockClear()` — clearing the call history is enough"
  - "`mockReset()` — it resets everything"
  - "None; a spy restores itself automatically after each test"
explain: "`mockClear` clears only the call record; `mockReset` also drops the programmed behaviour but leaves the method wrapped. Only `mockRestore` (and `restoreAllMocks`) un-wraps the spy and returns the original method."
```

## Mistakes

```mistakes
- **Using an untyped `vi.fn()` for a typed dependency.** A bare `vi.fn()` accepts any arguments and returns `any`, so a wrong call silently passes. Type it — `vi.fn<Sig>()` or assign it to a typed field — so a mismatched mock is a compile error.
- **Forgetting to restore a `spyOn`.** `spyOn` mutates the real object; leave it wrapped and later tests get the spy, not the method. Restore it in `afterEach`, or use `vi.restoreAllMocks()`.
- **Confusing the three resets.** `mockClear` keeps the programmed return value, `mockReset` drops it, `mockRestore` also un-spies. Clearing when you meant to restore leaves a spy in place; resetting when you meant to clear wipes a return value you still need.
- **Asserting on the mock's return instead of its calls.** The reason to mock is to inspect *how* the dependency was used. Check `toHaveBeenCalledWith`; a mock that is only ever read for its return value could have been a plain stub.
- **Letting call history leak between tests.** A module-level mock keeps counting across tests unless you clear it. Reset in `afterEach` so a test never depends on what ran before it.
```

## Practice

```task
id: ms-typed-mock
title: Mock a dependency and assert the call
goal: |
  Work in `~/lab/testing/mock`. Create `audit.ts` exporting a type `Audit = { record: (event: string) => void }` and a function `withdraw(amount: number, audit: Audit): number` that calls `audit.record` with the string `"withdraw:" + amount` and returns the amount.

  Write `audit.test.ts` that builds a typed mock for `audit` (use `vi.fn()` assigned to the `record` field, or `vi.fn<Audit["record"]>()`), calls `withdraw(50, audit)`, and asserts both that `audit.record` was called once and that it was called with `"withdraw:50"`.

  `vitest run` must report the test passing.
setup: |
  mkdir -p /home/learner/lab/testing/mock
hints:
  - 'The mock goes in the field: `const audit: Audit = { record: vi.fn() }`.'
  - 'Assert the count with `toHaveBeenCalledTimes(1)` and the argument with `toHaveBeenCalledWith("withdraw:50")`.'
  - 'Build the event string in `withdraw` as `"withdraw:" + amount`.'
checks:
  - name: The mock test passes
    run: 'cd /home/learner/lab/testing/mock && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +1 passed" && echo ok'
    expect: ok
  - name: The test asserts on the recorded call
    run: 'cd /home/learner/lab/testing/mock && grep -qF "toHaveBeenCalledWith" audit.test.ts && echo ok'
    expect: ok
  - name: withdraw records the formatted event
    run: 'cd /home/learner/lab/testing/mock && printf ''import { withdraw, type Audit } from "./audit.ts"\nconst seen: string[] = []\nconst audit: Audit = { record: (e) => seen.push(e) }\nwithdraw(50, audit)\nconsole.log(seen[0])\n'' > _probe.ts && tsx _probe.ts'
    expect: 'withdraw:50'
solution: |
  cd ~/lab/testing/mock
  cat > audit.ts <<'EOF'
  export type Audit = { record: (event: string) => void }

  export function withdraw(amount: number, audit: Audit): number {
    audit.record("withdraw:" + amount)
    return amount
  }
  EOF
  cat > audit.test.ts <<'EOF'
  import { test, expect, vi } from "vitest"
  import { withdraw, type Audit } from "./audit.ts"

  test("records the withdrawal", () => {
    const audit: Audit = { record: vi.fn() }
    withdraw(50, audit)
    expect(audit.record).toHaveBeenCalledTimes(1)
    expect(audit.record).toHaveBeenCalledWith("withdraw:50")
  })
  EOF
  vitest run
```

```task
id: ms-spy-restore
title: Spy on a method and restore it
goal: |
  Work in `~/lab/testing/spy`. Create `counter.ts` exporting an object `counter` with a numeric field `value` starting at `0` and a method `bump(): void` that adds one to `value`.

  Write `counter.test.ts` that uses `vi.spyOn(counter, "bump")`, calls `counter.bump()` twice, asserts the spy was called twice AND that `counter.value` is now `2` (proving the real method ran), then restores the spy in an `afterEach` with `vi.restoreAllMocks()`.

  `vitest run` must report the test passing.
setup: |
  mkdir -p /home/learner/lab/testing/spy
hints:
  - '`vi.spyOn` calls through by default, so `counter.value` really changes.'
  - 'Assert both sides: `toHaveBeenCalledTimes(2)` and `expect(counter.value).toBe(2)`.'
  - 'Restore in a hook: `afterEach(() => vi.restoreAllMocks())`.'
checks:
  - name: The spy test passes
    run: 'cd /home/learner/lab/testing/spy && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +1 passed" && echo ok'
    expect: ok
  - name: The test restores its spies
    run: 'cd /home/learner/lab/testing/spy && grep -qE "restoreAllMocks|mockRestore" counter.test.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/testing/spy
  cat > counter.ts <<'EOF'
  export const counter = {
    value: 0,
    bump(): void {
      this.value += 1
    },
  }
  EOF
  cat > counter.test.ts <<'EOF'
  import { test, expect, vi, afterEach } from "vitest"
  import { counter } from "./counter.ts"

  afterEach(() => {
    vi.restoreAllMocks()
  })

  test("bump is spied and really runs", () => {
    const spy = vi.spyOn(counter, "bump")
    counter.bump()
    counter.bump()
    expect(spy).toHaveBeenCalledTimes(2)
    expect(counter.value).toBe(2)
  })
  EOF
  vitest run
```
