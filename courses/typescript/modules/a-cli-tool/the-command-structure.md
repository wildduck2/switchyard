---
id: the-command-structure
title: "The command structure"
summary: "A tool with the subcommands `add`, `list` and `done` is a set of alternatives that each carry different data, which is exactly what a discriminated union keyed on a `kind` field models. This lesson models the commands that way and writes the core as one pure function, `run(cmd, tasks)`, which takes a command and the current tasks and returns the next tasks and the text to print. All file reading and writing lives in a separate small store, so the core stays testable. The `switch` ends with a `never` assignment that makes the compiler reject the code on the day you add a fourth command and forget to handle it."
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
    note: "Background on union types and on the literal types such as `\"add\"` and `\"list\"` that make the tag of a discriminated union work."
---

## Subcommands are a union

`todo add "buy milk"`, `todo list --all` and `todo done 3` are three subcommands, and each carries different data. `add` needs text, `list` needs a flag and `done` needs an id. One type with every field optional, such as `{ kind: string; text?: string; id?: number; all?: boolean }`, is the wrong model. It lets you build nonsense like an `add` with an `id` and no `text`, and every handler has to check again which fields are really there. The right model is a discriminated union. It has one variant per command, each variant has exactly the fields its command needs, and a shared literal field called `kind` tags them all. [[unions-and-literals]] covers the pattern, and this lesson applies it to the command set of a tool.

Keep the task data itself in a small store module, separate from the command logic. Write `store.ts`.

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
```

These commands print nothing. `Task` is the one data shape the whole tool revolves around. `load` reads the JSON file and returns its tasks. When the read fails because there is no file yet, `load` returns an empty list, because a first run has no file and that is not an error. The `try` covers only the read, for the same reason as in the last lesson. A `tasks.json` that exists but holds broken JSON makes `JSON.parse` throw. If the `catch` swallowed that too, `load` would return an empty list, the next `add` would save that list, and every task the user had would be gone. A crash is much better than that.

The `as Task[]` cast trusts the file without a schema. That is a reasonable trade here because this tool is the only program that writes the file, while the config file of the last lesson is edited by hand. `save` writes the list back as indented JSON with a final newline. Those two functions are the whole of the file handling, and everything else in the tool stays pure.

## run is a pure function

Now the core. Write it as one function, `run`, that takes a `Command` and the current `Task[]` and returns a `Result`, which holds the next `Task[]` and the text to print. It touches no files and never calls `console`. It only computes. That is what lets the last lesson of this module test it with plain function calls, with no files and no captured output. Write `commands.ts`.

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

These commands print nothing. `switch (cmd.kind)` is the discriminant at work. Inside `case "add"` the compiler has narrowed `cmd` to the `add` variant, so `cmd.text` is available with the type `string`, and `cmd.id` would be a compile error, because the `add` variant has no `id`. Each branch sees exactly the fields its command carries.

- `add` picks the next id, one more than the largest id so far, or `1` for an empty list. It returns a new array with the new task at the end.
- `list` keeps every task when `all` is true, or only the open ones otherwise. Each line starts with `x` for a finished task or a space for an open one. When nothing is left to show, the output is `(no tasks)`.
- `done` returns a new array in which the matching task is a copy with `done: true`.

`run` never changes the array it was given. It builds new ones with `[...tasks, ...]` and `tasks.map(...)`. It returns the new `tasks` and the `output` string and leaves the caller to decide what to do with them, such as printing the text and saving the list.

## Drive it and watch the state thread through

Because `run` returns the next `tasks`, you drive the tool by passing the `tasks` of each result into the next call. A small driver plays out a session and prints each command before its output.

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
  console.log(JSON.stringify(cmd))
  console.log(result.output)
}
EOF

$ node demo3.ts
{"kind":"add","text":"write the parser"}
added #1: write the parser
{"kind":"add","text":"ship the CLI"}
added #2: ship the CLI
{"kind":"done","id":1}
completed #1
{"kind":"list","all":false}
  #2 ship the CLI
```

