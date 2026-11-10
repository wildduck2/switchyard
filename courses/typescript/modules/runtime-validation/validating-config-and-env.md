---
id: validating-config-and-env
title: "Validating config and env"
summary: "Configuration is the boundary your program crosses on its very first line, and it is the one that lies most quietly: every value in `process.env` is a `string` or `undefined`, so the `PORT` you treat as a number is really the text `\"8080\"`, and a missing variable is `undefined` masquerading as a default. This lesson builds a Zod schema that coerces and checks the environment at startup, fails fast with a readable message when it is wrong, walks into the `z.coerce.boolean` trap where `\"false\"` becomes `true` and climbs out with `z.stringbool`, and finishes by typing `process.env` itself with `@types/node` so the static and runtime checks agree."
minutes: 24
objectives:
  - "Explain why every `process.env` value is `string | undefined` and must be coerced"
  - "Build a Zod schema that coerces `PORT` to a number and constrains `NODE_ENV` to an enum"
  - "Validate at startup and fail fast with a readable message and a non-zero exit"
  - "Avoid the `z.coerce.boolean` trap, where any non-empty string is `true`, with `z.stringbool`"
  - "Type `process.env` with `@types/node` so the compiler sees it too"
sources:
  - title: "Zod: coercion"
    url: https://zod.dev/api?id=coercion
  - title: "Node.js: process.env"
    url: https://nodejs.org/api/process.html#processenv
  - title: "Zod: stringbool"
    url: https://zod.dev/api?id=stringbool
resources:
  - title: "Zod: defaults and optional"
    url: https://zod.dev/api?id=defaults
    kind: reference
    note: "How `.default(...)` and `.optional()` behave, which is exactly what you need for config values that may be absent. Read it when deciding what a missing variable should become."
  - title: "The Twelve-Factor App: config"
    url: https://12factor.net/config
    kind: docs
    note: "The widely-cited argument for keeping config in the environment rather than in code. Useful background for why this boundary exists at all."
---

## The environment is all strings

Your program's first boundary is its configuration. Before it serves a request or reads a file, it reads `process.env` — the port to listen on, the database URL, which mode it is in — and every one of those values is a `string`, or `undefined` if the variable was never set. There are no numbers, no booleans, no enums in the environment; there is text, and the absence of text. A `PORT` of `8080` is really the five characters `"8080"`, and the "boolean" `DEBUG` is the string `"true"`, `"false"`, `"1"`, or nothing at all.

That makes config a textbook boundary: untyped data entering on line one, which the whole program then trusts. If it is wrong — a non-numeric port, a misspelled mode, a missing secret — you want to find out at startup, with a clear message, not three hours later when the first request hits the bad value. The tool is the one from the rest of this module: a schema that validates, plus **coercion** to turn the strings into the types you actually want.

```console runnable
$ mkdir -p ~/lab/runtime-validation/config

$ cd ~/lab/runtime-validation/config

$ cat > env.ts <<'EOF'
import { z } from "zod"

const Env = z.object({
  PORT: z.coerce.number().int().positive(),
  NODE_ENV: z.enum(["development", "production", "test"]),
  DEBUG: z.coerce.boolean().default(false),
})

type Env = z.infer<typeof Env>

const env: Env = Env.parse(process.env)
console.log(`listening on ${env.PORT} (${env.NODE_ENV}), debug=${env.DEBUG}`)
EOF
```

`z.coerce.number()` wraps the schema in a `Number(...)` call before validating, so the string `"8080"` becomes the number `8080` and then has to pass `.int().positive()`. `z.enum([...])` restricts `NODE_ENV` to exactly the three allowed strings — anything else is a validation error, not a silent typo. Run it with the environment set on the command line:

```console
$ PORT=8080 NODE_ENV=production tsx env.ts
listening on 8080 (production), debug=false
```

`PORT` arrived as `"8080"`, was coerced to `8080`, and `env.PORT` is now a real `number` you can do arithmetic on. `NODE_ENV` was checked against the enum. `DEBUG` was unset, so `.default(false)` supplied it. The boundary is validated and the rest of the program can trust `env`.

## Fail fast, and say why

`.parse` throws on bad input, which is almost right for startup — you do want to stop — but a raw `ZodError` stack trace is a poor last word. Use `.safeParse`, print a readable report, and exit with a non-zero code so a supervisor or CI knows the process failed:

```console runnable
$ cat > config.ts <<'EOF'
import { z } from "zod"

const Env = z.object({
  PORT: z.coerce.number().int().positive(),
  NODE_ENV: z.enum(["development", "production", "test"]),
})

const parsed = Env.safeParse(process.env)
if (!parsed.success) {
  console.error("Invalid configuration:")
  console.error(z.prettifyError(parsed.error))
  process.exit(1)
}

const env = parsed.data
console.log(`listening on ${env.PORT} in ${env.NODE_ENV}`)
EOF
```

