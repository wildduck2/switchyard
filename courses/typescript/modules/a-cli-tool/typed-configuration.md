---
id: typed-configuration
title: "Typed configuration"
summary: "Flags cover one invocation, but a tool also reads settings that persist — a config file in the project, environment variables in the shell — and those arrive as `unknown`: a parsed JSON blob or a `process.env` string that might be anything, or missing, or wrong; this lesson defines the config shape once as a Zod schema, derives the static `Config` type from it with `z.infer`, and uses `parse` and `safeParse` to turn untrusted input into a fully-typed value with defaults applied — then layers the three sources, defaults under the file under the environment, so the most specific setting wins."
minutes: 26
objectives:
  - "Define a config schema with Zod and derive its type with `z.infer`"
  - "Apply per-field defaults so missing settings are filled in, not `undefined`"
  - "Validate a config file with `parse` (throws) and `safeParse` (returns a result)"
  - "Turn Zod issues into a short, readable error report and a non-zero exit"
  - "Layer defaults, a config file and environment variables so the most specific wins"
sources:
  - title: "Zod — TypeScript-first schema validation"
    url: https://zod.dev/
  - title: "Node.js: fs.readFileSync(path[, options])"
    url: https://nodejs.org/api/fs.html#fsreadfilesyncpath-options
  - title: "MDN: JSON.parse()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/JSON/parse
resources:
  - title: "Zod on npm"
    url: https://www.npmjs.com/package/zod
    kind: reference
    note: "Version and install notes for the `zod` package this lab uses; the schema API — `.default()`, `.int()`, `.positive()`, `safeParse` — is documented from the home page."
  - title: "Node.js: process.env"
    url: https://nodejs.org/api/process.html#processenv
    kind: docs
    note: "How environment variables reach a Node program: always strings or `undefined`, which is why the environment layer coerces `TODO_LIMIT` with `Number(...)` before Zod checks it."
---

## Config is untrusted input

Command-line flags are one source of settings, but they describe a single invocation. A tool also has settings that persist across runs: which file to store tasks in, whether to colourise output, how many items to show. Those live in a config file the user edits — say `.todorc.json` — and in environment variables. Both are *outside* your program, which means both are `unknown` from the type system's point of view: `JSON.parse` returns `any`, a hand-written config file can contain anything, and `process.env.TODO_LIMIT` is a `string | undefined` that might read `"twenty"`. You cannot trust the shape, so you validate it at the boundary and hand the rest of the program a value it *can* trust.

This is the job [[runtime-validation]] set up in general; here you apply it to one concrete thing — the tool's config — with Zod. The pattern is: write the schema once, let the static type and the runtime check both come from it, and never let an unvalidated blob past the edge.

## One schema, and the type comes from it

Define the config shape as a Zod schema, then derive the TypeScript type from the schema with `z.infer`. Write it as `config.ts`:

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
  let raw: unknown
  try {
    raw = JSON.parse(readFileSync(path, "utf8"))
  } catch {
    // No config file: every field falls back to its default.
    return ConfigSchema.parse({})
  }
  return ConfigSchema.parse(raw)
}

const path = process.argv[2] ?? ".todorc.json"
console.log(loadConfig(path))
EOF
```

The schema is the whole specification. `file` is a string that defaults to `"todos.json"`. `color` is a boolean defaulting to `true`. `limit` is a number that must be an integer (`.int()`) and greater than zero (`.positive()`), defaulting to `20`. `type Config = z.infer<typeof ConfigSchema>` reads that shape back out as a static type — `{ file: string; color: boolean; limit: number }` — so you write the shape exactly once and the type stays in lockstep with the validation. Change the schema and the type changes with it; they can never drift.

`loadConfig` reads the file, and if it cannot — missing file, unreadable — it parses `{}` instead, which makes every field fall back to its default. That `catch` is deliberate: an absent config file is normal, not an error. Write a valid config and load it:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > valid.todorc.json <<'EOF'
{ "file": "work.json", "limit": 5 }
EOF

$ node config.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 5 }
```