The output comes in pairs, the command as JSON and then the text `run` returned for it. The two adds create ids 1 and 2. `done` with id 1 marks the first task finished. The plain `list` has `all: false`, so it hides the finished task and shows only `#2`. The line starts with two spaces, the space that marks an open task and the space before `#2`. The line `tasks = result.tasks` is the whole state machine. `run` never changed anything in place. It returned new lists, and the driver kept the latest one.

Type-check the three files together to confirm the imports and the narrowing line up. Start without any extra flag.

```console runnable
$ cd ~/lab/a-cli-tool

$ tsc --noEmit --types node demo3.ts; echo "exit $?"
demo3.ts(1,35): error TS5097: An import path can only end with a '.ts' extension when 'allowImportingTsExtensions' is enabled.
exit 1
```

`tsc` refuses the `./commands.ts` path at line 1, column 35. By default the compiler expects an import to name the JavaScript file it will emit, and a `.ts` file does not exist after compiling. Line 2 is not flagged because `import type` is erased completely and never reaches Node. `--allowImportingTsExtensions` lifts the rule. The compiler accepts that flag only when it will not emit JavaScript that points at missing `.ts` files, as with `--noEmit` here. The packaging lesson uses `rewriteRelativeImportExtensions` instead, which emits JavaScript and rewrites these paths to `.js`.

```console runnable
$ cd ~/lab/a-cli-tool

$ tsc --noEmit --types node --allowImportingTsExtensions demo3.ts; echo "exit $?"
exit 0
```

`tsc` printed no errors, and `exit 0` confirms the check passed for all three files, because `tsc` follows the imports from `demo3.ts`. Node itself wants these `.ts` paths, since it runs the source files directly, and [[module-resolution]] covers this explicit-extension style.

