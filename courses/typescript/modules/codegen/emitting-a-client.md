---
id: emitting-a-client
title: "Emitting a client"
summary: "The endpoints are where generation earns its keep. Each endpoint becomes a typed async method whose parameters, URL and return type all come from the schema, so a caller gets completion and compile-time checks for an API that nobody typed by hand. This lesson extends the emitter to walk the endpoints. Path parameters become function arguments, `{id}` placeholders become template interpolations and the response node becomes a `Promise<T>`. Then it writes the full generated file and type-checks a consumer of the client, to show the generated types reaching the call site."
minutes: 28
objectives:
  - "Turn an endpoint into an async method whose parameters come from its `params` and `body`"
  - "Interpolate path placeholders such as `{id}` into a template literal against a base URL"
  - "Render the response node as the `Promise<T>` return type of the method"
  - "Assemble the banner, the interfaces and the client into one generated file with an `emit` function"
  - "Type-check a consumer of the generated client to confirm that the types reach the call site"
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
    note: "A real typed client library. It takes the same idea of one typed call for each path and method much further, with typed query parameters, request bodies and responses, but the shape is the one that this lesson emits."
  - title: "TypeScript: type assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
    kind: docs
    note: "The generated client ends each method with `(await res.json()) as User`. `res.json()` returns `any`, and the cast asserts the generated type without a check. The mistakes below cover why that matters."
---

## An endpoint becomes a typed method

The types are the easy half. The endpoints are where a generated client turns a line of schema into working, typed code. Each endpoint carries everything that a method needs, an `operationId` for the name, a `method` and a `path` for the request, optional `params` and `body` for the arguments and a `response` for the return type. The emitter reads those and prints an `async` method.

Three small translations do the work.

- The parameters come from `params`, where each entry becomes a typed argument, and from `body`, which becomes one more argument. Both go through the same `tsType` that the interfaces used.
- The URL is the `path` with every `{name}` placeholder rewritten to a `${name}` interpolation, inside a template literal that starts with `base`.
- The return type is `Promise<...>` around `tsType(response)`.

`codegen.ts` is the type emitter from the last lesson plus `emitClient`, `BANNER` and an `emit` function that joins them.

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

export const BANNER = "// GENERATED by generate.ts. Do not edit by hand."

export function emit(doc: SchemaDoc): string {
  return [BANNER, "", emitTypes(doc), "", emitClient(doc), ""].join("\n")
}
EOF

$ tsc --noEmit codegen.ts
```

These commands print nothing, so the emitter type-checks. Most of `emitClient` pushes fixed lines of text. These are the lines that do the work.

- The `params` loop pushes `name: type` for each parameter, and a `body` adds `body: type` after them.
- `url` builds the template literal as a string. `ep.path.replace(/\{(\w+)\}/g, "${$1}")` turns `/users/{id}` into `/users/${id}`. In the replacement, `$1` is the name captured inside the braces, and the `${` and `}` around it are plain characters, because the replacement is an ordinary string and not a template literal. The backticks and `${base}` are added around the result.
- `init` starts with the `method`. Only an endpoint with a `body` adds the JSON `content-type` header and `body: JSON.stringify(body)`.
- The `throw` line is built by joining plain strings, so `${res.status}` lands in the output as written. Inside a template literal it would be filled in while the generator runs, where `res` does not exist.
- `emit` puts `BANNER`, the interfaces and the client in one string, with a blank line between the parts and a newline at the end.

`show.ts` prints either half of the output, so the client can be read on its own.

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

Read what the schema produced.

- `ClientOptions` holds the one setting that the client needs, `baseUrl`.
- `base` is the `baseUrl` with any trailing `/` removed, so `https://example.test/` and `https://example.test` build the same URLs.
- `listUsers` takes no arguments and returns `Promise<User[]>`, because its response is an array of users.
- `getUser` takes `id: number` from its `params` and interpolates it into `/users/${id}`.
- `createUser` takes `body: User`, sends `method: "POST"` with the JSON header and the serialized body, and returns `Promise<User>`.
- Each method throws an `Error` whose message is the status code when `res.ok` is false.

Nobody wrote those signatures. The endpoints did.

## The types reach the caller

`build.ts` writes the whole file to `generated/api.ts`, and `consumer.ts` uses the client. This is the payoff that the module has been building toward, a call site with full type checks against an API that was only ever described in a schema.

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
wrote generated/api.ts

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

$ tsc --noEmit --allowImportingTsExtensions consumer.ts

$ echo "exit $?"
exit 0
```

`tsx build.ts` prints `wrote generated/api.ts`, and that file is the one that the first lesson showed. The import in `consumer.ts` keeps its `.ts` extension, because `tsx` and the type stripping in Node need it at runtime. So `tsc` needs `--allowImportingTsExtensions` to accept the extension on a value import. The `tsc` line prints nothing, and `exit 0` means that every line of `consumer.ts` was checked against the generated types.

- `user.name` is known to be a `string`, so `.toUpperCase()` is allowed.
- The `// @ts-expect-error` line is satisfied. `getUser("1")` really is an error, because `id` is a `number`, and the comment says that an error is expected there. If the generator ever produced a client that accepted a string id, that line would stop being an error, and `tsc` would report TS2578, `Unused '@ts-expect-error' directive`.
- `createUser` accepts `{ id: 2, name: "Ada" }`, because `id` and `name` are the required fields of `User`, and `email` is optional.

