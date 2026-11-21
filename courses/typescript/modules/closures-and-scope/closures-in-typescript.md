---
id: closures-in-typescript
title: "Closures in TypeScript"
summary: "Closures are runtime behavior, but TypeScript types them precisely. A factory that returns a function has a function type as its return type, and the compiler tracks the type of the captured state through the closure. This lesson annotates the function that a factory returns, and reads the function type that the compiler infers when there is no annotation by emitting a declaration file. Then it writes a generic factory whose type parameter flows into the captured variable, so that a wrong assignment is caught as `TS2345`."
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
  - title: "TypeScript Handbook: Everyday Types (Functions)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#functions
resources:
  - title: "MDN: Arrow Function Expressions"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/Arrow_functions
    kind: reference
    note: "The syntax of the functions that these factories return. Its Function Body section explains the expression body with an implicit return that this lesson uses."
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: docs
    note: "The handbook page on inference. Its Contextual Typing section explains how a function gets its parameter types from the type it is assigned to, which is how the returned arrow function in this lesson gets the type of `n`."
---

## A factory's return type is a function type

A factory returns a function, so its return type is a *function type*, written `(params) => ReturnType`. You can state it explicitly, and the returned arrow function is then checked against it:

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

The return type `(n: number) => number` says that `makeAdder` returns a function that takes a `number` and returns a `number`. Inside, the returned arrow function `(n) => base + n` needs no annotation on `n`, because the compiler reads its type from the declared return type. This is called contextual typing. `add5` is the returned function, `add5(10)` is `5 + 10`, and the program prints `15`. The captured `base` has the type `number` because the parameter does.

## The compiler infers the function type

You do not have to write the return type, because the compiler infers it from what you return. To see what it inferred, emit a declaration file. The `.d.ts` file shows the computed types with nothing hidden:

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

`tsc` prints nothing and writes `infer-factory.d.ts`. There was no return type annotation, yet the declaration reads `makeCounter(start: number): () => number`. The compiler saw the returned arrow function produce a `number`, inferred the function type `() => number` for it and gave `next` the same type. Captured state is tracked too. `count` is a `number` because `start` is, so the closure can only return a `number`. Inference gives you the precise function type without an annotation, and the declaration file is how you read it when you want to be sure.

```quiz
id: ct-return-type
question: "What is the inferred return type of `function makeAdder(base: number)` that returns `(n: number) => base + n`?"
options:
  - text: "`(n: number) => number`, because the factory returns a function, so its return type is a function type"
    correct: true
  - "`number`, because the return type is the type of `base`"
  - "`void`, because a factory does not return a value"
  - "`any`, because a returned function has no type"
explain: "A factory returns a function, so its return type is a function type. The compiler infers `(n: number) => number`, a function that takes a `number` and returns a `number`, with the captured `base` typed `number` as well. Without the annotation on `n`, the parameter would be an implicit `any`, which `strict` rejects with `TS7006`."
```

## A generic factory captures typed state

When the type of the captured state should depend on the caller, make the factory generic. The type parameter flows into the captured variable and out through the returned functions, so all of them agree:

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

`makeBox(1)` infers `T` as `number` from the argument, so `value` is a `number`, `get` returns a `number` and `set` accepts a `number`. The box starts at `1`, `set` changes it to `2`, and `get` reads `2`. The closure keeps `value` private as before, and the generic adds only that the compiler now knows its type.

Because `set` has the type `(next: T) => void`, a wrong assignment is a compile error, and the captured state cannot be corrupted:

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

The position `(11,9)` points at `"two"`. `makeBox(1)` fixed `T` to `number`, so `box.set("two")` is `TS2345`, a `string` where a `number` is required. The generic made the private state of the closure something the type system protects, so the only values that can reach `value` are numbers. This is what typing closures gives you, the pattern from [[generics]] applied to captured state.

```quiz
id: ct-generic
question: "`makeBox(1)` returns an object with `set`. Why is `box.set(\"two\")` an error?"
options:
  - text: "`set` takes a `number`, because `makeBox(1)` inferred `T` as `number`"
    correct: true
  - "`set` takes no arguments, because it only replaces the stored value"
  - "A generic factory cannot be called with a literal, because `T` needs an explicit type"
  - "`box` is read-only, because it is declared with `const`"
explain: "The argument `1` fixes `T` to `number`, so the captured `value` and the parameter of `set` are both `number`. Passing a `string` breaks that, and the compiler reports `TS2345`. The generic keeps the state of the closure type-safe."
```

```mistakes
- **Annotating a factory's return type as the type of its state.** The factory returns a function, so the return type is a function type like `(n: number) => number`, not `number`.
- **Annotating the returned arrow function twice.** With an explicit factory return type, the parameters of the arrow function are contextually typed, so you rarely need to annotate them again.
- **Leaving the type parameter off a factory that should be generic.** Without `<T>`, the parameter `initial` needs a fixed type such as `number`, so the factory serves only that type. Left unannotated, it is an implicit `any`, which `strict` rejects with `TS7006`. `<T>` lets one factory serve many types.
- **Assuming types protect runtime state.** They catch wrong assignments at compile time only. At runtime the closure is plain JavaScript, and `node` strips the types without checking them, so a file with `box.set("two")` runs and stores the string. Run `tsc` to catch it.
```

## Practice

```task
id: ct-multiplier
title: A typed multiplier factory
goal: |
  Work in `~/lab/closures-and-scope/typed`. Write `mul.ts` with a factory `makeMultiplier(factor: number)` whose return type is annotated as the function type `(n: number) => number`. It returns a function that multiplies its argument by `factor`. Make a multiplier with `makeMultiplier(3)`, and print the result of calling it with `14`.

  The output of `node mul.ts` must be exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/typed
hints:
  - 'Write the signature as `function makeMultiplier(factor: number): (n: number) => number`.'
  - 'Return `(n) => n * factor`, and `n` gets its type from the return annotation.'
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
  Work in `~/lab/closures-and-scope/typed`. Write two files:

  - `cell.ts` with a generic factory `makeCell<T>(initial: T)` that captures a private `value` and returns `{ get: (): T => value, set: (next: T) => { value = next } }`. It creates a cell with `makeCell("red")`, sets it to `"blue"` and prints `get()`.
  - `cell-bad.ts` with the same `makeCell`, a cell made with `makeCell(0)` and a call to `.set("nope")`, which the compiler rejects.

  The output of `node cell.ts` must be exactly:

  ```
  blue
  ```

  The second check runs `tsc --noEmit cell-bad.ts`, and its output must contain `TS2345`.
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/typed
hints:
  - 'The type parameter `<T>` flows into `value`, `get` and `set`.'
  - '`makeCell("red")` fixes `T` to `string`, and `makeCell(0)` fixes it to `number`.'
  - 'The check searches the `tsc` output for `TS2345`.'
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
