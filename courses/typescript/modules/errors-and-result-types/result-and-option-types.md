---
id: result-and-option-types
title: "Result and option types"
summary: "Instead of throwing, a function can return its failure as a value: a `Result<T, E>` discriminated union that is either a success carrying a value or a failure carrying an error, and an `Option<T>` that is either some value or none. This lesson builds both, shows the compiler forcing you to check the `ok` tag before touching `value` (that is the whole point — a `TS2339` if you skip it), and contrasts this value-level failure with the thrown errors of the earlier lessons."
minutes: 26
objectives:
  - "Model success-or-failure as a `Result<T, E>` discriminated union"
  - "Narrow a `Result` on its `ok` tag before reading `value` or `error`"
  - "See `TS2339` when you read `value` without checking `ok`"
  - "Model presence-or-absence as an `Option<T>`"
  - "Unwrap an `Option` with a fallback"
sources:
  - title: "TypeScript Handbook: Discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "TypeScript Handbook: Union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Object types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "The object-type syntax the two variants of a `Result` are built from — each a small object with a tag and a payload."
  - title: "MDN: Array.prototype.find"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/find
    kind: reference
    note: "A standard-library function that already returns presence-or-absence as `T | undefined` — the lightweight cousin of the `Option` type this lesson builds."
---

## Failure as a value

Throwing is not the only way to report failure. A function can *return* it, as a value the type system tracks. The tool is a **discriminated union** — the pattern from the [[unions-and-literals]] module — with one variant for success and one for failure, told apart by a shared tag. The conventional name is `Result<T, E>`: a success carrying a `T`, or a failure carrying an `E`.

```console runnable
$ mkdir -p ~/lab/errors-and-result-types/result

$ cd ~/lab/errors-and-result-types/result

$ cat > result.ts <<'EOF'
type Result<T, E> =
  | { ok: true; value: T }
  | { ok: false; error: E }

function parseAge(input: string): Result<number, string> {
  const n = Number(input)
  if (Number.isNaN(n)) {
    return { ok: false, error: "not a number: " + input }
  }
  if (n < 0) {
    return { ok: false, error: "negative age: " + n }
  }
  return { ok: true, value: n }
}

for (const input of ["42", "duck", "-3"]) {
  const r = parseAge(input)
  if (r.ok) {
    console.log("ok:", r.value)
  } else {
    console.log("err:", r.error)
  }
}
EOF

$ node result.ts
ok: 42
err: not a number: duck
err: negative age: -3
```

`parseAge` never throws. It returns a `Result`: `{ ok: true, value }` when the parse works, `{ ok: false, error }` when it does not. The caller checks `r.ok`, and inside each branch the union is narrowed — `r.value` exists in the `true` branch, `r.error` in the `false` branch. The failure is now part of the return type, visible in the signature, impossible to forget at a glance. A reader sees `Result<number, string>` and knows this can fail.

## The compiler makes you check

The reason to prefer a `Result` over a thrown error, in the cases where it fits, is that the compiler *enforces* the check. A thrown error is invisible in the type signature and easy to ignore; a `Result`'s `value` does not exist until you have proven `ok` is `true`. Skip the check and you get a compile error:

```console runnable
$ cat > resulterr.ts <<'EOF'
type Result<T, E> =
  | { ok: true; value: T }
  | { ok: false; error: E }

function load(): Result<string, string> {
  return { ok: false, error: "nope" }
}

const r = load()
console.log(r.value.toUpperCase())
EOF

$ tsc --noEmit resulterr.ts
resulterr.ts(10,15): error TS2339: Property 'value' does not exist on type 'Result<string, string>'.
  Property 'value' does not exist on type '{ ok: false; error: string; }'.
```

`TS2339` — `value` does not exist on the whole union, because the `{ ok: false }` variant has no `value`. The compiler will not let you read it until you narrow with `if (r.ok)`. That is the safety: a forgotten error case is a red squiggle at compile time, not a crash at runtime. A thrown error offers no such guarantee; nothing makes a caller wrap the call in `try`/`catch`.

```quiz
id: rot-must-check
question: "With `r: Result<string, string>`, why is `r.value` a `TS2339` error before any check?"
options:
  - text: "`value` exists only on the `{ ok: true }` variant, not on the whole union, so you must narrow on `ok` first"
    correct: true
  - "`Result` is not a real type"
  - "`value` is private"
  - "`r` is possibly null"
explain: "On a discriminated union, a property that is not in every variant is not accessible until you narrow to the variant that has it. Checking `if (r.ok)` narrows to the success variant, where `value` exists."
```

## Option: presence or absence

When the only failure is "there is nothing here" — a lookup that misses, a list that is empty — you do not need a full error payload. An **`Option<T>`** (also called `Maybe`) is the two-variant union for that: `some` carrying a value, or `none`.

```console runnable
$ cat > option.ts <<'EOF'
type Option<T> =
  | { kind: "some"; value: T }
  | { kind: "none" }

function some<T>(value: T): Option<T> {
  return { kind: "some", value }
}

const none: Option<never> = { kind: "none" }

function first<T>(items: T[]): Option<T> {
  return items.length > 0 ? some(items[0]) : none
}

function unwrapOr<T>(opt: Option<T>, fallback: T): T {
  return opt.kind === "some" ? opt.value : fallback
}

console.log(unwrapOr(first([10, 20, 30]), -1))
console.log(unwrapOr(first<number>([]), -1))
EOF

$ node option.ts
10
-1
```

