---
id: keeping-it-in-sync
title: "Keeping it in sync"
summary: "A generator prevents drift only if it runs. A generated file that nobody regenerated after a schema change is the stale copy that codegen was meant to remove, and now its banner says that it can be trusted. The fix is to make regeneration one command, and to add a `--check` mode that emits the output in memory, compares it with the committed file and fails when they differ. Continuous integration then catches a stale generated file the same way it catches a failing test. This lesson turns the emitter into a command, builds that drift check and shows it pass, fail and pass again."
minutes: 25
objectives:
  - "Turn the emitter into a command-line generator that reads the schema and writes the output file"
  - "Add a `--check` mode that emits again and compares with the committed file without writing"
  - "Exit with a non-zero status on drift, so that a build or CI step fails when the generated file is stale"
  - "Wire `generate` and `generate:check` into package scripts that CI can run"
  - "See the drift check pass on a fresh file, fail after the schema changes and pass again after regenerating"
sources:
  - title: "npm: scripts"
    url: https://docs.npmjs.com/cli/v10/using-npm/scripts
  - title: "Prettier: the --check flag"
    url: https://prettier.io/docs/cli#--check
  - title: "GitHub Actions: about continuous integration"
    url: https://docs.github.com/en/actions/automating-builds-and-tests/about-continuous-integration
resources:
  - title: "Node.js: process.exit and exit codes"
    url: https://nodejs.org/api/process.html#processexitcode
    kind: reference
    note: "A check fails a build by exiting with a non-zero status. The generator returns a status from `main` and passes it to `process.exit`."
  - title: "Node.js: the fs module"
    url: https://nodejs.org/api/fs.html
    kind: reference
    note: "The generator reads the schema and the existing output and writes the new output with the synchronous `fs` calls. A command that runs once and exits has no reason to be async."
---

## A generator that forgets to run is worse than none

Generation removes drift only while the generated file tracks the schema. The failure is quiet. Someone edits the schema, forgets to regenerate and commits. The generated file still carries its `// GENERATED` banner, which says that it matches the schema when it does not. That stale copy is harder to spot than a hand-written one, because the banner tells everyone to trust it. The whole point of the generator is lost on that one missed step.

Two habits close the gap.

- Make regeneration a single command that anyone can run and that the build does run, so that regenerating is never a manual step that someone has to remember.
- Add a *check mode* that emits the output in memory, compares it with the committed file and fails when they differ. This is the habit that enforces the first one.

Run that check in CI, and a stale generated file fails the pipeline like a broken test. A pull request cannot merge while the generated file is out of step with the schema.

## The generator and its check mode

The command is small. It parses the schema and emits the output. Then it either writes the output or, with `--check`, compares it with what is already on disk. `codegen.ts` is the same file that the last lesson built, and `generate.ts` is the new command.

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
    console.log(`drift: ${OUT} does not match ${SCHEMA}`)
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

These commands print nothing. They write the two files.

`main` returns a status number, and `process.exit` passes it to the shell, so the exit status is the signal that a build reads.

- Without `--check`, `main` creates the `generated` folder, writes the file and prints what it generated.
- With `--check`, `main` emits into `output` and reads the committed file into `current`. A missing file reads as an empty string, so it counts as drift. Then `main` compares the two strings exactly. Equal strings print `up to date` and return `0`. Different strings print a drift message and return `1`.

Check mode writes nothing. Its only effects are the message and the exit status.

## Watching it pass, then drift

Write the schema and run the generator for real.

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

$ tsx generate.ts
wrote generated/api.ts (2 types, 3 endpoints)
```

`wrote generated/api.ts (2 types, 3 endpoints)` names the file and counts what went into it, the two entries of `$defs` and the three endpoints. Right after generating, the check passes, because the file on disk is exactly what the schema emits.

```console runnable
$ tsx generate.ts --check; echo "exit $?"
up to date
exit 0
```

Now change the schema the way a real change happens. Give `Post` a new `summary` field, and do not regenerate. `sed -i` edits the file in place, and `grep` shows the changed line.

```console runnable
$ sed -i 's/"published": { "type": "boolean" }/"published": { "type": "boolean" }, "summary": { "type": "string" }/' api.schema.json

$ grep summary api.schema.json
        "published": { "type": "boolean" }, "summary": { "type": "string" }

$ tsx generate.ts --check; echo "exit $?"
drift: generated/api.ts does not match api.schema.json
exit 1
```

- The `grep` line shows `"summary": { "type": "string" }` after `published`, on the same line, which is still valid JSON.
- `drift: generated/api.ts does not match api.schema.json` is the message from check mode. The committed file is now behind the schema.
- `exit 1` is the status that fails a CI step.

That non-zero status is the whole mechanism. Regenerate, and the check passes again.

```console runnable
$ tsx generate.ts
wrote generated/api.ts (2 types, 3 endpoints)

$ grep summary generated/api.ts
  summary?: string

