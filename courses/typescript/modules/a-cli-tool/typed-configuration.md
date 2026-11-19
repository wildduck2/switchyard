---
id: typed-configuration
title: "Typed configuration"
summary: "Flags cover one run of the tool, but a tool also reads settings that persist, from a config file in the project and from environment variables in the shell. Both arrive as `unknown`, a parsed JSON value or a `process.env` string that might be anything, might be missing or might be wrong. This lesson defines the shape of the config once as a Zod schema and derives the static `Config` type from it with `z.infer`. It uses `parse` and `safeParse` to turn untrusted input into a fully typed value with defaults filled in. Then it layers three sources, defaults under the file under the environment, so the most specific setting wins."
minutes: 26
objectives:
  - "Define a config schema with Zod and derive its type with `z.infer`"
  - "Apply per-field defaults so missing settings are filled in, not `undefined`"
  - "Validate a config file with `parse`, which throws, and with `safeParse`, which returns a result"
  - "Turn Zod issues into a short, readable error report and a non-zero exit"
  - "Layer defaults, a config file and environment variables so the most specific wins"
sources:
  - title: "Zod: TypeScript-first schema validation"
    url: https://zod.dev/
  - title: "Node.js: fs.readFileSync(path[, options])"
    url: https://nodejs.org/api/fs.html#fsreadfilesyncpath-options
  - title: "MDN: JSON.parse()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/parse
resources:
  - title: "Zod on npm"
    url: https://www.npmjs.com/package/zod
    kind: reference
    note: "Version and install notes for the `zod` package this lab uses. The home page documents the schema API this lesson relies on, including `.default()`, `.int()`, `.positive()` and `safeParse`."
  - title: "Node.js: process.env"
    url: https://nodejs.org/api/process.html#processenv
    kind: docs
    note: "How environment variables reach a Node program. Every value is a string or `undefined`, which is why the environment layer converts `TODO_LIMIT` with `Number(...)` before Zod checks it."
---

## Config is untrusted input

Command-line flags are one source of settings, but they describe a single run. A tool also has settings that persist across runs, such as which file stores the tasks, whether to colorize output and how many items to show. Those live in a config file the user edits, such as `.todorc.json`, and in environment variables. Both come from outside your program, so the type system cannot know their shape. `JSON.parse` returns `any`, a hand-edited config file can hold anything, and `process.env.TODO_LIMIT` is a `string | undefined` that might read `"twenty"`. You cannot trust the shape, so you validate it at the boundary and hand the rest of the program a value it can trust.

[[runtime-validation]] covers this job in general. This lesson applies it to one concrete thing, the config of the tool, with Zod. The pattern is to write the schema once, let the static type and the runtime check both come from it, and never let an unchecked value past the edge.

## One schema, and the type comes from it

Define the config shape as a Zod schema, then derive the TypeScript type from the schema with `z.infer`. Write it as `config.ts`.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > config.ts <<'EOF'
import { readFileSync } from "node:fs"
import { z } from "zod"

const ConfigSchema = z.object({
  file: z.string().default("todos.json"),
  color: z.boolean().default(true),
  limit: z.number().int().positive().default(20),
})

export type Config = z.infer<typeof ConfigSchema>

export function loadConfig(path: string): Config {
  let text: string
  try {
    text = readFileSync(path, "utf8")
  } catch {
    // No config file: every field falls back to its default.
    return ConfigSchema.parse({})
  }
  return ConfigSchema.parse(JSON.parse(text))
}

const path = process.argv[2] ?? ".todorc.json"
console.log(loadConfig(path))
EOF
```

These commands print nothing. The schema is the whole specification.

- `file` is a string with the default `"todos.json"`.
- `color` is a boolean with the default `true`.
- `limit` is a number that `.int()` requires to be an integer and `.positive()` requires to be greater than zero, with the default `20`.

`type Config = z.infer<typeof ConfigSchema>` reads that shape back out as the static type `{ file: string; color: boolean; limit: number }`. You write the shape once, and the type always matches the validation. Change the schema and the type changes with it, so the two can never drift apart.

`loadConfig` tries to read the file. If the read fails because the file does not exist, it parses `{}` instead, and every field falls back to its default. That `catch` is deliberate, because a missing config file is normal and not an error. The `try` covers only the read, though. `JSON.parse` and the schema run outside it, so a file that exists but is broken still fails loudly. If the `try` wrapped the parse too, a typo in the config file would quietly give the user every default, and they would never learn why their settings were ignored.

Write a valid config and load it.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > valid.todorc.json <<'EOF'
{ "file": "work.json", "limit": 5 }
EOF

$ node config.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 5 }
```

