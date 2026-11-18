---
id: void-and-never-returns
title: void and never returns
summary: "Two return types describe a function that gives you nothing, and they mean opposite things. `void` is the type of a function that returns no useful value. It runs, finishes and hands back `undefined`, which you are meant to ignore. `never` is the type of a function that never finishes normally, because it always throws or loops forever. This lesson reads both as inferred return types and shows that a function declaration that always throws is inferred as `void`, while an arrow function that always throws is inferred as `never`. It also explains why a type with a `void` return accepts a function that does return a value."
minutes: 20
objectives:
  - "Read `void` as the return type of a function with no useful result"
  - "Read `never` as the return type of a function that never returns normally"
  - "See that a throwing function declaration infers `void`, while a throwing arrow function infers `never`"
  - "Annotate `: never` deliberately for a function that always throws or loops"
  - "Explain why a `(...) => void` type accepts a function that returns a value"
sources:
  - title: "TypeScript Handbook: void"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#void
  - title: "TypeScript Handbook: never"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
  - title: "TypeScript Handbook: Assignability of Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#assignability-of-functions
resources:
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
    kind: docs
    note: "How `never` types a branch that cannot happen, which is what exhaustiveness checks rely on. It builds on `never` as a return type, the subject of this lesson."
  - title: "MDN: undefined"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/undefined
    kind: reference
    note: "The value a `void` function returns at runtime. `void` is the type and `undefined` is the value, and the lesson keeps the two apart."
---

## void: a function that returns nothing useful

A function that does its work and returns no meaningful value has the return type `void`. The compiler infers it for a function with no `return` statement, or with only a bare `return`:

```console runnable
$ mkdir -p ~/lab/functions/voidnever

$ cd ~/lab/functions/voidnever

$ cat > vn.ts <<'EOF'
function logLine(msg: string) {
  console.log(msg)
}
function fail(msg: string): never {
  throw new Error(msg)
}
function forever(): never {
  while (true) {}
}
EOF

$ tsc --declaration --emitDeclarationOnly vn.ts

$ cat vn.d.ts
declare function logLine(msg: string): void;
declare function fail(msg: string): never;
declare function forever(): never;
```

`logLine` returns `void`. It logs a line and finishes with no value to hand back. At runtime the value is `undefined`, but the type `void` also says that the function is called for its effect, so its result should not be used. Callbacks and event handlers are often typed with a `void` return for that reason.

The other two, `fail` and `forever`, return `never`, and both are annotated `: never`. The next section shows why the annotation matters.

## never: a function that never returns

`never` is the type with no values. A function returns `never` when it can never finish normally, because it always throws or loops forever. Control never reaches the end, so there is no return value at all, not even `undefined`. `fail` throws every time, and `forever` never leaves the loop.

You might expect the compiler to infer `never` for any function that always throws. It does for an arrow function, but a function declaration is inferred as `void`:

```console runnable
$ cat > boom.ts <<'EOF'
function boom(msg: string) {
  throw new Error(msg)
}
const boomArrow = (msg: string) => {
  throw new Error(msg)
}
EOF

$ tsc --declaration --emitDeclarationOnly boom.ts

$ cat boom.d.ts
declare function boom(msg: string): void;
declare const boomArrow: (msg: string) => never;
```

`boom` always throws, yet its inferred return type is `void`. `boomArrow` has the same body, and its type is `(msg: string) => never`. The compiler infers `never` for an arrow function or function expression whose end cannot be reached, but a function declaration whose body only throws gets `void`. A declaration that never returns therefore has to be annotated, as `fail` was. This matters because a `never`-returning helper is what makes exhaustiveness checks work. You call it in the "impossible" branch of a `switch`, which the [[control-flow]] module and later [[the-top-and-bottom]] build on.

```quiz
id: vn-void-vs-never
question: "A function declaration always `throw`s and has no return-type annotation. What return type does the compiler infer?"
options:
  - text: "`void`: a throwing declaration needs `: never` written out to return `never`"
    correct: true
  - "`never`: the compiler sees that the end of the function cannot be reached"
  - "`undefined`: a function with no `return` gives back `undefined`"
  - "`any`: the compiler cannot type a function that never returns"
explain: "For a function declaration, the compiler infers `void` even when every path throws. An arrow function or function expression that always throws is inferred as `never`. To give a declaration the `never` return type, annotate it with `: never`."
```

