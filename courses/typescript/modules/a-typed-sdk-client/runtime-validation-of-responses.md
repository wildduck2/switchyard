---
id: runtime-validation-of-responses
title: "Runtime validation of responses"
summary: "The wrapper's `return (await res.json()) as T` is the one place the SDK lies — the cast tells the compiler the bytes are a `User` without checking, so a server that drops a field or sends a number for a string hands back a value the types swear is sound and the program trusts until it breaks; this lesson replaces that cast with a Zod schema that both describes the shape and checks it at runtime, derives the static type from the schema with `z.infer` so the two can never drift, and shows the difference between `parse` that throws and `safeParse` that returns a result you narrow."
minutes: 28
objectives:
  - "See why `as T` on parsed JSON is an unchecked promise the data can break"
  - "Describe a response with a Zod schema that validates at runtime"
  - "Derive the static type from the schema with `z.infer` — one source, no drift"
  - "Validate in the wrapper with `schema.parse`, turning bad data into a thrown error"
  - "Use `safeParse` to get a typed result object instead of a thrown error"
sources:
  - title: "Zod: Defining schemas"
    url: https://zod.dev/api
  - title: "Zod: Basics"
    url: https://zod.dev/basics
  - title: "TypeScript Handbook: Typeof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
resources:
  - title: "Zod: documentation home"
    url: https://zod.dev/
    kind: reference
    note: "The library this lesson validates with. `z.object`, `z.string`, `z.number` are the building blocks; `.parse` and `.safeParse` run the check."
  - title: "Zod: parse walkthrough"
    url: https://zod.dev/?id=parse
    kind: docs
    note: "How `parse` returns a typed copy on success and throws a `ZodError` on failure, and how inferred types follow from the schema."
---

## The cast is a promise the data can break

The wrapper from the second lesson ended on this line:

```text
return (await res.json()) as T
```

`res.json()` returns a `Promise<any>` — the JSON could be anything — and `as T` tells the compiler to treat it as the expected type anyway. No check runs. If the server sends `{ "id": "2", "name": "Grace" }` with no `email`, the wrapper still returns it as a `User`, and `user.email` is `undefined` at a call site that the types swear is safe. The type system did its job on *your* code; it cannot see the network. A cast across that boundary is a promise only the server can keep.

The fix is a runtime check that doubles as the type. **Zod** is a schema library: you describe the shape once, and the schema both validates a value at runtime and carries a static type you can infer. [[runtime-validation]] introduced it; here it closes the gap the SDK's cast left open. It is installed in the lab.

## One schema, both jobs

Describe the `User` with `z.object`, then infer the type from it:

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/validate

$ cd ~/lab/a-typed-sdk-client/validate

$ cat > schema.ts <<'EOF'
import { z } from "zod"

export const User = z.object({
  id: z.string(),
  name: z.string(),
  email: z.string(),
})

export type User = z.infer<typeof User>

export async function getJson<T>(
  baseUrl: string,
  path: string,
  schema: z.ZodType<T>,
): Promise<T> {
  const res = await fetch(baseUrl + path)
  if (!res.ok) throw new Error(`HTTP ${res.status} for ${path}`)
  const data = await res.json()
  return schema.parse(data)
}
EOF
```

Two names come out of one definition. `User` the value is the schema — `z.object({...})` builds a runtime object with a `parse` method. `User` the type is `z.infer<typeof User>` — `typeof User` is the schema's static type, and `z.infer` extracts the shape it validates, here `{ id: string; name: string; email: string }`. Because the type is *derived* from the schema, the two cannot drift: change `email` to `z.number()` and the inferred type changes with it.

The wrapper now takes a `schema: z.ZodType<T>` and ends on `schema.parse(data)` instead of a cast. `parse` checks the value against the schema and returns it typed as `T` on success, or throws if it does not match. The `as T` is gone; the return is a value that was actually checked.

It type-checks:

```console
$ tsc --noEmit schema.ts
```

## parse turns bad data into an error

Point the wrapper at a mock that sends good data once and bad data once:

```console runnable
$ cat > demo.ts <<'EOF'
import { User, getJson } from "./schema.ts"