The file set `file` and `limit`. It did not mention `color`, so the schema filled in the default `true`. What came back is a complete `Config` with every field present and none of them `undefined`. When the file is missing, the defaults supply the whole value.

```console runnable
$ cd ~/lab/a-cli-tool

$ node config.ts nope.json
{ file: 'todos.json', color: true, limit: 20 }
```

There is no `nope.json`, so `readFileSync` threw, the `catch` parsed `{}` and all three fields came from their defaults.

```quiz
id: tc-infer
question: "What does `type Config = z.infer<typeof ConfigSchema>` give you?"
options:
  - text: "The static TypeScript type that matches the schema, because `z.infer` reads the type out of the same declaration that does the runtime check"
    correct: true
  - "A runtime function that validates values, because `z.infer` compiles the schema into a checker"
  - "A deep copy of the schema object, because `typeof` copies the value it names"
  - "Nothing useful, because types and schemas cannot be connected"
explain: "`z.infer` reads the TypeScript type of a schema. You define the shape once as a Zod schema, which also does the runtime validation, and derive the static type from it, so the two cannot disagree."
```

## parse throws, safeParse hands you a result

`ConfigSchema.parse(x)` returns a typed value on success and throws a `ZodError` on failure. For a config file the user typed by hand, a thrown error with a stack trace is a poor experience. Give `config.ts` a file whose `limit` of `-3` breaks `.positive()`.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > bad.todorc.json <<'EOF'
{ "file": "work.json", "limit": -3 }
EOF

$ node config.ts bad.todorc.json; echo "exit $?"
file:///home/learner/lab/a-cli-tool/config.ts:20
  return ConfigSchema.parse(JSON.parse(text))
                      ^

