---
id: the-command-structure
title: "The command structure"
summary: "A tool with subcommands — `add`, `list`, `done` — is a set of alternatives that each carry different data, which is exactly a discriminated union keyed on a `kind` field; this lesson models the commands that way, writes the core as one pure function `run(cmd, tasks)` that takes a command and the current tasks and returns the next tasks plus the text to print, keeps all file I/O in a separate tiny store so the core stays testable, and closes the `switch` with the `never` assignment that makes the compiler reject the code the day you add a fourth command and forget to handle it."
minutes: 26
objectives:
  - "Model subcommands as a discriminated union keyed on `kind`"
  - "Write the core as a pure `run(cmd, tasks)` that returns the next state and output"
  - "Keep file reads and writes in a separate store, apart from the logic"
  - "Narrow a union with `switch (cmd.kind)` and get the right fields in each branch"
  - "Make missing cases a compile error with a `never` exhaustiveness check"
sources:
  - title: "TypeScript Handbook: Narrowing (discriminated unions, never)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
  - title: "Node.js: fs.writeFileSync(file, data[, options])"
    url: https://nodejs.org/api/fs.html#fswritefilesyncfile-data-options
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "Background on union types and the literal types (`\"add\"`, `\"list\"`) that make a discriminated union's tag work."
---

## Subcommands are a union

`todo add "buy milk"`, `todo list --all`, `todo done 3` — three subcommands, each carrying different data. `add` needs text, `list` needs a flag, `done` needs an id. Reaching for a bag-of-optionals type — `{ kind: string; text?: string; id?: number; all?: boolean }` — is the wrong move: it lets you build nonsense like an `add` with an `id` and no `text`, and every handler has to re-check which fields are actually present. The right model is a discriminated union, one variant per command, each with exactly the fields that command needs, all tagged by a shared literal field — `kind`. This is the pattern [[unions-and-literals]] introduced, applied to a tool's command set.

Keep the task data itself in a small store module, separate from the command logic. Write `store.ts`:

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
```

`Task` is the one data shape the whole tool revolves around. `load` reads the JSON file and, if it is missing or unreadable, returns an empty list — a first run has no file yet, and that is not an error. `save` writes the list back as pretty JSON. That is the *entire* I/O surface: two functions, both about moving `Task[]` to and from disk. Everything else stays pure.

## run is a pure function

Now the core. Write it as one function, `run`, that takes a `Command` and the current `Task[]` and returns a `Result` — the next `Task[]` and the text to print. It touches no files and calls no `console`; it just computes. That is what makes it testable later, in [[testing]], without a filesystem or captured output. Write `commands.ts`:

```console runnable
$ cd ~/lab/a-cli-tool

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
```

`switch (cmd.kind)` is the discriminant in action. Inside `case "add"`, the compiler has narrowed `cmd` to the `add` variant, so `cmd.text` is available and typed `string` — and `cmd.id` would be a compile error, because the `add` variant has no `id`. Each branch sees exactly the fields its command carries. `run` returns both the new `tasks` (built immutably — `[...tasks, ...]`, `tasks.map(...)`, never a mutation of the input) and the `output` string, leaving the decision of *what to do* with them — print, save — to the caller.

## Drive it and watch the state thread through

Because `run` returns the next `tasks`, you drive the tool by feeding each result's `tasks` into the next call. Write a small driver to see a session play out:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > demo3.ts <<'EOF'
import { run, type Command } from "./commands.ts"
import type { Task } from "./store.ts"

let tasks: Task[] = []
const script: Command[] = [
  { kind: "add", text: "write the parser" },
  { kind: "add", text: "ship the CLI" },
  { kind: "done", id: 1 },
  { kind: "list", all: false },
]

for (const cmd of script) {
  const result = run(cmd, tasks)
  tasks = result.tasks
  console.log(`$ todo ${cmd.kind}`)
  console.log(result.output)
}
EOF

$ node demo3.ts
$ todo add
added #1: write the parser
$ todo add
added #2: ship the CLI
$ todo done
completed #1
$ todo list
  #2 ship the CLI
```

Follow the state: two adds build ids 1 and 2, `done 1` marks the first complete, and the plain `list` — `all: false` — hides the done task and shows only `#2`. The `tasks = result.tasks` line is the whole state machine; `run` never mutated anything, it returned new lists, and the driver kept the latest. Type-check the three files together to confirm the imports and the narrowing all line up:

