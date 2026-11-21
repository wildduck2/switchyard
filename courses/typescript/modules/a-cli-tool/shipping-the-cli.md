---
id: shipping-the-cli
title: "Shipping the CLI"
summary: "The last step is confidence, which means tests that prove the tool behaves and a publish you can read before it happens. The core is pure and the entry is guarded with `import.meta.main`, so the tests import `parse`, `main`, `run` and the store directly and assert on the values they return. Nothing spawns a process or captures stdout. This lesson writes a Vitest suite for the three layers, runs it green, adds a `test` script and finishes with `npm publish --dry-run`, which shows exactly what a real publish would upload without uploading anything."
minutes: 25
objectives:
  - "Test the pure core by importing `run`, `parse` and the store and asserting on return values"
  - "See why the `import.meta.main` guard lets a test import the entry without running it"
  - "Run a Vitest suite green and add a `test` script to `package.json`"
  - "Read a publish plan with `npm publish --dry-run` before publishing for real"
  - "Recognize that a published version is permanent, so you dry-run first"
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
    note: "The matchers the suite uses, `toEqual`, `toBe` and `toHaveLength`, for asserting on the values that `run`, `parse` and the store return."
  - title: "npm Docs: npm pack"
    url: https://docs.npmjs.com/cli/v10/commands/npm-pack
    kind: docs
    note: "The sibling of `npm publish --dry-run` that writes the tarball to disk, so you can inspect the exact bytes a publish would upload."
---

## The pure core is the easy part to test

You built the tool so that the logic in `run` is a pure function and the file handling lives in a tiny store. That shape pays off now. To test `run`, you call it with a command and a task list and check what it returns. There is no process to spawn, no stdout to capture and no temporary file. The same goes for `parse`, which takes an argv array and returns a `Parsed` value you can inspect. This is the testing discipline [[testing]] covers, and the tool was designed to make it cheap.

Rebuild the finished tool so this lesson stands on its own.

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
  let text: string
  try {
    text = readFileSync(file, "utf8")
  } catch {
    // No file yet means a first run, so start with an empty list.
    return []
  }
  return JSON.parse(text) as Task[]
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

function fail(error: CliError): number {
  process.stderr.write(`todo: ${error.message}\n`)
  return exitCodeFor(error.code)
}

