---
id: error-reporting
title: "Error reporting"
summary: "A validator that answers only `invalid` is barely better than a crash: the whole value of checking at the boundary is telling whoever sent the data exactly which field was wrong and why. This lesson reads a `ZodError` the way a human would — iterating `error.issues` for a flat `path: message` list, grouping with `z.flattenError` for a form, and drilling into nested data with `z.treeifyError` — then writes a hand-rolled validator that collects a list of path-and-message issues instead of returning a bare boolean, so the principle survives even without a library."
minutes: 22
objectives:
  - "Explain why a boolean or a thrown stack trace is a poor validation error"
  - "Read a `ZodError` through `error.issues`, using `path` and `message`"
  - "Group issues by field with `z.flattenError` for a flat form"
  - "Drill into nested failures with `z.treeifyError`"
  - "Collect `{ path, message }` issues in a hand-written validator instead of returning `false`"
sources:
  - title: "Zod: error formatting"
    url: https://zod.dev/error-formatting
  - title: "Zod: customizing errors"
    url: https://zod.dev/error-customization
  - title: "Zod: the ZodError class"
    url: https://zod.dev/basics?id=handling-errors
resources:
  - title: "Zod: flattenError and treeifyError"
    url: https://zod.dev/error-formatting?id=formatting-errors
    kind: reference
    note: "The exact shapes `z.flattenError` and `z.treeifyError` return. Keep it open when you are deciding which one fits the data you are reporting on."
  - title: "MDN: Array.prototype.join()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/join
    kind: reference
    note: "Turning an issue's `path` array into a dotted string is a `join('.')`. A small thing, but it is how every location in this lesson is printed."
---

## "Invalid" is not an error message

When data fails validation, someone needs to fix it — a user correcting a form, a developer reading a log, an operator who mistyped a config. A validator that returns `false`, or throws a raw stack trace, tells them nothing about *what* was wrong or *where*. The job of error reporting is to answer both: which field, and why.

Zod collects every problem in one pass and hands it to you as a `ZodError`, whose `.issues` is an array. Each issue has a `path` (the location in the data, as an array of keys and indices), a `message` (a human-readable description), and a `code` (a machine-readable tag). Iterate the issues and you have a flat report:

```console runnable
$ mkdir -p ~/lab/runtime-validation/errors

$ cd ~/lab/runtime-validation/errors

$ cat > errors.ts <<'EOF'
import { z } from "zod"

const Config = z.object({
  port: z.number().int().positive(),
  host: z.string().min(1),
  tags: z.array(z.string()),
})

const result = Config.safeParse({ port: -1, host: "", tags: ["ok", 5] })
if (!result.success) {
  console.log("--- flat list of problems ---")
  for (const issue of result.error.issues) {
    const where = issue.path.join(".") || "(root)"
    console.log(`${where}: ${issue.message}`)
  }

  console.log("--- grouped by field ---")
  console.log(JSON.stringify(z.flattenError(result.error).fieldErrors, null, 2))
}
EOF
```

```console
$ tsx errors.ts
--- flat list of problems ---
port: Too small: expected number to be >0
host: Too small: expected string to have >=1 characters
tags.1: Invalid input: expected string, received number
--- grouped by field ---
{
  "port": [
    "Too small: expected number to be >0"
  ],
  "host": [
    "Too small: expected string to have >=1 characters"
  ],
  "tags": [
    "Invalid input: expected string, received number"
  ]
}
```

Three bad fields, three issues. The `path` for the array element is `["tags", 1]`, which `join(".")` renders as `tags.1` — the exact index that failed, not just "tags is wrong". That specificity is the whole point: a caller can jump straight to the broken value.

## `flattenError` for a form, `treeifyError` for a tree

Iterating `.issues` is the most flexible view, but Zod ships two shapers for common needs. `z.flattenError(error)` returns `{ formErrors, fieldErrors }`: `fieldErrors` maps each top-level field to its list of messages, which is precisely what a flat form wants — put each list under its input. That is the second block above.

When the data is nested, a flat map loses the structure. `z.treeifyError(error)` mirrors the shape of the data, so each level carries its own `errors` and its children:

```console runnable
$ cat > treeify.ts <<'EOF'
import { z } from "zod"

const Account = z.object({
  user: z.object({
    name: z.string().min(1),
    age: z.number().int(),
  }),
  tags: z.array(z.string()),
})

const result = Account.safeParse({
  user: { name: "", age: 1.5 },
  tags: ["ok", 5],
})
if (!result.success) {
  console.log(JSON.stringify(z.treeifyError(result.error), null, 2))
}
EOF
```

