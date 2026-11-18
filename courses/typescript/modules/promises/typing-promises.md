---
id: typing-promises
title: "Typing promises"
summary: "The type of a promise is `Promise<T>`, where `T` is the type of the value it fulfills with. The compiler infers it for you, so a function that returns `Promise.resolve(3)` is typed `Promise<number>` with no annotation. That `T` flows into every `.then` callback, which is why using the value the wrong way is a compile error. This lesson reads inferred promise types from a declaration file, watches the callback parameter get the right type and shows why `Promise<any>` throws away all of that checking without a word while `Promise<unknown>` keeps it."
minutes: 24
objectives:
  - "Read `Promise<T>` as a promise that fulfills with a `T`"
  - "Let the compiler infer the `Promise` return type of a function"
  - "See `T` flow into the `.then` callback parameter"
  - "Know that the rejection reason is not part of `Promise<T>`"
  - "Prefer `Promise<unknown>` over `Promise<any>` to keep checking"
sources:
  - title: "TypeScript Handbook: Everyday Types (Functions Which Return Promises)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#functions-which-return-promises
  - title: "TypeScript Handbook: Everyday Types (Return Type Annotations)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#return-type-annotations
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
resources:
  - title: "TypeScript Handbook: More on Functions (unknown)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
    kind: docs
    note: "Why `Promise<unknown>` is safer than `Promise<any>`. A value of type `unknown` needs a narrowing check before you use it, while `any` turns checking off entirely."
  - title: "TypeScript Source: lib.es5.d.ts (Promise and PromiseLike)"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The declarations of `Promise<T>` and `PromiseLike<T>`. The `then` method passes `T` to its callback and accepts a callback result of `TResult1 | PromiseLike<TResult1>`, which is how a returned promise flattens in the types. The rejection reason is typed `any`."
---

## A promise of a `T`

The type of a promise says what it will fulfill with. `Promise<number>` is a promise that gives you a `number` when it succeeds, and `Promise<string>` gives you a string. `Promise<void>` succeeds with no useful value, as for an asynchronous job that only has side effects. You rarely have to write the type, because the compiler infers it from the value you resolve with:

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

There is no annotation on `loadScore`, yet the compiler worked out that its return type is `Promise<number>`. It saw `Promise.resolve(3)` and knew that the fulfilled value is a `number`. Calling it gives `pending`, which is also typed `Promise<number>`. You can still write the annotation, as in `function loadScore(): Promise<number>`, and on a public API it documents the function, but the inference is reliable.

## The type flows into `then`

The `T` in `Promise<T>` is more than a label. It is the type of the value that your `.then` callback receives. The compiler tracks it there, so using the value the wrong way is caught at compile time:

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

`fetchCount` returns `Promise<number>`, so inside `.then` the parameter `n` is a `number`. Calling `n.toUpperCase()`, a string method, is `TS2339`, and the position `(5,28)` points at `toUpperCase`. The mistake is caught before the code ever runs. You never annotate `n` yourself, because it comes from the type of the promise. That is what typing promises buys you, an asynchronous value that is checked as closely as a synchronous one.

The one thing the type does not describe is the rejection reason. `Promise<number>` tells you the success type, but a promise can reject with anything, so the reason has no useful type. In a `.catch` callback it arrives as `any`, and in a `catch` block under `strict` it arrives as `unknown`. Modeling and narrowing that failure is a subject of its own, which [[errors-and-result-types]] covers.

```quiz
id: tp-then-type
question: "Given `fetchCount(): Promise<number>`, what is the type of `n` in `fetchCount().then((n) => ...)`?"
options:
  - text: "`number`, because the `T` in `Promise<T>` becomes the type of the callback parameter"
    correct: true
  - "`any`, because promise callbacks are always untyped"
  - "`Promise<number>`, because the callback receives the promise itself"
  - "`unknown`, because a value that arrives later must be narrowed before use"
explain: "The fulfilled type flows into `.then`, so a `Promise<number>` gives a `number` to its callback. That is why calling a string method on it is a compile error. The rejection reason is different and has no useful type."
```