The schema flowed into types, the types into a client and the client into the caller. All of it was checked end to end, and none of it was typed by hand.

```quiz
id: emit-client-path
question: "The `getUser` endpoint has `\"path\": \"/users/{id}\"`. What does the emitter produce for the fetch URL?"
options:
  - text: "A template literal ``${base}/users/${id}``, because `replace(/\\{(\\w+)\\}/g, \"${$1}\")` rewrites each `{name}` placeholder into a `${name}` interpolation"
    correct: true
  - "The string `\"/users/{id}\"` with `{id}` left in it, because the path is copied as it is"
  - "`base + \"/users/\" + id`, because the emitter builds every URL by concatenation"
  - "A call to a path helper imported at runtime, because the generated file cannot build strings itself"
explain: "The regex replaces every `{name}` with `${name}`, and the whole path is wrapped in backticks after `${base}`, so the generated code interpolates the `id` argument into the URL."
```

```quiz
id: emit-client-return
question: "Why does `listUsers` return `Promise<User[]>` while `getUser` returns `Promise<User>`?"
options:
  - text: "The return type is `Promise<tsType(response)>`, because the emitter reads it from the response node, and `listUsers` has an array of `User` refs there while `getUser` has one `User` ref"
    correct: true
  - "List operations always return arrays, because the generator follows a naming convention"
  - "A method name that ends in `s` returns an array, because the emitter reads the plural"
  - "`getUser` takes a parameter, because a parameter unwraps the array in the return type"
explain: "The emitter wraps `Promise<...>` around `tsType(ep.response)`. `listUsers` has an `array` response with `items`, which renders as `User[]`. `getUser` has a `$ref` response, which renders as `User`."
```

```mistakes
- **Trusting `(await res.json()) as User` at runtime.** The cast tells the compiler that the body is a `User`. It does not check that the server sent one. The generated types are only as true as the server is to the schema. For untrusted responses, validate the parsed JSON with a Zod schema before handing it back. The last lesson of this module puts that check in a hand-written layer, and [[runtime-validation]] covers it in depth.
- **Missing a path placeholder.** If the rewrite misses a `{id}`, the generated URL contains a literal `{id}`, and every request goes to the wrong path. The client still compiles and looks fine, which makes the rewrite the one piece of string handling to test against a route with a parameter.
- **Emitting a body for a GET.** The emitter adds the JSON header and `JSON.stringify(body)` only when the endpoint declares a `body`. Add them to every method and each GET fails before it is sent, because `fetch` rejects it with `TypeError: Request with GET/HEAD method cannot have body.` Shape the request from what the schema says the endpoint takes.
- **Reaching for `@ts-expect-error` to silence a real mismatch.** In `consumer.ts` it marks an error that the example wants. In your own code, a suppression over a real type error from a generated client hides a bug where the call and the schema disagree. Fix the call or the schema instead.
```

## Practice

```task
id: emit-client-method
title: Emit a typed client method
goal: |
  Work in `~/lab/codegen/emitting-a-client-task`. Write `client.ts` with
  two exports.

  - `emitMethod(ep)` takes one endpoint `ep` with the fields
    `operationId`, `method` and `path`, an optional `params` record from
    a name to a `{ type }` or `{ $ref }` node, an optional `body` node and
    a `response` node. It returns the generated method as a string whose
    first line is `async <operationId>(<args>): Promise<<returnType>> {`.
    `<args>` lists each param as `name: tsType(node)`, followed by
    `body: tsType(bodyNode)` when there is a body, and `<returnType>` is
    `tsType(response)`. You need a `tsType` helper, and the one from the
    type emitter works. Returning the first line alone is enough, because
    the checks look only at the signature.
  - `pathToUrl(path)` rewrites each `{name}` placeholder into a `${name}`
    interpolation and returns the path. For `/users/{id}` it returns the
    string `/users/${id}`.

  Each check writes a probe and runs it with `tsx`. The first prints
  `pathToUrl("/users/{id}")` and expects `/users/${id}`. The second emits
  a `getUser` method with an integer `id` param and a `User` response,
  and prints `true` when the output contains
  `async getUser(id: number): Promise<User>`.
setup: |
  mkdir -p /home/learner/lab/codegen/emitting-a-client-task
hints:
  - "`pathToUrl` is `path.replace(/\\{(\\w+)\\}/g, \"${$1}\")`."
  - "Build the args array: push `${p}: ${tsType(node)}` for each param, then `body: ${tsType(ep.body)}` if `ep.body` exists, and join them with `, `."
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
