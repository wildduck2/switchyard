---
id: validating-config-and-env
title: "Validating config and env"
summary: "Configuration is the boundary that your program crosses on its very first line, and it is the one that lies most quietly. Every value in `process.env` is a `string` or `undefined`, so the `PORT` that you treat as a number is really the text `\"8080\"`, and a missing variable is an `undefined` that looks like a default. This lesson builds a Zod schema that coerces and checks the environment at startup and fails fast with a readable message when it is wrong. It walks into the `z.coerce.boolean` trap, where `\"false\"` becomes `true`, climbs out with `z.stringbool` and finishes by typing `process.env` itself with `@types/node`, so that the static and runtime checks agree."
minutes: 24
objectives:
  - "Explain why every `process.env` value is `string | undefined` and must be coerced"
  - "Build a Zod schema that coerces `PORT` to a number and constrains `NODE_ENV` to an enum"
  - "Validate at startup and fail fast with a readable message and an exit status other than 0"
  - "Avoid the `z.coerce.boolean` trap, where any string that is not empty is `true`, with `z.stringbool`"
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
    note: "How `.default(...)` and `.optional()` behave, which is exactly what you need for config values that may be absent. Read it when you decide what a missing variable should become."
  - title: "The Twelve-Factor App: config"
    url: https://12factor.net/config
    kind: docs
    note: "The widely cited argument for keeping config in the environment rather than in code. It is useful background for why this boundary exists at all."
---

## The environment is all strings

The first boundary that a program crosses is its configuration. Before it serves a request or reads a file, it reads `process.env` for the port to listen on, the database URL or the mode that it runs in. Every one of those values is a `string`, or `undefined` if the variable was never set. The environment has no numbers, no booleans and no enums, only text and the absence of text. A `PORT` of `8080` is really the four characters `"8080"`, and a flag such as `DEBUG` is the string `"true"`, `"false"` or `"1"`, or nothing at all.

That makes config a textbook boundary, untyped data entering on line one, which the whole program then trusts. If it is wrong, such as a port that is not a number, a misspelled mode or a missing secret, you want to find out at startup, with a clear message, not three hours later when the first request hits the bad value. The tool is the one from the rest of this module, a schema that validates, plus *coercion*, which turns the strings into the types that you actually want.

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

These commands print nothing. `z.coerce.number()` passes the input through `Number(...)` before it validates, so the string `"8080"` becomes the number `8080`, which then has to pass `.int().positive()`. `z.enum([...])` restricts `NODE_ENV` to exactly the three allowed strings, so anything else is a validation error, not a silent typo. The schema lists only three keys, and `.parse` ignores the dozens of other variables in `process.env` and leaves them out of the result. Run it with the variables set in front of the command.

```console
$ PORT=8080 NODE_ENV=production tsx env.ts
listening on 8080 (production), debug=false
```

`PORT` arrived as `"8080"` and was coerced to `8080`, so `env.PORT` is now a real `number` that you can do arithmetic with. `NODE_ENV` was checked against the enum. `DEBUG` was not set, so `.default(false)` supplied it. The boundary is validated, and the rest of the program can trust `env`.

## Fail fast, and say why

`.parse` throws on bad input, which is almost right for startup, because you do want to stop. But a raw `ZodError` with a stack trace is a poor last word. Use `.safeParse`, print a readable report and exit with a status other than 0, so that a supervisor or CI knows that the process failed.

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

With a good environment, it starts, and the exit status is `0`.

```console
$ PORT=8080 NODE_ENV=production tsx config.ts
listening on 8080 in production
```

With a bad one, it refuses to start and names the problem.

```console
$ PORT=abc NODE_ENV=production tsx config.ts
Invalid configuration:
✖ Invalid input: expected number, received NaN
  → at PORT
$ echo $?
1
```

