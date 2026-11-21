---
id: mocking-and-spies
title: "Mocking and spies"
summary: "A mock is a stand-in that you control. `vi.fn()` gives you a fake function that you can program and question, and the typed form `vi.fn<Signature>()` keeps the fake honest, so calling it with a wrong argument is a compile error. This lesson builds typed mocks for the dependencies of a function, watches a real method with `vi.spyOn` and asserts on calls with `toHaveBeenCalledWith` and `toHaveBeenCalledTimes`. It programs return values with `mockReturnValue` and `mockResolvedValue`, and resets state between tests, so that a mock from one test never leaks into the next."
minutes: 28
objectives:
  - "Create a typed fake with `vi.fn<Signature>()` and program its return value"
  - "Assert on calls with `toHaveBeenCalledTimes` and `toHaveBeenCalledWith`"
  - "Watch and optionally replace a real method with `vi.spyOn`"
  - "Keep mocks typed so a wrong call argument fails to compile"
  - "Reset mocks between tests, and know what `mockClear`, `mockReset`, `mockRestore` and the suite-wide forms each clear"
sources:
  - title: "Vitest: vi utility (mocking)"
    url: https://vitest.dev/api/vi.html
  - title: "Vitest: MockInstance and mock functions"
    url: https://vitest.dev/api/mock.html
  - title: "Vitest: expect (call matchers)"
    url: https://vitest.dev/api/expect.html
resources:
  - title: "Vitest: Mocking guide"
    url: https://vitest.dev/guide/mocking.html
    kind: docs
    note: "The wider picture of mocking modules, timers, the file system and the network, with the trade-offs of each. Read it when a mock grows beyond a single function."
  - title: "Vitest: vi.fn and vi.spyOn reference"
    url: https://vitest.dev/api/vi.html#vi-fn
    kind: reference
    note: "The exact signatures of `vi.fn`, `vi.spyOn` and the mock methods, such as `mockReturnValue`, `mockResolvedValue` and `mockRestore`. It covers every call that this lesson uses."
---

## Why a mock

Some code depends on something that you do not want to run in a test, such as a clock, a network call or a logger that writes to disk. A *mock* is a fake that you put in its place, a function that you control completely. You program what it returns, you let the code under test call it, and then you ask the mock what it was called with. That last part makes mocks more than stubs. They record their calls, so you can assert that your code called a dependency correctly, not just that it returned the right value.

The mock in Vitest is `vi.fn()`. On its own, it is a function that returns `undefined` and remembers every call. The useful version is the typed one, `vi.fn<Signature>()`, which gives the fake a type, so that the compiler holds it to the same contract as the real thing.

## A typed fake for a dependency

Take a function whose only dependency is a clock, passed in as a parameter. In a test, you replace the real clock with a mock whose return value you choose.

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

 RUN  v4.1.12 /home/learner/lab/testing/mocks

 ✓ stamp.test.ts > a typed mock stands in for a dependency 1ms

 Test Files  1 passed (1)
      Tests  1 passed (1)
   Start at  15:39:50
   Duration  82ms (transform 15ms, setup 0ms, import 20ms, tests 1ms, environment 0ms)
```

The verbose report names the one test, and the summary says that it passed. `vi.fn<Clock>()` types the mock as a `Clock`, a function that takes nothing and returns a `number`. `.mockReturnValue(42)` programs it to return `42` every time that it is called. The mock is typed, so `.mockReturnValue("42")` is a compile error, `Argument of type 'string' is not assignable to parameter of type 'number'`, because the fake cannot return a string where a `Clock` returns a number. The test runs the real `stampedGreeting` with the fake clock, gets `"Sam@42"` and then asks the mock how many times it was called.

That last assertion is the point of a mock. `toHaveBeenCalledTimes(1)` checks the number of calls, and `toHaveBeenCalledWith(...)` checks the arguments of a call. Together, they let you check the interaction between your code and its dependency, which a plain check of the return value cannot see.

## Asserting on arguments

When the code passes data to a dependency, assert on what it passed. Here a function writes a formatted line to a sink, and the test mocks the sink and checks the exact line.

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

The test passes. The mock is `vi.fn()` assigned to the `write` field of a `Sink` object, so it is checked against the type of that field, `(line: string) => void`. A mock whose parameter is a `number`, such as `vi.fn((line: number) => {})`, does not fit and fails with TS2322. A mock that returns a number still fits, because a function type that returns `void` accepts a function that returns anything. `toHaveBeenCalledWith("hello, Sam")` asserts the argument of the one call, so the test pins the exact string that the function built. If `greet` ever formatted the line differently, this test would catch it with a readable diff.

```quiz
id: ms-why-mock
question: "What does a mock let you assert that a plain check of the return value cannot?"
options:
  - text: "That your code called a dependency the right number of times with the right arguments, because a mock records every call"
    correct: true
  - "That the code compiles, because a mock runs the type checker"
  - "That the test file has the right name, because mocks check file names"
  - "That the function is fast enough, because a mock times each call"
