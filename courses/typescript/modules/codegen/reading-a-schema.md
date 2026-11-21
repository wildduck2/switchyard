---
id: reading-a-schema
title: "Reading a schema"
summary: "Before a generator can write a line of TypeScript, it has to turn the schema file, untrusted JSON text on disk, into a value that it can walk with confidence. The safe way is to parse the text against a model that rejects anything malformed at once. This lesson builds that model with Zod, so the recursive type nodes, the object definitions and the endpoints become a typed `SchemaDoc`. It also shows a broken schema rejected with the exact path of the bad field."
minutes: 26
objectives:
  - "Load a schema file from disk and parse its JSON text into a plain value"
  - "Describe the shape of the schema as a Zod model of type nodes, object definitions and endpoints"
  - "Use `z.lazy` to express a type node that refers to itself"
  - "Validate the parsed value, so that a malformed schema fails loudly instead of producing broken code"
  - "Choose between `parse`, which throws, and `safeParse`, which returns a result, and print readable errors from the issues"
sources:
  - title: "JSON Schema: the type keyword"
    url: https://json-schema.org/understanding-json-schema/reference/type
  - title: "Zod: defining schemas"
    url: https://zod.dev/api
  - title: "Zod: recursive types with z.lazy"
    url: https://zod.dev/api#recursive-objects
resources:
  - title: "OpenAPI: the Schema Object"
    url: https://spec.openapis.org/oas/latest.html#schema-object
    kind: reference
    note: "How a real specification describes a data shape. The `$defs`, `properties` and `required` keywords that this lesson parses are the part of JSON Schema that OpenAPI builds on."
  - title: "Zod: error handling and issues"
    url: https://zod.dev/error-customization
    kind: docs
    note: "The `issues` array that a failed parse carries, each issue with a `path` and a `message`. The loader formats each one into a readable line."
---

## The schema is untrusted text until you parse it

A schema file is bytes on disk. `readFileSync` gives you a string, and `JSON.parse` turns that string into a plain JavaScript value of type `any`. At that point TypeScript knows nothing about its shape. `doc.endpoints` is `any`, and so is `doc.$defs.User.properties`. A mistake in the file, such as a missing `properties` or a `"type": "int"` that should be `"integer"`, passes straight through to the part of the generator that reads it. It fails there, with a confusing error far from the cause.

The fix is to validate the parsed value against a model the moment it is loaded. [[runtime-validation]] covers this habit with Zod, and a generator is where it pays off most, because its input is a file that people edit by hand. Parse the schema against a model and two good things happen at once. A malformed schema is rejected at the door with a precise message, and everything after it receives a typed `SchemaDoc` instead of `any`.

## Modeling a type node that refers to itself

The hard part of the model is the *type node*, the small `{ "type": "..." }` or `{ "$ref": "..." }` object that appears for every property, for the `items` of every array and for the `response` of every endpoint. It is recursive, because the `items` of an array is itself a type node, which might be another array. Zod expresses a schema that refers to itself with `z.lazy`, which builds the inner schema only when a value is checked, so the definition can mention itself.

A recursive schema cannot infer its own type. So the TypeScript type `TypeNode` is written by hand, and the Zod schema is annotated with it as `z.ZodType<TypeNode>`.

```console runnable
$ mkdir -p ~/lab/codegen/reading

$ cd ~/lab/codegen/reading

$ cat > codegen.ts <<'EOF'
import { z } from "zod"

// A type node is a $ref to a named definition, an array or a leaf type.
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

// Parse untrusted JSON text into a typed SchemaDoc. Throws on a bad schema.
export function parseSchema(text: string): SchemaDoc {
  return SchemaDoc.parse(JSON.parse(text))
}
EOF

$ tsc --noEmit codegen.ts
```

These commands print nothing, so the model type-checks. Read it from the bottom up.

- `SchemaDoc` is an object with `$defs`, a record from an entity name to an `ObjectDef`, and `endpoints`, an array of `Endpoint`.
- An `ObjectDef` has the literal type `"object"`, a `required` list that defaults to an empty array when the file leaves it out, and `properties`, which maps each field name to a `TypeNode`.
- An `Endpoint` names its `operationId`, `method` and `path`. It has optional `params` and `body`, and a required `response`.
- Every place where a type appears, it is the recursive `TypeNode`.

The `z.infer` line derives the static type from the schema, so `SchemaDoc` the type and `SchemaDoc` the schema stay in step. Change the model and the type follows.

