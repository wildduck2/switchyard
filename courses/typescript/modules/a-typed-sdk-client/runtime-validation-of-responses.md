---
id: runtime-validation-of-responses
title: "Runtime validation of responses"
summary: "The line `return (await res.json()) as T` in the wrapper is the one place where the SDK lies. The cast tells the compiler that the bytes are a `User` without checking them. A server that drops a field or sends a number for a string hands back a value that the types call sound, and the program trusts it until it breaks. This lesson replaces that cast with a Zod schema, which both describes the shape and checks it at runtime. `z.infer` derives the static type from the schema, so the two can never drift apart. The lesson also shows the difference between `parse`, which throws, and `safeParse`, which returns a result that you narrow."
minutes: 28
objectives:
  - "See why `as T` on parsed JSON is an unchecked promise that the data can break"
  - "Describe a response with a Zod schema that validates at runtime"
  - "Derive the static type from the schema with `z.infer`, so that one definition serves both"
  - "Validate in the wrapper with `schema.parse`, which turns bad data into a thrown error"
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
    note: "The library that this lesson validates with. `z.object`, `z.string` and `z.number` are the building blocks, and `.parse` and `.safeParse` run the check."
  - title: "Zod: parsing data"
    url: https://zod.dev/basics#parsing-data
    kind: docs
    note: "How `parse` returns a typed copy on success and throws a `ZodError` on failure, and how inferred types follow from the schema."
---

## The cast is a promise the data can break

The wrapper from the second lesson ended on this line.

```ts
return (await res.json()) as T
```

`res.json()` returns a `Promise<any>`, because the JSON could be anything, and `as T` tells the compiler to treat it as the expected type anyway. No check runs. If the server sends `{ "id": "2", "name": "Grace" }` with no `email`, the wrapper still returns it as a `User`, and `user.email` is `undefined` at a call site that the types call safe. The type system did its job on your code, but it cannot see the network. A cast across that boundary is a promise that only the server can keep.

The fix is a runtime check that doubles as the type. Zod is a schema library. You describe the shape once, and the schema both validates a value at runtime and carries a static type that you can infer. [[runtime-validation]] introduced it, and here it closes the gap that the cast in the SDK left open. Zod 4 is installed in the sandbox.

## One schema, both jobs

`schema.ts` describes the `User` with `z.object`, infers the type from it and rewrites the wrapper to validate.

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

$ tsc --noEmit schema.ts
```

These commands print nothing, so the file type-checks. Two names come out of one definition.

- `User` the value is the schema. `z.object({...})` builds an object at runtime with a `parse` method.
- `User` the type is `z.infer<typeof User>`. `typeof User` is the static type of the schema, and `z.infer` extracts the shape that it validates, here `{ id: string; name: string; email: string }`.

The type is derived from the schema, so the two cannot drift. Change `email` to `z.number()`, and the inferred type changes with it.

The wrapper now takes a `schema: z.ZodType<T>` and ends with `schema.parse(data)` instead of a cast. `parse` checks the value against the schema. On success it returns the value typed as `T`, and on a mismatch it throws. The `as T` is gone, and the return value is one that was really checked.

## `parse` turns bad data into an error

`demo.ts` points the wrapper at a mock that sends good data once and bad data once.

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

- `ok: Ada` comes from the first response. It matched, so `getJson` returned a validated `User`, and `.name` read `Ada`.
- `caught: ZodError` comes from the second. It had no `email`, so `parse` threw a `ZodError`. The `catch` caught it and printed the name of its class, and the bad value never escaped the wrapper.

That is the whole point. The failure happens at the boundary where the data arrived, with a precise reason, instead of three calls later as a mysterious `undefined`.

## `safeParse` returns a result instead of throwing

Throwing is right when a bad response is exceptional. When a bad response is expected, such as a field that you want to report on or a payload that you want to inspect, `safeParse` returns a result object instead of throwing. Its `success` flag makes the result a discriminated union. When it is `true` you read `.data`, and when it is `false` you read `.error`.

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

`email` was a `number`, so `success` was `false`, and `result.error.issues` held one issue.

- `path` is the route to the bad field, `["email"]`.
- `code` is the kind of problem, `invalid_type`.
- `message` is the text for a person, which names the type that was expected and the type that was received.

Narrowing on `result.success` is what makes `.data` usable. Before the check, `result.data` has the type `{ id: string; name: string; email: string } | undefined`, and in the failure branch it is `undefined`. Either way, reading a field off it does not compile.

```console runnable
$ cat > narrow.ts <<'EOF'
import { User } from "./schema.ts"

const result = User.safeParse({ id: "2", name: "Grace", email: 42 })
console.log(result.data)
if (!result.success) {
  console.log(result.data.name)
}
EOF