`Number("abc")` is `NaN`, which fails `z.coerce.number()`, so the message says that it received `NaN`. `z.prettifyError`, from the lesson on error reporting, turns the issue into two lines that a person can read, the message and the field that it is `at`. The three lines go to standard error, and `process.exit(1)` sets the exit status. The process never reaches the line that would have used the bad port. That is what failing fast means. Validate everything at the top, and either run with good config or do not run at all.

## The `coerce.boolean` trap

Coercion has one sharp edge, and config is exactly where it cuts. `z.coerce.boolean()` coerces with `Boolean(...)`, and `Boolean(s)` is `true` for any string that is not empty, including the string `"false"`. So the most natural config in the world does the opposite of what it says.

```console
$ PORT=8080 NODE_ENV=production DEBUG=false tsx env.ts
listening on 8080 (production), debug=true
```

You set `DEBUG=false`, and debug came out `true`, because `Boolean("false")` is `true`. For an environment variable, where the value is always a string, `z.coerce.boolean()` is almost never what you want. Zod ships the right tool, `z.stringbool()`. It reads `"true"`, `"1"`, `"yes"`, `"on"`, `"y"` and `"enabled"` as `true`, and `"false"`, `"0"`, `"no"`, `"off"`, `"n"` and `"disabled"` as `false`, in any letter case.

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

Now `"false"` is `false` and `"true"` is `true`, and when `DEBUG` is not set, the default applies. Any other string is an error rather than a guess. Run it with `DEBUG=maybe`, and `.parse` throws a `ZodError` whose message lists the twelve accepted strings. Use `z.stringbool()` for every boolean that comes from the environment. `z.coerce.boolean()` is for data that is already loosely typed, such as a `1` or `0` from a database, never for strings from the environment.

## Typing `process.env`

One gap is left. Run the type checker over `env.ts`, and it does not even know what `process` is.

```console
$ tsc --noEmit env.ts
env.ts(11,28): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

`tsx` runs the file, because Node provides `process` when the program runs, but the compiler has no built-in knowledge of the globals of Node. Those live in a separate types package, as [[typing-node]] covered. Install it, and tell the compiler to use it.

```console
$ npm install -D @types/node

added 2 packages, and audited 3 packages in 732ms

found 0 vulnerabilities
```

As in [[typing-node]], npm adds `@types/node` and the `undici-types` package that it depends on, and the time varies from run to run. It looks upward for the nearest `package.json` and finds the empty one that the lab keeps at `~/lab`, so the declarations land in `~/lab/node_modules/@types/node`, where every folder under `~/lab` can see them. Installing alone is not enough, because TypeScript 7 reads only the type packages that the `types` setting names. So write a `tsconfig.json` that names it.

```console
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

`tsc -p .` prints nothing and exits with `0`. It type-checks the project through its `tsconfig.json`, every `.ts` file in the folder, rather than one file in isolation. `"types": ["node"]` loads `@types/node`, which declares the `process` global and types `process.env` as `NodeJS.ProcessEnv`, an object whose every key holds `string | undefined`. Once the folder has a `tsconfig.json`, `tsc --noEmit env.ts` stops with `error TS5112: tsconfig.json is present but will not be loaded if files are specified on commandline`, so run the project form from here on.

Now the static and runtime views agree. The compiler knows that `process.env` holds `string | undefined` values, your schema coerces and checks them, and `z.infer` hands the rest of the program a fully typed `Env`. The boundary is closed at both ends.

