---
id: output-and-errors
title: "Output and errors"
summary: "The pure core computes; the entry point decides where the result goes and what status the process exits with — and those are separate channels: normal output to stdout, diagnostics to stderr, a zero exit for success and a non-zero one for failure, so the tool composes in a pipeline and a script can tell whether it worked; this lesson writes the `cli.ts` entry that wires parsing to the core to the store, models failures as a typed `CliError` union mapped to exit codes, adds a `--json` mode, and guards the entry with `import.meta.main` so the file can both run as a program and be imported by tests."
minutes: 27
objectives:
  - "Send normal output to stdout and diagnostics to stderr"
  - "Set the process exit status with `process.exitCode`, zero for success and non-zero for failure"
  - "Model failures as a typed `CliError` union and map each to an exit code"
  - "Turn a thrown `parseArgs` error into a clean usage message at the edge"
  - "Add a `--json` output mode, and guard the entry with `import.meta.main`"
sources:
  - title: "Node.js: process — exit codes and exitCode"
    url: https://nodejs.org/api/process.html
  - title: "TypeScript Handbook: Narrowing (discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "GNU Bash manual: Exit Status"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
    kind: reference
    note: "The shell convention the tool follows: `0` means success, any non-zero value means failure, and that is what `&&`, `||` and `if` test."
  - title: "MDN: the console API"
    url: https://developer.mozilla.org/en-US/docs/Web/API/console
    kind: docs
    note: "Why `console.log` writes to stdout and `console.error` to stderr — the two streams this lesson keeps separate."
---

## Two output streams, one exit status

The core from the last lesson returns data — the next `tasks` and an `output` string. The entry point decides what to *do* with that: where to print, whether to save, and what status to exit with. Those decisions follow a convention every command-line tool shares, and honouring it is what lets your tool fit into pipelines and scripts.

Normal output goes to **stdout**. Diagnostics — errors, warnings — go to **stderr**, a separate stream, so that `todo list > out.txt` captures the task list without an error message leaking into the file, and a human still sees the error on the terminal. And every process exits with a **status code**: `0` means success, any non-zero value means failure. That number is what `todo list && echo ok` tests, what a CI step checks, what `if todo done 5; then ...` branches on. Get these right and your tool composes; get them wrong — errors on stdout, a zero exit on failure — and it lies to every script that calls it.

## Model failures as values

Before wiring the entry, give failures a type. Rather than throwing strings around, model the ways the tool can fail as a small discriminated union — the errors-as-values approach from [[errors-and-result-types]] — and map each failure to an exit code in one place. Recreate the project so far and add `errors.ts`:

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
```

`CliError` names the ways the tool can fail: a `usage` error (a bad command line) and a `notFound` error (an id that is not there), each carrying a human message. `EXIT` maps each `code` to a process exit status — `usage` to `2`, `notFound` to `3` — and because it is typed `Record<CliError["code"], number>`, the compiler forces you to give every error code an exit status. Add a third kind of error later and you cannot forget its exit code; the `Record` will not type-check until you add it. `exitCodeFor` is the one lookup the entry uses to turn a failure into a number.

## The entry wires parsing to the core

Now `cli.ts`, the entry point. It does four things in order: parse the argv into either a command or a `CliError`; if that failed, report and exit; otherwise load the tasks, run the command, save if the state changed; and finally print — as text, or as JSON with `--json`.

```console runnable
$ cd ~/lab/a-cli-tool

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

`parse` is the argument layer from the first lesson, grown up: it wraps `parseArgs` in a `try`/`catch` so a thrown unknown-option error becomes a `usage` `CliError` instead of a stack trace, and it returns a `Parsed` — a result that is either `{ ok: true, cmd, ... }` or `{ ok: false, error }`. No throwing across the boundary; the failure is a value the caller branches on.

`main` branches on that value. On `!parsed.ok` it writes the message to stderr — `process.stderr.write`, not `console.log` — and returns the error's exit code. On success it loads, runs, saves when the state changed (a `list` does not), and prints: the task JSON for `--json`, otherwise the core's `output`. It returns `0`. Crucially, `main` *returns* the status rather than calling `process.exit` itself, which keeps it a plain testable function.

The last three lines are the entry guard: `import.meta.main` is `true` only when this file is the program Node was started with. Run `node cli.ts`, and it is `true`, so `main` runs and its return value becomes `process.exitCode`. Import `cli.ts` from a test, and it is `false`, so `main` does not run on import — the test calls `parse` and `main` itself, with arguments it controls. One file, two roles: a program and a module.

## Run it: output, and a saved file

