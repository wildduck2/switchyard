---
id: functional-patterns
title: "Functional patterns"
summary: "The functional side of TypeScript is a handful of concrete tools. `readonly` fields and `ReadonlyArray` make the compiler reject mutation, and `as const` freezes a value and narrows it to its literal types. Pure functions have output that depends only on their input, and a `Result` type returns failure as a value instead of throwing. This lesson makes each one fail or succeed in the compiler, builds a `parsePort` that returns a `Result` and reads it by narrowing, and shows why immutable data and pure functions make composition safe to reason about."
minutes: 25
objectives:
  - "Mark data immutable with `readonly` fields and `readonly T[]`, and see the compiler reject mutation"
  - "Use `as const` to freeze a value and narrow it to a literal type"
  - "Write pure functions and explain why they are easy to test and compose"
  - "Return failure as a `Result` value and read it by narrowing, instead of throwing"
  - "Choose immutable data and pure functions as the default, and know when mutation is still fine"
sources:
  - title: "TypeScript Handbook: Object Types (readonly properties)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#readonly-properties
  - title: "TypeScript Handbook: Everyday Types (const assertions)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#const-assertions
  - title: "TypeScript Handbook: Utility Types (Readonly)"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#readonlytype
resources:
  - title: "TypeScript Handbook: ReadonlyArray"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#the-readonlyarray-type
    kind: reference
    note: "The exact rules for `readonly T[]` and `ReadonlyArray<T>`, which array methods survive and which are gone, for when you need to look up whether a given operation is allowed."
  - title: "MDN: Array.prototype.map()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
    kind: docs
    note: "The standard transform that does not mutate. `map` returns a new array and leaves the original untouched, which is the runtime behavior that the functional style leans on."
---

## What functional means here

TypeScript is not a pure functional language, and this lesson will not pretend otherwise. What it has is a set of tools that let you write in a functional style where it pays. You get data that you promise not to change, functions whose result depends only on their arguments and errors returned as values rather than thrown.

The reason to care ties straight into the rest of this module. Composition and injection, from the first two lessons, assemble a program out of small parts. Those parts are only safe to assemble freely if they do not secretly mutate shared state, or fail in ways that their signature does not show. Immutability and purity are what make the pieces trustworthy.

Each tool below is shown by making the compiler accept or reject real code, because these features are enforced by the compiler, not just conventions.

## Immutable data with `readonly`

A `readonly` property can be set when the object is created and never again. Try to reassign it, and the compiler refuses.

```console
$ mkdir -p ~/lab/design/fp

$ cd ~/lab/design/fp

$ cat > readonly.ts <<'EOF'
type Point = { readonly x: number; readonly y: number }
const p: Point = { x: 1, y: 2 }
p.x = 9
EOF

$ tsc --noEmit readonly.ts
readonly.ts(3,3): error TS2540: Cannot assign to 'x' because it is a read-only property.
```

Line 3, column 3 is the `x` in `p.x = 9`, and TS2540 is the compiler stopping a mutation that it was told not to allow. `readonly` is a guarantee at compile time only. It disappears at runtime, so nothing physically freezes the object. Within code that is type-checked, though, it means that a `Point` you receive cannot be changed under you. That is what lets you pass a `Point` to ten functions without wondering which one rewrites it.

Arrays have their own immutable form. `readonly number[]`, which is the same type as `ReadonlyArray<number>`, is an array with every mutating method removed.

```console
$ cat > roarray.ts <<'EOF'
const xs: readonly number[] = [1, 2, 3]
xs.push(4)
EOF

$ tsc --noEmit roarray.ts
roarray.ts(2,4): error TS2339: Property 'push' does not exist on type 'readonly number[]'.
```

