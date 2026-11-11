---
id: why-generate
title: "Why generate"
summary: "When a server already describes its shapes and endpoints in a schema, hand-writing the matching TypeScript types and a client is copying a source of truth by hand — and every copy drifts the moment the server changes. Code generation reads that one schema and emits the types and the client from it, so they move in lockstep with the API; this lesson shows the schema this module turns into TypeScript, the generated result it is heading for, and the honest trade you make by adding a generator to your build."
minutes: 22
objectives:
  - "Explain what a code generator is: a program whose input is a schema and whose output is source code"
  - "See why a hand-written type plus a hand-written client is two copies of a truth that lives elsewhere"
  - "Judge when codegen earns its place against when it is overkill"
  - "Name the costs a generator adds: a build step, generated files, and a toolchain to maintain"
  - "Read the schema this module turns into a typed client, and the output it produces"
sources:
  - title: "openapi-typescript: generate TypeScript from OpenAPI"
    url: https://openapi-ts.dev/
  - title: "JSON Schema: what it is"
    url: https://json-schema.org/understanding-json-schema/about
  - title: "quicktype: types from sample data and schemas"
    url: https://quicktype.io/
resources:
  - title: "OpenAPI Specification"
    url: https://spec.openapis.org/oas/latest.html
    kind: reference
    note: "The format most REST APIs describe themselves in. A real generator reads this; the module reads a trimmed JSON-Schema source of the same shape so the parsing stays legible."
  - title: "TypeScript: everyday types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The type syntax the generator emits — interfaces, arrays, optional members. Worth a glance so the emitted output reads as familiar."
---

## A generator is a program that writes code

A **code generator** is an ordinary program. Its input is a *schema* — a machine-readable description of some shapes and operations — and its output is *source code*: files you commit and import like any other. Nothing magical happens. The generator reads the schema, walks it, and prints TypeScript text that matches it.

The reason to bother is drift. A backend that exposes a REST API almost always has a description of it somewhere — an OpenAPI document, a JSON-Schema file, a Protobuf definition. That description is the source of truth for what the API accepts and returns. If you then sit down and hand-write a `User` interface and a `getUser` function in your frontend, you have made a *second* copy of that truth, in a different language, maintained by a different person, updated on a different schedule. The first time the server adds a field or renames one, your hand-written copy is wrong and the compiler cannot tell, because it only knows about your copy, not the server's.

Generation removes the second copy. You keep one source — the schema — and derive the types and the client from it with a command. Change the schema, re-run the command, and the types and client change with it. The compiler now catches a mismatch, because the types it checks against were produced from the same description the server honors.

## The schema this module starts from

Here is the input. It is a small JSON document: a set of data definitions under `$defs` (the JSON-Schema keyword for named subschemas) and a list of `endpoints`. It describes two entities, `User` and `Post`, and three operations on users.

```console runnable
$ mkdir -p ~/lab/codegen/intro

$ cd ~/lab/codegen/intro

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
    {
      "operationId": "listUsers",
      "method": "GET",
      "path": "/users",
      "response": { "type": "array", "items": { "$ref": "#/$defs/User" } }
    },
    {
      "operationId": "getUser",
      "method": "GET",
      "path": "/users/{id}",
      "params": { "id": { "type": "integer" } },
      "response": { "$ref": "#/$defs/User" }
    },
    {
      "operationId": "createUser",
      "method": "POST",
      "path": "/users",
      "body": { "$ref": "#/$defs/User" },
      "response": { "$ref": "#/$defs/User" }
    }
  ]
}
EOF
```

Each property names a JSON-Schema type: `"integer"`, `"string"`, `"boolean"`, an `"array"` with an `items` subschema, or a `"$ref"` pointing at one of the `$defs`. The `required` list says which properties must be present. An endpoint has an `operationId` (the function name to generate), an HTTP `method` and `path`, optional `params` and `body`, and a `response` — each of those a type node the same as a property's. A real OpenAPI document is richer than this (content types, status codes, references across files), and production tools like openapi-typescript parse the whole specification. This trimmed shape keeps the parsing readable while staying recognizably JSON Schema.

## Where this module is going

By the end of the module, one command turns that schema into this file — interfaces for the entities and a typed client for the endpoints:

```ts
// GENERATED by generate.ts — do not edit by hand.

export interface User {
  id: number
  name: string
  email?: string
}

export interface Post {
  id: number
  authorId: number
  title: string
  published?: boolean
}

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
    // ...getUser and createUser
  }
}
```

Nobody typed `id: number` or `getUser(id: number): Promise<User>`. The generator read `"type": "integer"` and the `getUser` endpoint and emitted them. Add an entity to the schema and a new interface appears; add an endpoint and a new method appears; mark a field required and its `?` disappears. The types and the client cannot fall out of step with the schema, because they are produced from it.

## When it earns its place, and when it does not

