---
id: result-and-option-types
title: "Result and option types"
summary: "Instead of throwing, a function can return its failure as a value. A `Result<T, E>` is a discriminated union that is either a success carrying a value or a failure carrying an error, and an `Option<T>` is either some value or none. This lesson builds both and shows the compiler making you check the `ok` tag before you read `value`, which is the main benefit, because skipping the check is `TS2339`. It also compares this kind of failure with the thrown errors of the earlier lessons."
minutes: 26
objectives:
  - "Model success or failure as a `Result<T, E>` discriminated union"
  - "Narrow a `Result` on its `ok` tag before reading `value` or `error`"
  - "See `TS2339` when you read `value` without checking `ok`"
  - "Model presence or absence as an `Option<T>`"
  - "Unwrap an `Option` with a fallback"
sources:
  - title: "TypeScript Handbook: Narrowing (Discriminated Unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "TypeScript Handbook: Everyday Types (Union Types)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "The object type syntax that the two variants of a `Result` are built from, each a small object with a tag and a payload."
  - title: "MDN: Array.prototype.find()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/find
    kind: reference
    note: "A standard library method that already reports presence or absence, by returning the first matching element or `undefined`, which TypeScript types as `T | undefined`."
---

## Failure as a value

Throwing is not the only way to report failure. A function can return it, as a value that the type system tracks. The tool is a discriminated union, the pattern from [[unions-and-literals]], with one variant for success and one for failure, told apart by a shared tag. The usual name is `Result<T, E>`, which is either a success carrying a `T` or a failure carrying an `E`.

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

`parseAge` never throws. It returns a `Result`, `{ ok: true, value }` when the parse works and `{ ok: false, error }` when it does not. `"42"` gives `ok: 42`, `"duck"` fails the `NaN` check and `"-3"` fails the negative check. The caller checks `r.ok`, and inside each branch the union is narrowed, so `r.value` exists in the `true` branch and `r.error` in the `false` branch. The failure is now part of the return type and visible in the signature. A reader sees `Result<number, string>` and knows the call can fail.

## The compiler makes you check

Where a `Result` fits, the reason to prefer it over a thrown error is that the compiler enforces the check. A thrown error does not appear in the type signature and is easy to ignore. The `value` of a `Result` does not exist until you have proven that `ok` is `true`. Skip the check and you get a compile error:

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

The position `(10,15)` points at `value` in `r.value`. `TS2339` says that `value` does not exist on the whole union, and the second line names the reason, the `{ ok: false }` variant, which has no `value`. The compiler will not let you read it until you narrow with `if (r.ok)`. That is the safety. A forgotten error case is a compile error, not a crash at runtime. A thrown error gives no such guarantee, because nothing makes a caller wrap the call in `try` and `catch`.

```quiz
id: rot-must-check
question: "With `r: Result<string, string>`, why is `r.value` a `TS2339` error before any check?"
options:
  - text: "`value` exists only on the `{ ok: true }` variant, not on the whole union, so you must narrow on `ok` first"
    correct: true
  - "`Result` is not a real type, because a type alias disappears at runtime"
  - "`value` is private, because only the function that built the `Result` may read it"
  - "`r` is possibly `null`, because a function result can always be `null`"
explain: "On a discriminated union, a property that is not in every variant is not accessible until you narrow to the variant that has it. Checking `if (r.ok)` narrows to the success variant, where `value` exists."
```

## `Option` for presence or absence

When the only failure is that there is nothing there, such as a lookup that misses or a list that is empty, you do not need an error payload. An `Option<T>`, also called `Maybe`, is the union with two variants for that case, `some` carrying a value or `none`.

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

`first` returns `some(items[0])` for a non-empty array and `none` for an empty one. `unwrapOr` narrows on `kind` and returns the value or the fallback. The non-empty list gives `10`, and the empty list gives the fallback `-1`. The `none` constant is typed `Option<never>`, and because `never` is assignable to every type, the same `none` value works as an `Option` of any type. JavaScript's own convention for absence is `T | undefined`, which `Array.prototype.find` returns. A tagged `Option` is more explicit. It cannot be confused with an element whose value is `undefined`, and it requires the same narrowing as a `Result`.

```quiz
id: rot-option-vs-result
question: "When is an `Option<T>` the better fit than a `Result<T, E>`?"
options:
  - text: "When the only failure is absence, because then there is no error detail worth carrying"
    correct: true
  - "When you need to attach a detailed error message, because `none` can carry one"
  - "When the function cannot fail at all, because `some` is the only variant used"
  - "Always, because `Option` and `Result` are interchangeable"
explain: "`Option` models presence or absence with no error payload, such as a missed lookup or an empty list. When the failure carries information worth reporting, such as a message or a code, use `Result`, whose failure variant holds an `E`."
```

```mistakes
- **Reading `.value` before checking the tag.** It is `TS2339`. Narrow with `if (r.ok)` or `opt.kind === "some"` first, because the enforced check is the main benefit.
- **Leaving out the tag.** Without a literal tag such as `ok` or `kind` on every variant, the union is not discriminated, and checking a property does not narrow it. Keep the literal tag on every variant.
- **Using a `Result` for a bug that no caller can handle.** A programming error, such as an impossible state or a broken invariant, is better thrown. `Result` is for expected failures that a caller can recover from.
- **Returning `null` and assuming it works like an `Option`.** Under `strict` the compiler does make you check for `null` before using the value. But `null` carries no reason and cannot tell absence apart from a stored `null`. The next lesson, errors-vs-results, weighs these choices.
```

## Practice

```task
id: rot-divide-result
title: A division that returns a Result
goal: |
  Work in `~/lab/errors-and-result-types/result`. Write `divide.ts` with three parts:

  - A type `Result<T, E>` with the variants `{ ok: true; value: T }` and `{ ok: false; error: E }`.
  - A function `divide(a: number, b: number): Result<number, string>` that returns `{ ok: false, error: "divide by zero" }` when `b` is `0` and `{ ok: true, value: a / b }` otherwise.
  - Code that calls `divide(10, 2)` and `divide(1, 0)` and prints `ok: ` followed by the value or `err: ` followed by the error.

  The output of `node divide.ts` must be exactly:

  ```
  ok: 5
  err: divide by zero
  ```

  A second check looks for `ok: false` in `divide.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/result
hints:
  - 'Define `type Result<T, E> = { ok: true; value: T } | { ok: false; error: E }`.'
  - 'Return the failure variant when `b === 0`, and the success variant otherwise.'
  - 'Narrow with `if (r.ok)` before reading `r.value`.'
checks:
  - name: It prints the success and then the failure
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
  Work in `~/lab/errors-and-result-types/result`. Write `lookup.ts` with four parts:

  - A type `Option<T>` with the variants `{ kind: "some"; value: T }` and `{ kind: "none" }`.
  - A function `lookup(key: string): Option<number>` that returns `some` with the value `1` for `"a"` and `2` for `"b"`, and `none` for any other key.
  - A function `unwrapOr<T>(opt: Option<T>, fallback: T): T` that returns the value or the fallback.
  - Two `console.log` calls that print `unwrapOr(lookup("b"), 0)` and then `unwrapOr(lookup("z"), 0)`.

  The output of `node lookup.ts` must be exactly:

  ```
  2
  0
  ```

  A second check looks for `kind: "none"` in `lookup.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/result
hints:
  - 'The `none` variant has only `kind` and no `value`.'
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
