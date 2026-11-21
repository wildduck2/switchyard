---
id: output-and-errors
title: "Output and errors"
summary: "The pure core computes, and the entry point decides where the result goes and which status the process exits with. Those are separate channels. Normal output goes to stdout and diagnostics go to stderr. A zero exit means success and a non-zero exit means failure, so the tool fits into a pipeline and a script can tell whether it worked. This lesson writes the `cli.ts` entry that wires parsing to the core and the store. It models failures as a typed `CliError` union mapped to exit codes, adds a `--json` mode, and guards the entry with `import.meta.main` so the file can run as a program and also be imported by tests."
minutes: 27
objectives:
  - "Send normal output to stdout and diagnostics to stderr"
  - "Set the process exit status with `process.exitCode`, zero for success and non-zero for failure"
  - "Model failures as a typed `CliError` union and map each to an exit code"
  - "Turn a thrown `parseArgs` error into a clean usage message at the edge"
  - "Add a `--json` output mode, and guard the entry with `import.meta.main`"
sources:
  - title: "Node.js: process (exit codes and exitCode)"
    url: https://nodejs.org/api/process.html
  - title: "TypeScript Handbook: Narrowing (discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "GNU Bash manual: Exit Status"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
    kind: reference
    note: "The shell convention the tool follows. `0` means success and any other value means failure, and that is what `&&`, `||` and `if` test."
  - title: "MDN: the console API"
    url: https://developer.mozilla.org/en-US/docs/Web/API/console
    kind: docs
    note: "Why `console.log` writes to stdout and `console.error` writes to stderr, the two streams this lesson keeps separate."
---

## Two output streams, one exit status

The core from the last lesson returns data, the next `tasks` and an `output` string. The entry point decides what to do with that data, where to print it, whether to save it and which status to exit with. Those decisions follow a convention that every command-line tool shares, and following it is what lets your tool fit into pipelines and scripts.

Normal output goes to stdout. Diagnostics such as errors and warnings go to stderr, a separate stream. Then `todo list > out.txt` captures the task list without an error message leaking into the file, and a person still sees the error on the terminal. Every process also exits with a status code. `0` means success and any other value means failure. That number is what `todo list && echo ok` tests, what a CI step checks and what `if todo done 5; then ...` branches on. Get these right and your tool composes with others. Put errors on stdout or exit with `0` after a failure, and the tool lies to every script that calls it.

## Model failures as values

Before you wire up the entry, give failures a type. Instead of throwing strings around, model the ways the tool can fail as a small discriminated union and map each failure to an exit code in one place. [[errors-and-result-types]] covers this errors-as-values approach. Recreate the project so far, so this lesson works even if you start here, and add `errors.ts`.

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
```

These commands print nothing. `store.ts` and `commands.ts` are the files from the last lesson. `CliError` names the two ways the tool can fail. A `usage` error is a bad command line, and a `notFound` error is an id that is not in the list. Each carries a message for a person to read.

`EXIT` maps each `code` to a process exit status, `2` for `usage` and `3` for `notFound`. Its type is `Record<CliError["code"], number>`, so the compiler makes you give every error code an exit status. Add a third kind of error later and the `Record` will not type-check until you give it a status too. `exitCodeFor` is the single lookup that the entry uses to turn a failure into a number. Bash builtins return `2` for incorrect usage, and `3` is free for the tool's own kind of failure.

## The entry wires parsing to the core

Now write `cli.ts`, the entry point. It does four things in order.

1. It parses argv into either a command or a `CliError`.
2. If parsing failed, it reports the error and returns its exit code.
3. Otherwise it loads the tasks, checks that a `done` names a task that exists, runs the command and saves when the state changed.
4. It prints the result as text, or as JSON with `--json`.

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

These commands print nothing. The first line, `#!/usr/bin/env node`, matters in the packaging lesson, and Node skips it when you run the file with `node cli.ts`.

`parse` is the argument layer from the first lesson, grown up. It passes `argv` to `parseArgs` explicitly through `args`, so a test can hand it any list of words. It wraps `parseArgs` in a `try` and `catch`, so a thrown unknown-option error becomes a `usage` error instead of a stack trace. Then it turns the first positional into a `Command` and checks the words after it. `add` needs some text, and `done` needs an integer id. It returns a `Parsed` value, which is either `{ ok: true, cmd, file, json }` or `{ ok: false, error }`. Nothing is thrown across the boundary. The failure is a value that the caller branches on.

`main` branches on that value.