export function main(argv: string[]): number {
  const parsed = parse(argv)
  if (!parsed.ok) return fail(parsed.error)

  const { cmd } = parsed
  const tasks = load(parsed.file)
  if (cmd.kind === "done" && !tasks.some((t) => t.id === cmd.id)) {
    return fail({ code: "notFound", message: `no task #${cmd.id}` })
  }

  const result = run(cmd, tasks)
  if (cmd.kind !== "list") save(parsed.file, result.tasks)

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

These commands print nothing. The four files are the same as in the last lesson.

## Why the guard matters for tests

Look again at the end of `cli.ts`. `parse` and `main` are exported, and the program runs only inside `if (import.meta.main)`. That guard is what makes the file safe to import. A test does `import { parse } from "./cli.ts"`, and `import.meta.main` is false when a module is imported instead of started directly, so the `main(...)` call does not fire. The test gets the functions without the program running against the test runner's own arguments. Without the guard, importing `cli.ts` would run the whole tool as a side effect of the import. The guard you added in the output lesson is what makes the suite below possible.

## A test per layer

Write three small test files, one per layer. First the core, `commands.test.ts`, which checks `run` for each command.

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

These commands print nothing. Each test is a plain call and a comparison. It builds an input `Task[]`, calls `run` and asserts on the `tasks` and `output` that come back. `run` never changes its input or touches the disk, so there is nothing to set up or clean up.

- The first test starts from one task with id 1 and checks that `add` appends a second task with id 2 and reports `added #2: second`.
- The second checks that the first task in an empty list gets id 1.
- The two `list` tests use the same two tasks, one finished and one open. A plain list shows only `  #2 b`, and with `all: true` both lines appear, the finished one marked `x`.
- The last test marks task 1 done and checks that task 2 is still open, so `done` changes only the task it names.

Next the parser and the entry, `cli.test.ts`. It feeds argv arrays to `parse` and inspects the `Parsed` result, including the failure cases, and it calls `main` once to check an exit status.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > cli.test.ts <<'EOF'
import { describe, it, expect } from "vitest"
import { parse, main } from "./cli.ts"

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

describe("main", () => {
  it("returns status 3 for an id that does not exist", () => {
    expect(main(["--file", "no-such-file.json", "done", "9"])).toBe(3)
  })
})
EOF
```

These commands print nothing. The first two `parse` tests check the whole result with `toEqual`, including the default file name `todos.json` and `json: false`. The next two check the exact usage errors for `add` with no text and `done` with an id that is not a number.

The fifth test would be painful without a function to call. `--bogus` is a flag `parseArgs` throws on, and the test confirms that `parse` turns it into a result with `ok: false` instead of an exception. It calls `parse` directly and checks `parsed.ok`, with no process and no stderr capture involved.

The last test calls `main` itself. `main` returns the exit status instead of calling `process.exit`, so the test can check it like any other value. `no-such-file.json` does not exist, so the list is empty and task 9 is missing. `main` returns `3`, the status for `notFound`. This pins down the fix from the output lesson, where `done` with a missing id used to report success.

Finally the store, `store.test.ts`. It does touch the disk, so it cleans up after itself.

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

These commands print nothing. The store is the one layer that cannot be pure, because it reads and writes files. Its test writes to a scratch file and deletes it in `afterEach`, which runs after every test. It checks the two behaviors that matter. A missing file gives `[]` instead of an exception, and whatever you `save` you can `load` back unchanged.

```quiz
id: sc-seam
question: "The test file does `import { parse, main } from \"./cli.ts\"`. Why does importing `cli.ts` not run the whole `todo` program?"
options:
  - text: "The program runs only inside `if (import.meta.main)`, because that is false when the file is imported instead of started directly"
    correct: true
  - "Vitest deletes the `main` call before importing, because it rewrites entry files"
  - "A module that exports functions never runs its top-level code, because `export` turns it off"
  - "The test runs `cli.ts` in a sandbox that blocks `process`, because Vitest isolates every file"
explain: "`import.meta.main` is true only for the entry module Node was started with. A test imports the file, so it is false there, the guarded `main(...)` call is skipped, and the test gets `parse` and `main` as plain functions."
```

## Run the suite

With the three files in place, run Vitest once. `run` means run the tests and exit, instead of watching for changes.

```console runnable
$ cd ~/lab/a-cli-tool

$ vitest run

 RUN  v4.1.12 /home/learner/lab/a-cli-tool

 ✓ store.test.ts (2 tests) 2ms
 ✓ commands.test.ts (5 tests) 2ms
todo: no task #9
 ✓ cli.test.ts (6 tests) 2ms

 Test Files  3 passed (3)
      Tests  13 passed (13)
   Start at  21:21:40
   Duration  84ms (transform 38ms, setup 0ms, import 57ms, tests 6ms, environment 0ms)
```

Read it from the top.

- `RUN  v4.1.12` is the Vitest version, followed by the folder it searched for test files. It found every file whose name ends in `.test.ts`.
- Each line with a check mark is one test file that passed, with its number of tests and the time they took. Vitest runs the files in parallel, so their order can change from run to run.
- `todo: no task #9` is not from Vitest. It is the message `main` wrote to stderr during the last test in `cli.test.ts`, and it shows up in the middle of the report because the test really ran that code.
- `Test Files  3 passed (3)` and `Tests  13 passed (13)` are the totals. The number in brackets is how many there were, so every one passed.
- `Start at` is the clock time, and `Duration` is the whole run. Inside the brackets, `transform` is the time spent turning the TypeScript into JavaScript, `import` is the time spent loading the test files and the code they import, and `tests` is the time spent in the test bodies. `setup` and `environment` are zero because the suite has no setup files and runs in plain Node.

The times will differ for you. Thirteen tests across three files took a fraction of a second, because only the store tests touch the filesystem.

Wire the suite into `package.json` as the `test` script, next to the `build` and `prepack` scripts from the last lesson, so `npm test` runs it.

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
    "node": ">=24.2.0"
  }
}
EOF

