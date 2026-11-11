---
id: writing-typed-tests
title: "Writing typed tests"
summary: "Because a Vitest test file is TypeScript, every fixture you build and every value you pass to a matcher is type-checked — a cart fixture that is missing a field is a compile error, not a surprise at runtime. This lesson groups tests with `describe`, picks the right matcher for the job (`toBe` for identity, `toEqual` for structure, `toThrow` for errors), builds typed fixtures and table-driven cases with `test.each`, and shares setup with `beforeEach` without leaking state between tests."
minutes: 28
objectives:
  - "Group related tests with `describe` and read the nested result path"
  - "Choose between `toBe`, `toEqual`, `toStrictEqual`, `toContain` and `toThrow`"
  - "Build typed fixtures and let the compiler reject a malformed one"
  - "Write table-driven tests with `test.each` and a typed row"
  - "Share setup with `beforeEach`/`afterEach` and keep each test isolated"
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
    note: "`beforeEach`, `afterEach`, `beforeAll`, `afterAll` — their order and scope inside and outside a `describe`. The reference for sharing state without leaking it."
  - title: "Vitest: toMatchObject and asymmetric matchers"
    url: https://vitest.dev/api/expect.html#tomatchobject
    kind: reference
    note: "The partial and asymmetric matchers — `toMatchObject`, `objectContaining` and friends — for asserting on part of a structure. The reference for the looser comparisons this lesson introduces."
---

## The test file is TypeScript

A Vitest test is not a separate dialect bolted onto your code — it is a `.ts` file that imports your real modules and is type-checked against them. That changes what a test can catch. A fixture you hand to a function is checked against that function's parameter type; a value you pass to a matcher is checked against the matcher's signature. A whole class of broken test — the fixture that drifted out of shape when the type changed — stops compiling instead of running green against stale data.

Start from a small module with an exported type, so the fixtures have a shape to honour:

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

`total` takes an array of `Item` and returns a number. The test will build `Item` values as fixtures, and because the file is TypeScript, each one is checked against that type.

## Grouping with `describe`

`describe(name, fn)` groups related tests under a shared heading. It does not change what the tests do; it organises the report and lets you scope setup to a group. Write two tests for `total` inside one `describe`:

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

The `cart` fixture is typed `Item[]`. Leave out `qty` on one item and the file will not compile — the test cannot run against a cart that could never exist. Run it with the verbose reporter so the grouping shows:

```console
$ vitest run --reporter=verbose

 ✓ cart.test.ts > total > sums price times quantity 5ms
 ✓ cart.test.ts > total > an empty cart costs nothing 0ms

 Test Files  1 passed (1)
      Tests  2 passed (2)
```

Each result reads as a path: `cart.test.ts > total > sums price times quantity`. The `describe` name sits between the file and the test name, so a failure tells you which group it came from. The default reporter collapses passing tests to a single per-file line; `--reporter=verbose` prints one line per test, which is what you want when you are reading the structure rather than scanning for failures.

## Choosing a matcher

`toBe` got you started, but it is the wrong tool for most values. The matcher you pick decides what "equal" means:

| Matcher | What it checks | Use it for |
|---------|----------------|------------|
| `toBe(x)` | `Object.is` — reference identity | primitives (`number`, `string`, `boolean`), or "the same object" |
| `toEqual(x)` | deep structural equality | objects and arrays by their contents |
| `toStrictEqual(x)` | deep equality, also checking `undefined` fields and types | when a missing-vs-`undefined` field must differ |
| `toContain(x)` | membership in an array or substring | "this array includes", "this string contains" |
| `toThrow(msg?)` | the wrapped function throws | error paths |

The split that trips people up is `toBe` versus `toEqual` on objects. `toBe` compares references, so two objects with identical contents fail it — they are not the *same* object. `toEqual` walks the structure and compares values. A quick demonstration:

```console runnable
$ cat > matchers.test.ts <<'EOF'
import { test, expect } from "vitest"
import { type Item } from "./cart.ts"

test("toBe is identity, toEqual is structure", () => {
  const a: Item = { name: "pen", price: 150, qty: 2 }
  const b: Item = { name: "pen", price: 150, qty: 2 }
  expect(a).toEqual(b)        // same contents — passes
  expect(a).not.toBe(b)       // different objects — passes
  expect(a).toBe(a)           // same reference — passes
})
EOF

$ vitest run matchers.test.ts 2>&1 | grep -E "Tests "
      Tests  1 passed (1)
```

`.not` inverts any matcher, so `expect(a).not.toBe(b)` asserts the two are *not* the same reference. Reach for `toEqual` whenever you compare objects or arrays by value, and keep `toBe` for primitives and genuine identity checks.

For an error path, wrap the call in a function and use `toThrow` — passing it nothing asserts that it throws at all, or a string to assert the message contains it:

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

The argument to `toThrow` is `() => priceOf({})`, not `priceOf({})` — you pass the *function*, so Vitest can call it and catch the throw. Call it yourself and the error escapes before the matcher ever sees it.

```quiz
id: wtt-tobe-toequal
question: "You compare two separate objects with identical fields. Which passes?"
options:
  - text: "`toEqual` passes (same contents); `toBe` fails (different references)"
    correct: true
  - "Both pass — objects compare by value"
  - "Both fail — objects can never be compared"
  - "`toBe` passes; `toEqual` fails"
explain: "`toBe` is `Object.is`, so two distinct objects fail it even with equal fields. `toEqual` walks the structure and compares values, so it passes. Use `toEqual` for objects and arrays."
```

