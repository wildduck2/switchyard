---
id: using-a-schema-library
title: "Using a schema library"
summary: "Writing a parser by hand for every field is work that you do not have to do. A schema library lets you declare the shape once as a value and hands you a `.parse` that validates and narrows in one call. It also derives the static type from the same schema with `z.infer`, so the type and the runtime check can never drift apart. This lesson builds a Zod schema for a user, parses good and bad data with `.parse` and `.safeParse` and reads the inferred type that the compiler gives you for free."
minutes: 24
objectives:
  - "Declare a runtime schema as a value with `z.object`, `z.string`, `z.number` and the other builders"
  - "Validate and narrow in one call with `.parse`, which throws on bad input"
  - "Handle failure without an exception using `.safeParse` and its tagged result"
  - "Derive the static type from the schema with `z.infer`, keeping one source of truth"
  - "See that the inferred type is a real type that the compiler enforces"
sources:
  - title: "Zod: Basic usage"
    url: https://zod.dev/basics
  - title: "Zod: Defining schemas"
    url: https://zod.dev/api
  - title: "Zod: Inferring types"
    url: https://zod.dev/basics?id=inferring-types
resources:
  - title: "Zod: the string, number and boolean schemas"
    url: https://zod.dev/api?id=strings
    kind: reference
    note: "The full menu of built-in schemas and refinements, such as `.min`, `.int`, `.positive`, `z.email()` and `z.url()`. Keep it open while you write a schema."
  - title: "Zod: error handling"
    url: https://zod.dev/error-formatting
    kind: reference
    note: "What `.parse` throws and what `.safeParse` returns on failure. Skim it now, because the lesson on error reporting uses it in depth."
---

## The schema is a value

The last two lessons wrote parsers by hand, one `typeof` check at a time. That is fine for a single field, but a real payload has ten fields, nested objects, arrays and optional keys. Writing the checks by hand also means writing the static type by hand, in a second place, and keeping the two in sync forever. A *schema library* removes both chores. You describe the shape once, as an ordinary value, and the library gives you the runtime check and the static type from that one description.

The library that this course uses is Zod, version 4. The lab has it installed and importable from every folder under your home, and in a real project you would add it with `npm install zod`. A schema is built by calling functions on the `z` object.

```console runnable
$ mkdir -p ~/lab/runtime-validation/zod

$ cd ~/lab/runtime-validation/zod

$ cat > zod-basics.ts <<'EOF'
import { z } from "zod"

const User = z.object({
  name: z.string(),
  age: z.number().int().nonnegative(),
  email: z.email(),
})

type User = z.infer<typeof User>

const ok: User = User.parse({ name: "Ada", age: 36, email: "ada@example.com" })
console.log("parsed:", ok)

const result = User.safeParse({ name: "Ada", age: -1, email: "not-an-email" })
console.log("success:", result.success)
if (!result.success) {
  console.log("issues:", result.error.issues.length)
}
EOF
```

These commands print nothing. `z.object({ ... })` describes an object, and each field names the schema that its value must satisfy. `z.string()` is any string. `z.number().int().nonnegative()` is a number, refined further to be an integer and at least `0`. The refinements chain, and each one narrows what passes. `z.email()` is a string that looks like an email address. Zod 4 moved the string formats to the top level, so `z.email()` replaces the older `z.string().email()`, which still works but is marked deprecated. The whole `User` is a value that you can pass around, store and call methods on.

## `.parse` validates and narrows

`User.parse(data)` is the gate. It takes `unknown`, checks `data` against the schema and either returns the value typed as `User` or throws a `ZodError` that lists every problem. One call does the validation and the narrowing together. That is the parse, don't validate shape from the last lesson, generated from the schema instead of written out.

`.safeParse(data)` is the same check without the exception. It returns a *tagged result*, `{ success: true, data: User }` when the data is valid or `{ success: false, error: ZodError }` when it is not. You branch on `result.success`, and inside the `true` branch, `result.data` is typed as `User`. It is the right tool when a failure is expected and you want to handle it as a value rather than catch a throw.

`tsc --noEmit zod-basics.ts` prints nothing, so the file compiles. Run it.

```console
$ tsx zod-basics.ts
parsed: { name: 'Ada', age: 36, email: 'ada@example.com' }
success: false
issues: 2
```