`parseSchema` is the whole public surface for loading. Text goes in and a validated `SchemaDoc` comes out, or an exception is thrown for anything malformed.

## Reading the entities and endpoints back

With the model in place, loading a real schema and listing what it holds takes a few lines. `load.ts` reads a schema file, validates it and prints the names of the entities and the endpoints.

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

$ cat > load.ts <<'EOF'
import { readFileSync } from "node:fs"
import { SchemaDoc } from "./codegen.ts"

const file = process.argv[2] ?? "api.schema.json"
const result = SchemaDoc.safeParse(JSON.parse(readFileSync(file, "utf8")))

if (!result.success) {
  console.log(`invalid schema (${file}):`)
  for (const issue of result.error.issues) {
    console.log(`  ${issue.path.join(".") || "(root)"}: ${issue.message}`)
  }
  process.exit(1)
}

const doc = result.data
console.log(`types: ${Object.keys(doc.$defs).join(", ")}`)
console.log(`endpoints: ${doc.endpoints.map((e) => e.operationId).join(", ")}`)
EOF

$ tsx load.ts
types: User, Post
endpoints: listUsers, getUser, createUser
```

`load.ts` reads the file named on the command line, or `api.schema.json` when there is none. It calls `safeParse` and not `parseSchema`, so it can report problems itself instead of letting an exception escape. The run prints two lines.

- `types: User, Post` lists the keys of `$defs`, in the order of the file.
- `endpoints: listUsers, getUser, createUser` lists the `operationId` of each endpoint.

On success `result.data` is the typed `SchemaDoc`, so `doc.$defs` and `doc.endpoints` are typed too, and `e.operationId` is known to be a `string` with no cast.

## A broken schema fails with a location

When a parse fails, each issue in `result.error.issues` carries a `path` and a `message`. The `path` is an array of keys from the root to the bad value, and joining it with dots turns it into a readable location. `bad.schema.json` gives `id` the type `"int"`, which is not one of the leaf types that the model allows.

```console runnable
$ cat > bad.schema.json <<'EOF'
{
  "$defs": {
    "User": {
      "type": "object",
      "required": ["id"],
      "properties": {
        "id": { "type": "int" }
      }
    }
  },
  "endpoints": []
}
EOF

$ tsx load.ts bad.schema.json; echo "exit $?"
invalid schema (bad.schema.json):
  $defs.User.properties.id: Invalid input
exit 1
```

- `invalid schema (bad.schema.json):` is the header that `load.ts` prints before the issues.
- `$defs.User.properties.id: Invalid input` is the one issue. The path points straight at the field that is wrong. The message is the generic `Invalid input`, because `id` is checked against the `TypeNode` union, and its value matched none of the three branches. Zod reports that as a single issue with the code `invalid_union` on the whole node, not as a complaint about the `type` key.
- `exit 1` is the exit status. `load.ts` calls `process.exit(1)`, so a build step that runs it stops instead of generating code from a broken schema.

That is the reason to validate before generating. The failure lands on the schema, in the terms of the schema, and not fifty lines deep in the emitter.

```quiz
id: read-lazy
question: "Why does the `TypeNode` schema use `z.lazy(() => ...)` instead of defining the union directly?"
options:
  - text: "A type node is recursive, because the `items` of an array is itself a type node, and `z.lazy` builds the inner schema later, so the definition can refer to itself"
    correct: true
  - "`z.lazy` makes validation faster, because it caches each result"
  - "`z.lazy` is required by every schema that uses `z.union`, because a union is built in two passes"
  - "`z.lazy` lets the schema run before Zod is imported, because it delays the import"
explain: "A schema that refers to itself cannot be built eagerly, because it would need itself before it exists. `z.lazy` wraps the definition in a function that runs only when a value is checked, and that breaks the cycle."
```

```quiz
id: read-safeparse
question: "Why does `load.ts` use `safeParse` instead of `parseSchema`, which calls `.parse`?"
options:
  - text: "`safeParse` returns a result object instead of throwing, so the loader can read `result.error.issues` and print a readable location for each problem"
    correct: true
  - "`safeParse` validates more strictly than `.parse`, because it also checks the types"
  - "`safeParse` is faster, because it skips building the typed value"
  - "`.parse` cannot validate a recursive schema, because it builds every branch eagerly"