```console runnable
$ cd ~/lab/a-cli-tool

$ tsc --noEmit --types node --allowImportingTsExtensions demo3.ts

$ echo "exit $?"
exit 0
```

The `--allowImportingTsExtensions` flag is what lets the imports name `./store.ts` and `./commands.ts` with their real `.ts` extensions — the explicit-extension style [[module-resolution]] covered, which Node's own loader also wants.

```quiz
id: cs-discriminated
question: "Why model the commands as `{ kind: \"add\"; text: string } | { kind: \"list\"; all: boolean } | { kind: \"done\"; id: number }` rather than one object with optional fields?"
options:
  - text: "Each variant carries exactly its own fields, so `switch (cmd.kind)` narrows to the right shape and invalid combinations cannot be constructed"
    correct: true
  - "It makes the JSON file smaller on disk"
  - "Optional fields are not allowed in TypeScript"
  - "A union runs faster at runtime than an object"
explain: "A discriminated union ties each `kind` to exactly the data that command needs. Narrowing on the `kind` tag gives each branch the correct fields, and the type system forbids nonsense like an `add` with an `id` — which a single bag-of-optionals object would allow."
```

## The never check catches the command you forget to add

The `default` branch is not dead code. Look at it again:

```text
    default: {
      const exhaustive: never = cmd
      throw new Error(`unknown command: ${JSON.stringify(exhaustive)}`)
    }
```

Inside `default`, every known `kind` has already been handled, so the compiler has narrowed `cmd` down to `never` — the empty type. Assigning it to `const exhaustive: never` type-checks precisely *because* nothing is left. The day you add a fourth command to the union and forget to write its `case`, that command is no longer eliminated, so `cmd` is not `never` in `default`, and the assignment fails to compile. Add a `clear` variant to a copy of the union without handling it and see the compiler stop you (this is a type error, so `tsc` exits non-zero):

```console
$ cat > exhaustive_demo.ts <<'EOF'
type Command =
  | { kind: "add"; text: string }
  | { kind: "clear" }

function handle(cmd: Command): string {
  switch (cmd.kind) {
    case "add":
      return `add ${cmd.text}`
    default: {
      const exhaustive: never = cmd
      throw new Error(`unhandled: ${JSON.stringify(exhaustive)}`)
    }
  }
}

console.log(handle({ kind: "add", text: "x" }))
EOF

$ tsc --noEmit --types node exhaustive_demo.ts
exhaustive_demo.ts(10,13): error TS2322: Type '{ kind: "clear"; }' is not assignable to type 'never'.
```

`TS2322: Type '{ kind: "clear"; }' is not assignable to type 'never'` is the compiler naming the exact command you failed to handle. This turns "I added a command and forgot to wire it up somewhere" — a bug you would otherwise find at runtime, if at all — into a compile error that points straight at the missing case. It is the single most valuable line in a command dispatcher, and it costs three lines in a branch you hope never runs. This is the exhaustiveness checking [[narrowing]] introduced, earning its keep in real code.

```quiz
id: cs-never
question: "In the `default` branch, why does `const exhaustive: never = cmd` start failing to compile after you add a new `kind` to the union without a matching `case`?"
options:
  - text: "The new variant is no longer narrowed away before `default`, so `cmd` is not `never` there, and a non-`never` value cannot be assigned to a `never` variable"
    correct: true
  - "`never` variables are not allowed to be reassigned"
  - "The `switch` statement caps out at three cases"
  - "`JSON.stringify` rejects the new variant at runtime"
explain: "Once every handled `kind` is eliminated, the remaining type in `default` is `never`. Add an unhandled variant and it survives to `default`, so `cmd` is that variant, not `never` — and assigning it to a `never` binding is a compile error (`TS2322`) that names the case you missed."
```

```mistakes
- **Using one object with optional fields for all commands.** It permits impossible combinations and forces every handler to re-check which fields exist. A discriminated union gives each command exactly its fields.
- **Doing I/O inside `run`.** The moment the core reads files or calls `console.log`, you cannot test it without a filesystem and captured output. Keep it pure — return the next state and the text — and let the caller print and save.
- **Mutating the input `tasks`.** Returning a new array (`[...tasks]`, `tasks.map(...)`) keeps `run` predictable and makes it safe to call in tests and drivers. In-place mutation leaks state between calls.
- **Dropping the `never` default.** Without it, forgetting a command's `case` is a silent runtime fall-through. The `never` assignment converts that into a compile error that names the missing variant.
```

## Practice

```task
id: cs-run-core
title: Build the pure command core
goal: |
  Work in `~/lab/a-cli-tool`. Write `core.ts` that exports a discriminated union `Op` with two variants — `{ kind: "inc"; by: number }` and `{ kind: "reset" }` — and a pure function `apply(op: Op, total: number): number` that returns the new total: `inc` adds `by`, `reset` returns `0`. Close the `switch` with a `never` exhaustiveness default.

  Also write a driver that runs `inc 5`, `inc 2`, `reset`, `inc 1` starting from `0` and prints the running total after each, one per line. Its output must be:

  ```
  5
  7
  0
  1
  ```
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "`apply` is `switch (op.kind)`: `case \"inc\"` returns `total + op.by`, `case \"reset\"` returns `0`."
  - "In the `default`, write `const exhaustive: never = op` before throwing, so a future variant is caught."
  - "Thread the total: `total = apply(op, total)` in a loop, logging `total` each time."
checks:
  - name: The driver prints the running totals
    run: cd /home/learner/lab/a-cli-tool && node core.ts
    expect: |
      5
      7
      0
      1
  - name: It type-checks
    run: cd /home/learner/lab/a-cli-tool && tsc --noEmit --types node core.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/a-cli-tool
  cat > core.ts <<'EOF'
  export type Op =
    | { kind: "inc"; by: number }
    | { kind: "reset" }

  export function apply(op: Op, total: number): number {
    switch (op.kind) {
      case "inc":
        return total + op.by
      case "reset":
        return 0
      default: {
        const exhaustive: never = op
        throw new Error(`unknown op: ${JSON.stringify(exhaustive)}`)
      }
    }
  }

  let total = 0
  const script: Op[] = [
    { kind: "inc", by: 5 },
    { kind: "inc", by: 2 },
    { kind: "reset" },
    { kind: "inc", by: 1 },
  ]
  for (const op of script) {
    total = apply(op, total)
    console.log(total)
  }
  EOF
  tsc --noEmit --types node core.ts && echo ok
  node core.ts
```

```task
id: cs-exhaustive
title: Make a forgotten case fail to compile
goal: |
  Still in `~/lab/a-cli-tool`, write `shape.ts` with a union `Shape = { kind: "circle"; r: number } | { kind: "square"; side: number } | { kind: "triangle"; base: number; height: number }` and an `area(s: Shape): number` function that handles **only** `circle` and `square`, with a `never` exhaustiveness `default`. Because `triangle` is unhandled, the file must fail to type-check with a `TS2322` error.

  The goal is the compile error: `tsc --noEmit --types node shape.ts` must report `TS2322`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Handle `circle` (`Math.PI * s.r * s.r`) and `square` (`s.side * s.side`), but deliberately leave out `triangle`."
  - "Keep the `default` with `const exhaustive: never = s` — that assignment is what fails, because `triangle` survives to `default`."
  - "Do not run the file; the point is that `tsc` rejects it. Capture the error with `grep`."
checks:
  - name: tsc reports the exhaustiveness error
    run: cd /home/learner/lab/a-cli-tool && tsc --noEmit --types node shape.ts 2>&1 | grep -c TS2322
    expect: '1'
solution: |
  cd ~/lab/a-cli-tool
  cat > shape.ts <<'EOF'
  type Shape =
    | { kind: "circle"; r: number }
    | { kind: "square"; side: number }
    | { kind: "triangle"; base: number; height: number }

  export function area(s: Shape): number {
    switch (s.kind) {
      case "circle":
        return Math.PI * s.r * s.r
      case "square":
        return s.side * s.side
      default: {
        const exhaustive: never = s
        throw new Error(`unknown shape: ${JSON.stringify(exhaustive)}`)
      }
    }
  }
  EOF
  tsc --noEmit --types node shape.ts 2>&1 | grep TS2322
```
