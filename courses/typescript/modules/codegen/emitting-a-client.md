---
id: emitting-a-client
title: "Emitting a client"
summary: "The endpoints are where generation earns its keep: each one becomes a typed async method whose parameters, URL, and return type all come from the schema, so a caller gets completion and compile-time checking for an API it never hand-typed; this lesson extends the emitter to walk the endpoints — turning path parameters into function arguments, `{id}` placeholders into template interpolations, and the response node into a `Promise<T>` — assembles the full generated file, and then type-checks a consumer that uses the client to show the generated types flowing all the way to the call site."
minutes: 28
objectives:
  - "Turn an endpoint into an async method whose parameters come from its `params` and `body`"
  - "Interpolate path placeholders like `{id}` into a template literal against a base URL"
  - "Render the response node as the method's `Promise<T>` return type"
  - "Assemble the banner, the interfaces, and the client into one generated file with an `emit` function"
  - "Type-check a consumer of the generated client to confirm the types reach the call site"
sources:
  - title: "MDN: the Fetch API"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API/Using_Fetch
  - title: "TypeScript: more on functions and Promise return types"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "MDN: template literals"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Template_literals
resources:
  - title: "openapi-fetch: a typed client over fetch"
    url: https://openapi-ts.dev/openapi-fetch/
    kind: reference
    note: "A real generated-client library. It takes the same path-and-method-to-typed-call idea much further — typed query params, request bodies, and responses — but the shape is the one this lesson emits."
  - title: "TypeScript: type assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
    kind: docs
    note: "The generated client ends each method with `(await res.json()) as User`. `res.json()` is `any` at runtime; the cast is the seam where the generated type is asserted — see the mistakes note on trusting it."
---

## An endpoint becomes a typed method

The types are the easy half. The endpoints are where a generated client turns a line of schema into working, type-safe code. Each endpoint carries everything a method needs: an `operationId` for the name, a `method` and `path` for the request, optional `params` and `body` for the arguments, and a `response` for the return type. The emitter reads those and prints an `async` function.

Three small translations do the work. The parameters come from `params` (each becomes a typed argument) and `body` (one more argument), run through the same `tsType` the interfaces used. The URL is the `path` with every `{name}` placeholder rewritten to a `${name}` template interpolation against a `base`. The return type is `Promise<` wrapped around `tsType(response)`. Here is the complete `codegen.ts`, the types emitter from the last lesson plus `emitClient`, `BANNER`, and an `emit` that joins them:

