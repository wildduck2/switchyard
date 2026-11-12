---
id: shipping-the-cli
title: "Shipping the CLI"
summary: "The last step is confidence: tests that prove the tool behaves, and a publish you can read before it happens. Because the core is pure and the entry is guarded with `import.meta.main`, the tests import `parse`, `run` and the store directly and assert on plain return values — no spawning a process, no capturing stdout; this lesson writes a Vitest suite for the three layers, runs it green, adds a `test` script, and finishes with `npm publish --dry-run` to read exactly what a real publish would upload — without ever uploading anything."
minutes: 25
objectives:
  - "Test the pure core by importing `run`, `parse` and the store and asserting on return values"
  - "See why the `import.meta.main` guard lets a test import the entry without running it"
  - "Run a Vitest suite green and add a `test` script to `package.json`"
  - "Read a publish plan with `npm publish --dry-run` before publishing for real"
  - "Recognise that a published version is immutable, so you dry-run first"
sources:
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
  - title: "npm Docs: npm publish"
    url: https://docs.npmjs.com/cli/v10/commands/npm-publish
  - title: "Node.js: import.meta.main"
    url: https://nodejs.org/api/esm.html#importmetamain
resources:
  - title: "Vitest: the expect API"
    url: https://vitest.dev/api/expect.html
    kind: reference
    note: "The matchers the suite uses — `toEqual`, `toBe`, `toHaveLength` — for asserting on the values `run`, `parse` and the store return."
  - title: "npm Docs: npm pack"
    url: https://docs.npmjs.com/cli/v10/commands/npm-pack
    kind: docs
    note: "The sibling of `npm publish --dry-run` that writes the tarball to disk, for inspecting the exact bytes a publish would upload."
---

## The pure core is the easy part to test

You built the tool so that the logic — `run` — is a pure function, and the I/O lives in a tiny store. That shape pays off now: to test `run`, you call it with a command and a task list and check what it returns. No process to spawn, no stdout to capture, no temporary files. The same goes for `parse`: give it an argv array, inspect the `Parsed` value. This is exactly the testing discipline [[testing]] set out, and the tool was designed to make it cheap.

Rebuild the finished tool so this lesson stands on its own:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > store.ts <<'EOF'
import { readFileSync, writeFileSync } from "node:fs"

export interface Task {
  id: number
  text: string
  done: boolean
}

export function load(file: string): Task[] {
  try {
    return JSON.parse(readFileSync(file, "utf8")) as Task[]
  } catch {
    return []
  }
}

export function save(file: string, tasks: Task[]): void {
  writeFileSync(file, JSON.stringify(tasks, null, 2) + "\n")
}
EOF

$ cat > commands.ts <<'EOF'
import type { Task } from "./store.ts"

export type Command =
  | { kind: "add"; text: string }
  | { kind: "list"; all: boolean }
  | { kind: "done"; id: number }

export interface Result {
  tasks: Task[]
  output: string
}

export function run(cmd: Command, tasks: Task[]): Result {
  switch (cmd.kind) {
    case "add": {
      const id = tasks.length === 0 ? 1 : Math.max(...tasks.map((t) => t.id)) + 1
      return { tasks: [...tasks, { id, text: cmd.text, done: false }], output: `added #${id}: ${cmd.text}` }
    }
    case "list": {
      const shown = cmd.all ? tasks : tasks.filter((t) => !t.done)
      const lines = shown.map((t) => `${t.done ? "x" : " "} #${t.id} ${t.text}`)
      return { tasks, output: lines.join("\n") || "(no tasks)" }
    }
    case "done": {
      return { tasks: tasks.map((t) => (t.id === cmd.id ? { ...t, done: true } : t)), output: `completed #${cmd.id}` }
    }
    default: {
      const exhaustive: never = cmd
      throw new Error(`unknown command: ${JSON.stringify(exhaustive)}`)
    }
  }
}
EOF

$ cat > errors.ts <<'EOF'
export type CliError =
  | { code: "usage"; message: string }
  | { code: "notFound"; message: string }

const EXIT: Record<CliError["code"], number> = {
  usage: 2,
  notFound: 3,
}

export function exitCodeFor(code: CliError["code"]): number {
  return EXIT[code]
}
EOF