```quiz
id: cs-discriminated
question: "Why model the commands as `{ kind: \"add\"; text: string } | { kind: \"list\"; all: boolean } | { kind: \"done\"; id: number }` rather than one object with optional fields?"
options:
  - text: "Each variant carries exactly its own fields, because `switch (cmd.kind)` then narrows to the right shape and invalid combinations cannot be built"
    correct: true
  - "It makes the JSON file smaller on disk, because a union stores fewer keys"
  - "Optional fields are not allowed in TypeScript, because every property must be present"
  - "A union runs faster at runtime than an object, because the tag is checked by the engine"
explain: "A discriminated union ties each `kind` to exactly the data that command needs. Narrowing on the `kind` tag gives each branch the correct fields, and the type system forbids nonsense like an `add` with an `id`, which a single object full of optional fields would allow."
```

## The never check catches the command you forget to add

The `default` branch is not dead code. Look at it again.

```ts
    default: {
      const exhaustive: never = cmd
      throw new Error(`unknown command: ${JSON.stringify(exhaustive)}`)
    }
```

By the time control reaches `default`, every known `kind` has been handled, so the compiler has narrowed `cmd` down to `never`, the empty type. Assigning it to `const exhaustive: never` type-checks precisely because nothing is left. On the day you add a fourth command to the union and forget its `case`, that command survives to `default`, `cmd` is no longer `never` there, and the assignment fails to compile. `exhaustive_demo.ts` adds a `clear` variant and handles only `add`.

```console runnable
$ cd ~/lab/a-cli-tool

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

$ node exhaustive_demo.ts
add x

$ tsc --noEmit --types node exhaustive_demo.ts; echo "exit $?"
exhaustive_demo.ts(10,13): error TS2322: Type '{ kind: "clear"; }' is not assignable to type 'never'.
exit 1
```

`node` ran the file without complaint and printed `add x`, because Node strips types without checking them. Only `tsc` sees the problem. The error is at line 10, column 13, the name `exhaustive`, and it says `{ kind: "clear"; }` is not assignable to `never`. The compiler names the exact variant you failed to handle. A command added to the union and never wired into `run` would otherwise show up at runtime, if anyone noticed at all. The check turns it into a compile error that points at the missing case, and it costs three lines in a branch you hope never runs. [[narrowing]] covers exhaustiveness checking in general.

```quiz
id: cs-never
question: "In the `default` branch, why does `const exhaustive: never = cmd` start failing to compile after you add a new `kind` to the union without a matching `case`?"
options:
  - text: "The new variant is not narrowed away before `default`, because no `case` handles it, so `cmd` is not `never` there and cannot be assigned to a `never` variable"
    correct: true
  - "`never` variables cannot be reassigned, because they are constants"
  - "The `switch` statement caps out at three cases, because the compiler limits branches"
  - "`JSON.stringify` rejects the new variant at runtime, because it cannot print it"
explain: "Once every handled `kind` is eliminated, the type left in `default` is `never`. Add an unhandled variant and it survives to `default`, so `cmd` has that variant's type, not `never`. Assigning it to a `never` binding is the compile error `TS2322`, and the message names the case you missed."
```

```mistakes
- **Using one object with optional fields for all commands.** It permits impossible combinations and forces every handler to check again which fields exist. A discriminated union gives each command exactly its fields.
- **Doing file work or printing inside `run`.** Once the core reads files or calls `console.log`, you cannot test it without a real file and captured output. Keep it pure, so it returns the next state and the text, and let the caller print and save.
- **Mutating the input `tasks`.** Returning a new array with `[...tasks]` or `tasks.map(...)` keeps `run` predictable and makes it safe to call from tests and drivers. Changing the array in place leaks state between calls.
- **Catching parse errors while loading saved data.** A `catch` around `JSON.parse` turns a corrupted `tasks.json` into an empty list, and the next save writes that empty list over the user's tasks. Catch only the missing file.
- **Dropping the `never` default.** Without it, a command with no `case` falls through at runtime without any warning. The `never` assignment turns that into a compile error that names the missing variant.
```

## Practice

```task
id: cs-run-core
title: Build the pure command core
goal: |
  Work in `~/lab/a-cli-tool`. Write `core.ts`. It exports a discriminated union `Op` with the variants `{ kind: "inc"; by: number }` and `{ kind: "reset" }`, and a pure function `apply(op: Op, total: number): number` that returns the new total. `inc` adds `by` and `reset` returns `0`. Close the `switch` with a `never` exhaustiveness default. In the same file, a driver starts from `0`, runs `inc 5`, `inc 2`, `reset` and `inc 1`, and prints the running total after each step, one per line.

  The first check runs `node core.ts` and expects the four lines `5`, `7`, `0` and `1`. The second runs `tsc --noEmit --types node core.ts` and expects it to pass.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Inside `apply`, `switch (op.kind)`. The `\"inc\"` case returns `total + op.by` and the `\"reset\"` case returns `0`."
  - "In the `default`, write `const exhaustive: never = op` before throwing, so a future variant is caught."
  - "Thread the total through a loop with `total = apply(op, total)` and log `total` after each step."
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
  Still in `~/lab/a-cli-tool`, write `shape.ts` with the union `Shape = { kind: "circle"; r: number } | { kind: "square"; side: number } | { kind: "triangle"; base: number; height: number }`. Add an `area(s: Shape): number` function that handles only `circle` and `square` and ends with a `never` exhaustiveness `default`. Because `triangle` has no case, the file must fail to type-check.

  The compile error is the goal. The check runs `tsc --noEmit --types node shape.ts`, counts the lines that mention `TS2322` and expects `1`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "A circle's area is `Math.PI * s.r * s.r` and a square's is `s.side * s.side`. Leave out `triangle` on purpose."
  - "Keep the `default` with `const exhaustive: never = s`. That assignment is what fails, because `triangle` survives to `default`."
  - "You do not need to run the file, because the point is that `tsc` rejects it. Pipe its output through `grep TS2322` to see the error."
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