explain: "A mock records every call, so you can check the interaction, how your code used a dependency, and not just the value that it returned. `toHaveBeenCalledWith` and `toHaveBeenCalledTimes` read that record."
```

## Spying on a real method

Sometimes you do not want to replace a dependency, only to watch it, so that the real method runs and its calls are recorded. `vi.spyOn(object, "method")` wraps an existing method in a mock that, by default, still calls the original.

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
  expect(logger.lines).toEqual(["hello, Ada"])     // and the real method ran

  spy.mockRestore()                                // put the original method back
})
EOF

$ vitest run spy.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The test passes. The spy recorded the call, and the real `write` still pushed to `logger.lines`. Both assertions pass, which is the difference between a spy and a full replacement. `vi.spyOn` returns a mock that works with `toHaveBeenCalledWith` like `vi.fn()` does, plus `mockRestore()`, which takes the wrapper off and puts the original method back. If you want the spy to replace the method instead of calling it, chain `.mockReturnValue(...)` or `.mockImplementation(...)` onto it, and the original never runs.

Restoring matters because `spyOn` changes a real object. Leave the spy in place, and the next test sees a wrapped method. `mockRestore` returns the object to how it was.

## Programming async returns

A dependency that returns a promise is mocked the same way, with `mockResolvedValue` to resolve with a value or `mockRejectedValue` to reject with an error.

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

The test passes. `vi.fn<UserRepo["find"]>()` types the mock from the signature of the field with an indexed access, so the fake is exactly `(id: number) => Promise<string>`, and `mockResolvedValue("ada")` is checked to resolve a string. Reusing the real type this way is the habit to build. The mock follows the contract of the dependency, so when the contract changes, the mock stops compiling until you fix it.

## Resetting between tests

Mocks keep state. Their call records and their programmed behavior last until you clear them. Three resets do different amounts of work, and mixing them up is a common source of flaky tests.

| Reset | Clears call history | Drops the programmed behavior | Puts back the original of a `spyOn` |
|-------|:---:|:---:|:---:|
| `mockClear()` | yes | no | no |
| `mockReset()` | yes | yes | no |
| `mockRestore()` | yes | yes | yes |

After `mockReset()`, a mock from `vi.fn()` returns `undefined` again, and a spy calls the real method again but stays wrapped. Only `mockRestore()` takes the wrapper off.

The suite-wide forms act on every mock at once. `vi.clearAllMocks()` runs `mockClear()` on each mock, and `vi.resetAllMocks()` runs `mockReset()`. `vi.restoreAllMocks()` is the odd one. Since Vitest 3, it puts back every spied method and leaves the call history of every mock alone. Its name sounds like the strongest reset, so try it on a mock that counts calls.

```console runnable
$ cat > reset.test.ts <<'EOF'
import { test, expect, vi, afterEach } from "vitest"

const log = vi.fn()

