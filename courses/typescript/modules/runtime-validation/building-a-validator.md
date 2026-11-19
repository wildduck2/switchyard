---
id: building-a-validator
title: "Building a validator"
summary: "A schema library looks like magic until you build a small one yourself, and the machinery turns out to be two ideas that you already know. A validator is a function that returns a type predicate, `value is T`, and a combinator is a function that builds a bigger validator out of smaller ones. This lesson defines a `Validator<T>` type, writes the `isString` and `isNumber` primitives and builds an `object` combinator from a map of field validators. It then watches the compiler narrow `unknown` to the exact object type inside the `if`, the same narrowing that Zod gives you, written out so that you can see how it works."
minutes: 26
objectives:
  - "Define a `Validator<T>` as a function returning the type predicate `value is T`"
  - "Write primitive validators for `string` and `number`"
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
    note: "The reference for `keyof T` and `T[K]`, which the mapped parameter type of the `object` combinator leans on. Read it when the `{ [K in keyof T]: Validator<T[K]> }` shape is unclear."
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
    kind: reference
    note: "The runtime check that every primitive validator here is built on. The table of what `typeof` returns for each value is worth a glance."
---

## A validator is a type predicate

You met type predicates in [[type-guards-and-assertions]]. A function whose return type is `value is T` tells the compiler that, when it returns `true`, the argument is a `T`. A validator is exactly that function, given a type of its own.

```ts
type Validator<T> = (value: unknown) => value is T
```

A `Validator<T>` takes an `unknown` and answers one question, whether the value is a `T`, in a way that the compiler believes. Build one for each primitive by wrapping a `typeof` check.

```ts
const isString: Validator<string> = (v): v is string => typeof v === "string"

const isNumber: Validator<number> = (v): v is number =>
  typeof v === "number" && !Number.isNaN(v)
```

`isNumber` rejects `NaN` on purpose. `typeof NaN` is `"number"`, but a `NaN` is almost never a value that you want to let through, so a validator that you write yourself is a good place to encode that judgment. These primitives are the leaves, and the interesting part is composing them.

## The `object` combinator

A *combinator* is a function that takes validators and returns a validator. The `object` combinator takes a map from each field name to a validator for that field and returns a validator for the whole object.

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

These commands print nothing. Read the combinator from the type outward. The parameter type `{ [K in keyof T]: Validator<T[K]> }` is a *mapped type*. For a target `T`, it demands a validator for each key `K`, and that validator must prove the type of that field, `T[K]`. So `object<{ name: string; age: number }>` requires exactly `{ name: Validator<string>, age: Validator<number> }`. Pass `isString` for `age`, and the compiler stops you.

```text
validator.ts(23,3): error TS2322: Type 'Validator<string>' is not assignable to type 'Validator<number>'.
  Type 'string' is not assignable to type 'number'.
```

Leave `age` out, and you get `error TS2741: Property 'age' is missing`. You can also drop the type argument and write `object({ name: isString, age: isNumber })`, because TypeScript infers `T` backward from the validators, as `{ name: string; age: number; }`.

The function that `object` returns checks that the value is an object and not `null`. The cast to `Record<string, unknown>` only lets the loop index the object by key, and every property it reads is still `unknown`. The loop then runs the validator for each field against the matching property, and if any one fails, the whole check fails.

`tsc --noEmit validator.ts` prints nothing, so the types line up. Run it.

```console
$ tsx validator.ts
Ada is 36
bad is a user: false
```

The first object passes every field check, so `isUser(good)` is `true`. Inside the `if`, `good` is narrowed from `unknown` to `{ name: string; age: number }`, and that is the payoff. `good.name` and `good.age` compile because the type predicate told the compiler what `good` is. The second object has a string where a number belongs, so `isNumber` returns `false`, the loop returns early and `isUser(bad)` is `false`. You have rebuilt the core of what a schema library does, validate and narrow, out of a predicate and a combinator.

## Validators compose

Because a combinator takes validators and returns one, combinators nest. An `array` combinator takes a validator for the element type and returns a validator for the array.

```ts
function array<T>(item: Validator<T>): Validator<T[]> {
  return (v): v is T[] => Array.isArray(v) && v.every(item)
}
```

