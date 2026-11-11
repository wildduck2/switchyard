---
id: keeping-it-in-sync
title: "Keeping it in sync"
summary: "A generator only prevents drift if it actually runs — a generated file that someone forgot to regenerate after a schema change is exactly the stale copy codegen was supposed to eliminate, now with a banner that lies; the fix is to make regeneration part of the build and to add a `--check` mode that re-emits in memory and compares against the committed file, failing when they differ, so continuous integration catches a stale generated file the same way it catches a failing test. This lesson wires the generator into a command, builds that drift check, and shows it both passing and failing."
minutes: 25
objectives:
  - "Turn the emitter into a command-line generator that reads the schema and writes the output file"
  - "Add a `--check` mode that re-emits and compares against the committed file without writing"
  - "Exit non-zero on drift so a build or CI step fails when the generated file is stale"
  - "Wire `generate` and `generate:check` into package scripts and a CI step"
  - "See the drift check pass on a fresh file and fail after the schema changes"
sources:
  - title: "npm: scripts"
    url: https://docs.npmjs.com/cli/v10/using-npm/scripts
  - title: "Prettier: the --check flag (prior art for a check mode)"
    url: https://prettier.io/docs/cli#--check
  - title: "GitHub Actions: about continuous integration"
    url: https://docs.github.com/en/actions/automating-builds-and-tests/about-continuous-integration
resources:
  - title: "Node.js: process.exit and exit codes"
    url: https://nodejs.org/api/process.html#processexitcode
    kind: reference
    note: "A check that fails a build does it by exiting non-zero. The generator returns a status from `main` and passes it to `process.exit`."
  - title: "Node.js: the fs module (readFileSync / writeFileSync)"
    url: https://nodejs.org/api/fs.html
    kind: reference
    note: "The generator reads the schema and the existing output, and writes the new output, with the synchronous fs calls — a one-shot CLI has no reason to go async."
---

## A generator that forgets to run is worse than none

Generation removes drift only while the generated file tracks the schema. The failure mode is quiet: someone edits the schema, forgets to regenerate, and commits. Now the generated file carries a `// GENERATED` banner that says it matches the schema when it does not — a stale copy that is harder to spot than a hand-written one, because the banner tells everyone to trust it. The whole value proposition collapses on that one missed step.

Two habits close the gap. First, make regeneration a single command anyone can run and the build does run, so "regenerate" is never a remembered manual ritual. Second — and this is what actually enforces it — add a *check* mode that re-emits the output in memory and compares it against the committed file, failing when they differ. Run that check in CI and a stale generated file fails the pipeline exactly like a broken test, so a pull request cannot merge with the generated file out of step with the schema.

## The generator and its check mode

The CLI is small: parse the schema, emit the output, and either write it or — with `--check` — compare it to what is already on disk. Build it on the `codegen.ts` from the previous lessons:

```console runnable
$ mkdir -p ~/lab/codegen/in-sync

$ cd ~/lab/codegen/in-sync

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
  return ref.split("/").pop() as string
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

$ cat > generate.ts <<'EOF'
import { readFileSync, writeFileSync, mkdirSync } from "node:fs"
import { parseSchema, emit } from "./codegen.ts"

const SCHEMA = "api.schema.json"
const OUT = "generated/api.ts"

function main(argv: string[]): number {
  const doc = parseSchema(readFileSync(SCHEMA, "utf8"))
  const output = emit(doc)

  if (argv.includes("--check")) {
    let current = ""
    try {
      current = readFileSync(OUT, "utf8")
    } catch {
      current = ""
    }
    if (current === output) {
      console.log("up to date")
      return 0
    }
    console.log(`drift: ${OUT} is out of date — run the generator`)
    return 1
  }

  mkdirSync("generated", { recursive: true })
  writeFileSync(OUT, output)
  const types = Object.keys(doc.$defs).length
  console.log(`wrote ${OUT} (${types} types, ${doc.endpoints.length} endpoints)`)
  return 0
}

process.exit(main(process.argv.slice(2)))
EOF
```

