---
id: as-const-objects
title: "as const objects"
summary: "A plain object frozen with `as const` is the modern stand-in for an enum: it is an ordinary runtime value you can iterate and pass around, and from it you derive a precise union type with `typeof OBJ[keyof typeof OBJ]`, all from one declaration and with none of an enum's baggage. This lesson builds such an object of named constants, reads the deeply-readonly type the compiler infers, derives the union of its values, uses the object as both a value and a type in the same file, and iterates it at runtime — the whole pattern the handbook now prefers over an enum."
minutes: 25
objectives:
  - "Freeze an object of named constants with `as const`"
  - "Derive the union of its values with `typeof OBJ[keyof typeof OBJ]`"
  - "Use the one declaration as both a runtime value and a type"
  - "Iterate the constants at runtime with `Object.values`"
  - "Explain why this pattern is preferred over an enum"
sources:
  - title: "TypeScript 3.4 release notes: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
  - title: "TypeScript Handbook: keyof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Indexed access types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
resources:
  - title: "TypeScript Handbook: typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
    kind: reference
    note: "`typeof LogLevel` turns the runtime object into its type so you can index it. The full story of the type-level `typeof` is its own module, [[typeof-and-type-queries]]."
  - title: "MDN: Object.values"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/values
    kind: docs
    note: "The runtime method that iterates the frozen object's values — the thing a const enum cannot do and a union has no object for."
---

## An object of constants, frozen

You saw `as const` on an array in [[type-guards-and-assertions]], where it froze a list into a readonly tuple and `typeof arr[number]` gave the union of its members. The same assertion on an **object** is the pattern that replaces an enum. Write a plain object mapping names to values and freeze it:

```console runnable
$ mkdir -p ~/lab/enums-and-const/as-const

$ cd ~/lab/enums-and-const/as-const

$ cat > log.ts <<'EOF'
const LogLevel = {
  Debug: "debug",
  Info: "info",
  Warn: "warn",
  Error: "error",
} as const

type LogLevel = typeof LogLevel[keyof typeof LogLevel]

const current: LogLevel = "info"
export { LogLevel, current }
export type { LogLevel as LogLevelType }
EOF

$ tsc --declaration --emitDeclarationOnly log.ts

$ cat log.d.ts
declare const LogLevel: {
    readonly Debug: "debug";
    readonly Info: "info";
    readonly Warn: "warn";
    readonly Error: "error";
};
type LogLevel = typeof LogLevel[keyof typeof LogLevel];
declare const current: LogLevel;
export { LogLevel, current };
export type { LogLevel as LogLevelType };
```

`as const` made `LogLevel` deeply `readonly`, and — the part that matters here — gave each value its exact literal type: `Info` is `"info"`, not `string`. Without the assertion, every value would widen to `string` and the derivation below would collapse to `string`. The frozen object is an ordinary value: it exists at runtime, unlike a const enum, and it works with every tool, unlike... well, every enum.

Notice the declaration uses the name `LogLevel` twice — once as a `const` (the value) and once as a `type`. TypeScript keeps values and types in separate namespaces, so one name can be both. That is deliberate and convenient, and the next sections lean on it.

## Deriving the union of values

The type line is the key: `type LogLevel = typeof LogLevel[keyof typeof LogLevel]`. Read it inside out. `typeof LogLevel` is the type of the frozen object. `keyof typeof LogLevel` is the union of its keys, `"Debug" | "Info" | "Warn" | "Error"`. Indexing the object type by that union of keys gives the union of the corresponding **values**. Force the compiler to print it by assigning a value the union does not contain:

```console runnable
$ cat > bad.ts <<'EOF'
const LogLevel = {
  Debug: "debug",
  Info: "info",
  Warn: "warn",
  Error: "error",
} as const

const current: typeof LogLevel[keyof typeof LogLevel] = "trace"
EOF

$ tsc --noEmit bad.ts
bad.ts(8,7): error TS2322: Type '"trace"' is not assignable to type '"debug" | "error" | "info" | "warn"'.
```

The error names the derived union: `"debug" | "error" | "info" | "warn"` (the compiler sorts them for display). That is exactly the set of values in the object, computed from the object — add a fifth constant and the union grows to match, with no second list to maintain. This is the array pattern's sibling: `typeof arr[number]` for a frozen array, `typeof OBJ[keyof typeof OBJ]` for a frozen object.