The file set `file` and `limit`; `color` was absent, so the schema filled in its default `true`. What came back is a complete, typed `Config` — no missing fields, no `undefined`. And if the file is missing entirely, the defaults carry the whole thing:

```console runnable
$ cd ~/lab/a-cli-tool

$ node config.ts nope.json
{ file: 'todos.json', color: true, limit: 20 }
```

```quiz
id: tc-infer
question: "What does `type Config = z.infer<typeof ConfigSchema>` give you?"
options:
  - text: "The static TypeScript type matching the schema, so the shape is written once and the type and the runtime check never drift"
    correct: true
  - "A runtime function that validates values"
  - "A deep copy of the schema object"
  - "Nothing at runtime, and nothing useful at compile time either"
explain: "`z.infer` reads a schema's TypeScript type back out. You define the shape once as a Zod schema — which also does the runtime validation — and derive the static type from it, so the two cannot disagree."
```

## parse throws; safeParse hands you a result

`ConfigSchema.parse(x)` returns a typed value on success and *throws* a `ZodError` on failure. For a config file the user typed by hand, a thrown error with a stack trace is a poor experience. Watch what a bad value produces — `limit: -3` violates `.positive()` — with the raw `parse` (this throws, so the block shows the error, not a clean exit):

```console
$ cat > bad.todorc.json <<'EOF'
{ "file": "work.json", "limit": -3 }
EOF

$ node config.ts bad.todorc.json
...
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
...
```

The information is all there — `path: ["limit"]`, `message: "Too small: expected number to be >0"` — but it is buried in a stack trace. The fix is `safeParse`, which never throws: it returns `{ success: true, data }` or `{ success: false, error }`, so you can inspect the issues and print something a human reads. Write `config_safe.ts`:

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

export function loadConfig(path: string): Config {
  let text: string
  try {
    text = readFileSync(path, "utf8")
  } catch {
    return ConfigSchema.parse({})
  }
  const result = ConfigSchema.safeParse(JSON.parse(text))
  if (!result.success) {
    console.error(`Invalid config in ${path}:`)
    for (const issue of result.error.issues) {
      console.error(`  ${issue.path.join(".") || "(root)"}: ${issue.message}`)
    }
    process.exit(1)
  }
  return result.data
}

const path = process.argv[2] ?? ".todorc.json"
console.log(loadConfig(path))
EOF
```

On failure it walks `result.error.issues` — each issue has a `path` (the field that failed) and a `message` — prints one readable line per problem to stderr, and exits non-zero. On success, `result.data` is the typed, defaulted `Config`. Run it against the bad file:

```console runnable
$ cd ~/lab/a-cli-tool

$ node config_safe.ts bad.todorc.json; echo "exit $?"
Invalid config in bad.todorc.json:
  limit: Too small: expected number to be >0
exit 1
```

A clean two lines and a non-zero exit — a message the user can act on, and a status a script can test. The good file still works and exits zero:

```console runnable
$ cd ~/lab/a-cli-tool

$ node config_safe.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 5 }
```

```quiz
id: tc-safeparse
question: "Why prefer `safeParse` over `parse` when loading a user-edited config file?"
options:
  - text: "`safeParse` returns a `{ success, data | error }` result instead of throwing, so you can print a readable error and exit cleanly rather than show a stack trace"
    correct: true
  - "`safeParse` is faster"
  - "`parse` does not apply defaults but `safeParse` does"
  - "`safeParse` skips validation and always succeeds"
explain: "Both validate and both apply defaults. The difference is failure handling: `parse` throws a `ZodError`, while `safeParse` returns a discriminated result you can branch on — ideal for turning a bad config into a one-line message and a non-zero exit."
```

## Layer the environment on top

A config file is one source; the environment is another. The convention is a precedence order: built-in defaults at the bottom, the config file over them, environment variables over that — so the most specific setting wins. Because `process.env` values are always strings (or `undefined`), the environment layer has to convert before Zod checks the types. Write `config_env.ts`:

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
  try {
    return JSON.parse(readFileSync(path, "utf8"))
  } catch {
    return {}
  }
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

The spread `{ ...fromFile(path), ...fromEnv() }` is the precedence: the environment object comes last, so where it sets a key it overrides the file. Then one `parse` validates the merged object and fills defaults for anything neither source provided. With no environment set, you get the file's values:

```console runnable
$ cd ~/lab/a-cli-tool

