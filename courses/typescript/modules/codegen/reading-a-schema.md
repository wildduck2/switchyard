---
id: reading-a-schema
title: "Reading a schema"
summary: "Before a generator can emit a line of TypeScript it has to turn the schema file — untrusted JSON text on disk — into a value it can walk with confidence, and the safe way to do that is to parse it against a model that rejects anything malformed up front; this lesson builds that model with Zod so the schema's recursive type nodes, object definitions, and endpoints become a typed `SchemaDoc`, and shows the difference between a `parse` that throws on bad input and a `safeParse` that reports exactly which field was wrong."
minutes: 26
objectives:
  - "Load a schema file from disk and parse its JSON text into a plain value"
  - "Describe the schema's shape as a Zod model: recursive type nodes, object definitions, and endpoints"
  - "Use `z.lazy` to express a type node that refers to itself"
  - "Validate the parsed value so a malformed schema fails loudly instead of producing broken code"
  - "Choose between `parse` (throws) and `safeParse` (returns a result) and report readable errors from the issues"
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
    note: "How a real spec describes a data shape. The `$defs`/`properties`/`required` keywords this lesson parses are the JSON-Schema subset OpenAPI builds on."
  - title: "Zod: error handling and issues"
    url: https://zod.dev/error-customization
    kind: docs
    note: "The `.issues` array a failed parse carries — each with a `path` and a `message`. The loader formats these into one readable line per problem."
---

## The schema is untrusted text until you parse it

A schema file is just bytes on disk. `readFileSync` gives you a string; `JSON.parse` turns that string into a plain JavaScript value — an object graph of `any`. At that point TypeScript knows nothing about its shape: `doc.endpoints` is `any`, `doc.$defs.User.properties` is `any`, and a typo in the file (a missing `properties`, a `"type": "int"` that should be `"integer"`) sails straight through to the part of the generator that tries to read it, where it fails with a confusing error far from the cause.

The fix is to validate the parsed value against a model the moment it is loaded. The runtime-validation module built exactly this habit with Zod — see [[runtime-validation]] — and a generator is where it pays off most, because the input is a file a human edits by hand. Parse the schema against a model and two good things happen at once: a malformed schema is rejected at the door with a precise message, and everything downstream receives a fully *typed* `SchemaDoc` instead of `any`.

## Modelling a type node that refers to itself

The hard part of the model is the *type node* — the little `{ "type": "..." }` or `{ "$ref": "..." }` object that appears for every property, every array's `items`, every endpoint's `response`. It is recursive: an array's `items` is itself a type node, which might be another array. Zod expresses a self-referential schema with `z.lazy`, which defers building the inner schema until it is needed, so the definition can mention itself.

We write the TypeScript type by hand and annotate the Zod schema with it (`z.ZodType<TypeNode>`), because a recursive schema cannot infer its own type.

```console runnable
$ mkdir -p ~/lab/codegen/reading

$ cd ~/lab/codegen/reading

$ cat > codegen.ts <<'EOF'
import { z } from "zod"

// A JSON-Schema type node: a $ref to a named definition, an array, or a leaf type.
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

// Parse untrusted JSON text into a validated, typed model (throws on a bad schema).
export function parseSchema(text: string): SchemaDoc {
  return SchemaDoc.parse(JSON.parse(text))
}
EOF
```

Read the model from the bottom up. `SchemaDoc` is an object with `$defs` (a record from entity name to `ObjectDef`) and `endpoints` (an array of `Endpoint`). An `ObjectDef` has a literal `"object"` type, a `required` list that defaults to empty when absent, and `properties` mapping each field name to a `TypeNode`. An `Endpoint` names its `operationId`, `method`, and `path`, with optional `params` and `body` and a required `response`. Every place a type appears, it is the recursive `TypeNode`. The `z.infer` line hands back the static type for free, so `SchemaDoc` the type and `SchemaDoc` the schema stay in lockstep — change the model and the type follows.

`parseSchema` is the whole public surface for loading: text in, validated `SchemaDoc` out, an exception on anything malformed.

## Reading the entities and endpoints back

