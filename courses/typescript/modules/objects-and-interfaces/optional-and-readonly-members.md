---
id: optional-and-readonly-members
title: Optional and readonly members
summary: "Two modifiers refine a member. A `?` makes it optional, which adds `undefined` to its type and makes you handle the absent case before using it. A `readonly` stops it being reassigned once the object exists, and the compiler rejects any later write. This lesson shows what each modifier forbids, and that both are compile-time only, so `readonly` is erased and does not freeze the object at runtime."
minutes: 20
objectives:
  - "Mark a member optional with `?` and read its `T | undefined` type"
  - "Handle an optional member before using it as a definite value"
  - "Mark a member `readonly` and see reassignment rejected"
  - "Know that `readonly` is compile-time only, not a runtime freeze"
  - "Set a `readonly` member once, at construction"
sources:
  - title: "TypeScript Handbook: Optional Properties"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#optional-properties
  - title: "TypeScript Handbook: readonly Properties"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#readonly-properties
  - title: "tsconfig reference: exactOptionalPropertyTypes"
    url: https://www.typescriptlang.org/tsconfig/#exactOptionalPropertyTypes
resources:
  - title: "TypeScript Handbook: Property Modifiers"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#property-modifiers
    kind: docs
    note: "The handbook section that covers `?`, `readonly` and index signatures together. It is the reference for this lesson and the next."
  - title: "MDN: const"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/const
    kind: reference
    note: "Compare it with `readonly`. A `const` stops a variable being rebound, and the runtime enforces it. A `readonly` stops a member being reassigned, and only the compiler enforces it. The two are often confused."
---

## Optional members with ?

A `?` after a member name makes it optional, so a value may leave it out. The member's type also gains `| undefined`, because reading an absent member gives `undefined`:

```console runnable
$ mkdir -p ~/lab/objects-and-interfaces/modifiers

$ cd ~/lab/objects-and-interfaces/modifiers

$ cat > opt.ts <<'EOF'
interface Config { host: string; port?: number }
function show(c: Config) {
  console.log(c.port)
}
show({ host: "localhost" })
EOF

$ node opt.ts
undefined
```

The value `{ host: "localhost" }` is a valid `Config` even with no `port`, because `port?` is optional. Reading `c.port` when it was never set gives `undefined`, which is what the type says it can be. Emit the declaration and the `?` shows in the type:

```console runnable
$ cat > optemit.ts <<'EOF'
interface Config { host: string; port?: number }
EOF

$ tsc --declaration --emitDeclarationOnly optemit.ts

$ cat optemit.d.ts
interface Config {
    host: string;
    port?: number;
}
```

## The compiler makes you handle the absence

Because an optional member might be `undefined`, the compiler stops you using it as if it were always there. Treat `port` as a plain `number` under `--strict` and the compiler objects:

```console runnable
$ cat > optuse.ts <<'EOF'
interface Config { host: string; port?: number }
function portPlusOne(c: Config): number {
  return c.port + 1
}
EOF

$ tsc --noEmit --strict optuse.ts
optuse.ts(3,10): error TS18048: 'c.port' is possibly 'undefined'.
```

`TS18048` stops a real bug. When `port` is absent, `c.port + 1` is `undefined + 1`, which is `NaN` at runtime. To fix it, handle the absent case first, with a default from `??`, an `if` check or optional chaining. `??` and `?.` come from [[variables-and-operators]], and [[narrowing]] covers the `if` check. An optional member tells every reader that the value might not be there.

```quiz
id: orm-optional-type
question: "You mark a member `port?: number`. What is the type of `c.port` when you read it?"
options:
  - text: "`number | undefined`, because an absent member reads as `undefined`"
    correct: true
  - "`number`, because the `?` only lets a value leave the member out"
  - "`undefined`, because the compiler assumes an optional member was never set"
  - "`any`, because the compiler cannot tell whether the member is there"
explain: "An optional member may be absent, and reading an absent member gives `undefined`, so its type is `number | undefined`. The compiler then makes you handle the `undefined` case before using it as a `number` (TS18048)."
```

## readonly members

A `readonly` member can be set when the object is created, but never reassigned afterwards. The compiler rejects a later write:

```console runnable
$ cat > ro.ts <<'EOF'
interface Box { readonly id: number }
const b: Box = { id: 1 }
b.id = 2
EOF

$ tsc --noEmit ro.ts
ro.ts(3,3): error TS2540: Cannot assign to 'id' because it is a read-only property.
```