afterEach(() => {
  vi.restoreAllMocks()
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

$ vitest run reset.test.ts

 RUN  v4.1.12 /home/learner/lab/testing/mocks

 ❯ reset.test.ts (2 tests | 1 failed) 2ms
   ✓ first test records one call 1ms
   × second test starts from a clean record 1ms

⎯⎯⎯⎯⎯⎯⎯ Failed Tests 1 ⎯⎯⎯⎯⎯⎯⎯

 FAIL  reset.test.ts > second test starts from a clean record
AssertionError: expected "vi.fn()" to be called +0 times, but got 1 times
 ❯ reset.test.ts:15:15
     13|
     14| test("second test starts from a clean record", () => {
     15|   expect(log).toHaveBeenCalledTimes(0)
       |               ^
     16|   log("b")
     17|   expect(log).toHaveBeenCalledTimes(1)

⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯[1/1]⎯


 Test Files  1 failed (1)
      Tests  1 failed | 1 passed (2)
   Start at  15:38:30
   Duration  74ms (transform 7ms, setup 0ms, import 12ms, tests 2ms, environment 0ms)
```

The file line says that one of its two tests failed, and the two lines under it mark the first test with `✓` and the second with `×`. The report points at line 15, column 15, under `toHaveBeenCalledTimes`. `"vi.fn()"` is the name that Vitest gives a mock without a name of its own, and `+0` is how the message prints a zero. The mock expected no calls and found one, the call from the first test, because `vi.restoreAllMocks()` left the record alone. `Tests  1 failed | 1 passed (2)` counts both outcomes out of two tests. Add a clear to the hook.

```console runnable
$ cat > reset.test.ts <<'EOF'
import { test, expect, vi, afterEach } from "vitest"

const log = vi.fn()

afterEach(() => {
  vi.restoreAllMocks()
  vi.clearAllMocks()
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

Both tests pass now. The second test sees a call count of zero, because `vi.clearAllMocks()` cleared `log` after the first test ran. Without the clear, the result of the second test depends on the order in which the tests ran, which is the kind of bug that a reset prevents. Vitest can do both for you with `clearMocks: true` and `restoreMocks: true` in its config, and doing it by hand first makes the mechanism clear.

```quiz
id: ms-reset
question: "A test uses `vi.spyOn(logger, \"write\")`. Which reset, in `afterEach`, puts the real `write` back?"
options:
  - text: "`mockRestore()` on the spy or `vi.restoreAllMocks()`, because only a restore takes the wrapper off"
    correct: true
  - "`mockClear()`, because clearing the call history removes the spy"
  - "`mockReset()`, because it resets everything about the mock"
  - "None, because a spy removes itself after each test"
explain: "`mockClear` clears only the call record. `mockReset` also drops the programmed behavior, so the spy calls the real method again, but the method stays wrapped. Only `mockRestore` and `vi.restoreAllMocks()` take the wrapper off and put the original method back."
```

## Mistakes

```mistakes
- **Using an untyped `vi.fn()` for a typed dependency.** A bare `vi.fn()` accepts any arguments and returns `any`, so a wrong call compiles. Type it with `vi.fn<Sig>()`, or assign it to a typed field, so that a mock with the wrong parameters is a compile error.
- **Forgetting to restore a `spyOn`.** `spyOn` changes the real object. Leave it wrapped, and later tests get the spy, not the method. Restore it in `afterEach` with `mockRestore()` or `vi.restoreAllMocks()`.
- **Confusing the three resets.** `mockClear` keeps the programmed return value, `mockReset` drops it, and `mockRestore` also removes the spy. Clearing when you meant to restore leaves a spy in place, and resetting when you meant to clear wipes a return value that you still need.
- **Asserting on the return value of a mock instead of its calls.** The reason to mock is to see how the dependency was used. Check `toHaveBeenCalledWith`, because a mock that is only read for its return value could have been a plain stub.
- **Letting call history leak between tests.** A mock at module level keeps counting across tests unless you clear it, and `vi.restoreAllMocks()` does not clear it. Clear it in `afterEach` with `vi.clearAllMocks()`, or set `clearMocks: true`, so that a test never depends on what ran before it.
```

## Practice

```task
id: ms-typed-mock
title: Mock a dependency and assert the call
goal: |
  Work in `~/lab/testing/mock`. Create `audit.ts`, which exports a type `Audit = { record: (event: string) => void }` and a function `withdraw(amount: number, audit: Audit): number` that calls `audit.record` with the string `"withdraw:" + amount` and returns the amount.

  Write `audit.test.ts`, which builds a typed mock for `audit`, with `vi.fn()` assigned to the `record` field or with `vi.fn<Audit["record"]>()`. It calls `withdraw(50, audit)` and asserts that `audit.record` was called once and that it was called with `"withdraw:50"`.

  One check runs `vitest run`, looks for `Tests  1 passed` and prints `ok`. Another looks for `toHaveBeenCalledWith` in `audit.test.ts` and prints `ok`. The last calls `withdraw(50, ...)` with `tsx` and a `record` that saves each event, prints the first event, and must print exactly:

  ```
  withdraw:50
  ```
setup: |
  mkdir -p /home/learner/lab/testing/mock
hints:
  - 'The mock goes in the field, as in `const audit: Audit = { record: vi.fn() }`.'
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
  Work in `~/lab/testing/spy`. Create `counter.ts`, which exports an object `counter` with a numeric field `value` that starts at `0` and a method `bump(): void` that adds one to `value`.

  Write `counter.test.ts`, which uses `vi.spyOn(counter, "bump")` and calls `counter.bump()` twice. It asserts that the spy was called twice and that `counter.value` is now `2`, which proves that the real method ran. It restores the spy in an `afterEach` with `vi.restoreAllMocks()`.

  One check runs `vitest run`, looks for `Tests  1 passed` and prints `ok`. The last looks for `restoreAllMocks` or `mockRestore` in `counter.test.ts`, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/testing/spy
hints:
  - '`vi.spyOn` calls the real method by default, so `counter.value` really changes.'
  - 'Assert both sides, with `toHaveBeenCalledTimes(2)` and `expect(counter.value).toBe(2)`.'
  - 'Restore in a hook, as in `afterEach(() => vi.restoreAllMocks())`.'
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
