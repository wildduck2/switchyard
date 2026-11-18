---
id: the-noinfer-utility
title: "The NoInfer utility"
summary: "When a type parameter appears in two arguments, the compiler can infer it from both. With string literals under a `string` constraint, it joins them into a union, so a value that should only be checked against a set of options adds itself to the set instead, and the bug compiles. `NoInfer<T>`, a utility type added in TypeScript 5.4, tells the compiler not to infer from one position. The other positions decide the type, and this one is only checked against it. This lesson reproduces the bug, reads the type the compiler infers when the value leaks in and then wraps one position in `NoInfer` so that the same mistake fails with `TS2345`."
minutes: 24
objectives:
  - "Explain how a type parameter in two positions can collect candidates from both and join them into a union"
  - "Reproduce a bug where a value meant to be checked widens the inferred type"
  - "Read the leaked type the compiler infers without `NoInfer`"
  - "Block inference at one position with `NoInfer<T>` so the other position decides the type"
  - "See the blocked position fail with `TS2345` instead of widening the type"
sources:
  - title: "TypeScript 5.4 release notes: The NoInfer utility type"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-4.html#the-noinfer-utility-type
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript 5.4 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-4.html
    kind: reference
    note: "The release that added `NoInfer` as a built-in type. Its notes use the same street light example as this lesson."
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
    kind: docs
    note: "The full list of built-in utility types, which now includes `NoInfer`. [[utility-types]] covers the others."
---

## A parameter in two positions infers from both

A type parameter is inferred from every argument that uses it, and with two such arguments the compiler collects a candidate from each. [[generics]] showed that candidates of different types, such as `number` and `string`, are not joined, so the call fails. String literals under a `string` constraint are different. The compiler keeps them as literals and joins them into a union. That causes a quiet bug in a function where one argument lists the allowed values and another must be one of them, such as a list of colors and a fallback color:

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

There is no error, although `"blue"` is not one of the colors. `C` appears in both `colors: C[]` and `fallback: C`, so the compiler takes `"red"`, `"yellow"` and `"green"` from the array and `"blue"` from the fallback, and joins them into `"red" | "yellow" | "green" | "blue"`. Against that `C`, `"blue"` is valid. The fallback should have been checked against the list, but because it was also a source of inference, it added itself to the list. Without the `string` constraint the call compiles too, because the literals widen and `C` becomes `string`.

## Read the leak

To see that the fallback widened `C`, give the function the return type `C` and read what the compiler inferred at the call:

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

`picked` is `"blue" | "green" | "red" | "yellow"`, with `"blue"` in the union, so the fallback leaked into `C`. Any later code that trusts `picked` to be one of the three real colors now has a fourth color that does not belong.

```quiz
id: gc-noinfer-why
question: "Why does `streetLight([\"red\", \"green\"], \"blue\")` compile when `C extends string` and both arguments use `C`?"
options:
  - text: "`C` collects candidates from both arguments and joins them into a union, so `\"blue\"` adds itself to `C` instead of being checked against the list"
    correct: true
  - "`string` constraints never catch literal mismatches"
  - "The array argument is ignored during inference"
  - "The constraint `C extends string` makes `C` exactly `string`, so any string fits"
explain: "Because `C` appears in both positions, the compiler takes a candidate from each and joins them into a union. The fallback becomes a source of inference and widens `C`, so it is never checked against the members of the array."
```

## NoInfer blocks inference at one position

`NoInfer<T>` marks a position so that the compiler does not infer `T` from it. Wrap the type of the fallback in `NoInfer`, and the array alone decides `C`, while the fallback is only checked against it:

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

The error is `TS2345`, because `"blue"` is not assignable to `"green" | "red" | "yellow"`. One change, `fallback: NoInfer<C>`, turned the bug into a compile error. `C` is now inferred only from `colors`, so it is exactly `"red" | "yellow" | "green"`, and the fallback is checked against that fixed set. The fallback no longer adds a type to `C` and is only checked against it, which is what the function meant from the start. Read `NoInfer<C>` as "this argument gets its type from elsewhere, so only check that it fits."

```quiz
id: gc-noinfer-effect
question: "What does wrapping a parameter's type in `NoInfer<C>` do?"
options:
  - text: "It stops the compiler from inferring `C` from that argument, so `C` comes from the other positions and this one is only checked against it"
    correct: true
  - "It forces that argument to be a literal written in the call"
  - "It widens `C` to its constraint, `string`"
  - "It removes the `extends` constraint from `C` at that position"
explain: "`NoInfer<C>` blocks inference at its position. The parameter is still typed `C`, but `C` is decided by the positions that are not wrapped, and the `NoInfer` argument is checked instead of adding a candidate."
```

```mistakes
- **Wrapping every position in `NoInfer`.** If no position infers `C`, the compiler has no candidate and `C` falls back to its constraint, `string` here, so any string passes. Leave the position that should decide `C` bare and wrap only the ones that should be checked.
- **Using `NoInfer` where `C` appears once.** With a single position there is nothing to leak in, and wrapping that one position removes the only source of inference. `NoInfer` is for a type parameter that appears in two or more positions.
- **Expecting a runtime effect.** `NoInfer<T>` is erased like every type. It changes inference at compile time and emits no code.
- **Confusing it with `as const`.** `as const` narrows the literal types of a value, and `NoInfer` decides which arguments a type parameter is inferred from. They do different jobs.
```

## Practice

```task
id: gc-noinfer-fix
title: Block the leak with NoInfer
goal: |
  Work in `~/lab/generic-constraints-and-defaults/noinfer`. Write `pick.ts` with a function `pick<T extends string>(options: T[], chosen: NoInfer<T>): T` that returns `chosen`, then call it as `pick(["sm", "md", "lg"], "xl")`, a `chosen` that is not in the list. Confirm the compiler rejects the call with `TS2345`.

  Run `tsc --noEmit pick.ts` and read the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/noinfer
hints:
  - 'Wrap the type of the second parameter, as in `chosen: NoInfer<T>`.'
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
  Still in `~/lab/generic-constraints-and-defaults/noinfer`, write `ok.ts` with the same `pick<T extends string>(options: T[], chosen: NoInfer<T>): T` function, then call it with a `chosen` that is in the list and print the result, as in `console.log(pick(["sm", "md", "lg"], "md"))`.

  The file must type-check, and the output must be exactly:

  ```
  md
  ```
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/noinfer
hints:
  - '`"md"` is one of the options, so the check passes.'
  - 'Pass the returned value straight to `console.log`.'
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
