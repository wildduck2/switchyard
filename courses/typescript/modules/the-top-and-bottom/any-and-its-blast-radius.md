---
id: any-and-its-blast-radius
title: "any and its blast radius"
summary: "The `any` type is an escape hatch that turns the checker off for a value: every operation is allowed, and `any` is assignable both to and from every other type, so a single `any` leaks through assignments and spreads to everything you derive from it. This lesson watches `any` compile code that crashes at runtime, traces how one `any` field poisons every value read from it, meets the implicit `any` that `TS7006` catches, and lays out how to contain the escape hatch when you are forced to open it."
minutes: 24
objectives:
  - "Explain that `any` disables type-checking for a value and allows every operation"
  - "See `any` compile code that crashes at runtime"
  - "Trace how `any` spreads to every value derived from it"
  - "Recognize the implicit `any` the compiler reports as `TS7006`"
  - "Contain `any` by typing boundaries and reaching for `unknown` instead"
sources:
  - title: "TypeScript Handbook: any"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
  - title: "TypeScript Handbook: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
  - title: "MDN: TypeError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/TypeError
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The chapter that introduces the basic types; `any` is the deliberate opt-out from all of it, and seeing it in context shows what the escape hatch gives up."
  - title: "tsconfig reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
    kind: reference
    note: "The umbrella flag that turns on `noImplicitAny` along with the rest; leaving `strict` on is most of what keeps an accidental `any` from slipping in by omission."
---

## The checker, switched off

`any` is the type that means *stop checking this*. A value typed `any` accepts every operation the language has — call it, index it, read any property, pass it anywhere — and the compiler raises no objection to any of it. It is the one type that is both a supertype and a subtype of every other type at once, which is exactly what lets it slip through any annotation. That makes it the deliberate escape hatch for code the type system cannot describe, and also the single biggest hole you can open in a program's safety.

Watch it wave through a plain mistake. The value is a string; the code calls a method a string does not have:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/any

$ cd ~/lab/the-top-and-bottom/any

$ cat > blast.ts <<'EOF'
const value: any = "duck"
value.quack()
EOF

$ tsc --noEmit blast.ts

$ echo "exit $?"
exit 0
```

`tsc` is silent and exits `0`. Because `value` is `any`, `value.quack()` is allowed — the compiler assumes you know something it does not. You do not: run it and the method is missing.

```console runnable
$ node blast.ts
```
```text
TypeError: value.quack is not a function
```

This is the whole danger of `any` in one line. The error TypeScript exists to catch — calling something that is not there — sailed past the compiler and became a runtime crash. Under a real type, `"duck".quack()` is `TS2339` at compile time and never ships.

## The blast radius

If `any` only affected the value you put it on, it would be merely risky. The reason it earns the name *blast radius* is that it spreads: read a property of an `any`, call a method on it, index into it, and the result is `any` too. One `any` quietly re-types everything downstream of it. Emit a declaration file and read what the compiler inferred:

```console runnable
$ cat > spread.ts <<'EOF'
export const config: any = { port: "3000" }
export const port = config.port
export const label = port.toUpperCase()
export const first = port.nested.deeply.value
EOF

$ tsc --declaration --emitDeclarationOnly spread.ts

$ cat spread.d.ts
export declare const config: any;
export declare const port: any;
export declare const label: any;
export declare const first: any;
```

Only `config` was annotated `any`. Yet `port` (a property of it), `label` (a method call on that), and `first` (a chain of properties that may not exist) are *all* `any`. Each step off an `any` produces another `any`, so checking is off not just for `config` but for the whole tree of values grown from it. A single `any` at the top of a module can silently disable the compiler across hundreds of lines that look perfectly typed.

```quiz
id: any-spreads
question: "`const config: any = {...}`. What type does `config.port` have?"
options:
  - text: "`any` — reading a property of an `any` yields another `any`, so checking stays off"
    correct: true
  - "`unknown` — property access narrows to the safe top type"
  - "`string` — the compiler infers it from the value"
  - "A compile error — you cannot read a property of `any`"
explain: "Every operation on an `any` — property access, a method call, indexing — produces `any`. That is why one `any` spreads to every value derived from it, disabling checking far beyond the original annotation."
```

## any assigns in every direction

The leak also runs through assignments, and this is what makes `any` *unsound* rather than merely loose. A value typed `any` can be handed to a variable of any concrete type with no cast and no error, because `any` is assignable to everything:

```console runnable
$ cat > leak.ts <<'EOF'
const raw: any = "duck"
const n: number = raw
console.log(n.toFixed(2))
EOF

$ tsc --noEmit leak.ts

$ echo "exit $?"
exit 0
```

The compiler accepts `const n: number = raw` though `raw` holds a string, because `any` flows into `number` unchallenged. From that point the compiler fully believes `n` is a `number` and lets you call `n.toFixed(2)`. The belief is false:

```console runnable
$ node leak.ts
```
```text
TypeError: n.toFixed is not a function
```

This is the key difference from the safe top type you meet next. The module [[values-and-primitive-types]] showed assignment usually guards against exactly this kind of mismatch; `any` is the type that switches that guard off in both directions.

## The implicit any

You do not have to type the word `any` to get one. When the compiler cannot infer a type and you did not write one, it would fall back to `any` — and under `strict` (on by default here) it refuses to do that silently. A parameter with no annotation is the usual source:

```console runnable
$ cat > implicit.ts <<'EOF'
function greet(name) {
  return "hi " + name
}
console.log(greet("duck"))
EOF

