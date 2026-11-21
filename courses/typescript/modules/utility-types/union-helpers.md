---
id: union-helpers
title: "Union helpers"
summary: "Three utilities work on unions instead of object types. `Exclude<T, U>` removes from the union `T` every member that is assignable to `U`, and `Extract<T, U>` keeps only those members. Both are distributive conditional types, so they filter the union member by member. `NonNullable<T>` removes `null` and `undefined`, and the standard library defines it as the intersection `T & {}`. This lesson narrows a union of string literals and a discriminated union with `Exclude` and `Extract`, removes `null` and `undefined` with `NonNullable` and reads each resulting union from a deliberate error."
minutes: 24
objectives:
  - "Remove union members with `Exclude<T, U>`"
  - "Keep only matching union members with `Extract<T, U>`"
  - "Strip `null` and `undefined` with `NonNullable<T>`"
  - "Read a resulting union from a deliberate assignment error"
  - "Recognize `Exclude` and `Extract` as distributive conditional types, and `NonNullable` as an intersection with `{}`"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Distributive Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#distributive-conditional-types
resources:
  - title: "TypeScript Source: lib.es5.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The standard library file that defines the three helpers. `Exclude<T, U>` is `T extends U ? never : T`, `Extract<T, U>` is `T extends U ? T : never` and `NonNullable<T>` is `T & {}`."
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
    kind: docs
    note: "The handbook chapter on conditional types and how they distribute over a union, the mechanism behind `Exclude` and `Extract`."
---

## Filtering a union

The utilities so far changed object types. These three change unions. `Exclude<T, U>` drops every member of the union `T` that is assignable to `U`, and `Extract<T, U>` keeps only those members, so the two are opposites. `NonNullable<T>` removes `null` and `undefined` from a union.

`Exclude` and `Extract` are one-line distributive conditional types, so each one checks every union member separately and joins the results back into a union. [[conditional-types]] covers that mechanism. `NonNullable` is built differently, as the section on it shows.

Start with `Exclude`. Narrow a union of literals by removing two of them, and then read the result from an error:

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

`Exclude<Color, "blue" | "green">` removed both `"blue"` and `"green"` and left only `"red"`. The error shows it: assigning `"blue"` fails, because the only allowed value is now `"red"`. A deliberate wrong assignment is the usual way to read a type that you cannot see in the source.

A narrowed union is useful as a parameter type. This function accepts every level except `"debug"`:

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

`report` accepts `"info"`, `"warn"` or `"error"`, and the two calls print their messages with the level in brackets. A call such as `report("debug", "verbose")` fails before the code runs, with `TS2345: Argument of type '"debug"' is not assignable to parameter of type '"error" | "info" | "warn"'`. The compiler prints the remaining levels in sorted order, not in the order of `Level`. One utility turned the full `Level` union into the subset that this function allows.

```quiz
id: ut-exclude-result
question: "What is `Exclude<\"a\" | \"b\" | \"c\", \"a\">`?"
options:
  - text: "`\"b\" | \"c\"`, the members that are not assignable to `\"a\"`"
    correct: true
  - "`\"a\"`, the member that matches `\"a\"`"
  - "`\"a\" | \"b\" | \"c\"`, because the union as a whole is not assignable to `\"a\"`"
  - "`never`, because every member is compared with `\"a\"` and removed"
explain: "`Exclude<T, U>` drops every member of `T` that is assignable to `U`. Removing `\"a\"` from the union leaves `\"b\" | \"c\"`."
```

## Extract keeps the matching members

`Extract<T, U>` does the opposite and keeps the members of `T` that are assignable to `U`. It is most useful on a discriminated union, when you want only the variants with certain tags. Pull the pointer events out of an action union:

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

`Extract<Action, { kind: "click" } | { kind: "scroll" }>` kept the `click` and `scroll` variants and dropped `key`. The error confirms it. The position `(6,22)` points at the `kind` property, and the message says that `"key"` is not one of the remaining tags, `"click" | "scroll"`. With `Extract`, you can take a group of variants out of a large discriminated union without writing them again by hand.

## NonNullable strips null and undefined

`NonNullable<T>` removes `null` and `undefined` from a union, which is what you want after a check has ruled them out, or when you adapt a loosely typed value:

```console runnable
$ cat > nonnull.ts <<'EOF'
type Maybe = string | null | undefined
type Sure = NonNullable<Maybe>
const s: Sure = null
EOF

$ tsc --noEmit nonnull.ts
nonnull.ts(3,7): error TS2322: Type 'null' is not assignable to type 'string'.
```

`NonNullable<Maybe>` reduced `string | null | undefined` to `string`, so assigning `null` fails with `TS2322`. Since TypeScript 4.8, the standard library defines `NonNullable<T>` as `T & {}`, not as a conditional type. The type `{}` accepts every value except `null` and `undefined`, so intersecting a union with `{}` removes those two members and keeps the rest. For a union such as `Maybe`, the result is the same as `Exclude<Maybe, null | undefined>`. Use `NonNullable` when a value could be `null` or `undefined` before, but no longer can at this point in the code.

```quiz
id: ut-nonnullable
question: "What is `NonNullable<number | null | undefined>`?"
options:
  - text: "`number`, because both `null` and `undefined` are removed"
    correct: true
  - "`number | null`, because only `undefined` is removed"
  - "`number | undefined`, because only `null` is removed"
  - "`never`, because every member is removed"
explain: "`NonNullable<T>` removes both `null` and `undefined` from the union and keeps the other members, which here is only `number`."
```

```mistakes
- **Swapping `Exclude` and `Extract`.** `Exclude<T, U>` removes the members that match `U`, and `Extract<T, U>` keeps only those members.
- **Expecting these to filter an object's keys.** `Exclude` and `Extract` work on a union of types, not on the keys of an object. To drop a key from an object type, use `Omit`. To drop a key from a `keyof T` union, use `Exclude`.
- **Thinking that `NonNullable` does something at runtime.** Like every utility type, it is erased. It changes the compile-time type and does not insert a null check. You still need a runtime `??` fallback or a guard to handle a value that is `null` at runtime.
- **Reusing a global name such as `Event` for a union.** In a file without imports or exports, `type Event = ...` collides with the DOM's built-in `Event` and fails with `TS2300: Duplicate identifier 'Event'`. Give your unions names that the standard library has not already taken.
```

## Practice

```task
id: ut-exclude-key
title: Allow every key except one
goal: |
  Work in `~/lab/utility-types`. Write `guard.ts` with a type `Field = "id" | "name" | "secret"`, a type `Editable = Exclude<Field, "secret">` and a function `edit(field: Editable): string` that returns `"editing " + field`. Call it with `"name"` and print the result.

  A call with `"secret"` would be a type error, so leave it out. The file must type-check under `strict`, and the output must be exactly:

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
  Still in `~/lab/utility-types`, write `orelse.ts` with a function `orElse(value: string | null | undefined): NonNullable<string | null | undefined>` that returns `value ?? "none"`. Call it once with `null` and once with `"ada"`, and print each result on its own line.

  The return type `NonNullable<string | null | undefined>` resolves to `string`. The file must type-check under `strict`, and the output must be exactly:

  ```
  none
  ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The return type `NonNullable<string | null | undefined>` is `string`.'
  - 'Supply the fallback at runtime with `value ?? "none"`.'
  - 'Print `orElse(null)` and then `orElse("ada")`.'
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