With the model in place, loading a real schema and asking it what it contains is a few lines. Write the schema file and a small reader:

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
```

`load.ts` uses `safeParse` rather than `parseSchema` so it can report problems itself instead of letting an exception escape. On success `result.data` is the typed `SchemaDoc`, so `doc.$defs` and `doc.endpoints` are fully typed — `e.operationId` is known to be a string, no casts. Run it:

```console
$ tsx load.ts
types: User, Post
endpoints: listUsers, getUser, createUser
```

Each `issue` in a failed parse carries a `path` (an array of keys from the root to the offending value) and a `message`. Joining the path with dots turns it into a readable location. Point the loader at a broken schema — one whose `id` claims `"type": "int"`, which is not one of the leaf types the model allows — and the recursive `TypeNode` union rejects it with the exact path:

```console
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

$ tsx load.ts bad.schema.json
invalid schema (bad.schema.json):
  $defs.User.properties.id: Invalid input
$ echo "exit: $?"
exit: 1
```

The message points straight at `$defs.User.properties.id` — the one field that is wrong — and the loader exits non-zero, so a build step that calls it will stop rather than generate code from a broken schema. That is the entire reason to validate before generating: the failure lands on the schema, in the schema's own terms, not fifty lines deep in the emitter.

```quiz
id: read-lazy
question: "Why does the `TypeNode` schema use `z.lazy(() => ...)` instead of defining the union directly?"
options:
  - text: "A type node is recursive — an array's `items` is itself a type node — and `z.lazy` defers building the inner schema so the definition can refer to itself"
    correct: true
  - "`z.lazy` makes validation faster by caching results"
  - "`z.lazy` is required for any schema that uses `z.union`"
  - "`z.lazy` lets the schema be used before zod is imported"
explain: "A self-referential schema cannot be built eagerly — it would need itself before it exists. `z.lazy` wraps the definition in a thunk that is only evaluated when a value is validated, breaking the cycle."
```

```quiz
id: read-safeparse
question: "Why does `load.ts` use `safeParse` instead of `parseSchema` (which calls `.parse`)?"
options:
  - text: "`safeParse` returns a result object instead of throwing, so the loader can read `result.error.issues` and print a readable location for each problem"
    correct: true
  - "`safeParse` validates more strictly than `.parse`"
  - "`safeParse` is faster because it skips building the typed value"
  - "`.parse` cannot validate a recursive schema"
explain: "Both validate identically. `.parse` throws a `ZodError` on failure; `safeParse` returns `{ success: false, error }`, which lets the loader format the issues itself and exit cleanly instead of unwinding an exception."
```

```mistakes
- **Trusting `JSON.parse` to give you a shape.** `JSON.parse` returns `any`; it checks that the text is valid JSON, not that it matches your schema. Without a validation pass, a misspelled key or a wrong type reaches the emitter as `undefined` and fails somewhere unhelpful. Validate at the boundary.
- **Letting a recursive schema infer its own type.** `z.lazy` needs the explicit `z.ZodType<TypeNode>` annotation and a hand-written `TypeNode` type; without them TypeScript reports a circular-reference error or infers `any`. Write the type, annotate the schema.
- **Throwing from the top-level loader.** A generator invoked from a build should fail with a clear message and a non-zero exit, not an unhandled `ZodError` stack trace. Use `safeParse` at the entry point and format the issues; keep the throwing `parse` for internal call sites where an exception is caught.
- **Formatting an issue's `path` as-is.** `issue.path` is an array like `["$defs", "User", "properties", "id"]`. Printed raw it is noise; joined with dots it is a location a human can jump to. Join it, and fall back to `(root)` when it is empty.
```

```task
id: read-parse-roundtrip
title: Parse a schema and read it back
goal: |
  Work in `~/lab/codegen/reading-task`. Create `schema.ts` that imports `z` from `"zod"` and:

  - declares and exports a Zod schema `Doc` for a document with `$defs` (a record from string to an object that has a `required` string array defaulting to `[]` and a `properties` record from string to `{ type: string }`) and `endpoints` (an array of objects with `operationId: string`);
  - exports `type Doc = z.infer<typeof Doc>`;
  - exports `entityNames(text: string): string` that parses the JSON `text` with `Doc.parse`, then returns the keys of `$defs` joined with `", "`.

  Keep the type nodes simple here — `{ type: z.string() }` is enough; you are practising the parse-and-read round trip, not the full recursive node.
setup: |
  mkdir -p /home/learner/lab/codegen/reading-task
hints:
  - "`z.record(z.string(), z.object({ ... }))` models `$defs`; give `required` a `.default([])`."
  - "`entityNames` is: parse the text, then `return Object.keys(doc.$defs).join(\", \")`."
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