$ cat > cli.ts <<'EOF'
#!/usr/bin/env node
import { parseArgs } from "node:util"
import { load, save } from "./store.ts"
import { run, type Command } from "./commands.ts"
import { exitCodeFor, type CliError } from "./errors.ts"

type Parsed =
  | { ok: true; cmd: Command; file: string; json: boolean }
  | { ok: false; error: CliError }

export function parse(argv: string[]): Parsed {
  let values
  let positionals
  try {
    const result = parseArgs({
      args: argv,
      allowPositionals: true,
      options: {
        all: { type: "boolean", short: "a", default: false },
        file: { type: "string", short: "f", default: "todos.json" },
        json: { type: "boolean", default: false },
      },
    })
    values = result.values
    positionals = result.positionals
  } catch (err) {
    return { ok: false, error: { code: "usage", message: (err as Error).message } }
  }

  const [name, ...rest] = positionals
  switch (name) {
    case "add": {
      const text = rest.join(" ")
      if (text === "") return { ok: false, error: { code: "usage", message: "add needs some text" } }
      return { ok: true, cmd: { kind: "add", text }, file: values.file, json: values.json }
    }
    case "list":
      return { ok: true, cmd: { kind: "list", all: values.all }, file: values.file, json: values.json }
    case "done": {
      const id = Number(rest[0])
      if (!Number.isInteger(id)) return { ok: false, error: { code: "usage", message: "done needs a numeric id" } }
      return { ok: true, cmd: { kind: "done", id }, file: values.file, json: values.json }
    }
    case undefined:
      return { ok: false, error: { code: "usage", message: "no command given" } }
    default:
      return { ok: false, error: { code: "usage", message: `unknown command: ${name}` } }
  }
}

export function main(argv: string[]): number {
  const parsed = parse(argv)
  if (!parsed.ok) {
    process.stderr.write(`todo: ${parsed.error.message}\n`)
    return exitCodeFor(parsed.error.code)
  }

  const tasks = load(parsed.file)
  const result = run(parsed.cmd, tasks)
  if (parsed.cmd.kind !== "list") save(parsed.file, result.tasks)

  if (parsed.json) {
    process.stdout.write(JSON.stringify(result.tasks) + "\n")
  } else {
    process.stdout.write(result.output + "\n")
  }
  return 0
}

if (import.meta.main) {
  process.exitCode = main(process.argv.slice(2))
}
EOF
```

## Why the guard matters for tests

Look again at the last lines of `cli.ts`: `parse` and `main` are `export`ed, and the program only runs inside `if (import.meta.main)`. That guard is what makes the file importable. A test does `import { parse } from "./cli.ts"` — and because `import.meta.main` is false when the module is imported rather than executed, the `main(...)` call does not fire. The test gets the functions without the program running against the test runner's own arguments. Without the guard, importing `cli.ts` would execute the whole tool as a side effect of the import. The seam you added in the output lesson is what makes the suite below possible.

## A test per layer

Write three small test files — one per layer. First the core, `commands.test.ts`, which checks `run` for each command:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > commands.test.ts <<'EOF'
import { describe, it, expect } from "vitest"
import { run } from "./commands.ts"
import type { Task } from "./store.ts"

describe("run", () => {
  it("adds a task and numbers it from the max id", () => {
    const start: Task[] = [{ id: 1, text: "first", done: false }]
    const result = run({ kind: "add", text: "second" }, start)
    expect(result.tasks).toHaveLength(2)
    expect(result.tasks[1]).toEqual({ id: 2, text: "second", done: false })
    expect(result.output).toBe("added #2: second")
  })

  it("starts ids at 1 for an empty list", () => {
    const result = run({ kind: "add", text: "only" }, [])
    expect(result.tasks[0].id).toBe(1)
  })

  it("hides done tasks from a plain list", () => {
    const tasks: Task[] = [
      { id: 1, text: "a", done: true },
      { id: 2, text: "b", done: false },
    ]
    expect(run({ kind: "list", all: false }, tasks).output).toBe("  #2 b")
  })

  it("shows every task when all is true", () => {
    const tasks: Task[] = [
      { id: 1, text: "a", done: true },
      { id: 2, text: "b", done: false },
    ]
    expect(run({ kind: "list", all: true }, tasks).output).toBe("x #1 a\n  #2 b")
  })

  it("marks a task done without touching the others", () => {
    const tasks: Task[] = [
      { id: 1, text: "a", done: false },
      { id: 2, text: "b", done: false },
    ]
    const result = run({ kind: "done", id: 1 }, tasks)
    expect(result.tasks[0].done).toBe(true)
    expect(result.tasks[1].done).toBe(false)
  })
})
EOF
```