```console
$ tsx treeify.ts
{
  "errors": [],
  "properties": {
    "user": {
      "errors": [],
      "properties": {
        "name": {
          "errors": [
            "Too small: expected string to have >=1 characters"
          ]
        },
        "age": {
          "errors": [
            "Invalid input: expected int, received number"
          ]
        }
      }
    },
    "tags": {
      "errors": [],
      "items": [
        null,
        {
          "errors": [
            "Invalid input: expected string, received number"
          ]
        }
      ]
    }
  }
}
```

The tree follows the data: `user` has `properties` with the broken `name` and `age` underneath, and `tags` has an `items` array where index `0` is `null` (no error) and index `1` carries its message. Use `flattenError` for a flat form and `treeifyError` when you need to attach each message to its place in a nested structure. For a quick human-readable dump while developing, `z.prettifyError(error)` returns a formatted multi-line string.

## The same idea without a library

A hand-written validator should follow the same principle: collect a list of issues, each with a path and a message, instead of returning a bare `false`. That is the one real difference between a toy validator and a useful one.

```console runnable
$ cat > collect.ts <<'EOF'
type Issue = { path: string; message: string }

function checkUser(v: unknown): Issue[] {
  if (typeof v !== "object" || v === null) {
    return [{ path: "(root)", message: "expected an object" }]
  }
  const record = v as Record<string, unknown>
  const issues: Issue[] = []
  if (typeof record.name !== "string") {
    issues.push({ path: "name", message: "expected a string" })
  }
  if (typeof record.age !== "number") {
    issues.push({ path: "age", message: "expected a number" })
  }
  return issues
}

const problems = checkUser({ name: 123, age: "old" })
for (const p of problems) console.log(`${p.path}: ${p.message}`)
console.log("valid:", problems.length === 0)
EOF
```

```console
$ tsx collect.ts
name: expected a string
age: expected a number
valid: false
```

`checkUser` returns an empty array for valid input and one issue per problem otherwise — a shape that reads the same as Zod's `.issues`. An empty list means "valid", and the caller decides whether to throw, log, or show the messages. Whether you use Zod or roll your own, the rule is the same: report every problem, say where it is, and say it in words a person can act on.

```quiz
id: er-issue-shape
question: "What does each entry in a `ZodError`'s `issues` array carry?"
options:
  - text: "A `path` (array of keys/indices locating the value), a `message` (human-readable), and a `code` (machine-readable tag)"
    correct: true
  - "Only a boolean saying whether that field passed"
  - "The full original input value and nothing else"
  - "A line and column number in the source file"
explain: "`path` locates the bad value — `['tags', 1]` for the second element of `tags` — `message` describes the problem, and `code` is a stable tag you can branch on. Joining `path` gives a readable location like `tags.1`."
```

```quiz
id: er-flatten-vs-treeify
question: "When would you reach for `z.treeifyError` instead of `z.flattenError`?"
options:
  - text: "When the data is nested and you need each message attached to its place in the structure; `flattenError` only groups by top-level field"
    correct: true
  - "When you want the errors as a single string"
  - "`treeifyError` is faster, so always prefer it"
  - "They are identical; the names are aliases"
explain: "`flattenError` gives `{ formErrors, fieldErrors }`, a flat map of top-level fields — ideal for a flat form. `treeifyError` mirrors the data's shape, so a nested object or array keeps its structure and each message sits at the right place."
```

```mistakes
- **Returning `false` with no detail.** A boolean cannot tell the caller which field broke. Collect issues with a path and a message; an empty list means valid.
- **Showing a raw stack trace to a user.** A thrown `ZodError`'s stack is for a developer, not a form. Catch it, read `.issues`, and render the messages where the user can see them.
- **Reporting only the first error.** Zod collects every problem in one pass; `.issues` holds all of them. Stopping at the first makes a user fix one thing, resubmit, and discover the next — report them all at once.
- **Using `flattenError` on nested data.** It only groups by top-level field, so a problem three levels down collapses to the top key and loses its location. Use `treeifyError` (or iterate `.issues` and read each `path`) when the data has depth.
```

