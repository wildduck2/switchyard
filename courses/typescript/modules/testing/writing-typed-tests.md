---
id: writing-typed-tests
title: "Writing typed tests"
summary: "A Vitest test file is TypeScript, so the compiler checks every fixture that you build and every value that you pass to a matcher. A cart fixture with a missing field is a type error in your editor and in `tsc`, even though Vitest itself runs the file without checking it. This lesson groups tests with `describe` and picks the right matcher for each job, `toBe` for identity, `toEqual` for structure and `toThrow` for errors. It builds typed fixtures and table-driven cases with `test.each`, and shares setup with `beforeEach` without leaking state between tests."
minutes: 28
objectives:
  - "Group related tests with `describe` and read the path of each result"
  - "Choose between `toBe`, `toEqual`, `toStrictEqual`, `toContain` and `toThrow`"
  - "Build typed fixtures and let the compiler reject a malformed one"
  - "Write table-driven tests with `test.each` and a typed row"
  - "Share setup with `beforeEach` and `afterEach` and keep each test isolated"
sources:
  - title: "Vitest: Test API reference"
    url: https://vitest.dev/api/
  - title: "Vitest: expect matchers"
    url: https://vitest.dev/api/expect.html
  - title: "Vitest: test.each"
    url: https://vitest.dev/api/#test-each
resources:
  - title: "Vitest: setup and teardown hooks"
    url: https://vitest.dev/api/#setup-and-teardown
    kind: reference
    note: "`beforeEach`, `afterEach`, `beforeAll` and `afterAll`, with their order and scope inside and outside a `describe`. It is the reference for sharing state without leaking it."
  - title: "Vitest: toMatchObject and asymmetric matchers"
    url: https://vitest.dev/api/expect.html#tomatchobject
    kind: reference
    note: "The partial and asymmetric matchers, such as `toMatchObject` and `objectContaining`, for asserting on part of a structure. They are looser than the comparisons in this lesson and useful when only some fields matter."
---

## The test file is TypeScript

A Vitest test is not a separate language added on top of your code. It is a `.ts` file that imports your real modules and is type-checked against them. That changes what a test can catch. A fixture that you hand to a function is checked against the parameter type of that function, and a value that you pass to a matcher is checked against the signature of the matcher. A whole class of broken test, the fixture that drifted out of shape when the type changed, stops compiling instead of passing against stale data.

Start from a small module with an exported type, so that the fixtures have a shape to follow.

```console runnable
$ mkdir -p ~/lab/testing/typed

$ cd ~/lab/testing/typed

$ cat > cart.ts <<'EOF'
export type Item = { name: string; price: number; qty: number }

export function total(items: Item[]): number {
  return items.reduce((sum, item) => sum + item.price * item.qty, 0)
}
EOF
```

These commands print nothing. `total` takes an array of `Item` and returns a number. The test builds `Item` values as fixtures, and because the file is TypeScript, each one is checked against that type.

## Grouping with `describe`

`describe(name, fn)` groups related tests under a shared heading. It does not change what the tests do. It organizes the report and lets you scope setup to a group. Write two tests for `total` inside one `describe`.

```console runnable
$ cat > cart.test.ts <<'EOF'
import { describe, test, expect } from "vitest"
import { total, type Item } from "./cart.ts"

const cart: Item[] = [
  { name: "pen", price: 150, qty: 2 },
  { name: "pad", price: 400, qty: 1 },
]

describe("total", () => {
  test("sums price times quantity", () => {
    expect(total(cart)).toBe(700)
  })

  test("an empty cart costs nothing", () => {
    expect(total([])).toBe(0)
  })
})
EOF
```

The `cart` fixture is typed `Item[]`. Leave out `qty` on one item, and your editor underlines it, and `tsc --noEmit` rejects the file with `error TS2741: Property 'qty' is missing in type '{ name: string; price: number; }' but required in type 'Item'.` Vitest itself strips the types without checking them, so `vitest run` still runs that test, and it fails only on the value, with `AssertionError: expected NaN to be 700`. That is why a project runs `tsc --noEmit` as a step of its own next to `vitest run`. Run the correct file with the verbose reporter, so that the grouping shows.

```console
$ vitest run --reporter=verbose

 RUN  v4.1.12 /home/learner/lab/testing/typed

 ✓ cart.test.ts > total > sums price times quantity 1ms
 ✓ cart.test.ts > total > an empty cart costs nothing 0ms

 Test Files  1 passed (1)
      Tests  2 passed (2)
   Start at  15:35:29
   Duration  101ms (transform 12ms, setup 0ms, import 19ms, tests 2ms, environment 0ms)
```