## Why `Promise<any>` is a trap

Because the fulfilled type flows into every `.then`, giving a promise the type `Promise<any>` throws that checking away everywhere the value is used. Compare it with `Promise<unknown>`:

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

Both promises hold the number `10` at runtime. But `loose` is `Promise<any>`, so `n` is `any` and `n.toFixed(2)` passes with no check. If the value were not really a number, that would be a crash at runtime that the compiler never warned about. `safe` is `Promise<unknown>`, so `n` is `unknown`, and the compiler stops you with `TS18046` until you narrow it. The position `(5,18)` points at the `n` in `n.toFixed`. When the value of a promise is not known ahead of time, such as data from `JSON.parse` or an untyped library, use `Promise<unknown>` and narrow, never `Promise<any>`. `any` on a promise spreads, because each `.then` on it returns a `Promise<any>` too.

```quiz
id: tp-any
question: "Why prefer `Promise<unknown>` over `Promise<any>` for a value of uncertain type?"
options:
  - text: "`unknown` makes you narrow the value before use, while `any` turns checking off and lets mistakes through to runtime"
    correct: true
  - "`any` is slower at runtime than `unknown`, because the engine checks it on every use"
  - "`Promise<any>` is an error under `strict`, because `strict` forbids `any`"
  - "They behave the same, because both accept any value"
explain: "`any` turns off type checking for the value and for everything derived from it, so a wrong use becomes a crash at runtime. `unknown` lets you do nothing with the value until a check proves its type, which catches the mistake at compile time."
```

```mistakes
- **Annotating a promise return type that the compiler could infer.** The compiler reads it from the value you resolve with. Annotate public APIs to document them, not every local helper.
- **Using `Promise<any>` to silence an error.** It spreads `any` to every `.then` after it. Use `Promise<unknown>` and narrow, or write the real type.
- **Expecting the rejection reason to be typed.** `Promise<T>` types only the success value. The reason is `any` in a `.catch` callback and `unknown` in a `catch` block under `strict`. Narrow it in both places, as you would any `unknown` value.
- **Wrapping return values in a promise by hand inside `async` code.** An `async` function wraps its return value in a promise automatically, and [[async-await-and-concurrency]] covers that next.
```

## Practice

```task
id: tp-infer
title: Read an inferred promise type
goal: |
  Work in `~/lab/promises/typed`. Write `make.ts` with two parts:

  - A function `makeTag()` with no return type annotation that returns `Promise.resolve("v1")`.
  - A call `makeTag()` whose `.then` callback prints `tag:` followed by the value.

  A check emits a declaration file with `tsc --declaration --emitDeclarationOnly make.ts` and looks for `makeTag(): Promise<string>` in `make.d.ts`. The output of `node make.ts` must be exactly:

  ```
  tag: v1
  ```
setup: |
  mkdir -p /home/learner/lab/promises/typed
hints:
  - 'Do not annotate the return type, and let `Promise.resolve("v1")` drive the inference.'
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
  Work in `~/lab/promises/typed`. Write `guarded.ts` with two parts:

  - A constant `const raw: Promise<unknown> = Promise.resolve("hello")`.
  - A `.then` on `raw` whose callback narrows the value with `typeof value === "string"` and then prints `value.toUpperCase()`.

  `guarded.ts` must type-check with `tsc --noEmit`, which works because the `unknown` value is narrowed before use. The output of `node guarded.ts` must be exactly:

  ```
  HELLO
  ```
setup: |
  mkdir -p /home/learner/lab/promises/typed
hints:
  - 'Type the promise `Promise<unknown>`, so that the callback parameter is `unknown`.'
  - 'Guard with `if (typeof value === "string")` before `value.toUpperCase()`.'
  - 'Without the guard, `tsc` would report `TS18046`.'
checks:
  - name: It type-checks with the narrowing and prints the value in upper case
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