function mockOnce(body: unknown, status = 200) {
  globalThis.fetch = async () => new Response(JSON.stringify(body), { status })
}

async function main() {
  mockOnce({ id: "1", name: "Ada", email: "ada@x.com" })
  const user = await getJson("https://api.example.com", "/users/1", User)
  console.log("ok:", user.name)

  mockOnce({ id: "2", name: "Grace" })
  try {
    await getJson("https://api.example.com", "/users/2", User)
  } catch (err) {
    console.log("caught:", err instanceof Error ? err.constructor.name : typeof err)
  }
}
main()
EOF

$ tsx demo.ts
ok: Ada
caught: ZodError
```

The first response matched, so `getJson` returned a validated `User` and `.name` read `Ada`. The second was missing `email`, so `parse` threw a `ZodError` — the `catch` caught it, named it, and the bad value never escaped the wrapper. That is the whole point: the failure happens at the boundary where the data arrived, with a precise reason, instead of three function calls later as a mysterious `undefined`.

## safeParse returns a result instead of throwing

Throwing is right when a bad response is exceptional. When it is expected — a field you want to report on, a payload you want to inspect — `safeParse` returns a result object instead of throwing. Its `success` flag is a discriminated union: on `true` you read `.data`, on `false` you read `.error`.

```console runnable
$ cat > safe.ts <<'EOF'
import { User } from "./schema.ts"

const bad = { id: "2", name: "Grace", email: 42 }

const result = User.safeParse(bad)
if (result.success) {
  console.log("valid:", result.data.name)
} else {
  console.log("invalid, first issue:")
  const issue = result.error.issues[0]
  console.log("  path:", JSON.stringify(issue.path))
  console.log("  code:", issue.code)
  console.log("  message:", issue.message)
}
EOF

$ tsx safe.ts
invalid, first issue:
  path: ["email"]
  code: invalid_type
  message: Invalid input: expected string, received number
```

`email` was a `number`, so `success` was `false` and `result.error.issues` held one issue: the `path` to the bad field (`["email"]`), a `code` (`invalid_type`), and a human message. Narrowing on `result.success` means TypeScript knows `.data` exists only in the `true` branch and `.error` only in the `false` branch — read the wrong one and it will not compile. `safeParse` is the ergonomic choice when the caller decides what a validation failure means.

## The type now rests on a real check

Because the schema is the source of the type, the inferred shape flows everywhere the wrapper is used — and still catches a wrong field, now backed by a runtime guarantee:

```console runnable
$ cat > err.ts <<'EOF'
import { User, getJson } from "./schema.ts"
async function main() {
  const user = await getJson("https://api.example.com", "/users/1", User)
  console.log(user.age)
}
main()
EOF
```

```console
$ tsc --noEmit --allowImportingTsExtensions err.ts
err.ts(5,20): error TS2339: Property 'age' does not exist on type '{ id: string; name: string; email: string; }'.
```

`TS2339`, and the type in the message is the one `z.infer` produced from the schema. The `Promise<User>` the first lesson's surface promised is now a promise the SDK keeps: the data was checked against the same shape the compiler sees. The next lesson builds on this to turn a failed validation, or a 401, or a 500, into typed outcomes a caller can handle.

```quiz
id: rvr-why-validate
question: "Why is `return (await res.json()) as T` unsafe even though it type-checks?"
options:
  - text: "`as T` asserts the type without checking the value; the JSON can be any shape, so a missing or wrong-typed field passes through typed as if it were correct"
    correct: true
  - "`res.json()` is always slower than validation"
  - "A cast changes the value at runtime, corrupting it"
  - "`as T` only works when `strict` is disabled"
explain: "A type assertion is a compile-time claim with no runtime effect. The parsed JSON is `any`, so the cast is believed unconditionally. Only a runtime check — like a schema parse — makes the type true."
```

```quiz
id: rvr-infer
question: "What does `type User = z.infer<typeof User>` give you?"
options:
  - text: "The static type the schema validates, derived from the schema itself — so the type and the runtime check share one definition and cannot drift apart"
    correct: true
  - "A second, independent type you must keep in sync with the schema by hand"
  - "A runtime function that validates the value"
  - "Nothing — `z.infer` is only valid inside Zod's source"