- When `parsed.ok` is false, `main` calls `fail`, which writes the message to stderr with `process.stderr.write` and returns the exit code for the error.
- On success it loads the tasks. For a `done`, it checks with `tasks.some(...)` that a task has that id. If none does, it fails with a `notFound` error before anything runs or is saved. Without this check, `todo done 9` on a list with no task 9 would print `completed #9`, save an unchanged list and exit with `0`, which reports success for a command that did nothing. The check lives in `main` because `main` has the loaded tasks, and `run` keeps its simple contract of a command in and a result out.
- It runs the command and saves the result, except for `list`, which changes nothing.
- It prints the task list as JSON for `--json`, and the `output` text of the core otherwise. Then it returns `0`.

`main` returns the status instead of calling `process.exit` itself, which keeps it a plain function that a test can call.

The last three lines are the entry guard. `import.meta.main` is `true` only when this file is the program Node was started with. Run `node cli.ts` and it is `true`, so `main` runs and its return value becomes `process.exitCode`. Import `cli.ts` from a test and it is `false`, so importing does not run `main`, and the test calls `parse` and `main` itself with arguments it controls. One file plays two roles, a program and a module. Node added `import.meta.main` in version 24.2.0, and the lab runs Node 24.22.2.

## Run it: output, and a saved file

Give it a real session. `--file` points at a file in the project folder, and `rm -f` makes sure the session starts from an empty list.

```console runnable
$ cd ~/lab/a-cli-tool

$ rm -f tasks.json

$ node cli.ts --file tasks.json add "write the parser"
added #1: write the parser
```

`rm -f` prints nothing, even when the file does not exist. There was no `tasks.json`, so `load` returned an empty list and the new task got id 1. Add a second task and finish the first.

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json add "ship the CLI"
added #2: ship the CLI

$ node cli.ts --file tasks.json done 1
completed #1
```

Each command was a separate run of the program. The second `add` found the task saved by the first, so its id is 2, and `done 1` found task 1. Look at what is on disk now.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat tasks.json
[
  {
    "id": 1,
    "text": "write the parser",
    "done": true
  },
  {
    "id": 2,
    "text": "ship the CLI",
    "done": false
  }
]
```

This is the array that `save` wrote, indented by two spaces. Task 1 has `"done": true` from the last command, and task 2 is still open. List what is left.

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json list
  #2 ship the CLI
```

The plain `list` hid the finished task. Pass `--all` to see everything, or `--json` to get output a program can read instead of formatted lines.

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json list --all
x #1 write the parser
  #2 ship the CLI

$ node cli.ts --file tasks.json list --json
[{"id":1,"text":"write the parser","done":true},{"id":2,"text":"ship the CLI","done":false}]
```

With `--all`, task 1 appears with its `x` mark. With `--json`, the same command prints the whole task list as one line of JSON. `--json` prints every task, finished or not, because it prints `result.tasks`, the data, and not `result.output`, the rendering for people. A person reads the first shape and a script parses the second.

```quiz
id: oe-streams
question: "Why does `main` write errors with `process.stderr.write` but normal output with `process.stdout.write`?"
options:
  - text: "So that redirecting stdout with `todo list > out.txt` captures only the real output, because errors go to a separate stream that still reaches the terminal"
    correct: true
  - "Because stderr is faster than stdout, because it skips buffering"
  - "Because `process.stdout` cannot print strings, because it only accepts buffers"
  - "There is no difference, because the two streams are interchangeable"
explain: "stdout carries the real output of the program and stderr carries diagnostics. Keeping them apart means a pipe or redirect of stdout gets clean data, and error messages still appear for a person instead of disappearing into a redirected file."
```

## Failure: a message on stderr and a non-zero exit

Now the error paths. Each bad command produces a one-line message on stderr and a non-zero exit, and `echo "exit $?"` prints that status. Start with a task that does not exist.

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json done 9; echo "exit $?"
todo: no task #9
exit 3
```

The `notFound` check in `main` caught it before `run` and `save`, so the file on disk did not change. The status is `3`, the `notFound` code from `EXIT`. Next, an unknown command.

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json frobnicate; echo "exit $?"
todo: unknown command: frobnicate
exit 2
```

The status is `2`, the `usage` code from `EXIT`. The other usage mistakes behave the same way. Try `add` with no text, `done` with an id that is not a number, and the unknown flag from the first lesson.

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json add; echo "exit $?"
todo: add needs some text
exit 2

$ node cli.ts --file tasks.json done xyz; echo "exit $?"
todo: done needs a numeric id
exit 2