Generation is not free, so it is not always worth it.

It earns its place when the schema is large or changes often, when more than one consumer needs the same types (a web app and a mobile app and a server-to-server client), when the API already publishes an OpenAPI or JSON-Schema document you can consume directly, and when a drift between your types and the server is a bug you keep paying for. In those cases the generator pays back its setup many times over.

It is overkill when the surface is two endpoints and one shape that never change — hand-writing a `User` interface there is less work than wiring up a generator, a build step, and a file nobody is allowed to edit. And it is the wrong tool when there is no schema to generate *from*: if the truth lives only in the server's code and is never written down, generation has nothing to read, and you are back to hand-writing (or extracting a schema first).

```quiz
id: why-gen-drift
question: "What problem does generating types and a client from a schema solve that hand-writing them does not?"
options:
  - text: "The types and client are derived from the same schema the server honors, so they cannot drift out of step with it the way a hand-written copy does"
    correct: true
  - "Generated code runs faster at runtime than hand-written code"
  - "Generated code does not need to be type-checked"
  - "A schema can describe shapes that TypeScript types cannot express"
explain: "A hand-written type is a second copy of a truth that lives in the schema. Generation keeps one source and derives the rest, so a schema change re-derives the types and the compiler catches the mismatch."
```

```quiz
id: why-gen-cost
question: "When is adding a code generator NOT worth it?"
options:
  - text: "When the API is a couple of stable endpoints with one shape — hand-writing the type is less work than a generator, a build step, and a no-edit file"
    correct: true
  - "Whenever the project uses a build step already"
  - "Whenever the API returns JSON"
  - "Whenever more than one client consumes the API"
explain: "Codegen pays off on large, evolving, or shared schemas. For a tiny stable surface its setup and ceremony cost more than the hand-written types it replaces."
```

```mistakes
- **Generating what you could hand-write in a minute.** A generator is machinery: a build step, generated files, a tool to keep current. For two stable shapes that is more moving parts than the problem has. Reach for codegen when the schema is big, shared, or changing.
- **Generating with no schema to generate from.** Codegen needs a source of truth it can read — OpenAPI, JSON Schema, a database schema. If the only description of the API is the server's handwritten code, there is nothing to consume; extract a schema first or hand-write.
- **Treating generated files as editable.** The output is a derived artifact, like compiled JavaScript. Edit it and your change vanishes the next time anyone regenerates. The later lessons give the generated file a banner and a drift check precisely so nobody is tempted.
- **Thinking the generator replaces understanding the types.** You still read, review, and type-check the output. Generation writes the boilerplate; it does not excuse you from knowing what `User[]` or `Promise<User>` means.
```

```task
id: why-gen-read-schema
title: Read the schema as data
goal: |
  Work in `~/lab/codegen/intro` (the schema you wrote above is there). Create `count.ts` that reads `api.schema.json` with `readFileSync` from `node:fs`, parses it with `JSON.parse`, and prints one line: the number of entity definitions under `$defs` and the number of `endpoints`, in the exact form `2 types, 3 endpoints`.

  No generator yet — this is just reading the input as data, to prove the schema is a plain JSON document.
setup: |
  mkdir -p /home/learner/lab/codegen/intro
  cat > /home/learner/lab/codegen/intro/api.schema.json <<'EOF'
  {
    "$defs": {
      "User": { "type": "object", "required": ["id"], "properties": { "id": { "type": "integer" } } },
      "Post": { "type": "object", "required": ["id"], "properties": { "id": { "type": "integer" } } }
    },
    "endpoints": [
      { "operationId": "listUsers", "method": "GET", "path": "/users", "response": { "type": "array", "items": { "$ref": "#/$defs/User" } } },
      { "operationId": "getUser", "method": "GET", "path": "/users/{id}", "response": { "$ref": "#/$defs/User" } },
      { "operationId": "createUser", "method": "POST", "path": "/users", "body": { "$ref": "#/$defs/User" }, "response": { "$ref": "#/$defs/User" } }
    ]
  }
  EOF
hints:
  - "`JSON.parse(readFileSync(\"api.schema.json\", \"utf8\"))` gives you a plain object."
  - "`Object.keys(doc.$defs).length` counts the entities; `doc.endpoints.length` counts the endpoints."
  - "Run it with `tsx count.ts` — the node globals exist at runtime, no `@types/node` needed."
checks:
  - name: counts the types and endpoints
    run: 'cd /home/learner/lab/codegen/intro && tsx count.ts'
    expect: "2 types, 3 endpoints"
solution: |
  cd ~/lab/codegen/intro
  cat > count.ts <<'EOF'
  import { readFileSync } from "node:fs"

  const doc = JSON.parse(readFileSync("api.schema.json", "utf8"))
  console.log(`${Object.keys(doc.$defs).length} types, ${doc.endpoints.length} endpoints`)
  EOF
  tsx count.ts
```
