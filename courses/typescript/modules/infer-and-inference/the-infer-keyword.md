---
id: the-infer-keyword
title: "The infer keyword"
summary: "A conditional type can test a shape, and `infer` lets it also capture part of that shape and give it a name. You write `infer E` inside the `extends` clause, as in `T extends (infer E)[] ? E : T`, and when the match succeeds, the compiler binds `E` to the type that filled that slot, ready to use in the true branch. This lesson uses `infer` to capture the element type of an array and the value type of a promise, and it shows why `infer` is legal only inside a conditional's `extends` clause and why the name it binds exists only in the true branch."
minutes: 24
objectives:
  - "Capture a piece of a type with `infer` inside a conditional's `extends` clause"
  - "Read the captured type by forcing the compiler to print it"
  - "Explain why `infer` is rejected outside an `extends` clause"
  - "Know that an `infer` name is in scope only in the true branch"
  - "Write a Promise-unwrapping conditional with `infer`"
sources:
  - title: "TypeScript Handbook: Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: reference
    note: "The other way to get a type out of a structure, such as `T[number]` for an array element. `infer` is more general, because it captures from any position in a matched pattern, not only at a key. Compare the two on the array case."
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
    kind: docs
    note: "The runtime object behind the `Promise<infer V>` pattern in this lesson. Unwrapping its value type is one of the most common real uses of `infer`."
---

## A conditional that captures

You have seen a conditional type test a shape. `T extends unknown[] ? "array" : "other"` asks whether `T` is an array and chooses a branch. That tells you that `T` is an array, but not what the array holds, which is usually what you want. The `infer` keyword gives you that. It marks a slot inside the pattern and binds a name to the type that matches there.

Write `T extends (infer E)[] ? E : T`. The pattern is `(infer E)[]`, an array of some element type, and `infer E` captures that element type under the name `E`. When `T` is an array, the match succeeds, and the true branch returns `E`, the element type the compiler captured:

```console runnable
$ mkdir -p ~/lab/infer-and-inference

$ cd ~/lab/infer-and-inference

$ cat > reveal.ts <<'EOF'
type ElementType<T> = T extends (infer E)[] ? E : T
const a: ElementType<string[]> = 123
const b: ElementType<number> = "x"
EOF

$ tsc --noEmit reveal.ts
reveal.ts(2,7): error TS2322: Type 'number' is not assignable to type 'string'.
reveal.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

You cannot print a type at runtime, so this file reveals each result the same way the rest of this part does. It assigns a value that the type cannot hold and reads the type from the error. The error on line 2 shows that `ElementType<string[]>` is `string`. The pattern matched `string[]`, captured `E` as `string` and returned it. The error on line 3 shows that `ElementType<number>` is `number`. `number` is not an array, so the match failed, and the false branch returned `T` unchanged. `infer` captured the element type in the first case and played no part in the second.

```quiz
id: infer-what
question: "In `type ElementType<T> = T extends (infer E)[] ? E : T`, what does `infer E` do?"
options:
  - text: "Captures the array's element type under the name `E`, usable in the true branch"
    correct: true
  - "Declares a new generic parameter on `ElementType`"
  - "Asserts that `E` is an array"
  - "Runs a check at runtime to find the element type"
explain: "`infer E` marks a slot in the `extends` pattern and binds `E` to the type that fills it when the match succeeds. It is pattern matching at compile time, and `E` is then available in the true branch."
```

## infer lives only in the extends clause

`infer` is not a general way to declare a type variable. It has a meaning only inside the `extends` clause of a conditional type, because that is the only place with a pattern to match against. Use it anywhere else and the compiler rejects it:

```console runnable
$ cat > bad.ts <<'EOF'
type Wrong<T> = infer U
EOF

$ tsc --noEmit bad.ts
bad.ts(1,17): error TS1338: 'infer' declarations are only permitted in the 'extends' clause of a conditional type.
```

`TS1338` says it plainly. There is no conditional here, so `infer U` has nothing to match. `infer` always appears inside `X extends Pattern ? ... : ...`.

A second rule follows from the same logic. The name that `infer` binds exists only in the true branch, the branch reached when the match succeeds. The false branch is reached when the match failed, so the captured name never got a value there, and referring to it is an error:

```console runnable
$ cat > scope.ts <<'EOF'
type R<T> = T extends (infer E)[] ? E : E
EOF

$ tsc --noEmit scope.ts
scope.ts(1,41): error TS2304: Cannot find name 'E'.
```

`TS2304: Cannot find name 'E'` points at the false branch. The capture happened only when the match succeeded, so `E` is in scope before the colon and not after it. Return `E` in the true branch, and return something else, often `never` or `T`, in the false branch.

## Unwrapping a Promise

The array case shows how `infer` works, and the Promise case shows why you use it in real code. An `async` function returns `Promise<Something>`, and you often want that `Something`, the type of the value the promise resolves to. A conditional with `infer` extracts it:

```console runnable
$ cat > unwrap.ts <<'EOF'
type UnwrapPromise<T> = T extends Promise<infer V> ? V : T
const a: UnwrapPromise<Promise<number>> = "x"
const b: UnwrapPromise<string> = 123
EOF