$ node cli.ts --file tasks.json --bogus list; echo "exit $?"
todo: Unknown option '--bogus'. To specify a positional argument starting with a '-', place it at the end of the command after '--', as in '-- "--bogus"
exit 2
```

`add` with nothing after it joined an empty list of words into `""`, which `parse` rejects. `Number("xyz")` is `NaN`, which is not an integer. The last one is the `ERR_PARSE_ARGS_UNKNOWN_OPTION` error from the first lesson. `parse` caught the throw, so it arrives as one clean `todo:` line with status `2` instead of a stack trace. That is the point of catching at the edge.

The messages go to stderr, so throwing stderr away leaves stdout empty while the status still reports the failure.

```console runnable
$ cd ~/lab/a-cli-tool

$ node cli.ts --file tasks.json frobnicate 2>/dev/null; echo "exit $?"
exit 2
```

`2>/dev/null` sent the error message to `/dev/null`, so the only line left is the one from `echo`. A caller that reads only stdout gets no stray text, and a caller that checks the status still learns the command failed. That is the contract a well-behaved tool keeps.

```quiz
id: oe-exitcode
question: "`main` ends with a returned status and the file sets `process.exitCode = main(...)`. Why return the code rather than call `process.exit(code)` inside `main`?"
options:
  - text: "Returning keeps `main` a plain function that a test can call and check, because `process.exit` would end the test process itself"
    correct: true
  - "`process.exit` is deprecated, because Node removed it from ES modules"
  - "`process.exitCode` runs faster, because it skips the shutdown hooks"
  - "`main` cannot reach `process` directly, because it is an exported function"
explain: "`main` returns the status and the thin entry at the bottom assigns it to `process.exitCode`. That split lets a test import `main`, call it and check the returned number, while `process.exit` would stop the test runner in the middle of its work."
```

```mistakes
- **Printing errors to stdout.** `console.log(err)` puts the error on stdout, where it pollutes a redirected or piped result. Diagnostics belong on stderr, through `process.stderr.write` or `console.error`.
- **Exiting with zero on failure.** If the process returns `0` after an error, every `&&` and `if` that calls your tool is misled. A `done` for a task that does not exist is a failure too. Map each failure to a non-zero code and set `process.exitCode`.
- **Calling `process.exit` deep in the logic.** It ends the process at once, even with writes to stdout still pending, and a function that calls it cannot be tested. Return a status to the thin entry and let it set `process.exitCode`.
- **Letting a `parseArgs` throw reach the user.** Wrap the call in `try` and `catch` at the edge and turn the throw into a typed `usage` error, so the user sees one clean line instead of a stack trace.
- **Forgetting the `import.meta.main` guard.** Without it, importing the file in a test runs `main` with the test runner's argv as a side effect. Guard the entry so the module can be imported safely.
```

## Practice

```task
id: oe-exit-status
title: Separate streams and set the exit status
goal: |
  Work in `~/lab/a-cli-tool`. Write `check-age.ts`, which reads one positional argument, an age. If it is an integer of zero or more, print `age: ` followed by the number to stdout and exit with status 0. Otherwise print `bad age: ` followed by the argument to stderr and exit with status 1. Set `process.exitCode` instead of calling `process.exit`.

  The first check runs `node check-age.ts 40` with stderr discarded and expects `age: 40` and `exit 0`. The second runs `node check-age.ts old` with stderr discarded and expects only `exit 1`. The third keeps only stderr from `node check-age.ts old` and expects `bad age: old`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Read `process.argv[2]`, convert it with `Number(...)` and test `Number.isInteger(n) && n >= 0`."
  - "`console.log` writes to stdout and `console.error` writes to stderr."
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
  Still in `~/lab/a-cli-tool`, write `codes.ts`. It defines a `CliError` union with the variants `{ code: "usage"; message: string }` and `{ code: "notFound"; message: string }`, and an `exitCodeFor` function that maps `usage` to `2` and `notFound` to `3` through a `Record<CliError["code"], number>`. The program then reads `process.argv[2]`. A missing or empty argument is a `usage` error, the word `missing` is a `notFound` error, and any other value prints `found: ` followed by the value. On failure it prints `error: ` and the message to stderr and sets `process.exitCode` from `exitCodeFor`.

  The first check runs `node codes.ts apple` and expects `found: apple` and `exit 0`. The second runs `node codes.ts missing` and expects `exit 3`. The third runs `node codes.ts` with no argument and expects `exit 2`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Type the map as `Record<CliError[\"code\"], number>` so the compiler requires an entry for every code."
  - "Build the error as a `CliError` value, then call `console.error(\"error: \" + err.message)` and set `process.exitCode = exitCodeFor(err.code)`."
  - "With no argument, `process.argv[2]` is `undefined`. Treat that the same as an empty string, as a `usage` error."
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