$ node config_env.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 5 }
```

Set `TODO_LIMIT` in the environment and it wins over the file's `limit`:

```console runnable
$ cd ~/lab/a-cli-tool

$ TODO_LIMIT=3 node config_env.ts valid.todorc.json
{ file: 'work.json', color: true, limit: 3 }
```

The environment-only fields fall back to the file or the defaults. With no config file at all but `TODO_LIMIT` set, the default `file` and the environment `limit` combine:

```console runnable
$ cd ~/lab/a-cli-tool

$ TODO_LIMIT=7 node config_env.ts nope.json
{ file: 'todos.json', color: true, limit: 7 }
```

One schema still validates everything, whichever layer a value came from. If `TODO_LIMIT` were `"-1"` or `"abc"`, the same `.int().positive()` check that guards the file would reject it — the environment is not a bypass around validation, it is just another untrusted source feeding the same schema.

```mistakes
- **Trusting `JSON.parse`.** It returns `any`, so every property is silently typed as whatever you assume. Run the result through a schema before using it; that is the whole point of validating at the boundary.
- **Writing the type and the schema separately.** Define the schema and derive the type with `z.infer`. A hand-written `interface Config` next to the schema will drift the first time you change one and forget the other.
- **Using `parse` for user-edited input.** It throws a `ZodError` with a stack trace. Use `safeParse` and print the `issues` as plain lines when the input comes from a human.
- **Forgetting environment values are strings.** `process.env.TODO_LIMIT` is `"7"`, not `7`. Coerce before validating, or a numeric field silently fails its type check.
- **Getting the precedence backwards.** In `{ ...file, ...env }` the later spread wins. Put the most specific source last, or the environment override you intended will be shadowed by the file.
```

## Practice

```task
id: tc-schema
title: Validate a config with a Zod schema
goal: |
  Work in `~/lab/a-cli-tool`. Write `settings.ts` that defines a Zod schema for an object with two fields — `name` (a string, default `"anon"`) and `retries` (an integer, zero or greater, default `3`) — reads a JSON file named on the command line, validates it with `safeParse`, and on success prints the parsed object. On failure it must print a line starting `invalid:` and exit non-zero.

  For a file holding `{ "name": "ada" }` it prints:

  ```
  { name: 'ada', retries: 3 }
  ```

  For a file holding `{ "retries": -1 }` it prints a line starting with `invalid:` and exits 1.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
  printf '%s\n' '{ "name": "ada" }' > good.json
  printf '%s\n' '{ "retries": -1 }' > bad.json
hints:
  - "The schema: `z.object({ name: z.string().default(\"anon\"), retries: z.number().int().min(0).default(3) })`."
  - "`retries` zero-or-greater is `.int().min(0)` (or `.nonnegative()`), not `.positive()` — `.positive()` would reject `0`."
  - "On `!result.success`, print `invalid:` plus the issues and call `process.exit(1)`; otherwise `console.log(result.data)`."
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
  Still in `~/lab/a-cli-tool`, write `resolve.ts` that resolves a single setting `limit`: it starts from a default of `10`, reads `limit` from a JSON file `conf.json` if present, and lets the environment variable `APP_LIMIT` override both. It validates the final value as a positive integer with Zod and prints `limit=<n>`.

  With `conf.json` holding `{ "limit": 5 }` and no environment variable, it prints `limit=5`. With `APP_LIMIT=2` set, it prints `limit=2`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  printf '%s\n' '{ "limit": 5 }' > conf.json
hints:
  - "Merge with precedence: start from `{ limit: 10 }`, spread the file over it, then set `limit` from `process.env.APP_LIMIT` (converted with `Number(...)`) if it is set."
  - "Validate the merged `limit` with `z.number().int().positive()` and read `.limit` off the parsed object."
  - "`process.env.APP_LIMIT` is a string; wrap it with `Number(...)` before Zod sees it."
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
