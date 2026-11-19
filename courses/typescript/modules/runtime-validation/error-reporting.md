---
id: error-reporting
title: "Error reporting"
summary: "A validator that answers only `invalid` is barely better than a crash, because checking at the boundary is worth most when it tells whoever sent the data exactly which field was wrong and why. This lesson reads a `ZodError` the way a person would. It iterates `error.issues` for a flat list of paths and messages, groups them with `z.flattenError` for a form and follows nested data with `z.treeifyError`. It then writes a validator by hand that collects a list of issues, each with a path and a message, instead of returning a bare boolean, so the principle survives even without a library."
minutes: 22
objectives:
  - "Explain why a boolean or a thrown stack trace is a poor validation error"
  - "Read a `ZodError` through `error.issues`, using `path` and `message`"
  - "Group issues by field with `z.flattenError` for a flat form"
  - "Drill into nested failures with `z.treeifyError`"
  - "Collect `{ path, message }` issues in a validator written by hand instead of returning `false`"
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
    note: "The exact shapes that `z.flattenError` and `z.treeifyError` return. Keep it open when you decide which one fits the data that you are reporting on."
  - title: "MDN: Array.prototype.join()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/join
    kind: reference
    note: "Turning the `path` array of an issue into a dotted string is a `join('.')`. It is a small thing, but it is how every location in this lesson is printed."
---

## "Invalid" is not an error message

When data fails validation, someone needs to fix it, such as a user correcting a form, a developer reading a log or an operator who mistyped a config. A validator that returns `false`, or throws a raw stack trace, tells them nothing about what was wrong or where. The job of error reporting is to answer both, which field and why.

Zod collects every problem in one pass and hands it to you as a `ZodError`, whose `.issues` is an array. Each issue has a `path`, the location in the data as an array of keys and indexes. It also has a `message`, a description for people, and a `code`, a tag for code to branch on. Iterate the issues, and you have a flat report.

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

These commands print nothing. Run the file.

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

Three bad fields give three issues. `port` is `-1`, which breaks `.positive()`, and `host` is empty, which breaks `.min(1)`. The `path` for the bad array element is `["tags", 1]`, which `join(".")` renders as `tags.1`, the exact index that failed rather than a vague complaint about `tags`. That precision is what makes the report useful, because a caller can jump straight to the broken value. The `|| "(root)"` covers an issue about the whole value, whose `path` is empty. The codes of these three issues are `too_small`, `too_small` and `invalid_type`.

## `flattenError` for a form, `treeifyError` for a tree

Iterating `.issues` is the most flexible view, but Zod ships two helpers that shape the issues for common needs. `z.flattenError(error)` returns an object with two keys. `fieldErrors` maps each top-level field to its list of messages, which is exactly what a flat form wants, so you put each list under its input. That is the second block above. `formErrors` holds the issues about the value as a whole. Pass the string `"nope"` to the same schema, and `formErrors` is `["Invalid input: expected object, received string"]` while `fieldErrors` is empty.

When the data is nested, a flat map loses the structure. `z.treeifyError(error)` mirrors the shape of the data, so each level carries its own `errors` and its children.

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

The tree follows the data. The top level has no errors of its own, and its `properties` hold `user` and `tags`. `user` has `properties` too, with the broken `name` and `age` underneath. `age` is `1.5`, which `.int()` rejects, so its message says `expected int`. An object reports its children under `properties`, and an array reports them under `items`, so `tags` has an `items` array where index `0` is `null`, because nothing is wrong there, and index `1` carries its message.

Run `flattenError` on the same nested data, and `fieldErrors` collapses both problems inside `user` into one list, `{"user":["Too small: expected string to have >=1 characters","Invalid input: expected int, received number"]}`, with no word of which one belongs to `name` and which to `age`. Use `flattenError` for a flat form and `treeifyError` when you need each message attached to its place in a nested structure.

For a quick dump that people can read while you develop, `z.prettifyError(error)` returns a formatted string. On the `Config` error from `errors.ts`, it prints this.

```text
✖ Too small: expected number to be >0
  → at port
✖ Invalid input: expected string, received number
  → at tags[1]
```

That is two of its three entries, trimmed, and the `host` entry has the same shape. Each problem gets a line with a `✖` and its message, then a line with a `→` and its path, written the way you would index the data in code, such as `tags[1]`.

## The same idea without a library

