---
id: typing-promises
title: "Typing promises"
summary: "A promise's type is `Promise<T>`, where `T` is the type of the value it fulfils with — and the compiler infers it for you, so a function that returns `Promise.resolve(3)` is typed `Promise<number>` with no annotation. That `T` flows into every `.then` callback, which is why misusing the value is a compile error. This lesson reads inferred promise types from a declaration file, watches the callback parameter carry the right type, and shows why `Promise<any>` quietly throws away all of that checking where `Promise<unknown>` keeps it."
minutes: 24
objectives:
  - "Read `Promise<T>` as a promise that fulfils with a `T`"
  - "Let the compiler infer a function's `Promise` return type"
  - "See `T` flow into the `.then` callback parameter"
  - "Know that the rejection reason is not part of `Promise<T>`"
  - "Prefer `Promise<unknown>` over `Promise<any>` to keep checking"
sources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
  - title: "TypeScript Handbook: More on Functions — return types"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#return-type-annotations
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
resources:
  - title: "TypeScript Handbook: The unknown type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
    kind: docs
    note: "Why `Promise<unknown>` is safer than `Promise<any>`: `unknown` forces a narrowing check before use, where `any` disables checking entirely. The module [[the-top-and-bottom]] covers the pair in full."
  - title: "TypeScript lib: Promise and PromiseLike"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "The library declarations for `Promise<T>` and its methods. Reading them shows how `.then` carries `T` into its callback and how a returned promise flattens in the types."
---

## Promise of a T

A promise's type says what it will fulfil with. `Promise<number>` is a promise that, when it succeeds, hands you a `number`; `Promise<string>` hands you a string; `Promise<void>` succeeds with no useful value (a side-effecting async job). You rarely have to write the type, because the compiler infers it from what you resolve with:

```console runnable
$ mkdir -p ~/lab/promises/typed

$ cd ~/lab/promises/typed

$ cat > inferred.ts <<'EOF'
function loadScore() {
  return Promise.resolve(3)
}

const pending = loadScore()
EOF

$ tsc --declaration --emitDeclarationOnly inferred.ts

$ cat inferred.d.ts
declare function loadScore(): Promise<number>;
declare const pending: Promise<number>;
```

There is no annotation on `loadScore`, yet the compiler worked out its return type is `Promise<number>` — it saw `Promise.resolve(3)` and knew the fulfilled value is a `number`. Calling it gives `pending`, also typed `Promise<number>`. You can still write the annotation explicitly (`function loadScore(): Promise<number>`), and on a public API it is good documentation, but the inference is reliable.

## The type flows into then

The `T` in `Promise<T>` is not decoration — it is the type of the value your `.then` callback receives. The compiler tracks it there, so using the value the wrong way is caught at compile time:

```console runnable
$ cat > typing-error.ts <<'EOF'
function fetchCount(): Promise<number> {
  return Promise.resolve(3)
}

fetchCount().then((n) => n.toUpperCase())
EOF

$ tsc --noEmit typing-error.ts
typing-error.ts(5,28): error TS2339: Property 'toUpperCase' does not exist on type 'number'.
```

`fetchCount` is `Promise<number>`, so inside `.then` the parameter `n` is a `number`. Calling `n.toUpperCase()` — a string method — is `TS2339`, caught before the code ever runs. You never annotate `n` yourself; it comes from the promise's type. This is the payoff of typing promises: an async value is as type-checked as a synchronous one.

The one thing the type does **not** describe is the rejection reason. `Promise<number>` tells you the success type, but a promise can reject with anything, so the reason is untyped — in a `.catch` or `try`/`catch` it arrives as `unknown`. Modelling and narrowing that failure is its own subject, in [[errors-and-result-types]].

```quiz
id: tp-then-type
question: "Given `fetchCount(): Promise<number>`, what is the type of `n` in `fetchCount().then((n) => ...)`?"
options:
  - text: "`number` — the `T` in `Promise<T>` becomes the `.then` callback's parameter type"
    correct: true
  - "`any` — promise callbacks are always untyped"
  - "`Promise<number>` — the callback receives the promise itself"
  - "`unknown` — you must narrow it before use"
explain: "The fulfilled type flows into `.then`: a `Promise<number>` gives a `number` to its callback. That is why calling a string method on it is a compile error. (The rejection reason, by contrast, is untyped.)"
```

## Why Promise<any> is a trap

Because the fulfilled type flows into every `.then`, giving a promise the type `Promise<any>` throws that checking away everywhere the value is used. Compare it against `Promise<unknown>`:

```console runnable
$ cat > unknown-vs-any.ts <<'EOF'
const loose: Promise<any> = Promise.resolve(10)
const safe: Promise<unknown> = Promise.resolve(10)

loose.then((n) => n.toFixed(2))
safe.then((n) => n.toFixed(2))
EOF

$ tsc --noEmit unknown-vs-any.ts
unknown-vs-any.ts(5,18): error TS18046: 'n' is of type 'unknown'.
```

