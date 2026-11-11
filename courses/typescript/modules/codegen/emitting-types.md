---
id: emitting-types
title: "Emitting types"
summary: "With the schema parsed into a typed model, generating the TypeScript interfaces is a walk over it: map each JSON-Schema type node to a TypeScript type expression, turn each entity's properties into interface members with a `?` on the ones that are not required, and join the blocks into a string you can write to a file; this lesson builds that emitter one function at a time — the node-to-type mapping, then the interface printer — and type-checks the output it produces so you can see the generated file is real, valid TypeScript rather than text that merely looks right."
minutes: 26
objectives:
  - "Map a JSON-Schema type node to a TypeScript type expression, resolving `$ref` to the definition name"
  - "Translate `integer` and `number` to `number`, and render an array as `T[]`"
  - "Turn an object definition into an interface, marking non-required members optional with `?`"
  - "Assemble the emitted interfaces into one string with blank lines between blocks"
  - "Type-check the generated output to prove it is valid TypeScript, not just plausible text"
sources:
  - title: "TypeScript: object types and optional properties"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
  - title: "TypeScript: interfaces vs. type aliases"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
  - title: "JSON Schema: the $ref keyword"
    url: https://json-schema.org/understanding-json-schema/structuring#dollarref
resources:
  - title: "openapi-typescript: how it emits types"
    url: https://openapi-ts.dev/introduction
    kind: reference
    note: "A production generator that turns a whole OpenAPI document into one `.d.ts`. The emitter here is the same idea at a smaller scale: walk the schema, print type text."
  - title: "TypeScript: the Utility Types reference"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
    kind: reference
    note: "When you later want generated types a caller can reshape — `Partial<User>`, `Omit<User, \"id\">` — these are the building blocks the generated interfaces plug into."
---

## From a type node to a type expression

Every property, array element, and response in the schema is a *type node*. Emitting a type for one is a small recursive function: resolve a `$ref` to the name it points at, render an array as its element type followed by `[]`, collapse `integer` and `number` to TypeScript's single `number`, and pass `string` and `boolean` through unchanged.

The `$ref` values look like `"#/$defs/User"`; the TypeScript type is just the last path segment, `User`. A tiny helper pulls that out.

```console runnable
$ mkdir -p ~/lab/codegen/emitting-types

$ cd ~/lab/codegen/emitting-types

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

// Map one JSON-Schema type node to a TypeScript type expression.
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
EOF
```

`tsType` is four lines of decisions in order: a `$ref` becomes its name, an array recurses into its `items` and appends `[]`, the two integer-ish types fold to `number`, and the remaining leaf types (`string`, `boolean`) are already valid TypeScript, so the node's own `type` string is returned. Because it recurses through `items`, a node for an array of users renders as `User[]`, and an array of arrays would render as `User[][]` — the structure falls out of the recursion for free.

## Printing an interface

`emitTypes` walks the `$defs`. For each entity it opens an `export interface Name {` line, then one line per property: the field name, a `?` when the field is *not* in the entity's `required` list, a colon, and the type from `tsType`. It closes the brace and joins the blocks with a blank line between them. The optional marker is the one piece of real logic — it is what makes `email?: string` optional while `id: number` is required, straight from the schema's `required` array.

Write a small driver that parses the schema and prints the emitted types:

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
  "endpoints": []
}
EOF

$ cat > show.ts <<'EOF'
import { readFileSync } from "node:fs"
import { parseSchema, emitTypes } from "./codegen.ts"

const doc = parseSchema(readFileSync("api.schema.json", "utf8"))
console.log(emitTypes(doc))
EOF
```

Run it and the two interfaces come out, with the integers rendered as `number` and the fields outside `required` — `email`, `published` — carrying a `?`:

```console
$ tsx show.ts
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
```

## Prove it is real TypeScript

Emitted text can look right and still be wrong — a stray comma, an unresolved reference, a reserved word as a field name. The only way to be sure the generated file is valid is to hand it to the compiler. Redirect the emitter's output into a `.ts` file and type-check it with `tsc --noEmit`, which checks without producing JavaScript:

```console
$ tsx show.ts > types.ts

$ tsc --noEmit types.ts
$ echo "exit: $?"
exit: 0
```

No output and a zero exit: the compiler accepted every line. This step is not optional ceremony — it is the contract. A generator you trust is one whose output you type-check in the same build, so a schema that would emit broken TypeScript fails the build instead of shipping. The next lesson extends the emitter to the endpoints, where the generated code is a real client that *uses* these types, and type-checking catches far more than a stray comma.

```quiz
id: emit-types-tstype
question: "The schema has a response node `{ \"type\": \"array\", \"items\": { \"$ref\": \"#/$defs/User\" } }`. What does `tsType` return for it?"
options:
  - text: "`User[]` — the array branch recurses into `items`, which resolves the `$ref` to `User`, and appends `[]`"
    correct: true
  - "`Array<User>`"
  - "`#/$defs/User[]` — the `$ref` is used as-is"
  - "`object[]`"