explain: "Both validate in the same way. `.parse` throws a `ZodError` on failure. `safeParse` returns `{ success: false, error }`, which lets the loader format the issues itself and exit cleanly instead of unwinding an exception."
```

```mistakes
- **Trusting `JSON.parse` to give you a shape.** `JSON.parse` returns `any`. It checks that the text is valid JSON, not that it matches your model. Without a validation pass, a misspelled key or a wrong type reaches the emitter as `undefined` and fails somewhere unhelpful. Validate at the boundary.
- **Letting a recursive schema infer its own type.** Drop the `z.ZodType<TypeNode>` annotation and `tsc` reports TS7022, `'TypeNode' implicitly has type 'any' because it does not have a type annotation and is referenced directly or indirectly in its own initializer`, and TS7024 for the function inside `z.lazy`. Write the type by hand and annotate the schema with it.
- **Throwing from the top-level loader.** A generator that a build runs should fail with a clear message and a non-zero exit, not with the stack trace of an unhandled `ZodError`. Use `safeParse` at the entry point and format the issues. Keep the throwing `parse` for inner code where something catches the exception.
- **Printing the `path` of an issue as it is.** `issue.path` is an array such as `["$defs", "User", "properties", "id"]`. Printed raw it is noise, and joined with dots it is a location that a person can find. Join it, and fall back to `(root)` when it is empty.
```

## Practice

```task
id: read-parse-roundtrip
title: Parse a schema and read it back
goal: |
  Work in `~/lab/codegen/reading-task`. Write `schema.ts`, which imports
  `z` from `zod` and has three exports.

  - A Zod schema `Doc` for a document with `$defs` and `endpoints`.
    `$defs` is a record from a string to an object with a `required`
    string array that defaults to `[]` and a `properties` record from a
    string to `{ type: string }`. `endpoints` is an array of objects with
    `operationId: string`.
  - `type Doc = z.infer<typeof Doc>`.
  - `entityNames(text: string): string`, which parses the JSON `text`
    with `Doc.parse` and returns the keys of `$defs` joined with `", "`.

  Keep the type nodes simple here. `{ type: z.string() }` is enough,
  because this task practices the round trip of parsing and reading, not
  the full recursive node.

  Each check writes a probe and runs it with `tsx`. The first passes a
  document with the entities `User` and `Post` to `entityNames` and
  expects `User, Post`. The second passes a document with no `$defs` to
  `Doc.safeParse` and expects `rejected`.
setup: |
  mkdir -p /home/learner/lab/codegen/reading-task
hints:
  - "`z.record(z.string(), z.object({ ... }))` models `$defs`, and `required` gets a `.default([])`."
  - "`entityNames` parses the text and then runs `return Object.keys(doc.$defs).join(\", \")`."
  - "Export `Doc` and `entityNames` so the probe can import them."
checks:
  - name: reads the entity names out of a parsed schema
    run: 'cd /home/learner/lab/codegen/reading-task && printf ''import { entityNames } from "./schema.ts"\nconst text = JSON.stringify({ $defs: { User: { properties: { id: { type: "integer" } } }, Post: { properties: { id: { type: "integer" } } } }, endpoints: [] })\nconsole.log(entityNames(text))\n'' > _probe.ts && tsx _probe.ts'
    expect: "User, Post"
  - name: a malformed schema is rejected
    run: 'cd /home/learner/lab/codegen/reading-task && printf ''import { Doc } from "./schema.ts"\nconst bad = JSON.stringify({ endpoints: [] })\nconsole.log(Doc.safeParse(JSON.parse(bad)).success ? "ok" : "rejected")\n'' > _probe2.ts && tsx _probe2.ts'
    expect: "rejected"
solution: |
  cd ~/lab/codegen/reading-task
  cat > schema.ts <<'EOF'
  import { z } from "zod"

  const ObjectDef = z.object({
    required: z.array(z.string()).default([]),
    properties: z.record(z.string(), z.object({ type: z.string() })),
  })

  export const Doc = z.object({
    $defs: z.record(z.string(), ObjectDef),
    endpoints: z.array(z.object({ operationId: z.string() })),
  })
  export type Doc = z.infer<typeof Doc>

  export function entityNames(text: string): string {
    const doc = Doc.parse(JSON.parse(text))
    return Object.keys(doc.$defs).join(", ")
  }
  EOF
  printf 'import { entityNames } from "./schema.ts"\nconst text = JSON.stringify({ $defs: { User: { properties: { id: { type: "integer" } } }, Post: { properties: { id: { type: "integer" } } } }, endpoints: [] })\nconsole.log(entityNames(text))\n' > _probe.ts
  tsx _probe.ts
```
