---
id: optional-and-readonly-members
title: Optional and readonly members
summary: "Two modifiers refine a member. A `?` makes it optional, which changes its type to include `undefined` and forces you to handle the absent case before using it. A `readonly` makes it immutable after construction, so the compiler rejects any later assignment. This lesson shows what each modifier forbids, and the key detail that both are compile-time only — `readonly` is erased and does not freeze the object at runtime."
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
    note: "The chapter section that groups `?`, `readonly` and index signatures — the three modifiers that refine a member. The reference for this lesson and the next."
  - title: "MDN: const"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/const
    kind: reference
    note: "Worth contrasting with `readonly`: `const` stops a variable being rebound at runtime; `readonly` stops a member being reassigned at compile time. Different mechanisms, often confused."
---

## Optional members with ?

A `?` after a member name makes it optional — the value may leave it out. But optionality is not free: the member's type gains `| undefined`, because when it is absent, reading it gives `undefined`:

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

The value `{ host: "localhost" }` is a valid `Config` even with no `port`, because `port?` is optional. Reading `c.port` when it was never set gives `undefined` — which is exactly what the type now says it could be. Emit the declaration and the `?` is right there in the type:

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

Because an optional member might be `undefined`, the compiler stops you using it as if it were definitely there. Treat `port` as a plain `number` and strict checking objects:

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

`TS18048` is the compiler protecting you: `c.port + 1` would be `undefined + 1`, which is `NaN` at runtime. To fix it you handle the absent case first — a default with `??`, a check with `if`, or optional chaining — the narrowing covered in [[narrowing]]. An optional member is a small, honest contract: "this might not be here, so deal with that."

```quiz
id: orm-optional-type
question: "You mark a member `port?: number`. What is the type of `c.port` when you read it?"
options:
  - text: "`number | undefined` — optional adds `undefined` to the type"
    correct: true
  - "`number`"
  - "`undefined`"
  - "`any`"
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

`TS2540` catches the reassignment. The initial `{ id: 1 }` is fine — that is construction, not reassignment — but `b.id = 2` is forbidden. Other, non-`readonly` members stay mutable; `readonly` is per member:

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

`label` is not `readonly`, so `b.label = "b"` is allowed; `id` stays `1`. Reach for `readonly` on anything that should be fixed once set — an id, a key, a configuration value — to let the compiler catch an accidental write.

One caution: `readonly` is a *compile-time* rule, erased from the output. It does not call `Object.freeze`, so nothing stops JavaScript from mutating the object at runtime — `node roctor.ts` happily changed `label`. `readonly` protects you while you write the code; it is not a runtime lock.

```mistakes
- **Thinking an optional member is just `number`.** It is `number | undefined`. The compiler makes you handle the `undefined` (TS18048) before using it as a number — default it, check it, or chain it.
- **Expecting `readonly` to freeze the object.** It is compile-time only and erased. For a real runtime lock, use `Object.freeze`. `readonly` just stops *your code* from reassigning.
- **Confusing `readonly` with `const`.** `const` stops rebinding a variable; `readonly` stops reassigning a member. `const b` still lets you write `b.label = "b"` unless `label` is `readonly`.
- **Marking everything optional to avoid errors.** Each `?` pushes an `undefined` onto every reader. Make a member optional only when it genuinely may be absent.
```

## Practice

```task
id: orm-optional-default
title: Default an optional member
goal: |
  Work in `~/lab/objects-and-interfaces/modifiers`. Write `port.ts` with `interface Config { host: string; port?: number }` and a function `portOf(c: Config): number` that returns `c.port` when present and `8080` when absent — use `??`. Call it with `{ host: "a" }` then `{ host: "b", port: 3000 }` and print both:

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
