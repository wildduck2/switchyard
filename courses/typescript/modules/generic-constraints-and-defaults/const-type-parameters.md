---
id: const-type-parameters
title: "const type parameters"
summary: "By default, inference widens: pass `{ path: \"/home\" }` to a generic and the compiler infers `{ path: string }`, throwing away the literal. A `const` type parameter — written `<const T>`, a TypeScript 5.0 feature — tells inference to keep the narrowest type instead, exactly as if the caller had written `as const` at the call site. This lesson contrasts the widened and `const` inferences in a declaration file, shows a `const` parameter deriving a precise string-literal union from an array, and marks where the feature helps and where it does nothing."
minutes: 24
objectives:
  - "Explain that inference widens literals by default"
  - "Add `const` to a type parameter so inference keeps the narrowest literal types"
  - "Compare the widened and `const` inferences in an emitted declaration"
  - "Derive a precise literal union from an array argument with `<const T>`"
  - "Know that `const` affects inference, not the values, and does not deep-freeze at runtime"
sources:
  - title: "TypeScript 5.0 release notes: const type parameters"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#const-type-parameters
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript 5.0 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html
    kind: reference
    note: "Where `const` type parameters landed. The release note frames them as moving an `as const` from every call site onto the parameter once."
  - title: "TypeScript Handbook: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
    kind: docs
    note: "The `as const` assertion a `const` type parameter mimics. If `as const` on a value is familiar, a `const` parameter applies the same narrowing automatically for callers."
---

## Inference widens by default

When a generic function infers a type parameter from an argument, it widens: a string literal becomes `string`, a specific array becomes `string[]`, an object's literal fields become their wide types. That is usually what you want — but when you are capturing a configuration or a fixed list, the widening erases exactly the precision you need. Watch it happen:

```console runnable
$ mkdir -p ~/lab/generic-constraints-and-defaults/const-params
$ cd ~/lab/generic-constraints-and-defaults/const-params
$ cat > wide.ts <<'EOF'
declare function route<T>(config: T): T
const r = route({ path: "/home", method: "GET" })
const names = route(["ada", "grace"])
EOF
$ tsc --declaration --emitDeclarationOnly wide.ts
$ cat wide.d.ts
declare function route<T>(config: T): T;
declare const r: {
    path: string;
    method: string;
};
declare const names: string[];
```

`r` is `{ path: string; method: string }` — the literals `"/home"` and `"GET"` are gone. `names` is `string[]` — not a tuple, and not the literals `"ada"` and `"grace"`. The function returned `T`, and `T` was inferred wide. If you wanted to use `r.method` as a discriminant, or treat `names` as a fixed list of allowed values, this type is too loose to help.

## const keeps the narrowest type

A **`const` type parameter** fixes this. Write `const` before the parameter name — `<const T>` — and inference keeps the narrowest type it can, precisely as if every caller had added `as const` to their argument. Same calls, one keyword added:

```console runnable
$ cat > narrow.ts <<'EOF'
declare function route<const T>(config: T): T
const r = route({ path: "/home", method: "GET" })
const names = route(["ada", "grace"])
EOF
$ tsc --declaration --emitDeclarationOnly narrow.ts
$ cat narrow.d.ts
declare function route<const T>(config: T): T;
declare const r: {
    readonly path: "/home";
    readonly method: "GET";
};
declare const names: readonly ["ada", "grace"];
```

Now `r` is `{ readonly path: "/home"; readonly method: "GET" }` — literal types, and `readonly`. `names` is `readonly ["ada", "grace"]` — a readonly tuple of literals, not `string[]`. The single word `const` on the parameter did what `route({ path: "/home" } as const)` would do at every call, once, in the signature. The caller writes nothing extra and still gets the precise type.

```quiz
id: gc-const-effect
question: "What does the `const` in `function f<const T>(x: T): T` change?"
options:
  - text: "Inference keeps the narrowest literal types for `T`, as if the argument had `as const`"
    correct: true
  - "It makes the parameter a runtime constant"
  - "It freezes the argument object at runtime with `Object.freeze`"
  - "It requires the caller to pass a `const` variable"
explain: "A `const` type parameter affects inference only: the compiler infers literal, `readonly` types instead of widening. It emits no runtime code and does not freeze anything."
```

## Deriving a precise union

The narrowing pays off when you compute another type *from* the inferred one. With a `const` parameter and a `readonly string[]` constraint, a function can take an array of names and hand back the union of exactly those literals:

```console runnable
$ cat > states.ts <<'EOF'
declare function states<const T extends readonly string[]>(list: T): T[number]
const one = states(["idle", "running", "done"])
EOF
$ tsc --declaration --emitDeclarationOnly states.ts
$ cat states.d.ts
declare function states<const T extends readonly string[]>(list: T): T[number];
declare const one: "done" | "idle" | "running";
```

