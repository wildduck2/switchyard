---
id: assertion-functions
title: "Assertion functions"
summary: "An assertion function has an `asserts` return signature. It throws when its condition is false, and for every line after the call the compiler treats the condition as proven. This lesson writes the two forms, `asserts cond`, which narrows on a condition you pass, and `asserts x is T`, which narrows one value to a type. It shows how they differ from a type guard, which you branch on, while an assertion sits in the straight line of code. It also covers the `TS2775` rule that an assertion function must be called through a name with an explicit type annotation."
minutes: 25
objectives:
  - "Write an assertion function with an `asserts cond` signature"
  - "Write an `asserts x is T` signature that narrows a value to a type"
  - "Explain how an assertion differs from a type guard in how you use it"
  - "Know that an assertion throws at runtime when its condition is false"
  - "Satisfy the rule that an assertion function needs an explicitly typed name"
sources:
  - title: "TypeScript 3.7 release notes: Assertion functions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#assertion-functions
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "MDN: throw statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
resources:
  - title: "TypeScript 3.7 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html
    kind: reference
    note: "The release that added `asserts`, alongside optional chaining and nullish coalescing. The assertion-functions section has the exact rules this lesson follows."
  - title: "MDN: Error"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
    kind: reference
    note: "What an assertion throws when its condition fails. Throwing a real `Error` gives callers a message and a stack trace, and a later module on errors covers this in depth."
---

## Narrowing without a branch

A type guard returns a boolean, and you narrow by branching on it, as in `if (isString(v)) { ... }`. An *assertion function* narrows a different way. It throws when the condition is false, so any code that runs after the call can assume the condition held. There is no branch, and the narrowing applies to the code below the call.

You mark it with an `asserts` return signature. The simplest form is `asserts cond`, which says "if this function returns at all, the argument named `cond` was truthy":

```console runnable
$ mkdir -p ~/lab/type-guards-and-assertions/assertion-functions

$ cd ~/lab/type-guards-and-assertions/assertion-functions

$ cat > cond.ts <<'EOF'
function assert(cond: unknown, msg: string): asserts cond {
  if (!cond) throw new Error(msg)
}
function parsePort(s: string): number {
  const n = Number(s)
  assert(!Number.isNaN(n), "not a number")
  return n
}
console.log(parsePort("8080"))
EOF

$ node cond.ts
8080
```

After `assert(!Number.isNaN(n), ...)`, the compiler knows the condition was true, because if it had been false, `assert` would have thrown and `return n` would never run. This is the everyday `assert` from other languages with a type-level effect added. Here the condition does not change the type of `n`, but when it is a type test such as `typeof v === "string"`, the lines below the call see `v` narrowed. The last example in this lesson does that.

## Asserting a value into a type

The `asserts cond` form narrows whatever the condition implies. For the common case of proving that a value has a type, there is a more direct form, `asserts x is T`. It reads like a guard's predicate, but instead of returning a boolean it throws, and after the call the value is a `T`:

```console runnable
$ cat > isstr.ts <<'EOF'
function assertIsString(x: unknown): asserts x is string {
  if (typeof x !== "string") throw new Error("not a string")
}
const v: unknown = "duck"
assertIsString(v)
console.log(v.toUpperCase())
EOF

$ tsc --noEmit isstr.ts

$ node isstr.ts
DUCK
```

There is no `if`. The call `assertIsString(v)` is a statement, and every line after it treats `v` as a `string`, so `v.toUpperCase()` type-checks. With a guard you would need `if (isString(v)) { ... }` and an `else` for the other case. The assertion folds that into one line that either continues or throws.

```quiz
id: af-vs-guard
question: "How does an assertion function differ from a type guard in how you use it?"
options:
  - text: "A guard returns a boolean you branch on, while an assertion throws on failure, so the code after the call is narrowed with no branch"
    correct: true
  - "A guard narrows and an assertion does not, because an assertion only throws"
  - "An assertion works only on `unknown` values, because narrowing must start from no type"
  - "They are the same thing, because both return `x is T`"
explain: "A guard's `x is T` return value feeds an `if`. An assertion's `asserts x is T` signature narrows the code after the call, because reaching that code means the function did not throw."
```

## It throws at runtime

The narrowing is backed by a runtime throw. When the condition fails, the function throws, so the code after the call never runs. That is why the compiler can assume the code below is safe:

```console runnable
$ cat > throw.ts <<'EOF'
function assertIsString(x: unknown): asserts x is string {
  if (typeof x !== "string") throw new Error("not a string")
}
const v: unknown = 42
assertIsString(v)
console.log("unreachable")
EOF

$ node throw.ts
```
```text
Error: not a string
```

`42` is not a string, so `assertIsString` throws and `"unreachable"` never prints. An assertion either proves the type or stops the code that follows it. As with a guard, the compiler does not check that the body matches the `asserts` claim. If you forget the `throw`, the signature still narrows, and every caller is misled. Keep the body a plain check and throw.

## The explicit-type rule

Assertion functions have one surprising restriction. The compiler honours an `asserts` signature only when the function is called through a name that has an explicit type annotation. Write the assertion as an arrow stored in a `const` with no annotation, and the call fails:

```console runnable
$ cat > annot.ts <<'EOF'
const assert = (cond: unknown): asserts cond => {
  if (!cond) throw new Error()
}
const v: unknown = "x"
assert(typeof v === "string")
console.log(v.length)
EOF

$ tsc --noEmit --strict annot.ts
annot.ts(5,1): error TS2775: Assertions require every name in the call target to be declared with an explicit type annotation.
annot.ts(6,13): error TS18046: 'v' is of type 'unknown'.
```

The compiler reports `TS2775` at the call, then `TS18046` because the narrowing never took effect. It needs the type of the asserting name written out where it can see it. A `function` declaration satisfies this on its own, which is why `function assert(...)` and the other examples above worked. If you prefer an arrow, give the variable an explicit type:

```console runnable
$ cat > fix.ts <<'EOF'
type Assert = (cond: unknown, msg: string) => asserts cond
const assert: Assert = (cond, msg) => {
  if (!cond) throw new Error(msg)
}
const v: unknown = "hi"
assert(typeof v === "string", "must be a string")
console.log(v.length)
EOF

$ tsc --noEmit --strict fix.ts

$ echo "exit $?"
exit 0
```

The named type `Assert` carries the `asserts cond` signature, the `const` is annotated with it, and the assertion narrows again. The same rule applies when you alias a function. Write `const check = assertIsString`, call `check(...)`, and you get `TS2775` too, because `check` has no explicit annotation. The simplest habit is to declare assertion functions with the `function` keyword and call them by their own name.

```quiz
id: af-ts2775
question: "Why does `const assert = (cond: unknown): asserts cond => {...}` fail with TS2775 at the call site?"
options:
  - text: "Because an assertion works only through a name with an explicit type annotation, and the arrow's `const` has none"
    correct: true
  - "Because arrow functions cannot throw"
  - "Because `asserts` is not allowed under `strict`"
  - "Because the parameter must be named `x`"
explain: "The compiler requires the call target to have an explicitly annotated type. A `function` declaration provides it and an unannotated `const` arrow does not, so annotate the variable with a named signature type or use a function declaration."
```

```mistakes
- **Forgetting the `throw`.** An `asserts` body that checks but never throws still narrows for the compiler, and then nothing stops bad data. The body must throw on failure.
- **Assigning an assertion to an unannotated `const` or alias.** That trips `TS2775`. Use a `function` declaration, or annotate the variable with a named signature type.
- **Expecting a return value.** An assertion narrows by side effect and does not return the value. Use the original variable after the call, which is now narrowed.
- **Using an assertion where a branch is wanted.** If a failure should be handled rather than fatal, use a guard with `if` and `else`. An assertion is for a condition that must hold, or the code stops.
```

## Practice

```task
id: af-assert-string
title: Assert a value into a type
goal: |
  Work in `~/lab/type-guards-and-assertions/assertion-functions`. Write `assertstr.ts` with an assertion function `assertIsString(x: unknown): asserts x is string` that throws when `x` is not a string. Declare `const raw: unknown = "duck"`, call the assertion, then print `raw.toUpperCase()` on the line after the call, with no `if` branch.

  The output must be exactly:

  ```
  DUCK
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/assertion-functions
hints:
  - 'The return signature is `asserts x is string`, declared with the `function` keyword.'
  - 'Throw a `new Error(...)` when `typeof x !== "string"`.'
  - 'After the call, `raw` is a `string`, so `raw.toUpperCase()` type-checks with no branch.'
checks:
  - name: The assertion narrows and the value prints uppercased
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-functions && node assertstr.ts
    expect: DUCK
  - name: It uses an asserts signature
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-functions && grep -q 'asserts x is string' assertstr.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/assertion-functions
  cat > assertstr.ts <<'EOF'
  function assertIsString(x: unknown): asserts x is string {
    if (typeof x !== "string") throw new Error("not a string")
  }
  const raw: unknown = "duck"
  assertIsString(raw)
  console.log(raw.toUpperCase())
  EOF
  node assertstr.ts
```

```task
id: af-assert-cond
title: A general assert that narrows a condition
goal: |
  Still in `~/lab/type-guards-and-assertions/assertion-functions`, write `port.ts` with a general `assert(cond: unknown, msg: string): asserts cond` that throws `msg` when `cond` is falsy. Use it inside a `parsePort(s: string): number` that computes `Number(s)` and asserts the result is not `NaN` before returning it. Call `parsePort("8080")` and print the result.

  The output must be exactly:

  ```
  8080
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/assertion-functions
hints:
  - 'The signature is `asserts cond`, and the body throws when `!cond`.'
  - 'Guard with `assert(!Number.isNaN(n), "not a number")`.'
  - 'Because the assertion would throw on `NaN`, `return n` is reached only for a real number.'
checks:
  - name: A valid port passes the assertion
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-functions && node port.ts
    expect: "8080"
  - name: It uses an asserts cond signature
    run: cd /home/learner/lab/type-guards-and-assertions/assertion-functions && grep -q 'asserts cond' port.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/assertion-functions
  cat > port.ts <<'EOF'
  function assert(cond: unknown, msg: string): asserts cond {
    if (!cond) throw new Error(msg)
  }
  function parsePort(s: string): number {
    const n = Number(s)
    assert(!Number.isNaN(n), "not a number")
    return n
  }
  console.log(parsePort("8080"))
  EOF
  node port.ts
```