The first line is the valid object, parsed and printed the way Node prints an object. The second object failed `.safeParse`, so `success` is `false`. Its error holds two issues, one for each broken rule, because `age: -1` breaks `.nonnegative()` and `"not-an-email"` breaks `z.email()`. Zod reports every problem, not only the first. Nothing threw, because `.safeParse` turns the failure into data. With `.parse`, the same object would throw a `ZodError` that holds the same two issues, and the lesson on error reporting reads those issues in detail.

## `z.infer` gives you the type for free

The line that makes a schema worth it is this one.

```ts
type User = z.infer<typeof User>
```

`typeof User` is the type of the schema value. `z.infer<...>` reads the shape out of it and produces the static type that the schema validates to, here `{ name: string; age: number; email: string; }`. You did not write that type by hand. It is derived from the schema, so it can never fall out of step with the runtime check. Add a field to the schema, and the inferred type grows with it. Change `z.number()` to `z.string()`, and every use further along updates. The schema is the single source of truth for both the check and the type.

The type and the value can share the name `User`, because TypeScript keeps types and values in separate namespaces. `User.parse` uses the value, and `const ok: User` uses the type.

The inferred type is a real type, not a comment. Misuse it, and the compiler stops you.

```console runnable
$ cat > zod-infer.ts <<'EOF'
import { z } from "zod"

const User = z.object({
  name: z.string(),
  age: z.number().int().nonnegative(),
})

type User = z.infer<typeof User>

const user: User = User.parse({ name: "Ada", age: 36 })
user.age = "old"
EOF
```

```console
$ tsc --noEmit zod-infer.ts
zod-infer.ts(11,1): error TS2322: Type 'string' is not assignable to type 'number'.
```

`zod-infer.ts(11,1)` is the start of line 11, the assignment. `age` was inferred as `number`, straight from `z.number()`, so assigning a string to it is error `TS2322`, and the run exits with `1`. The runtime schema and the static type are two faces of one declaration. Validate with one, type-check with the other, and keep them honest by never writing either twice.

```quiz
id: usl-parse-vs-safeparse
question: "What is the difference between `schema.parse(data)` and `schema.safeParse(data)`?"
options:
  - text: "`.parse` returns the typed value or throws a `ZodError`, and `.safeParse` never throws, because it returns `{ success: true, data }` or `{ success: false, error }` instead"
    correct: true
  - "`.parse` checks at compile time and `.safeParse` at runtime, because only the safe version runs the schema"
  - "`.safeParse` is faster, because it skips validation"
  - "`.parse` returns a boolean and `.safeParse` returns the value, because parsing only answers yes or no"
explain: "Both validate and narrow. `.parse` signals failure by throwing, which suits a boundary where bad data is exceptional. `.safeParse` returns a tagged result that you branch on, which suits a failure that you expect and handle as a value."
```

```quiz
id: usl-infer
question: "Why derive the static type with `z.infer<typeof Schema>` instead of writing an `interface` by hand?"
options:
  - text: "The schema becomes the single source of truth, because the type is generated from the same declaration as the runtime check, so the two cannot drift apart"
    correct: true
  - "The runtime check gets faster, because `z.infer` compiles the schema ahead of time"
  - "A schema can describe shapes that an interface cannot, because interfaces have no strings or numbers"
  - "`.parse` needs it to compile, because the schema has no type without `z.infer`"
explain: "A type written by hand is a second copy that someone must keep in sync. `z.infer` reads the type out of the schema, so adding or changing a field updates both the check and the type at once."
```

```mistakes
- **Writing the type and the schema separately.** If you declare `interface User` and a Zod `User` schema by hand, they drift apart the first time someone edits one and not the other. Declare the schema, and let `z.infer` produce the type.
- **Reading the result of `.safeParse` without branching.** `.safeParse` does not throw, so `result.data` is `undefined` when the parse failed. The compiler catches a direct read such as `result.data.age` with `'result.data' is possibly 'undefined'`, and checking `result.success` first removes the error.
- **Calling `.parse` where a failure is normal.** A throw is for the exceptional case. If invalid input is an expected outcome, such as a form submission or a search query, use `.safeParse` and handle the failure as a value instead of wrapping every call in `try` and `catch`.
- **Thinking that the schema validates at compile time.** A schema is a runtime value, and `.parse` runs when the program runs. `z.infer` is the only half that works at compile time. The point of the pair is that one declaration gives you both.
```