$ tsc --noEmit unwrap.ts
unwrap.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
unwrap.ts(3,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

`UnwrapPromise<Promise<number>>` captured `V` as `number` and returned it. `string` is not a promise, so `UnwrapPromise<string>` returned `string` unchanged. This is close to the standard library's `Awaited<T>`, which does the same job but also recurses through nested promises. The multiple-and-recursive-infer lesson covers that recursion.

The captured type is an ordinary type, so you can annotate a value with it and run the program. Here the awaited value is typed with `UnwrapPromise`, and at runtime it is the number the promise resolved to:

```console runnable
$ cat > run.ts <<'EOF'
type UnwrapPromise<T> = T extends Promise<infer V> ? V : T

async function main() {
  const p = Promise.resolve(42)
  const v: UnwrapPromise<typeof p> = await p
  console.log(v)
  console.log(typeof v)
}
main()
EOF

$ node run.ts
42
number
```

The type `UnwrapPromise<typeof p>` resolved to `number`, and the value it describes is `42`, a `number` at runtime. The type captured part of the structure, and the value passed through unchanged.

```quiz
id: infer-promise
question: "What is `UnwrapPromise<Promise<string>>` for `type UnwrapPromise<T> = T extends Promise<infer V> ? V : T`?"
options:
  - text: "`string`, because `V` is captured as the resolved value type"
    correct: true
  - "`Promise<string>`, because the type is returned unchanged"
  - "`never`, because the match fails"
  - "`unknown`, because `V` has no constraint"
explain: "The pattern `Promise<infer V>` matches `Promise<string>` and binds `V` to `string`, which the true branch returns. A non-promise argument would fall to the false branch and come back unchanged."
```

```mistakes
- **Writing `infer` outside a conditional.** `type X<T> = infer U` is `TS1338`. `infer` needs a pattern to match, which only the `extends` clause provides.
- **Using the captured name in the false branch.** The name is bound only when the match succeeds, so it exists only in the true branch. The false branch gets `TS2304` if it references it.
- **Expecting `infer` to recurse on its own.** `T extends Promise<infer V> ? V : T` unwraps one layer. Nested promises need a conditional that refers to itself, which the multiple-and-recursive-infer lesson covers.
- **Confusing `infer E` with a generic parameter.** It does not go in the angle brackets of the alias. It is declared inline, inside the pattern, and scoped to the true branch.
```

## Practice

```task
id: infer-element
title: Capture an array's element type
goal: |
  Work in `~/lab/infer-and-inference`. Write `element.ts` with a conditional type `type ItemOf<T> = T extends (infer E)[] ? E : never`. Then add a line `const probe: ItemOf<boolean[]> = "nope"` that assigns a wrong value on purpose.

  Run `tsc --noEmit element.ts` and confirm that the error shows `ItemOf<boolean[]>` captured `boolean`:

  ```
  element.ts(2,7): error TS2322: Type 'string' is not assignable to type 'boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The pattern is `(infer E)[]`, and the true branch returns `E`.'
  - 'Assign a string to `ItemOf<boolean[]>` so the error prints the captured type.'
  - 'The false branch can return `never` here.'
checks:
  - name: The captured element type is boolean
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit element.ts 2>&1 | grep -q "assignable to type 'boolean'" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > element.ts <<'EOF'
  type ItemOf<T> = T extends (infer E)[] ? E : never
  const probe: ItemOf<boolean[]> = "nope"
  EOF
  tsc --noEmit element.ts
```

```task
id: infer-unwrap-run
title: Type an awaited value with infer
goal: |
  Still in `~/lab/infer-and-inference`, write `await.ts` with `type Resolved<T> = T extends Promise<infer V> ? V : T` and an `async` function. The function awaits a promise of the string `"ready"`, annotates the awaited value with `Resolved<...>` and prints it.

  The file must type-check with `tsc --noEmit await.ts`, and running it must print exactly:

  ```
  ready
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The pattern `Promise<infer V>` captures the resolved value type.'
  - 'Use `const p = Promise.resolve("ready")` and annotate `await p` with `Resolved<typeof p>`.'
  - 'Call the async function so it runs.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit await.ts && echo clean
    expect: clean
  - name: It prints the resolved value
    run: cd /home/learner/lab/infer-and-inference && node await.ts
    expect: ready
solution: |
  cd ~/lab/infer-and-inference
  cat > await.ts <<'EOF'
  type Resolved<T> = T extends Promise<infer V> ? V : T

  async function main() {
    const p = Promise.resolve("ready")
    const value: Resolved<typeof p> = await p
    console.log(value)
  }
  main()
  EOF
  tsc --noEmit await.ts
  node await.ts
```
