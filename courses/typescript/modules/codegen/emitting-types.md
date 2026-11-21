---
id: emitting-types
title: "Emitting types"
summary: "With the schema parsed into a typed model, generating the TypeScript interfaces is a walk over that model. Each JSON Schema type node maps to a TypeScript type. Each property of an entity becomes a member, with a `?` when it is not required. The blocks are joined into one string that can be written to a file. This lesson builds that emitter one function at a time, first the mapping from a node to a type and then the interface printer. Then it type-checks the output, to show that the generated file is real TypeScript and not text that only looks right."
minutes: 26
objectives:
  - "Map a JSON Schema type node to a TypeScript type, resolving a `$ref` to the name of its definition"
  - "Translate `integer` and `number` to `number`, and render an array as `T[]`"
  - "Turn an object definition into an interface, with `?` on each member that is not required"
  - "Join the emitted interfaces into one string, with a blank line between blocks"
  - "Type-check the generated output to prove that it is valid TypeScript"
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
    note: "A production generator that turns a whole OpenAPI document into one `.d.ts` file. The emitter here is the same idea at a smaller scale. It walks the schema and prints type text."
  - title: "TypeScript: the Utility Types reference"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
    kind: reference
    note: "When you later want generated types that a caller can reshape, such as `Partial<User>` or `Omit<User, \"id\">`, these are the building blocks that the generated interfaces plug into."
---

## From a type node to a type expression

Every property, array element and response in the schema is a type node. Emitting the type for one is a small recursive function with four rules.

- A `$ref` becomes the name that it points at.
- An array becomes its element type followed by `[]`.
- `integer` and `number` both become `number`, because TypeScript has one type for numbers.
- `string` and `boolean` are TypeScript types already, so they pass through.

A `$ref` value looks like `"#/$defs/User"`, and the TypeScript type is the last segment of that path, `User`. A small helper, `refName`, pulls it out. `codegen.ts` is the model from the last lesson plus `refName`, `tsType` and `emitTypes`.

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

// Map one JSON Schema type node to a TypeScript type expression.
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