Column 4 is `push`, and TS2339 says that the property does not exist. The error is not about permission, because the read-only array type has no mutating methods in it. `map`, `filter`, `slice` and the rest are still there, because they return a new array and never touch the original. `xs.map((x) => x * 2)` compiles and gives `[ 2, 4, 6 ]`, while `xs` stays `[ 1, 2, 3 ]`. So a `readonly` array pushes you toward the operations that do not mutate, by making the ones that do unavailable. [[arrays-and-tuples]] covers the array types in full, and `Readonly<T>` from [[utility-types]] does the same for every property of an object type at once.

## `as const` freezes and narrows

A plain `const` fixes the binding but not the type of the value. `const config = { retries: 3 }` still has the type `{ retries: number }`, with mutable fields. The *`as const`* assertion does two things at once. It makes every property `readonly`, and it narrows each value to its literal type.

```console
$ cat > mutate.ts <<'EOF'
const config = { retries: 3, url: "x" } as const
config.retries = 5
EOF

$ tsc --noEmit mutate.ts
mutate.ts(2,8): error TS2540: Cannot assign to 'retries' because it is a read-only property.
```

The reassignment fails with TS2540, because `as const` made `retries` read-only. The type of `config` is now `{ readonly retries: 3; readonly url: "x"; }`, where `3` and `"x"` are literal types rather than `number` and `string`. That narrowing is just as useful as the freezing. Applied to an array, `as const` turns it into a read-only tuple of literals, which you can lift into a union type.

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

Without `as const`, `routes` would be `string[]`, and `typeof routes[number]` would be `string`, which is useless as a constraint. With `as const`, `routes` is `readonly ["home", "about", "contact"]`, and indexing its type with `[number]` gives the union of its elements. The compiler prints the members of the union in its own order, not the order of the array. `go("home")` on line 8 compiles, and `go("settings")` on line 9 is TS2345, because `"settings"` is not one of the routes.

You wrote the list of routes exactly once, as data, and derived the type from it, so changing the array changes the type with it. [[enums-and-const]] compares this pattern with enums, and [[typeof-and-type-queries]] covers `typeof` on a value in depth.

