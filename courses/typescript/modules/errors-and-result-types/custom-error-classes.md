---
id: custom-error-classes
title: "Custom error classes"
summary: "Subclassing `Error` gives you a named error type that carries its own data and that `instanceof` can pick out of a catch block. This lesson builds a custom error — calling `super(message)`, setting `this.name` so the class name is not lost, and adding a field like `key` or `statusCode` — shows why the `name` assignment matters by comparing a subclass that sets it against one that does not, and uses `instanceof` to route two different custom errors to two different handlers."
minutes: 25
objectives:
  - "Subclass `Error` and pass a message to `super`"
  - "Set `this.name` and see what breaks when you forget"
  - "Attach extra data to an error with a field"
  - "Confirm a custom error is still an `Error` via `instanceof`"
  - "Route different custom errors with `instanceof` in a catch"
sources:
  - title: "MDN: Error — custom error types"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error#custom_error_types
  - title: "MDN: Error.prototype.name"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/name
  - title: "TypeScript Handbook: extends clauses"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#extends-clauses
resources:
  - title: "MDN: extends"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/extends
    kind: docs
    note: "The class-inheritance mechanics behind `class NotFoundError extends Error` — what `super` does and why it must be called first."
  - title: "MDN: Object.setPrototypeOf"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/setPrototypeOf
    kind: reference
    note: "The manual prototype fix you needed when compiling `extends Error` down to ES5. TypeScript 7 cannot target ES5, so modern output makes `instanceof` work without it — but you will see this line in older code."
---

## A named error that carries data

A plain `new Error("not found")` tells a catcher a string and nothing more. A **custom error class** does better: it is a subclass of `Error` with its own name and its own fields, so a catch block can recognise the *kind* of failure with `instanceof` and read structured data off it. You build one by extending `Error`, calling `super(message)` to set up the base, setting `this.name` to the class name, and assigning any extra fields:

```console runnable
$ mkdir -p ~/lab/errors-and-result-types/custom

$ cd ~/lab/errors-and-result-types/custom

$ cat > customerr.ts <<'EOF'
class NotFoundError extends Error {
  key: string
  constructor(key: string) {
    super("not found: " + key)
    this.name = "NotFoundError"
    this.key = key
  }
}

function lookup(key: string): string {
  const table: Record<string, string> = { ada: "Ada Lovelace" }
  const hit = table[key]
  if (hit === undefined) {
    throw new NotFoundError(key)
  }
  return hit
}

try {
  console.log(lookup("ada"))
  console.log(lookup("grace"))
} catch (err) {
  if (err instanceof NotFoundError) {
    console.log("caught NotFoundError for key:", err.key)
    console.log("name:", err.name)
    console.log("message:", err.message)
    console.log("is Error:", err instanceof Error)
  }
}
EOF

$ node customerr.ts
Ada Lovelace
caught NotFoundError for key: grace
name: NotFoundError
message: not found: grace
is Error: true
```

`lookup("ada")` succeeds; `lookup("grace")` throws a `NotFoundError`. The catch narrows with `instanceof NotFoundError` and then has the full typed error: `err.key` is the structured field, `err.message` is the string passed to `super`, `err.name` is what we set, and `err instanceof Error` is `true` — a `NotFoundError` *is* an `Error`, so every generic `Error` handler still catches it. Note the field is declared and assigned explicitly (`this.key = key`), not with a `constructor(public key: string)` parameter property: a parameter property is non-erasable syntax that `node` cannot run, as the [[classes]] module showed.

## Why set this.name

Setting `this.name` looks like a formality. Skip it and you lose the class's identity in every place the error is printed or logged. Compare a subclass that sets `name` against one that does not:

```console runnable
$ cat > errname.ts <<'EOF'
class ValidationError extends Error {}

class TaggedError extends Error {
  constructor(message: string) {
    super(message)
    this.name = "TaggedError"
  }
}

const a = new ValidationError("bad input")
const b = new TaggedError("bad input")

console.log(a.name)
console.log(String(a))
console.log(b.name)
console.log(String(b))
EOF

$ node errname.ts
Error
Error: bad input
TaggedError
TaggedError: bad input
```

`ValidationError` never sets `name`, so it inherits `"Error"` from the base — `a.name` is `Error`, and `String(a)` (which is what a logger or an uncaught-exception printout uses) reads `Error: bad input`. The class name has vanished from the output. `TaggedError` sets `this.name = "TaggedError"`, so both its `name` and its string form announce the real type. The stack trace is printed the same way, so without `this.name` your logs label every custom error `Error`. Set it, always, to the class's own name.

