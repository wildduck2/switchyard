---
id: validation-at-the-edge
title: Validation at the edge
summary: "Form data is the classic untrusted input. It enters your program as text that a person typed, and the type system knows nothing about whether it is what you need. Narrowing tells you that a value is a `string`, and validation tells you that it is a valid email. This lesson draws that line and writes a type predicate that turns `unknown` into a known shape at the boundary. It runs the predicate on good and bad input, and then shows the same job done by a schema validator, the tool that [[runtime-validation]] covers in full."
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
  - title: "MDN: Client-side Form Validation"
    url: https://developer.mozilla.org/en-US/docs/Learn_web_development/Extensions/Forms/Form_validation
  - title: "Zod"
    url: https://zod.dev/
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Covers `unknown`, the top type that you give untrusted input. Anything is assignable to it, but you can do nothing with it until you narrow it, which is the rule that a boundary needs."
  - title: "Zod on GitHub"
    url: https://github.com/colinhacks/zod
    kind: reference
    note: "The schema validator shown at the end. One schema produces both the runtime check and the static type, so the two can never drift apart."
---

## Narrowing is not validation

The last lesson narrowed `FormData.get` from `string | File | null` to `string`. That answers the question "is this a string?", which is about the type. It does not answer "is this a usable email?", which is about the value. A field can be a valid `string` and still be empty, or `"not-an-email"`, or `"-5"` where you needed a positive number. The type system checks types, and it cannot check meaning. At the edge of your program, where text arrives from a form, a network response or a file, you need both.

The accurate way to model input that you have not checked is `unknown`, the top type from [[unions-and-literals]] and [[the-top-and-bottom]]. Everything is assignable to `unknown`, but `unknown` lets you do nothing until you narrow it, so it forces the check. Starting from `unknown` is how you keep unvalidated data from leaking into code that assumes that it is already good.

```quiz
id: vae-narrow-vs-validate
question: "What is the difference between narrowing and validation?"
options:
  - text: "Type against value, because narrowing proves a type and validation proves the value is acceptable"
    correct: true
  - "None, because they are two words for the same operation"
  - "Timing, because validation happens at compile time and narrowing at runtime"
  - "Data kind, because narrowing works on numbers and validation on strings"
explain: "Narrowing answers a question about the type, such as whether the value is a `string`. Validation answers a question about the value, such as whether it is a well-formed email. A string can pass narrowing and still fail validation, for example when it is empty or malformed. At a boundary, you need both."
```

## A type-predicate validator

A *type predicate* is a function whose return type is written `value is T`. When it returns `true`, the compiler narrows the argument to `T` in the caller. That lets you write one function that both checks input at runtime and tells the compiler the shape, so everything after the check is fully typed:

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

Walk through the function. It takes `unknown`, so nothing about the value is assumed. It rules out non-objects and `null` first. `typeof null` is `"object"`, so that explicit `=== null` check matters, as [[values-and-primitive-types]] covers. Then it treats the value as a bag of unknown properties, a `Record<string, unknown>`, and checks the type of each field. Because the return type is `value is Signup`, the `if (isSignup(fromForm))` branch narrows `fromForm` to `Signup`. `fromForm.email` is a `string`, and `fromForm.age + 1` is real arithmetic, both fully typed with no cast, so the first line prints `37`. The second value has `age` as the string `"36"`, so `isSignup` returns `false`. The predicate caught what a plain `typeof === "object"` check would have let through.

The one unchecked step is `value as Record<string, unknown>`, and it is safe. The code has already proven that `value` is a non-null object, and `Record<string, unknown>` claims nothing more than "an object with properties of unknown type", which every object satisfies. That is one of the rare casts that claims nothing false, narrowing `unknown` to some object so that you can probe its fields.

## Converting form text

Form values arrive as text, so validation at a form boundary usually includes a conversion. `"36"` must become `36` before it is a number that you can compare. Do the conversion, and then check the result. `Number("abc")` is `NaN`, and `NaN` is the value that slips past a careless check:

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

