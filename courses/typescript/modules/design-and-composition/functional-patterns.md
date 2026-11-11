---
id: functional-patterns
title: "Functional patterns"
summary: "The functional side of TypeScript is a handful of concrete tools: `readonly` fields and `ReadonlyArray` that make the compiler reject mutation, `as const` that freezes a value and narrows it to its literal types, pure functions whose output depends only on their input, and a `Result` type that returns failure as a value instead of throwing. This lesson makes each one fail or succeed in the compiler, builds a `parsePort` that returns `Result` and reads it by narrowing, and shows why immutable data and pure functions are what make composition safe to reason about."
minutes: 25
objectives:
  - "Mark data immutable with `readonly` fields and `readonly T[]`, and see the compiler reject mutation"
  - "Use `as const` to freeze a value and narrow it to a literal type"
  - "Write pure functions and explain why they are easy to test and compose"
  - "Return failure as a `Result` value and read it by narrowing, instead of throwing"
  - "Choose immutable data and pure functions as the default, and know when mutation is still fine"
sources:
  - title: "TypeScript Handbook: Object Types — readonly properties"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#readonly-properties
  - title: "TypeScript Handbook: Everyday Types — const assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#const-assertions
  - title: "TypeScript Handbook: Utility Types — Readonly"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#readonlytype
resources:
  - title: "TypeScript Handbook: ReadonlyArray"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#the-readonlyarray-type
    kind: reference
    note: "The exact rules for `readonly T[]` and `ReadonlyArray<T>` — which array methods survive and which are gone — for when you need to look up whether a given operation is allowed."
  - title: "MDN: Array.prototype.map()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
    kind: docs
    note: "The canonical non-mutating transform: `map` returns a new array and leaves the original untouched, which is the runtime behaviour the functional style leans on."
---

## What "functional" means here

TypeScript is not a pure functional language and this lesson will not pretend otherwise. What it has is a set of tools that let you write in a functional *style* where it pays: data you promise not to change, functions whose result depends only on their arguments, and errors returned as values rather than thrown. The reason to care is directly connected to the rest of this module. Composition (`[[composition-over-inheritance]]`) and injection (`[[dependency-injection]]`) assemble a program out of small parts; those parts are only safe to assemble freely if they do not secretly mutate shared state or fail in ways you cannot see in their signature. Immutability and purity are what make the pieces trustworthy.

Each tool below is shown by making the compiler accept or reject real code, because the point of these features is that they are *enforced*, not just conventions.

## Immutable data: `readonly`

A `readonly` property can be set when the object is created and never again. Try to reassign it and the compiler refuses:

```console
$ cat > readonly.ts <<'EOF'
type Point = { readonly x: number; readonly y: number }
const p: Point = { x: 1, y: 2 }
p.x = 9
EOF

$ tsc --noEmit readonly.ts
readonly.ts(3,3): error TS2540: Cannot assign to 'x' because it is a read-only property.
```

**TS2540** is the compiler stopping a mutation it was told not to allow. `readonly` is a compile-time guarantee only — it disappears at runtime, so nothing physically freezes the object — but within type-checked code it means a `Point` you receive cannot be changed under you. That is what lets you pass a `Point` to ten functions without wondering which one rewrites it.

Arrays have their own immutable form. `readonly number[]` (equivalently `ReadonlyArray<number>`) is an array with every mutating method removed:

```console
$ cat > roarray.ts <<'EOF'
const xs: readonly number[] = [1, 2, 3]
xs.push(4)
EOF

$ tsc --noEmit roarray.ts
roarray.ts(2,4): error TS2339: Property 'push' does not exist on type 'readonly number[]'.
```

`push` does not *exist* on a `readonly number[]` — **TS2339**, property does not exist — because the read-only array type simply has no mutating methods in it. `map`, `filter`, `slice` and the rest are still there, because they return a *new* array and never touch the original. So a `readonly` array pushes you toward the non-mutating operations by making the mutating ones unavailable. `[[arrays-and-tuples]]` covers the array types in full; `Readonly<T>` from `[[utility-types]]` does the same for every property of an object type at once.

## `as const`: freeze and narrow

A plain `const` fixes the binding but not the value's type. `const config = { retries: 3 }` still has type `{ retries: number }` and mutable fields. The **`as const`** assertion does two things at once: it makes every property `readonly` and it narrows each value to its *literal* type:

```console
$ cat > mutate.ts <<'EOF'
const config = { retries: 3, url: "x" } as const
config.retries = 5
EOF

$ tsc --noEmit mutate.ts
mutate.ts(2,8): error TS2540: Cannot assign to 'retries' because it is a read-only property.
```

