---
id: the-noinfer-utility
title: "The NoInfer utility"
summary: "When a type parameter appears in two argument positions, the compiler infers it from both and unions what it finds — so a value meant only to be *checked* against a set can instead silently widen the set to include itself, hiding a bug. `NoInfer<T>`, a TypeScript 5.4 utility, marks a position as 'do not infer from here': the parameter is fixed by the other positions, and this one is only validated against it. This lesson reproduces the widening bug, shows the type the compiler infers when it leaks, then wraps one position in `NoInfer` and watches the same mistake become a `TS2345`."
minutes: 24
objectives:
  - "Explain how a parameter in two positions infers from both and unions the results"
  - "Reproduce a bug where a value meant to be checked widens the inferred type"
  - "Read the leaked type the compiler infers without `NoInfer`"
  - "Block inference at one position with `NoInfer<T>` so another wins"
  - "See the blocked position become a validated `TS2345` instead of a silent widen"
sources:
  - title: "TypeScript 5.4 release notes: The NoInfer utility type"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-4.html#the-noinfer-utility-type
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript 5.4 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-4.html
    kind: reference
    note: "Where `NoInfer` was added as a built-in. The release note uses the same street-light example this lesson builds, so it is the natural next read."
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
    kind: docs
    note: "`NoInfer` joins the built-in utility types. The module [[utility-types]] covers the family; this lesson needs only this one, and only in an argument position."
---

## A parameter in two positions infers from both

A type parameter is inferred from every argument it touches. When it touches two, the compiler infers a candidate from each and takes the union. Usually that is helpful. But consider a function where one argument supplies the set of allowed values and another is supposed to be *one of* them — a list of colors and a default that must be among them:

```console runnable
$ mkdir -p ~/lab/generic-constraints-and-defaults/noinfer
$ cd ~/lab/generic-constraints-and-defaults/noinfer
$ cat > leak.ts <<'EOF'
function streetLight<C extends string>(colors: C[], fallback: C) {
  return fallback
}
streetLight(["red", "yellow", "green"], "blue")
EOF
$ tsc --noEmit leak.ts
$ echo "exit $?"
exit 0
```

No error. `"blue"` is plainly not one of the colors, yet the call type-checks. Here is why: `C` appears in both `colors: C[]` and `fallback: C`. The compiler infers `C` as `"red" | "yellow" | "green"` from the array *and* `"blue"` from the fallback, then unions them — so `C` becomes `"red" | "yellow" | "green" | "blue"`. Against that `C`, `"blue"` is valid. The fallback was meant to be *checked* against the list, but by being a source of inference it widened the very set it should have been checked against. The bug is invisible.

## Read the leak

To see that the fallback really did widen `C`, give the function a return type of `C` and read what the compiler inferred at the call:

```console runnable
$ cat > widen.ts <<'EOF'
function streetLight<C extends string>(colors: C[], fallback: C): C {
  return fallback
}
const picked = streetLight(["red", "yellow", "green"], "blue")
EOF
$ tsc --declaration --emitDeclarationOnly widen.ts
$ cat widen.d.ts
declare function streetLight<C extends string>(colors: C[], fallback: C): C;
declare const picked: "blue" | "green" | "red" | "yellow";
```

`picked` is `"blue" | "green" | "red" | "yellow"` — `"blue"` is right there in the union. That is the proof: the fallback leaked into `C`. Any downstream code that trusted `picked` to be one of the three real colors is now working with a fourth that does not belong.

