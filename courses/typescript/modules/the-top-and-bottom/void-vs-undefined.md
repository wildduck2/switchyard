---
id: void-vs-undefined
title: "void versus undefined"
summary: "`void` and `undefined` look interchangeable — both describe a function that returns nothing useful — but they behave differently in the one place it matters: a callback typed to return `void` accepts a function that returns a value, and the value is simply ignored, which is why `array.forEach(n => list.push(n))` type-checks even though `push` returns a number. This lesson pins down that contextual-void rule, shows a `void` variable holding only `undefined`, captures the asymmetry where `() => void` accepts a value-returning function but `() => undefined` does not, and explains why you cannot use a `void` result."
minutes: 24
objectives:
  - "Explain that `void` means the return value is meant to be ignored"
  - "Assign a value-returning function to a `void`-returning callback type"
  - "Use the rule that makes `forEach(n => arr.push(n))` type-check"
  - "Distinguish `() => void` from `() => undefined`"
  - "See `TS2322` when you try to use a `void` result as a value"
sources:
  - title: "TypeScript Handbook: void"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#void
  - title: "TypeScript FAQ: Why are functions returning non-void assignable to void-returning function types?"
    url: https://github.com/microsoft/TypeScript/wiki/FAQ#why-are-functions-returning-non-void-assignable-to-function-returning-void
  - title: "MDN: undefined"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/undefined
resources:
  - title: "TypeScript Handbook: Function type expressions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
    kind: docs
    note: "Where callback types are written — the `(n: number) => void` shape whose return the contextual-void rule lets a caller ignore."
  - title: "MDN: the void operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/void
    kind: reference
    note: "JavaScript's own `void` — it evaluates an expression and yields `undefined`, the runtime echo of the type that means \"ignore this result.\""
---

## Two ways to say "nothing"

`void` is the return type of a function that does not return a useful value — a `console.log`, a setter, an event handler. `undefined` is a real type too, inhabited by the single value `undefined`. On the surface they overlap: a function with no `return` produces `undefined` at runtime and is typed `void`. But `void` carries an extra meaning that `undefined` does not — *this return value is meant to be ignored* — and that meaning changes how it behaves in callback positions, which is where the distinction earns its keep.

## The callback rule

Here is the behavior that surprises everyone the first time. A function type that returns `void` will accept a function that returns *something*, and the returned value is just discarded:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/void

$ cd ~/lab/the-top-and-bottom/void

$ cat > callback.ts <<'EOF'
type Callback = (n: number) => void
const cb: Callback = (n) => n * 2
cb(10)

const nums: number[] = []
const source = [1, 2, 3]
source.forEach((n) => nums.push(n))
console.log(nums)
EOF

$ node callback.ts
[ 1, 2, 3 ]
```

Two things are happening. `const cb: Callback = (n) => n * 2` assigns a function that returns a `number` to a type that says it returns `void` — and it compiles, because `void` promises nothing about the return, so a caller who ignores it cannot be misled. More usefully, `source.forEach((n) => nums.push(n))` type-checks even though `Array.push` returns the new length (a `number`). `forEach`'s callback is typed `(value) => void`, and the contextual-void rule lets your value-returning arrow slot right in. Without this rule, half the one-line callbacks you write — `forEach`, `addEventListener`, `then` — would be errors demanding a braces-and-no-return rewrite.

```quiz
id: void-callback
question: "Why does `[1, 2].forEach(n => arr.push(n))` type-check, when `arr.push` returns a `number` and `forEach`'s callback returns `void`?"
options:
  - text: "A function returning a value is assignable to a `void`-returning type; the value is ignored, not an error"
    correct: true
  - "`push` is specially exempted by `forEach`"
  - "`void` and `number` are the same type"
  - "It does not type-check; you must wrap the body in braces"
explain: "The contextual-void rule: a `void` return type means the caller ignores the result, so a function that happens to return a value is safely assignable to it. This is what makes one-line callbacks to `forEach`, `then`, and event handlers work."
```

## A void variable holds only undefined

The `void` type on a plain *variable* — as opposed to a return position — is nearly useless, and seeing why sharpens the distinction. A `void` variable accepts only `undefined`:

```console runnable
$ cat > var.ts <<'EOF'
let nothing: void = undefined
let bad: void = 1
EOF

$ tsc --noEmit var.ts
var.ts(2,5): error TS2322: Type 'number' is not assignable to type 'void'.
```

`undefined` goes in; `1` does not — `TS2322`. A `void` value carries no information you can use, so annotating a variable `void` is almost always a mistake for `undefined` or a sign the design is off. `void` belongs in a return type, where its "ignore me" meaning does real work. Note the contrast with the previous section: the relaxed rule is specifically for *function return types* in a callback position, not for ordinary values.

## void and undefined are not the same

Because `void` means "ignored" and `undefined` means "the value `undefined`," they are not interchangeable even in return position. `() => void` accepts a function returning any value; `() => undefined` demands the return actually be `undefined`:

```console runnable
$ cat > asym.ts <<'EOF'
type ReturnsVoid = () => void
type ReturnsUndefined = () => undefined

const a: ReturnsVoid = () => 42
const b: ReturnsUndefined = () => 42
EOF