The reassignment fails with TS2540 because `as const` made `retries` read-only. The narrowing half is just as useful. Applied to an array, `as const` turns it into a readonly tuple of literals, which you can lift into a union type:

```console
$ cat > asconst.ts <<'EOF'
const routes = ["home", "about", "contact"] as const
type Route = typeof routes[number]

function go(r: Route): void {
  console.log("navigating to", r)
}

go("home")
go("settings")
EOF

$ tsc --noEmit asconst.ts
asconst.ts(9,4): error TS2345: Argument of type '"settings"' is not assignable to parameter of type '"about" | "contact" | "home"'.
```

Without `as const`, `routes` would be `string[]` and `typeof routes[number]` would be `string` — useless as a constraint. *With* `as const`, `routes` is `readonly ["home", "about", "contact"]`, and `typeof routes[number]` is the union `"about" | "contact" | "home"`. Now `go("settings")` is **TS2345**: `"settings"` is not one of the routes. You wrote the list of routes exactly once, as data, and derived the type from it — change the array and the type changes with it. `[[enums-and-const]]` compares this pattern with enums, and `[[typeof-and-type-queries]]` covers `typeof value` in depth.

```quiz
id: fp-as-const
question: "What does adding `as const` to `const routes = [\"home\", \"about\"]` change?"
options:
  - text: "`routes` becomes a `readonly` tuple of literal types, so `typeof routes[number]` is the union `\"about\" | \"home\"` instead of `string`"
    correct: true
  - "It converts the array to an enum at runtime"
  - "It makes the array mutable but type-checked"
  - "Nothing at the type level; it only affects runtime"
explain: "`as const` freezes the value (every element read-only) and narrows each to its literal type, so the array is a tuple of string literals. Indexing it with `[number]` then yields the union of those literals, which is why it can drive a `Route` type."
```

## Pure functions

A **pure** function's result depends only on its arguments, and calling it changes nothing outside itself — no mutated inputs, no writes to shared state, no I/O. Purity is what made the injected `greet` in `[[dependency-injection]]` testable: once the clock was an argument, the function's output was fully determined by what you passed. The same property makes pure functions safe to compose, reorder and cache, because calling one can never surprise a caller by altering something elsewhere.

The discipline is small: take what you need as parameters, return a new value, and do not reach outside. A function that sorts by returning a new array (`[...xs].sort()`) is pure; one that sorts its argument in place (`xs.sort()`, which mutates) is not. Prefer the non-mutating form as the default, and you get functions you can trust in any order.

## Errors as values: `Result`

Throwing is invisible in a type. A function typed `(s: string) => number` might return a number *or* blow up, and the signature does not say which. The functional alternative is to make failure part of the return type — a **`Result`** — so the compiler forces the caller to handle it:

```console runnable
$ mkdir -p ~/lab/design/fp

$ cd ~/lab/design/fp

$ cat > result.ts <<'EOF'
type Result<T, E> = { ok: true; value: T } | { ok: false; error: E }

function parsePort(s: string): Result<number, string> {
  const n = Number(s)
  if (!Number.isInteger(n) || n < 1 || n > 65535) {
    return { ok: false, error: `not a port: ${s}` }
  }
  return { ok: true, value: n }
}

for (const s of ["8080", "x"]) {
  const r = parsePort(s)
  if (r.ok) {
    console.log("port", r.value)
  } else {
    console.log("error:", r.error)
  }
}
EOF
```

```console
$ tsx result.ts
port 8080
error: not a port: x
```

`Result<T, E>` is a discriminated union — a success carrying a `value` or a failure carrying an `error`, told apart by the `ok` flag. `parsePort` returns one or the other, and because the type says so, the caller cannot reach `r.value` without first checking `r.ok`: inside `if (r.ok)` the type narrows to the success arm and `r.value` is available; in the `else` only `r.error` is. Failure is no longer a hidden escape hatch — it is a value the type system makes you read. `[[errors-and-result-types]]` builds this pattern out fully, including when a thrown exception is still the better choice; the discriminated-union machinery under it is the subject of the next lesson, `[[modeling-with-types]]`.

## The default, and its limits

Treat immutable data and pure functions as the default and you remove whole categories of bug: no value changes while you are looking away, no function fails in a way its type did not admit. That is not a vow of purity. Mutation is fine and often clearer when it is *local* — a counter inside a loop, building up an array before returning it — because nothing outside the function can observe it. The line to hold is at the boundary: do not hand out mutable references to shared state, and do not let a function quietly change an argument its caller still owns. Keep mutation private and the composed whole stays easy to reason about.

## Mistakes

```mistakes
- **Treating `readonly` as a runtime guarantee.** It is checked only by the compiler and erased in the emitted JavaScript. Untyped code, or a cast to a mutable type, can still change the object. `readonly` protects your type-checked code, not the running bytes.
- **Forgetting `as const` on a literal you want narrowed.** Without it, `["a", "b"]` is `string[]` and you lose the literal union. Any time you derive a type from a value's literals, the `as const` is what makes it work.
- **Mutating an argument.** A function that sorts, reverses or pushes into a parameter changes a value its caller still holds. Copy first (`[...xs]`) or use the non-mutating method, so the function stays pure from the caller's view.
- **Throwing where a `Result` was expected.** Mixing a `Result` return with a thrown exception for the same failure defeats the point — the caller checks `ok` and still gets surprised by a throw. Pick one way to report a given failure.
- **Reaching for `.value` before checking `ok`.** On a `Result`, the success field only exists after the type has narrowed. Always branch on the discriminant first; the compiler enforces it, so a cast to skip the check is a bug waiting to happen.
```

## Practice

```task
id: fp-readonly-reject
title: Make the compiler reject a mutation
goal: |
  Work in `~/lab/design/task-ro`. Write `settings.ts` that declares `type Settings = { readonly theme: string; readonly fontSize: number }`, creates a `Settings` value, and then — on the next line — tries to reassign its `theme` property.

  Running `tsc --noEmit settings.ts` must report a read-only assignment error (TS2540).
setup: |
  mkdir -p /home/learner/lab/design/task-ro
hints:
  - 'Both properties must be marked `readonly` in the type.'
  - 'The error you want is TS2540, "Cannot assign to ... because it is a read-only property".'
  - 'You are proving the compiler *rejects* the mutation — the file is meant to fail type-checking.'
checks:
  - name: The file marks both fields readonly
    run: 'cd /home/learner/lab/design/task-ro && grep -o "readonly" settings.ts | wc -l | tr -d " "'
    expect: '2'
  - name: tsc rejects the reassignment with TS2540
    run: 'cd /home/learner/lab/design/task-ro && tsc --noEmit settings.ts 2>&1 | grep -qF "error TS2540" && echo ok'
    expect: ok
solution: |
  cd ~/lab/design/task-ro
  cat > settings.ts <<'EOF'
  type Settings = { readonly theme: string; readonly fontSize: number }
  const s: Settings = { theme: "dark", fontSize: 14 }
  s.theme = "light"
  EOF
  tsc --noEmit settings.ts
```

```task
id: fp-result
title: Return failure as a Result value
goal: |
  Work in `~/lab/design/task-result`. Define `type Result<T, E> = { ok: true; value: T } | { ok: false; error: E }`. Write `function toEven(n: number): Result<number, string>` that returns `{ ok: true, value: n }` when `n` is even and `{ ok: false, error: "odd" }` when it is not. Then read both outcomes by checking `ok`: log `even 4` for `toEven(4)` and `rejected: odd` for `toEven(3)`.

  Put it in `even.ts`. It must print `even 4` then `rejected: odd`.
setup: |
  mkdir -p /home/learner/lab/design/task-result
hints:
  - 'Even check: `n % 2 === 0`.'
  - 'You must branch on `r.ok` before touching `r.value` or `r.error` — the compiler only lets you read the field that belongs to the arm you narrowed into.'
  - 'Print `"even " + r.value` in the success branch and `"rejected: " + r.error` in the failure branch.'
checks:
  - name: Both outcomes are read through the ok discriminant
    run: 'cd /home/learner/lab/design/task-result && tsx even.ts'
    expect: |
      even 4
      rejected: odd
  - name: toEven returns a Result, not a thrown error
    run: 'cd /home/learner/lab/design/task-result && grep -qE "toEven\s*\(.*\)\s*:\s*Result" even.ts && echo ok'
    expect: ok
  - name: The function does not throw on the odd case
    run: 'cd /home/learner/lab/design/task-result && grep -q "throw" even.ts && echo found || echo clean'
    expect: clean
solution: |
  cd ~/lab/design/task-result
  cat > even.ts <<'EOF'
  type Result<T, E> = { ok: true; value: T } | { ok: false; error: E }

  function toEven(n: number): Result<number, string> {
    if (n % 2 === 0) {
      return { ok: true, value: n }
    }
    return { ok: false, error: "odd" }
  }

  for (const n of [4, 3]) {
    const r = toEven(n)
    if (r.ok) {
      console.log("even " + r.value)
    } else {
      console.log("rejected: " + r.error)
    }
  }
  EOF
  tsx even.ts
```