$ tsx generate.ts --check; echo "exit $?"
up to date
exit 0
```

`summary?: string` is now a member of `Post`, with a `?` because the schema does not list it in `required`. In CI, the stale file fails the pipeline before the pull request merges, and nobody has to notice that the schema changed.

## Wiring it into the build

Give the two modes names in `package.json`, so that each one is a single command and the check becomes a CI step like a linter.

```console runnable
$ cat > package.json <<'EOF'
{
  "scripts": {
    "generate": "tsx generate.ts",
    "generate:check": "tsx generate.ts --check"
  }
}
EOF

$ npm run generate:check; echo "exit $?"

> generate:check
> tsx generate.ts --check

up to date
exit 0
```

npm prints a header before the script runs. `> generate:check` is the name of the script, and `> tsx generate.ts --check` is the command that it runs. After a blank line comes the output of that command, `up to date`. `npm run` exits with the status of the script, so on a drift `npm run generate:check` fails with `exit 1` too.

A CI workflow then runs `npm run generate:check` beside the type check and the tests. The pattern is the one that Prettier and many formatters use, a command that writes, which developers run locally, and a `--check` command, which CI runs to prove that nobody forgot. The generated file is committed, so consumers and the type checker see it without a build step, and the check guarantees that the committed copy is the one that the schema produces. Some teams also regenerate in a pre-commit hook. The CI check is the backstop either way, because a hook can be skipped and a pipeline cannot.

```quiz
id: sync-check-mode
question: "What does `generate.ts --check` do differently from the plain generator?"
options:
  - text: "It emits the output in memory and compares it with the committed file, and on a difference it prints a drift message and exits with `1`, because check mode reads and reports but never writes"
    correct: true
  - "It regenerates the file and also runs the type checker over it, because a check must prove that the file compiles"
  - "It writes the file only if it does not exist yet, because an existing file is assumed to be current"
  - "It validates the schema and skips emitting, because the schema is the only source of truth"
explain: "Check mode builds the same `output`, reads the existing file as `current` and compares them. Equal strings print `up to date` and exit with `0`. Different strings print a drift message and exit with `1`. It never writes, so CI can run it without changing the checkout."
```

```quiz
id: sync-why-ci
question: "Why run `generate:check` in CI when developers can run `generate` locally?"
options:
  - text: "A local step can be forgotten or skipped, because it depends on a person, while the CI check fails the pipeline when the committed file is stale, so a drift cannot merge"
    correct: true
  - "CI generates faster than the machine of a developer, because CI runners are larger"
  - "The check validates the schema, because the plain generator does not parse it"
  - "CI needs the file regenerated on every run, because a build cannot use a committed file"
explain: "A committed generated file is trustworthy only if something guarantees that it matches the schema. A step that someone has to remember does not. A CI check that exits with a non-zero status on drift does, the same way a failing test blocks a merge."
```

```mistakes
- **Committing the generated file but not checking it.** If the file is in the repository but nothing checks that it matches the schema, the drift problem is back with extra steps, and now the stale copy wears a trustworthy banner. Commit the file and run the check in CI, or do neither and generate at build time.
- **Making `--check` write on a mismatch.** A check that regenerates when it finds drift turns a read-only CI gate into one that changes the checkout. It hides the failure instead of reporting it. Check mode compares and reports, and it never writes.
- **Comparing with a loose match.** The drift check compares the full text exactly. Trim or normalize the text first and a real difference can pass as `up to date`. A missing final newline disappears under `trim()`, and a reordered field disappears if the lines are sorted. Compare the strings as emitted, and keep the emitter deterministic, so that the same schema always produces the same bytes.
- **Relying only on a pre-commit hook.** A hook runs on the machine of the developer, and `git commit --no-verify` skips it. Keep the CI check as the backstop, because the hook is a convenience and not the guarantee.
```

## Practice

```task
id: sync-drift-check
title: Add a drift check
goal: |
  Work in `~/lab/codegen/in-sync-task`. The setup writes a `codegen.ts`
  that exports `parseSchema` and `emit`, and an `api.schema.json`. Write
  `generate.ts` with three behaviors.

  - It reads `api.schema.json`, parses it with `parseSchema` and builds
    the output with `emit`.
  - With no arguments, it creates the `generated` folder, writes the
    output to `generated/api.ts` and prints `wrote generated/api.ts`.
  - With `--check` in `process.argv`, it reads the existing
    `generated/api.ts`, treating a missing file as an empty string, and
    compares it with the fresh output. It prints `up to date` when they
    match and `drift` when they differ, and it exits with a non-zero
    status on drift.

  The first check runs `tsx generate.ts` and then
  `tsx generate.ts --check`, and expects `up to date`. The second
  regenerates, appends a newline to `generated/api.ts`, runs the check
  again and expects `drift`.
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
  - "In check mode, read `generated/api.ts` inside a `try` block and fall back to an empty string in the `catch`, so that a missing file reads as drift."
  - "Exit with a non-zero status on drift with `process.exit(1)`, or return the code from `main` and pass it to `process.exit`."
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
