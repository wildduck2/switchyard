---
id: building-a-validator
title: "Building a validator"
summary: "A schema library looks like magic until you build a small one yourself, and the machinery turns out to be two ideas you already know: a validator is a function with a type-predicate return (`value is T`), and a combinator is a function that builds a bigger validator out of smaller ones. This lesson defines a `Validator<T>` type, writes the `isString` and `isNumber` primitives, builds an `object` combinator that assembles a validator from a map of field validators, and watches the compiler narrow `unknown` to the exact object type inside the `if` — the same narrowing Zod gives you, written out so you can see how it works."
minutes: 26
objectives:
  - "Define a `Validator<T>` as a function returning the type predicate `value is T`"
  - "Write primitive validators for `string`, `number`, and `boolean`"
  - "Build an `object` combinator that composes field validators into an object validator"
  - "See the compiler narrow `unknown` to the validated type inside the guard"
  - "Add an `array` combinator and understand why validators compose"
sources:
  - title: "TypeScript Handbook: type predicates"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#using-type-predicates
  - title: "TypeScript Handbook: mapped types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
resources:
  - title: "TypeScript Handbook: keyof and indexed access types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: reference
    note: "The reference for `keyof T` and `T[K]`, which the `object` combinator's mapped-type parameter leans on. Read it when the `{ [K in keyof T]: Validator<T[K]> }` shape is unclear."
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
    kind: reference
    note: "The runtime check every primitive validator here is built on. The table of what `typeof` returns for each value is worth a glance."
---

## A validator is a type predicate

You met type predicates back in [[type-guards-and-assertions]]: a function whose return type is `value is T` tells the compiler that, when it returns `true`, the argument is a `T`. A validator is exactly that function, standardised into a type:

```ts
type Validator<T> = (value: unknown) => value is T
```

A `Validator<T>` takes an `unknown` and answers one question — "is this a `T`?" — in a way the compiler believes. Build one for each primitive by wrapping a `typeof` check:

```ts
const isString: Validator<string> = (v): v is string => typeof v === "string"

const isNumber: Validator<number> = (v): v is number =>
  typeof v === "number" && !Number.isNaN(v)
```

`isNumber` rejects `NaN` on purpose: `typeof NaN` is `"number"`, but a `NaN` is almost never a value you want to let through, so a hand-written validator is a good place to encode that judgement. These primitives are the leaves. The interesting part is composing them.

## The `object` combinator

A **combinator** is a function that takes validators and returns a validator. The `object` combinator takes a map from each field name to a validator for that field, and returns a validator for the whole object:

```console runnable
$ mkdir -p ~/lab/runtime-validation/validator

$ cd ~/lab/runtime-validation/validator

$ cat > validator.ts <<'EOF'
type Validator<T> = (value: unknown) => value is T

const isString: Validator<string> = (v): v is string => typeof v === "string"

const isNumber: Validator<number> = (v): v is number =>
  typeof v === "number" && !Number.isNaN(v)

function object<T extends Record<string, unknown>>(shape: {
  [K in keyof T]: Validator<T[K]>
}): Validator<T> {
  return (v): v is T => {
    if (typeof v !== "object" || v === null) return false
    const record = v as Record<string, unknown>
    for (const key in shape) {
      if (!shape[key](record[key])) return false
    }
    return true
  }
}

const isUser = object<{ name: string; age: number }>({
  name: isString,
  age: isNumber,
})

const good: unknown = JSON.parse('{"name":"Ada","age":36}')
if (isUser(good)) {
  console.log(`${good.name} is ${good.age}`)
} else {
  console.log("not a user")
}

const bad: unknown = JSON.parse('{"name":"Ada","age":"old"}')
console.log("bad is a user:", isUser(bad))
EOF
```

