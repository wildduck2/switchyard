---
id: constraints-with-defaults
title: "Constraints with defaults"
summary: "A type parameter can carry a default, written `T = Something`, so a caller who does not supply the type argument gets a sensible one instead of being forced to spell it out. A default can sit alongside a constraint — `T extends object = Record<string, unknown>` — but the two interact by rules: the default must itself satisfy the constraint, or you get `TS2344`, and a parameter with a default may not be followed by one without, or you get `TS2706`. This lesson adds a default to a constrained parameter, reads how it fills in when omitted, and triggers both ordering errors on purpose."
minutes: 24
objectives:
  - "Give a type parameter a default with `T = Default`"
  - "Combine a default with a constraint, `T extends C = D`"
  - "Explain that the default must satisfy the constraint, or `TS2344` fires"
  - "Order parameters so a defaulted one never precedes a required one, or `TS2706` fires"
  - "Read how an omitted type argument falls back to the default"
sources:
  - title: "TypeScript 2.3 release notes: Generic parameter defaults"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-3.html#generic-parameter-defaults
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "The generics chapter. Defaults are a small addition on top of constraints: the same `<...>` list, with an `= Default` after a parameter."
  - title: "TypeScript 2.3 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-3.html
    kind: reference
    note: "Where generic parameter defaults were introduced, with the two rules this lesson demonstrates: a default must satisfy its constraint, and a required parameter may not follow a defaulted one."
---

## A default fills in an omitted type argument

A constraint says what a type parameter *must* be. A **default** says what it *is* when the caller does not say. You write it with `=` after the parameter — and after the constraint, when there is one. A common shape is a container that is usually a plain object but occasionally something more specific:

```console runnable
$ mkdir -p ~/lab/generic-constraints-and-defaults/defaults
$ cd ~/lab/generic-constraints-and-defaults/defaults
$ cat > api.ts <<'EOF'
interface ApiResult<T extends object = Record<string, unknown>> {
  ok: boolean
  data: T
}
type Default = ApiResult
type User = ApiResult<{ id: number }>
EOF
$ tsc --declaration --emitDeclarationOnly api.ts
$ cat api.d.ts
interface ApiResult<T extends object = Record<string, unknown>> {
    ok: boolean;
    data: T;
}
type Default = ApiResult;
type User = ApiResult<{
    id: number;
}>;
```

Read the parameter list: `T extends object = Record<string, unknown>`. The `extends object` is the constraint — `T` must be some object type. The `= Record<string, unknown>` is the default — if a user writes `ApiResult` with no type argument, `T` becomes `Record<string, unknown>`. So `Default` is a valid, fully-formed type even though it named no argument, while `User` supplies `{ id: number }` and overrides the default. A default turns a type argument from mandatory into optional, which keeps simple uses short while the precise use is still available.

```quiz
id: gc-default-role
question: "What does the `= Record<string, unknown>` add in `interface ApiResult<T extends object = Record<string, unknown>>`?"
options:
  - text: "A default: `ApiResult` written with no type argument uses `Record<string, unknown>` for `T`"
    correct: true
  - "A second constraint that `T` must also match"
  - "A runtime value assigned to `data`"
  - "An alias so `T` can be written as `Record`"
explain: "`= Default` makes the type argument optional by supplying a fallback. The constraint `extends object` still bounds what an explicit argument may be; the default only covers the case where none is given."
```

## The default must satisfy the constraint

A default is a type the compiler will use *as* `T`, so it has to obey the same constraint every explicit argument does. Give a default that breaks the bound and the compiler rejects the declaration itself — not some later use — with `TS2344`:

```console runnable
$ cat > baddefault.ts <<'EOF'
interface Box<T extends { length: number } = number> {
  value: T
}
EOF
$ tsc --noEmit baddefault.ts
baddefault.ts(1,46): error TS2344: Type 'number' does not satisfy the constraint '{ length: number; }'.
```

`T extends { length: number }` requires every `T` to have a `length`; the default `= number` does not. `TS2344` fires at the default's position — the same "does not satisfy the constraint" error you saw for a bad explicit type argument, because a default *is* the type argument when none is given. The fix is to pick a default inside the bound, such as `= string` or `= number[]`. A default is a promise the declaration makes on the caller's behalf, so it must be a promise the constraint allows.

## Required may not follow defaulted