Both promises hold the number `10` at runtime. But `loose` is `Promise<any>`, so `n` is `any` and `n.toFixed(2)` is waved through with no check — if the value were not really a number, that would be a runtime crash the compiler never warned about. `safe` is `Promise<unknown>`, so `n` is `unknown`, and the compiler **stops** you at `TS18046` until you narrow it to a type first. When a promise's value genuinely is not known ahead of time — data from `JSON.parse`, an untyped library — reach for `Promise<unknown>` and narrow, never `Promise<any>`. `any` on a promise is contagious: every `.then` downstream inherits it.

```quiz
id: tp-any
question: "Why prefer `Promise<unknown>` over `Promise<any>` for a value of uncertain type?"
options:
  - text: "`unknown` forces you to narrow the value before use; `any` disables checking and lets mistakes through to runtime"
    correct: true
  - "`any` is slower at runtime than `unknown`"
  - "`Promise<any>` is a syntax error in strict mode"
  - "They are identical; the choice is only style"
explain: "`any` switches off type-checking for the value and everything derived from it, so a wrong use becomes a runtime crash. `unknown` keeps the value opaque until you prove its type with a check, catching the mistake at compile time."
```

```mistakes
- **Annotating a promise return type you could infer.** The compiler reads it from what you resolve with. Annotate public APIs for documentation, not every local helper.
- **Reaching for `Promise<any>` to silence an error.** It spreads `any` to every `.then` downstream. Use `Promise<unknown>` and narrow, or model the real type.
- **Expecting the rejection reason to be typed.** `Promise<T>` only types the success value. A caught reason is `unknown` — narrow it like any other unknown.
- **Writing `Promise<T>` by hand inside `async` code.** An `async` function's return is wrapped in a promise automatically; that is the next module, [[async-await-and-concurrency]].
```

## Practice

```task
id: tp-infer
title: Read an inferred promise type
goal: |
  Work in `~/lab/promises/typed`. Write `make.ts` with a function `makeTag()` — no return annotation — that returns `Promise.resolve("v1")`. Emit a declaration file and confirm the compiler inferred `Promise<string>`.

  Also leave the file runnable: after defining `makeTag`, call it and log the value as `tag: ...`, so that running it prints:

  ```
  tag: v1
  ```
setup: |
  mkdir -p /home/learner/lab/promises/typed
hints:
  - 'Do not annotate the return type; let `Promise.resolve("v1")` drive the inference.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly make.ts` and read `make.d.ts`.'
  - 'The declaration should say `makeTag(): Promise<string>`.'
checks:
  - name: The declaration shows the inferred Promise<string>
    run: 'cd /home/learner/lab/promises/typed && tsc --declaration --emitDeclarationOnly make.ts && grep -qE ''makeTag\(\): Promise<string>'' make.d.ts && echo ok'
    expect: ok
  - name: The file runs and prints the tag
    run: cd /home/learner/lab/promises/typed && node make.ts
    expect: 'tag: v1'
solution: |
  cd ~/lab/promises/typed
  cat > make.ts <<'EOF'
  function makeTag() {
    return Promise.resolve("v1")
  }

  makeTag().then((tag) => console.log("tag:", tag))
  EOF
  tsc --declaration --emitDeclarationOnly make.ts
  cat make.d.ts
  node make.ts
```

```task
id: tp-unknown
title: Keep checking with unknown
goal: |
  Still in `~/lab/promises/typed`, write `guarded.ts` with a `const raw: Promise<unknown> = Promise.resolve("hello")`, then a `.then` whose callback narrows the value with `typeof value === "string"` before calling `.toUpperCase()` on it and logging the result.

  The file must type-check cleanly under `tsc --noEmit` (the `unknown` is narrowed, so there is no error), and running it must print:

  ```
  HELLO
  ```
setup: |
  mkdir -p /home/learner/lab/promises/typed
hints:
  - 'Type the promise `Promise<unknown>` so the callback parameter is `unknown`.'
  - 'Guard with `if (typeof value === "string")` before `value.toUpperCase()`.'
  - 'Without the guard, `tsc` would report `TS18046`.'
checks:
  - name: It type-checks with the narrow and prints the upper-cased value
    run: cd /home/learner/lab/promises/typed && tsc --noEmit guarded.ts && node guarded.ts
    expect: 'HELLO'
solution: |
  cd ~/lab/promises/typed
  cat > guarded.ts <<'EOF'
  const raw: Promise<unknown> = Promise.resolve("hello")

  raw.then((value) => {
    if (typeof value === "string") {
      console.log(value.toUpperCase())
    }
  })
  EOF
  tsc --noEmit guarded.ts
  node guarded.ts
```