$ tsc --noEmit codegen.ts
```

These commands print nothing, so the emitter type-checks. `tsType` applies the four rules in order. A `$ref` becomes its name. An array recurses into its `items` and appends `[]`. The two number types fold to `number`. The remaining leaf types, `string` and `boolean`, are valid TypeScript already, so the function returns the `type` string of the node. Because it recurses through `items`, a node for an array of users renders as `User[]`, and an array of arrays would render as `User[][]`. The nesting comes out of the recursion with no extra code.

## Printing an interface

`emitTypes` walks the `$defs`. For each entity it opens an `export interface Name {` line and writes one line for each property. That line holds the field name, then a `?` when the field is not in the `required` list of the entity, then a colon and the type from `tsType`. The function closes the brace and joins the blocks with a blank line between them. The `?` is the one piece of real logic. It is what makes `email?: string` optional while `id: number` is required, straight from the `required` array of the schema.

`show.ts` parses the schema and prints the emitted types.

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

The two interfaces come out in the order of the schema.

- `id` and `authorId` are `"integer"` in the schema and `number` in the output.
- `email` and `published` are missing from their `required` lists, so they carry a `?`.
- `name` and `title` are required, so they have no `?`.
- The blank line between the two blocks comes from joining them with `"\n\n"`.

## Prove it is real TypeScript

Emitted text can look right and still be wrong. It might have a stray comma, a reference to a type that does not exist or a field name that needs quotes. The only way to be sure that the generated file is valid is to give it to the compiler. Redirect the output of the emitter into a `.ts` file and type-check it with `tsc --noEmit`, which checks without writing JavaScript.

```console runnable
$ tsx show.ts > types.ts

$ tsc --noEmit types.ts

$ echo "exit $?"
exit 0
```

The first two commands print nothing, and `exit 0` means that the compiler accepted every line. This step is the contract, not ceremony. A generator you can trust is one whose output you type-check in the same build, so a schema that would emit broken TypeScript fails the build instead of shipping. The next lesson extends the emitter to the endpoints, where the generated code is a real client that uses these types, and the type check catches far more than a stray comma.

```quiz
id: emit-types-tstype
question: "The schema has a response node `{ \"type\": \"array\", \"items\": { \"$ref\": \"#/$defs/User\" } }`. What does `tsType` return for it?"
options:
  - text: "`User[]`, because the array branch recurses into `items`, which resolves the `$ref` to `User`, and appends `[]`"
    correct: true
  - "`Array<User>`, because `tsType` writes every array in the generic form"
  - "`#/$defs/User[]`, because the `$ref` is used as it is"
  - "`object[]`, because the items of an array are always objects"
explain: "`tsType` sees `type: \"array\"`, recurses on `items`, which is a `$ref` that `refName` reduces to `User`, and appends `[]` to the result, giving `User[]`."
```

```quiz
id: emit-types-optional
question: "Why does `email` become `email?: string` while `id` becomes `id: number`?"
options:
  - text: "`emitTypes` adds `?` to any property that is not in the `required` array of the entity, and `id` is required while `email` is not"
    correct: true
  - "Every `string` property gets a `?`, because strings can be empty"
  - "Zod marks the optional fields during parsing, because `emitTypes` reads a flag that Zod sets"
  - "`email` is optional because it comes last in the properties, and the last property is always optional"
explain: "The `?` comes straight from the `required` list of the schema. `def.required.includes(field)` decides whether the member gets one. `id` and `name` are in `required`, and `email` is not."
```

```mistakes
- **Emitting `integer` as a TypeScript type.** TypeScript has no `integer` type, because every number is a `number`. `tsType` folds `integer` and `number` together. Forget that and `tsc` rejects `id: integer` with TS2304, `Cannot find name 'integer'`. A JSON Schema distinction that TypeScript cannot express has to be collapsed on the way out.
- **Using the whole `$ref` string as the type.** `"#/$defs/User"` is a pointer, not a type name. Emit it as it is and you get `author: #/$defs/User`, which `tsc` rejects at the `#` with TS1127, `Invalid character`. Reduce the ref to its last segment first.
- **Skipping the type check of the output.** Generated text that reads as TypeScript can still be invalid, with a duplicate field, a missing type or a name such as `first-name` that needs quotes. If the build does not run `tsc` over the generated file, the first person to learn that it is broken is whoever imports it. Type-check the output as part of generating it.
- **Hand-tuning the generated interfaces.** Opening the output to fix one awkward name is tempting. Do not do it, because the fix disappears on the next run. If an interface comes out wrong, the bug is in the schema or the emitter. Fix it there, and every regeneration carries the fix.
```

## Practice

```task
id: emit-types-builder
title: Build the type emitter
goal: |
  Work in `~/lab/codegen/emitting-types-task`. Write `emit.ts` with two
  exports.

  - `tsType(node)` takes a type node that is `{ $ref: string }`,
    `{ type: "array"; items: <node> }` or
    `{ type: "integer" | "number" | "string" | "boolean" }`, and returns
    the TypeScript type as a string. A `$ref` becomes its last path
    segment, an array becomes `tsType(items) + "[]"`, `integer` and
    `number` both become `"number"`, and `string` and `boolean` pass
    through.
  - `emitInterface(name, def)` takes an entity name and a `def` with
    `required: string[]` and `properties: Record<string, node>`. It
    returns an `export interface` block with one member for each
    property, and a `?` before the colon on any property that is not in
    `required`.

  Type the node however you like, with a union type or a loose `any` for
  the exercise, because the checks look only at the behavior.

  Each check writes a probe and runs it with `tsx`. The first prints
  `tsType` of an array of `User` refs and expects `User[]`. The second
  emits a `User` with a required `id` and an optional `email`, and prints
  `true` when the output contains `id: number` and `email?: string`.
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