Read the combinator from the type outward. The parameter type `{ [K in keyof T]: Validator<T[K]> }` is a **mapped type**: for a target `T`, it demands a validator for each key `K`, and that validator must prove the field's type `T[K]`. So `object<{ name: string; age: number }>` requires exactly `{ name: Validator<string>, age: Validator<number> }` — the compiler will reject a shape that is missing a field or validates the wrong type. The returned function checks that the value is a non-null object, then runs each field's validator against the matching property; if any fails, the whole thing fails.

```console
$ tsc --noEmit validator.ts
```

Clean — the types line up. Now run it:

```console
$ tsx validator.ts
Ada is 36
bad is a user: false
```

The first object passes every field check, so `isUser(good)` is `true` and — this is the payoff — inside the `if`, `good` is narrowed from `unknown` to `{ name: string; age: number }`. That is why `good.name` and `good.age` compile: the type predicate told the compiler what `good` is. The second object has a string where a number belongs, so `isNumber` returns `false`, the object validator short-circuits, and `isUser(bad)` is `false`. You have rebuilt the core of what a schema library does — validate and narrow — out of a predicate and a combinator.

## Validators compose

Because a combinator takes validators and returns one, combinators nest. An `array` combinator takes a validator for the element type and returns a validator for the array:

```ts
function array<T>(item: Validator<T>): Validator<T[]> {
  return (v): v is T[] => Array.isArray(v) && v.every(item)
}
```

Now `array(isString)` is a `Validator<string[]>`, and `object({ tags: array(isString) })` validates an object whose `tags` is an array of strings — the pieces click together with no new machinery. This is the whole trick behind schema libraries: a handful of primitive validators, a few combinators, and types that flow through the composition so the narrowed result is always exact. You will almost always reach for Zod in real code, because it also gives you error reporting, coercion, and the inferred type. But knowing it is just predicates and combinators means it is never a black box.

```quiz
id: bav-validator-type
question: "What makes `type Validator<T> = (value: unknown) => value is T` able to narrow a value?"
options:
  - text: "The return type `value is T` is a type predicate: when the function returns `true`, the compiler narrows the argument to `T` in the branch that follows"
    correct: true
  - "The `unknown` parameter is automatically narrowed to `T` on every call"
  - "Returning a `boolean` always narrows the argument"
  - "The generic `<T>` performs the narrowing at runtime"
explain: "A plain `boolean` return tells the compiler nothing about the argument. The `value is T` predicate is the part that narrows: inside an `if (isUser(x))`, `x` becomes a `User`."
```

```quiz
id: bav-combinator
question: "What is a combinator in this validator design?"
options:
  - text: "A function that takes one or more validators and returns a new validator, letting you build validators for objects and arrays out of primitive ones"
    correct: true
  - "A function that combines two values into one at runtime"
  - "A TypeScript keyword for composing types"
  - "A validator that only works on combined (intersection) types"
explain: "`object` and `array` are combinators: they accept validators for the parts and return a validator for the whole. Composition is what lets a few primitives cover arbitrarily nested shapes."
```

```mistakes
- **Forgetting the `null` check.** `typeof null === "object"`, so an object validator that checks only `typeof v === "object"` will treat `null` as a valid object and then crash reading a property. Always pair it with `v !== null`.
- **Letting `NaN` through `isNumber`.** `typeof NaN === "number"` is `true`, so a bare `typeof` check accepts `NaN`. Decide deliberately; most validators should reject it with `!Number.isNaN(v)`.
- **Returning `boolean` instead of a predicate.** If `isUser` were typed `=> boolean`, the `if` would still run but `good` would stay `unknown` inside it, and `good.name` would not compile. The `value is T` return is what carries the narrowing.
- **Not treating the value as `unknown` first.** Casting the input to the target type at the top of the validator (`const u = v as User`) defeats the purpose — you would be asserting the very thing you are supposed to check. Keep the parameter `unknown` and narrow through real runtime checks.
```