```console runnable
$ mkdir -p ~/lab/codegen/emitting-a-client

$ cd ~/lab/codegen/emitting-a-client

$ cat > codegen.ts <<'EOF'
import { z } from "zod"

export type TypeNode =
  | { $ref: string }
  | { type: "array"; items: TypeNode }
  | { type: "integer" | "number" | "string" | "boolean" }

const TypeNode: z.ZodType<TypeNode> = z.lazy(() =>
  z.union([
    z.object({ $ref: z.string() }),
    z.object({ type: z.literal("array"), items: TypeNode }),
    z.object({ type: z.enum(["integer", "number", "string", "boolean"]) }),
  ]),
)

const ObjectDef = z.object({
  type: z.literal("object"),
  required: z.array(z.string()).default([]),
  properties: z.record(z.string(), TypeNode),
})

const Endpoint = z.object({
  operationId: z.string(),
  method: z.enum(["GET", "POST", "PUT", "DELETE"]),
  path: z.string(),
  params: z.record(z.string(), TypeNode).optional(),
  body: TypeNode.optional(),
  response: TypeNode,
})

export const SchemaDoc = z.object({
  $defs: z.record(z.string(), ObjectDef),
  endpoints: z.array(Endpoint),
})
export type SchemaDoc = z.infer<typeof SchemaDoc>

export function parseSchema(text: string): SchemaDoc {
  return SchemaDoc.parse(JSON.parse(text))
}

function refName(ref: string): string {
  const parts = ref.split("/")
  return parts[parts.length - 1]
}

export function tsType(node: TypeNode): string {
  if ("$ref" in node) return refName(node.$ref)
  if (node.type === "array") return `${tsType(node.items)}[]`
  if (node.type === "integer" || node.type === "number") return "number"
  return node.type
}

export function emitTypes(doc: SchemaDoc): string {
  const blocks: string[] = []
  for (const [name, def] of Object.entries(doc.$defs)) {
    const lines = [`export interface ${name} {`]
    for (const [field, node] of Object.entries(def.properties)) {
      const optional = def.required.includes(field) ? "" : "?"
      lines.push(`  ${field}${optional}: ${tsType(node)}`)
    }
    lines.push("}")
    blocks.push(lines.join("\n"))
  }
  return blocks.join("\n\n")
}

export function emitClient(doc: SchemaDoc): string {
  const lines: string[] = []
  lines.push("export interface ClientOptions {")
  lines.push("  baseUrl: string")
  lines.push("}")
  lines.push("")
  lines.push("export function createClient(opts: ClientOptions) {")
  lines.push("  const base = opts.baseUrl.replace(/\\/$/, \"\")")
  lines.push("  return {")
  for (const ep of doc.endpoints) {
    const params: string[] = []
    if (ep.params) {
      for (const [p, node] of Object.entries(ep.params)) params.push(`${p}: ${tsType(node)}`)
    }
    if (ep.body) params.push(`body: ${tsType(ep.body)}`)
    const ret = tsType(ep.response)
    const url = "`${base}" + ep.path.replace(/\{(\w+)\}/g, "${$1}") + "`"
    const init = [`method: "${ep.method}"`]
    if (ep.body) {
      init.push(`headers: { "content-type": "application/json" }`)
      init.push("body: JSON.stringify(body)")
    }
    lines.push(`    async ${ep.operationId}(${params.join(", ")}): Promise<${ret}> {`)
    lines.push(`      const res = await fetch(${url}, { ${init.join(", ")} })`)
    lines.push("      if (!res.ok) throw new Error(`" + "${res.status}" + "`)")
    lines.push(`      return (await res.json()) as ${ret}`)
    lines.push("    },")
  }
  lines.push("  }")
  lines.push("}")
  return lines.join("\n")
}

export const BANNER = "// GENERATED by generate.ts — do not edit by hand."

export function emit(doc: SchemaDoc): string {
  return [BANNER, "", emitTypes(doc), "", emitClient(doc), ""].join("\n")
}
EOF
```

The path rewrite is one regular expression: `ep.path.replace(/\{(\w+)\}/g, "${$1}")` turns `/users/{id}` into `/users/${id}`, so the generated template literal interpolates the `id` argument. The `init` array builds the fetch options — always a `method`, plus a JSON `content-type` header and a serialized `body` when the endpoint takes one. `emit` stitches the banner, the interfaces, and the client together; that banner is the warning that keeps anyone from hand-editing the output, which the last lesson of the module leans on.

## Reading the generated client

Write the driver that prints the client half, and the schema with its three endpoints:

```console runnable
$ cat > api.schema.json <<'EOF'
{
  "$defs": {
    "User": {
      "type": "object",
      "required": ["id", "name"],
      "properties": {
        "id": { "type": "integer" },
        "name": { "type": "string" },
        "email": { "type": "string" }
      }
    },
    "Post": {
      "type": "object",
      "required": ["id", "authorId", "title"],
      "properties": {
        "id": { "type": "integer" },
        "authorId": { "type": "integer" },
        "title": { "type": "string" },
        "published": { "type": "boolean" }
      }
    }
  },
  "endpoints": [
    { "operationId": "listUsers", "method": "GET", "path": "/users", "response": { "type": "array", "items": { "$ref": "#/$defs/User" } } },
    { "operationId": "getUser", "method": "GET", "path": "/users/{id}", "params": { "id": { "type": "integer" } }, "response": { "$ref": "#/$defs/User" } },
    { "operationId": "createUser", "method": "POST", "path": "/users", "body": { "$ref": "#/$defs/User" }, "response": { "$ref": "#/$defs/User" } }
  ]
}
EOF

$ cat > show.ts <<'EOF'
import { readFileSync } from "node:fs"
import { parseSchema, emitTypes, emitClient } from "./codegen.ts"

const doc = parseSchema(readFileSync("api.schema.json", "utf8"))
const which = process.argv[2]
if (which === "types") console.log(emitTypes(doc))
else if (which === "client") console.log(emitClient(doc))
else console.log("usage: show.ts types|client")
EOF
```

```console
$ tsx show.ts client
export interface ClientOptions {
  baseUrl: string
}

export function createClient(opts: ClientOptions) {
  const base = opts.baseUrl.replace(/\/$/, "")
  return {
    async listUsers(): Promise<User[]> {
      const res = await fetch(`${base}/users`, { method: "GET" })
      if (!res.ok) throw new Error(`${res.status}`)
      return (await res.json()) as User[]
    },
    async getUser(id: number): Promise<User> {
      const res = await fetch(`${base}/users/${id}`, { method: "GET" })
      if (!res.ok) throw new Error(`${res.status}`)
      return (await res.json()) as User
    },
    async createUser(body: User): Promise<User> {
      const res = await fetch(`${base}/users`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) })
      if (!res.ok) throw new Error(`${res.status}`)
      return (await res.json()) as User
    },
  }
}
```

Read what the schema produced. `listUsers` takes no arguments and returns `Promise<User[]>` because its response is an array of users. `getUser` takes `id: number` — from its `params` — and interpolates it into `/users/${id}`. `createUser` takes `body: User`, sends `method: "POST"` with the JSON header and a serialized body, and returns `Promise<User>`. Nobody wrote those signatures; the endpoints did.

## The types reach the caller

Generate the whole file and write a consumer that uses the client. This is the payoff the module has been building toward — a call site with full type checking against an API that was only ever described in a schema:

```console runnable
$ cat > build.ts <<'EOF'
import { readFileSync, mkdirSync, writeFileSync } from "node:fs"
import { parseSchema, emit } from "./codegen.ts"

const doc = parseSchema(readFileSync("api.schema.json", "utf8"))
mkdirSync("generated", { recursive: true })
writeFileSync("generated/api.ts", emit(doc))
console.log("wrote generated/api.ts")
EOF

$ tsx build.ts

$ cat > consumer.ts <<'EOF'
import { createClient } from "./generated/api.ts"

const api = createClient({ baseUrl: "https://example.test" })

export async function main() {
  const user = await api.getUser(1)
  console.log(user.name.toUpperCase())

  // @ts-expect-error getUser's id is a number, not a string
  await api.getUser("1")

  await api.createUser({ id: 2, name: "Ada" })
}
EOF
```

The `build.ts` run prints `wrote generated/api.ts`. Now type-check the consumer. The import keeps its `.ts` suffix because that is what `tsx` (and Node's type stripping) need at runtime, so the compiler needs `--allowImportingTsExtensions` to accept the explicit extension on a value import:

```console
$ tsc --noEmit --allowImportingTsExtensions consumer.ts
$ echo "exit: $?"
exit: 0
```

A clean exit, and every line of `consumer.ts` was checked against the generated types. `user.name` is known to be a string, so `.toUpperCase()` is allowed. The `// @ts-expect-error` line is *satisfied* — `getUser("1")` really is an error because `id` is a `number`, and the comment asserts that an error is expected; if generation ever produced a client where a string id was accepted, that line would stop erroring and the compiler would flag the now-pointless suppression. `createUser` accepts `{ id: 2, name: "Ada" }` because those are `User`'s required fields. The schema flowed into types, the types into a client, and the client into the caller — checked end to end, none of it typed by hand.

```quiz
id: emit-client-path
question: "The `getUser` endpoint has `\"path\": \"/users/{id}\"`. What does the emitter produce for the fetch URL?"
options:
  - text: "A template literal ``${base}/users/${id}`` — `replace(/\\{(\\w+)\\}/g, \"${$1}\")` rewrites each `{name}` placeholder into a `${name}` interpolation"
    correct: true
  - "The string `\"/users/{id}\"` with `{id}` left as a literal"
  - "`base + \"/users/\" + id` built by string concatenation"
  - "A call to a path-building helper imported at runtime"
explain: "The regex replaces every `{name}` with `${name}`, and the whole path is wrapped in backticks against `base`, so the generated code interpolates the `id` argument into the URL."
```

```quiz
id: emit-client-return
question: "Why does `listUsers` return `Promise<User[]>` while `getUser` returns `Promise<User>`?"
options:
  - text: "The return type is `Promise<tsType(response)>`; `listUsers`'s response is an array of `User` refs, `getUser`'s is a single `User` ref"
    correct: true
  - "List operations always return arrays by convention in the generator"
  - "The method name ending in `s` makes it an array"
  - "`getUser` takes a parameter, so its return is unwrapped"
explain: "The emitter wraps `Promise<>` around `tsType(ep.response)`. `listUsers` has an `array`/`items` response that renders as `User[]`; `getUser` has a `$ref` response that renders as `User`."
```

```mistakes
- **Trusting `(await res.json()) as User` at runtime.** The cast tells the compiler the body is a `User`; it does not check that the server actually sent one. The generated types are only as true as the server's conformance to the schema. For untrusted responses, validate the parsed JSON with the same Zod schemas before handing it back — the next lesson and [[runtime-validation]] cover where that seam belongs.
- **Leaving path placeholders unescaped.** If the rewrite misses a `{id}`, the generated URL contains a literal `{id}` and every request hits the wrong path. Test the path rewrite against a route with a parameter; it is the one piece of string munging that silently produces a working-looking client that calls nonexistent URLs.
- **Emitting a body for a GET.** The emitter adds the JSON header and `JSON.stringify(body)` only when the endpoint declares a `body`. Add them unconditionally and you generate GET requests with bodies, which many servers reject. Gate request-shaping on what the schema says the endpoint takes.
- **Reaching for `@ts-expect-error` to silence a real mismatch.** In the consumer it documents an *intended* error in a teaching example. In your own code, a suppression over a genuine type error from a generated client is hiding a schema-vs-usage bug; fix the call or the schema instead.
```

```task
id: emit-client-method
title: Emit a typed client method
goal: |
  Work in `~/lab/codegen/emitting-a-client-task`. Create `client.ts` that exports `emitMethod(ep)` for a single endpoint `ep` with fields `operationId`, `method`, `path`, optional `params` (a record of name to a `{ type }` or `{ $ref }` node), optional `body` (a node), and `response` (a node). Return the generated method as a string whose first line is:

  `async <operationId>(<args>): Promise<<returnType>> {`

  where `<args>` lists each param as `name: tsType(node)` followed by `body: tsType(bodyNode)` when there is a body, and `<returnType>` is `tsType(response)`. You will need a `tsType` helper (reuse the one from the type emitter). You do not have to emit the full fetch body — the checks look only at the signature line and the interpolated path.

  Also export `pathToUrl(path)` that rewrites `{name}` placeholders into `${name}` interpolations and returns the path portion (for `/users/{id}`, return the string `/users/${id}`).
setup: |
  mkdir -p /home/learner/lab/codegen/emitting-a-client-task
hints:
  - "`pathToUrl` is `path.replace(/\\{(\\w+)\\}/g, \"${$1}\")`."
  - "Build the args array: push `${p}: ${tsType(node)}` for each param, then `body: ${tsType(ep.body)}` if `ep.body` exists; join with `, `."
  - "The first line is `` `async ${ep.operationId}(${args.join(\", \")}): Promise<${tsType(ep.response)}> {` ``."
checks:
  - name: a path placeholder becomes an interpolation
    run: 'cd /home/learner/lab/codegen/emitting-a-client-task && printf ''import { pathToUrl } from "./client.ts"\nconsole.log(pathToUrl("/users/{id}"))\n'' > _probe.ts && tsx _probe.ts'
    expect: "/users/${id}"
  - name: the method signature types its param and return
    run: 'cd /home/learner/lab/codegen/emitting-a-client-task && printf ''import { emitMethod } from "./client.ts"\nconst out = emitMethod({ operationId: "getUser", method: "GET", path: "/users/{id}", params: { id: { type: "integer" } }, response: { $ref: "#/$defs/User" } })\nconsole.log(String(out.includes("async getUser(id: number): Promise<User>")))\n'' > _probe2.ts && tsx _probe2.ts'
    expect: "true"
solution: |
  cd ~/lab/codegen/emitting-a-client-task
  cat > client.ts <<'EOF'
  type TypeNode =
    | { $ref: string }
    | { type: "array"; items: TypeNode }
    | { type: "integer" | "number" | "string" | "boolean" }

  function tsType(node: TypeNode): string {
    if ("$ref" in node) return node.$ref.split("/").pop() as string
    if (node.type === "array") return `${tsType(node.items)}[]`
    if (node.type === "integer" || node.type === "number") return "number"
    return node.type
  }

  export function pathToUrl(path: string): string {
    return path.replace(/\{(\w+)\}/g, "${$1}")
  }

  interface Endpoint {
    operationId: string
    method: string
    path: string
    params?: Record<string, TypeNode>
    body?: TypeNode
    response: TypeNode
  }

  export function emitMethod(ep: Endpoint): string {
    const args: string[] = []
    if (ep.params) {
      for (const [p, node] of Object.entries(ep.params)) args.push(`${p}: ${tsType(node)}`)
    }
    if (ep.body) args.push(`body: ${tsType(ep.body)}`)
    const ret = tsType(ep.response)
    return `async ${ep.operationId}(${args.join(", ")}): Promise<${ret}> {`
  }
  EOF
  printf 'import { pathToUrl } from "./client.ts"\nconsole.log(pathToUrl("/users/{id}"))\n' > _probe.ts
  tsx _probe.ts
```