With a good environment it starts and the exit code is `0`:

```console
$ PORT=8080 NODE_ENV=production tsx config.ts
listening on 8080 in production
```

With a bad one it refuses to start, names the problem, and exits `1`:

```console
$ PORT=abc NODE_ENV=production tsx config.ts
Invalid configuration:
✖ Invalid input: expected number, received NaN
  → at PORT
```

`Number("abc")` is `NaN`, which fails `z.coerce.number()`, and `z.prettifyError` turns the issue into a line a human can read — the message and the field it is `at`. The process never reaches the line that would have used the bad port. That is "fail fast": validate everything at the top, and either run with good config or do not run at all.

## The `coerce.boolean` trap

Coercion has one sharp edge, and config is exactly where it cuts. `z.coerce.boolean()` coerces with JavaScript's `Boolean(...)`, and `Boolean(s)` is `true` for **any** non-empty string — including the string `"false"`. So the most natural-looking config in the world does the opposite of what it says:

```console
$ PORT=8080 NODE_ENV=production DEBUG=false tsx env.ts
listening on 8080 (production), debug=true
```

You set `DEBUG=false` and debug came out `true`, because `Boolean("false")` is `true`. For an environment variable, where the value is always a string, `z.coerce.boolean()` is almost never what you want. Zod ships the right tool: `z.stringbool()`, which reads the common truthy and falsy strings (`"true"`/`"false"`, `"1"`/`"0"`, `"yes"`/`"no"`, and more) and maps them to actual booleans.

```console runnable
$ cat > stringbool.ts <<'EOF'
import { z } from "zod"

const Flags = z.object({
  DEBUG: z.stringbool().default(false),
})

console.log(Flags.parse(process.env))
EOF
```

```console
$ DEBUG=false tsx stringbool.ts
{ DEBUG: false }

$ DEBUG=true tsx stringbool.ts
{ DEBUG: true }

$ tsx stringbool.ts
{ DEBUG: false }
```

Now `"false"` is `false`, `"true"` is `true`, and an unset variable falls back to the default. Use `z.stringbool()` for every boolean that comes from the environment, and keep `z.coerce.boolean()` for data that is genuinely already loosely-typed (a `1`/`0` from a database, say), never for env strings.

## Typing `process.env`

There is one gap left. Run the type-checker over `env.ts` and it does not even know what `process` is:

```console
$ tsc --noEmit env.ts
env.ts(11,28): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

`tsx` runs the file because the Node runtime provides `process` at execution time, but the compiler has no built-in knowledge of Node's globals — those live in a separate types package, as the [[typing-node]] module covered. Install it and tell the compiler to use it:

```console
$ npm install -D @types/node
added 2 packages in 2s

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "es2022",
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "strict": true,
    "types": ["node"],
    "noEmit": true
  }
}
EOF

$ tsc -p .
```

Clean. `@types/node` declares the `process` global (typed so that `process.env` is a `Record<string, string | undefined>`), `"types": ["node"]` includes it, and `tsc -p .` type-checks the project through its `tsconfig.json` rather than one file in isolation. Now the static and runtime views finally agree: the compiler knows `process.env` is a bag of `string | undefined`, your schema coerces and checks it, and `z.infer` hands the rest of the program a fully typed `Env`. The boundary is closed at both ends.

```quiz
id: vce-env-types
question: "What is the static type of a value read from `process.env`, and why does it need coercion?"
options:
  - text: "`string | undefined` — the environment holds only text or nothing, so a numeric or boolean config value must be coerced and validated"
    correct: true
  - "`any` — environment values can be any type"
  - "`number` for numeric-looking values, `string` otherwise"
  - "`unknown` — you must narrow it with a type guard before use"
explain: "Every environment variable is a string if set and `undefined` if not. `PORT` is the text `\"8080\"`, not the number `8080`, so you coerce it with `z.coerce.number()` and then validate the result."
```

```quiz
id: vce-coerce-boolean
question: "Why does `z.coerce.boolean()` turn `DEBUG=false` into `true`?"
options:
  - text: "It coerces with `Boolean(value)`, and `Boolean(\"false\")` is `true` because every non-empty string is truthy; use `z.stringbool()` for env booleans instead"
    correct: true
  - "It only reads the first character, which is `f`"
  - "Zod has a bug that inverts booleans"
  - "`false` is a reserved word and is parsed as the number 1"