```task
id: usl-product-schema
title: A schema with a throwing parse
goal: |
  Work in `~/lab/runtime-validation/product`. Create `product.ts` that imports `z` from `"zod"` and exports three things.

  - A `Product` schema with `name`, a string that is not empty, `price`, a positive number, and `inStock`, a boolean.
  - `type Product = z.infer<typeof Product>`.
  - `parseProduct(raw: unknown): Product`, which calls `Product.parse(raw)`.

  One check parses a valid product and prints its name, `Keyboard`. The last parses a product with a negative price inside a `try` and `catch`, and must print exactly:

  ```
  invalid
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/product
hints:
  - "`z.string().min(1)` is a string that is not empty, `z.number().positive()` is a number above `0` and `z.boolean()` is a boolean."
  - "The body of `parseProduct` is one line, `return Product.parse(raw)`."
  - "Export the schema, the inferred type and `parseProduct`, because the checks import `parseProduct`."
checks:
  - name: a valid product parses and keeps its name
    run: 'cd /home/learner/lab/runtime-validation/product && printf ''import { parseProduct } from "./product.ts"\nconsole.log(parseProduct({ name: "Keyboard", price: 49.99, inStock: true }).name)\n'' > _probe.ts && tsx _probe.ts'
    expect: Keyboard
  - name: a negative price is rejected
    run: 'cd /home/learner/lab/runtime-validation/product && printf ''import { parseProduct } from "./product.ts"\ntry { parseProduct({ name: "Keyboard", price: -1, inStock: true }) } catch { console.log("invalid") }\n'' > _probe2.ts && tsx _probe2.ts'
    expect: invalid
solution: |
  cd ~/lab/runtime-validation/product
  cat > product.ts <<'EOF'
  import { z } from "zod"

  export const Product = z.object({
    name: z.string().min(1),
    price: z.number().positive(),
    inStock: z.boolean(),
  })

  export type Product = z.infer<typeof Product>

  export function parseProduct(raw: unknown): Product {
    return Product.parse(raw)
  }
  EOF
  printf 'import { parseProduct } from "./product.ts"\nconsole.log(parseProduct({ name: "Keyboard", price: 49.99, inStock: true }).name)\n' > _probe.ts
  tsx _probe.ts
```

```task
id: usl-safeparse-branch
title: Branch on a safe parse
goal: |
  Work in `~/lab/runtime-validation/safe`. Create `safe.ts` with the same `Product` schema, and export `classify(raw: unknown): string`. It uses `Product.safeParse(raw)` and returns the string `valid` when the parse succeeds and `invalid` when it fails, without ever throwing.

  One check calls `classify` with a good object and prints `valid`. The last calls it with an object that breaks all three fields, and must print exactly:

  ```
  invalid
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/safe
hints:
  - "Write `const result = Product.safeParse(raw)`, then `return result.success ? \"valid\" : \"invalid\"`."
  - "`.safeParse` never throws, so no `try` and `catch` is needed."
  - "Inside the `result.success` branch, `result.data` would be typed `Product` if you needed it."
checks:
  - name: a good object classifies as valid
    run: 'cd /home/learner/lab/runtime-validation/safe && printf ''import { classify } from "./safe.ts"\nconsole.log(classify({ name: "Mouse", price: 9.5, inStock: true }))\n'' > _probe.ts && tsx _probe.ts'
    expect: valid
  - name: a bad object classifies as invalid without throwing
    run: 'cd /home/learner/lab/runtime-validation/safe && printf ''import { classify } from "./safe.ts"\nconsole.log(classify({ name: "", price: -2, inStock: "yes" }))\n'' > _probe2.ts && tsx _probe2.ts'
    expect: invalid
solution: |
  cd ~/lab/runtime-validation/safe
  cat > safe.ts <<'EOF'
  import { z } from "zod"

  const Product = z.object({
    name: z.string().min(1),
    price: z.number().positive(),
    inStock: z.boolean(),
  })

  export function classify(raw: unknown): string {
    const result = Product.safeParse(raw)
    return result.success ? "valid" : "invalid"
  }
  EOF
  printf 'import { classify } from "./safe.ts"\nconsole.log(classify({ name: "Mouse", price: 9.5, inStock: true }))\n' > _probe.ts
  tsx _probe.ts
```
