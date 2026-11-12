---
id: validation-at-the-edge
title: Validation at the edge
summary: "Form data is the classic untrusted input: it enters your program as text a person typed, and the type system knows nothing about whether it is what you need. Narrowing tells you a value is a `string`; validation tells you it is a valid email. This lesson draws that line, writes a type-predicate function that turns `unknown` into a known shape at the boundary, runs it on good and bad input, and then shows the same job done by a schema validator — the real-world tool that [[runtime-validation]] covers in full."
minutes: 26
objectives:
  - "Separate narrowing a type from validating a value"
  - "Treat form and network input as `unknown` at the boundary"
  - "Write a type-predicate function `(v: unknown) => v is T` that validates a shape"
  - "Convert form text to the types you need, and check the result"
  - "Recognize when a schema validator replaces hand-written checks"
sources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "MDN: Client-side form validation"
    url: https://developer.mozilla.org/en-US/docs/Learn_web_development/Extensions/Forms/Form_validation
  - title: "Zod"
    url: https://zod.dev/
resources:
  - title: "TypeScript Handbook: Everyday Types (unknown)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The `unknown` top type you give untrusted input — anything is assignable to it, but you can do nothing with it until you narrow, which is exactly the discipline a boundary needs."
  - title: "Zod on GitHub"
    url: https://github.com/colinhacks/zod
    kind: reference
    note: "The schema-first validator shown at the end: one schema produces both the runtime check and the static type, so the two can never drift apart."
---

## Narrowing is not validation

The last lesson narrowed `FormData.get` from `string | File | null` to `string`. That answers *is this a string?* — a question about the type. It does not answer *is this a usable email?* — a question about the value. A field can be a perfectly good `string` and still be empty, or `"not-an-email"`, or `"-5"` where you needed a positive number. The type system checks types; it cannot check meaning. At the edge of your program, where text arrives from a form, a network response, or a file, you need both.

The honest way to model input you have not checked is `unknown` — the top type from [[unions-and-literals]] and [[the-top-and-bottom]]. Everything is assignable *to* `unknown`, but `unknown` lets you do nothing until you narrow it, so it forces the check. Starting from `unknown` is how you keep unvalidated data from leaking into code that assumes it is already good.

```quiz
id: vae-narrow-vs-validate
question: "What is the difference between narrowing and validation?"
options:
  - text: "Narrowing establishes a value's type (it is a `string`); validation establishes that the value is acceptable (it is a non-empty, well-formed email)"
    correct: true
  - "They are two words for the same operation"
  - "Validation happens at compile time; narrowing happens at runtime"
  - "Narrowing works on numbers, validation works on strings"
explain: "Narrowing answers a type question — what kind of value is this? Validation answers a value question — is this value usable? A string can pass narrowing and still fail validation (empty, malformed). At a boundary you need both."
```

## A type-predicate validator

A **type predicate** is a function whose return type is written `value is T`. When it returns `true`, the compiler narrows the argument to `T` in the caller. That lets you write one function that both checks input at runtime and teaches the compiler the shape, so everything after the check is fully typed:

```console runnable
$ mkdir -p ~/lab/typed-forms-and-events/validate

$ cd ~/lab/typed-forms-and-events/validate

$ cat > validate.ts <<'EOF'
type Signup = { email: string; age: number }

function isSignup(value: unknown): value is Signup {
  if (typeof value !== "object" || value === null) return false
  const record = value as Record<string, unknown>
  return typeof record.email === "string" && typeof record.age === "number"
}

const fromForm: unknown = { email: "ada@example.com", age: 36 }

if (isSignup(fromForm)) {
  console.log("ok:", fromForm.email, fromForm.age + 1)
} else {
  console.log("invalid")
}

const broken: unknown = { email: "ada@example.com", age: "36" }
console.log("broken is signup?", isSignup(broken))
EOF

$ node validate.ts
ok: ada@example.com 37
broken is signup? false
```