```task
id: bav-array-combinator
title: Add an array combinator
goal: |
  Work in `~/lab/runtime-validation/compose`. Create `compose.ts` that defines `type Validator<T> = (value: unknown) => value is T`, the `isString` primitive, and an `array` combinator `array<T>(item: Validator<T>): Validator<T[]>` that returns `true` only for an array whose every element passes `item`. Export `isStringArray`, built as `array(isString)`.

  A probe will check `["a", "b"]` (prints `true`) and `["a", 2]` (prints `false`).
setup: |
  mkdir -p /home/learner/lab/runtime-validation/compose
hints:
  - "`Array.isArray(v)` is the runtime check for an array; `v.every(item)` runs the element validator across it."
  - "`v.every(item)` works because `item` has the right call signature `(value) => boolean`."
  - "Export `const isStringArray = array(isString)` so the probe can import it."
checks:
  - name: an all-string array passes
    run: 'cd /home/learner/lab/runtime-validation/compose && printf ''import { isStringArray } from "./compose.ts"\nconsole.log(isStringArray(["a", "b"]))\n'' > _probe.ts && tsx _probe.ts'
    expect: "true"
  - name: a mixed array fails
    run: 'cd /home/learner/lab/runtime-validation/compose && printf ''import { isStringArray } from "./compose.ts"\nconsole.log(isStringArray(["a", 2]))\n'' > _probe2.ts && tsx _probe2.ts'
    expect: "false"
solution: |
  cd ~/lab/runtime-validation/compose
  cat > compose.ts <<'EOF'
  type Validator<T> = (value: unknown) => value is T

  const isString: Validator<string> = (v): v is string => typeof v === "string"

  function array<T>(item: Validator<T>): Validator<T[]> {
    return (v): v is T[] => Array.isArray(v) && v.every(item)
  }

  export const isStringArray = array(isString)
  EOF
  printf 'import { isStringArray } from "./compose.ts"\nconsole.log(isStringArray(["a", "b"]))\n' > _probe.ts
  tsx _probe.ts
```

```task
id: bav-assert-function
title: Turn a validator into an assertion
goal: |
  Work in `~/lab/runtime-validation/assert`. Create `assert.ts` that defines `type Validator<T> = (value: unknown) => value is T`, the `isString` primitive, and an assertion helper `assert<T>(value: unknown, check: Validator<T>, label: string): asserts value is T` that throws `new Error(label)` when `check(value)` is false and otherwise returns. Export `assert` and `isString`.

  A probe will `assert(x, isString, "not a string")` on a string, then print its length as proof it was narrowed to `string`; another probe will assert on a number and print `threw`.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/assert
hints:
  - "The return type is an assertion signature: `asserts value is T`. A function with that signature must either throw or return normally."
  - "After a successful `assert(x, isString, ...)`, the compiler treats `x` as `string`, so `x.length` compiles."
  - "The body is just `if (!check(value)) throw new Error(label)`."
checks:
  - name: asserting a string narrows it so .length works
    run: 'cd /home/learner/lab/runtime-validation/assert && printf ''import { assert, isString } from "./assert.ts"\nconst x: unknown = "hello"\nassert(x, isString, "not a string")\nconsole.log(x.length)\n'' > _probe.ts && tsx _probe.ts'
    expect: "5"
  - name: asserting the wrong type throws
    run: 'cd /home/learner/lab/runtime-validation/assert && printf ''import { assert, isString } from "./assert.ts"\ntry { assert(42, isString, "not a string") } catch { console.log("threw") }\n'' > _probe2.ts && tsx _probe2.ts'
    expect: threw
solution: |
  cd ~/lab/runtime-validation/assert
  cat > assert.ts <<'EOF'
  type Validator<T> = (value: unknown) => value is T

  export const isString: Validator<string> = (v): v is string =>
    typeof v === "string"

  export function assert<T>(
    value: unknown,
    check: Validator<T>,
    label: string,
  ): asserts value is T {
    if (!check(value)) throw new Error(label)
  }
  EOF
  printf 'import { assert, isString } from "./assert.ts"\nconst x: unknown = "hello"\nassert(x, isString, "not a string")\nconsole.log(x.length)\n' > _probe.ts
  tsx _probe.ts
```