$ npm test

> switchyard-todo@1.0.0 test
> vitest run


 RUN  v4.1.12 /home/learner/lab/a-cli-tool

 ✓ store.test.ts (2 tests) 2ms
 ✓ commands.test.ts (5 tests) 2ms
todo: no task #9
 ✓ cli.test.ts (6 tests) 2ms

 Test Files  3 passed (3)
      Tests  13 passed (13)
   Start at  21:23:02
   Duration  107ms (transform 74ms, setup 0ms, import 96ms, tests 7ms, environment 0ms)
```

The only change in `package.json` is the new `"test": "vitest run"` line. `npm test` printed the package name and the script it runs, on the two lines that start with `>`, and then the same report as before. The `files` allowlist is still `["dist"]`, so the three test files never ship to the registry, like the rest of the source. Tests belong in the repository, not in the tarball.

```quiz
id: sc-run-exit
question: "Why does the `test` script say `vitest run` instead of plain `vitest`?"
options:
  - text: "`vitest run` runs the tests once and exits everywhere, because plain `vitest` starts watch mode in an interactive terminal and waits for changes"
    correct: true
  - "`vitest run` is the only command that reports failures, because watch mode hides them"
  - "Plain `vitest` skips the store tests, because watch mode runs only pure tests"
  - "They are identical, because `run` is the default subcommand"
explain: "In an interactive terminal, plain `vitest` starts watch mode, which keeps running and reruns the tests when files change. That is useful while you work, but `npm test` would never return. Vitest falls back to a single run only when it detects CI or a terminal that is not interactive, so `vitest run` makes the script behave the same everywhere."
```

## Read the publish plan, then stop

The tool is tested and packaged. The final step is to publish it, but a published version is permanent. Once `switchyard-todo@1.0.0` is on the registry, that version is that tarball forever, and npm never lets the same version number be used again, even after an unpublish. A mistake means publishing `1.0.1`. So the habit is to dry-run first and read the plan. `npm publish --dry-run` does everything a real publish does except the upload. It runs `prepack`, builds the tarball, checks the registry and prints the plan.

```console runnable
$ cd ~/lab/a-cli-tool

$ npm publish --dry-run

> switchyard-todo@1.0.0 prepack
> tsc -p tsconfig.json

npm notice
npm notice 📦  switchyard-todo@1.0.0
npm notice Tarball Contents
npm notice 2.6kB dist/cli.js
npm notice 873B dist/commands.js
npm notice 110B dist/errors.js
npm notice 398B dist/store.js
npm notice 351B package.json
npm notice Tarball Details
npm notice name: switchyard-todo
npm notice version: 1.0.0
npm notice filename: switchyard-todo-1.0.0.tgz
npm notice package size: 1.7 kB
npm notice unpacked size: 4.4 kB
npm notice shasum: 26b5c0accf4af2c50ee5c57ae95f548d210a7d07
npm notice integrity: sha512-hd/funB7opPrV[...]q8IKJ981blpmQ==
npm notice total files: 5
npm notice
npm warn publish This command requires you to be logged in to https://registry.npmjs.org/ (dry-run)
npm notice Publishing to https://registry.npmjs.org/ with tag latest and default access (dry-run)
+ switchyard-todo@1.0.0
```

The first part is the same as `npm pack --dry-run` in the last lesson. `prepack` rebuilt `dist`, and the tarball holds the four compiled files and `package.json`, which is 26 bytes larger than before because of the new `test` script. That small change is also why the `shasum` and `integrity` differ from the last lesson. There are still no test files and no `.ts` source. The last three lines are new, and they are the ones to read before you ever run the real thing.

- The `npm warn` line says you are not logged in. A dry run only warns. A real `npm publish` would stop here with the error code `ENEEDAUTH`, so log in with `npm login` first, or use a token in CI.
- The `Publishing to` line names three things you want to confirm before an upload you cannot undo. The registry is `https://registry.npmjs.org/`. The dist-tag is `latest`, the tag that a plain `npm install switchyard-todo` installs. The access is `default`, which means public for an unscoped name like this one. The `(dry-run)` at the end says nothing will be sent.
- `+ switchyard-todo@1.0.0` is the line a real publish prints when it succeeds. Under `--dry-run` it appears too, but nothing left the machine.