$ tsc --noEmit asym.ts
asym.ts(5,35): error TS2322: Type 'number' is not assignable to type 'undefined'.
```

`const a` is fine — `void` discards the `42`. `const b` fails — `undefined` is a specific type, and `42` is not it. This is the practical reason to type a callback `(...) => void` rather than `(...) => undefined`: the `void` version lets callers pass concise value-returning functions, while the `undefined` version rejects them. Reach for `undefined` only when you genuinely require the value `undefined`, which is rare; reach for `void` for "I return nothing you should use," which is common.

```quiz
id: void-vs-undefined-return
question: "Which callback type accepts `() => 42` without error?"
options:
  - text: "`() => void` — it ignores the returned value"
    correct: true
  - "`() => undefined` — it also accepts any return"
  - "Both accept it"
  - "Neither; `42` must be wrapped"
explain: "`() => void` accepts a function returning any value because the result is ignored. `() => undefined` requires the return to be the value `undefined`, so `() => 42` is `TS2322` against it."
```

## You cannot use a void result

The flip side of "the value is ignored" is that the compiler holds you to it: the result of a `void`-typed call is itself `void`, and you cannot use it as a real value.

```console runnable
$ cat > result.ts <<'EOF'
function log(): void {
  console.log("hi")
}
const r = log()
const n: number = r
EOF

$ tsc --noEmit result.ts
result.ts(5,7): error TS2322: Type 'void' is not assignable to type 'number'.
```

`const r = log()` gives `r` the type `void`, and `const n: number = r` fails with `TS2322`. At runtime `r` is `undefined`, but the type is `void`, and `void` is not assignable to `number` — the compiler is stopping you from treating a "nothing returned" as a usable value. If you find yourself wanting the result of a `void` function, the function should probably return something, and its type should say so.

```mistakes
- **Annotating a variable `void`.** A `void` variable holds only `undefined` and carries no usable information. You almost certainly want `undefined`, or a real type.
- **Typing a callback `() => undefined` to mean "returns nothing".** That rejects value-returning one-liners. Use `() => void`, which accepts them and ignores the value.
- **Expecting `void` and `undefined` to be interchangeable.** They are not: `() => void` accepts `() => 42`, `() => undefined` does not. `void` means ignored; `undefined` means the specific value.
- **Trying to use the result of a `void` call.** It is typed `void` and is `TS2322` anywhere a value is needed, even though it is `undefined` at runtime.
```

## Practice

```task
id: void-foreach
title: Use the contextual-void rule
goal: |
  Work in `~/lab/the-top-and-bottom/void`. Write `collect.ts` that starts from `const out: string[] = []`, takes `const words = ["a", "bb", "ccc"]`, and uses `words.forEach` with a one-line callback that calls `out.push(...)` with each word's length as a string — relying on the fact that `push` returns a number yet the `void` callback accepts it. Print `out`.

  The output must be exactly:

  ```
  [ '1', '2', '3' ]
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/void
hints:
  - 'The callback body can be `out.push(String(w.length))` with no braces — `push` returns a number and the `void` callback ignores it.'
  - 'Node prints a string array as `[ ''1'', ''2'', ''3'' ]`.'
  - 'Use `String(w.length)` to convert the length to a string.'
checks:
  - name: The value-returning callback is accepted and builds the array
    run: cd /home/learner/lab/the-top-and-bottom/void && node collect.ts
    expect: "[ '1', '2', '3' ]"
  - name: It uses forEach with a push callback
    run: cd /home/learner/lab/the-top-and-bottom/void && grep -q 'forEach' collect.ts && grep -q 'push' collect.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/void
  cat > collect.ts <<'EOF'
  const out: string[] = []
  const words = ["a", "bb", "ccc"]
  words.forEach((w) => out.push(String(w.length)))
  console.log(out)
  EOF
  node collect.ts
```

```task
id: void-undefined-distinction
title: Show undefined is stricter than void
goal: |
  Still in `~/lab/the-top-and-bottom/void`, write `strict.ts` with `type RU = () => undefined` and a constant `const f: RU = () => 42`. Confirm the compiler rejects it with `TS2322` — proof that `() => undefined` demands the return actually be `undefined`, unlike `() => void`.

  Run `tsc --noEmit strict.ts` and confirm it reports the error.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/void
hints:
  - 'Type the function as `() => undefined`, then return `42` from it.'
  - '`42` is a `number`, not `undefined`, so the assignment is `TS2322`.'
  - 'Contrast: `() => void` would accept the same function.'
checks:
  - name: Returning a value against an undefined return type is rejected
    run: cd /home/learner/lab/the-top-and-bottom/void && tsc --noEmit strict.ts 2>&1 | grep -q 'TS2322' && echo caught
    expect: caught
  - name: It names undefined as the type it could not assign to
    run: cd /home/learner/lab/the-top-and-bottom/void && tsc --noEmit strict.ts 2>&1 | grep -q "type 'undefined'" && echo named
    expect: named
solution: |
  cd ~/lab/the-top-and-bottom/void
  cat > strict.ts <<'EOF'
  type RU = () => undefined
  const f: RU = () => 42
  EOF
  tsc --noEmit strict.ts
```