## The void-return quirk

`void` has one deliberate oddity. A function type that returns `void` accepts a function that returns a value, and the value is ignored. This looks wrong until you see why it exists:

```console runnable
$ cat > voidret.ts <<'EOF'
const collected: number[] = []
const runEach: (n: number) => void = n => collected.push(n)
const nums = [1, 2, 3]
nums.forEach(runEach)
console.log(collected)
EOF

$ tsc --noEmit voidret.ts

$ echo "exit $?"
exit 0
```

`runEach` is typed `(n: number) => void`, but its body is `collected.push(n)`, and `push` returns a number. The assignment compiles anyway, because a `void` return type means "the caller will not use the result", so returning something is harmless. The same rule lets you write `nums.forEach(n => collected.push(n))`. `forEach` expects a callback that returns `void`, `push` returns a number, and the call still compiles. The difference between `void` and `undefined` as return types comes down to this quirk, and [[the-top-and-bottom]] covers it.

```mistakes
- **Expecting a throwing function declaration to infer `never`.** It infers `void`. Annotate `: never` when the function should never return normally.
- **Confusing `void` the type with `undefined` the value.** A `void` function returns `undefined` at runtime, but `void` as a return type also means "ignore my result", which `undefined` does not.
- **Trying to use the return value of a `void` function.** The type says not to. `const x = arr.forEach(...)` gives you `undefined`, never the array.
- **Returning a value from a function you annotated `: void`.** A function type with a `void` return accepts a function that returns a value, but a declaration annotated `: void` does not. `return 1` inside it is a `TS2322` error.
```

## Practice

```task
id: vn-void-return
title: A void function, confirmed
goal: |
  Work in `~/lab/functions/voidnever`. Write `announce.ts` with a function `announce(msg: string)` that prints `msg` twice and returns nothing. Call `announce("ping")`:

  ```
  ping
  ping
  ```

  Then emit a declaration file and confirm the compiler inferred the return type `void`.
setup: |
  mkdir -p /home/learner/lab/functions/voidnever
hints:
  - 'No `return` statement. The function calls `console.log(msg)` twice.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly announce.ts` and read `announce.d.ts`.'
  - 'The declaration should end with `: void`.'
checks:
  - name: The function prints twice
    run: cd /home/learner/lab/functions/voidnever && node announce.ts
    expect: |
      ping
      ping
  - name: The inferred return type is void
    run: cd /home/learner/lab/functions/voidnever && tsc --declaration --emitDeclarationOnly announce.ts && grep -Eq 'announce.*void' announce.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions/voidnever
  cat > announce.ts <<'EOF'
  function announce(msg: string) {
    console.log(msg)
    console.log(msg)
  }
  announce("ping")
  EOF
  node announce.ts
  tsc --declaration --emitDeclarationOnly announce.ts
  cat announce.d.ts
```

```task
id: vn-never-throws
title: A never-returning helper
goal: |
  Still in `~/lab/functions/voidnever`, write `fail.ts` with a function `fail(msg: string): never` that always throws an `Error` with `msg`. Prove it is callable by wrapping a call in `try`/`catch` that prints `caught`:

  ```
  caught
  ```

  Then emit a declaration file and confirm the annotated return type `never` is kept.
setup: |
  mkdir -p /home/learner/lab/functions/voidnever
hints:
  - 'Annotate the return type: `function fail(msg: string): never`.'
  - 'The body is `throw new Error(msg)`.'
  - 'Call `fail("boom")` inside a `try`, and print `caught` in the `catch`.'
checks:
  - name: The thrown error is caught
    run: cd /home/learner/lab/functions/voidnever && node fail.ts
    expect: caught
  - name: The declared return type is never
    run: cd /home/learner/lab/functions/voidnever && tsc --declaration --emitDeclarationOnly fail.ts && grep -Eq 'fail.*never' fail.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions/voidnever
  cat > fail.ts <<'EOF'
  function fail(msg: string): never {
    throw new Error(msg)
  }
  try {
    fail("boom")
  } catch (e) {
    console.log("caught")
  }
  EOF
  node fail.ts
  tsc --declaration --emitDeclarationOnly fail.ts
  cat fail.d.ts
```