The second rule is about order. Once a parameter has a default, every parameter after it must have one too — exactly like optional function arguments. A required parameter sitting after a defaulted one is `TS2706`:

```console runnable
$ cat > order.ts <<'EOF'
interface Pair<A = string, B> {
  first: A
  second: B
}
EOF
$ tsc --noEmit order.ts
order.ts(1,28): error TS2706: Required type parameters may not follow optional type parameters.
```

`A` has a default, `B` does not, and `B` comes after `A` — `TS2706`. The reason is the call syntax: a caller supplies type arguments left to right, so if they want to set `B` they must also pass `A`, which makes `A`'s default unreachable whenever `B` is used. The compiler forbids the shape rather than let you write a default no one can skip. The fix is to order the list so defaults come last: `interface Pair<B, A = string>`, or give `B` a default too. Treat a defaulted type parameter like an optional function parameter — once one appears, the rest of the list is optional as well.

```quiz
id: gc-ts2706
question: "Why is `interface Pair<A = string, B>` an error (`TS2706`)?"
options:
  - text: "A required parameter `B` follows a defaulted one `A`; once a parameter has a default, all after it must too"
    correct: true
  - "An interface may have only one type parameter"
  - "`string` is not a legal default"
  - "`B` must also be named with a letter after `A`"
explain: "Type arguments are supplied left to right, so a required parameter after a defaulted one could never be set without also setting the earlier one — making its default pointless. Defaults must come last, just like optional function parameters."
```

```mistakes
- **A default that breaks its own constraint.** `T extends { length: number } = number` is `TS2344` at the declaration. The default must satisfy the bound, so choose one inside it.
- **Putting a required parameter after a defaulted one.** `<A = string, B>` is `TS2706`. Reorder so defaults are last, or give every later parameter a default.
- **Assuming a default is also a constraint.** `<T = string>` lets a caller pass `T = number`; the default only applies when the argument is omitted. Add `extends` if you also want to bound it.
- **Writing the default before the constraint.** The order in the declaration is name, then `extends C`, then `= D`: `<T extends object = Record<string, unknown>>`. Swapping them does not parse.
```

## Practice

```task
id: gc-add-default
title: Give a constrained parameter a default
goal: |
  Work in `~/lab/generic-constraints-and-defaults/defaults`. Write `env.ts` with an interface `Config<T extends object = Record<string, string>>` that has a field `values: T`. Then declare two type aliases with NO runtime code: `type Plain = Config` (using the default) and `type Ports = Config<{ http: number }>` (overriding it). Emit a declaration file and confirm the default appears in the compiled signature.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/defaults
hints:
  - 'The parameter is `T extends object = Record<string, string>`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly env.ts`.'
  - 'The `.d.ts` should contain `= Record<string, string>` in the signature.'
checks:
  - name: The declaration records the constraint and default
    run: cd /home/learner/lab/generic-constraints-and-defaults/defaults && tsc --declaration --emitDeclarationOnly env.ts && grep -q 'extends object' env.d.ts && grep -q 'Record<string, string>' env.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/defaults
  cat > env.ts <<'EOF'
  interface Config<T extends object = Record<string, string>> {
    values: T
  }
  type Plain = Config
  type Ports = Config<{ http: number }>
  EOF
  tsc --declaration --emitDeclarationOnly env.ts
  cat env.d.ts
```

```task
id: gc-ordering-error
title: Trigger the ordering error
goal: |
  Still in `~/lab/generic-constraints-and-defaults/defaults`, write `ord.ts` with an interface `Row<A = string, B>` — a defaulted parameter followed by a required one. Confirm the compiler rejects it with `TS2706`.

  Run `tsc --noEmit ord.ts` and capture the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/defaults
hints:
  - 'Put the default on the first parameter and leave the second required.'
  - 'The error is `TS2706`, about required parameters following optional ones.'
  - 'Pipe stderr into grep to confirm the code.'
checks:
  - name: The bad ordering is rejected with TS2706
    run: cd /home/learner/lab/generic-constraints-and-defaults/defaults && tsc --noEmit ord.ts 2>&1 | grep -q 'TS2706' && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/defaults
  cat > ord.ts <<'EOF'
  interface Row<A = string, B> {
    a: A
    b: B
  }
  EOF
  tsc --noEmit ord.ts
```