`one` is `"done" | "idle" | "running"` — a union of the three literals the caller passed. Two pieces combine here: `const` keeps the array elements literal instead of widening to `string`, and the indexed access `T[number]` reads out the union of a tuple's element types. Without `const`, `T` would be `string[]`, `T[number]` would be `string`, and the union would be lost. This pattern — pass a list, get back a type-level union of its members — is the backbone of libraries that define a fixed set of options from a single array.

```quiz
id: gc-const-union
question: "`declare function states<const T extends readonly string[]>(list: T): T[number]`. What is the type of `states([\"a\", \"b\"])`?"
options:
  - text: "`\"a\" | \"b\"` — the union of the literal elements"
    correct: true
  - "`string` — the elements are widened"
  - "`string[]` — the whole array type"
  - "`readonly [\"a\", \"b\"]` — the tuple itself"
explain: "`const` keeps the elements as literals in a readonly tuple, and `T[number]` indexes that tuple by number to produce the union of its element types: `\"a\" | \"b\"`."
```

## What const does not do

A `const` type parameter is a compile-time instruction to the inference engine. It emits no code, and it does not call `Object.freeze` — the `readonly` it produces is a type-level guarantee, not a runtime one. It also does nothing when there is no literal to preserve: inferring `const T` from a value already typed `string` still gives `string`, because there was never a narrower type to keep. And it does not override an explicit type argument — if a caller writes `route<{ path: string }>(...)`, that wins. Reach for `const` when a caller passes a literal you want to keep precise and would otherwise have to annotate with `as const` themselves.

```mistakes
- **Expecting a runtime freeze.** `<const T>` produces `readonly` *types*, not frozen objects. Mutating the value at runtime still works; use `Object.freeze` if you need the runtime guard.
- **Adding `const` where there is no literal to keep.** Inferring from a value already typed `string` gives `string` regardless. `const` only matters when the argument carries literals.
- **Confusing it with a `const` variable.** The keyword inside `<...>` is about type inference, unrelated to declaring a `const` binding at runtime.
- **Forgetting the constraint for a union derivation.** To get `T[number]` as a literal union you still need `const T extends readonly string[]`; the `const` keeps the literals, the constraint lets you index by `number`.
```

## Practice

```task
id: gc-const-narrow
title: Keep a config literal with const
goal: |
  Work in `~/lab/generic-constraints-and-defaults/const-params`. Write `cfg.ts` with a function `define<const T>(config: T): T` that returns its argument, then call it as `const settings = define({ mode: "dark", scale: 2 })`. Emit a declaration file and confirm the compiler kept `mode` as the literal `"dark"` (readonly), not widened to `string`.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/const-params
hints:
  - 'The parameter is `<const T>`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly cfg.ts`.'
  - 'The `.d.ts` should show `readonly mode: "dark"`.'
checks:
  - name: The declaration keeps the literal, readonly type
    run: cd /home/learner/lab/generic-constraints-and-defaults/const-params && tsc --declaration --emitDeclarationOnly cfg.ts && grep -Eq 'readonly mode.*"dark"' cfg.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/const-params
  cat > cfg.ts <<'EOF'
  function define<const T>(config: T): T {
    return config
  }
  const settings = define({ mode: "dark", scale: 2 })
  EOF
  tsc --declaration --emitDeclarationOnly cfg.ts
  cat cfg.d.ts
```

```task
id: gc-const-union-task
title: Derive a union from a list
goal: |
  Still in `~/lab/generic-constraints-and-defaults/const-params`, write `roles.ts` with a function `defineRoles<const T extends readonly string[]>(list: T): T[number]` that returns `list[0]`. Call it as `const role = defineRoles(["admin", "editor", "viewer"])`. Emit a declaration file and confirm `role` is the union `"admin" | "editor" | "viewer"` (in any order), not `string`.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/const-params
hints:
  - 'The parameter is `<const T extends readonly string[]>` and the return is `T[number]`.'
  - 'Returning `list[0]` satisfies the `T[number]` return type.'
  - 'The `.d.ts` should show all three literals in `role`.'
checks:
  - name: The declaration shows the literal union
    run: cd /home/learner/lab/generic-constraints-and-defaults/const-params && tsc --declaration --emitDeclarationOnly roles.ts && grep -q '"admin"' roles.d.ts && grep -q '"editor"' roles.d.ts && grep -q '"viewer"' roles.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/const-params
  cat > roles.ts <<'EOF'
  function defineRoles<const T extends readonly string[]>(list: T): T[number] {
    return list[0]
  }
  const role = defineRoles(["admin", "editor", "viewer"])
  EOF
  tsc --declaration --emitDeclarationOnly roles.ts
  cat roles.d.ts
```