explain: "`z.coerce.boolean()` runs JavaScript's `Boolean(...)`, which is `true` for any non-empty string including `\"false\"`. `z.stringbool()` instead maps the known truthy/falsy strings to the right boolean."
```

```mistakes
- **Reading `process.env.PORT` as a number.** It is a string. `const port = process.env.PORT * 2` is `NaN` or a type error. Coerce it through a schema before you use it as a number.
- **Using `z.coerce.boolean()` for an env flag.** `"false"`, `"0"`, and `"no"` are all non-empty strings, so they all coerce to `true`. Use `z.stringbool()`, which understands those as `false`.
- **Validating config lazily, deep in the code.** If each module reads `process.env` when it happens to need it, a bad value surfaces late and at random. Parse the whole environment once, at startup, and fail fast.
- **Letting a missing variable become a silent default without saying so.** `.default(...)` is fine, but a *required* secret with no default should be a hard error at startup, not an `undefined` that crashes on first use. Make the schema require what the program genuinely needs.
- **Forgetting `@types/node`, then reaching for `any`.** When `process` is not found, the fix is `@types/node` plus a `types`/tsconfig entry, not casting `process` to `any`. The cast would hide the very mistakes the schema exists to catch.
```

```task
id: vce-load-env
title: Validate the environment at startup
goal: |
  Work in `~/lab/runtime-validation/startup`. Create `startup.ts` that imports `z`, declares an `Env` schema with `PORT` (`z.coerce.number().int().positive()`) and `NODE_ENV` (`z.enum(["development", "production", "test"])`), and exports `loadEnv()` which parses `process.env` and **returns** the typed config, throwing if it is invalid (plain `.parse` is fine).

  A probe will set `PORT` and `NODE_ENV`, call `loadEnv()`, and print `PORT`. A second probe will run with a non-numeric `PORT` inside a `try`/`catch` and print `invalid`.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/startup
hints:
  - "`z.coerce.number()` turns the string `process.env.PORT` into a number before `.int().positive()` check it."
  - "`loadEnv` is a one-liner: `return Env.parse(process.env)`."
  - "`.parse` throws on bad input, which the second probe catches."
checks:
  - name: a valid environment loads and PORT is coerced to a number
    run: 'cd /home/learner/lab/runtime-validation/startup && printf ''import { loadEnv } from "./startup.ts"\nconsole.log(loadEnv().PORT)\n'' > _probe.ts && PORT=3000 NODE_ENV=test tsx _probe.ts'
    expect: "3000"
  - name: a non-numeric PORT is rejected
    run: 'cd /home/learner/lab/runtime-validation/startup && printf ''import { loadEnv } from "./startup.ts"\ntry { loadEnv() } catch { console.log("invalid") }\n'' > _probe2.ts && PORT=notaport NODE_ENV=test tsx _probe2.ts'
    expect: invalid
solution: |
  cd ~/lab/runtime-validation/startup
  cat > startup.ts <<'EOF'
  import { z } from "zod"

  const Env = z.object({
    PORT: z.coerce.number().int().positive(),
    NODE_ENV: z.enum(["development", "production", "test"]),
  })

  export function loadEnv() {
    return Env.parse(process.env)
  }
  EOF
  printf 'import { loadEnv } from "./startup.ts"\nconsole.log(loadEnv().PORT)\n' > _probe.ts
  PORT=3000 NODE_ENV=test tsx _probe.ts
```

```task
id: vce-stringbool-flag
title: Read a boolean flag correctly
goal: |
  Work in `~/lab/runtime-validation/flag`. Create `flag.ts` that exports `debugEnabled(): boolean`, reading `DEBUG` from `process.env` so that `DEBUG=false` gives `false`, `DEBUG=true` gives `true`, and an unset `DEBUG` gives `false`. Use `z.stringbool()` (or an equivalent that treats `"false"` as `false`) — **not** `z.coerce.boolean()`.

  Two probes will run the function with `DEBUG=false` and `DEBUG=true` and print each result.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/flag
hints:
  - "`z.stringbool().default(false)` reads `\"true\"`/`\"false\"` and friends as real booleans."
  - "Parse a one-field object: `z.object({ DEBUG: z.stringbool().default(false) }).parse(process.env).DEBUG`."
  - "`z.coerce.boolean()` would make `DEBUG=false` return `true` — the check will catch that."
checks:
  - name: DEBUG=false reads as false
    run: 'cd /home/learner/lab/runtime-validation/flag && printf ''import { debugEnabled } from "./flag.ts"\nconsole.log(debugEnabled())\n'' > _probe.ts && DEBUG=false tsx _probe.ts'
    expect: "false"
  - name: DEBUG=true reads as true
    run: 'cd /home/learner/lab/runtime-validation/flag && printf ''import { debugEnabled } from "./flag.ts"\nconsole.log(debugEnabled())\n'' > _probe2.ts && DEBUG=true tsx _probe2.ts'
    expect: "true"
solution: |
  cd ~/lab/runtime-validation/flag
  cat > flag.ts <<'EOF'
  import { z } from "zod"

  const Flags = z.object({
    DEBUG: z.stringbool().default(false),
  })

  export function debugEnabled(): boolean {
    return Flags.parse(process.env).DEBUG
  }
  EOF
  printf 'import { debugEnabled } from "./flag.ts"\nconsole.log(debugEnabled())\n' > _probe.ts
  DEBUG=false tsx _probe.ts
```