Give it a real session. The `--file` points at a scratch file so the runs are self-contained:

```console runnable
$ cd ~/lab/a-cli-tool

$ rm -f tasks.json

$ node cli.ts --file tasks.json add "write the parser"
added #1: write the parser
```

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json add "ship the CLI"
added #2: ship the CLI
```

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json done 1
completed #1
```

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json list
  #2 ship the CLI
```

The plain `list` hid the completed task. Pass `--all` to see everything, and `--json` to get machine-readable output instead of the formatted lines:

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json list --all
x #1 write the parser
  #2 ship the CLI
```

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json list --json
[{"id":1,"text":"write the parser","done":true},{"id":2,"text":"ship the CLI","done":false}]
```

Same command, two output shapes: a human reads the first, a script parses the second. The `--json` branch is why `main` prints `result.tasks` rather than `result.output` — the data, not the rendering.

```quiz
id: oe-streams
question: "Why does `main` write errors with `process.stderr.write` but normal output with `process.stdout.write`?"
options:
  - text: "So that redirecting stdout (`todo list > out.txt`) captures only the real output, while errors still reach the terminal and do not pollute the file"
    correct: true
  - "Because stderr is faster than stdout"
  - "Because `process.stdout` cannot print strings"
  - "There is no difference; the two streams are interchangeable"
explain: "stdout carries the program's real output; stderr carries diagnostics. Keeping them apart means a pipe or redirect of stdout gets clean data, and error messages still appear for a human instead of being swallowed into a redirected file."
```

## Failure: a message on stderr and a non-zero exit

Now the error paths. Each bad command line produces a one-line message on stderr and a non-zero exit — and `echo "exit $?"` reads that status back. An unknown command:

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json frobnicate; echo "exit $?"
todo: unknown command: frobnicate
exit 2
```

Exit `2` — the `usage` code from `EXIT`. The other usage mistakes behave the same way: `add` with no text, `done` with a non-numeric id, and the thrown unknown-flag error that `parse` caught and converted:

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json add; echo "exit $?"
todo: add needs some text
exit 2
```

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json done xyz; echo "exit $?"
todo: done needs a numeric id
exit 2
```

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json --bogus list; echo "exit $?"
todo: Unknown option '--bogus'. To specify a positional argument starting with a '-', place it at the end of the command after '--', as in '-- "--bogus"
exit 2
```

The last one is the `ERR_PARSE_ARGS_UNKNOWN_OPTION` throw from the first lesson — but now, because `parse` wraps `parseArgs` in a `try`/`catch`, it arrives as a clean `todo:` line with exit `2` instead of a stack trace. That is the whole point of catching at the edge. And because the message is on stderr, discarding stderr leaves stdout empty while the exit status still reports the failure:

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json frobnicate 2>/dev/null; echo "exit $?"
exit 2
```

Nothing on stdout, exit `2`: a caller that only reads stdout gets no spurious output, and a caller that checks the status still learns it failed. That is the contract a well-behaved tool keeps.

```quiz
id: oe-exitcode
question: "`main` ends with `return exitCodeFor(parsed.error.code)` and the file sets `process.exitCode = main(...)`. Why return the code rather than call `process.exit(code)` inside `main`?"
options:
  - text: "Returning keeps `main` a plain function that a test can call and assert on; `process.exit` would kill the test process"
    correct: true
  - "`process.exit` is deprecated"
  - "`process.exitCode` runs faster"
  - "`main` cannot access `process` directly"
explain: "`main` returns the status and the thin entry assigns it to `process.exitCode`. That separation lets a test import `main`, call it, and check the returned number — whereas `process.exit` would tear down the test runner mid-assertion."
```

```mistakes
- **Printing errors to stdout.** `console.log(err)` puts the error on stdout, where it pollutes a redirected or piped result. Diagnostics belong on stderr (`process.stderr.write` / `console.error`).
- **Exiting zero on failure.** If the process returns `0` after an error, every `&&` and `if` that calls your tool is misled. Map each failure to a non-zero code and set `process.exitCode`.
- **Calling `process.exit` deep in the logic.** It tears the process down immediately — flushing problems, untestable functions. Return a status up to the thin entry and let it set `process.exitCode`.
- **Letting `parseArgs` throw reach the user.** Wrap it in `try`/`catch` at the edge and convert the throw into a typed `usage` error, so the user sees one clean line instead of an internal stack trace.
- **Forgetting the `import.meta.main` guard.** Without it, importing the file for a test runs `main` against the test runner's argv as a side effect. Guard the entry so the module can be imported safely.
```