`main` returns a status number and `process.exit` carries it to the shell, so the exit code is the signal a build reads. The default path writes the file and reports what it generated. The `--check` path re-emits into `output`, reads the committed `current` (treating a missing file as empty), and compares the two strings exactly. Equal means up to date, return `0`; different means drift, print where and return `1`. It writes nothing in check mode — its only effect is the exit code and the message.

## Watching it pass, then drift

Write the schema and run the generator for real:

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
```

```console
$ tsx generate.ts
wrote generated/api.ts (2 types, 3 endpoints)
```

Immediately after generating, the check passes — the committed file matches what the schema would emit:

```console
$ tsx generate.ts --check
up to date
$ echo "exit: $?"
exit: 0
```

Now change the schema the way a real change happens — give `Post` a new `summary` field — without regenerating. The committed `generated/api.ts` is now behind the schema, and the check says so and exits non-zero:

```console
$ sed -i 's/"published": { "type": "boolean" }/"published": { "type": "boolean" },\n        "summary": { "type": "string" }/' api.schema.json

$ tsx generate.ts --check
drift: generated/api.ts is out of date — run the generator
$ echo "exit: $?"
exit: 1
```

That non-zero exit is the whole mechanism. Run `tsx generate.ts` to regenerate and the check goes back to `up to date`. In CI, the stale file fails the pipeline before the pull request merges — nobody has to notice the schema changed.

## Wiring it into the build

Give the two modes names in `package.json` so they are one command each, and the check becomes a CI step like any linter:

```json
{
  "scripts": {
    "generate": "tsx generate.ts",
    "generate:check": "tsx generate.ts --check"
  }
}
```

A workflow then runs `npm run generate:check` alongside the type-check and tests. The pattern is the same one Prettier and many formatters use: a `write` command developers run locally, and a `--check` command CI runs to prove nobody forgot. The generated file is committed (so consumers and the type-checker see it without a build step), and the check guarantees the committed copy is the one the schema produces. Some teams go further and regenerate in a pre-commit hook; the CI check is the backstop either way, because a hook can be skipped and a pipeline cannot.

```quiz
id: sync-check-mode
question: "What does `generate.ts --check` do differently from the plain generator?"
options:
  - text: "It re-emits the output in memory and compares it to the committed file, printing a drift message and exiting non-zero when they differ — without writing anything"
    correct: true
  - "It regenerates the file and also runs the type-checker over it"
  - "It writes the file only if it does not already exist"
  - "It validates the schema but skips emitting"
explain: "Check mode builds the same `output`, reads the existing file as `current`, and compares. Equal → `up to date`, exit 0. Different → a drift message, exit 1. It never writes, so CI can run it read-only."
```

```quiz
id: sync-why-ci
question: "Why run `generate:check` in CI even when developers can run `generate` locally?"
options:
  - text: "A local step can be forgotten or skipped; the CI check fails the pipeline when the committed file is stale, so a drift cannot merge"
    correct: true
  - "CI generates faster than a developer's machine"
  - "The check validates the schema, which the generator does not"
  - "CI needs the file regenerated on every run to build"