Each result reads as a path, such as `cart.test.ts > total > sums price times quantity`. The `describe` name sits between the file and the test name, so a failure tells you which group it came from. The number at the end of each line is the time that the test took. The summary lines mean the same as in the previous lesson. When a run has several test files, the default reporter shows one line for each file, and `--reporter=verbose` prints one line for each test, which is what you want when you read the structure instead of scanning for failures.

## Choosing a matcher

`toBe` got you started, but it is the wrong tool for most values. The matcher that you pick decides what "equal" means.

| Matcher | What it checks | Use it for |
|---------|----------------|------------|
| `toBe(x)` | `Object.is`, identity for objects | primitives such as `number`, `string` and `boolean`, or the same object |
| `toEqual(x)` | deep structural equality | objects and arrays by their contents |
| `toStrictEqual(x)` | deep equality that also checks `undefined` fields and object types | when a missing field and an `undefined` field must differ |
| `toContain(x)` | membership in an array, or a substring | an array that includes a value, or a string that contains text |
| `toThrow(msg?)` | the wrapped function throws | error paths |

The split that trips people up is `toBe` against `toEqual` on objects. `toBe` compares references, so two objects with the same contents fail it, because they are not the same object. `toEqual` walks the structure and compares values. A short demonstration follows.

```console runnable
$ cat > matchers.test.ts <<'EOF'
import { test, expect } from "vitest"
import { type Item } from "./cart.ts"

test("toBe is identity, toEqual is structure", () => {
  const a: Item = { name: "pen", price: 150, qty: 2 }
  const b: Item = { name: "pen", price: 150, qty: 2 }
  expect(a).toEqual(b)        // passes: same contents
  expect(a).not.toBe(b)       // passes: different objects
  expect(a).toBe(a)           // passes: same reference
})
EOF

$ vitest run matchers.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

`grep -E "Tests "` keeps only the summary line that counts tests, so the one test with three assertions passed. `.not` inverts any matcher, so `expect(a).not.toBe(b)` asserts that the two are not the same reference. Reach for `toEqual` whenever you compare objects or arrays by value, and keep `toBe` for primitives and real identity checks.

For an error path, wrap the call in a function and use `toThrow`. Pass it nothing to assert that the function throws at all, or a string to assert that the message contains it.

```console runnable
$ cat > guard.ts <<'EOF'
export function priceOf(item: { price?: number }): number {
  if (item.price === undefined) throw new Error("missing price")
  return item.price
}
EOF

$ cat > guard.test.ts <<'EOF'
import { test, expect } from "vitest"
import { priceOf } from "./guard.ts"

test("throws when price is missing", () => {
  expect(() => priceOf({})).toThrow("missing price")
})
EOF

$ vitest run guard.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

The test passes. The argument to `expect` is `() => priceOf({})`, not `priceOf({})`. You pass the function, so that Vitest can call it and catch the throw. Call it yourself, and the error escapes before the matcher ever sees it.

```quiz
id: wtt-tobe-toequal
question: "You compare two separate objects with the same fields. Which matcher passes?"
options:
  - text: "`toEqual` passes and `toBe` fails, because `toEqual` compares contents and `toBe` compares references"
    correct: true
  - "Both pass, because objects compare by value"
  - "Both fail, because objects can never be compared"
  - "`toBe` passes and `toEqual` fails, because `toEqual` needs the same reference"
explain: "`toBe` is `Object.is`, so two distinct objects fail it even with equal fields. `toEqual` walks the structure and compares values, so it passes. Use `toEqual` for objects and arrays."
```

## Table-driven tests with `test.each`

When the same assertion runs over many inputs, a row of tests written by hand is noise. `test.each(rows)` runs one test for each row. The rows are typed, so a malformed case is a compile error, and the values fill in the test name.

```console runnable
$ cat > grade.ts <<'EOF'
export function grade(score: number): string {
  if (score >= 90) return "A"
  if (score >= 70) return "B"
  if (score >= 50) return "C"
  return "F"
}
EOF

$ cat > grade.test.ts <<'EOF'
import { test, expect } from "vitest"
import { grade } from "./grade.ts"

const cases: Array<[number, string]> = [
  [95, "A"],
  [75, "B"],
  [55, "C"],
  [20, "F"],
]

test.each(cases)("grade(%i) is %s", (score, expected) => {
  expect(grade(score)).toBe(expected)
})
EOF

$ vitest run grade.test.ts --reporter=verbose

 RUN  v4.1.12 /home/learner/lab/testing/typed

 ✓ grade.test.ts > grade(95) is A 1ms
 ✓ grade.test.ts > grade(75) is B 0ms
 ✓ grade.test.ts > grade(55) is C 0ms
 ✓ grade.test.ts > grade(20) is F 0ms

 Test Files  1 passed (1)
      Tests  4 passed (4)
   Start at  15:35:29
   Duration  117ms (transform 13ms, setup 0ms, import 21ms, tests 2ms, environment 0ms)
```