Each test is a plain call and a comparison: build an input `Task[]`, call `run`, assert on the returned `tasks` and `output`. Because `run` never mutates its input or touches the disk, there is nothing to set up or tear down. The `done` test even confirms immutability indirectly — it checks that marking `#1` done leaves `#2` untouched.

Next the parser, `cli.test.ts`, which feeds argv arrays to `parse` and inspects the `Parsed` result — including the failure cases:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > cli.test.ts <<'EOF'
import { describe, it, expect } from "vitest"
import { parse } from "./cli.ts"

describe("parse", () => {
  it("reads an add command and its text", () => {
    const parsed = parse(["add", "buy", "milk"])
    expect(parsed).toEqual({ ok: true, cmd: { kind: "add", text: "buy milk" }, file: "todos.json", json: false })
  })

  it("passes --file and --all through", () => {
    const parsed = parse(["--file", "work.json", "list", "--all"])
    expect(parsed).toEqual({ ok: true, cmd: { kind: "list", all: true }, file: "work.json", json: false })
  })

  it("rejects add with no text", () => {
    const parsed = parse(["add"])
    expect(parsed).toEqual({ ok: false, error: { code: "usage", message: "add needs some text" } })
  })

  it("rejects a non-numeric id", () => {
    const parsed = parse(["done", "abc"])
    expect(parsed).toEqual({ ok: false, error: { code: "usage", message: "done needs a numeric id" } })
  })

  it("turns an unknown flag into a usage error instead of throwing", () => {
    const parsed = parse(["--bogus", "list"])
    expect(parsed.ok).toBe(false)
  })
})
EOF
```

The last test is the one that would be painful without a testable seam: it confirms that a flag `parseArgs` throws on becomes a `usage` result, not an exception — and it does so by calling `parse` directly and checking `parsed.ok` is `false`, no process and no stderr capture involved. Finally the store, `store.test.ts`, which does touch the disk, so it cleans up after itself:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > store.test.ts <<'EOF'
import { describe, it, expect, afterEach } from "vitest"
import { rmSync } from "node:fs"
import { load, save } from "./store.ts"
import type { Task } from "./store.ts"

const file = "store.test.tmp.json"
afterEach(() => rmSync(file, { force: true }))

describe("store", () => {
  it("returns an empty list when the file is missing", () => {
    expect(load("does-not-exist.json")).toEqual([])
  })

  it("round-trips tasks through save and load", () => {
    const tasks: Task[] = [
      { id: 1, text: "write tests", done: true },
      { id: 2, text: "ship", done: false },
    ]
    save(file, tasks)
    expect(load(file)).toEqual(tasks)
  })
})
EOF
```

The store is the one layer that cannot be pure — it reads and writes files — so its test writes to a scratch file and deletes it in `afterEach`. It checks the two behaviours that matter: a missing file yields `[]` rather than throwing, and whatever you `save` you can `load` back unchanged.

```quiz
id: sc-seam
question: "The test file does `import { parse } from \"./cli.ts\"`. Why does importing `cli.ts` not run the whole `todo` program?"
options:
  - text: "The program runs only inside `if (import.meta.main)`, which is false when the file is imported rather than executed directly"
    correct: true
  - "Vitest deletes the `main` call before importing"
  - "`export` functions never run their module's top-level code"
  - "The test runs `cli.ts` in a sandbox that blocks `process`"
explain: "`import.meta.main` is true only for the entry module Node was started with. Under import — which is what a test does — it is false, so the guarded `main(...)` call is skipped and the test gets `parse` and `main` as plain functions."
```

## Run the suite

With the three files in place, run Vitest once — `run` means run and exit, not watch:

```console runnable
$ cd ~/lab/a-cli-tool

