---
id: conditionals-with-generics
title: "Conditionals with generics"
summary: "A conditional type is most useful in a generic function or helper, where the result type depends on the argument type the caller passes. `wrap<T>(x: T): T extends unknown[] ? T : T[]` returns an array unchanged and wraps any other value in an array. The compiler works out which branch applies at each call, so `wrap(5)` is typed `number[]` and `wrap([\"a\"])` is typed `string[]`. This lesson writes a generic with a conditional return type, reads the result of each call in a declaration file, covers the assertion that a conditional return type needs in the body and shows that the built-in `ReturnType` follows the same pattern."
minutes: 26
objectives:
  - "Write a generic function whose return type is a conditional"
  - "Read the return type resolved at each call in a declaration file"
  - "Explain why a conditional return needs an assertion in the body"
  - "Use the argument's type to drive the result type"
  - "Recognize `ReturnType` as a generic conditional"
sources:
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
resources:
  - title: "TypeScript Handbook: ReturnType"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#returntypetype
    kind: reference
    note: "`ReturnType<T>` is a generic conditional that extracts a function's return type. It uses `infer`, which [[infer-and-inference]] covers. Here you only use it and look at its shape."
  - title: "TypeScript Handbook: Type assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
    kind: docs
    note: "A function with a conditional return type almost always needs an assertion in its body, because the compiler cannot check that a value fits an unresolved conditional. This section covers `as`."
---

## The result type depends on the argument

Conditionals are most useful inside generics. When a function is generic over `T` and its return type is a conditional on `T`, each call resolves the conditional against the argument the caller passed. The function body is the same for every call, but its return type can differ from one call to the next.

Here is `wrap`. Pass it an array and it returns the array unchanged, and pass it any other value and it wraps the value in a one-element array. The return type `T extends unknown[] ? T : T[]` says the same:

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

At runtime `wrap(5)` built `[5]` and `wrap(["a", "b"])` returned the array as it was, so the lengths are 1 and 2 and the sum is 3. The types match the values. `a` is `number[]`, not `number | number[]` or `any`, because for the argument `5` the conditional took the false branch. An `any` return type would lose that information.

## Read the per-call type in a declaration

To see the type the compiler gave each call, emit a declaration file. The `.d.ts` records the resolved type of every `const`:

```console runnable
$ tsc --declaration --emitDeclarationOnly wraparr.ts

$ cat wraparr.d.ts
declare function wrap<T>(x: T): T extends unknown[] ? T : T[];
declare const a: number[];
declare const b: string[];
```

The function signature keeps the conditional unresolved, because the function is still generic. But `a` is `number[]` and `b` is `string[]`. The compiler resolved `wrap(5)` through the false branch, because `number` is not an array, so the type is `T[]`, which is `number[]`. It resolved `wrap(["a", "b"])` through the true branch, because `string[]` is an array, so the type is `T`, which is `string[]`. The one signature gives a precise type at each call.

```quiz
id: cg-percall
question: "With `function wrap<T>(x: T): T extends unknown[] ? T : T[]`, what is the type of `wrap(5)`?"
options:
  - text: "`number[]`, since `5` is not an array and the false branch `T[]` applies with `T = number`"
    correct: true
  - "`number`, the argument type unchanged"
  - "`number | number[]`, a union of both branches"
  - "`any`, because the conditional cannot be resolved"
explain: "The conditional is resolved at each call against the argument. `5` has type `number`, which is not assignable to `unknown[]`, so the false branch `T[]` is chosen, giving `number[]`."
```

## Why the body needs an assertion

Look again at the body: `return (Array.isArray(x) ? x : [x]) as never`. The `as never` is required. Remove it and compile:

```console runnable
$ cat > noassert.ts <<'EOF'
function wrap<T>(x: T): T extends unknown[] ? T : T[] {
  return Array.isArray(x) ? x : [x]
}
EOF

$ tsc --noEmit noassert.ts
noassert.ts(2,29): error TS2322: Type 'T & any[]' is not assignable to type 'T extends unknown[] ? T : T[]'.
noassert.ts(2,33): error TS2322: Type 'T[]' is not assignable to type 'T extends unknown[] ? T : T[]'.
```

Both branches of the ternary are rejected. In the true branch, `Array.isArray(x)` has narrowed `x` to `T & any[]`, and in the false branch, `[x]` is a `T[]`. Inside the function, `T` is still an unknown type parameter, so the return type `T extends unknown[] ? T : T[]` is an *unresolved conditional*. The compiler cannot check that a value fits a type it has not resolved, so it rejects both. `as never` works because `never` is assignable to every type, including an unresolved conditional.

Every function with a conditional return type has this cost. Callers get precise, checked types, and the implementation needs an assertion that the compiler cannot verify. Keep the asserted expression small and simple. The compiler no longer checks it, so you have to. The trade is deliberate: one unchecked line in the body buys a precise type at every call site.

## ReturnType follows the same pattern

The built-in `ReturnType<T>` is a generic conditional type. Give it a function type and it gives back that function's return type:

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

`ReturnType<typeof makeUser>` resolved to `{ name: string; id: number; }`, the type of the object `makeUser` returns, so storing `"no"` in it is rejected. In the standard library, `ReturnType` is a single generic conditional, `T extends (...args: any) => infer R ? R : any`. The `infer R` captures the return type, and [[infer-and-inference]] covers `infer`. For now, look at the shape: a type parameter, a conditional and a result that depends on what you pass.

```mistakes
- **Expecting a conditional return to type-check without an assertion.** Inside the function `T` is unresolved, so the compiler cannot verify the return. An assertion such as `as never` is required.
- **Reading `wrap(5)` as `number`.** The return type is a conditional, resolved at each call. `5` takes the false branch, so the result is `number[]`, not `number`.
- **Thinking the signature resolves the conditional.** The declared function keeps the conditional generic, and only each call resolves it. The `.d.ts` shows the resolved type on the `const`, not on the function.
- **Trusting the asserted line like the rest of the code.** The assertion turns off the check on that line. Keep the line simple enough to verify by reading it, because the types no longer guard it.
```

## Practice

```task
id: cg-conditional-return
title: A generic with a conditional return
goal: |
  Work in `~/lab/conditional-types`. Write `single.ts` with a generic function `first` that returns the first element when it is passed an array and returns the value itself otherwise. Give it the signature `function first<T>(x: T): T extends unknown[] ? T[number] : T`, and end the returned expression with `as never`.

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

  `tsc --noEmit single.ts` must also be clean.
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'The return type is `T extends unknown[] ? T[number] : T`.'
  - 'In the body, `return (Array.isArray(x) ? x[0] : x) as never`.'
  - 'An array argument takes the true branch, and a string takes the false branch.'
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
  Still in `~/lab/conditional-types`, write `capture.ts` with a function `config()` that returns `{ host: "localhost", port: 8080 }`, a type alias `type Config = ReturnType<typeof config>` and a line `const wrong: Config = 42` that stores a value of the wrong type.

  Run `tsc --noEmit capture.ts` and confirm that the error prints the captured object type:

  ```
  capture.ts(5,7): error TS2322: Type 'number' is not assignable to type '{ host: string; port: number; }'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - '`ReturnType<typeof config>` reads the type of the object that `config` returns.'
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
