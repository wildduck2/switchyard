---
id: using-a-schema-library
title: "Using a schema library"
summary: "Hand-writing a parser for every field is work you do not have to do: a schema library lets you declare the shape once as a value, hands you a `.parse` that validates and narrows in one call, and — the part that makes it click for TypeScript — derives the static type from the same schema with `z.infer`, so the type and the runtime check can never drift apart. This lesson builds a Zod schema for a user, parses good and bad data with `.parse` and `.safeParse`, reads the inferred type the compiler gives you for free, and shows the single source of truth that a schema becomes."
minutes: 24
objectives:
  - "Declare a runtime schema as a value with `z.object`, `z.string`, `z.number`, and friends"
  - "Validate and narrow in one call with `.parse`, which throws on bad input"
  - "Handle failure without an exception using `.safeParse` and its tagged result"
  - "Derive the static type from the schema with `z.infer`, keeping one source of truth"
  - "See that the inferred type is a real type the compiler enforces downstream"
sources:
  - title: "Zod: Basic usage"
    url: https://zod.dev/basics
  - title: "Zod: Defining schemas"
    url: https://zod.dev/api
  - title: "Zod: Inferring types"
    url: https://zod.dev/basics?id=inferring-types
resources:
  - title: "Zod: the string, number, and boolean schemas"
    url: https://zod.dev/api?id=strings
    kind: reference
    note: "The full menu of built-in schemas and refinements — `.min`, `.int`, `.email`, `.url`, `.positive` and the rest. The lookup you keep open while writing a schema."
  - title: "Zod: error handling"
    url: https://zod.dev/error-formatting
    kind: reference
    note: "What `.parse` throws and what `.safeParse` returns on failure. Skim it now; the error-reporting lesson uses it in depth."
---

## The schema is a value

The last two lessons wrote parsers by hand, one `typeof` check at a time. That is fine for a single field, but a real payload has ten fields, nested objects, arrays, optional keys — and writing the checks by hand means writing the static type by hand too, in a second place, and keeping the two in sync forever. A **schema library** removes both chores. You describe the shape once, as an ordinary value, and the library gives you the runtime check and the static type from that one description.

The library this course uses is **Zod**. It is already installed and importable in every lab folder; in a real project you would add it with `npm install zod`. A schema is built by calling functions on the `z` object:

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

`z.object({ ... })` describes an object; each field names the schema its value must satisfy. `z.string()` is any string. `z.number().int().nonnegative()` is a number, further refined to be an integer and `>= 0` — the refinements chain, each narrowing what passes. `z.email()` is a string that looks like an email address. The whole `User` is a value you can pass around, store, and call methods on.

## `.parse` validates and narrows

`User.parse(data)` is the gate. It takes `unknown`, checks `data` against the schema, and either returns the value typed as `User` or throws a `ZodError` describing every problem. One call does the validation and the narrowing together — exactly the parse-don't-validate shape from the last lesson, but generated from the schema instead of written out.

`.safeParse(data)` is the same check without the exception. It returns a **tagged result**: `{ success: true, data: User }` when the data is valid, or `{ success: false, error: ZodError }` when it is not. You branch on `result.success`, and inside the `true` branch `result.data` is typed as `User`. It is the right tool when a failure is expected and you want to handle it as a value rather than catch a throw.

Run the file:

```console
$ tsx zod-basics.ts
parsed: { name: 'Ada', age: 36, email: 'ada@example.com' }
success: false
issues: 2
```

The valid object parsed and printed. The second object failed `.safeParse` — `age: -1` breaks `.nonnegative()` and `email: "not-an-email"` breaks `z.email()` — so `success` is `false` and the error holds two issues, one per broken rule. Nothing threw, because `.safeParse` turns the failure into data.

## `z.infer` gives you the type for free

The line that makes a schema worth it is this one:

```ts
type User = z.infer<typeof User>
```

`typeof User` is the schema's type (the type of the schema value). `z.infer<...>` reads the shape out of it and produces the static type the schema validates to — here, `{ name: string; age: number; email: string }`. You did not write that type by hand; it is derived from the schema, which means it can never fall out of step with the runtime check. Add a field to the schema and the inferred type grows with it. Change `z.number()` to `z.string()` and every downstream use updates. The schema is the single source of truth for both the check and the type.