A validator that you write by hand should follow the same principle. Collect a list of issues, each with a path and a message, instead of returning a bare `false`. That is the one real difference between a toy validator and a useful one.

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

Both fields are wrong, and both are reported, because each check pushes its own issue instead of returning early. `checkUser` returns an empty array for valid input and one issue per problem otherwise, the same shape as the `.issues` of Zod. An empty list means valid, and the caller decides whether to throw, log or show the messages. Whether you use Zod or write your own, the rule is the same. Report every problem, say where it is, and say it in words that a person can act on.

```quiz
id: er-issue-shape
question: "What does each entry in the `issues` array of a `ZodError` carry?"
options:
  - text: "A `path`, a `message` and a `code`, because the report has to say where the problem is, what it is for a person and what it is for code"
    correct: true
  - "Only a boolean for each field, because an issue just says whether that field passed"
  - "The full original input and nothing else, because the caller compares it to the schema"
  - "A line and column in the source file, because the error points at the code"
explain: "`path` locates the bad value, such as `['tags', 1]` for the second element of `tags`. `message` describes the problem, and `code` is a stable tag that you can branch on. Joining `path` gives a readable location such as `tags.1`."
```

```quiz
id: er-flatten-vs-treeify
question: "When would you reach for `z.treeifyError` instead of `z.flattenError`?"
options:
  - text: "When the data is nested and each message must stay attached to its place, because `flattenError` groups only by top-level field"
    correct: true
  - "When you want the errors as a single string, because the tree is printed as text"
  - "Always, because `treeifyError` is faster"
  - "Never, because the two names are aliases for the same function"
explain: "`flattenError` gives `{ formErrors, fieldErrors }`, a flat map of top-level fields, ideal for a flat form. `treeifyError` mirrors the shape of the data, so a nested object or array keeps its structure, and each message sits in the right place. `z.prettifyError` is the one that returns a string."
```

```mistakes
- **Returning `false` with no detail.** A boolean cannot tell the caller which field broke. Collect issues with a path and a message, and let an empty list mean valid.
- **Showing a raw stack trace to a user.** The stack of a thrown `ZodError` is for a developer, not a form. Catch it, read `.issues` and show the messages where the user can see them.
- **Reporting only the first error.** Zod collects every problem in one pass, and `.issues` holds all of them. Stopping at the first makes a user fix one thing, submit again and discover the next. Report them all at once.
- **Using `flattenError` on nested data.** It groups only by top-level field, so problems deeper down collapse under the top key and lose their location. Use `treeifyError`, or iterate `.issues` and read each `path`, when the data has depth.
```

```task
id: er-fields-in-error
title: Report which fields failed
goal: |
  Work in `~/lab/runtime-validation/report`. Create `report.ts` that imports `z` and declares a schema, `Signup`, with three fields, `email` as `z.email()`, `age` as `z.number().int().positive()` and `name` as `z.string().min(1)`. Export `fieldsInError(raw: unknown): string`. It runs `.safeParse`, joins the `path` of each issue with `.`, removes duplicates, sorts the paths and returns them joined by a comma. For valid input, it returns the empty string.

  One check calls it with a value where `email` and `age` are both wrong but `name` is fine, and prints `age,email`. The last calls it with valid input and wraps the result in brackets, and must print exactly:

  ```
  []
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/report
hints:
  - "The location of each issue is `issue.path.join('.')`."
  - "`[...new Set(list)].sort().join(',')` removes duplicates, sorts and joins in one line."
  - "Return `''` when `result.success` is true, because then there are no issues."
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
  Work in `~/lab/runtime-validation/issues`. Create `issues.ts` that defines `type Issue = { path: string; message: string }` and exports `checkPoint(v: unknown): Issue[]`. A valid point is an object with a numeric `x` and a numeric `y`. Return one issue for each problem.

  - `{ path: "(root)", message: "expected an object" }` when the value is not an object.
  - `{ path: "x", message: "expected a number" }` or the same with `"y"` for each bad coordinate.

  Return an empty array when the point is valid. One check passes `{ x: 1, y: "two" }` and prints the number of issues, `1`. The last passes `{ x: 1, y: 2 }`, and must print exactly:

  ```
  0
  ```
setup: |
  mkdir -p /home/learner/lab/runtime-validation/issues
hints:
  - "Guard the object first and return early with the root issue for a non-object."
  - "Push an issue for `x` and for `y` independently, so both can be reported at once."
  - "The checks print the `length` of the result, and a valid point gives `0`."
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