explain: "`z.infer<typeof Schema>` extracts the TypeScript type a schema describes. Defining the schema once and inferring the type means a change to the schema updates the type automatically."
```

```mistakes
- **Declaring the response type and the schema separately.** A hand-written `type User` next to a `z.object` is two sources that drift. Write the schema, then `z.infer` the type from it — one definition, always in sync.
- **Casting after parsing.** `schema.parse(data) as User` throws away the point: `parse` already returns the typed, validated value. The cast is noise at best and a lie if the types disagree.
- **Using `parse` where a failure is expected.** `parse` throws, which is right for an exceptional bad response but wrong for a payload you want to inspect or report on. Reach for `safeParse` and narrow on `success` there.
- **Reading `.data` without checking `success`.** On a `safeParse` result, `.data` exists only when `success` is `true`. TypeScript enforces the narrowing, so check the flag before reading either `.data` or `.error`.
- **Validating only in tests.** The schema belongs in the wrapper, on every real response. Validation that runs only in the test suite protects the test, not the program.
```

```task
id: rvr-validate-response
title: Validate a response with a schema
goal: |
  Work in `~/lab/a-typed-sdk-client/guard`. Create `schema.ts` that imports `z` from `zod`, exports `const Product = z.object({ id: z.string(), price: z.number() })`, exports `type Product = z.infer<typeof Product>`, and exports `async function getJson<T>(baseUrl: string, path: string, schema: z.ZodType<T>): Promise<T>` that fetches, checks `res.ok`, and returns `schema.parse(await res.json())`.

  One probe mocks a `200` with `{ "id": "a", "price": 9 }`, calls `getJson` with `Product`, and prints the price (must print `9`). One probe mocks `{ "id": "a", "price": "free" }` and expects the call to throw, printing `rejected`.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/guard
hints:
  - "`export const Product = z.object({ id: z.string(), price: z.number() })` then `export type Product = z.infer<typeof Product>`."
  - "In `getJson`, end with `return schema.parse(await res.json())` — no `as`."
  - "The throwing probe wraps the call in `try { ... } catch { console.log(\"rejected\") }`, inside an `async function main()`."
checks:
  - name: a valid payload parses and returns the typed value
    run: 'cd /home/learner/lab/a-typed-sdk-client/guard && printf ''import { Product, getJson } from "./schema.ts"\nglobalThis.fetch = async () => new Response(JSON.stringify({ id: "a", price: 9 }), { status: 200 })\nasync function main() { const p = await getJson("http://x", "/p", Product); console.log(p.price) }\nmain()\n'' > _ok.ts && tsx _ok.ts'
    expect: "9"
  - name: an invalid payload is rejected
    run: 'cd /home/learner/lab/a-typed-sdk-client/guard && printf ''import { Product, getJson } from "./schema.ts"\nglobalThis.fetch = async () => new Response(JSON.stringify({ id: "a", price: "free" }), { status: 200 })\nasync function main() { try { await getJson("http://x", "/p", Product); console.log("passed") } catch { console.log("rejected") } }\nmain()\n'' > _bad.ts && tsx _bad.ts'
    expect: rejected
solution: |
  cd ~/lab/a-typed-sdk-client/guard
  cat > schema.ts <<'EOF'
  import { z } from "zod"
  export const Product = z.object({ id: z.string(), price: z.number() })
  export type Product = z.infer<typeof Product>
  export async function getJson<T>(baseUrl: string, path: string, schema: z.ZodType<T>): Promise<T> {
    const res = await fetch(baseUrl + path)
    if (!res.ok) throw new Error("status " + res.status)
    return schema.parse(await res.json())
  }
  EOF
  printf 'import { Product, getJson } from "./schema.ts"\nglobalThis.fetch = async () => new Response(JSON.stringify({ id: "a", price: 9 }), { status: 200 })\nasync function main() { const p = await getJson("http://x", "/p", Product); console.log(p.price) }\nmain()\n' > _ok.ts
  tsx _ok.ts
```