```quiz
id: gc-noinfer-why
question: "Why does `streetLight([\"red\", \"green\"], \"blue\")` compile when `C extends string` and both arguments use `C`?"
options:
  - text: "`C` is inferred from both arguments and unioned, so `\"blue\"` widens `C` to include itself instead of being checked against the list"
    correct: true
  - "`string` constraints never catch literal mismatches"
  - "The array argument is ignored during inference"
  - "`\"blue\"` is coerced to `\"red\"`"
explain: "Because `C` appears in both positions, the compiler infers a candidate from each and unions them. The fallback becomes a source of inference and widens `C`, so it is never actually validated against the array's members."
```

## NoInfer fixes the inference site

`NoInfer<T>` marks a position so the compiler **does not infer** `T` from it. Wrap the fallback's type in `NoInfer` and `C` is now determined only by the array; the fallback is merely checked against it:

```console runnable
$ cat > fixed.ts <<'EOF'
function streetLight<C extends string>(colors: C[], fallback: NoInfer<C>) {
  return fallback
}
streetLight(["red", "yellow", "green"], "blue")
EOF
$ tsc --noEmit fixed.ts
fixed.ts(4,41): error TS2345: Argument of type '"blue"' is not assignable to parameter of type '"green" | "red" | "yellow"'.
```

`TS2345` — `"blue"` is not assignable to `"green" | "red" | "yellow"`. One change, `fallback: NoInfer<C>`, and the bug is a compile error. Now `C` is inferred only from `colors`, so it is exactly `"red" | "yellow" | "green"`, and the fallback is validated against that fixed set. The parameter's job flipped from *contributing* a type to *being checked* against one — which is what the design intended all along. Read `NoInfer<C>` as "this argument gets its type from elsewhere; here, only verify it fits."

```quiz
id: gc-noinfer-effect
question: "What does wrapping a parameter's type in `NoInfer<C>` do?"
options:
  - text: "Stops the compiler inferring `C` from that argument, so `C` comes from the other positions and this one is only checked against it"
    correct: true
  - "Forces that argument to be a compile-time constant"
  - "Widens `C` to `string`"
  - "Removes the `extends` constraint on `C`"
explain: "`NoInfer<C>` blocks inference at its position. The parameter is still typed `C`, but `C` is fixed by the un-wrapped positions, and the `NoInfer` argument is validated rather than contributing a candidate."
```

```mistakes
- **Wrapping every position in `NoInfer`.** If no position infers `C`, there is nothing to fix it to and `C` falls back to its constraint. Leave the source position bare and wrap only the ones that should be checked.
- **Reaching for `NoInfer` when a plain constraint suffices.** `NoInfer` is for the two-position leak. A single-position parameter is already validated by its constraint; it adds nothing there.
- **Expecting a runtime effect.** `NoInfer<T>` is erased like every type. It changes inference at compile time and emits no code.
- **Confusing it with `as const`.** `as const` narrows a value's literal types; `NoInfer` decides *which argument* a parameter is inferred from. Different jobs.
```

## Practice

```task
id: gc-noinfer-fix
title: Block the leak with NoInfer
goal: |
  Work in `~/lab/generic-constraints-and-defaults/noinfer`. Write `pick.ts` with a function `pick<T extends string>(options: T[], chosen: NoInfer<T>): T` that returns `chosen`, then call it as `pick(["sm", "md", "lg"], "xl")` — a `chosen` that is not in the list. Confirm the compiler rejects the call with `TS2345`.

  Run `tsc --noEmit pick.ts` and capture the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/noinfer
hints:
  - 'Wrap the second parameter type: `chosen: NoInfer<T>`.'
  - 'With the leak blocked, `"xl"` is checked against `"sm" | "md" | "lg"` and fails.'
  - 'The error is `TS2345`.'
checks:
  - name: The out-of-set value is rejected with TS2345
    run: cd /home/learner/lab/generic-constraints-and-defaults/noinfer && tsc --noEmit pick.ts 2>&1 | grep -q 'TS2345' && echo ok
    expect: ok
  - name: The second parameter uses NoInfer
    run: cd /home/learner/lab/generic-constraints-and-defaults/noinfer && grep -q 'NoInfer' pick.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/noinfer
  cat > pick.ts <<'EOF'
  function pick<T extends string>(options: T[], chosen: NoInfer<T>): T {
    return chosen
  }
  pick(["sm", "md", "lg"], "xl")
  EOF
  tsc --noEmit pick.ts
```

```task
id: gc-noinfer-accepts
title: Confirm a valid choice still passes
goal: |
  Still in `~/lab/generic-constraints-and-defaults/noinfer`, write `ok.ts` with the same `pick<T extends string>(options: T[], chosen: NoInfer<T>): T` function, then call it with a `chosen` that IS in the list and print the result: `console.log(pick(["sm", "md", "lg"], "md"))`.

  The file must type-check, and the output must be exactly:

  ```
  md
  ```
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/noinfer
hints:
  - '`"md"` is one of the options, so the check passes.'
  - 'Print the returned value directly.'
  - 'Run it with `node ok.ts`.'
checks:
  - name: A valid choice type-checks and prints
    run: cd /home/learner/lab/generic-constraints-and-defaults/noinfer && tsc --noEmit ok.ts && node ok.ts
    expect: md
solution: |
  cd ~/lab/generic-constraints-and-defaults/noinfer
  cat > ok.ts <<'EOF'
  function pick<T extends string>(options: T[], chosen: NoInfer<T>): T {
    return chosen
  }
  console.log(pick(["sm", "md", "lg"], "md"))
  EOF
  node ok.ts
```