## Practice

```task
id: oe-exit-status
title: Separate streams and set the exit status
goal: |
  Work in `~/lab/a-cli-tool`. Write `check-age.ts` that reads one positional argument, an age. If it is a non-negative integer, print `age: <n>` to **stdout** and exit `0`. Otherwise print `bad age: <value>` to **stderr** and exit `1` (set `process.exitCode`, do not call `process.exit`).

  `node check-age.ts 40` prints `age: 40` on stdout and exits 0. `node check-age.ts old` prints `bad age: old` on stderr and exits 1.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Read `process.argv[2]`, convert with `Number(...)`, and test `Number.isInteger(n) && n >= 0`."
  - "Write good output with `console.log` (stdout) and the error with `console.error` (stderr)."
  - "Set `process.exitCode = 1` on the bad path instead of calling `process.exit`."
checks:
  - name: A valid age prints to stdout and exits 0
    run: cd /home/learner/lab/a-cli-tool && node check-age.ts 40 2>/dev/null; echo "exit $?"
    expect: |
      age: 40
      exit 0
  - name: A bad age goes to stderr, leaving stdout empty, and exits 1
    run: cd /home/learner/lab/a-cli-tool && node check-age.ts old 2>/dev/null; echo "exit $?"
    expect: exit 1
  - name: The error message is on stderr
    run: cd /home/learner/lab/a-cli-tool && node check-age.ts old 2>&1 1>/dev/null
    expect: "bad age: old"
solution: |
  cd ~/lab/a-cli-tool
  cat > check-age.ts <<'EOF'
  const raw = process.argv[2] ?? ""
  const n = Number(raw)
  if (Number.isInteger(n) && n >= 0) {
    console.log(`age: ${n}`)
  } else {
    console.error(`bad age: ${raw}`)
    process.exitCode = 1
  }
  EOF
  node check-age.ts 40
  node check-age.ts old
```

```task
id: oe-typed-errors
title: Map typed errors to exit codes
goal: |
  Still in `~/lab/a-cli-tool`, write `codes.ts` with a `CliError` union of two variants — `{ code: "usage"; message: string }` and `{ code: "notFound"; message: string }` — and an `exitCodeFor` that maps `usage` to `2` and `notFound` to `3` through a `Record<CliError["code"], number>`. Then a tiny program: read `process.argv[2]`; if it is `missing`, fail with a `notFound` error; if it is empty, fail with a `usage` error; otherwise print `found: <value>`. On failure, print `error: <message>` to stderr and set `process.exitCode` from `exitCodeFor`.

  `node codes.ts apple` prints `found: apple` (exit 0). `node codes.ts missing` exits 3. `node codes.ts` (no argument) exits 2.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Type the map as `Record<CliError[\"code\"], number>` so the compiler requires an entry for every code."
  - "Build the error as a `CliError` value, then `console.error(\"error: \" + err.message)` and `process.exitCode = exitCodeFor(err.code)`."
  - "Treat a missing argument (`process.argv[2]` is `undefined`) as the empty/usage case."
checks:
  - name: A normal value prints and exits 0
    run: cd /home/learner/lab/a-cli-tool && node codes.ts apple 2>/dev/null; echo "exit $?"
    expect: |
      found: apple
      exit 0
  - name: notFound maps to exit 3
    run: cd /home/learner/lab/a-cli-tool && node codes.ts missing >/dev/null 2>&1; echo "exit $?"
    expect: exit 3
  - name: usage maps to exit 2
    run: cd /home/learner/lab/a-cli-tool && node codes.ts >/dev/null 2>&1; echo "exit $?"
    expect: exit 2
solution: |
  cd ~/lab/a-cli-tool
  cat > codes.ts <<'EOF'
  type CliError =
    | { code: "usage"; message: string }
    | { code: "notFound"; message: string }

  const EXIT: Record<CliError["code"], number> = { usage: 2, notFound: 3 }
  function exitCodeFor(code: CliError["code"]): number {
    return EXIT[code]
  }

  const arg = process.argv[2]
  let error: CliError | undefined
  if (arg === undefined || arg === "") {
    error = { code: "usage", message: "need a value" }
  } else if (arg === "missing") {
    error = { code: "notFound", message: `no such thing: ${arg}` }
  }

  if (error) {
    console.error(`error: ${error.message}`)
    process.exitCode = exitCodeFor(error.code)
  } else {
    console.log(`found: ${arg}`)
  }
  EOF
  node codes.ts apple
  node codes.ts missing || echo "exit $?"
  node codes.ts || echo "exit $?"
```