$ vitest run

 RUN  v4.1.12 ~/lab/a-cli-tool

 Test Files  3 passed (3)
      Tests  12 passed (12)
   Start at  10:24:03
   Duration  267ms (transform 132ms, setup 0ms, import 180ms, tests 16ms, environment 0ms)
```

Twelve tests across three files, all green, in a fraction of a second — because almost none of them touch the filesystem. Wire it into `package.json` as the `test` script (alongside the `build` and `prepack` from the last lesson) so `npm test` runs the suite:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > package.json <<'EOF'
{
  "name": "switchyard-todo",
  "version": "1.0.0",
  "description": "A tiny typed task CLI",
  "type": "module",
  "bin": {
    "todo": "dist/cli.js"
  },
  "files": [
    "dist"
  ],
  "scripts": {
    "build": "tsc -p tsconfig.json",
    "test": "vitest run",
    "prepack": "tsc -p tsconfig.json"
  },
  "engines": {
    "node": ">=24.0.0"
  }
}
EOF
```

Note the `files` allowlist is still `["dist"]`, so the three `*.test.ts` files — like the rest of the source — never ship to the registry. Tests belong in the repository, not the tarball.

```quiz
id: sc-run-exit
question: "Why run the suite with `vitest run` rather than plain `vitest`?"
options:
  - text: "`vitest run` runs the tests once and exits; plain `vitest` starts the interactive watch mode, which never returns — wrong for CI and scripts"
    correct: true
  - "`vitest run` is the only command that reports failures"
  - "Plain `vitest` skips the store tests"
  - "They are identical"
explain: "`vitest` defaults to watch mode, which stays running and re-runs on file changes — useful while developing, but it never exits, so a CI step or `npm test` would hang. `vitest run` executes the suite once and returns an exit code."
```

## Read the publish plan, then stop

The tool is tested and packaged. The final step is to publish it — but a published version is permanent: once `switchyard-todo@1.0.0` is on the registry, that version is that tarball forever, and a mistake means publishing `1.0.1`, never fixing `1.0.0` in place. So the habit is to **dry-run first** and read the plan. `npm publish --dry-run` does everything a real publish does — runs `prepack`, assembles the tarball, prints the plan — except the upload (the sizes and hash vary per build, so this is shown as plain output):

```console
$ npm publish --dry-run

> switchyard-todo@1.0.0 prepack
> tsc -p tsconfig.json

npm notice 📦  switchyard-todo@1.0.0
npm notice Tarball Contents
npm notice 2.4kB dist/cli.js
npm notice 873B dist/commands.js
npm notice 110B dist/errors.js
npm notice 296B dist/store.js
npm notice 460B package.json
npm notice total files: 5
npm notice Publishing to https://registry.npmjs.org/ with tag latest and default access (dry-run)
+ switchyard-todo@1.0.0
```

Read the last two lines before ever running the real thing. `Publishing to https://registry.npmjs.org/ with tag latest and default access` names the **registry**, the **dist-tag** (`latest`), and the **access** — three things you want to confirm before a publish you cannot undo. The `prepack` script built `dist` first, so the tarball holds the freshly-compiled JavaScript and nothing else. The `+ switchyard-todo@1.0.0` line is what a real publish prints on success; under `--dry-run`, nothing left the machine. This is the discipline [[publishing-a-package]] covers in full; here it is the last gate before your tool is real.

When you are ready for the actual publish, the command is `npm publish` (with `npm login` done first, or a token in CI) — but that is a real, irreversible upload, so this course stops at the dry run.

```quiz
id: sc-dry-run
question: "Why run `npm publish --dry-run` before a real publish?"
options:
  - text: "A published version is immutable, so the dry run lets you confirm the registry, tag, access and exact file list before an upload you cannot undo"
    correct: true
  - "The dry run is required before every real publish by npm"
  - "It uploads to a staging registry you can delete later"
  - "It is faster than a real publish because it compresses less"
explain: "You cannot overwrite a published version — a bad tarball is permanent. `npm publish --dry-run` runs the whole process except the upload, so you can read the plan (registry, dist-tag, access, contents) and catch a mistake while it is still fixable."
```