```quiz
id: vce-env-types
question: "What is the static type of a value read from `process.env`, and why does it need coercion?"
options:
  - text: "`string | undefined`, because the environment holds only text or nothing, so a numeric or boolean config value must be coerced and validated"
    correct: true
  - "`any`, because environment values can be any type"
  - "`number` for values that look numeric and `string` otherwise, because Node converts them"
  - "`unknown`, because you must narrow it with a type guard before use"
explain: "Every environment variable is a string if it is set and `undefined` if not. `PORT` is the text `\"8080\"`, not the number `8080`, so you coerce it with `z.coerce.number()` and then validate the result."
```

```quiz
id: vce-coerce-boolean
question: "Why does `z.coerce.boolean()` turn `DEBUG=false` into `true`?"
options:
  - text: "It coerces with `Boolean(value)`, and `Boolean(\"false\")` is `true`, because every string that is not empty is truthy"
    correct: true
  - "It reads only the first character, because `f` is not one of its false values"
  - "Zod inverts booleans, because of a bug in coercion"
  - "`false` is parsed as the number `1`, because it is a reserved word"
explain: "`z.coerce.boolean()` runs `Boolean(...)`, which is `true` for any string that is not empty, including `\"false\"`. `z.stringbool()` instead maps the known true and false strings to the right boolean."
```

```mistakes
- **Reading `process.env.PORT` as a number.** It is a string. At runtime, `process.env.PORT + 1` is the string `"80801"`, because `+` joins a string and a number. With `@types/node`, the compiler stops it first, with `'process.env.PORT' is possibly 'undefined'`. Coerce it through a schema before you use it as a number.
- **Using `z.coerce.boolean()` for a flag from the environment.** `"false"`, `"0"` and `"no"` are all strings that are not empty, so they all coerce to `true`. Use `z.stringbool()`, which reads all three as `false`.
- **Validating config lazily, deep in the code.** If each module reads `process.env` when it happens to need it, a bad value surfaces late and at random. Parse the whole environment once, at startup, and fail fast.
- **Letting a missing variable become a silent default.** `.default(...)` is fine for an optional setting, but a required secret with no default should be a hard error at startup, not an `undefined` that crashes on first use. Make the schema require what the program genuinely needs.
- **Forgetting `@types/node`, then reaching for `any`.** When `process` is not found, the fix is `@types/node` plus `"types": ["node"]` in the `tsconfig.json`, not casting `process` to `any`. The cast would hide the very mistakes that the schema exists to catch.
```

```task
id: vce-load-env
title: Validate the environment at startup
goal: |
  Work in `~/lab/runtime-validation/startup`. Create `startup.ts` that imports `z` and declares an `Env` schema with two fields, `PORT` as `z.coerce.number().int().positive()` and `NODE_ENV` as `z.enum(["development", "production", "test"])`. Export `loadEnv()`, which parses `process.env` and returns the typed config, throwing if it is invalid. Plain `.parse` does that.

  One check sets `PORT=3000` and `NODE_ENV=test`, calls `loadEnv()`, and prints the port, `3000`. The last sets a `PORT` that is not a number, calls `loadEnv()` inside a `try` and `catch`, and must print exactly:

  ```
  invalid
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/startup
hints:
  - "`z.coerce.number()` turns the string in `process.env.PORT` into a number before `.int().positive()` checks it."
  - "The body of `loadEnv` is one line, `return Env.parse(process.env)`."
  - "`.parse` throws on bad input, which the last check catches."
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
  Work in `~/lab/runtime-validation/flag`. Create `flag.ts` that exports `debugEnabled(): boolean`. It reads `DEBUG` from `process.env`, so that `DEBUG=false` gives `false`, `DEBUG=true` gives `true` and a `DEBUG` that is not set gives `false`. Use `z.stringbool()`, or anything else that treats `"false"` as `false`, not `z.coerce.boolean()`.

  One check runs it with `DEBUG=false` and prints `false`. The last runs it with `DEBUG=true`, and must print exactly:

  ```
  true
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/flag
hints:
  - "`z.stringbool().default(false)` reads strings such as `\"true\"` and `\"false\"` as real booleans."
  - "Parse an object with one field, `z.object({ DEBUG: z.stringbool().default(false) }).parse(process.env).DEBUG`."
  - "`z.coerce.boolean()` would make `DEBUG=false` return `true`, and the first check catches that."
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