ZodError: [
  {
    "origin": "number",
    "code": "too_small",
    "minimum": 0,
    "inclusive": false,
    "path": [
      "limit"
    ],
    "message": "Too small: expected number to be >0"
  }
]
    at loadConfig (file:///home/learner/lab/a-cli-tool/config.ts:20:23)
    at file:///home/learner/lab/a-cli-tool/config.ts:24:13
    at ModuleJob.run (node:internal/modules/esm/module_job:561:25)
    at async node:internal/modules/esm/loader:647:26
    at async asyncRunEntryPointWithESMLoader (node:internal/modules/run_main:101:5)

Node.js v24.22.2
exit 1
```

Nothing caught the error, so Node printed its crash report.

- The first three lines point at line 20 of `config.ts`, the `ConfigSchema.parse` call, with a caret under `parse`.
- The `ZodError` message is a JSON array with one entry for each problem. Here there is one issue. `origin` says the failing value was a number. `code` is `too_small`. `minimum` is `0`, and `inclusive: false` means the value must be strictly greater than it, which is what `.positive()` asks for. `path` is `["limit"]`, the field that failed, and `message` is the readable summary.
- The `at` lines are the stack, from `loadConfig` out to Node's module loader.
- The last two lines are the Node version and the exit status 1 of an uncaught exception.

Everything the user needs is in there, the field and the reason, but it is buried in a crash report. The fix is `safeParse`, which never throws. It returns `{ success: true, data }` or `{ success: false, error }`, so you can read the issues and print something a person can act on. A config file can also fail one step earlier, when it is not valid JSON at all, and `JSON.parse` throws a `SyntaxError` of its own. `config_safe.ts` turns both failures into the same short report.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > config_safe.ts <<'EOF'
import { readFileSync } from "node:fs"
import { z } from "zod"

const ConfigSchema = z.object({
  file: z.string().default("todos.json"),
  color: z.boolean().default(true),
  limit: z.number().int().positive().default(20),
})

export type Config = z.infer<typeof ConfigSchema>

function fail(path: string, lines: string[]): never {
  console.error(`Invalid config in ${path}:`)
  for (const line of lines) console.error(`  ${line}`)
  process.exit(1)
}

export function loadConfig(path: string): Config {
  let text: string
  try {
    text = readFileSync(path, "utf8")
  } catch {
    return ConfigSchema.parse({})
  }
  let raw: unknown
  try {
    raw = JSON.parse(text)
  } catch {
    fail(path, ["the file is not valid JSON"])
  }
  const result = ConfigSchema.safeParse(raw)
  if (!result.success) {
    fail(path, result.error.issues.map((issue) => `${issue.path.join(".") || "(root)"}: ${issue.message}`))
  }
  return result.data
}

const path = process.argv[2] ?? ".todorc.json"
console.log(loadConfig(path))
EOF
```

These commands print nothing. The script works in these steps.

1. The read sits alone in its `try`, so a missing file still means the defaults.
2. `JSON.parse` sits in a second `try`. A file with broken JSON reaches `fail` with the line `the file is not valid JSON`.
3. `safeParse` checks the parsed value. When `result.success` is `false`, the code maps each entry of `result.error.issues` to one line made of its `path` joined with dots and its `message`. An issue on the whole object has an empty path, so the line shows `(root)` instead.
4. `fail` prints a heading and those lines to stderr, then exits with status 1. Its return type is `never`, so after each call to `fail` the compiler knows the code does not continue. That is why `raw` counts as assigned after the second `try`, and why `result.data` is a `Config` on the last line.

Run it against the bad file.

```console runnable
$ cd ~/lab/a-cli-tool

$ node config_safe.ts bad.todorc.json; echo "exit $?"
Invalid config in bad.todorc.json:
  limit: Too small: expected number to be >0
exit 1
```

Two clean lines and a non-zero exit. The first line names the file, and the second names the field and the reason. The status of 1 is what a script tests for. Now break the JSON itself with a trailing comma, a common slip when editing by hand.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > broken.todorc.json <<'EOF'
{ "file": "work.json", "limit": 5, }
EOF

$ node config_safe.ts broken.todorc.json; echo "exit $?"
Invalid config in broken.todorc.json:
  the file is not valid JSON
exit 1
```

The `SyntaxError` from `JSON.parse` became the same kind of report, with no stack trace. The good file still loads and exits with status 0.

```console runnable
$ cd ~/lab/a-cli-tool

$ node config_safe.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 5 }
```

```quiz
id: tc-safeparse
question: "Why prefer `safeParse` over `parse` when loading a config file the user edits by hand?"
options:
  - text: "`safeParse` returns a result instead of throwing, because it reports failure as `{ success: false, error }` that you can turn into a readable message and a clean exit"
    correct: true
  - "`safeParse` is faster, because it skips the refinements"
  - "`parse` does not apply defaults, because only `safeParse` fills in missing fields"
  - "`safeParse` always succeeds, because it skips validation"
explain: "Both validate and both apply defaults. The difference is how failure arrives. `parse` throws a `ZodError`, while `safeParse` returns a tagged result you can branch on, which suits turning a bad config into a one-line message and a non-zero exit."
```

## Layer the environment on top

A config file is one source, and the environment is another. The usual order of precedence puts the built-in defaults at the bottom, the config file over them and environment variables over that, so the most specific setting wins. Every value in `process.env` is a string or `undefined`, so the environment layer has to convert numbers before Zod checks the types. Write `config_env.ts`.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > config_env.ts <<'EOF'
import { readFileSync } from "node:fs"
import { z } from "zod"

const ConfigSchema = z.object({
  file: z.string().default("todos.json"),
  color: z.boolean().default(true),
  limit: z.number().int().positive().default(20),
})

export type Config = z.infer<typeof ConfigSchema>

function fromFile(path: string): Record<string, unknown> {
  let text: string
  try {
    text = readFileSync(path, "utf8")
  } catch {
    return {}
  }
  return JSON.parse(text)
}

function fromEnv(): Record<string, unknown> {
  const out: Record<string, unknown> = {}
  if (process.env.TODO_FILE) out.file = process.env.TODO_FILE
  if (process.env.TODO_LIMIT) out.limit = Number(process.env.TODO_LIMIT)
  return out
}

const path = process.argv[2] ?? ".todorc.json"
const merged = { ...fromFile(path), ...fromEnv() }
console.log(ConfigSchema.parse(merged))
EOF
```