`cases` is typed `Array<[number, string]>`, a tuple of a score and the expected grade, so Vitest infers `score: number` and `expected: string` in the callback, and a row like `["95", "A"]` with a string score fails to compile. The `%i` and `%s` in the name are filled from the row, an integer and then a string, so each line names its own case. Four rows make four tests, with the assertion written once.

## Shared setup with `beforeEach`

When several tests need the same starting state, build it in `beforeEach(fn)`, which runs before every test in its scope. The point is isolation. Each test gets a fresh copy, so one test that changes the fixture cannot change what the next one sees.

```console runnable
$ cat > basket.test.ts <<'EOF'
import { describe, test, expect, beforeEach } from "vitest"
import { total, type Item } from "./cart.ts"

describe("a mutable basket", () => {
  let basket: Item[]

  beforeEach(() => {
    basket = [{ name: "pen", price: 150, qty: 1 }]
  })

  test("adding an item changes the total", () => {
    basket.push({ name: "pad", price: 400, qty: 1 })
    expect(total(basket)).toBe(550)
  })

  test("starts from a fresh basket each time", () => {
    expect(total(basket)).toBe(150)
  })
})
EOF

$ vitest run basket.test.ts 2>&1 | grep -E "Tests "
      Tests  2 passed (2)
```

The first test pushes onto `basket` and sees `550`. The second test still sees `150`, because `beforeEach` rebuilt `basket` from scratch before it ran, so the change did not leak. That is the rule. Anything that a test might change belongs in `beforeEach`, so that every test starts from the same known state. `afterEach` runs after each test and is for teardown, such as closing a handle or restoring a global. The lesson on async code later in this module uses it to restore real timers.

```quiz
id: wtt-beforeeach
question: "Why build a fixture in `beforeEach` instead of once at the top of the file?"
options:
  - text: "So that every test gets a fresh copy, because one test that changes a shared fixture would affect the tests after it"
    correct: true
  - "So that it runs faster, because hooks skip the type check"
  - "So that it is type-checked, because top-level fixtures are not checked"
  - "So that Vitest sees it, because Vitest ignores fixtures outside a hook"
explain: "A fixture built once is shared, and a test that changes it leaks that change into the tests that follow, so the results depend on the order. `beforeEach` rebuilds the fixture before every test and keeps each one isolated."
```

## Mistakes

```mistakes
- **Using `toBe` on an object or array.** It compares references, so a freshly built expected object always fails. Use `toEqual` to compare structure, and keep `toBe` for primitives and real identity.
- **Calling the function inside `expect` when you use `toThrow`.** `expect(priceOf({})).toThrow(...)` calls `priceOf` first, so the error is thrown before the matcher runs. Pass a function that makes the call, `expect(() => priceOf({})).toThrow(...)`.
- **Sharing a mutable fixture across tests.** A fixture built once at the top and changed by one test changes what later tests see, so the results depend on the order of the run. Rebuild it in `beforeEach`.
- **Looping by hand instead of using `test.each`.** A `for` loop of `test(...)` calls loses the typed row and makes you build each name yourself. `test.each` names each case from its values and type-checks the table.
- **Trusting `vitest run` to catch type errors.** Vitest strips the types from each file without checking them, so a fixture with a missing field still runs. Run `tsc --noEmit` as well, or watch the editor, to catch it as a type error.
- **Reaching for `toStrictEqual` by reflex.** It also tells a missing field from an explicit `undefined` and checks the type of each object, which is sometimes useful but stricter than most comparisons need. Default to `toEqual`, and switch only when that difference matters.
```

## Practice