$ tsc --noEmit implicit.ts
implicit.ts(1,16): error TS7006: Parameter 'name' implicitly has an 'any' type.
```

`TS7006` is the compiler telling you a hidden `any` was about to appear and it would rather you decide. The fix is to annotate — `name: string` — and the error is gone. This is the `noImplicitAny` rule, and it is the reason an accidental `any` becomes a visible error instead of an invisible hole. Leaving it on is most of what keeps `any` from creeping in by omission.

```quiz
id: any-ts7006
question: "A function parameter is written with no type annotation, under the default strict settings. What happens?"
options:
  - text: "`TS7006` — the parameter would implicitly be `any`, and `noImplicitAny` makes that an error"
    correct: true
  - "It is inferred as `unknown`"
  - "It compiles silently as `any`"
  - "`TS2345` — argument type mismatch"
explain: "An un-annotated parameter cannot be inferred, so it would fall back to `any`. The `noImplicitAny` rule (part of `strict`) turns that silent fallback into the `TS7006` error, forcing you to annotate."
```

## Containing the escape hatch

Sometimes you genuinely need `any` — a half-typed library, a migration in progress, a value whose shape truly is not known until runtime. The goal then is not to ban it but to *contain* it, so the blast radius stays small:

- **Keep it at the boundary.** Take the `any` in at the edge, validate or narrow it immediately, and let only well-typed values past that point. An `any` that lives for one line hurts far less than one stored in a field.
- **Prefer `unknown` when you only need "any value".** If the point is "this could be anything," `unknown` says so without turning off checking — it is the subject of the next lesson, and it is the right default wherever you reach for `any` out of habit.
- **Leave `noImplicitAny` on.** It is the tripwire that catches the `any` you did not mean to write.
- **Grep for it.** `any` in a diff is worth a second look the way a `// @ts-ignore` is; most of them have a real type waiting to be written.

```mistakes
- **Reaching for `any` to silence an error.** It does not fix the mismatch, it hides it — and the bug resurfaces at runtime, often far from the annotation. Find the real type.
- **Forgetting that `any` spreads.** One `any` field re-types every value read from it as `any`. The hole is almost always bigger than the one annotation suggests.
- **Using `any` when you mean "any value".** That is `unknown`. `any` disables checking; `unknown` keeps it and makes you narrow first.
- **Turning off `noImplicitAny` to quiet `TS7006`.** That re-hides every accidental `any` in the codebase. Annotate the one parameter instead.
```

## Practice

```task
id: any-watch-it-crash
title: Watch any compile a crash
goal: |
  Work in `~/lab/the-top-and-bottom/any`. Write `crash.ts` that declares a value typed `any` holding the number `42`, then calls the string method `.toUpperCase()` on it and logs the result. Confirm it **compiles** cleanly with `tsc --noEmit crash.ts` — proof the `any` let a bad call through.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/any
hints:
  - 'Start from `const v: any = 42`.'
  - 'Call `v.toUpperCase()` — a string method that a number does not have.'
  - 'A clean `tsc --noEmit` prints nothing; add `&& echo clean` to see it passed.'
checks:
  - name: The bad call compiles cleanly because the value is any
    run: cd /home/learner/lab/the-top-and-bottom/any && tsc --noEmit crash.ts && echo clean
    expect: clean
  - name: The value is typed any and calls a string method on a number
    run: cd /home/learner/lab/the-top-and-bottom/any && grep -qE ':[[:space:]]*any' crash.ts && grep -q 'toUpperCase' crash.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/any
  cat > crash.ts <<'EOF'
  const v: any = 42
  console.log(v.toUpperCase())
  EOF
  tsc --noEmit crash.ts && echo clean
```

```task
id: any-ts7006-fix
title: Make the implicit any visible, then fix it
goal: |
  Still in `~/lab/the-top-and-bottom/any`, write `sum.ts` with a function `double(n)` that returns `n * 2`, with NO annotation on `n`. Confirm the compiler reports `TS7006`. Then add the annotation `n: number` and confirm it compiles clean.

  First capture the error, then the clean compile.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/any
hints:
  - 'With no annotation, `tsc --noEmit sum.ts` reports `TS7006` on the parameter.'
  - 'Fix it by writing `function double(n: number)`.'
  - 'The check below expects the fixed, annotated version to compile clean.'
checks:
  - name: The fixed file annotates the parameter and compiles clean
    run: cd /home/learner/lab/the-top-and-bottom/any && tsc --noEmit sum.ts && grep -qE 'n[[:space:]]*:[[:space:]]*number' sum.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/any
  cat > sum.ts <<'EOF'
  function double(n) {
    return n * 2
  }
  EOF
  tsc --noEmit sum.ts
  cat > sum.ts <<'EOF'
  function double(n: number) {
    return n * 2
  }
  EOF
  tsc --noEmit sum.ts && echo ok
```