`parseAge` returns `number | null`, a real number when the text is a non-negative number, and `null` otherwise. `"36"` gives `36`, `"-5"` fails the range check, and `"abc"` becomes `NaN`, so both print `null`. `Number.isNaN` is the reliable test for `NaN`, and [[the-standard-library]] covers why the global `isNaN` is worse. The `n < 0` check rejects a negative value, which is a valid number but not a valid age. The return type `number | null` pushes the case where parsing failed onto every caller, so the failure cannot be forgotten. This is validation. The question is not "is it a number?" but "is it a number that I can use?"

## The real tool, a schema validator

Hand-written predicates are fine for one or two shapes. Once a form has ten fields, each with rules, the checks sprawl. Worse, the `type Signup` and the `isSignup` function can drift apart, because nothing ties them together. The usual answer in production is a *schema validator* such as Zod. You declare the shape once, and it gives you both the runtime check and the static type from that single source. Zod is already installed in the lab, so the `npm install zod` line shows how you would add it to a project of your own, and its output is left out:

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

One `z.object({...})` call produces the schema. `safeParse` returns a tagged result, `{ success: true, data }` or `{ success: false, error }`, that you narrow by checking `.success`, so the valid data is reachable only once it has been proven valid. `z.infer<typeof Signup>` derives the static `Signup` type from the same schema, so the type and the runtime check cannot disagree. The good input prints its fields. The bad input has an age of `-1`, which fails `min(0)`, and the error carries a readable message, `Too small: expected number to be >=0`. [[runtime-validation]] covers schema validators in full. Here it is enough to see the better tool, which declares the shape once and gives you the check and the type together. Your hand-written predicate is the same idea with the wiring in view.

```quiz
id: vae-type-predicate
question: "A function is written `function isUser(v: unknown): v is User`. What does returning `true` do for the caller?"
options:
  - text: "It narrows `x` to `User` inside `if (isUser(x))`, because the return type is a type predicate"
    correct: true
  - "Nothing at compile time, because it is only a runtime boolean"
  - "It converts `x` into a `User`, because the predicate builds the object"
  - "It throws when `x` is not a `User`, because predicates assert"
explain: "The `v is User` return type is a type predicate. When the function returns `true`, the compiler narrows the argument in the calling branch, so you can read `User` properties safely. It does not convert anything. The value is unchanged, and only its static type is refined."
```

```mistakes
- **Trusting a `typeof === "object"` check.** `typeof null` is `"object"`, and arrays are objects too. A real shape check rules out `null` explicitly and checks each field.
- **Validating the type but not the value.** `typeof age === "number"` passes for `NaN` and for `-5`. Add the rules about the value, such as `Number.isNaN` and range checks, that the use requires.
- **Letting unvalidated input keep a specific type.** If data from a form is typed `Signup` before any check, the compiler never asks for the check. Start from `unknown`, so that the compiler forces the validation.
- **Hand-writing predicates for large shapes.** Past a couple of fields, a schema validator such as Zod keeps the type and the check in one place. A hand-written type and its validator that drift apart are a bug that nothing reports.
```

## Practice

```task
id: vae-predicate
title: Write a type-predicate validator
goal: |
  Work in `~/lab/typed-forms-and-events/validate`. Write `check.ts` with a type `Account = { user: string; active: boolean }` and a type predicate `isAccount(value: unknown): value is Account`. It returns `false` for non-objects and `null`, and otherwise checks that `user` is a `string` and `active` is a `boolean`. Call it on a good value and print the `user` field inside the narrowed branch, as `ok: ada`. Then print the result of `isAccount` for a broken value whose `active` is the string `"yes"`.

  One check looks for `value is Account` in `check.ts` and runs `node check.ts`, which must print exactly:

  ```
  ok: ada
  broken? false
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/validate
hints:
  - 'Rule out non-objects first, with `if (typeof value !== "object" || value === null) return false`.'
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
  Work in `~/lab/typed-forms-and-events/validate`. Write `price.ts` with a function `parsePrice(raw: string): number | null` that converts the text to a number, returns `null` if it is `NaN` or negative, and otherwise returns the number. Print `parsePrice("19.99")`, `parsePrice("-1")` and `parsePrice("free")`.

  One check looks for `number | null` in `price.ts` and runs `node price.ts`, which must print exactly:

  ```
  19.99
  null
  null
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/validate
hints:
  - 'Convert with `Number(raw)`, and then test `Number.isNaN(n)`.'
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
