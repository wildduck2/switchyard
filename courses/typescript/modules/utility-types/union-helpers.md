---
id: union-helpers
title: "Union helpers"
summary: "Three utilities work on unions rather than object shapes. `Exclude<T, U>` removes from the union `T` every member assignable to `U`; `Extract<T, U>` keeps only those members; and `NonNullable<T>` is the special case that removes `null` and `undefined`. Each is a distributive conditional type under the hood, so it filters the union member by member. This lesson narrows a union of string literals and a discriminated union with `Exclude` and `Extract`, strips the nullish types with `NonNullable`, and reads each resulting union back from a deliberate error."
minutes: 24
objectives:
  - "Remove union members with `Exclude<T, U>`"
  - "Keep only matching union members with `Extract<T, U>`"
  - "Strip `null` and `undefined` with `NonNullable<T>`"
  - "Read a resulting union from a deliberate assignment error"
  - "Recognise these as distributive conditional types"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Distributive Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#distributive-conditional-types
resources:
  - title: "TypeScript source: lib.es5.d.ts"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "`Exclude<T, U> = T extends U ? never : T` and `Extract<T, U> = T extends U ? T : never`. Seeing the two definitions makes clear they are opposites and why both distribute over a union."
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
    kind: docs
    note: "The mechanism behind all three helpers. The module [[conditional-types]] covers distribution in full; here you use the three ready-made ones."
---

## Filtering a union

The last few utilities reshaped object types. These three reshape *unions*. `Exclude<T, U>` drops every member of the union `T` that is assignable to `U`, and `Extract<T, U>` keeps exactly those members — they are opposites. `NonNullable<T>` is the common special case: `Exclude<T, null | undefined>` by another name.

Each is a one-line distributive conditional, which just means it is applied to each union member separately and the results are joined back up. You met that machinery in [[conditional-types]]; here you reach for the finished helpers.

Start with `Exclude`. Narrow a union of literals by removing two of them, then read the result off an error:

```console runnable
$ mkdir -p ~/lab/utility-types

$ cd ~/lab/utility-types

$ cat > exclude.ts <<'EOF'
type Color = "red" | "green" | "blue"
type Warm = Exclude<Color, "blue" | "green">
const w: Warm = "blue"
EOF

$ tsc --noEmit exclude.ts
exclude.ts(3,7): error TS2322: Type '"blue"' is not assignable to type '"red"'.
```

`Exclude<Color, "blue" | "green">` removed both `"blue"` and `"green"`, leaving just `"red"`. The error proves it: assigning `"blue"` fails because the only allowed value is now `"red"`. Reading the resulting type from a deliberate wrong assignment is the standard trick for a type the compiler would otherwise keep folded up behind its alias.

That narrowed union is useful as a parameter type — a function that accepts every level except `"debug"`:

```console runnable
$ cat > level.ts <<'EOF'
type Level = "debug" | "info" | "warn" | "error"
function report(level: Exclude<Level, "debug">, msg: string): void {
  console.log("[" + level + "] " + msg)
}
report("warn", "low disk")
report("error", "disk full")
EOF

$ node level.ts
[warn] low disk
[error] disk full
```

`report` accepts `"info"`, `"warn"` or `"error"` but not `"debug"` — passing `"debug"` would be a compile error, caught before the code runs. One utility turned the full `Level` union into exactly the subset this function allows.

```quiz
id: ut-exclude-result
question: "What is `Exclude<\"a\" | \"b\" | \"c\", \"a\">`?"
options:
  - text: "`\"b\" | \"c\"` — the members not assignable to `\"a\"`"
    correct: true
  - "`\"a\"`"
  - "`\"a\" | \"b\" | \"c\"`"
  - "`never`"
explain: "`Exclude<T, U>` drops every member of `T` assignable to `U`. Removing `\"a\"` from the union leaves `\"b\" | \"c\"`."
```

## Extract keeps the matching members

`Extract<T, U>` is the mirror: it keeps the members of `T` that *are* assignable to `U`. It shines on a discriminated union, where you want the subset of variants that share a tag. Pull the pointer events out of an action union:

```console runnable
$ cat > extract.ts <<'EOF'
type Action =
  | { kind: "click"; x: number }
  | { kind: "key"; code: string }
  | { kind: "scroll"; dy: number }
type Pointer = Extract<Action, { kind: "click" } | { kind: "scroll" }>
const p: Pointer = { kind: "key", code: "Enter" }
EOF