And the inferred type is a **real** type, not a comment. Misuse it and the compiler stops you:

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

`age` was inferred as `number`, straight from `z.number()`, so assigning a string to it is a compile error. The runtime schema and the static type are two faces of one declaration — validate with one, type-check with the other, and keep them honest by never writing either twice.

```quiz
id: usl-parse-vs-safeparse
question: "What is the difference between `schema.parse(data)` and `schema.safeParse(data)`?"
options:
  - text: "`.parse` returns the typed value or throws a `ZodError`; `.safeParse` never throws and returns `{ success: true, data }` or `{ success: false, error }`"
    correct: true
  - "`.parse` checks types at compile time; `.safeParse` checks them at runtime"
  - "`.safeParse` is faster because it skips validation"
  - "`.parse` returns a boolean; `.safeParse` returns the value"
explain: "Both validate and narrow. `.parse` signals failure by throwing, which suits a boundary where bad data is exceptional. `.safeParse` returns a tagged result you branch on, which suits a failure you expect and handle as a value."
```

```quiz
id: usl-infer
question: "Why derive the static type with `z.infer<typeof Schema>` instead of writing an `interface` by hand?"
options:
  - text: "The schema becomes the single source of truth: the type is generated from the same declaration as the runtime check, so the two cannot drift apart"
    correct: true
  - "`z.infer` makes the runtime check faster"
  - "A hand-written interface cannot describe the same shapes a schema can"
  - "`z.infer` is required for `.parse` to compile"
explain: "A hand-written type is a second copy that someone must keep in sync. `z.infer` reads the type out of the schema, so adding or changing a field updates both the check and the type at once."
```

```mistakes
- **Writing the type and the schema separately.** If you declare `interface User` and a Zod `User` schema by hand, they will drift the first time someone edits one and not the other. Declare the schema and let `z.infer` produce the type.
- **Ignoring the result of `.safeParse`.** `.safeParse` does not throw, so forgetting to check `result.success` means reading `result.data` when it may not exist. The compiler helps here — `data` is only available after you narrow on `success` — but only if you actually branch.
- **Calling `.parse` where a failure is normal.** A throw is for the exceptional case. If invalid input is an expected outcome — a form submission, a search query — use `.safeParse` and handle the failure as a value instead of wrapping every call in `try`/`catch`.
- **Thinking the schema validates at compile time.** A schema is a runtime value; `.parse` runs when the program runs. `z.infer` is the only compile-time half. The point of the pair is that one declaration gives you both.
```

```task
id: usl-product-schema
title: A schema with a throwing parse
goal: |
  Work in `~/lab/runtime-validation/product`. Create `product.ts` that imports `z` from `"zod"`, declares a `Product` schema with `name` (a non-empty string), `price` (a positive number), and `inStock` (a boolean), exports it, exports `type Product = z.infer<typeof Product>`, and exports `parseProduct(raw: unknown): Product` that calls `Product.parse(raw)`.

  A probe will parse a valid product and print its `name`; and parse an invalid one (negative price) inside a `try`/`catch`, printing `invalid` on failure.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/product
hints:
  - "`z.string().min(1)` is a non-empty string; `z.number().positive()` is `> 0`; `z.boolean()` is a boolean."
  - "`parseProduct` is a one-liner: `return Product.parse(raw)`."
  - "Export both the schema and the inferred type so the probe can import `parseProduct`."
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
  Work in `~/lab/runtime-validation/safe`. Reuse the idea of the `Product` schema, but export `classify(raw: unknown): string` that uses `Product.safeParse(raw)` and returns the string `valid` when the parse succeeds and `invalid` when it fails — without ever throwing.

  A probe will call `classify` with a good object and a bad one and print each result.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/safe
hints:
  - "`const result = Product.safeParse(raw)` then `return result.success ? \"valid\" : \"invalid\"`."
  - "`.safeParse` never throws, so no `try`/`catch` is needed."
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