`TS2540` catches the reassignment. The initial `{ id: 1 }` is fine, because it creates the object, but `b.id = 2` is rejected. `readonly` applies to one member at a time, so the other members stay writable:

```console runnable
$ cat > roctor.ts <<'EOF'
interface Box { readonly id: number; label: string }
const b: Box = { id: 1, label: "a" }
b.label = "b"
console.log(b.id, b.label)
EOF

$ node roctor.ts
1 b
```

`label` is not `readonly`, so `b.label = "b"` is allowed, and `id` stays `1`. Mark anything that should stay fixed once set as `readonly`, such as an id, a key or a configuration value, and the compiler catches an accidental write.

`readonly` is a compile-time rule, and it is erased from the output. It does not call `Object.freeze`, so nothing stops the program from changing the member at runtime. The compiler rejected `b.id = 2` in `ro.ts`, but `node` strips types without checking them, so the same write runs:

```console runnable
$ cat > rorun.ts <<'EOF'
interface Box { readonly id: number }
const b: Box = { id: 1 }
b.id = 2
console.log(b.id)
EOF

$ node rorun.ts
2
```

`id` changed to `2` with no complaint. `readonly` protects you while you write the code, but it is not a runtime lock.

```mistakes
- **Thinking an optional member is a plain `number`.** It is `number | undefined`. The compiler makes you handle the `undefined` (TS18048) before using it as a number, by defaulting it, checking it or chaining it.
- **Expecting `readonly` to freeze the object.** It is compile-time only and erased. For a runtime lock, use `Object.freeze`. `readonly` only makes the compiler reject a reassignment in your code.
- **Confusing `readonly` with `const`.** `const` stops a variable being rebound, and `readonly` stops a member being reassigned. A `const b` still accepts `b.label = "b"` unless `label` is `readonly`.
- **Marking everything optional to avoid errors.** Each `?` adds `undefined` to the type every reader sees. Make a member optional only when it can be absent.
```

## Practice

```task
id: orm-optional-default
title: Default an optional member
goal: |
  Work in `~/lab/objects-and-interfaces/modifiers`. Write `port.ts` with `interface Config { host: string; port?: number }` and a function `portOf(c: Config): number` that returns `c.port` when present and `8080` when absent, using `??`. Call it with `{ host: "a" }` then `{ host: "b", port: 3000 }` and print both:

  ```
  8080
  3000
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/modifiers
hints:
  - 'The member is `port?: number`.'
  - '`return c.port ?? 8080` defaults only when `port` is missing.'
  - 'Print the no-port call first.'
checks:
  - name: The optional member defaults then passes through
    run: cd /home/learner/lab/objects-and-interfaces/modifiers && node port.ts
    expect: |
      8080
      3000
solution: |
  cd ~/lab/objects-and-interfaces/modifiers
  cat > port.ts <<'EOF'
  interface Config { host: string; port?: number }
  function portOf(c: Config): number {
    return c.port ?? 8080
  }
  console.log(portOf({ host: "a" }))
  console.log(portOf({ host: "b", port: 3000 }))
  EOF
  node port.ts
```

```task
id: orm-readonly-catch
title: Let readonly catch a write
goal: |
  Still in `~/lab/objects-and-interfaces/modifiers`, write `lock.ts` with `interface Account { readonly id: number; balance: number }`, a `const a: Account` set to `{ id: 1, balance: 100 }`, and a line that tries to reassign `a.id`. Run `tsc --noEmit lock.ts`, capture the output into `err.txt`, and confirm it reported `TS2540`.
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/modifiers
hints:
  - 'Mark `id` as `readonly`, then write `a.id = 2`.'
  - 'Capture both streams: `tsc --noEmit lock.ts > err.txt 2>&1`.'
  - 'tsc exits non-zero, so add `|| true` if you chain.'
checks:
  - name: readonly rejected the reassignment
    run: cd /home/learner/lab/objects-and-interfaces/modifiers && grep -q 'TS2540' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/objects-and-interfaces/modifiers
  cat > lock.ts <<'EOF'
  interface Account { readonly id: number; balance: number }
  const a: Account = { id: 1, balance: 100 }
  a.id = 2
  EOF
  tsc --noEmit lock.ts > err.txt 2>&1 || true
  cat err.txt
```
