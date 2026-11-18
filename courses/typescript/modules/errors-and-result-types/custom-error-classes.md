---
id: custom-error-classes
title: "Custom error classes"
summary: "Subclassing `Error` gives you a named error type that carries its own data and that `instanceof` can pick out in a catch block. This lesson builds a custom error that calls `super(message)`, sets `this.name` so the class name is not lost and adds a field such as `key` or `statusCode`. It shows why the `name` assignment matters by comparing a subclass that sets it with one that does not, and it uses `instanceof` to send two different custom errors to two different handlers."
minutes: 25
objectives:
  - "Subclass `Error` and pass a message to `super`"
  - "Set `this.name` and see what breaks when you forget"
  - "Attach extra data to an error with a field"
  - "Confirm with `instanceof` that a custom error is still an `Error`"
  - "Handle different custom errors in different branches with `instanceof`"
sources:
  - title: "MDN: Error (Custom Error Types)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error#custom_error_types
  - title: "MDN: Error.prototype.name"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/name
  - title: "TypeScript Handbook: Classes (extends Clauses)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#extends-clauses
resources:
  - title: "MDN: extends"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/extends
    kind: docs
    note: "How class inheritance works behind `class NotFoundError extends Error`, including what `super` does and why the constructor must call it before using `this`."
  - title: "MDN: Object.setPrototypeOf"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/setPrototypeOf
    kind: reference
    note: "The manual prototype fix that `extends Error` needed when compiled down to ES5. TypeScript 7 cannot target ES5, so `instanceof` works without it in modern output, but you will see the line in older code."
---

## A named error that carries data

A plain `new Error("not found")` gives the `catch` block a string and nothing more. A *custom error class* does better. It is a subclass of `Error` with its own name and its own fields, so a catch block can recognize the kind of failure with `instanceof` and read structured data from it. You build one by extending `Error`, calling `super(message)` to set up the base, setting `this.name` to the class name and assigning any extra fields:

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

`lookup("ada")` succeeds and prints `Ada Lovelace`. `lookup("grace")` throws a `NotFoundError`. The catch narrows with `instanceof NotFoundError` and then has the fully typed error. `err.key` is the structured field, `err.message` is the string passed to `super`, `err.name` is the name the constructor set and `err instanceof Error` is `true`. A `NotFoundError` is an `Error`, so every general `Error` handler still catches it. The field is declared and then assigned with `this.key = key`, not written as a `constructor(public key: string)` parameter property. A parameter property is syntax that `node` cannot run, because it cannot be removed like a type annotation, as [[classes]] showed.

## Why set `this.name`

Setting `this.name` looks like a formality. Skip it, and the class name is lost wherever the error is turned into a string. Compare a subclass that sets `name` with one that does not:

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

`ValidationError` never sets `name`, so it inherits `"Error"` from `Error.prototype`. `a.name` is `Error`, and `String(a)`, which builds its text from `name` and `message`, reads `Error: bad input`. The class name is gone from the output. `TaggedError` sets `this.name = "TaggedError"`, so both its `name` and its string form show the real type. The first line of the stack trace is built the same way, so `a.stack` also starts with `Error: bad input`. Any log line or error report that records the string or the stack labels every such error `Error`. Node's own `console.log` and its crash report for an uncaught error do add the class name, as `ValidationError [Error]: bad input`, but most other tools do not. Always set `this.name` to the name of the class.

```quiz
id: cec-set-name
question: "You subclass `Error` as `class TimeoutError extends Error {}` but never set `this.name`. What is `new TimeoutError(\"slow\").name`?"
options:
  - text: "`\"Error\"`, because `name` is inherited from `Error.prototype` until the constructor sets it"
    correct: true
  - "`\"TimeoutError\"`, because the class name is used automatically"
  - "`undefined`, because a subclass starts with no `name`"
  - "`\"\"`, because an unset `name` is an empty string"
explain: "`name` is `\"Error\"` on `Error.prototype`. Subclassing does not change it, so you assign `this.name = \"TimeoutError\"` in the constructor to make logs and stack traces show the real type."
```

## `instanceof` picks the handler

Separate error classes let one catch block handle each kind of failure in its own branch. Each custom error passes `instanceof` for its own class and also for `Error`, so you test the specific classes first and then fall back to the general one:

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

Each error lands in its own branch. The `ValidationError` branch reads its `field`, the `NotFoundError` branch reads its message and a plain `Error` reaches the general fallback. A value that is not an `Error` at all would return `non-error throw`. The order matters. The specific subclasses come before the `instanceof Error` test, because a `ValidationError` passes both tests, and the first matching branch wins.

```quiz
id: cec-instanceof-order
question: "In a catch, you test `err instanceof Error` before `err instanceof ValidationError` (a subclass). What happens to a thrown `ValidationError`?"
options:
  - text: "It matches the `instanceof Error` branch first and never reaches the `ValidationError` branch, because a subclass instance is also an `Error`"
    correct: true
  - "It matches the `ValidationError` branch, because subclass tests always run first"
  - "It matches neither branch, because each test excludes the other"
  - "It throws a second error, because two branches match"
explain: "A `ValidationError` is also an `Error`, so the broad test matches first and the specific branch can never run. Always test the most specific class first."
```

```mistakes
- **Forgetting `this.name`.** The string form and the stack read `Error`, which hides the real type. Set `this.name` to the class name in the constructor.
- **Using a parameter property for the field.** `node` cannot run `constructor(public key: string)`, because it only removes type syntax. Declare the field and assign it with `this.key = key`.
- **Testing `instanceof Error` before the subclasses.** The broad test catches everything the specific ones would. Order the branches from the most specific class to the most general.
- **Comparing `err.name === "NotFoundError"` instead of using `instanceof`.** The string can be mistyped or shared by two classes, and the comparison does not narrow the type. `instanceof` both matches and narrows.
```

## Practice

```task
id: cec-http-error
title: An HTTP error that carries a status code
goal: |
  Work in `~/lab/errors-and-result-types/custom`. Write `http.ts` with two parts:

  - A class `HttpError extends Error` whose constructor takes a `statusCode: number` and a `message: string`, calls `super(message)`, sets `this.name = "HttpError"` and stores the code in a `statusCode` field.
  - A `try` block that throws `new HttpError(404, "not found")`, and a `catch` block that narrows with `instanceof HttpError` and prints the name, the status code and the message on three lines.

  The output of `node http.ts` must be exactly:

  ```
  HttpError
  404
  not found
  ```

  A second check looks for `class HttpError extends Error` and `this.name` in `http.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/custom
hints:
  - 'Declare `statusCode: number` as a field and assign `this.statusCode = statusCode`.'
  - 'Call `super(message)` first, and then set `this.name`.'
  - 'Narrow with `if (err instanceof HttpError)` before reading the fields.'
checks:
  - name: It prints the name, the status and the message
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
  Work in `~/lab/errors-and-result-types/custom`. Write `iserror.ts` with two parts:

  - A class `ConfigError extends Error` whose constructor takes a `message: string`, calls `super(message)` and sets `this.name = "ConfigError"`.
  - Code that creates one `ConfigError` and prints, on two lines, whether it is an instance of `ConfigError` and whether it is an instance of `Error`.

  The output of `node iserror.ts` must be exactly:

  ```
  true
  true
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/custom
hints:
  - 'A subclass instance answers `instanceof` for its own class and for `Error`.'
  - 'Print `e instanceof ConfigError` and then `e instanceof Error`.'
  - 'Both are `true`, which is why a general `Error` handler still catches it.'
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
