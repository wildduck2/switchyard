---
id: void-and-never-returns
title: void and never returns
summary: "Two return types describe a function that gives you nothing, and they mean opposite things. `void` is the type of a function that returns no *useful* value — it runs, finishes, and hands back `undefined`, which you are meant to ignore. `never` is the type of a function that never finishes normally at all, because it always throws or loops forever. This lesson reads both as inferred return types, shows the surprise that an unannotated throwing function is `void` and not `never`, and explains the deliberate quirk that a `void`-returning type accepts a function that does return a value."
minutes: 20
objectives:
  - "Read `void` as the return type of a function with no useful result"
  - "Read `never` as the return type of a function that never returns normally"
  - "See that an unannotated throwing function infers `void`, not `never`"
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
    note: "Where `never` earns its keep — as the type of a branch that cannot happen, used for exhaustiveness checks. The payoff for understanding `never` as a return type first."
  - title: "MDN: undefined"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/undefined
    kind: reference
    note: "The value a `void` function actually returns at runtime. `void` is the type; `undefined` is the value — the lesson keeps them apart."
---

## void: a function that returns nothing useful

A function that does its work and returns no meaningful value has the return type `void`. The compiler infers it for any function with no `return`, or a bare `return`:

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

`logLine` returns `void`: it logs and finishes with no value to hand back. At runtime the value is `undefined`, but the *type* `void` carries an extra message — "this function is called for its effect, not its result; do not use what it returns." You annotate callbacks and event handlers `void` constantly.

The other two, `fail` and `forever`, return `never` — but notice they are annotated `: never` explicitly. That matters, as the next section shows.

## never: a function that never returns

`never` is the type with no values. A function returns `never` when it can never finish normally — it always throws, or it loops forever — so there is no return value, not even `undefined`, because control never reaches the end. `fail` throws every time; `forever` never leaves the loop.

Here is the surprise. You might expect the compiler to infer `never` for a function that clearly always throws. It does not — it infers `void`:

```console runnable
$ cat > boom.ts <<'EOF'
function boom(msg: string) {
  throw new Error(msg)
}
EOF

$ tsc --declaration --emitDeclarationOnly boom.ts

$ cat boom.d.ts
declare function boom(msg: string): void;
```

`boom` always throws, yet its inferred return type is `void`, not `never`. The compiler only infers `never` in narrower circumstances; to get a `never` return you annotate it yourself, as `fail` did. This is worth knowing because a `never`-returning helper is what makes exhaustiveness checks work — a function you call in the "impossible" branch of a `switch`, which the module [[control-flow]] and later [[the-top-and-bottom]] build on. If you want that helper to be `never`, write `: never`.

```quiz
id: vn-void-vs-never
question: "A function always `throw`s and has no return-type annotation. What return type does the compiler infer?"
options:
  - text: "`void` — an unannotated throwing function is inferred as `void`; you must write `: never` to get `never`"
    correct: true
  - "`never`, automatically"
  - "`undefined`"
  - "`any`"
explain: "The compiler does not infer `never` for an ordinary throwing function — it infers `void`. To declare a function that never returns normally, annotate its return type `: never` explicitly."
```

## The void-return quirk

`void` has one deliberate oddity. A function *type* that returns `void` will accept a function that actually returns a value — the value is simply ignored. This looks wrong until you see why it exists:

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

`runEach` is typed `(n: number) => void`, but its body is `collected.push(n)`, and `push` returns a number. The assignment compiles anyway, because a `void` return type means "the caller will not use the result" — so returning *something* is harmless. This is exactly what lets you pass `arr.push` as a `forEach` callback: `forEach` wants a `(value) => void`, and `push` returns a number, and it all just works. The contrast between `void` and `undefined` as return types — this quirk is the heart of it — gets its own treatment in [[the-top-and-bottom]].

```mistakes
- **Expecting a throwing function to infer `never`.** It infers `void`. Annotate `: never` when you want the never-returning contract.
- **Confusing `void` the type with `undefined` the value.** A `void` function returns `undefined` at runtime, but `void` as a return type also means "ignore my result," which `undefined` does not.
- **Trying to use the return value of a `void` function.** The type says not to. `const x = arr.forEach(...)` gives you `undefined`, never the array.
- **Returning a value from a function you annotated `: void`.** It is allowed for a function *type*, but for a direct annotation on a declaration the compiler will complain if you `return` an actual expression — keep `void` functions free of a value `return`.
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
  - 'No `return` statement — the function just calls `console.log(msg)` twice.'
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
  - 'The body is just `throw new Error(msg)`.'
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