Walk the function. It takes `unknown`, so nothing about the value is assumed. It rules out non-objects and `null` first — `typeof null` is `"object"`, so that explicit `=== null` check matters, exactly as [[values-and-primitive-types]] warned. Then it treats the value as a bag of unknown properties (`Record<string, unknown>`) and checks each field's type. Because the return type is `value is Signup`, the `if (isSignup(fromForm))` branch narrows `fromForm` to `Signup`: `fromForm.email` is a `string` and `fromForm.age + 1` is real arithmetic, both fully typed, with no cast. The second value has `age` as the string `"36"`, so `isSignup` returns `false` — the predicate caught what a plain `typeof === "object"` check would have waved through.

The one unchecked step is `value as Record<string, unknown>`, and it is safe: we have already proven `value` is a non-null object, and `Record<string, unknown>` claims nothing more than "an object with unknown-typed properties," which every object satisfies. That is the rare honest cast — narrowing `unknown` to "some object" so you can probe its fields.

## Converting form text

Form values arrive as text, so validation at a form boundary usually includes a conversion: `"36"` must become `36` before it is a number you can compare. Do the conversion, then check the result — `Number("abc")` is `NaN`, and `NaN` is the value that slips past a careless check:

```console runnable
$ cat > parse.ts <<'EOF'
function parseAge(raw: string): number | null {
  const n = Number(raw)
  if (Number.isNaN(n) || n < 0) return null
  return n
}

console.log(parseAge("36"))
console.log(parseAge("-5"))
console.log(parseAge("abc"))
EOF

$ node parse.ts
36
null
null
```

`parseAge` returns `number | null`: a real number when the text is a non-negative number, and `null` otherwise. `Number.isNaN` is the reliable NaN test ([[the-standard-library]] covered why the global `isNaN` is worse), and the `n < 0` check rejects a negative age that is a valid number but not a valid *age*. The return type `number | null` pushes the "it might have failed" case onto every caller, so the failure cannot be forgotten. This is validation: not "is it a number?" but "is it a number I can use?"

## The real tool: a schema validator

Hand-written predicates are fine for one or two shapes. Once a form has ten fields, each with rules, the checks sprawl — and worse, the `type Signup` and the `isSignup` function can drift apart, because nothing ties them together. The production answer is a **schema validator** like Zod: you declare the shape once, and it gives you both the runtime check and the static type from that single source.

```console
$ npm install zod

$ cat > schema.ts <<'EOF'
import { z } from "zod"

const Signup = z.object({
  email: z.string(),
  age: z.number().int().min(0),
})

type Signup = z.infer<typeof Signup>

const good = Signup.safeParse({ email: "ada@example.com", age: 36 })
if (good.success) {
  const value: Signup = good.data
  console.log("valid:", value.email, value.age)
}

const bad = Signup.safeParse({ email: "ada@example.com", age: -1 })
if (!bad.success) {
  console.log("invalid:", bad.error.issues[0].message)
}
EOF

$ tsx schema.ts
valid: ada@example.com 36
invalid: Too small: expected number to be >=0
```

One `z.object({...})` call produces the schema. `safeParse` returns a tagged result — `{ success: true, data }` or `{ success: false, error }` — that you narrow by checking `.success`, so the valid data is only reachable once it has been proven valid. And `z.infer<typeof Signup>` derives the static `Signup` type *from the same schema*, so the type and the runtime check cannot disagree. When the input is bad, the error carries a readable message (`Too small: expected number to be >=0`). This is the whole subject of [[runtime-validation]]; here it is enough to see the shape of the better tool — declare once, get the check and the type together — and to know your hand-written predicate is the same idea with the wiring exposed.

```quiz
id: vae-type-predicate
question: "A function is written `function isUser(v: unknown): v is User`. What does returning `true` do for the caller?"
options:
  - text: "Inside the `if (isUser(x))` branch, the compiler narrows `x` to `User`, so its properties are typed with no cast"
    correct: true
  - "Nothing at compile time; it is only a runtime boolean"
  - "It converts `x` into a `User` at runtime"
  - "It throws if `x` is not a `User`"
explain: "The `v is User` return type is a type predicate. When it returns true, the compiler narrows the argument in the calling branch, so you can read `User` properties safely. It does not convert anything — the value is unchanged; only its static type is refined."
```