```task
id: wtt-matchers
title: Pick the right matcher for each check
goal: |
  Work in `~/lab/testing/matchers`. Create `users.ts`, which exports a type `User = { id: number; name: string; roles: string[] }` and a function `makeUser(id: number, name: string): User` that returns a user with `roles` set to `["member"]`. Make `makeUser` throw `"empty name"` when `name` is `""`.

  Write `users.test.ts` with three tests, each with one assertion that uses a different matcher.

  - With `toEqual`, assert that `makeUser(1, "Sam")` deeply equals `{ id: 1, name: "Sam", roles: ["member"] }`.
  - With `toContain`, assert that the `roles` of the returned user contain `"member"`.
  - With `toThrow`, assert that `makeUser(1, "")` throws `"empty name"`.

  One check runs `vitest run`, looks for `Tests  3 passed` and prints `ok`. The last calls `makeUser(1, "")` with `tsx`, prints the message of the error, and must print exactly:

  ```
  empty name
  ```
setup: |
  mkdir -p /home/learner/lab/testing/matchers
hints:
  - 'Compare the whole object deeply with `toEqual`, not `toBe`.'
  - '`toContain` works on the `roles` array, as in `expect(user.roles).toContain("member")`.'
  - 'Check for the empty name first, with `if (name === "") throw new Error("empty name")`.'
  - 'Pass a function that makes the call, as in `expect(() => makeUser(1, "")).toThrow("empty name")`.'
checks:
  - name: All three tests pass
    run: 'cd /home/learner/lab/testing/matchers && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +3 passed" && echo ok'
    expect: ok
  - name: The empty-name guard really throws
    run: 'cd /home/learner/lab/testing/matchers && printf ''import { makeUser } from "./users.ts"\ntry { makeUser(1, "") } catch (e) { console.log((e as Error).message) }\n'' > _probe.ts && tsx _probe.ts'
    expect: 'empty name'
solution: |
  cd ~/lab/testing/matchers
  cat > users.ts <<'EOF'
  export type User = { id: number; name: string; roles: string[] }

  export function makeUser(id: number, name: string): User {
    if (name === "") throw new Error("empty name")
    return { id, name, roles: ["member"] }
  }
  EOF
  cat > users.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { makeUser } from "./users.ts"

  test("builds a member user", () => {
    expect(makeUser(1, "Sam")).toEqual({ id: 1, name: "Sam", roles: ["member"] })
  })

  test("the user is a member", () => {
    expect(makeUser(1, "Sam").roles).toContain("member")
  })

  test("rejects an empty name", () => {
    expect(() => makeUser(1, "")).toThrow("empty name")
  })
  EOF
  vitest run
```

```task
id: wtt-each
title: Drive a table of cases with test.each
goal: |
  Work in `~/lab/testing/each`. Create `fizzbuzz.ts`, which exports `fizzbuzz(n: number): string`. It returns `"Fizz"` for multiples of 3, `"Buzz"` for multiples of 5, `"FizzBuzz"` for multiples of both and the number as a string otherwise. Write `fizzbuzz.test.ts`, which uses `test.each` over a typed `Array<[number, string]>` with at least these rows, `[1, "1"]`, `[3, "Fizz"]`, `[5, "Buzz"]` and `[15, "FizzBuzz"]`.

  One check runs `vitest run`, looks for four or more passed tests and prints `ok`. The last prints `fizzbuzz(15)` with `tsx`, which must print exactly:

  ```
  FizzBuzz
  ```
setup: |
  mkdir -p /home/learner/lab/testing/each
hints:
  - 'Check `n % 15 === 0` first, then `% 3`, then `% 5`, and return `String(n)` otherwise.'
  - 'Type the table `Array<[number, string]>`, so that the parameters of the callback are inferred.'
  - 'Name the cases with `%i` and `%s`, as in `test.each(cases)("fizzbuzz(%i) is %s", ...)`.'
checks:
  - name: The table-driven suite passes with four or more cases
    run: 'cd /home/learner/lab/testing/each && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +([4-9]|[1-9][0-9]) passed" && echo ok'
    expect: ok
  - name: fizzbuzz(15) is FizzBuzz
    run: 'cd /home/learner/lab/testing/each && printf ''import { fizzbuzz } from "./fizzbuzz.ts"\nconsole.log(fizzbuzz(15))\n'' > _probe.ts && tsx _probe.ts'
    expect: 'FizzBuzz'
solution: |
  cd ~/lab/testing/each
  cat > fizzbuzz.ts <<'EOF'
  export function fizzbuzz(n: number): string {
    if (n % 15 === 0) return "FizzBuzz"
    if (n % 3 === 0) return "Fizz"
    if (n % 5 === 0) return "Buzz"
    return String(n)
  }
  EOF
  cat > fizzbuzz.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { fizzbuzz } from "./fizzbuzz.ts"

  const cases: Array<[number, string]> = [
    [1, "1"],
    [3, "Fizz"],
    [5, "Buzz"],
    [15, "FizzBuzz"],
  ]

  test.each(cases)("fizzbuzz(%i) is %s", (n, expected) => {
    expect(fizzbuzz(n)).toBe(expected)
  })
  EOF
  vitest run
```
