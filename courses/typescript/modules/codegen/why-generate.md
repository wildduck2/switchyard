---
id: why-generate
title: "Why generate"
summary: "A server that describes its shapes and endpoints in a schema already holds the truth about its API. A hand-written `User` type and a hand-written client copy that truth, and the copy drifts as soon as the server changes. A code generator reads the schema and writes the types and the client from it, so they change when the schema changes. This lesson shows the schema that this module turns into TypeScript, the file that the module ends with and the cost of adding a generator to a build."
minutes: 22
objectives:
  - "Explain what a code generator is, a program that reads a schema and writes source code"
  - "See why a hand-written type and a hand-written client are a second copy of a truth that lives elsewhere"
  - "Judge when codegen is worth it and when it is overkill"
  - "Name the costs that a generator adds, a build step, generated files and a tool to maintain"
  - "Read the schema that this module turns into a typed client, and the file that it produces"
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
    note: "The format that most REST APIs use to describe themselves. A real generator reads it. This module reads a trimmed JSON Schema document of the same shape, so the parsing stays readable."
  - title: "TypeScript: everyday types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The type syntax that the generator writes, with interfaces, arrays and optional members. A quick look makes the generated file read as familiar."
---

## A generator is a program that writes code

A *code generator* is an ordinary program. Its input is a schema, a description of some data shapes and operations that a machine can read. Its output is source code, files that you commit and import like any other file. The generator reads the schema, walks through it and prints TypeScript text that matches it.

The reason to bother is drift. A backend with a REST API almost always describes that API somewhere, in an OpenAPI document, a JSON Schema file or a Protobuf definition. That description is the source of truth for what the API accepts and returns. If you then write a `User` interface and a `getUser` function by hand in the frontend, you have made a second copy of that truth. It is in a different language, kept by a different person and updated on a different schedule. The first time the server adds or renames a field, the hand-written copy is wrong. The compiler cannot tell, because it knows only your copy and not the server's.

Generation removes the second copy. You keep one source, the schema, and a command derives the types and the client from it. Change the schema, run the command again, and the types and the client change with it. The compiler now catches a mismatch, because the types that it checks against come from the same description that the server follows.

## The schema this module starts from

The input is a small JSON document. It has a set of named definitions under `$defs`, which is the JSON Schema keyword for named subschemas, and a list of `endpoints`. It describes two entities, `User` and `Post`, and three operations on users.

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

These commands print nothing. They create the folder and write the schema into it.

Each property names a JSON Schema type. It is `"integer"`, `"string"` or `"boolean"`, an `"array"` with an `items` node, or a `"$ref"` that points at one of the `$defs`. The `required` list says which properties must be present, so `email` on a `User` and `published` on a `Post` are optional.

An endpoint has five parts.

- `operationId` is the name of the function to generate.
- `method` and `path` are the HTTP verb and the route. The `{id}` in a path is a placeholder for an argument.
- `params` maps each argument name to a type node.
- `body` is an optional type node for the request body.
- `response` is the type node for what the call returns.

A type node in an endpoint is the same kind of node as a property. A real OpenAPI document holds much more, such as content types, status codes and references across files, and production tools such as openapi-typescript parse the whole specification. This trimmed shape keeps the parsing readable and is still recognizably JSON Schema.

## Where this module is going

By the end of the module, one command turns that schema into this file, with an interface for each entity and a typed client for the endpoints.

```ts
// GENERATED by generate.ts. Do not edit by hand.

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

Nobody typed `id: number` or `getUser(id: number): Promise<User>`. The generator read `"type": "integer"` and the `getUser` endpoint and wrote them. Add an entity to the schema and a new interface appears. Add an endpoint and a new method appears. Put a field in `required` and its `?` disappears. The types and the client cannot fall out of step with the schema, because the schema produces them. The fourth lesson builds this client line by line.

## When it earns its place, and when it does not

Generation is not free, so it is not always worth it. It earns its place in four cases.

- The schema is large or changes often.
- More than one consumer needs the same types, such as a web app, a mobile app and another server that calls the API.
- The API already publishes an OpenAPI or JSON Schema document that you can read directly.
- Drift between your types and the server is a bug that you keep paying for.

In those cases the generator pays back its setup many times over.

It is overkill when the surface is two endpoints and one shape that never change. Writing a `User` interface by hand there is less work than a generator, a build step and a file that nobody may edit. It is the wrong tool when there is no schema to read. If the truth lives only in the code of the server and is never written down, the generator has no input. You either write the types by hand or extract a schema first.

```quiz
id: why-gen-drift
question: "What problem does generating types and a client from a schema solve that writing them by hand does not?"
options:
  - text: "The types and the client are derived from the same schema that the server follows, so they cannot drift away from it the way a hand-written copy does"
    correct: true
  - "Generated code runs faster than hand-written code, because a generator optimizes what it writes"
  - "Generated code needs no type check, because the generator already knows the types"
  - "A schema can describe shapes that TypeScript cannot express, because JSON Schema is the larger language"
explain: "A hand-written type is a second copy of a truth that lives in the schema. Generation keeps one source and derives the rest, so a change to the schema changes the types, and the compiler catches a mismatch."
```

```quiz
id: why-gen-cost
question: "When is adding a code generator not worth it?"
options:
  - text: "When the API is a couple of stable endpoints with one shape, because writing the type by hand is less work than a generator, a build step and a file nobody may edit"
    correct: true
  - "Whenever the project already has a build step, because a second step slows every build"
  - "Whenever the API returns JSON, because JSON needs no types"
  - "Whenever more than one client uses the API, because each client needs its own types"
explain: "Codegen pays off on a schema that is large, changing or shared. For a tiny surface that never changes, its setup costs more than the hand-written types that it replaces."
```

```mistakes
- **Generating what you could write by hand in a minute.** A generator is machinery, with a build step, generated files and a tool to keep current. For two stable shapes that is more moving parts than the problem has. Reach for codegen when the schema is big, shared or changing.
- **Generating with no schema to read.** Codegen needs a source of truth that it can read, such as OpenAPI, JSON Schema or a database schema. If the only description of the API is the code of the server, there is nothing to read. Extract a schema first, or write the types by hand.
- **Treating generated files as editable.** The output is derived, like compiled JavaScript. Edit it and the change disappears the next time anyone regenerates. The later lessons give the generated file a banner and a drift check so that nobody is tempted.
- **Thinking the generator replaces understanding the types.** You still read, review and type-check the output. Generation writes the repetitive code, and you still need to know what `User[]` or `Promise<User>` means.
```

## Practice

```task
id: why-gen-read-schema
title: Read the schema as data
goal: |
  Work in `~/lab/codegen/intro`. The setup writes its own
  `api.schema.json` there, with two definitions under `$defs` and three
  `endpoints`. Write `count.ts`, which reads `api.schema.json` with
  `readFileSync` from `node:fs`, parses it with `JSON.parse` and prints
  one line with the number of definitions and the number of endpoints,
  in the form `2 types, 3 endpoints`.

  There is no generator yet. This task only reads the input as data, to
  show that the schema is a plain JSON document.

  The check runs `tsx count.ts` and expects `2 types, 3 endpoints`.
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
  - "`Object.keys(doc.$defs).length` counts the entities, and `doc.endpoints.length` counts the endpoints."
  - "Run it with `tsx count.ts`. `tsx` runs the file without a type check, so it needs no `@types/node`."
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