## Table-driven tests with `test.each`

When the same assertion runs over many inputs, a loop of hand-written tests is noise. `test.each(rows)` runs one test per row, and the row is typed — so a malformed case is a compile error, and the values interpolate into the test name:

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

 ✓ grade.test.ts > grade(95) is A 1ms
 ✓ grade.test.ts > grade(75) is B 0ms
 ✓ grade.test.ts > grade(55) is C 0ms
 ✓ grade.test.ts > grade(20) is F 0ms

 Test Files  1 passed (1)
      Tests  4 passed (4)
```

`cases` is typed `Array<[number, string]>` — a tuple of score and expected grade — so Vitest infers `score: number` and `expected: string` in the callback, and a row like `["95", "A"]` with a string score would fail to compile. The `%i` and `%s` in the name are filled from the row: integer then string. Four rows, four tests, one assertion written once.

## Shared setup with `beforeEach`

When several tests need the same starting state, build it in `beforeEach(fn)`, which runs before *every* test in its scope. The point is isolation: each test gets a fresh copy, so one test mutating the fixture cannot change what the next one sees.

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

The first test pushes onto `basket` and sees `550`. The second test still sees `150`, because `beforeEach` rebuilt `basket` from scratch before it ran — the mutation did not leak. That is the discipline: anything a test might change belongs in `beforeEach`, so every test starts from the same known state. `afterEach` runs *after* each test and is for teardown — closing a handle, restoring a global; later lessons in this module use it to reset mocks and to restore real timers.

```quiz
id: wtt-beforeeach
question: "Why put fixture construction in `beforeEach` rather than building it once at the top of the file?"
options:
  - text: "`beforeEach` gives every test a fresh copy, so one test mutating the fixture cannot affect another"
    correct: true
  - "`beforeEach` runs faster than top-level code"
  - "Top-level fixtures are not type-checked"
  - "Vitest ignores fixtures declared outside a hook"
explain: "A fixture built once is shared; a test that mutates it leaks that change into the tests that follow, making results depend on order. `beforeEach` rebuilds the fixture before every test, keeping each one isolated."
```

## Mistakes

```mistakes
- **Using `toBe` on an object or array.** It compares references, so a freshly built expected object always fails. Use `toEqual` for structural comparison; keep `toBe` for primitives and real identity.
- **Passing a called function to `toThrow`.** `expect(priceOf({})).toThrow(...)` calls `priceOf` first, so the error throws before the matcher runs. Pass a thunk: `expect(() => priceOf({})).toThrow(...)`.
- **Sharing a mutable fixture across tests.** A fixture built once at the top and mutated by one test changes what later tests see, so results depend on run order. Rebuild it in `beforeEach`.
- **Looping by hand instead of `test.each`.** A `for` loop of `test(...)` calls loses the per-case name and the typed row. `test.each` names each case from its values and type-checks the table.
- **Reaching for `toStrictEqual` by reflex.** It also distinguishes a missing field from an explicit `undefined` and checks the prototype — useful sometimes, but stricter than most comparisons need. Default to `toEqual` and upgrade only when that distinction matters.
```

## Practice

```task
id: wtt-matchers
title: Pick the right matcher for each check
goal: |
  Work in `~/lab/testing/matchers`. Create `users.ts` exporting a type `User = { id: number; name: string; roles: string[] }` and a function `makeUser(id: number, name: string): User` that returns a user with `roles` set to `["member"]`.

  Write `users.test.ts` with three assertions, each using a different matcher correctly:
  - `toEqual` — `makeUser(1, "Sam")` deep-equals `{ id: 1, name: "Sam", roles: ["member"] }`.
  - `toContain` — the returned user's `roles` contains `"member"`.
  - `toThrow` — calling `makeUser` is fine, but add a guard: make `makeUser` throw `"empty name"` when `name` is `""`, and assert that.

  `vitest run` must report all three passing.
setup: |
  mkdir -p /home/learner/lab/testing/matchers
hints:
  - 'Deep-compare the whole object with `toEqual`, not `toBe`.'
  - '`toContain` works on the `roles` array: `expect(user.roles).toContain("member")`.'
  - 'Guard the empty name first: `if (name === "") throw new Error("empty name")`.'
  - 'Pass a thunk to `toThrow`: `expect(() => makeUser(1, "")).toThrow("empty name")`.'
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
  Work in `~/lab/testing/each`. Create `fizzbuzz.ts` exporting `fizzbuzz(n: number): string` — `"Fizz"` for multiples of 3, `"Buzz"` for multiples of 5, `"FizzBuzz"` for multiples of both, otherwise the number as a string.

  Write `fizzbuzz.test.ts` that uses `test.each` over a typed `Array<[number, string]>` of at least these rows: `[1, "1"]`, `[3, "Fizz"]`, `[5, "Buzz"]`, `[15, "FizzBuzz"]`. `vitest run` must report four (or more) passing tests.
setup: |
  mkdir -p /home/learner/lab/testing/each
hints:
  - 'Check `n % 15 === 0` first, then `% 3`, then `% 5`, else `String(n)`.'
  - 'Type the table `Array<[number, string]>` so the callback params are inferred.'
  - 'Name the cases with `%i` and `%s`: `test.each(cases)("fizzbuzz(%i) is %s", ...)`.'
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
