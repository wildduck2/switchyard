---
id: closures-in-typescript
title: "Closures in TypeScript"
summary: "Everything about closures is runtime behavior, but TypeScript types it precisely — a factory that returns a function has a *function type* as its return type, and the compiler tracks the captured state's type through the closure. This lesson annotates a factory's returned function explicitly, reads the function type the compiler infers for one left unannotated by emitting a declaration file, and writes a generic factory whose type parameter flows into the captured variable so a wrong assignment is caught as `TS2345` — closures with the type safety the rest of the course has trained you to expect."
minutes: 25
objectives:
  - "Annotate a factory's return type as a function type"
  - "Read the function type the compiler infers for a returned closure"
  - "Write a generic factory that captures typed state"
  - "See a wrong assignment to captured state caught as `TS2345`"
  - "Emit a declaration file to inspect a closure's inferred signature"
sources:
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "TypeScript Handbook: Everyday Types — Function types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#functions
resources:
  - title: "MDN: Arrow function expressions"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/Arrow_functions
    kind: reference
    note: "The arrow syntax these factories return. The reference covers the concise body and implicit return used throughout this lesson."
  - title: "TypeScript Handbook: Type inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: docs
    note: "How the compiler works out the function type of a returned closure without an annotation — the inference this lesson reads back out of a declaration file."
---

## A factory's return type is a function type

A factory returns a function, so its return type is a **function type** — written `(params) => ReturnType`. You can state it explicitly, and the returned arrow is then checked against it:

```console runnable
$ mkdir -p ~/lab/closures-and-scope/typed

$ cd ~/lab/closures-and-scope/typed

$ cat > typed-adder.ts <<'EOF'
function makeAdder(base: number): (n: number) => number {
  return (n) => base + n
}
const add5 = makeAdder(5)
console.log(add5(10))
EOF

$ node typed-adder.ts
15
```

The return type `(n: number) => number` says `makeAdder` hands back a function that takes a `number` and returns a `number`. Inside, the returned arrow `(n) => base + n` needs no annotation on `n` — the compiler reads it from the declared return type (contextual typing). `add5` is that returned function, `add5(10)` is `5 + 10`, and the program prints `15`. The captured `base` is typed `number` because the parameter was.

## The compiler infers the function type

You do not have to write the return type; the compiler infers it from what you return. To *see* what it inferred, emit a declaration file — the `.d.ts` shows the computed types with nothing hidden:

```console runnable
$ cat > infer-factory.ts <<'EOF'
function makeCounter(start: number) {
  let count = start
  return () => {
    count += 1
    return count
  }
}
const next = makeCounter(0)
EOF

$ tsc --declaration --emitDeclarationOnly infer-factory.ts

$ cat infer-factory.d.ts
declare function makeCounter(start: number): () => number;
declare const next: () => number;
```

There was no return-type annotation, yet the declaration reads `makeCounter(start: number): () => number`. The compiler saw the returned arrow produce a `number` and inferred the function type `() => number` for it, then gave `next` that same type. Captured state is tracked too: `count` is a `number` because `start` is, so the closure can only ever return a `number`. Inference means you get the precise function type for free, and the declaration file is how you read it when you want to be sure.

```quiz
id: ct-return-type
question: "What is the return type of `function makeAdder(base: number)` that returns `(n) => base + n`?"
options:
  - text: "`(n: number) => number` — a function type, since the factory returns a function"
    correct: true
  - "`number` — the type of `base`"
  - "`void` — factories do not return a value type"
  - "`any` — the returned function is untyped"
explain: "A factory returns a function, so its return type is a function type. The compiler infers `(n: number) => number`: it takes a `number` and returns a `number`, with the captured `base` typed `number` as well."
```

## A generic factory captures typed state

When the captured state's type should vary with the caller, make the factory **generic**. The type parameter flows into the captured variable and out through the returned functions, so everything stays consistent:

```console runnable
$ cat > box.ts <<'EOF'
function makeBox<T>(initial: T) {
  let value = initial
  return {
    get: (): T => value,
    set: (next: T) => {
      value = next
    },
  }
}
const box = makeBox(1)
box.set(2)
console.log(box.get())
EOF

$ node box.ts
2
```

`makeBox(1)` infers `T` as `number` from the argument, so `value` is a `number`, `get` returns a `number`, and `set` accepts a `number`. Start at `1`, set `2`, read `2`. The closure keeps `value` private exactly as before; the generic only adds that the compiler now knows its type.

Because `set` is typed `(next: T) => void`, a wrong assignment is a compile error — the captured state cannot be corrupted:

```console runnable
$ cat > box-wrong.ts <<'EOF'
function makeBox<T>(initial: T) {
  let value = initial
  return {
    get: (): T => value,
    set: (next: T) => {
      value = next
    },
  }
}
const box = makeBox(1)
box.set("two")
EOF

$ tsc --noEmit box-wrong.ts
box-wrong.ts(11,9): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

`makeBox(1)` fixed `T` to `number`, so `box.set("two")` is `TS2345` — a `string` where a `number` is required. The generic turned the closure's private state into something the type system protects: the only values that can ever reach `value` are `number`s. This is the payoff of typing closures — the pattern from [[generics]] applied to captured state.

```quiz
id: ct-generic
question: "`makeBox(1)` returns an object with `set`. Why is `box.set(\"two\")` an error?"
options:
  - text: "`makeBox(1)` inferred `T` as `number`, so `set` takes a `number`; a `string` is `TS2345`"
    correct: true
  - "`set` takes no arguments"
  - "Generic factories cannot be called with a literal"
  - "`box` is read-only"
explain: "The argument `1` fixes `T` to `number`, so the captured `value` and `set`'s parameter are both `number`. Passing a `string` violates that, and the compiler reports `TS2345` — the generic keeps the closure's state type-safe."
```

```mistakes
- **Annotating a factory's return as the state's type.** It returns a *function*, so the return type is a function type like `(n: number) => number`, not `number`.
- **Over-annotating the returned arrow.** With an explicit factory return type, the arrow's parameters are contextually typed; you rarely need to annotate them again.
- **Forgetting the type parameter on a generic factory.** Without `<T>`, the captured state falls back to the argument's inferred type with no flexibility; `<T>` is what lets one factory serve many types.
- **Assuming types protect runtime state.** They catch wrong *assignments* at compile time. At runtime the closure is plain JavaScript — `tsx` or a compile is still what runs it.
```

## Practice

```task
id: ct-multiplier
title: A typed multiplier factory
goal: |
  Work in `~/lab/closures-and-scope/typed`. Write `mul.ts` with a factory `makeMultiplier` whose return type is annotated as a function type `(n: number) => number`. It captures a `factor: number` and returns a function that multiplies its argument by the factor. Make a times-3 multiplier and print `makeMultiplier(3)` applied to `14`.

  The output must be exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/typed
hints:
  - 'Write the signature as `function makeMultiplier(factor: number): (n: number) => number`.'
  - 'Return `(n) => n * factor` — `n` is typed from the return annotation.'
  - 'Call the returned function with `14`.'
checks:
  - name: The typed multiplier returns the product
    run: cd /home/learner/lab/closures-and-scope/typed && node mul.ts
    expect: "42"
solution: |
  cd ~/lab/closures-and-scope/typed
  cat > mul.ts <<'EOF'
  function makeMultiplier(factor: number): (n: number) => number {
    return (n) => n * factor
  }
  const triple = makeMultiplier(3)
  console.log(triple(14))
  EOF
  node mul.ts
```

```task
id: ct-generic-cell
title: A generic cell, and a type error it catches
goal: |
  Still in `~/lab/closures-and-scope/typed`, write `cell.ts` with a generic factory `makeCell<T>(initial: T)` that captures a private `value` and returns `{ get: (): T => value, set: (next: T) => { value = next } }`. Create a cell with `makeCell("red")`, set it to `"blue"`, and print `get()`:

  ```
  blue
  ```

  Then, in a second file `cell-bad.ts`, copy the same `makeCell`, create `makeCell(0)`, and call `.set("nope")`. Confirm the compiler rejects it with `TS2345`.
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/typed
hints:
  - 'The type parameter `<T>` flows into `value`, `get`, and `set`.'
  - '`makeCell("red")` fixes `T` to `string`; `makeCell(0)` fixes it to `number`.'
  - 'Check the error with `tsc --noEmit cell-bad.ts 2>&1 | grep -q TS2345`.'
checks:
  - name: The generic cell runs with a string
    run: cd /home/learner/lab/closures-and-scope/typed && node cell.ts
    expect: "blue"
  - name: A wrong set on a number cell is TS2345
    run: cd /home/learner/lab/closures-and-scope/typed && tsc --noEmit cell-bad.ts 2>&1 | grep -q 'TS2345' && echo caught
    expect: caught
solution: |
  cd ~/lab/closures-and-scope/typed
  cat > cell.ts <<'EOF'
  function makeCell<T>(initial: T) {
    let value = initial
    return {
      get: (): T => value,
      set: (next: T) => {
        value = next
      },
    }
  }
  const c = makeCell("red")
  c.set("blue")
  console.log(c.get())
  EOF
  node cell.ts
  cat > cell-bad.ts <<'EOF'
  function makeCell<T>(initial: T) {
    let value = initial
    return {
      get: (): T => value,
      set: (next: T) => {
        value = next
      },
    }
  }
  const n = makeCell(0)
  n.set("nope")
  EOF
  tsc --noEmit cell-bad.ts
```