explain: "The committed generated file is only trustworthy if something guarantees it matches the schema. A remembered manual step does not; a CI check that exits non-zero on drift does, the same way a failing test blocks a merge."
```

```mistakes
- **Committing the generated file but not checking it.** If the file is in the repo but nothing verifies it matches the schema, you have reintroduced the drift problem with extra steps — now the stale copy wears a trustworthy banner. Commit the file and run the check in CI, or do neither and generate at build time.
- **Making `--check` write on mismatch.** A check that "helpfully" regenerates when it finds drift turns a read-only CI gate into one that mutates the checkout, hiding the failure instead of reporting it. Check mode compares and reports; it never writes.
- **Comparing with a loose or trimmed match.** The drift check compares the full file text exactly. Normalize or trim it and a real difference — a reordered field, a changed type — can slip past as "up to date". Compare the strings as emitted, and make the emitter's formatting deterministic so an identical schema always produces identical bytes.
- **Relying only on a pre-commit hook.** Hooks run on the developer's machine and can be bypassed with `--no-verify` or a misconfigured environment. Keep the CI check as the backstop; the hook is a convenience, not the guarantee.
```

```task
id: sync-drift-check
title: Add a drift check
goal: |
  Work in `~/lab/codegen/in-sync-task`. A `codegen.ts` (exporting `parseSchema` and `emit`) and an `api.schema.json` are already there. Create `generate.ts` that:

  - reads `api.schema.json`, parses it with `parseSchema`, and builds the output with `emit`;
  - with no arguments, writes the output to `generated/api.ts` (create the `generated` directory first) and prints `wrote generated/api.ts`;
  - with `--check` in `process.argv`, reads the existing `generated/api.ts` (treat a missing file as an empty string), compares it to the freshly emitted output, prints `up to date` when they match and `drift` when they do not, and exits non-zero on drift.
setup: |
  mkdir -p /home/learner/lab/codegen/in-sync-task
  cat > /home/learner/lab/codegen/in-sync-task/codegen.ts <<'EOF'
  import { z } from "zod"

  const ObjectDef = z.object({
    required: z.array(z.string()).default([]),
    properties: z.record(z.string(), z.object({ type: z.string() })),
  })

  export const SchemaDoc = z.object({
    $defs: z.record(z.string(), ObjectDef),
    endpoints: z.array(z.object({ operationId: z.string() })).default([]),
  })
  export type SchemaDoc = z.infer<typeof SchemaDoc>

  export function parseSchema(text: string): SchemaDoc {
    return SchemaDoc.parse(JSON.parse(text))
  }

  export function emit(doc: SchemaDoc): string {
    const names = Object.keys(doc.$defs)
    return "// GENERATED\n" + names.map((n) => `export interface ${n} {}`).join("\n") + "\n"
  }
  EOF
  cat > /home/learner/lab/codegen/in-sync-task/api.schema.json <<'EOF'
  { "$defs": { "User": { "properties": { "id": { "type": "integer" } } } }, "endpoints": [] }
  EOF
hints:
  - "Build `output = emit(parseSchema(readFileSync(\"api.schema.json\", \"utf8\")))` once, then branch on `process.argv.includes(\"--check\")`."
  - "In check mode, wrap the `readFileSync` of `generated/api.ts` in try/catch and fall back to an empty string so a missing file reads as drift."
  - "Exit non-zero on drift with `process.exit(1)` (or return the code and pass it to `process.exit`)."
checks:
  - name: a freshly generated file is up to date
    run: 'cd /home/learner/lab/codegen/in-sync-task && tsx generate.ts >/dev/null && tsx generate.ts --check'
    expect: "up to date"
  - name: an edited generated file is reported as drift
    run: 'cd /home/learner/lab/codegen/in-sync-task && tsx generate.ts >/dev/null && printf ''\n'' >> generated/api.ts && tsx generate.ts --check'
    expect: "drift"
solution: |
  cd ~/lab/codegen/in-sync-task
  cat > generate.ts <<'EOF'
  import { readFileSync, writeFileSync, mkdirSync } from "node:fs"
  import { parseSchema, emit } from "./codegen.ts"

  const OUT = "generated/api.ts"

  function main(argv: string[]): number {
    const output = emit(parseSchema(readFileSync("api.schema.json", "utf8")))

    if (argv.includes("--check")) {
      let current = ""
      try {
        current = readFileSync(OUT, "utf8")
      } catch {
        current = ""
      }
      if (current === output) {
        console.log("up to date")
        return 0
      }
      console.log("drift")
      return 1
    }

    mkdirSync("generated", { recursive: true })
    writeFileSync(OUT, output)
    console.log("wrote generated/api.ts")
    return 0
  }

  process.exit(main(process.argv.slice(2)))
  EOF
  tsx generate.ts
  tsx generate.ts --check
```