These commands print nothing. `fromFile` returns the parsed file, or `{}` when there is no file, and like `config.ts` it lets broken JSON throw. `fromEnv` copies only the variables that are set, and it converts `TODO_LIMIT` with `Number(...)` because the schema expects a number. The spread `{ ...fromFile(path), ...fromEnv() }` is the precedence. The environment object comes last, so a key it sets overrides the same key from the file. Then one `parse` validates the merged object and fills in defaults for anything neither source provided. With no environment variable set, you get the values from the file.

```console runnable
$ cd ~/lab/a-cli-tool

$ node config_env.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 5 }
```

Set `TODO_LIMIT` for one command and it wins over the `limit` in the file.

```console runnable
$ cd ~/lab/a-cli-tool

$ TODO_LIMIT=3 node config_env.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 3 }
```

`file` still came from the config file and `color` from its default, while `limit` came from the environment. With no config file at all, the default `file` and the environment `limit` combine.

```console runnable
$ cd ~/lab/a-cli-tool

$ TODO_LIMIT=7 node config_env.ts nope.json
{ file: 'todos.json', color: true, limit: 7 }
```

One schema still validates everything, whichever layer a value came from. The environment is not a way around validation. It is one more untrusted source that feeds the same schema. A value of `-1` would fail `.positive()` exactly as it did in the file. A value that is not a number at all fails one step earlier.

```console runnable
$ cd ~/lab/a-cli-tool

$ TODO_LIMIT=abc node config_env.ts nope.json; echo "exit $?"
file:///home/learner/lab/a-cli-tool/config_env.ts:31
console.log(ConfigSchema.parse(merged))
                         ^

ZodError: [
  {
    "expected": "number",
    "code": "invalid_type",
    "received": "NaN",
    "path": [
      "limit"
    ],
    "message": "Invalid input: expected number, received NaN"
  }
]
    at file:///home/learner/lab/a-cli-tool/config_env.ts:31:26
    at ModuleJob.run (node:internal/modules/esm/module_job:561:25)
    at async node:internal/modules/esm/loader:647:26
    at async asyncRunEntryPointWithESMLoader (node:internal/modules/run_main:101:5)

Node.js v24.22.2
exit 1
```

`Number("abc")` is `NaN`. Its type in JavaScript is `number`, but Zod's `z.number()` refuses `NaN`, so the issue has the code `invalid_type` with `"received": "NaN"` and the path `["limit"]`. The report points at line 31, the `parse` call. This script uses `parse` to stay short, so the failure is a crash. A tool you ship would report it the way `config_safe.ts` does.

```mistakes
- **Trusting `JSON.parse`.** It returns `any`, so every property takes whatever type you assume. Run the result through a schema before you use it, because checking at the boundary is the whole point.
- **Wrapping `JSON.parse` in the same `try` as the read.** A missing file and a broken file then look the same, and a typo in the config quietly turns into all the defaults. Catch the read alone, and report a parse failure.
- **Writing the type and the schema separately.** Define the schema and derive the type with `z.infer`. A hand-written `interface Config` next to the schema drifts the first time you change one and forget the other.
- **Using `parse` for input a person edits.** It throws a `ZodError` with a stack trace. Use `safeParse` and print the `issues` as plain lines when the input comes from a human.
- **Forgetting that environment values are strings.** `process.env.TODO_LIMIT` is `"7"`, not `7`. Convert it before validating, or the numeric field fails with `Invalid input: expected number, received string`.
- **Getting the precedence backwards.** In `{ ...file, ...env }` the later spread wins. Put the most specific source last, or the file shadows the environment override you meant to apply.
```

## Practice

