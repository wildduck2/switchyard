---
id: the-built-in-conditionals
title: "The built-in conditionals"
summary: "Several common utility types are one-line conditionals. `Exclude<T, U>` is `T extends U ? never : T`, `Extract<T, U>` is the same with the branches swapped, and `ReturnType<T>` is a conditional with an `infer`. Once you can read a conditional, you can read their definitions in the standard library. This lesson resolves `Exclude`, `Extract`, `NonNullable` and `ReturnType` against real arguments, shows the definition the library uses for each and points out the one that is no longer a conditional."
minutes: 25
objectives:
  - "Read the one-line definitions of `Exclude` and `Extract`"
  - "Predict what `Exclude` and `Extract` produce from a union"
  - "Know that `NonNullable` is now `T & {}`, not a conditional"
  - "Recognize `ReturnType` as a conditional that uses `infer`"
  - "Rebuild a built-in conditional from scratch and match its behavior"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript Handbook: NonNullable"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#nonnullabletype
    kind: reference
    note: "`NonNullable` was once a conditional and is now defined as `T & {}`, because intersecting with the empty object type removes `null` and `undefined`. It is the only built-in type in this lesson that is not a conditional."
  - title: "TypeScript Handbook: infer"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
    kind: docs
    note: "`ReturnType` and `Parameters` use `infer` to capture part of a function type. [[infer-and-inference]] covers `infer` in full, and here you only read the definitions."
---

## Exclude and Extract are one line each

`Exclude<T, U>` removes from the union `T` every member that is assignable to `U`. Its definition in the standard library is a single distributive conditional:

```text
type Exclude<T, U> = T extends U ? never : T
```

Read it with the distribution rule from the distributive-conditionals lesson. The conditional runs on each member of `T`. A member assignable to `U` becomes `never` and drops out, and the rest stay. `Extract<T, U>` is the same conditional with the branches swapped, so it keeps the members assignable to `U`:

```text
type Extract<T, U> = T extends U ? T : never
```

Resolve both against a union and read the results:

```console runnable
$ mkdir -p ~/lab/conditional-types

$ cd ~/lab/conditional-types

$ cat > builtin.ts <<'EOF'
const ex: Exclude<"a" | "b" | "c", "b"> = "b"
const ext: Extract<"a" | "b" | "c", "a" | "z"> = "b"
const nn: NonNullable<string | null | undefined> = null
EOF

$ tsc --noEmit builtin.ts
builtin.ts(1,7): error TS2322: Type '"b"' is not assignable to type '"a" | "c"'.
builtin.ts(2,7): error TS2322: Type '"b"' is not assignable to type '"a"'.
builtin.ts(3,7): error TS2322: Type 'null' is not assignable to type 'string'.
```

On line 1, `Exclude<"a" | "b" | "c", "b">` is `"a" | "c"`, because `"b"` was removed. On line 2, `Extract<"a" | "b" | "c", "a" | "z">` is `"a"`. Only `"a"` is in both unions, and `"z"` is not a member of the first union, so it adds nothing. The next section explains line 3. Both utilities work by distribution alone, and you could write them yourself after the distributive-conditionals lesson.

```quiz
id: bc-exclude
question: "What is `Exclude<string | number | boolean, boolean>`?"
options:
  - text: "`string | number`, because the members assignable to `boolean` are removed"
    correct: true
  - "`boolean`, because the members assignable to `boolean` are kept"
  - "`string | number | boolean`, because nothing is removed"
  - "`never`, because every member is removed"
explain: "`Exclude<T, U>` is `T extends U ? never : T`, distributed over `T`. The `true` and `false` members that make up `boolean` are assignable to `boolean`, so they become `never` and drop out, leaving `string | number`. `Extract` keeps them instead."
```

## NonNullable is no longer a conditional

Line 3 showed that `NonNullable<string | null | undefined>` is `string`, because it strips `null` and `undefined`. You might guess that its definition is `T extends null | undefined ? never : T`, and until TypeScript 4.8 it was. Today the library defines it differently:

```text
type NonNullable<T> = T & {}
```

It is an intersection, not a conditional. Every value except `null` and `undefined` is assignable to `{}`, the empty object type, so intersecting with `{}` removes the two nullish types and keeps everything else. The result is the same as the old conditional, but the mechanism changed. This matters for two reasons. You will see `T & {}` in real type code, and you should read it as "non-nullable `T`." And a utility type's definition can change between versions while its behavior stays the same. The behavior is the contract, and the definition is an implementation detail.

## ReturnType is a conditional with infer

