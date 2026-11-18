---
id: void-vs-undefined
title: "void versus undefined"
summary: "`void` and `undefined` look interchangeable, because both describe a function that returns nothing useful, but they behave differently for callbacks. A function type that returns `void` accepts a function that returns a value, and the value is ignored, which is why `array.forEach(n => list.push(n))` type-checks although `push` returns a number. This lesson shows that rule, a `void` variable that holds only `undefined` and the difference between `() => void` and `() => undefined`. It also shows why you cannot use the result of a `void` call."
minutes: 24
objectives:
  - "Explain that `void` means the return value is meant to be ignored"
  - "Assign a function that returns a value to a callback type that returns `void`"
  - "Use the rule that makes `forEach(n => arr.push(n))` type-check"
  - "Tell `() => void` apart from `() => undefined`"
  - "See `TS2322` when you try to use a `void` result as a value"
sources:
  - title: "TypeScript Handbook: More on Functions (Return type void)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#return-type-void
  - title: "TypeScript FAQ: Why are functions returning non-void assignable to void-returning function types?"
    url: https://github.com/microsoft/TypeScript/wiki/FAQ#why-are-functions-returning-non-void-assignable-to-function-returning-void
  - title: "MDN: undefined"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/undefined
resources:
  - title: "TypeScript Handbook: More on Functions (Function type expressions)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
    kind: docs
    note: "The handbook section on function types such as `(a: string) => void`, the form that callback parameters use."
  - title: "MDN: void operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/void
    kind: reference
    note: "JavaScript's `void` operator, which is a different thing from the type. It evaluates an expression and returns `undefined`, as in `void 0`."
---

## Two ways to say nothing

`void` is the return type of a function that does not return a useful value, such as a logger, a setter or an event handler. `undefined` is a real type too, with one value, `undefined`. The two overlap. A function with no `return` gives `undefined` at runtime and is typed `void`. But `void` carries an extra meaning that `undefined` does not, that the return value is meant to be ignored, and that meaning changes how it behaves for callbacks.

## The callback rule

This behavior surprises most people the first time. A function type that returns `void` accepts a function that returns a value, and the value is discarded:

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

$ tsc --noEmit callback.ts

$ echo "exit $?"
exit 0

$ node callback.ts
[ 1, 2, 3 ]
```

`tsc` exits with `0`, so two things compile here. `const cb: Callback = (n) => n * 2` assigns a function that returns a `number` to a type that returns `void`. That is allowed, because `void` promises nothing about the return value, so a caller that ignores it cannot be misled. `cb(10)` returns `20` at runtime, and the type `void` tells the caller not to use it. The more useful case is `source.forEach((n) => nums.push(n))`, which type-checks although `push` returns the new length of the array, a `number`. The callback parameter of `forEach` is typed `(value: T, index: number, array: T[]) => void`, so your arrow function that returns a value fits. Without this rule, a one-line callback such as `(n) => nums.push(n)` would be an error, and you would have to rewrite it with braces and no `return`. `node` then prints the filled array, `[ 1, 2, 3 ]`.

The rule applies to function types only. A function that is itself annotated with the return type `void` must not return a value, so `function double(n: number): void { return n * 2 }` is the error `TS2322`.

```quiz
id: void-callback
question: "Why does `[1, 2].forEach(n => arr.push(n))` type-check, when `arr.push` returns a `number` and `forEach`'s callback returns `void`?"
options:
  - text: "A function that returns a value is assignable to a function type that returns `void`, and the value is ignored"
    correct: true
  - "`forEach` makes an exception for `push`, because `push` is a built-in method"
  - "`void` and `number` are the same type, because both can hold a number"
  - "It does not type-check, because the body must be wrapped in braces"
explain: "A `void` return type means that the caller ignores the result, so a function that returns a value is safely assignable to it. This is what lets one-line callbacks to `forEach` compile."
```

## A `void` variable holds only `undefined`

The `void` type on a plain variable, outside a return type, is nearly useless, and seeing why makes the difference clearer. A `void` variable accepts only `undefined`:

```console runnable
$ cat > var.ts <<'EOF'
let nothing: void = undefined
let bad: void = 1
EOF