Before printing the plan, the dry run also asked the registry which versions of `switchyard-todo` already exist. Had `1.0.0` been taken, it would have stopped with `You cannot publish over the previously published versions: 1.0.0.` instead. [[publishing-a-package]] covers publishing in full. Here the dry run is the last gate before your tool is real.

When you are ready for the actual publish, the command is `npm publish`, after `npm login` or with a token in CI. That is a real upload you cannot take back, so this course stops at the dry run.

```quiz
id: sc-dry-run
question: "Why run `npm publish --dry-run` before a real publish?"
options:
  - text: "A published version can never be replaced, because npm refuses to reuse a version number, so the dry run lets you check the registry, tag, access and file list first"
    correct: true
  - "npm requires a dry run before every real publish, because the real command checks for one"
  - "It uploads to a staging registry you can delete later, because `--dry-run` means a test upload"
  - "It makes the real publish faster, because the tarball is cached"
explain: "You cannot overwrite a published version, so a bad tarball stays bad. `npm publish --dry-run` does everything except the upload, so you can read the plan, including the registry, dist-tag, access and contents, and catch a mistake while it is still fixable."
```

```mistakes
- **Testing a CLI only by spawning it.** Running the built binary and comparing its stdout is slow and brittle. The core is pure and the entry is exported behind `import.meta.main`, so import `run`, `parse` and `main` and assert on the values they return.
- **Forgetting the `import.meta.main` guard.** Without it, importing `cli.ts` in a test runs the program against the test runner's argv. The guard is what makes the entry safe to import.
- **Writing plain `vitest` in the `test` script.** In a terminal it starts watch mode and never exits, so `npm test` hangs until you quit it. `vitest run` runs once everywhere.
- **Publishing without a dry run.** A version cannot be replaced once it is published. Read the `npm publish --dry-run` plan, including the registry, tag, access and contents, before the real upload.
- **Shipping the tests.** Keep the `files` allowlist tight, as `["dist"]` is here, so test files and source stay in the repository and out of the tarball.
```

## Practice

```task
id: sc-test-pure
title: Test a pure function with Vitest
goal: |
  Work in `~/lab/a-cli-tool/ship`. The setup writes `slug.ts`, which exports a pure function `slug`. It lowercases a string, replaces each run of characters that are not letters or digits with one hyphen and trims hyphens from both ends, so `"Hello, World!"` becomes `"hello-world"`. Write `slug.test.ts` with at least two Vitest tests that import `slug` and assert on its output, then run them with `vitest run slug.test.ts`.

  The first check runs `vitest run slug.test.ts` and expects it to pass. The second counts the lines of `slug.test.ts` that import from `"./slug.ts"` and expects `1`.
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
  - "Run it with `vitest run slug.test.ts`. A passing suite exits with status 0."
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
  Work in `~/lab/a-cli-tool/ship`, where the setup installs `@types/node`. Write `double.ts`, which exports `double(n: number): number` that returns `n * 2`. It also prints `double(21)` as a demo, but only when the file is started directly, inside `if (import.meta.main)`. Then write `use.ts`, which imports `double` and prints `double(10)`.

  The first check runs `node double.ts` and expects `42`. The second runs `node use.ts` and expects exactly `20`, so it fails if the import also ran the demo and printed `42`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool/ship
  cd /home/learner/lab/a-cli-tool/ship
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Guard the demo with `if (import.meta.main) { console.log(double(21)) }`, which runs only when `double.ts` is the file Node started."
  - "`use.ts` needs two lines, `import { double } from \"./double.ts\"` and `console.log(double(10))`."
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