```mistakes
- **Testing a CLI only by spawning it.** Shelling out to the built binary and diffing stdout is slow and brittle. Because the core is pure and the entry is exported behind `import.meta.main`, import `run` and `parse` and assert on return values instead.
- **Forgetting the `import.meta.main` guard.** Without it, importing `cli.ts` in a test runs the program against the test runner's argv. The guard is what makes the entry safe to import.
- **Running `vitest` instead of `vitest run` in CI.** Plain `vitest` watches and never exits, hanging the pipeline. Use `vitest run` for one-shot runs.
- **Publishing without a dry run.** The version is immutable; read the `npm publish --dry-run` plan — registry, tag, access, contents — before the irreversible upload.
- **Shipping the tests.** Keep the `files` allowlist tight (`["dist"]`) so `*.test.ts` and source stay in the repo and out of the tarball.
```

## Practice

```task
id: sc-test-pure
title: Test a pure function with Vitest
goal: |
  Work in `~/lab/a-cli-tool/ship`. A pure function is given in `slug.ts`: it lowercases a string and replaces runs of non-alphanumeric characters with single hyphens, trimming hyphens from the ends (so `"Hello, World!"` becomes `"hello-world"`). Write `slug.test.ts` with at least two Vitest tests that import `slug` and assert on its output, then make the suite pass with `vitest run slug.test.ts`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool/ship
  cd /home/learner/lab/a-cli-tool/ship
  cat > slug.ts <<'EOF'
  export function slug(s: string): string {
    return s.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "")
  }
  EOF
hints:
  - "Import with `import { slug } from \"./slug.ts\"` and the test helpers with `import { test, expect } from \"vitest\"`."
  - "Assert `slug(\"Hello, World!\")` is `\"hello-world\"` and `slug(\"  A B  \")` is `\"a-b\"`."
  - "Run it with `vitest run slug.test.ts`; a passing suite exits 0."
checks:
  - name: The Vitest suite passes
    run: cd /home/learner/lab/a-cli-tool/ship && vitest run slug.test.ts >/dev/null 2>&1 && echo pass
    expect: pass
  - name: The test file imports slug
    run: cd /home/learner/lab/a-cli-tool/ship && grep -c 'from "./slug.ts"' slug.test.ts
    expect: '1'
solution: |
  cd ~/lab/a-cli-tool/ship
  cat > slug.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { slug } from "./slug.ts"

  test("lowercases and hyphenates", () => {
    expect(slug("Hello, World!")).toBe("hello-world")
  })

  test("trims hyphens from the ends", () => {
    expect(slug("  A B  ")).toBe("a-b")
  })
  EOF
  vitest run slug.test.ts
```

```task
id: sc-main-guard
title: Make a module both runnable and importable
goal: |
  Work in `~/lab/a-cli-tool/ship`. Write `double.ts` that exports `double(n: number): number` returning `n * 2`, and runs a demo — printing `double(21)` — only when the file is executed directly, using `if (import.meta.main)`. Then write `use.ts` that imports `double` and prints `double(10)`.

  Running `node double.ts` must print `42`. Running `node use.ts` must print `20` and must **not** print `42` — proving the import did not trigger the demo.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool/ship
  cd /home/learner/lab/a-cli-tool/ship
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Guard the demo: `if (import.meta.main) { console.log(double(21)) }` — true only when `double.ts` is the entry."
  - "`use.ts` is `import { double } from \"./double.ts\"` then `console.log(double(10))`."
  - "If `node use.ts` prints `42` as well as `20`, the demo is not guarded."
checks:
  - name: Running the module directly prints the demo
    run: cd /home/learner/lab/a-cli-tool/ship && node double.ts
    expect: '42'
  - name: Importing it runs only the importer's code
    run: cd /home/learner/lab/a-cli-tool/ship && node use.ts
    expect: '20'
solution: |
  cd ~/lab/a-cli-tool/ship
  cat > double.ts <<'EOF'
  export function double(n: number): number {
    return n * 2
  }

  if (import.meta.main) {
    console.log(double(21))
  }
  EOF
  cat > use.ts <<'EOF'
  import { double } from "./double.ts"
  console.log(double(10))
  EOF
  node double.ts
  node use.ts
```