```quiz
id: aco-derive
question: "For a frozen `const C = { A: \"a\", B: \"b\" } as const`, what is `typeof C[keyof typeof C]`?"
options:
  - text: "`\"a\" | \"b\"` — the union of the object's values"
    correct: true
  - "`\"A\" | \"B\"` — the union of its keys"
  - "`string` — the values widen"
  - "`{ A: \"a\"; B: \"b\" }` — the whole object type"
explain: "`keyof typeof C` is the union of keys `\"A\" | \"B\"`; indexing the object type by that union yields the union of values `\"a\" | \"b\"`. For the keys alone, stop at `keyof typeof C`."
```

## One declaration, value and type

Because the name is both a value and a type, a single declaration gives you everything an enum did. Use the type in an annotation and the object as the source of its members, in the same file:

```console runnable
$ cat > use.ts <<'EOF'
const LogLevel = {
  Debug: "debug",
  Info: "info",
  Warn: "warn",
  Error: "error",
} as const

type LogLevel = typeof LogLevel[keyof typeof LogLevel]

function setLevel(l: LogLevel): void {
  console.log("level set to " + l)
}

setLevel(LogLevel.Warn)
setLevel("debug")
EOF

$ node use.ts
level set to warn
level set to debug
```

`setLevel` takes the `LogLevel` **type**. You can call it with `LogLevel.Warn` — reading the constant off the **value**, which is `"warn"` — or with the bare string `"debug"`, since both are members of the union. And because there is no enum anywhere, the file runs directly with `node`; no compile step. One declaration, used as a namespace of constants and as a type, running with zero ceremony.

## Iterating at runtime

The frozen object is real, so you can loop over it — the thing a union cannot do (it erases) and a const enum cannot do (it emits no object):

```console runnable
$ cat > iterate.ts <<'EOF'
const LogLevel = {
  Debug: "debug",
  Info: "info",
  Warn: "warn",
  Error: "error",
} as const

for (const value of Object.values(LogLevel)) {
  console.log(value)
}
EOF

$ node iterate.ts
debug
info
warn
error
```

`Object.values(LogLevel)` returns the values in insertion order, and you iterate them like any array. This is the enum's one real advantage — a runtime list of members — recovered without the enum. You get the iterable object, the precise union type, cross-tool portability, and direct execution, from one frozen literal.

```quiz
id: aco-why-preferred
question: "Why does an `as const` object replace an enum for most needs?"
options:
  - text: "It is a real runtime object (iterable), yields a precise union type, works with every tool, and runs without a compile step"
    correct: true
  - "It is faster to type-check than an enum"
  - "It cannot be mutated at runtime, unlike an enum"
  - "It supports numeric reverse mappings that enums lack"
explain: "The frozen object keeps the enum's one strength — a runtime value you can iterate — while shedding the compile-before-run step, the cross-tool trouble, and the numeric footguns. The union type comes free from the same declaration."
```

```mistakes
- **Forgetting `as const`.** Without it the values widen to `string`, and `typeof OBJ[keyof typeof OBJ]` collapses to `string` — the precise union is gone.
- **Confusing the keys union with the values union.** `keyof typeof OBJ` is the keys; `typeof OBJ[keyof typeof OBJ]` is the values. Pick the one you mean.
- **Annotating the const with a wider type.** `const OBJ: Record<string, string> = {...} as const` throws the literal types away again. Let the assertion drive the type.
- **Reaching back for an enum to iterate.** The frozen object iterates with `Object.values`. You rarely need the enum for that.
```

## Practice

```task
id: aco-build
title: Freeze a status object and derive its union
goal: |
  Work in `~/lab/enums-and-const/as-const`. Write `status.ts` with a frozen object `const Status = { Active: "active", Paused: "paused", Closed: "closed" } as const`, a type `Status = typeof Status[keyof typeof Status]`, and a `const s: Status = "paused"`. Print `s`.

  The file runs directly. The output must be exactly:

  ```
  paused
  ```

  Also emit the declaration and confirm each value is a `readonly` literal — `Active` typed `"active"`, not `string`.
setup: |
  mkdir -p /home/learner/lab/enums-and-const/as-const
hints:
  - 'Freeze the object with `as const`.'
  - 'Derive the values union with `typeof Status[keyof typeof Status]`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly status.ts` and read `status.d.ts`.'
checks:
  - name: The value runs directly
    run: cd /home/learner/lab/enums-and-const/as-const && node status.ts
    expect: paused
  - name: The declaration shows a readonly literal, not a widened string
    run: cd /home/learner/lab/enums-and-const/as-const && tsc --declaration --emitDeclarationOnly status.ts && grep -qE 'readonly Active.*active' status.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/enums-and-const/as-const
  cat > status.ts <<'EOF'
  const Status = {
    Active: "active",
    Paused: "paused",
    Closed: "closed",
  } as const
  type Status = typeof Status[keyof typeof Status]
  const s: Status = "paused"
  console.log(s)
  EOF
  node status.ts
  tsc --declaration --emitDeclarationOnly status.ts
  cat status.d.ts
```

```task
id: aco-iterate
title: Iterate the frozen constants
goal: |
  Still in `~/lab/enums-and-const/as-const`, write `list.ts` with the same frozen `Status` object as the previous task, then loop over `Object.values(Status)` and print each value on its own line.

  The output must be exactly:

  ```
  active
  paused
  closed
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/as-const
hints:
  - 'The frozen object is a real runtime value.'
  - 'Use `for (const v of Object.values(Status))`.'
  - '`Object.values` preserves insertion order.'
checks:
  - name: The constants iterate in order
    run: cd /home/learner/lab/enums-and-const/as-const && node list.ts
    expect: |
      active
      paused
      closed
solution: |
  cd ~/lab/enums-and-const/as-const
  cat > list.ts <<'EOF'
  const Status = {
    Active: "active",
    Paused: "paused",
    Closed: "closed",
  } as const
  for (const v of Object.values(Status)) {
    console.log(v)
  }
  EOF
  node list.ts
```
