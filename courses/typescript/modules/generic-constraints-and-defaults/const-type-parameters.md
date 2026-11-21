---
id: const-type-parameters
title: "const type parameters"
summary: "By default, inference widens the literals inside an object or array argument. Pass `{ path: \"/home\" }` to a generic and the compiler infers `{ path: string }`, losing the literal. A `const` type parameter, written `<const T>` and added in TypeScript 5.0, tells inference to keep the narrowest type instead, as if the caller had written `as const` on the argument. This lesson compares the widened and the `const` inference in a declaration file, uses a `const` parameter to get a union of string literals from an array and shows where the feature helps and where it does nothing."
minutes: 24
objectives:
  - "Explain that inference widens the literals inside an object or array argument"
  - "Add `const` to a type parameter so inference keeps the narrowest literal types"
  - "Compare the widened and `const` inferences in an emitted declaration"
  - "Derive a precise literal union from an array argument with `<const T>`"
  - "Know that `const` changes only inference and freezes nothing at runtime"
sources:
  - title: "TypeScript 5.0 release notes: const type parameters"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#const-type-parameters
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript 5.0 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html
    kind: reference
    note: "The release that added `const` type parameters. Its notes describe them as moving the `as const` from every call onto the type parameter, written once."
  - title: "TypeScript 3.4 release notes: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
    kind: docs
    note: "The `as const` assertion that a `const` type parameter imitates. A `const` parameter applies the same narrowing for every caller without them writing it."
---

## Inference widens by default

When a generic function infers a type parameter from an object or array argument, the literals inside it widen. An object's literal properties become `string` or `number`, and an array of strings becomes `string[]`. A bare literal argument is different, because [[generics]] showed that `identity("hi")` keeps `"hi"` when `T` is the whole return type. Widening is usually what you want, but when you capture a configuration or a fixed list, it throws away the exact types you need:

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

`r` is `{ path: string; method: string }`, so the literals `"/home"` and `"GET"` are gone. `names` is `string[]`, not a tuple of the literals `"ada"` and `"grace"`. The function returns `T`, and `T` was inferred with widened members. If you wanted to use `r.method` as a discriminant or treat `names` as a fixed list of allowed values, these types are too loose.

## const keeps the narrowest type

A *`const` type parameter* fixes this. Write `const` before the parameter name, as in `<const T>`, and inference keeps the narrowest type it can, as if every caller had added `as const` to the argument. Here are the same calls with that one keyword added:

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

Now `r` is `{ readonly path: "/home"; readonly method: "GET" }`, with literal types and `readonly` properties. `names` is `readonly ["ada", "grace"]`, a readonly tuple of literals. The one word `const` in the signature does what `as const` on each argument would do at every call. The caller writes nothing extra and still gets the exact type.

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

## Deriving a union of literals

The narrow type is most useful when you compute another type from it. With a `const` parameter and a `readonly string[]` constraint, a function can take an array of names and return the union of those literals:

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

`one` is `"done" | "idle" | "running"`, the union of the three literals the caller passed. The compiler sorts the members of a literal union, so the order differs from the array. Two pieces combine here. `const` keeps the array elements literal instead of widening them to `string`, and the indexed access `T[number]` reads out the union of a tuple's element types. Without `const`, `T` would be `string[]` and `T[number]` would be `string`. This pattern lets one array define both the list of options at runtime and the type of a valid option.

```quiz
id: gc-const-union
question: "`declare function states<const T extends readonly string[]>(list: T): T[number]`. What is the type of `states([\"a\", \"b\"])`?"
options:
  - text: "`\"a\" | \"b\"`, the union of the literal elements"
    correct: true
  - "`string`, because the elements are widened"
  - "`string[]`, the whole array type"
  - "`readonly [\"a\", \"b\"]`, the tuple itself"
explain: "`const` keeps the elements as literals in a readonly tuple, and `T[number]` indexes that tuple by number to produce the union of its element types: `\"a\" | \"b\"`."
```

## What const does not do

A `const` type parameter is an instruction to inference at compile time. It emits no code and does not call `Object.freeze`, so the `readonly` it produces is checked by the compiler but not enforced at runtime. It also applies only to a literal written in the call. Pass a variable instead, and inference reads the type the variable already has, so `const list = ["a", "b"]` followed by `route(list)` still gives `string[]`. An explicit type argument also wins, so `route<{ path: string }>(...)` gets `{ path: string }`. Use `const` when callers pass literals that you want to keep exact and would otherwise have to mark with `as const` themselves.

```mistakes
- **Expecting a runtime freeze.** `<const T>` produces `readonly` types, not frozen objects. Code that gets around the types can still change the value at runtime, so use `Object.freeze` if you need a runtime guard.
- **Expecting `const` to narrow a variable.** `const` applies only to literals written in the call. A variable passed in keeps the type it already has, such as `string[]`.
- **Confusing it with a `const` variable.** The keyword inside `<...>` changes type inference and has nothing to do with declaring a `const` binding.
- **Leaving out the constraint for a union.** `T[number]` needs a constraint such as `T extends readonly string[]`, because an unconstrained `T` cannot be indexed by `number`, and the declaration fails with `TS2536`. The `const` keeps the literals, and the constraint allows the index.
```

## Practice

```task
id: gc-const-narrow
title: Keep a config literal with const
goal: |
  Work in `~/lab/generic-constraints-and-defaults/const-params`. Write `cfg.ts` with a function `define<const T>(config: T): T` that returns its argument, then call it as `const settings = define({ mode: "dark", scale: 2 })`. Emit a declaration file and confirm that the compiler kept `mode` as the readonly literal `"dark"` instead of widening it to `string`.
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
  Still in `~/lab/generic-constraints-and-defaults/const-params`, write `roles.ts` with a function `defineRoles<const T extends readonly string[]>(list: T): T[number]` that returns `list[0]`. Call it as `const role = defineRoles(["admin", "editor", "viewer"])`. Emit a declaration file and confirm that `role` is the union `"admin" | "editor" | "viewer"`, in any order, and not `string`.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/const-params
hints:
  - 'The type parameter is `<const T extends readonly string[]>`, and the return type is `T[number]`.'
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