$ tsc --noEmit --allowImportingTsExtensions narrow.ts
narrow.ts(6,15): error TS18048: 'result.data' is possibly 'undefined'.
```

Line 4 logs `result.data` with no check, and that compiles, because logging `undefined` is allowed. Line 6 reads `.name` in the failure branch, and TS18048 stops it. `--allowImportingTsExtensions` is there because `narrow.ts` imports the value `User` from `./schema.ts`. `safeParse` is the comfortable choice when the caller decides what a failed validation means.

## The type now rests on a real check

The schema is the source of the type, so the inferred shape flows everywhere that the wrapper is used. It still catches a wrong field, and now a check at runtime backs it.

```console runnable
$ cat > err.ts <<'EOF'
import { User, getJson } from "./schema.ts"
async function main() {
  const user = await getJson("https://api.example.com", "/users/1", User)
  console.log(user.age)
}
main()
EOF

$ tsc --noEmit --allowImportingTsExtensions err.ts
err.ts(4,20): error TS2339: Property 'age' does not exist on type '{ id: string; name: string; email: string; }'.
```

TS2339 points at line 4, column 20, the `age` in `user.age`, and the type in the message is the one that `z.infer` produced from the schema. The `Promise<User>` that the surface of the first lesson promised is now a promise that the SDK keeps, because the data was checked against the same shape that the compiler sees. The next lesson builds on this and turns a failed validation, a 401 or a 500 into typed outcomes that a caller can handle.

```quiz
id: rvr-why-validate
question: "Why is `return (await res.json()) as T` unsafe even though it type-checks?"
options:
  - text: "`as T` asserts the type without checking the value, because the JSON can have any shape, so a missing field or a field of the wrong type passes through typed as if it were correct"
    correct: true
  - "`res.json()` is slower than validation, because it parses the body twice"
  - "A cast changes the value at runtime, because it converts the JSON to `T`"
  - "`as T` works only when `strict` is off, because strict mode forbids assertions"
explain: "A type assertion is a claim at compile time with no effect at runtime. The parsed JSON is `any`, so the cast is believed without question. Only a check at runtime, such as a schema parse, makes the type true."
```

```quiz
id: rvr-infer
question: "What does `type User = z.infer<typeof User>` give you?"
options:
  - text: "The static type that the schema validates, because it is derived from the schema itself, so the type and the runtime check share one definition and cannot drift apart"
    correct: true
  - "A second, independent type, because you must keep it in sync with the schema by hand"
  - "A function that validates the value, because `z.infer` runs at runtime"
  - "Nothing, because `z.infer` is valid only inside the source of Zod"
explain: "`z.infer<typeof Schema>` extracts the TypeScript type that a schema describes. Defining the schema once and inferring the type means that a change to the schema updates the type automatically."
```

```mistakes
- **Declaring the response type and the schema separately.** A hand-written `type User` next to a `z.object` is two sources that drift. Write the schema, and then infer the type from it with `z.infer`, so that one definition stays in sync.
- **Casting after parsing.** `schema.parse(data) as User` throws away the point, because `parse` already returns the typed, validated value. The cast is noise at best, and a lie when the types disagree.
- **Using `parse` where a failure is expected.** `parse` throws, which is right for an exceptional bad response and wrong for a payload that you want to inspect or report on. Use `safeParse` there, and narrow on `success`.
- **Reading the fields of `.data` without checking `success`.** On a `safeParse` result, `.data` holds the value only when `success` is `true`. Before the check its type includes `undefined`, so `result.data.name` is TS18048. Check the flag first.
- **Validating only in tests.** The schema belongs in the wrapper, on every real response. Validation that runs only in the test suite protects the tests, not the program.
```

## Practice

```task
id: rvr-validate-response
title: Validate a response with a schema
goal: |
  Work in `~/lab/a-typed-sdk-client/guard`. Write `schema.ts` with these
  parts.

  - It imports `z` from `zod`.
  - It exports
    `const Product = z.object({ id: z.string(), price: z.number() })` and
    `type Product = z.infer<typeof Product>`.
  - It exports
    `async function getJson<T>(baseUrl: string, path: string, schema: z.ZodType<T>): Promise<T>`,
    which fetches, checks `res.ok` and returns
    `schema.parse(await res.json())`.

  Each check writes a probe that mocks `fetch` with a 200 response, calls
  `getJson` with `Product` and runs it with `tsx`. In the first, the body
  is `{ "id": "a", "price": 9 }`, and the probe prints the price, `9`. In
  the second, the body is `{ "id": "a", "price": "free" }`, and the probe
  expects the call to throw and prints `rejected`.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/guard
hints:
  - "Write `export const Product = z.object({ id: z.string(), price: z.number() })`, and then `export type Product = z.infer<typeof Product>`."
  - "In `getJson`, end with `return schema.parse(await res.json())`, with no `as`."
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