explain: "`tsType` sees `type: \"array\"`, recurses on `items` (a `$ref` that `refName` reduces to `User`), and wraps the result with `[]`, giving `User[]`."
```

```quiz
id: emit-types-optional
question: "Why does `email` become `email?: string` while `id` becomes `id: number`?"
options:
  - text: "`emitTypes` adds `?` to any property not listed in the entity's `required` array; `id` is required and `email` is not"
    correct: true
  - "`?` is added to every `string` property automatically"
  - "zod marks optional fields during parsing and emitTypes reads that flag"
  - "`email` is optional because it appears last in the properties"
explain: "The optional marker comes straight from the schema's `required` list: `def.required.includes(field)` decides whether the member gets a `?`. `id` and `name` are in `required`; `email` is not."
```

```mistakes
- **Emitting `integer` as a TypeScript type.** TypeScript has no `integer` type — it is all `number`. `tsType` folds `integer` and `number` together; forget that and the compiler rejects `id: integer` as an unknown type name. JSON-Schema distinctions that TypeScript cannot express have to be collapsed on the way out.
- **Using the whole `$ref` string as the type.** `"#/$defs/User"` is a pointer, not a type name. Emit it verbatim and you get `id: #/$defs/User`, a syntax error. Reduce the ref to its last segment first.
- **Skipping the type-check of the output.** Generated text that parses as JSON and reads as TypeScript can still be invalid — a duplicate field, a missing type, a keyword collision. If the build does not run `tsc` over the generated file, the first person to learn it is broken is whoever imports it. Type-check the output as part of generating it.
- **Hand-tuning the generated interfaces.** It is tempting to open the output and fix one awkward name. Don't — the fix evaporates on the next run. If an interface comes out wrong, the bug is in the schema or the emitter; fix it there so every regeneration carries the fix.
```

```task
id: emit-types-builder
title: Build the type emitter
goal: |
  Work in `~/lab/codegen/emitting-types-task`. Create `emit.ts` that exports two functions:

  - `tsType(node)` — given a type node that is either `{ $ref: string }`, `{ type: "array"; items: <node> }`, or `{ type: "integer" | "number" | "string" | "boolean" }`, returns the TypeScript type expression as a string: a `$ref` becomes its last path segment, an array becomes `tsType(items) + "[]"`, `integer` and `number` both become `"number"`, and `string`/`boolean` pass through.
  - `emitInterface(name, def)` — given an entity name and a `def` with `required: string[]` and `properties: Record<string, node>`, returns an `export interface` block, one member per property, with a `?` before the colon on any property not in `required`.

  Type the node however you like (a union type, or a loose `any` for the exercise) — the behaviour is what the checks look at.
setup: |
  mkdir -p /home/learner/lab/codegen/emitting-types-task
hints:
  - "`tsType` is a chain of `if`s in order: `$ref` in node, then `type === \"array\"`, then the integer-ish pair, then return `node.type`."
  - "Resolve a `$ref` with `ref.split(\"/\").pop()`."
  - "In `emitInterface`, `const opt = def.required.includes(field) ? \"\" : \"?\"` then push `  ${field}${opt}: ${tsType(node)}`."
checks:
  - name: an array of refs renders as User[]
    run: 'cd /home/learner/lab/codegen/emitting-types-task && printf ''import { tsType } from "./emit.ts"\nconsole.log(tsType({ type: "array", items: { $ref: "#/$defs/User" } }))\n'' > _probe.ts && tsx _probe.ts'
    expect: "User[]"
  - name: non-required properties get a question mark
    run: 'cd /home/learner/lab/codegen/emitting-types-task && printf ''import { emitInterface } from "./emit.ts"\nconst out = emitInterface("User", { required: ["id"], properties: { id: { type: "integer" }, email: { type: "string" } } })\nconsole.log(String(out.includes("id: number") && out.includes("email?: string")))\n'' > _probe2.ts && tsx _probe2.ts'
    expect: "true"
solution: |
  cd ~/lab/codegen/emitting-types-task
  cat > emit.ts <<'EOF'
  type TypeNode =
    | { $ref: string }
    | { type: "array"; items: TypeNode }
    | { type: "integer" | "number" | "string" | "boolean" }

  export function tsType(node: TypeNode): string {
    if ("$ref" in node) return node.$ref.split("/").pop() as string
    if (node.type === "array") return `${tsType(node.items)}[]`
    if (node.type === "integer" || node.type === "number") return "number"
    return node.type
  }

  export function emitInterface(
    name: string,
    def: { required: string[]; properties: Record<string, TypeNode> },
  ): string {
    const lines = [`export interface ${name} {`]
    for (const [field, node] of Object.entries(def.properties)) {
      const opt = def.required.includes(field) ? "" : "?"
      lines.push(`  ${field}${opt}: ${tsType(node)}`)
    }
    lines.push("}")
    return lines.join("\n")
  }
  EOF
  printf 'import { tsType } from "./emit.ts"\nconsole.log(tsType({ type: "array", items: { $ref: "#/$defs/User" } }))\n' > _probe.ts
  tsx _probe.ts
```