Now `array(isString)` is a `Validator<string[]>`, and `object({ tags: array(isString) })` validates an object whose `tags` is an array of strings. The pieces fit together with no new machinery. Schema libraries work the same way, with a handful of primitive validators, a few combinators and types that flow through the composition, so the narrowed result is always exact. In real code, you will almost always reach for Zod, because it also gives you error reporting, coercion and the inferred type. Knowing that it is predicates and combinators underneath means that it is never a black box.

```quiz
id: bav-validator-type
question: "What makes `type Validator<T> = (value: unknown) => value is T` able to narrow a value?"
options:
  - text: "The return type `value is T` is a type predicate, because when the function returns `true`, the compiler narrows the argument to `T` in the branch that follows"
    correct: true
  - "The `unknown` parameter, because it is narrowed to `T` on every call"
  - "The `boolean` result, because returning a boolean always narrows the argument"
  - "The generic `<T>`, because it performs the narrowing at runtime"
explain: "A plain `boolean` return tells the compiler nothing about the argument. The `value is T` predicate is the part that narrows, so inside `if (isUser(x))`, `x` becomes a `User`."
```

```quiz
id: bav-combinator
question: "What is a combinator in this validator design?"
options:
  - text: "A function that takes one or more validators and returns a new one, because that is how validators for objects and arrays are built out of primitive ones"
    correct: true
  - "A function that merges two values into one at runtime, because it combines data"
  - "A TypeScript keyword for composing types, because composition needs syntax"
  - "A validator for intersection types only, because those types combine others"
explain: "`object` and `array` are combinators. They accept validators for the parts and return a validator for the whole. Composition is what lets a few primitives cover shapes nested to any depth."
```

```mistakes
- **Forgetting the `null` check.** `typeof null` is `"object"`, so an object validator that checks only `typeof v === "object"` treats `null` as a valid object and then crashes reading a property. Always pair it with `v !== null`.
- **Letting `NaN` through `isNumber`.** `typeof NaN` is `"number"`, so a bare `typeof` check accepts `NaN`. Decide on purpose, and most validators should reject it with `!Number.isNaN(v)`.
- **Returning `boolean` instead of a predicate.** If `isUser` were typed `(value: unknown) => boolean`, the `if` would still run, but `good` would stay `unknown` inside it, and `good.name` would fail with `error TS18046: 'good' is of type 'unknown'`. The `value is T` return is what carries the narrowing.
- **Casting the input to the target type.** Writing `const u = v as User` at the top of the validator defeats the purpose, because you would be asserting the very thing that you are supposed to check. Keep the parameter `unknown`, and narrow through real runtime checks.
```

```task
id: bav-array-combinator
title: Add an array combinator
goal: |
  Work in `~/lab/runtime-validation/compose`. Create `compose.ts` that defines `type Validator<T> = (value: unknown) => value is T`, the `isString` primitive and an `array` combinator, `array<T>(item: Validator<T>): Validator<T[]>`, which returns `true` only for an array whose every element passes `item`. Export `isStringArray`, built as `array(isString)`.

  One check passes `["a", "b"]` and prints `true`. The last passes `["a", 2]`, and must print exactly:

  ```
  false
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/compose
hints:
  - "`Array.isArray(v)` is the runtime check for an array, and `v.every(item)` runs the element validator across it."
  - "`v.every(item)` works because `item` takes a value and returns a boolean, which is what `every` calls for each element."
  - "Export `const isStringArray = array(isString)`, because the checks import it."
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
  Work in `~/lab/runtime-validation/assert`. Create `assert.ts` that defines `type Validator<T> = (value: unknown) => value is T`, the `isString` primitive and an assertion helper, `assert<T>(value: unknown, check: Validator<T>, label: string): asserts value is T`. It throws `new Error(label)` when `check(value)` is false and otherwise returns. Export `assert` and `isString`.

  One check calls `assert(x, isString, "not a string")` on the string `"hello"`, then prints its length, `5`, as proof that it was narrowed to `string`. The last asserts on a number inside a `try` and `catch`, and must print exactly:

  ```
  threw
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/assert
hints:
  - "The return type `asserts value is T` is an assertion signature. A function with that signature must either throw or return normally."
  - "After a successful `assert(x, isString, ...)`, the compiler treats `x` as `string`, so `x.length` compiles."
  - "The body is one line, `if (!check(value)) throw new Error(label)`."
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