```task
id: tc-schema
title: Validate a config with a Zod schema
goal: |
  Work in `~/lab/a-cli-tool`, where the setup leaves `good.json` holding `{ "name": "ada" }` and `bad.json` holding `{ "retries": -1 }`. Write `settings.ts`. It defines a Zod schema for an object with two fields. `name` is a string with the default `"anon"`, and `retries` is an integer of zero or more with the default `3`. The script reads the JSON file named on the command line and validates it with `safeParse`. On success it prints the parsed object. On failure it prints a first line that starts with `invalid:` and exits with status 1.

  The first check runs `node settings.ts good.json` and expects `{ name: 'ada', retries: 3 }`. The second runs `node settings.ts bad.json` and expects `exit 1`. The third expects the first line of output from `bad.json` to start with `invalid`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
  printf '%s\n' '{ "name": "ada" }' > good.json
  printf '%s\n' '{ "retries": -1 }' > bad.json
hints:
  - "The schema: `z.object({ name: z.string().default(\"anon\"), retries: z.number().int().min(0).default(3) })`."
  - "Zero or more is `.int().min(0)` or `.int().nonnegative()`. Do not use `.positive()`, because it rejects `0`."
  - "When `result.success` is false, print `invalid:` and the issues, then call `process.exit(1)`. Otherwise print `result.data` with `console.log`."
checks:
  - name: A valid file parses and fills the default
    run: cd /home/learner/lab/a-cli-tool && node settings.ts good.json
    expect: "{ name: 'ada', retries: 3 }"
  - name: An invalid file is reported and exits non-zero
    run: cd /home/learner/lab/a-cli-tool && node settings.ts bad.json >/dev/null 2>&1; echo "exit $?"
    expect: exit 1
  - name: The error message starts with invalid
    run: cd /home/learner/lab/a-cli-tool && node settings.ts bad.json 2>&1 | head -1 | grep -o '^invalid'
    expect: invalid
solution: |
  cd ~/lab/a-cli-tool
  cat > settings.ts <<'EOF'
  import { readFileSync } from "node:fs"
  import { z } from "zod"

  const Schema = z.object({
    name: z.string().default("anon"),
    retries: z.number().int().min(0).default(3),
  })

  const path = process.argv[2] ?? "settings.json"
  const result = Schema.safeParse(JSON.parse(readFileSync(path, "utf8")))
  if (!result.success) {
    console.error("invalid:")
    for (const issue of result.error.issues) {
      console.error(`  ${issue.path.join(".") || "(root)"}: ${issue.message}`)
    }
    process.exit(1)
  }
  console.log(result.data)
  EOF
  node settings.ts good.json
  node settings.ts bad.json || echo "exit $?"
```

```task
id: tc-env-override
title: Let an environment variable win over the file
goal: |
  Still in `~/lab/a-cli-tool`, where the setup leaves `conf.json` holding `{ "limit": 5 }`, write `resolve.ts`. It resolves one setting, `limit`. It starts from a default of `10`, takes `limit` from `conf.json` when the file exists, and lets the environment variable `APP_LIMIT` override both. It validates the final value as a positive integer with Zod and prints `limit=` followed by the number.

  The first check runs `node resolve.ts` with no environment variable and expects `limit=5`. The second runs `APP_LIMIT=2 node resolve.ts` and expects `limit=2`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  printf '%s\n' '{ "limit": 5 }' > conf.json
hints:
  - "Merge in order of precedence. Start from `{ limit: 10 }`, spread the file over it, then set `limit` from `process.env.APP_LIMIT` when that variable is set."
  - "Validate the merged object with `z.object({ limit: z.number().int().positive() })` and read `.limit` from the parsed result."
  - "`process.env.APP_LIMIT` is a string, so wrap it in `Number(...)` before Zod sees it."
checks:
  - name: The file value is used when no env var is set
    run: cd /home/learner/lab/a-cli-tool && node resolve.ts
    expect: limit=5
  - name: The environment variable overrides the file
    run: cd /home/learner/lab/a-cli-tool && APP_LIMIT=2 node resolve.ts
    expect: limit=2
solution: |
  cd ~/lab/a-cli-tool
  cat > resolve.ts <<'EOF'
  import { readFileSync } from "node:fs"
  import { z } from "zod"

  function fromFile(): Record<string, unknown> {
    try {
      return JSON.parse(readFileSync("conf.json", "utf8"))
    } catch {
      return {}
    }
  }

  const merged: Record<string, unknown> = { limit: 10, ...fromFile() }
  if (process.env.APP_LIMIT) merged.limit = Number(process.env.APP_LIMIT)

  const Schema = z.object({ limit: z.number().int().positive() })
  const config = Schema.parse(merged)
  console.log(`limit=${config.limit}`)
  EOF
  node resolve.ts
  APP_LIMIT=2 node resolve.ts
```
