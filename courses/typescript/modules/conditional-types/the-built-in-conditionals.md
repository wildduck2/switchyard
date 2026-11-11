---
id: the-built-in-conditionals
title: "The built-in conditionals"
summary: "Several of the utility types you reach for every day are nothing more than a one-line conditional. `Exclude<T, U>` is `T extends U ? never : T`; `Extract<T, U>` is the same with the branches swapped; `ReturnType<T>` is a conditional with an `infer`. Once you can read a conditional you can read their definitions straight out of the standard library and stop treating them as magic. This lesson resolves each of the four — `Exclude`, `Extract`, `NonNullable`, `ReturnType` — against real arguments, shows the exact definition the library uses, and flags the one that is no longer a conditional at all."
minutes: 25
objectives:
  - "Read the one-line definitions of `Exclude` and `Extract`"
  - "Predict what `Exclude` and `Extract` produce from a union"
  - "Know that `NonNullable` is now `T & {}`, not a conditional"
  - "Recognise `ReturnType` as a conditional that uses `infer`"
  - "Rebuild a built-in conditional from scratch and match its behaviour"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript Handbook: NonNullable"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#nonnullabletype
    kind: reference
    note: "`NonNullable` was once a conditional and is now defined `T & {}`, because intersecting with the empty object type removes `null` and `undefined`. The one built-in in this lesson that is not a conditional."
  - title: "TypeScript Handbook: infer"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
    kind: docs
    note: "`ReturnType` and `Parameters` use `infer` to capture a piece of a function type. The full treatment is [[infer-and-inference]]; here you only read the definitions."
---

## Exclude and Extract are one line each

`Exclude<T, U>` removes from the union `T` every member that is assignable to `U`. Its definition in the standard library is a single distributive conditional:

```text
type Exclude<T, U> = T extends U ? never : T
```

Read it with the distribution rule from the second lesson: run the conditional on each member of `T`; a member assignable to `U` becomes `never` and drops out, the rest survive. `Extract<T, U>` is the mirror image — same conditional, branches swapped — so it *keeps* the members assignable to `U`:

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

Line 1: `Exclude<"a" | "b" | "c", "b">` is `"a" | "c"` — `"b"` was removed. Line 2: `Extract<"a" | "b" | "c", "a" | "z">` is `"a"` — only `"a"` is in both unions, and `"z"` is not even a member of the first, so it contributes nothing. Line 3 is the next section. These two utilities are pure distribution; you could have written them yourself after the second lesson.

```quiz
id: bc-exclude
question: "What is `Exclude<string | number | boolean, boolean>`?"
options:
  - text: "`string | number` — the member assignable to `boolean` is removed"
    correct: true
  - "`boolean` — the member assignable to `boolean` is kept"
  - "`string | number | boolean` — nothing changes"
  - "`never`"
explain: "`Exclude<T, U>` is `T extends U ? never : T`, distributed over `T`. The `boolean` member is assignable to `boolean`, so it becomes `never` and drops out, leaving `string | number`. `Extract` keeps that member instead."
```

## NonNullable is no longer a conditional

Line 3 showed `NonNullable<string | null | undefined>` is `string` — it strips `null` and `undefined`. You might guess its definition is `T extends null | undefined ? never : T`, and for years it was. Today the library defines it differently:

```text
type NonNullable<T> = T & {}
```

It is an **intersection**, not a conditional. Intersecting with `{}` — the empty object type, which every value except `null` and `undefined` is assignable to — quietly removes the two nullish types and keeps everything else. The result is the same as the old conditional, but the mechanism changed. This is worth knowing for two reasons: you will see `T & {}` in real type code and should read it as "non-nullable `T`," and it is a reminder that a utility type's *definition* can change between versions even when its *behaviour* does not. The behaviour is the contract; the definition is an implementation detail.

## ReturnType is a conditional with infer

`ReturnType<T>` pulls the return type out of a function type. Its definition is a conditional, with one new piece:

```text
type ReturnType<T extends (...args: any) => any> =
  T extends (...args: any) => infer R ? R : any
```

The `infer R` says: match `T` against the shape "a function returning *something*," and bind that something to `R`. If the match holds, the conditional resolves to `R`; otherwise to `any`. Watch it capture an object return:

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

`ReturnType<typeof makeUser>` resolved to `{ name: string; id: number; }`. The `infer R` is what did the extracting, and it is the subject of the whole next module, [[infer-and-inference]]. For now the point is structural: `ReturnType`, `Parameters`, `InstanceType` and their siblings are all conditionals with an `infer` in them. The utility types are not a separate magic system — they are conditionals you could read, and mostly write, yourself. The module [[utility-types]] catalogues the full set and where each one is used.

```mistakes
- **Thinking `Exclude` keeps the matching members.** It removes them. `Exclude<T, U>` maps matches to `never`; `Extract` is the one that keeps them.
- **Assuming `NonNullable` is still a conditional.** It is `T & {}` now. The behaviour is unchanged, but the definition is an intersection — recognise `T & {}` as "strip null and undefined."
- **Reading `ReturnType` without noticing `infer`.** The return type is captured by `infer R`. Without it there would be nothing to return; `infer` is the extracting half.
- **Treating the utility types as built-in magic.** Most are one-line conditionals in `lib.es5.d.ts`. Reading their definitions demystifies them and teaches you to write your own.
```

## Practice

```task
id: bc-rebuild-exclude
title: Rebuild Exclude and match it
goal: |
  Work in `~/lab/conditional-types`. Write `rebuild.ts` with your own `type MyExclude<T, U> = T extends U ? never : T`, then prove it matches the built-in on a three-member union. Add `const a: MyExclude<string | number | boolean, boolean> = true` which must error, asserting the intended-but-wrong value so the error prints the filtered union.

  Run `tsc --noEmit rebuild.ts` and confirm the filtered union is `string | number`:

  ```
  rebuild.ts(2,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'The definition is exactly `T extends U ? never : T`.'
  - 'Distribution maps the `boolean` member to `never`, dropping it.'
  - 'Storing `true` forces the compiler to print the surviving union.'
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
  Still in `~/lab/conditional-types`, write `keep.ts` with your own `type MyExtract<T, U> = T extends U ? T : never` and a line `const b: MyExtract<string | number | boolean, boolean> = "x"` that stores the wrong type so the error prints what `Extract` kept.

  Run `tsc --noEmit keep.ts` and confirm `MyExtract` kept only the `boolean` member:

  ```
  keep.ts(2,7): error TS2322: Type 'string' is not assignable to type 'boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - '`Extract` is `Exclude` with the branches swapped: `T extends U ? T : never`.'
  - 'Only the member assignable to `boolean` survives.'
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
