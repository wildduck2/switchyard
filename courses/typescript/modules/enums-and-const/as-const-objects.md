---
id: as-const-objects
title: "as const objects"
summary: "A plain object marked `as const` can stand in for an enum. It is an ordinary runtime value you can iterate and pass around, and from it you derive a precise union type with `typeof OBJ[keyof typeof OBJ]`, all from one declaration. This lesson builds such an object of named constants, reads the deeply readonly type the compiler infers and derives the union of its values. It then uses the object as both a value and a type in the same file and iterates it at runtime, the pattern the TypeScript handbook now suggests in place of an enum."
minutes: 25
objectives:
  - "Mark an object of named constants with `as const`"
  - "Derive the union of its values with `typeof OBJ[keyof typeof OBJ]`"
  - "Use the one declaration as both a runtime value and a type"
  - "Iterate the constants at runtime with `Object.values`"
  - "Explain why this pattern often replaces an enum"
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
    note: "The runtime method this lesson uses to list the object's values. A const enum has no object to pass it, and a union has no runtime value at all."
---

## An object of constants

You saw `as const` on an array in [[type-guards-and-assertions]], where it turned a list into a readonly tuple and `typeof arr[number]` gave the union of its members. The same assertion on an object is the pattern that replaces an enum. Write a plain object that maps names to values and mark it `as const`:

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

`as const` made `LogLevel` deeply `readonly`. More important here, it gave each value its exact literal type, so `Info` is `"info"` and not `string`. Without the assertion, every value would widen to `string` and the union derived below would collapse to `string`. As with the array, the readonly part exists only at compile time. The object itself is an ordinary value. Unlike a const enum it exists at runtime, and unlike any enum Node can run it without a compile step.

The file uses the name `LogLevel` twice, once for the `const` value and once for the `type`. TypeScript keeps values and types in separate namespaces, so one name can be both, and the next sections rely on that.

## Deriving the union of values

The type line does the work. Read `type LogLevel = typeof LogLevel[keyof typeof LogLevel]` from the inside out. `typeof LogLevel` is the type of the object. `keyof typeof LogLevel` is the union of its keys, `"Debug" | "Info" | "Warn" | "Error"`. Indexing the object type by that union of keys gives the union of the matching values. To make the compiler print it, assign a value the union does not contain:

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

The error names the derived union, `"debug" | "error" | "info" | "warn"`. The compiler prints the members sorted, not in the object's order. It is the set of values in the object, computed from the object, so a fifth constant would grow the union to match with no second list to maintain. The array pattern works the same way, with `typeof arr[number]` for an array and `typeof OBJ[keyof typeof OBJ]` for an object.

```quiz
id: aco-derive
question: "For `const C = { A: \"a\", B: \"b\" } as const`, what is `typeof C[keyof typeof C]`?"
options:
  - text: "`\"a\" | \"b\"`, because indexing by every key gives the union of the values"
    correct: true
  - "`\"A\" | \"B\"`, because `keyof` produces the keys"
  - "`string`, because the values widen to their base type"
  - "`{ A: \"a\"; B: \"b\" }`, because indexing returns the whole object type"
explain: "`keyof typeof C` is the union of keys `\"A\" | \"B\"`. Indexing the object type by that union gives the union of values `\"a\" | \"b\"`. For the keys alone, stop at `keyof typeof C`."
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

`setLevel` takes the `LogLevel` type. You can call it with `LogLevel.Warn`, which reads the constant `"warn"` off the value, or with the bare string `"debug"`, because both are members of the union. There is no enum in the file, so it runs directly with `node` and needs no compile step. The one declaration works as a set of named constants and as a type.

## Iterating at runtime

The object exists at runtime, so you can loop over it. A union cannot do that because it is erased, and a const enum cannot because it emits no object:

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

`Object.values(LogLevel)` returns the values in insertion order, and you iterate them like any array. That recovers the enum's main advantage, a runtime list of its members, without the enum. One literal gives you an object you can iterate, a precise union type, code every tool can handle and a file Node runs directly.

```quiz
id: aco-why-preferred
question: "Why can an `as const` object replace an enum for most needs?"
options:
  - text: "Because it is a runtime object you can iterate, gives a precise union type, works with every tool and runs without a compile step"
    correct: true
  - "Because the compiler type-checks an object faster than an enum, which matters in large projects"
  - "Because `as const` freezes the object, so unlike an enum it cannot be changed at runtime"
  - "Because it adds the numeric reverse mapping that an enum leaves out"
explain: "The `as const` object keeps the enum's main strength, a runtime value you can iterate. It drops the compile step, the trouble with single-file tools and the gaps of a numeric enum, and the union type comes from the same declaration. It is not frozen at runtime, because `as const` only changes the types."
```

```mistakes
- **Forgetting `as const`.** Without it the values widen to `string`, and `typeof OBJ[keyof typeof OBJ]` collapses to `string`, so the precise union is gone.
- **Confusing the keys union with the values union.** `keyof typeof OBJ` gives the keys, and `typeof OBJ[keyof typeof OBJ]` gives the values. Pick the one you mean.
- **Annotating the const with a wider type.** `const OBJ: Record<string, string> = {...} as const` throws the literal types away again. Let the assertion drive the type.
- **Going back to an enum to iterate.** The `as const` object iterates with `Object.values`, so you rarely need an enum for that.
```

## Practice

```task
id: aco-build
title: Build a status object and derive its union
goal: |
  Work in `~/lab/enums-and-const/as-const`. Write `status.ts` with an object `const Status = { Active: "active", Paused: "paused", Closed: "closed" } as const`, a type `Status = typeof Status[keyof typeof Status]` and a `const s: Status = "paused"`. Print `s`.

  The file runs directly. The output must be exactly:

  ```
  paused
  ```

  Also emit the declaration and confirm each value is a `readonly` literal, with `Active` typed `"active"` and not `string`.
setup: |
  mkdir -p /home/learner/lab/enums-and-const/as-const
hints:
  - 'Mark the object with `as const`.'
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
title: Iterate the constants
goal: |
  Still in `~/lab/enums-and-const/as-const`, write `list.ts` with the same `Status` object as the previous task, then loop over `Object.values(Status)` and print each value on its own line.

  The output must be exactly:

  ```
  active
  paused
  closed
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/as-const
hints:
  - 'The `as const` object is a real runtime value.'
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
