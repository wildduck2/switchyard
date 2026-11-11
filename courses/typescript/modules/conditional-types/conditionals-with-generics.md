---
id: conditionals-with-generics
title: "Conditionals with generics"
summary: "A conditional type earns its keep inside a generic function or helper, where the result type depends on the argument type the caller supplies. `wrap<T>(x: T): T extends unknown[] ? T : T[]` returns the array untouched when you pass an array and wraps a lone value in one otherwise — and the compiler computes which branch applies per call, so `wrap(5)` is typed `number[]` and `wrap([\"a\"])` is typed `string[]`. This lesson writes a generic with a conditional return type, reads the per-call result in a declaration file, meets the one implementation wrinkle conditional returns always have, and sees the built-in `ReturnType` as the same pattern."
minutes: 26
objectives:
  - "Write a generic function whose return type is a conditional"
  - "Read the per-call resolved return type in a declaration file"
  - "Explain why a conditional return needs an assertion in the body"
  - "Use the argument's type to drive the result type"
  - "Recognise `ReturnType` as a generic conditional"
sources:
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
resources:
  - title: "TypeScript Handbook: ReturnType"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#returntypetype
    kind: reference
    note: "`ReturnType<T>` is a generic conditional that pulls a function's return type out. It uses `infer`, the subject of [[infer-and-inference]]; here you only use it and note the shape."
  - title: "TypeScript Handbook: Type assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
    kind: docs
    note: "A function with a conditional return type almost always needs an assertion in its body, because the compiler cannot verify a value fits an unresolved conditional. This is the chapter on `as`."
---

## The result type depends on the argument

Conditionals come alive inside generics. When a function is generic over `T` and its **return type** is a conditional on `T`, each call resolves the conditional against the argument the caller actually passed. The function does one thing; its type does different things per call.

Here is `wrap`: hand it an array and it returns the array unchanged; hand it a lone value and it wraps it in a single-element array. The return type says exactly that — `T extends unknown[] ? T : T[]`:

```console runnable
$ mkdir -p ~/lab/conditional-types

$ cd ~/lab/conditional-types

$ cat > wraparr.ts <<'EOF'
function wrap<T>(x: T): T extends unknown[] ? T : T[] {
  return (Array.isArray(x) ? x : [x]) as never
}

const a = wrap(5)
const b = wrap(["a", "b"])
console.log(a)
console.log(b)
console.log(a.length + b.length)
EOF

$ node wraparr.ts
[ 5 ]
[ 'a', 'b' ]
3
```

At runtime `wrap(5)` built `[5]` and `wrap(["a", "b"])` returned the array as is, so the lengths are 1 and 2 and the sum is 3. The types kept pace: `a` is not `number | number[]` or `any`, it is exactly `number[]`, because for the argument `5` the conditional took the false branch. The value and its type stayed in lockstep, which a hand-written `any` return could never do.

## Read the per-call type in a declaration

To see what the compiler assigned each call, emit a declaration file. The `.d.ts` records the resolved return type for every `const`:

```console runnable
$ tsc --declaration --emitDeclarationOnly wraparr.ts

$ cat wraparr.d.ts
declare function wrap<T>(x: T): T extends unknown[] ? T : T[];
declare const a: number[];
declare const b: string[];
```

The function signature keeps the conditional unresolved — it is still generic. But `a` is pinned to `number[]` and `b` to `string[]`: the compiler computed `wrap(5)` through the false branch (`number` is not an array, so `T[]` = `number[]`) and `wrap(["a", "b"])` through the true branch (`string[]` is an array, so `T` = `string[]`). One signature, a precise answer per call.

```quiz
id: cg-percall
question: "With `function wrap<T>(x: T): T extends unknown[] ? T : T[]`, what is the type of `wrap(5)`?"
options:
  - text: "`number[]` — `5` is not an array, so the false branch `T[]` applies with `T = number`"
    correct: true
  - "`number` — the argument type unchanged"
  - "`number | number[]` — both branches"
  - "`any`"
explain: "The conditional is resolved per call against the argument. `5` has type `number`, which is not assignable to `unknown[]`, so the false branch `T[]` is chosen, giving `number[]`."
```

## Why the body needs an assertion

Look again at the body: `return (Array.isArray(x) ? x : [x]) as never`. The `as never` is not decoration — it is required. Inside the function, `T` is still an unknown type parameter, so the return type `T extends unknown[] ? T : T[]` is an **unresolved conditional**. The compiler cannot check that the value you are returning fits a type it has not resolved yet, so it refuses the return unless you assert. `as never` works because `never` is assignable to every type, including the unresolved conditional.