`ReturnType<T>` extracts the return type of a function type. Its definition is a conditional with one new piece:

```text
type ReturnType<T extends (...args: any) => any> =
  T extends (...args: any) => infer R ? R : any
```

`infer R` matches `T` against the shape of a function that returns something and binds that return type to `R`. If the match holds, the conditional resolves to `R`, and otherwise to `any`. The conditionals-with-generics lesson used it on a function that returns an object. Here the function returns one of two string literals:

```console runnable
$ cat > level.ts <<'EOF'
function level(score: number) {
  return score > 10 ? "high" : "low"
}
type Level = ReturnType<typeof level>
const bad: Level = "medium"
EOF

$ tsc --noEmit level.ts
level.ts(5,7): error TS2322: Type '"medium"' is not assignable to type '"high" | "low"'.
```

The compiler inferred the return type of `level` as `"high" | "low"`, the two literals it can return, and `ReturnType<typeof level>` read that type back, so `"medium"` is rejected. The `infer R` did the extracting, and [[infer-and-inference]], the next module, covers it. `ReturnType`, `Parameters` and `InstanceType` are all conditionals with an `infer` in them. Utility types are ordinary type declarations, mostly conditional and mapped types, that you can read and often write yourself. [[utility-types]] catalogs the full set and where each one is used.

```mistakes
- **Thinking `Exclude` keeps the matching members.** It removes them. `Exclude<T, U>` maps matches to `never`, and `Extract` is the one that keeps them.
- **Assuming `NonNullable` is still a conditional.** It is `T & {}` now. The behavior is unchanged, but the definition is an intersection. Read `T & {}` as "`T` without `null` and `undefined`."
- **Reading `ReturnType` without noticing `infer`.** The return type is captured by `infer R`. Without it, the conditional would have no name for the type it extracts.
- **Treating the utility types as part of the compiler.** Most are short conditional or mapped types in `lib.es5.d.ts`. Reading their definitions shows how they work and how to write your own.
```

## Practice

```task
id: bc-rebuild-exclude
title: Rebuild Exclude and match it
goal: |
  Work in `~/lab/conditional-types`. Write `rebuild.ts` with your own `type MyExclude<T, U> = T extends U ? never : T`. Then add `const a: MyExclude<string | number | boolean, boolean> = true`, which stores a `boolean` on purpose, so the error prints the filtered union.

  Run `tsc --noEmit rebuild.ts` and confirm that the filtered union is `string | number`, the same result the built-in `Exclude` gives:

  ```
  rebuild.ts(2,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'The definition is `T extends U ? never : T`.'
  - 'Distribution maps the `true` and `false` members to `never`, which drops them.'
  - 'Storing `true` forces the compiler to print the union that is left.'
checks:
  - name: The rebuilt Exclude drops the matching member
    run: cd /home/learner/lab/conditional-types && tsc --noEmit rebuild.ts 2>&1 | grep -q "type 'string | number'" && echo ok
    expect: ok
  - name: It defines Exclude from scratch
    run: 'cd /home/learner/lab/conditional-types && grep -q ''T extends U ? never : T'' rebuild.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > rebuild.ts <<'EOF'
  type MyExclude<T, U> = T extends U ? never : T
  const a: MyExclude<string | number | boolean, boolean> = true
  EOF
  tsc --noEmit rebuild.ts
```

```task
id: bc-extract-keeps
title: Keep only what matches
goal: |
  Still in `~/lab/conditional-types`, write `keep.ts` with your own `type MyExtract<T, U> = T extends U ? T : never` and a line `const b: MyExtract<string | number | boolean, boolean> = "x"` that stores a value of the wrong type, so the error prints what `MyExtract` kept.

  Run `tsc --noEmit keep.ts` and confirm that `MyExtract` kept only `boolean`:

  ```
  keep.ts(2,7): error TS2322: Type 'string' is not assignable to type 'boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - '`Extract` is `Exclude` with the branches swapped: `T extends U ? T : never`.'
  - 'Only `true` and `false`, the members assignable to `boolean`, are kept.'
  - 'Storing `"x"` forces the compiler to print the kept type.'
checks:
  - name: The rebuilt Extract keeps only the matching member
    run: cd /home/learner/lab/conditional-types && tsc --noEmit keep.ts 2>&1 | grep -q "type 'boolean'" && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > keep.ts <<'EOF'
  type MyExtract<T, U> = T extends U ? T : never
  const b: MyExtract<string | number | boolean, boolean> = "x"
  EOF
  tsc --noEmit keep.ts
```