$ tsc --noEmit var.ts
var.ts(2,5): error TS2322: Type 'number' is not assignable to type 'void'.
```

`undefined` is accepted, and `1` is rejected with `TS2322` at `(2,5)`, the variable `bad`. A `void` value carries no information that you can use, so a variable annotated `void` is almost always a mistake, either for `undefined` or for a design that needs another look. `void` belongs in a return type, where its meaning of "ignore this" does real work. The relaxed rule from the previous section applies to function types, not to ordinary values.

## `void` and `undefined` are not the same

Because `void` means ignored and `undefined` means the value `undefined`, they are not interchangeable even as return types. `() => void` accepts a function that returns any value, while `() => undefined` requires the return value to be `undefined`:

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

`const a` is fine, because `void` discards the `42`. `const b` fails at `(5,35)`, the `42`, because `undefined` is a specific type and `42` is not of that type. This is the practical reason to type a callback as `(...) => void` and not as `(...) => undefined`. The `void` version lets callers pass short functions that return a value, and the `undefined` version rejects them. Use `undefined` only when you need the value `undefined`, which is rare, and use `void` for a function whose return value nobody should use, which is common.

```quiz
id: void-vs-undefined-return
question: "Which callback type accepts `() => 42` without error?"
options:
  - text: "`() => void`, because it ignores the returned value"
    correct: true
  - "`() => undefined`, because it also accepts any return value"
  - "Both accept it, because `void` and `undefined` mean the same thing"
  - "Neither, because `42` must be wrapped in a function that returns nothing"
explain: "`() => void` accepts a function that returns any value, because the result is ignored. `() => undefined` requires the return value to be `undefined`, so `() => 42` is `TS2322` against it."
```

## You cannot use a `void` result

Because the value is meant to be ignored, the compiler holds you to that. The result of a call to a `void` function has the type `void`, and you cannot use it as a real value:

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

`const r = log()` gives `r` the type `void`, and `const n: number = r` fails with `TS2322` at `(5,7)`, the variable `n`. At runtime `r` is `undefined`, but its type is `void`, and `void` is not assignable to `number`. The compiler stops you from treating a result that was meant to be ignored as a usable value. If you want the result of a `void` function, the function should probably return something, and its type should say so.

```mistakes
- **Annotating a variable `void`.** A `void` variable holds only `undefined` and carries no usable information. You almost certainly want `undefined` or a real type.
- **Typing a callback `() => undefined` to say that it returns nothing.** That rejects one-line functions that return a value. Use `() => void`, which accepts them and ignores the value.
- **Expecting `void` and `undefined` to be interchangeable.** `() => void` accepts `() => 42`, and `() => undefined` does not. `void` means ignored, and `undefined` means the specific value.
- **Trying to use the result of a `void` call.** It is typed `void`, so using it where a value is needed is `TS2322`, even though it is `undefined` at runtime.
```

## Practice

```task
id: void-foreach
title: Use the contextual-void rule
goal: |
  Work in `~/lab/the-top-and-bottom/void`. Write `collect.ts` that starts with `const out: string[] = []` and `const words = ["a", "bb", "ccc"]`. Call `words.forEach` with a one-line callback that calls `out.push(...)` with the length of each word as a string. `push` returns a number, and the `void` callback type accepts it. Print `out`.

  The check looks for `forEach` and `push` in the file, and the output of `node collect.ts` must be exactly:

  ```
  [ '1', '2', '3' ]
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/void
hints:
  - 'The callback body can be `out.push(String(w.length))` with no braces. `push` returns a number, and the `void` callback type ignores it.'
  - 'Node prints a string array as `[ ''1'', ''2'', ''3'' ]`.'
  - 'Use `String(w.length)` to convert the length to a string.'
checks:
  - name: The callback that returns a value builds the array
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
title: Show that undefined is stricter than void
goal: |
  Work in `~/lab/the-top-and-bottom/void`. Write `strict.ts` with `type RU = () => undefined` and `const f: RU = () => 42`. The compiler rejects it, because `() => undefined` requires the return value to be `undefined`, while `() => void` would accept the function.

  The check runs `tsc --noEmit strict.ts`, and its output must mention `TS2322` and `type 'undefined'`.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/void
hints:
  - 'Annotate the constant with `RU`, and return `42` from the arrow function.'
  - '`42` is a `number`, not `undefined`, so the assignment is `TS2322`.'
  - '`() => void` would accept the same function.'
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