```mistakes
- **Trusting a `typeof === \"object\"` check.** `typeof null` is `\"object\"`, and arrays are objects too. A real shape check rules out `null` explicitly and checks each field.
- **Validating the type but not the value.** `typeof age === \"number\"` passes for `NaN` and for `-5`. Add the value rules — `Number.isNaN`, range checks — that the use actually requires.
- **Letting unvalidated input keep a specific type.** If data from a form is typed `Signup` before any check, the check is skipped by definition. Start from `unknown` so the compiler forces the validation.
- **Hand-writing predicates for large shapes.** Past a couple of fields, a schema validator like Zod keeps the type and the check in one place. Drifting a hand-written type and its validator apart is a silent bug.
```

## Practice

```task
id: vae-predicate
title: Write a type-predicate validator
goal: |
  Work in `~/lab/typed-forms-and-events/validate`. Write `check.ts` with a type `Account = { user: string; active: boolean }` and a type-predicate function `isAccount(value: unknown): value is Account` that returns `false` for non-objects and `null`, and otherwise checks `user` is a `string` and `active` is a `boolean`. Then call it on a good value and print `account.user` inside the narrowed branch, and print `isAccount` of a broken value (where `active` is the string `"yes"`).

  Run it with `node check.ts`. The output must be exactly:

  ```
  ok: ada
  broken? false
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/validate
hints:
  - 'Rule out non-objects first: `if (typeof value !== "object" || value === null) return false`.'
  - 'Cast the narrowed object to `Record<string, unknown>` to probe its fields.'
  - 'The return type must be `value is Account` for the branch to narrow.'
checks:
  - name: It is a type predicate and runs correctly
    run: cd /home/learner/lab/typed-forms-and-events/validate && grep -q 'value is Account' check.ts && node check.ts
    expect: |
      ok: ada
      broken? false
solution: |
  cd ~/lab/typed-forms-and-events/validate
  cat > check.ts <<'EOF'
  type Account = { user: string; active: boolean }

  function isAccount(value: unknown): value is Account {
    if (typeof value !== "object" || value === null) return false
    const record = value as Record<string, unknown>
    return typeof record.user === "string" && typeof record.active === "boolean"
  }

  const good: unknown = { user: "ada", active: true }
  if (isAccount(good)) {
    console.log("ok:", good.user)
  }

  const broken: unknown = { user: "ada", active: "yes" }
  console.log("broken?", isAccount(broken))
  EOF
  node check.ts
```

```task
id: vae-parse-number
title: Convert and validate a form number
goal: |
  Still in `~/lab/typed-forms-and-events/validate`, write `price.ts` with a function `parsePrice(raw: string): number | null` that converts the text to a number, returns `null` if it is `NaN` or negative, and otherwise returns the number. Print `parsePrice("19.99")`, `parsePrice("-1")`, and `parsePrice("free")`.

  Run it with `node price.ts`. The output must be exactly:

  ```
  19.99
  null
  null
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/validate
hints:
  - 'Convert with `Number(raw)`, then test `Number.isNaN(n)`.'
  - 'Reject negatives with `n < 0`.'
  - 'The return type `number | null` makes the caller handle failure.'
checks:
  - name: It returns a nullable number and prints the three lines
    run: cd /home/learner/lab/typed-forms-and-events/validate && grep -q 'number | null' price.ts && node price.ts
    expect: |
      19.99
      null
      null
solution: |
  cd ~/lab/typed-forms-and-events/validate
  cat > price.ts <<'EOF'
  function parsePrice(raw: string): number | null {
    const n = Number(raw)
    if (Number.isNaN(n) || n < 0) return null
    return n
  }

  console.log(parsePrice("19.99"))
  console.log(parsePrice("-1"))
  console.log(parsePrice("free"))
  EOF
  node price.ts
```