```quiz
id: cec-set-name
question: "You subclass `Error` as `class TimeoutError extends Error {}` but never set `this.name`. What is `new TimeoutError(\"slow\").name`?"
options:
  - text: "`\"Error\"` — `name` is inherited from the base and must be set in the constructor to read `\"TimeoutError\"`"
    correct: true
  - "`\"TimeoutError\"` — the class name is used automatically"
  - "`undefined`"
  - "`\"\"` — an empty string"
explain: "`name` defaults to `\"Error\"` on the prototype. Subclassing does not change it; you assign `this.name = \"TimeoutError\"` in the constructor so logs and stack traces show the real type."
```

## instanceof routes the handler

The payoff of distinct error classes is a catch block that routes. Because each custom error answers `instanceof` for its own type *and* for `Error`, you test the specific types first, then fall back to the general ones:

```console runnable
$ cat > twoerr.ts <<'EOF'
class NotFoundError extends Error {
  constructor(message: string) {
    super(message)
    this.name = "NotFoundError"
  }
}

class ValidationError extends Error {
  field: string
  constructor(field: string, message: string) {
    super(message)
    this.name = "ValidationError"
    this.field = field
  }
}

function handle(err: unknown): string {
  if (err instanceof ValidationError) {
    return "bad field " + err.field + ": " + err.message
  }
  if (err instanceof NotFoundError) {
    return "missing: " + err.message
  }
  if (err instanceof Error) {
    return "other: " + err.message
  }
  return "non-error throw"
}

console.log(handle(new ValidationError("age", "must be positive")))
console.log(handle(new NotFoundError("user 7")))
console.log(handle(new Error("something else")))
EOF

$ node twoerr.ts
bad field age: must be positive
missing: user 7
other: something else
```

Each error lands in its own branch: the `ValidationError` exposes its `field`, the `NotFoundError` its message, and a plain `Error` the generic fallback. Order matters — the specific subclasses come before the `instanceof Error` catch-all, because a `ValidationError` passes *both* tests and you want the first, more precise one to win.

```quiz
id: cec-instanceof-order
question: "In a catch, you test `err instanceof Error` before `err instanceof ValidationError` (a subclass). What happens to a thrown `ValidationError`?"
options:
  - text: "It matches the `instanceof Error` branch first and never reaches the `ValidationError` branch"
    correct: true
  - "It matches the `ValidationError` branch, which is always checked first"
  - "It matches neither branch"
  - "It throws a second error"
explain: "A `ValidationError` is also an `Error`, so the broad test matches first and the specific branch is dead code. Always test the most specific type first."
```

```mistakes
- **Forgetting `this.name`.** The error logs as `Error`, hiding its real type. Set `this.name` to the class name in the constructor.
- **Using a parameter property for the field.** `constructor(public key: string)` will not run under `node`'s strip-only mode. Declare the field and assign it with `this.key = key`.
- **Testing `instanceof Error` before the subclasses.** The broad test shadows the specific ones. Order catch branches from most specific to most general.
- **Comparing `err.name === \"NotFoundError\"` instead of `instanceof`.** The string can be wrong or duplicated across classes, and it does not narrow the type. `instanceof` both matches and narrows.
```

## Practice

```task
id: cec-http-error
title: An HTTP error that carries a status code
goal: |
  Work in `~/lab/errors-and-result-types/custom`. Write `http.ts` with a class `HttpError extends Error` that takes a `statusCode: number` and a `message: string`, calls `super(message)`, sets `this.name = "HttpError"`, and stores the code in a `statusCode` field. Throw `new HttpError(404, "not found")`, catch it, narrow with `instanceof HttpError`, and print the name, the status code, and the message on three lines.

  The output must be exactly:

  ```
  HttpError
  404
  not found
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/custom
hints:
  - 'Declare `statusCode: number` as a field and assign `this.statusCode = statusCode`.'
  - 'Call `super(message)` first, then set `this.name`.'
  - 'Narrow with `if (err instanceof HttpError)` before reading the fields.'
checks:
  - name: It prints the name, status and message
    run: cd /home/learner/lab/errors-and-result-types/custom && node http.ts
    expect: |
      HttpError
      404
      not found
  - name: It subclasses Error and sets the name
    run: cd /home/learner/lab/errors-and-result-types/custom && grep -qE 'class HttpError extends Error' http.ts && grep -qE 'this.name' http.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/custom
  cat > http.ts <<'EOF'
  class HttpError extends Error {
    statusCode: number
    constructor(statusCode: number, message: string) {
      super(message)
      this.name = "HttpError"
      this.statusCode = statusCode
    }
  }

  try {
    throw new HttpError(404, "not found")
  } catch (err) {
    if (err instanceof HttpError) {
      console.log(err.name)
      console.log(err.statusCode)
      console.log(err.message)
    }
  }
  EOF
  node http.ts
```

```task
id: cec-still-error
title: Confirm a custom error is still an Error
goal: |
  Still in `~/lab/errors-and-result-types/custom`, write `iserror.ts` with a class `ConfigError extends Error` (set `this.name = "ConfigError"`). Create one and print, on two lines, whether it is an instance of `ConfigError` and whether it is an instance of `Error`.

  The output must be exactly:

  ```
  true
  true
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/custom
hints:
  - 'A subclass instance answers `instanceof` for its own class and for `Error`.'
  - 'Print `e instanceof ConfigError` then `e instanceof Error`.'
  - 'Both are `true` — that is what makes a generic `Error` handler still catch it.'
checks:
  - name: The custom error is both a ConfigError and an Error
    run: cd /home/learner/lab/errors-and-result-types/custom && node iserror.ts
    expect: |
      true
      true
solution: |
  cd ~/lab/errors-and-result-types/custom
  cat > iserror.ts <<'EOF'
  class ConfigError extends Error {
    constructor(message: string) {
      super(message)
      this.name = "ConfigError"
    }
  }

  const e = new ConfigError("missing key")
  console.log(e instanceof ConfigError)
  console.log(e instanceof Error)
  EOF
  node iserror.ts
```