This is the standard wrinkle with conditional return types: the caller gets precise, checked types, but the implementation pays with one assertion the compiler cannot verify. Keep that assertion small and the logic right beneath it simple, because the type system is no longer watching that one spot — you are. It is a deliberate trade: move the uncertainty into one asserted line so every call site stays honest.

## ReturnType is this pattern

The built-in `ReturnType<T>` is a generic conditional you already rely on. Point it at a function type and it hands back that function's return type:

```console runnable
$ cat > apireturn.ts <<'EOF'
function makeUser(name: string) {
  return { name, id: 1 }
}
type User = ReturnType<typeof makeUser>
const bad: User = "no"
EOF

$ tsc --noEmit apireturn.ts
apireturn.ts(5,7): error TS2322: Type 'string' is not assignable to type '{ name: string; id: number; }'.
```

`ReturnType<typeof makeUser>` resolved to `{ name: string; id: number; }` — the exact object `makeUser` returns — so storing `"no"` in it is rejected. Its definition in the standard library is a single generic conditional, `T extends (...args: any) => infer R ? R : any`. The `infer R` keyword is how it captures the return type, and that is the whole subject of [[infer-and-inference]]. For now, notice the shape: a type parameter, a conditional, a result that depends on what you pass. You have been using conditional generics all along.

```mistakes
- **Expecting a conditional return to type-check without an assertion.** Inside the function `T` is unresolved, so the compiler cannot verify the return. `as never` (or a precise assertion) is required.
- **Reading `wrap(5)` as `number`.** The return type is a conditional, resolved per call. `5` takes the false branch, so the result is `number[]`, not `number`.
- **Thinking the signature resolves the conditional.** The declared function keeps the conditional generic; only each call site resolves it. The `.d.ts` shows the resolved type on the `const`, not on the function.
- **Trusting the body's asserted line like the rest of the code.** The assertion silences the checker there. Keep that line trivially correct — the types no longer guard it.
```

## Practice

```task
id: cg-conditional-return
title: A generic with a conditional return
goal: |
  Work in `~/lab/conditional-types`. Write `single.ts` with a generic function `first` that, given a value, returns the first element when passed an array and returns the value itself otherwise. Give it the signature `function first<T>(x: T): T extends unknown[] ? T[number] : T` and assert the body with `as never`.

  Call it two ways and print the results:

  ```
  console.log(first([10, 20, 30]))
  console.log(first("solo"))
  ```

  Running it must print exactly:

  ```
  10
  solo
  ```

  And `tsc --noEmit single.ts` must be clean.
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'The return type is `T extends unknown[] ? T[number] : T`.'
  - 'In the body, `return (Array.isArray(x) ? x[0] : x) as never`.'
  - 'An array argument takes the true branch; a string takes the false branch.'
checks:
  - name: The file type-checks under the conditional return
    run: cd /home/learner/lab/conditional-types && tsc --noEmit single.ts && echo clean
    expect: clean
  - name: It runs and resolves each call
    run: cd /home/learner/lab/conditional-types && node single.ts
    expect: |
      10
      solo
solution: |
  cd ~/lab/conditional-types
  cat > single.ts <<'EOF'
  function first<T>(x: T): T extends unknown[] ? T[number] : T {
    return (Array.isArray(x) ? x[0] : x) as never
  }

  console.log(first([10, 20, 30]))
  console.log(first("solo"))
  EOF
  tsc --noEmit single.ts
  node single.ts
```

```task
id: cg-returntype
title: Capture a return type
goal: |
  Still in `~/lab/conditional-types`, write `capture.ts` with a function `config()` that returns `{ host: "localhost", port: 8080 }`, a type alias `type Config = ReturnType<typeof config>`, and a line `const wrong: Config = 42` that stores the wrong type.

  Run `tsc --noEmit capture.ts` and confirm the error prints the captured object type:

  ```
  capture.ts(3,7): error TS2322: Type 'number' is not assignable to type '{ host: string; port: number; }'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - '`ReturnType<typeof config>` reads the object `config` returns.'
  - 'The literal `{ host: "localhost", port: 8080 }` widens to `{ host: string; port: number }`.'
  - 'Storing `42` forces the compiler to print the captured type.'
checks:
  - name: ReturnType captures the function's object type
    run: 'cd /home/learner/lab/conditional-types && tsc --noEmit capture.ts 2>&1 | grep -q ''{ host: string; port: number; }'' && echo ok'
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > capture.ts <<'EOF'
  function config() {
    return { host: "localhost", port: 8080 }
  }
  type Config = ReturnType<typeof config>
  const wrong: Config = 42
  EOF
  tsc --noEmit capture.ts
```