```quiz
id: fp-as-const
question: "What does adding `as const` to `const routes = [\"home\", \"about\"]` change?"
options:
  - text: "`routes` becomes a read-only tuple of literal types, so `typeof routes[number]` is the union `\"about\" | \"home\"` instead of `string`, because `as const` narrows each element"
    correct: true
  - "The array becomes an enum at runtime, because `as const` compiles to an enum"
  - "The array stays mutable but checked, because `as const` only adds checking"
  - "Nothing changes at the type level, because `as const` only affects runtime"
explain: "`as const` freezes the value, so every element is read-only, and narrows each element to its literal type, so the array is a tuple of string literals. Indexing it with `[number]` then gives the union of those literals, which is why it can drive a `Route` type."
```

## Pure functions

A *pure* function has a result that depends only on its arguments, and calling it changes nothing outside itself. It mutates no inputs, writes no shared state and does no I/O. Purity is what made the injected `greet` from the lesson on dependency injection testable. Once the clock was an argument, the output of the function was fully decided by what you passed. The same property makes pure functions safe to compose, reorder and cache, because calling one can never surprise a caller by changing something elsewhere.

The discipline is small. Take what you need as parameters, return a new value and do not reach outside. A function that sorts by returning a new array, with `[...xs].sort()`, is pure. One that sorts its argument in place, with `xs.sort()`, is not, because `sort` mutates. Prefer the form that does not mutate as the default, and you get functions that you can trust in any order.

## Errors as values with `Result`

A thrown error is invisible in a type. A function typed `(s: string) => number` might return a number or throw, and the signature does not say which. The functional alternative is to make failure part of the return type, called a *`Result`*, so that the compiler forces the caller to handle it.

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

These commands print nothing. Run the file.

```console
$ tsx result.ts
port 8080
error: not a port: x
```

`"8080"` becomes the integer `8080`, which is in range, so the first line comes from the success branch. `Number("x")` is `NaN`, which is not an integer, so the second line comes from the failure branch, with the message that `parsePort` built.

`Result<T, E>` is a discriminated union. It is either a success that carries a `value` or a failure that carries an `error`, and the `ok` flag tells them apart. Because the type says so, the caller cannot reach `r.value` without first checking `r.ok`. Inside `if (r.ok)`, the type narrows to the success member, and `r.value` is available. In the `else`, only `r.error` is. Failure is no longer a hidden escape hatch, but a value that the type system makes you read. [[errors-and-result-types]] builds this pattern out fully, including when a thrown exception is still the better choice. The next lesson, on modeling with types, covers the discriminated unions underneath it.

## The default, and its limits

Treat immutable data and pure functions as the default, and you remove whole categories of bug. No value changes while you are looking away, and no function fails in a way that its type did not admit. That is not a vow of purity. Mutation is fine, and often clearer, when it is local, such as a counter inside a loop or an array built up before it is returned, because nothing outside the function can observe it.

The line to hold is at the boundary. Do not hand out mutable references to shared state, and do not let a function quietly change an argument that its caller still owns. Keep mutation private, and the composed whole stays easy to reason about.

```mistakes
- **Treating `readonly` as a runtime guarantee.** It is checked only by the compiler and erased from the JavaScript that it emits. Untyped code, or a cast to a mutable type, can still change the object. `readonly` protects your type-checked code, not the running program.
- **Forgetting `as const` on a literal that you want narrowed.** Without it, `["a", "b"]` is `string[]`, and you lose the literal union. Whenever you derive a type from the literals in a value, `as const` is what makes it work.
- **Mutating an argument.** A function that sorts, reverses or pushes into a parameter changes a value that its caller still holds. Copy first, with `[...xs]`, or use the method that does not mutate, so that the function stays pure from the view of the caller.
- **Throwing where a `Result` was expected.** Mixing a `Result` return with a thrown exception for the same failure defeats the point, because the caller checks `ok` and still gets surprised by a throw. Pick one way to report a given failure.
- **Reaching for `.value` before checking `ok`.** On a `Result`, the success field exists only after the type has narrowed. Always branch on the discriminant first. The compiler enforces it, so a cast that skips the check is a bug waiting to happen.
```

## Practice

```task
id: fp-readonly-reject
title: Make the compiler reject a mutation
goal: |
  Work in `~/lab/design/task-ro`. Write `settings.ts`, which declares `type Settings = { readonly theme: string; readonly fontSize: number }`, creates a `Settings` value and then, on the next line, tries to reassign its `theme` property. The file is meant to fail type-checking.

  One check counts the word `readonly` in the file, so write it only in the type, and must print exactly:

  ```
  2
  ```

  The last runs `tsc --noEmit settings.ts`, looks for `error TS2540` in its output, and prints `ok`.
setup: |
  mkdir -p /home/learner/lab/design/task-ro
hints:
  - 'Both properties must be marked `readonly` in the type.'
  - 'The error that you want is TS2540, "Cannot assign to ... because it is a read-only property".'
  - 'You are proving that the compiler rejects the mutation, so a failing `tsc` is the goal.'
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
  Work in `~/lab/design/task-result`, in a file named `even.ts`. Define `type Result<T, E> = { ok: true; value: T } | { ok: false; error: E }`, and write `function toEven(n: number): Result<number, string>`. It returns `{ ok: true, value: n }` when `n` is even and `{ ok: false, error: "odd" }` when it is not. Then read both outcomes by checking `ok`, and log `even 4` for `toEven(4)` and `rejected: odd` for `toEven(3)`.

  One check runs the file, and must print exactly:

  ```
  even 4
  rejected: odd
  ```

  One checks that `toEven` declares `Result` as its return type, and prints `ok`. The last checks that the file never uses the word `throw`, and prints `clean`.
setup: |
  mkdir -p /home/learner/lab/design/task-result
hints:
  - 'A number is even when `n % 2 === 0`.'
  - 'Branch on `r.ok` before you touch `r.value` or `r.error`, because the compiler lets you read only the field that belongs to the member that you narrowed into.'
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