```task
id: er-fields-in-error
title: Report which fields failed
goal: |
  Work in `~/lab/runtime-validation/report`. Create `report.ts` that imports `z`, declares a schema `Signup` with `email` (`z.email()`), `age` (`z.number().int().positive()`), and `name` (`z.string().min(1)`), and exports `fieldsInError(raw: unknown): string` that runs `.safeParse`, collects each issue's `path` joined with `.`, sorts them, removes duplicates, and returns them joined by a comma. For valid input it returns the empty string.

  A probe will call it with a value where `email` and `age` are both wrong but `name` is fine, and print the result.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/report
hints:
  - "Each issue's location is `issue.path.join('.')`."
  - "`[...new Set(list)].sort().join(',')` dedupes, sorts, and joins in one line."
  - "Return `''` when `result.success` is true — there are no issues."
checks:
  - name: it names exactly the failed fields, sorted
    run: 'cd /home/learner/lab/runtime-validation/report && printf ''import { fieldsInError } from "./report.ts"\nconsole.log(fieldsInError({ email: "nope", age: -1, name: "Ada" }))\n'' > _probe.ts && tsx _probe.ts'
    expect: "age,email"
  - name: valid input reports no failed fields
    run: 'cd /home/learner/lab/runtime-validation/report && printf ''import { fieldsInError } from "./report.ts"\nconsole.log("[" + fieldsInError({ email: "ada@example.com", age: 36, name: "Ada" }) + "]")\n'' > _probe2.ts && tsx _probe2.ts'
    expect: "[]"
solution: |
  cd ~/lab/runtime-validation/report
  cat > report.ts <<'EOF'
  import { z } from "zod"

  const Signup = z.object({
    email: z.email(),
    age: z.number().int().positive(),
    name: z.string().min(1),
  })

  export function fieldsInError(raw: unknown): string {
    const result = Signup.safeParse(raw)
    if (result.success) return ""
    const paths = result.error.issues.map((issue) => issue.path.join("."))
    return [...new Set(paths)].sort().join(",")
  }
  EOF
  printf 'import { fieldsInError } from "./report.ts"\nconsole.log(fieldsInError({ email: "nope", age: -1, name: "Ada" }))\n' > _probe.ts
  tsx _probe.ts
```

```task
id: er-collect-issues
title: Collect issues in a hand-written validator
goal: |
  Work in `~/lab/runtime-validation/issues`. Create `issues.ts` that defines `type Issue = { path: string; message: string }` and exports `checkPoint(v: unknown): Issue[]`. A valid point is an object with numeric `x` and numeric `y`. Return one issue per problem — `{ path: "(root)", message: "expected an object" }` for a non-object, and a `{ path: "x" | "y", message: "expected a number" }` for each bad coordinate. Return an empty array when the point is valid.

  A probe will check `{ x: 1, y: "two" }` and print the number of issues, then check `{ x: 1, y: 2 }` and print its count.
setup: |
  mkdir -p /home/learner/lab/runtime-validation/issues
hints:
  - "Guard the object first and return early with the root issue for a non-object."
  - "Push an issue for `x` and for `y` independently, so both can be reported at once."
  - "The probe prints `result.length`; a valid point gives `0`."
checks:
  - name: one bad coordinate yields one issue
    run: 'cd /home/learner/lab/runtime-validation/issues && printf ''import { checkPoint } from "./issues.ts"\nconsole.log(checkPoint({ x: 1, y: "two" }).length)\n'' > _probe.ts && tsx _probe.ts'
    expect: "1"
  - name: a valid point yields no issues
    run: 'cd /home/learner/lab/runtime-validation/issues && printf ''import { checkPoint } from "./issues.ts"\nconsole.log(checkPoint({ x: 1, y: 2 }).length)\n'' > _probe2.ts && tsx _probe2.ts'
    expect: "0"
solution: |
  cd ~/lab/runtime-validation/issues
  cat > issues.ts <<'EOF'
  type Issue = { path: string; message: string }

  export function checkPoint(v: unknown): Issue[] {
    if (typeof v !== "object" || v === null) {
      return [{ path: "(root)", message: "expected an object" }]
    }
    const record = v as Record<string, unknown>
    const issues: Issue[] = []
    if (typeof record.x !== "number") {
      issues.push({ path: "x", message: "expected a number" })
    }
    if (typeof record.y !== "number") {
      issues.push({ path: "y", message: "expected a number" })
    }
    return issues
  }
  EOF
  printf 'import { checkPoint } from "./issues.ts"\nconsole.log(checkPoint({ x: 1, y: "two" }).length)\n' > _probe.ts
  tsx _probe.ts
```