$ tsc --noEmit extract.ts
extract.ts(6,22): error TS2322: Type '"key"' is not assignable to type '"click" | "scroll"'.
```

`Extract<Action, { kind: "click" } | { kind: "scroll" }>` kept the `click` and `scroll` variants and dropped `key`. The error confirms it: a `key` action is rejected because `Pointer` is now only the two pointer variants. `Extract` is how you carve a related group out of a big discriminated union without rewriting the variants by hand.

## NonNullable strips null and undefined

`NonNullable<T>` removes `null` and `undefined` from a union — the exact thing you want after a check has ruled them out, or when adapting a loosely typed value:

```console runnable
$ cat > nonnull.ts <<'EOF'
type Maybe = string | null | undefined
type Sure = NonNullable<Maybe>
const s: Sure = null
EOF

$ tsc --noEmit nonnull.ts
nonnull.ts(3,7): error TS2322: Type 'null' is not assignable to type 'string'.
```

`NonNullable<Maybe>` reduced `string | null | undefined` down to `string`, so assigning `null` is `TS2322`. It is `Exclude<T, null | undefined>` with a friendlier name, and it is the type you reach for when a value was nullable but, right here, no longer is.

```quiz
id: ut-nonnullable
question: "What is `NonNullable<number | null | undefined>`?"
options:
  - text: "`number` — both `null` and `undefined` are removed"
    correct: true
  - "`number | null`"
  - "`number | undefined`"
  - "`never`"
explain: "`NonNullable<T>` strips both `null` and `undefined` from the union, leaving the other members — here, just `number`."
```

```mistakes
- **Swapping `Exclude` and `Extract`.** `Exclude<T, U>` removes the matching members; `Extract<T, U>` keeps them. The names read backwards from how they feel — `Extract` is the one that *selects*.
- **Expecting these to filter an object's keys.** `Exclude` and `Extract` operate on a union of types, not on the keys of one object. To drop a key from an object type, that is `Omit`; to drop a key from a `keyof T` union, `Exclude` is right.
- **Thinking `NonNullable` runs at runtime.** Like every utility type, it is erased. It changes the compile-time type; it does not insert a null check. You still need a runtime `?? default` or a guard to handle an actually-null value.
- **Reusing a global name like `Event` for a union.** A `type Event = ...` collides with the DOM's built-in `Event` and errors with `TS2300`. Name your unions something the standard library has not already taken.
```

## Practice

```task
id: ut-exclude-key
title: Allow every key except one
goal: |
  Work in `~/lab/utility-types`. Write `guard.ts` with a `type Field = "id" | "name" | "secret"`, a type `Editable = Exclude<Field, "secret">`, and a function `edit(field: Editable): string` that returns `"editing " + field`. Call it with `"name"` and print the result.

  Passing `"secret"` must be a type error (do not do it). The file must type-check cleanly under strict, and running it must print exactly:

  ```
  editing name
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Use `Exclude<Field, "secret">`.'
  - 'The parameter type is `Editable`.'
  - 'Print with `console.log(edit("name"))`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict guard.ts && echo clean
    expect: clean
  - name: It removes the key with Exclude
    run: cd /home/learner/lab/utility-types && grep -qF 'Exclude<Field,' guard.ts && echo ok
    expect: ok
  - name: Running it prints the edited field
    run: cd /home/learner/lab/utility-types && node guard.ts
    expect: editing name
solution: |
  cd ~/lab/utility-types
  cat > guard.ts <<'EOF'
  type Field = "id" | "name" | "secret"
  type Editable = Exclude<Field, "secret">
  function edit(field: Editable): string {
    return "editing " + field
  }
  console.log(edit("name"))
  EOF
  tsc --noEmit --strict guard.ts
  node guard.ts
```

```task
id: ut-nonnullable-default
title: Strip null with NonNullable
goal: |
  Still in `~/lab/utility-types`, write `orelse.ts` with a function `orElse(value: string | null | undefined): NonNullable<string | null | undefined>` that returns `value ?? "none"`. Call it twice — once with `null` and once with `"ada"` — and print each result on its own line.

  The return type must be `NonNullable<...>` (which resolves to `string`). It must type-check cleanly under strict, and running it must print exactly:

  ```
  none
  ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The return type `NonNullable<string | null | undefined>` is `string`.'
  - 'Supply the fallback at runtime with `value ?? "none"`.'
  - 'Print `orElse(null)` then `orElse("ada")`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict orelse.ts && echo clean
    expect: clean
  - name: It uses NonNullable for the return type
    run: cd /home/learner/lab/utility-types && grep -qF 'NonNullable<' orelse.ts && echo ok
    expect: ok
  - name: Running it prints the fallback then the value
    run: cd /home/learner/lab/utility-types && node orelse.ts
    expect: |
      none
      ada
solution: |
  cd ~/lab/utility-types
  cat > orelse.ts <<'EOF'
  function orElse(value: string | null | undefined): NonNullable<string | null | undefined> {
    return value ?? "none"
  }
  console.log(orElse(null))
  console.log(orElse("ada"))
  EOF
  tsc --noEmit --strict orelse.ts
  node orelse.ts
```