`first` returns `some(items[0])` for a non-empty array and `none` for an empty one. `unwrapOr` narrows on `kind` and returns the value or the fallback. The non-empty list yields `10`; the empty list yields the fallback `-1`. This is a more explicit cousin of JavaScript's own `T | undefined` convention — `Array.prototype.find` returns exactly that — but a tagged `Option` cannot be confused with a real `undefined` *value*, and it forces the same narrowing a `Result` does.

```quiz
id: rot-option-vs-result
question: "When is an `Option<T>` the better fit than a `Result<T, E>`?"
options:
  - text: "When the only failure is absence, so there is no error detail worth carrying"
    correct: true
  - "When you need to attach a rich error message to the failure"
  - "When the function cannot fail at all"
  - "`Option` and `Result` are interchangeable in every case"
explain: "`Option` models presence or absence with no error payload — a missed lookup, an empty list. When the failure carries information worth reporting (a message, a code), reach for `Result`, whose failure variant holds an `E`."
```

```mistakes
- **Reading `.value` before checking the tag.** It is `TS2339`. Narrow with `if (r.ok)` (or `opt.kind === \"some\"`) first — the enforced check is the whole benefit.
- **Giving both variants the same shape.** Without a distinguishing tag (`ok`, `kind`) the union is not discriminated and will not narrow. Keep the literal tag on every variant.
- **Using a `Result` for a bug you cannot handle.** A programming error — an impossible state, a broken invariant — is better thrown. `Result` is for expected, recoverable failures a caller will act on.
- **Returning `null` instead of an `Option`.** `null`/`undefined` work, but they do not force a check the way a tagged union does, and they collide with a real `null` value. The next lesson weighs these choices.
```

## Practice

```task
id: rot-divide-result
title: A division that returns a Result
goal: |
  Work in `~/lab/errors-and-result-types/result`. Write `divide.ts` with a `Result<T, E>` type and a function `divide(a: number, b: number): Result<number, string>` that returns `{ ok: false, error: "divide by zero" }` when `b` is `0` and `{ ok: true, value: a / b }` otherwise. For each of `divide(10, 2)` and `divide(1, 0)`, print `ok: ` + the value or `err: ` + the error.

  The output must be exactly:

  ```
  ok: 5
  err: divide by zero
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/result
hints:
  - 'Define `type Result<T, E> = { ok: true; value: T } | { ok: false; error: E }`.'
  - 'Return the failure variant when `b === 0`, the success variant otherwise.'
  - 'Narrow with `if (r.ok)` before reading `r.value`.'
checks:
  - name: It prints the success then the failure
    run: cd /home/learner/lab/errors-and-result-types/result && node divide.ts
    expect: |
      ok: 5
      err: divide by zero
  - name: It returns a tagged Result, not a thrown error
    run: cd /home/learner/lab/errors-and-result-types/result && grep -qE 'ok:[[:space:]]*false' divide.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/result
  cat > divide.ts <<'EOF'
  type Result<T, E> =
    | { ok: true; value: T }
    | { ok: false; error: E }

  function divide(a: number, b: number): Result<number, string> {
    if (b === 0) {
      return { ok: false, error: "divide by zero" }
    }
    return { ok: true, value: a / b }
  }

  for (const [a, b] of [[10, 2], [1, 0]]) {
    const r = divide(a, b)
    if (r.ok) {
      console.log("ok: " + r.value)
    } else {
      console.log("err: " + r.error)
    }
  }
  EOF
  node divide.ts
```

```task
id: rot-option-unwrap
title: Unwrap an Option with a fallback
goal: |
  Still in `~/lab/errors-and-result-types/result`, write `lookup.ts` with an `Option<T>` type (`{ kind: "some"; value: T } | { kind: "none" }`) and a function `lookup(key: string): Option<number>` that returns `some` for `"a"` (value `1`) and `"b"` (value `2`), and `none` for anything else. Write `unwrapOr(opt, fallback)` and print `unwrapOr(lookup("b"), 0)` then `unwrapOr(lookup("z"), 0)`.

  The output must be exactly:

  ```
  2
  0
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/result
hints:
  - 'The `none` variant has only `kind`, no `value`.'
  - 'In `unwrapOr`, narrow with `opt.kind === "some"` before reading `opt.value`.'
  - 'Return the fallback for the `none` case.'
checks:
  - name: It unwraps a present value and falls back for an absent one
    run: cd /home/learner/lab/errors-and-result-types/result && node lookup.ts
    expect: |
      2
      0
  - name: It uses a tagged Option
    run: cd /home/learner/lab/errors-and-result-types/result && grep -qE 'kind:[[:space:]]*"none"' lookup.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/result
  cat > lookup.ts <<'EOF'
  type Option<T> =
    | { kind: "some"; value: T }
    | { kind: "none" }

  function lookup(key: string): Option<number> {
    const table: Record<string, number> = { a: 1, b: 2 }
    const hit = table[key]
    return hit === undefined ? { kind: "none" } : { kind: "some", value: hit }
  }

  function unwrapOr<T>(opt: Option<T>, fallback: T): T {
    return opt.kind === "some" ? opt.value : fallback
  }

  console.log(unwrapOr(lookup("b"), 0))
  console.log(unwrapOr(lookup("z"), 0))
  EOF
  node lookup.ts
```
